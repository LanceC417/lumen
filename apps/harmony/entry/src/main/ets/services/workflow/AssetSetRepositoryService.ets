import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { util } from '@kit.ArkTS';
import {
  AssetSet,
  LandscapeWorkflowKind,
  LUMEN_ASSET_SET_FILE_KIND,
  LUMEN_WORKFLOW_SCHEMA_VERSION,
  WorkflowAsset,
  WorkflowAssetGroupingRecommendation,
  WorkflowAssetQualityAnalysis,
  WorkflowCaptureMetadata,
  WorkflowDiagnostic
} from '../../models/LandscapeWorkflow';
import { WorkflowCatalogService } from './WorkflowCatalogService';
import { AssetQualityAnalysisService } from './AssetQualityAnalysisService';
import { AssetGroupingRecommendationService } from './AssetGroupingRecommendationService';
import { RawDevelopmentResult } from '../raw/RawDevelopmentContracts';
import { RawDevelopmentService } from '../raw/RawDevelopmentService';
import { rawReleaseReady } from '../raw/RawFormatPolicy';
import { BoundedFileCopyService } from '../import/BoundedFileCopyService';
import { toUserFacingErrorMessage } from '../UserFacingErrorMath';
import {
  findWorkflowDimensionMismatch,
  hasReviewableWorkflowSubset,
  isWorkflowSelectionValid,
  workflowInputFileSuffixFilter,
  WorkflowFrameDimensions
} from './WorkflowAssetPreflightMath';

const WORKFLOW_DIRECTORY_NAME: string = 'lumen-workflows';
const ASSET_SET_DIRECTORY_NAME: string = 'asset-sets';
const ASSET_PAYLOAD_DIRECTORY_NAME: string = 'assets';
const QUARANTINE_DIRECTORY_NAME: string = 'quarantine';
const ASSET_SET_FILE_SUFFIX: string = '.asset-set.json';
const ABANDONED_REVIEW_RETENTION_MS: number = 7 * 24 * 60 * 60 * 1000;
const MAX_ASSET_COUNT: number = 500;
const DECODE_PROBE_LONG_EDGE: number = 64;

interface AssetImageSize {
  width: number;
  height: number;
}

interface AssetImageInfo {
  size: AssetImageSize;
}

interface AssetDimensions {
  width: number;
  height: number;
}

/**
 * 多帧素材仓储。
 *
 * Picker 返回的 URI 可能只在当前授权窗口内有效，因此素材选中后会立即复制到
 * 应用沙箱。AssetSet 只在每个文件真实可读、大小可校验且符合工作流合同后有效。
 */
export class AssetSetRepositoryService {
  private static reservedImportBytes: number = 0;
  static async pickAndCreate(context: common.Context, workflowKind: LandscapeWorkflowKind,
    requestedName?: string): Promise<AssetSet | undefined> {
    // 新一轮选择只回收超过保留期的崩溃遗留审阅；近期草稿允许跨重启继续。
    AssetSetRepositoryService.cleanupAbandonedReviews(context);
    const contract = WorkflowCatalogService.getContract(workflowKind);
    const options = new picker.DocumentSelectOptions();
    options.fileSuffixFilters = [workflowInputFileSuffixFilter()];
    options.maxSelectNumber = Math.min(MAX_ASSET_COUNT, contract.maximumAssetCount);
    const uris = await new picker.DocumentViewPicker(context).select(options);
    if (uris.length === 0) {
      return undefined;
    }
    return AssetSetRepositoryService.createFromUris(context, workflowKind, uris, requestedName);
  }

  static async createFromUris(context: common.Context, workflowKind: LandscapeWorkflowKind, uris: string[],
    requestedName?: string): Promise<AssetSet> {
    AssetSetRepositoryService.ensureDirectories(context);
    const assetSetId = util.generateRandomUUID();
    const payloadDirectory = AssetSetRepositoryService.getPayloadDirectory(context, assetSetId);
    fileIo.mkdirSync(payloadDirectory);
    const now = new Date().toISOString();
    const contract = WorkflowCatalogService.getContract(workflowKind);
    const assetSet: AssetSet = {
      kind: LUMEN_ASSET_SET_FILE_KIND,
      schemaVersion: LUMEN_WORKFLOW_SCHEMA_VERSION,
      assetSetId,
      workflowKind,
      name: AssetSetRepositoryService.resolveName(requestedName, contract.displayName, now),
      createdAt: now,
      updatedAt: now,
      state: 'invalid',
      reviewState: 'pending',
      assets: [],
      analysisVersion: 0,
      recommendedReferenceAssetId: '',
      diagnostics: []
    };

    if (uris.length < contract.minimumAssetCount || uris.length > contract.maximumAssetCount) {
      assetSet.diagnostics.push(AssetSetRepositoryService.diagnostic(
        'error', 'asset-set', 'ASSET_COUNT_OUT_OF_RANGE', assetSetId,
        `${contract.displayName}需要 ${contract.minimumAssetCount} 到 ${contract.maximumAssetCount} 张素材`,
        '重新选择符合数量要求的素材。'
      ));
    }

    try {
      if (assetSet.diagnostics.length === 0) {
        const seenUris: string[] = [];
        const acceptedCount = Math.min(uris.length, MAX_ASSET_COUNT);
        for (let index = 0; index < acceptedCount; index++) {
          const uri = uris[index];
          const duplicate = seenUris.indexOf(uri) >= 0;
          if (!duplicate) {
            seenUris.push(uri);
          }
          const asset = await AssetSetRepositoryService.importAsset(
            context, workflowKind, assetSetId, payloadDirectory, uri, index, duplicate
          );
          assetSet.assets.push(asset);
        }
        if (uris.length > MAX_ASSET_COUNT) {
          assetSet.diagnostics.push(AssetSetRepositoryService.diagnostic(
            'error', 'asset-set', 'ASSET_LIMIT_EXCEEDED', assetSetId,
            `单个素材集最多保存 ${MAX_ASSET_COUNT} 张素材`, '分成多个素材集后重试。'
          ));
        }

        await AssetQualityAnalysisService.analyze(assetSet);
        await AssetGroupingRecommendationService.analyze(assetSet);
        AssetSetRepositoryService.appendDimensionDiagnostics(assetSet, false);
        AssetSetRepositoryService.appendChildDiagnostics(assetSet);
      }
      const canReview = AssetSetRepositoryService.canReview(assetSet);
      if (!canReview && !AssetSetRepositoryService.hasBlockingReviewSetError(assetSet.diagnostics)) {
        assetSet.diagnostics.unshift(AssetSetRepositoryService.diagnostic(
          'error', 'asset-set', 'NO_REVIEWABLE_SUBSET', assetSet.assetSetId,
          `可解码素材中不存在满足 ${contract.minimumAssetCount} 张要求的合法组合`,
          contract.allowMixedDimensions
            ? '排除损坏素材后仍需补充足够数量的可解码图片。'
            : '补充足够数量且像素尺寸一致的可解码图片。'
        ));
      }
      assetSet.state = canReview && !AssetSetRepositoryService.hasBlockingReviewSetError(assetSet.diagnostics)
        ? 'valid' : 'invalid';
      assetSet.updatedAt = new Date().toISOString();
      if (assetSet.state === 'invalid') {
        AssetSetRepositoryService.discardPayloadFiles(payloadDirectory, assetSet);
      }
      AssetSetRepositoryService.writeAssetSet(context, assetSet);
      return AssetSetRepositoryService.copy(assetSet);
    } catch (error) {
      AssetSetRepositoryService.removeFileIfPresent(
        AssetSetRepositoryService.getAssetSetPath(context, assetSetId)
      );
      AssetSetRepositoryService.removePayloadDirectory(payloadDirectory);
      const message = (error as Error).message;
      throw new Error(message === '' ? '素材集准备失败，已清理本次托管文件' : message);
    }
  }

  static list(context: common.Context): AssetSet[] {
    AssetSetRepositoryService.ensureDirectories(context);
    const directory = AssetSetRepositoryService.getAssetSetDirectory(context);
    const names = fileIo.listFileSync(directory);
    const result: AssetSet[] = [];
    for (let index = 0; index < names.length; index++) {
      const name = names[index];
      if (!name.endsWith(ASSET_SET_FILE_SUFFIX)) {
        continue;
      }
      const path = `${directory}/${name}`;
      const assetSet = AssetSetRepositoryService.readAssetSet(path);
      if (assetSet === undefined) {
        AssetSetRepositoryService.quarantine(context, path, name);
      } else {
        result.push(assetSet);
      }
    }
    result.sort((left: AssetSet, right: AssetSet): number => Date.parse(right.updatedAt) - Date.parse(left.updatedAt));
    return result;
  }

  static load(context: common.Context, assetSetId: string): AssetSet | undefined {
    AssetSetRepositoryService.ensureDirectories(context);
    AssetSetRepositoryService.assertSafeId(assetSetId);
    const path = AssetSetRepositoryService.getAssetSetPath(context, assetSetId);
    const assetSet = AssetSetRepositoryService.readAssetSet(path, assetSetId);
    if (assetSet === undefined && fileIo.accessSync(path)) {
      AssetSetRepositoryService.quarantine(context, path, `${assetSetId}${ASSET_SET_FILE_SUFFIX}`);
    }
    return assetSet;
  }

  /**
   * pending 素材集的审阅准入与执行有效性分离：只要可用素材里存在一份满足
   * 数量及尺寸合同的子集，就允许进入审阅并排除坏片/异尺寸片。
   */
  static canReview(assetSet: AssetSet): boolean {
    const contract = WorkflowCatalogService.getContract(assetSet.workflowKind);
    return hasReviewableWorkflowSubset(
      AssetSetRepositoryService.workflowFrames(assetSet, false),
      contract.minimumAssetCount,
      contract.maximumAssetCount,
      contract.allowMixedDimensions
    );
  }

  /**
   * 恢复任务前重新读取每个沙箱文件。大小变化或文件消失会让素材集失效，
   * 不会继续向引擎提交过期的清单。
   */
  static async revalidate(context: common.Context, assetSetId: string): Promise<AssetSet | undefined> {
    const assetSet = AssetSetRepositoryService.load(context, assetSetId);
    if (assetSet === undefined) {
      return undefined;
    }

    const confirmedReview = assetSet.reviewState === 'confirmed';
    const confirmedAssetIds: string[] = [];
    if (confirmedReview) {
      for (let index = 0; index < assetSet.assets.length; index += 1) {
        if (assetSet.assets[index].included) {
          confirmedAssetIds.push(assetSet.assets[index].assetId);
        }
      }
    }
    assetSet.diagnostics = AssetSetRepositoryService.keepSetLevelDiagnostics(assetSet.diagnostics);
    for (let index = 0; index < assetSet.assets.length; index++) {
      const asset = assetSet.assets[index];
      // 已确认素材集只校验真正提交的子集；被用户排除的坏片不能反过来拖垮任务。
      if (confirmedReview && !asset.included) {
        continue;
      }
      // pending 审阅只复查此前可用项；导入阶段已经清理了坏项的托管文件。
      if (!confirmedReview && asset.state !== 'available') {
        continue;
      }
      asset.diagnostics = AssetSetRepositoryService.keepAssetAnalysisDiagnostics(asset.diagnostics);
      const sourceWasRaw = asset.sourceWasRaw === true || asset.isRaw || asset.rawSourceUri !== undefined;
      try {
        if (sourceWasRaw) {
          await AssetSetRepositoryService.prepareRawAssetForExecution(context, assetSet, asset, index);
        }
        if (asset.localUri === '' || !fileIo.accessSync(asset.localUri)) {
          throw new Error('本地可解码素材已经丢失');
        }
        const stat = fileIo.statSync(asset.localUri);
        if (stat.size <= 0 || stat.size !== asset.sizeBytes) {
          throw new Error('本地内容大小已经变化');
        }
        const dimensions = await AssetSetRepositoryService.readDecodableDimensions(asset.localUri);
        if (dimensions.width <= 0 || dimensions.height <= 0) {
          throw new Error('ImageKit 无法解码本地工作图');
        }
        if (asset.pixelWidth > 0 && asset.pixelHeight > 0 &&
          (asset.pixelWidth !== dimensions.width || asset.pixelHeight !== dimensions.height)) {
          throw new Error('本地工作图的像素尺寸已经变化');
        }
        asset.pixelWidth = dimensions.width;
        asset.pixelHeight = dimensions.height;
        asset.state = 'available';
      } catch (error) {
        asset.state = 'unreadable';
        asset.diagnostics.push(AssetSetRepositoryService.diagnostic(
          'error', 'asset', sourceWasRaw ? 'RAW_PREFLIGHT_FAILED' : 'ASSET_READ_FAILED', asset.assetId,
          sourceWasRaw ? `${asset.displayName} 的 RAW 工作图未通过启动前校验` : `${asset.displayName} 无法读取`,
          sourceWasRaw
            ? `任务不会进入多帧算法；请重新导入或先转换为 DNG。${RawDevelopmentService.formatError(error as Error)}`
            : `检查设备存储空间或重新导入素材。${AssetSetRepositoryService.formatError(error as Error)}`
        ));
      }
    }

    if (assetSet.analysisVersion < 2 || AssetSetRepositoryService.hasMissingAnalysis(assetSet)) {
      await AssetQualityAnalysisService.analyze(assetSet);
      if (confirmedReview) {
        for (let index = 0; index < assetSet.assets.length; index += 1) {
          assetSet.assets[index].included = confirmedAssetIds.indexOf(assetSet.assets[index].assetId) >= 0;
        }
      }
    }
    if (confirmedReview) {
      AssetSetRepositoryService.appendSelectionCountDiagnostic(assetSet);
    }
    AssetSetRepositoryService.appendDimensionDiagnostics(assetSet, confirmedReview);
    AssetSetRepositoryService.appendChildDiagnostics(assetSet);
    const contract = WorkflowCatalogService.getContract(assetSet.workflowKind);
    if (assetSet.assets.length < contract.minimumAssetCount || assetSet.assets.length > contract.maximumAssetCount) {
      assetSet.diagnostics.push(AssetSetRepositoryService.diagnostic(
        'error', 'asset-set', 'ASSET_COUNT_OUT_OF_RANGE', assetSet.assetSetId,
        `${contract.displayName}需要 ${contract.minimumAssetCount} 到 ${contract.maximumAssetCount} 张素材`,
        '重新选择符合数量要求的素材。'
      ));
    }
    if (confirmedReview) {
      assetSet.state = AssetSetRepositoryService.isCurrentSelectionValid(assetSet) &&
        !AssetSetRepositoryService.hasSetError(assetSet.diagnostics) &&
        !AssetSetRepositoryService.hasIncludedAssetError(assetSet) ? 'valid' : 'invalid';
    } else {
      assetSet.state = AssetSetRepositoryService.canReview(assetSet) &&
        !AssetSetRepositoryService.hasBlockingReviewSetError(assetSet.diagnostics) ? 'valid' : 'invalid';
    }
    assetSet.updatedAt = new Date().toISOString();
    AssetSetRepositoryService.writeAssetSet(context, assetSet);

    if (!confirmedReview) {
      // revalidate 是执行入口使用的强校验；返回临时阻断结果，但不把持久化的 pending
      // 素材集改成不可审阅。正常 UI 仍可 load 后继续排除坏项并确认。
      const executionBlocked = AssetSetRepositoryService.copy(assetSet);
      executionBlocked.state = 'invalid';
      executionBlocked.diagnostics.push(AssetSetRepositoryService.diagnostic(
        'error', 'asset-set', 'REVIEW_NOT_CONFIRMED', assetSet.assetSetId,
        '素材审阅尚未确认，不能启动多帧处理', '返回素材审阅并确认参与帧与参考帧。'
      ));
      return executionBlocked;
    }
    return AssetSetRepositoryService.copy(assetSet);
  }

  static delete(context: common.Context, assetSetId: string): boolean {
    AssetSetRepositoryService.ensureDirectories(context);
    AssetSetRepositoryService.assertSafeId(assetSetId);
    const manifestPath = AssetSetRepositoryService.getAssetSetPath(context, assetSetId);
    const payloadDirectory = AssetSetRepositoryService.getPayloadDirectory(context, assetSetId);
    AssetSetRepositoryService.removePayloadDirectory(payloadDirectory);
    AssetSetRepositoryService.removeFileIfPresent(manifestPath);
    return !fileIo.accessSync(manifestPath) && !fileIo.accessSync(payloadDirectory);
  }

  /** 审阅弹窗退出时调用；只允许删除尚未确认、因此不可能已被任务引用的素材集。 */
  static discardPendingReview(context: common.Context, assetSetId: string): boolean {
    const assetSet = AssetSetRepositoryService.load(context, assetSetId);
    if (assetSet === undefined) {
      return true;
    }
    if (assetSet.reviewState !== 'pending') {
      return false;
    }
    return AssetSetRepositoryService.delete(context, assetSetId);
  }

  /** 清理崩溃或直接退出遗留的待审阅素材；已确认素材集永不由本方法删除。 */
  static cleanupAbandonedReviews(context: common.Context, nowMs: number = Date.now()): number {
    AssetSetRepositoryService.ensureDirectories(context);
    const directory = AssetSetRepositoryService.getAssetSetDirectory(context);
    const names = fileIo.listFileSync(directory);
    let removed = 0;
    for (let index = 0; index < names.length; index += 1) {
      if (!names[index].endsWith(ASSET_SET_FILE_SUFFIX)) {
        continue;
      }
      const path = `${directory}/${names[index]}`;
      const assetSet = AssetSetRepositoryService.readAssetSet(path);
      const updatedAt = assetSet === undefined ? Number.NaN : Date.parse(assetSet.updatedAt);
      if (assetSet !== undefined && assetSet.reviewState === 'pending' && Number.isFinite(updatedAt) &&
        nowMs - updatedAt >= ABANDONED_REVIEW_RETENTION_MS &&
        AssetSetRepositoryService.delete(context, assetSet.assetSetId)) {
        removed += 1;
      }
    }
    return removed;
  }

  /** 保存用户对参与素材和参考帧的确认，后续任务直接持久化这份选择。 */
  static updateReview(context: common.Context, assetSetId: string, includedAssetIds: string[],
    referenceAssetId: string, reviewedAssets?: WorkflowAsset[]): AssetSet {
    const assetSet = AssetSetRepositoryService.load(context, assetSetId);
    if (assetSet === undefined) {
      throw new Error('素材集不存在');
    }
    if (!AssetSetRepositoryService.canReview(assetSet) ||
      AssetSetRepositoryService.hasBlockingReviewSetError(assetSet.diagnostics)) {
      throw new Error('素材集未通过解码与尺寸预检，不能开始审阅任务');
    }
    const uniqueIds: string[] = [];
    for (let index = 0; index < includedAssetIds.length; index += 1) {
      if (uniqueIds.indexOf(includedAssetIds[index]) < 0) {
        uniqueIds.push(includedAssetIds[index]);
      }
    }
    if (reviewedAssets !== undefined) {
      const reordered: WorkflowAsset[] = [];
      for (let reviewIndex = 0; reviewIndex < reviewedAssets.length; reviewIndex += 1) {
        for (let sourceIndex = 0; sourceIndex < assetSet.assets.length; sourceIndex += 1) {
          if (reviewedAssets[reviewIndex].assetId === assetSet.assets[sourceIndex].assetId &&
            reordered.findIndex((item: WorkflowAsset): boolean =>
              item.assetId === assetSet.assets[sourceIndex].assetId) < 0) {
            reordered.push(assetSet.assets[sourceIndex]);
            break;
          }
        }
      }
      // 防御旧客户端缺项：未出现在审阅快照里的素材保留在末尾，不被静默删除。
      for (let sourceIndex = 0; sourceIndex < assetSet.assets.length; sourceIndex += 1) {
        if (reordered.findIndex((item: WorkflowAsset): boolean =>
          item.assetId === assetSet.assets[sourceIndex].assetId) < 0) {
          reordered.push(assetSet.assets[sourceIndex]);
        }
      }
      assetSet.assets = reordered;
    }
    for (let index = 0; index < assetSet.assets.length; index += 1) {
      const asset = assetSet.assets[index];
      asset.included = asset.state === 'available' && uniqueIds.indexOf(asset.assetId) >= 0;
      if (assetSet.workflowKind === 'milky-way-star-reduction') {
        let reviewedRole: string | undefined = undefined;
        if (reviewedAssets !== undefined) {
          for (let reviewIndex = 0; reviewIndex < reviewedAssets.length; reviewIndex += 1) {
            if (reviewedAssets[reviewIndex].assetId === asset.assetId) {
              reviewedRole = reviewedAssets[reviewIndex].milkyWayRole;
              break;
            }
          }
        }
        asset.milkyWayRole = reviewedRole === 'sky' || reviewedRole === 'ground' ? reviewedRole : 'both';
      }
    }
    const contract = WorkflowCatalogService.getContract(assetSet.workflowKind);
    assetSet.diagnostics = AssetSetRepositoryService.keepSetLevelDiagnostics(assetSet.diagnostics);
    AssetSetRepositoryService.appendSelectionCountDiagnostic(assetSet);
    AssetSetRepositoryService.appendDimensionDiagnostics(assetSet, true);
    AssetSetRepositoryService.appendChildDiagnostics(assetSet);
    if (!AssetSetRepositoryService.isCurrentSelectionValid(assetSet) ||
      AssetSetRepositoryService.hasSetError(assetSet.diagnostics) ||
      AssetSetRepositoryService.hasIncludedAssetError(assetSet)) {
      const blocking = AssetSetRepositoryService.firstSelectionError(assetSet);
      throw new Error(blocking === undefined
        ? `${contract.displayName}当前参与素材未通过预检`
        : blocking.message);
    }
    const reference = assetSet.assets.find((item: WorkflowAsset): boolean => item.assetId === referenceAssetId);
    if (reference === undefined || !reference.included) {
      throw new Error('参考帧必须是参与处理的可用素材');
    }
    assetSet.recommendedReferenceAssetId = referenceAssetId;
    assetSet.reviewState = 'confirmed';
    assetSet.state = 'valid';
    assetSet.updatedAt = new Date().toISOString();
    AssetSetRepositoryService.writeAssetSet(context, assetSet);
    return AssetSetRepositoryService.copy(assetSet);
  }

  static formatError(error: BusinessError | Error): string {
    const businessError = error as BusinessError;
    if (businessError.code !== undefined) {
      return '素材读取失败，请重新选择文件并确认访问权限';
    }
    return toUserFacingErrorMessage(error.message, '素材处理失败，请检查文件后重试');
  }

  private static async importAsset(context: common.Context, workflowKind: LandscapeWorkflowKind, assetSetId: string,
    payloadDirectory: string, sourceUri: string, index: number, duplicate: boolean): Promise<WorkflowAsset> {
    const displayName = AssetSetRepositoryService.parseFileName(sourceUri);
    const extension = AssetSetRepositoryService.parseExtension(displayName);
    const assetId = util.generateRandomUUID();
    const asset: WorkflowAsset = {
      assetId,
      sourceUri,
      localUri: '',
      displayName,
      extension,
      sizeBytes: 0,
      modifiedTimeSeconds: 0,
      pixelWidth: 0,
      pixelHeight: 0,
      isRaw: WorkflowCatalogService.isRawExtension(extension),
      sourceWasRaw: WorkflowCatalogService.isRawExtension(extension),
      state: 'unreadable',
      included: false,
      milkyWayRole: workflowKind === 'milky-way-star-reduction' ? 'both' : undefined,
      diagnostics: []
    };

    if (duplicate) {
      asset.state = 'duplicate';
      asset.diagnostics.push(AssetSetRepositoryService.diagnostic(
        'error', 'asset', 'DUPLICATE_ASSET', assetId,
        `${displayName} 被重复选择`, '保留一份素材后重试。'
      ));
      return asset;
    }
    if (asset.sourceWasRaw === true && !rawReleaseReady()) {
      asset.state = 'unsupported';
      asset.diagnostics.push(AssetSetRepositoryService.diagnostic(
        'error', 'asset', 'RAW_RELEASE_VALIDATION_REQUIRED', assetId,
        `${displayName} 的 RAW 相机与色彩证据尚未通过验证，未复制此文件`,
        '请先显影为 JPEG、PNG、HEIF 或 TIFF 再加入工作流；调试工作流不会绕过 RAW 门禁。'
      ));
      return asset;
    }
    if (!WorkflowCatalogService.isAcceptedExtension(workflowKind, extension)) {
      asset.state = 'unsupported';
      asset.diagnostics.push(AssetSetRepositoryService.diagnostic(
        'error', 'asset', 'UNSUPPORTED_EXTENSION', assetId,
        `${displayName} 的文件格式不受此工作流支持`, '转换为 JPEG、PNG、HEIF 或 TIFF 后重试。'
      ));
      return asset;
    }

    const safeName = AssetSetRepositoryService.createManagedFileName(index, displayName, extension);
    const localPath = `${payloadDirectory}/${safeName}`;
    let developedPath = '';
    let sourceFile: fileIo.File | undefined = undefined;
    let destinationFile: fileIo.File | undefined = undefined;
    let reservedBytes = 0;
    try {
      sourceFile = fileIo.openSync(sourceUri, fileIo.OpenMode.READ_ONLY);
      const sourceStat = fileIo.statSync(sourceFile.fd);
      if (!Number.isSafeInteger(sourceStat.size) || sourceStat.size <= 0) {
        throw new Error('文件内容为空');
      }
      BoundedFileCopyService.assertStorageBudget(context.filesDir, sourceStat.size,
        AssetSetRepositoryService.reservedImportBytes);
      reservedBytes = sourceStat.size;
      AssetSetRepositoryService.reservedImportBytes += reservedBytes;
      destinationFile = fileIo.openSync(
        localPath,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      await BoundedFileCopyService.copyExactBytes(sourceFile.fd, destinationFile.fd, sourceStat.size);
      fileIo.fsyncSync(destinationFile.fd);
      fileIo.closeSync(destinationFile);
      destinationFile = undefined;
      fileIo.closeSync(sourceFile);
      sourceFile = undefined;

      const localStat = fileIo.statSync(localPath);
      if (localStat.size !== sourceStat.size || localStat.size <= 0) {
        throw new Error('素材复制后大小校验失败');
      }
      asset.modifiedTimeSeconds = sourceStat.mtime;
      let dimensions: AssetDimensions;
      if (asset.sourceWasRaw === true) {
        asset.rawSourceUri = localPath;
        const developed = await AssetSetRepositoryService.developRawIntermediate(
          context, payloadDirectory, asset, index
        );
        developedPath = developed.path;
        dimensions = await AssetSetRepositoryService.readDecodableDimensions(developed.path);
        if (dimensions.width <= 0 || dimensions.height <= 0) {
          throw new Error('RAW 已显影，但生成的中间图无法由 ImageKit 解码');
        }
        const developedStat = fileIo.statSync(developed.path);
        if (developedStat.size <= 0 || developedStat.size !== developed.bytesWritten) {
          throw new Error('RAW 中间图大小校验失败');
        }
        asset.localUri = developed.path;
        asset.sizeBytes = developedStat.size;
        asset.rawDevelopedFormat = developed.actualFormat;
        asset.rawDevelopedBitsPerChannel = developed.outputBitsPerChannel;
        asset.isRaw = false;
        if (developed.warnings.length > 0) {
          asset.diagnostics.push(AssetSetRepositoryService.diagnostic(
            'warning', 'asset', 'RAW_DEVELOPMENT_WARNING', assetId,
            `${displayName} 已完成 RAW 预显影，但设备报告了兼容性提示`, developed.warnings.join('；')
          ));
        }
      } else {
        dimensions = await AssetSetRepositoryService.readDecodableDimensions(localPath);
        if (dimensions.width <= 0 || dimensions.height <= 0) {
          throw new Error('文件不是 ImageKit 可解码的完整图片');
        }
        asset.localUri = localPath;
        asset.sizeBytes = localStat.size;
      }
      asset.pixelWidth = dimensions.width;
      asset.pixelHeight = dimensions.height;
      asset.state = 'available';
    } catch (error) {
      if (destinationFile !== undefined) {
        try {
          fileIo.closeSync(destinationFile);
        } catch (_closeError) {
        }
      }
      if (sourceFile !== undefined) {
        try {
          fileIo.closeSync(sourceFile);
        } catch (_closeError) {
        }
      }
      if (fileIo.accessSync(localPath)) {
        try {
          fileIo.unlinkSync(localPath);
        } catch (_cleanupError) {
        }
      }
      if (developedPath !== '' && developedPath !== localPath) {
        AssetSetRepositoryService.removeFileIfPresent(developedPath);
      }
      asset.localUri = '';
      asset.rawSourceUri = undefined;
      asset.rawDevelopedFormat = undefined;
      asset.rawDevelopedBitsPerChannel = undefined;
      asset.state = 'unreadable';
      asset.diagnostics.push(AssetSetRepositoryService.diagnostic(
        'error', 'asset', asset.sourceWasRaw === true ? 'RAW_PREFLIGHT_FAILED' : 'ASSET_IMPORT_FAILED', assetId,
        asset.sourceWasRaw === true
          ? `${displayName} 无法完成 RAW 全尺寸解码与预显影` : `${displayName} 无法保存为可解码素材`,
        asset.sourceWasRaw === true
          ? `当前设备不能可靠解码该 RAW，已在素材审阅前阻止任务。${RawDevelopmentService.formatError(error as Error)}`
          : `确认文件仍可访问并检查设备剩余空间。${AssetSetRepositoryService.formatError(error as Error)}`
      ));
    } finally {
      AssetSetRepositoryService.reservedImportBytes -= reservedBytes;
    }
    return asset;
  }

  private static async developRawIntermediate(
    context: common.Context,
    payloadDirectory: string,
    asset: WorkflowAsset,
    index: number
  ): Promise<RawDevelopmentResult> {
    if (!rawReleaseReady()) throw new Error('RAW 原片仍在验证中，请使用已显影的普通图片');
    if (asset.rawSourceUri === undefined || asset.rawSourceUri.trim() === '') {
      throw new Error('RAW 托管原片路径为空');
    }
    return RawDevelopmentService.develop({
      context,
      uri: asset.rawSourceUri,
      fileName: asset.displayName,
      outputFormat: 'TIFF',
      outputBaseName: `${index.toString().padStart(4, '0')}-${asset.displayName}-workflow`,
      outputDirectory: payloadDirectory,
      allowPngFallback: true,
      adjustments: {
        exposureEv: 0,
        temperatureKelvin: 6500,
        tint: 0,
        highlightProtection: 0
      }
    });
  }

  /** 迁移旧素材集并在任务启动前补齐/验证 RAW 的项目托管工作图。 */
  private static async prepareRawAssetForExecution(
    context: common.Context,
    assetSet: AssetSet,
    asset: WorkflowAsset,
    index: number
  ): Promise<void> {
    if (!rawReleaseReady()) throw new Error('RAW 原片尚未通过发布验证，不能重新执行此素材集');
    asset.sourceWasRaw = true;
    if (asset.rawSourceUri === undefined || asset.rawSourceUri.trim() === '') {
      // schema v1 旧素材把原始 RAW 放在 localUri；首次重校验时原地迁移，不把 RAW 交给多帧引擎。
      if (asset.localUri === '' || !WorkflowCatalogService.isRawExtension(
        AssetSetRepositoryService.parseExtension(AssetSetRepositoryService.parseFileName(asset.localUri))
      )) {
        throw new Error('素材集缺少托管 RAW 原片');
      }
      asset.rawSourceUri = asset.localUri;
      asset.localUri = '';
    }
    if (!fileIo.accessSync(asset.rawSourceUri)) {
      throw new Error('托管 RAW 原片已经丢失');
    }
    const rawStat = fileIo.statSync(asset.rawSourceUri);
    if (rawStat.size <= 0) {
      throw new Error('托管 RAW 原片为空');
    }

    const localMissing = asset.localUri === '' || !fileIo.accessSync(asset.localUri);
    const localStillRaw = !localMissing && WorkflowCatalogService.isRawExtension(
      AssetSetRepositoryService.parseExtension(AssetSetRepositoryService.parseFileName(asset.localUri))
    );
    if (localMissing || localStillRaw) {
      if (localStillRaw && asset.localUri !== asset.rawSourceUri) {
        AssetSetRepositoryService.removeFileIfPresent(asset.localUri);
      }
      const developed = await AssetSetRepositoryService.developRawIntermediate(
        context,
        AssetSetRepositoryService.getPayloadDirectory(context, assetSet.assetSetId),
        asset,
        index
      );
      const dimensions = await AssetSetRepositoryService.readDecodableDimensions(developed.path);
      if (dimensions.width <= 0 || dimensions.height <= 0) {
        AssetSetRepositoryService.removeFileIfPresent(developed.path);
        throw new Error('RAW 中间图无法由 ImageKit 解码');
      }
      asset.localUri = developed.path;
      asset.sizeBytes = developed.bytesWritten;
      asset.pixelWidth = dimensions.width;
      asset.pixelHeight = dimensions.height;
      asset.rawDevelopedFormat = developed.actualFormat;
      asset.rawDevelopedBitsPerChannel = developed.outputBitsPerChannel;
      if (developed.warnings.length > 0) {
        asset.diagnostics.push(AssetSetRepositoryService.diagnostic(
          'warning', 'asset', 'RAW_DEVELOPMENT_WARNING', asset.assetId,
          `${asset.displayName} 的 RAW 工作图已重新生成`, developed.warnings.join('；')
        ));
      }
    }
    asset.isRaw = false;
  }

  /** getImageInfo 之外再做一次真实 RGBA 缩略解码，避免只读到容器头就把损坏素材放进审阅。 */
  private static async readDecodableDimensions(path: string): Promise<AssetDimensions> {
    let openedFile: fileIo.File | undefined = undefined;
    let source: image.ImageSource | undefined = undefined;
    let pixelMap: image.PixelMap | undefined = undefined;
    try {
      openedFile = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      source = image.createImageSource(openedFile.fd);
      if (source === undefined) {
        return { width: 0, height: 0 };
      }
      const info = await source.getImageInfo(0) as AssetImageInfo;
      if (info.size.width <= 0 || info.size.height <= 0) {
        return { width: 0, height: 0 };
      }
      const probeSize = AssetSetRepositoryService.fitProbeSize(info.size.width, info.size.height);
      pixelMap = await source.createPixelMap({
        desiredSize: probeSize,
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: false
      });
      const decodedInfo = await pixelMap.getImageInfo() as AssetImageInfo;
      if (decodedInfo.size.width <= 0 || decodedInfo.size.height <= 0) {
        return { width: 0, height: 0 };
      }
      const probeBuffer = new ArrayBuffer(decodedInfo.size.width * decodedInfo.size.height * 4);
      await pixelMap.readPixelsToBuffer(probeBuffer);
      return {
        width: Math.max(0, info.size.width),
        height: Math.max(0, info.size.height)
      };
    } catch (_error) {
      return { width: 0, height: 0 };
    } finally {
      if (pixelMap !== undefined) {
        try {
          await pixelMap.release();
        } catch (_releaseError) {
        }
      }
      if (source !== undefined) {
        try {
          await source.release();
        } catch (_releaseError) {
        }
      }
      if (openedFile !== undefined) {
        try {
          fileIo.closeSync(openedFile);
        } catch (_closeError) {
        }
      }
    }
  }

  private static fitProbeSize(width: number, height: number): AssetDimensions {
    if (width >= height) {
      return {
        width: Math.min(DECODE_PROBE_LONG_EDGE, width),
        height: Math.max(1, Math.round(height * Math.min(DECODE_PROBE_LONG_EDGE, width) / width))
      };
    }
    return {
      width: Math.max(1, Math.round(width * Math.min(DECODE_PROBE_LONG_EDGE, height) / height)),
      height: Math.min(DECODE_PROBE_LONG_EDGE, height)
    };
  }

  private static appendDimensionDiagnostics(assetSet: AssetSet, includedOnly: boolean): void {
    const contract = WorkflowCatalogService.getContract(assetSet.workflowKind);
    if (contract.allowMixedDimensions) {
      return;
    }
    const frames = AssetSetRepositoryService.workflowFrames(assetSet, includedOnly);
    const mismatch = findWorkflowDimensionMismatch(frames);
    if (mismatch !== undefined) {
      const subject = assetSet.workflowKind === 'timelapse' ? '延时序列' : '所选素材';
      assetSet.diagnostics.push(AssetSetRepositoryService.diagnostic(
        'error', 'asset-set', 'DIMENSIONS_MISMATCH', assetSet.assetSetId,
        `${subject}的像素尺寸不一致：基准为 ${mismatch.expectedWidth} × ${mismatch.expectedHeight}，` +
        `检测到 ${mismatch.actualWidth} × ${mismatch.actualHeight}`,
        assetSet.workflowKind === 'timelapse'
          ? '请在素材审阅前统一所有帧的像素尺寸；任务未进入混合或编码阶段。'
          : '使用同一机位和画幅的原始序列，或先统一尺寸。'
      ));
    }
  }

  private static appendSelectionCountDiagnostic(assetSet: AssetSet): void {
    const contract = WorkflowCatalogService.getContract(assetSet.workflowKind);
    let count = 0;
    for (let index = 0; index < assetSet.assets.length; index += 1) {
      if (assetSet.assets[index].included && assetSet.assets[index].state === 'available') {
        count += 1;
      }
    }
    if (count < contract.minimumAssetCount || count > contract.maximumAssetCount) {
      assetSet.diagnostics.push(AssetSetRepositoryService.diagnostic(
        'error', 'asset-set', 'SELECTION_COUNT_OUT_OF_RANGE', assetSet.assetSetId,
        `${contract.displayName}当前有 ${count} 张可用参与素材，需要 ${contract.minimumAssetCount} 到 ` +
        `${contract.maximumAssetCount} 张`,
        '返回素材审阅，排除坏片或补充足够数量的可解码素材。'
      ));
    }
  }

  private static workflowFrames(assetSet: AssetSet, includedOnly: boolean): WorkflowFrameDimensions[] {
    const frames: WorkflowFrameDimensions[] = [];
    for (let index = 0; index < assetSet.assets.length; index += 1) {
      const asset = assetSet.assets[index];
      frames.push({
        assetId: asset.assetId,
        available: asset.state === 'available' && (!includedOnly || asset.included),
        width: asset.pixelWidth,
        height: asset.pixelHeight
      });
    }
    return frames;
  }

  private static isCurrentSelectionValid(assetSet: AssetSet): boolean {
    const contract = WorkflowCatalogService.getContract(assetSet.workflowKind);
    return isWorkflowSelectionValid(
      AssetSetRepositoryService.workflowFrames(assetSet, true),
      contract.minimumAssetCount,
      contract.maximumAssetCount,
      contract.allowMixedDimensions
    );
  }

  private static appendChildDiagnostics(assetSet: AssetSet): void {
    for (let assetIndex = 0; assetIndex < assetSet.assets.length; assetIndex++) {
      const childDiagnostics = assetSet.assets[assetIndex].diagnostics;
      for (let diagnosticIndex = 0; diagnosticIndex < childDiagnostics.length; diagnosticIndex++) {
        assetSet.diagnostics.push(childDiagnostics[diagnosticIndex]);
      }
    }
  }

  private static keepSetLevelDiagnostics(diagnostics: WorkflowDiagnostic[]): WorkflowDiagnostic[] {
    const kept: WorkflowDiagnostic[] = [];
    for (let index = 0; index < diagnostics.length; index++) {
      if (diagnostics[index].scope === 'asset-set' &&
        (diagnostics[index].code === 'ASSET_LIMIT_EXCEEDED' ||
          diagnostics[index].code === 'ASSET_COUNT_OUT_OF_RANGE')) {
        kept.push(diagnostics[index]);
      }
    }
    return kept;
  }

  private static keepAssetAnalysisDiagnostics(diagnostics: WorkflowDiagnostic[]): WorkflowDiagnostic[] {
    return diagnostics.filter((item: WorkflowDiagnostic): boolean =>
      item.code === 'QUALITY_ANALYSIS_UNAVAILABLE' || item.code === 'LOW_QUALITY_SCORE' ||
      item.code === 'HIGHLIGHT_CLIPPING' || item.code === 'HIGH_NOISE' ||
      item.code === 'RAW_DEVELOPMENT_WARNING');
  }

  private static hasMissingAnalysis(assetSet: AssetSet): boolean {
    for (let index = 0; index < assetSet.assets.length; index += 1) {
      const asset = assetSet.assets[index];
      if (asset.state === 'available' && asset.qualityAnalysis === undefined) {
        return true;
      }
    }
    return false;
  }

  private static writeAssetSet(context: common.Context, assetSet: AssetSet): void {
    const path = AssetSetRepositoryService.getAssetSetPath(context, assetSet.assetSetId);
    AssetSetRepositoryService.atomicWrite(path, JSON.stringify(assetSet, null, 2));
    if (AssetSetRepositoryService.readAssetSet(path, assetSet.assetSetId) === undefined) {
      throw new Error('素材集保存后校验失败');
    }
  }

  private static readAssetSet(path: string, expectedId?: string): AssetSet | undefined {
    if (!fileIo.accessSync(path)) {
      return undefined;
    }
    try {
      const assetSet = JSON.parse(fileIo.readTextSync(path)) as AssetSet;
      AssetSetRepositoryService.normalizeAssetSet(assetSet);
      if (!AssetSetRepositoryService.isValidAssetSet(assetSet)) {
        return undefined;
      }
      if (expectedId !== undefined && assetSet.assetSetId !== expectedId) {
        return undefined;
      }
      return AssetSetRepositoryService.copy(assetSet);
    } catch (_error) {
      return undefined;
    }
  }

  private static isValidAssetSet(assetSet: AssetSet): boolean {
    if (assetSet === undefined || assetSet === null || assetSet.kind !== LUMEN_ASSET_SET_FILE_KIND ||
      assetSet.schemaVersion !== LUMEN_WORKFLOW_SCHEMA_VERSION ||
      !AssetSetRepositoryService.isSafeId(assetSet.assetSetId) ||
      typeof assetSet.name !== 'string' || assetSet.name.trim() === '' ||
      !AssetSetRepositoryService.isTimestamp(assetSet.createdAt) ||
      !AssetSetRepositoryService.isTimestamp(assetSet.updatedAt) ||
      (assetSet.state !== 'valid' && assetSet.state !== 'invalid') || !Array.isArray(assetSet.assets) ||
      (assetSet.reviewState !== 'pending' && assetSet.reviewState !== 'confirmed') ||
      !Array.isArray(assetSet.diagnostics) || !Number.isFinite(assetSet.analysisVersion) ||
      typeof assetSet.recommendedReferenceAssetId !== 'string' ||
      (assetSet.recommendedGroupId !== undefined &&
        (typeof assetSet.recommendedGroupId !== 'string' ||
          !/^group-[1-9][0-9]*$/.test(assetSet.recommendedGroupId))) ||
      (assetSet.groupingRecommendationSummary !== undefined &&
        typeof assetSet.groupingRecommendationSummary !== 'string')) {
      return false;
    }
    try {
      const contract = WorkflowCatalogService.getContract(assetSet.workflowKind);
      if (contract.workflowKind !== assetSet.workflowKind) {
        return false;
      }
    } catch (_error) {
      return false;
    }
    for (let index = 0; index < assetSet.assets.length; index++) {
      const asset = assetSet.assets[index];
      if (asset === undefined || asset === null || !AssetSetRepositoryService.isSafeId(asset.assetId) ||
        typeof asset.sourceUri !== 'string' || typeof asset.localUri !== 'string' ||
        typeof asset.displayName !== 'string' || typeof asset.extension !== 'string' ||
        !Number.isFinite(asset.sizeBytes) || asset.sizeBytes < 0 ||
        !Number.isFinite(asset.modifiedTimeSeconds) || !Number.isFinite(asset.pixelWidth) ||
        !Number.isFinite(asset.pixelHeight) || typeof asset.isRaw !== 'boolean' ||
        (asset.sourceWasRaw !== undefined && typeof asset.sourceWasRaw !== 'boolean') ||
        (asset.milkyWayRole !== undefined && asset.milkyWayRole !== 'both' &&
          asset.milkyWayRole !== 'sky' && asset.milkyWayRole !== 'ground') ||
        typeof asset.included !== 'boolean' || !Array.isArray(asset.diagnostics) ||
        (asset.state !== 'available' && asset.state !== 'unsupported' && asset.state !== 'unreadable' &&
          asset.state !== 'duplicate' && asset.state !== 'missing') ||
        (asset.state === 'available' && asset.localUri.trim() === '') ||
        (asset.rawSourceUri !== undefined &&
          (typeof asset.rawSourceUri !== 'string' || asset.rawSourceUri.trim() === '')) ||
        (asset.rawDevelopedFormat !== undefined && asset.rawDevelopedFormat !== 'PNG' &&
          asset.rawDevelopedFormat !== 'TIFF') ||
        (asset.rawDevelopedBitsPerChannel !== undefined &&
          (!Number.isFinite(asset.rawDevelopedBitsPerChannel) || asset.rawDevelopedBitsPerChannel < 1)) ||
        (asset.state === 'available' && asset.sourceWasRaw === true && !asset.isRaw &&
          (asset.rawSourceUri === undefined || asset.rawDevelopedFormat === undefined)) ||
        (asset.qualityAnalysis !== undefined &&
          !AssetSetRepositoryService.isValidQualityAnalysis(asset.qualityAnalysis)) ||
        (asset.captureMetadata !== undefined &&
          !AssetSetRepositoryService.isValidCaptureMetadata(asset.captureMetadata)) ||
        (asset.groupingRecommendation !== undefined &&
          !AssetSetRepositoryService.isValidGroupingRecommendation(asset.groupingRecommendation))) {
        return false;
      }
    }
    if (assetSet.recommendedReferenceAssetId !== '') {
      let referenceExists = false;
      for (let index = 0; index < assetSet.assets.length; index += 1) {
        if (assetSet.assets[index].assetId === assetSet.recommendedReferenceAssetId) {
          referenceExists = true;
          break;
        }
      }
      if (!referenceExists) {
        return false;
      }
    }
    if (assetSet.recommendedGroupId !== undefined) {
      let groupExists = false;
      for (let index = 0; index < assetSet.assets.length; index += 1) {
        if (assetSet.assets[index].groupingRecommendation?.groupId === assetSet.recommendedGroupId) {
          groupExists = true;
          break;
        }
      }
      if (!groupExists) {
        return false;
      }
    }
    return true;
  }

  private static isValidQualityAnalysis(analysis: WorkflowAssetQualityAnalysis): boolean {
    if (analysis === undefined || analysis === null || !Number.isFinite(analysis.analysisVersion) ||
      analysis.analysisVersion < 1 || (analysis.status !== 'analyzed' && analysis.status !== 'unavailable') ||
      !Number.isFinite(analysis.meanLuminance) || !Number.isFinite(analysis.contrast) ||
      !Number.isFinite(analysis.sharpness) || !Number.isFinite(analysis.shadowClippingRatio) ||
      !Number.isFinite(analysis.highlightClippingRatio) || !Number.isFinite(analysis.qualityScore) ||
      !AssetSetRepositoryService.isTimestamp(analysis.evaluatedAt)) {
      return false;
    }
    if (analysis.meanLuminance < 0 || analysis.meanLuminance > 1 || analysis.contrast < 0 ||
      analysis.sharpness < 0 || analysis.shadowClippingRatio < 0 || analysis.shadowClippingRatio > 1 ||
      analysis.highlightClippingRatio < 0 || analysis.highlightClippingRatio > 1 ||
      analysis.qualityScore < 0 || analysis.qualityScore > 100) {
      return false;
    }
    if ((analysis.noiseLevel !== undefined &&
      (!Number.isFinite(analysis.noiseLevel) || analysis.noiseLevel < 0 || analysis.noiseLevel > 1)) ||
      (analysis.reasonCodes !== undefined && (!Array.isArray(analysis.reasonCodes) ||
        !analysis.reasonCodes.every((code: string): boolean =>
          code === 'low-score' || code === 'low-sharpness' || code === 'high-noise' ||
          code === 'shadow-clipping' || code === 'highlight-clipping' ||
          code === 'underexposed' || code === 'overexposed'))) ||
      (analysis.visualSignature !== undefined && (!Array.isArray(analysis.visualSignature) ||
        analysis.visualSignature.length !== 9 ||
        !analysis.visualSignature.every((value: number): boolean =>
          Number.isFinite(value) && value >= 0 && value <= 1)))) {
      return false;
    }
    return analysis.unavailableReason === undefined || typeof analysis.unavailableReason === 'string';
  }

  private static isValidCaptureMetadata(metadata: WorkflowCaptureMetadata): boolean {
    const values: (number | undefined)[] = [metadata.capturedAtMs, metadata.exposureSeconds,
      metadata.focalLengthMm, metadata.aperture, metadata.iso];
    for (let index = 0; index < values.length; index += 1) {
      if (values[index] !== undefined && (!Number.isFinite(values[index]) || (values[index] as number) <= 0)) {
        return false;
      }
    }
    return true;
  }

  private static isValidGroupingRecommendation(recommendation: WorkflowAssetGroupingRecommendation): boolean {
    return typeof recommendation.groupId === 'string' && /^group-[1-9][0-9]*$/.test(recommendation.groupId) &&
      Number.isInteger(recommendation.groupNumber) && recommendation.groupNumber > 0 &&
      typeof recommendation.reason === 'string' && recommendation.reason.trim() !== '';
  }

  private static normalizeAssetSet(assetSet: AssetSet): void {
    if (assetSet.reviewState !== 'pending' && assetSet.reviewState !== 'confirmed') {
      assetSet.reviewState = 'confirmed';
    }
    if (!Number.isFinite(assetSet.analysisVersion)) {
      assetSet.analysisVersion = 0;
    }
    if (typeof assetSet.recommendedReferenceAssetId !== 'string') {
      assetSet.recommendedReferenceAssetId = '';
    }
    if (!Array.isArray(assetSet.assets)) {
      return;
    }
    for (let index = 0; index < assetSet.assets.length; index += 1) {
      const asset = assetSet.assets[index];
      if (asset !== undefined && asset !== null) {
        if (typeof asset.included !== 'boolean') {
          asset.included = asset.state === 'available';
        }
        if (typeof asset.sourceWasRaw !== 'boolean') {
          asset.sourceWasRaw = asset.isRaw === true;
        }
        if (assetSet.workflowKind === 'milky-way-star-reduction' &&
          asset.milkyWayRole !== 'sky' && asset.milkyWayRole !== 'ground') {
          asset.milkyWayRole = 'both';
        }
      }
    }
  }

  private static atomicWrite(path: string, content: string): void {
    const temporaryPath = `${path}.tmp-${util.generateRandomUUID()}`;
    let file: fileIo.File | undefined = undefined;
    try {
      file = fileIo.openSync(
        temporaryPath,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      const encoded = new util.TextEncoder('utf-8').encodeInto(content);
      const written = fileIo.writeSync(file.fd, encoded.buffer);
      if (written !== encoded.byteLength) {
        throw new Error(`素材集未完整写入：${written}/${encoded.byteLength} 字节`);
      }
      fileIo.fsyncSync(file.fd);
      fileIo.closeSync(file);
      file = undefined;
      fileIo.moveFileSync(temporaryPath, path, 0);
    } catch (error) {
      if (file !== undefined) {
        try {
          fileIo.closeSync(file);
        } catch (_closeError) {
        }
      }
      if (fileIo.accessSync(temporaryPath)) {
        try {
          fileIo.unlinkSync(temporaryPath);
        } catch (_cleanupError) {
        }
      }
      throw new Error(`素材集写入失败：${AssetSetRepositoryService.formatError(error as Error)}`);
    }
  }

  private static discardPayloadFiles(payloadDirectory: string, assetSet: AssetSet): void {
    AssetSetRepositoryService.removePayloadDirectory(payloadDirectory);
    for (let index = 0; index < assetSet.assets.length; index += 1) {
      const asset = assetSet.assets[index];
      asset.localUri = '';
      asset.rawSourceUri = undefined;
      asset.rawDevelopedFormat = undefined;
      asset.rawDevelopedBitsPerChannel = undefined;
      asset.sizeBytes = 0;
      asset.included = false;
      if (asset.state === 'available') {
        asset.state = 'unreadable';
      }
    }
  }

  private static removePayloadDirectory(payloadDirectory: string): void {
    if (!fileIo.accessSync(payloadDirectory)) {
      return;
    }
    const files = fileIo.listFileSync(payloadDirectory);
    for (let index = 0; index < files.length; index += 1) {
      AssetSetRepositoryService.removeFileIfPresent(`${payloadDirectory}/${files[index]}`);
    }
    try {
      fileIo.rmdirSync(payloadDirectory);
    } catch (_error) {
    }
  }

  private static removeFileIfPresent(path: string): boolean {
    if (path === '' || !fileIo.accessSync(path)) {
      return false;
    }
    try {
      fileIo.unlinkSync(path);
      return true;
    } catch (_error) {
      return false;
    }
  }

  private static ensureDirectories(context: common.Context): void {
    const workflowDirectory = AssetSetRepositoryService.getWorkflowDirectory(context);
    const assetSetDirectory = AssetSetRepositoryService.getAssetSetDirectory(context);
    const assetPayloadDirectory = AssetSetRepositoryService.getAssetPayloadRoot(context);
    const quarantineDirectory = AssetSetRepositoryService.getQuarantineDirectory(context);
    const directories: string[] = [workflowDirectory, assetSetDirectory, assetPayloadDirectory, quarantineDirectory];
    for (let index = 0; index < directories.length; index++) {
      if (!fileIo.accessSync(directories[index])) {
        fileIo.mkdirSync(directories[index]);
      }
    }
  }

  private static getWorkflowDirectory(context: common.Context): string {
    return `${context.filesDir}/${WORKFLOW_DIRECTORY_NAME}`;
  }

  private static getAssetSetDirectory(context: common.Context): string {
    return `${AssetSetRepositoryService.getWorkflowDirectory(context)}/${ASSET_SET_DIRECTORY_NAME}`;
  }

  private static getAssetPayloadRoot(context: common.Context): string {
    return `${AssetSetRepositoryService.getWorkflowDirectory(context)}/${ASSET_PAYLOAD_DIRECTORY_NAME}`;
  }

  private static getPayloadDirectory(context: common.Context, assetSetId: string): string {
    return `${AssetSetRepositoryService.getAssetPayloadRoot(context)}/${assetSetId}`;
  }

  private static getAssetSetPath(context: common.Context, assetSetId: string): string {
    return `${AssetSetRepositoryService.getAssetSetDirectory(context)}/${assetSetId}${ASSET_SET_FILE_SUFFIX}`;
  }

  private static getQuarantineDirectory(context: common.Context): string {
    return `${AssetSetRepositoryService.getWorkflowDirectory(context)}/${QUARANTINE_DIRECTORY_NAME}`;
  }

  private static quarantine(context: common.Context, sourcePath: string, sourceName: string): void {
    if (!fileIo.accessSync(sourcePath)) {
      return;
    }
    const safeName = sourceName.replace(/[\\/:*?"<>|]/g, '-');
    const destination = `${AssetSetRepositoryService.getQuarantineDirectory(context)}/${Date.now()}-${safeName}`;
    try {
      fileIo.moveFileSync(sourcePath, destination, 0);
    } catch (_error) {
    }
  }

  private static resolveName(requestedName: string | undefined, displayName: string, createdAt: string): string {
    if (requestedName !== undefined && requestedName.trim() !== '') {
      return requestedName.trim().substring(0, 80);
    }
    return `${displayName} ${new Date(createdAt).toLocaleString()}`;
  }

  private static parseFileName(uri: string): string {
    let decoded = uri;
    try {
      decoded = decodeURIComponent(uri);
    } catch (_error) {
    }
    const segments = decoded.split('/');
    const name = segments[segments.length - 1];
    return name === '' ? '未命名素材' : name;
  }

  private static parseExtension(name: string): string {
    const dot = name.lastIndexOf('.');
    return dot < 0 || dot === name.length - 1 ? '' : name.substring(dot + 1).toLowerCase();
  }

  private static createManagedFileName(index: number, displayName: string, extension: string): string {
    const base = extension === '' ? displayName : displayName.substring(0, displayName.length - extension.length - 1);
    const safeBase = base.replace(/[\\/:*?"<>|]/g, '-').trim().substring(0, 80) || '素材';
    const suffix = extension === '' ? '' : `.${extension}`;
    return `${index.toString().padStart(4, '0')}-${safeBase}${suffix}`;
  }

  private static hasBlockingReviewSetError(diagnostics: WorkflowDiagnostic[]): boolean {
    for (let index = 0; index < diagnostics.length; index++) {
      const diagnostic = diagnostics[index];
      if (diagnostic.severity === 'error' && diagnostic.scope === 'asset-set' &&
        diagnostic.code !== 'DIMENSIONS_MISMATCH' && diagnostic.code !== 'REVIEW_NOT_CONFIRMED') {
        return true;
      }
    }
    return false;
  }

  private static hasSetError(diagnostics: WorkflowDiagnostic[]): boolean {
    for (let index = 0; index < diagnostics.length; index += 1) {
      if (diagnostics[index].severity === 'error' && diagnostics[index].scope === 'asset-set') {
        return true;
      }
    }
    return false;
  }

  private static hasIncludedAssetError(assetSet: AssetSet): boolean {
    for (let assetIndex = 0; assetIndex < assetSet.assets.length; assetIndex += 1) {
      const asset = assetSet.assets[assetIndex];
      if (!asset.included) {
        continue;
      }
      if (asset.state !== 'available') {
        return true;
      }
      for (let diagnosticIndex = 0; diagnosticIndex < asset.diagnostics.length; diagnosticIndex += 1) {
        if (asset.diagnostics[diagnosticIndex].severity === 'error') {
          return true;
        }
      }
    }
    return false;
  }

  private static firstSelectionError(assetSet: AssetSet): WorkflowDiagnostic | undefined {
    for (let index = 0; index < assetSet.diagnostics.length; index += 1) {
      if (assetSet.diagnostics[index].severity === 'error' && assetSet.diagnostics[index].scope === 'asset-set') {
        return assetSet.diagnostics[index];
      }
    }
    for (let assetIndex = 0; assetIndex < assetSet.assets.length; assetIndex += 1) {
      const asset = assetSet.assets[assetIndex];
      if (!asset.included) {
        continue;
      }
      for (let diagnosticIndex = 0; diagnosticIndex < asset.diagnostics.length; diagnosticIndex += 1) {
        if (asset.diagnostics[diagnosticIndex].severity === 'error') {
          return asset.diagnostics[diagnosticIndex];
        }
      }
    }
    return undefined;
  }

  private static diagnostic(severity: 'info' | 'warning' | 'error', scope: 'asset' | 'asset-set', code: string,
    subjectId: string, message: string, recoverySuggestion: string): WorkflowDiagnostic {
    return {
      id: util.generateRandomUUID(),
      occurredAt: new Date().toISOString(),
      severity,
      scope,
      code,
      subjectId,
      message,
      recoverySuggestion
    };
  }

  private static copy(assetSet: AssetSet): AssetSet {
    return JSON.parse(JSON.stringify(assetSet)) as AssetSet;
  }

  private static assertSafeId(value: string): void {
    if (!AssetSetRepositoryService.isSafeId(value)) {
      throw new Error('素材集 ID 无效');
    }
  }

  private static isSafeId(value: string): boolean {
    if (typeof value !== 'string' || value.length < 1 || value.length > 128 || value === '.' || value === '..') {
      return false;
    }
    for (let index = 0; index < value.length; index++) {
      const code = value.charCodeAt(index);
      const digit = code >= 48 && code <= 57;
      const uppercase = code >= 65 && code <= 90;
      const lowercase = code >= 97 && code <= 122;
      const punctuation = code === 45 || code === 46 || code === 95;
      if (!digit && !uppercase && !lowercase && !punctuation) {
        return false;
      }
    }
    return true;
  }

  private static isTimestamp(value: string): boolean {
    return typeof value === 'string' && value !== '' && Number.isFinite(Date.parse(value));
  }
}
