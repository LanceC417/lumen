import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import {
  AssetSet,
  WorkflowAsset,
  WorkflowCaptureMetadata
} from '../../models/LandscapeWorkflow';
import {
  GroupingCandidate,
  GroupingRecommendationResult,
  parseExifDateTime,
  parseExifNumber,
  recommendAssetGroups,
  sortGroupingCandidateIds
} from './AssetGroupingMath';

interface MetadataSourceHandle {
  file: fileIo.File;
  source: image.ImageSource;
}

/** 读取真实文件元数据并生成不自动剔除素材的本地分组建议。 */
export class AssetGroupingRecommendationService {
  static async analyze(assetSet: AssetSet): Promise<void> {
    const candidates: GroupingCandidate[] = [];
    for (let index = 0; index < assetSet.assets.length; index += 1) {
      const asset = assetSet.assets[index];
      if (asset.state !== 'available') {
        continue;
      }
      const metadataPath = asset.rawSourceUri === undefined ? asset.localUri : asset.rawSourceUri;
      asset.captureMetadata = await AssetGroupingRecommendationService.readCaptureMetadata(metadataPath);
      candidates.push({
        assetId: asset.assetId,
        originalIndex: index,
        modifiedTimeSeconds: asset.modifiedTimeSeconds,
        width: asset.pixelWidth,
        height: asset.pixelHeight,
        metadata: asset.captureMetadata,
        visualSignature: asset.qualityAnalysis?.visualSignature
      });
    }
    const result = recommendAssetGroups(candidates, assetSet.workflowKind);
    AssetGroupingRecommendationService.applyResult(assetSet, result);
    AssetGroupingRecommendationService.applyCaptureOrder(assetSet, sortGroupingCandidateIds(candidates));
  }

  /**
   * 多帧算法与延时输出都需要稳定的拍摄顺序。可用素材按真实拍摄时间排列；
   * 损坏或不支持的素材保留在末尾供用户查看，审阅页仍允许拖动覆盖该建议。
   */
  private static applyCaptureOrder(assetSet: AssetSet, orderedAssetIds: string[]): void {
    const ordered: WorkflowAsset[] = [];
    for (let idIndex = 0; idIndex < orderedAssetIds.length; idIndex += 1) {
      const asset = AssetGroupingRecommendationService.findAsset(assetSet.assets, orderedAssetIds[idIndex]);
      if (asset !== undefined) {
        ordered.push(asset);
      }
    }
    for (let index = 0; index < assetSet.assets.length; index += 1) {
      if (ordered.findIndex((item: WorkflowAsset): boolean => item.assetId === assetSet.assets[index].assetId) < 0) {
        ordered.push(assetSet.assets[index]);
      }
    }
    assetSet.assets = ordered;
  }

  private static applyResult(assetSet: AssetSet, result: GroupingRecommendationResult): void {
    assetSet.recommendedGroupId = result.recommendedGroupId;
    assetSet.groupingRecommendationSummary = result.summary;
    for (let index = 0; index < result.assignments.length; index += 1) {
      const assignment = result.assignments[index];
      const asset = AssetGroupingRecommendationService.findAsset(assetSet.assets, assignment.assetId);
      if (asset !== undefined) {
        asset.groupingRecommendation = {
          groupId: assignment.groupId,
          groupNumber: assignment.groupNumber,
          reason: assignment.reason
        };
      }
    }
  }

  private static findAsset(assets: WorkflowAsset[], assetId: string): WorkflowAsset | undefined {
    for (let index = 0; index < assets.length; index += 1) {
      if (assets[index].assetId === assetId) {
        return assets[index];
      }
    }
    return undefined;
  }

  private static async readCaptureMetadata(path: string): Promise<WorkflowCaptureMetadata> {
    const metadata: WorkflowCaptureMetadata = {};
    if (path.trim() === '') {
      return metadata;
    }
    let handle: MetadataSourceHandle | undefined = undefined;
    try {
      handle = AssetGroupingRecommendationService.openSource(path);
      const capturedAtMs = parseExifDateTime(await AssetGroupingRecommendationService.readProperty(
        handle.source, image.PropertyKey.DATE_TIME_ORIGINAL
      ));
      const exposureSeconds = parseExifNumber(await AssetGroupingRecommendationService.readProperty(
        handle.source, image.PropertyKey.EXPOSURE_TIME
      ));
      const focalLengthMm = parseExifNumber(await AssetGroupingRecommendationService.readProperty(
        handle.source, image.PropertyKey.FOCAL_LENGTH
      ));
      const aperture = parseExifNumber(await AssetGroupingRecommendationService.readProperty(
        handle.source, image.PropertyKey.F_NUMBER
      ));
      const iso = parseExifNumber(await AssetGroupingRecommendationService.readProperty(
        handle.source, image.PropertyKey.ISO_SPEED_RATINGS
      ));
      if (capturedAtMs !== undefined) metadata.capturedAtMs = capturedAtMs;
      if (exposureSeconds !== undefined && exposureSeconds > 0) metadata.exposureSeconds = exposureSeconds;
      if (focalLengthMm !== undefined && focalLengthMm > 0) metadata.focalLengthMm = focalLengthMm;
      if (aperture !== undefined && aperture > 0) metadata.aperture = aperture;
      if (iso !== undefined && iso > 0) metadata.iso = iso;
    } catch (_error) {
      // 缺少 EXIF 时仍用文件时间和真实像素指纹提供保守建议。
    } finally {
      if (handle !== undefined) {
        await AssetGroupingRecommendationService.closeSource(handle);
      }
    }
    return metadata;
  }

  private static openSource(path: string): MetadataSourceHandle {
    let opened: fileIo.File | undefined = undefined;
    try {
      opened = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      const source = image.createImageSource(opened.fd);
      if (source === undefined) {
        throw new Error('无法读取照片信息');
      }
      return { file: opened, source };
    } catch (error) {
      if (opened !== undefined) {
        try {
          fileIo.closeSync(opened);
        } catch (_closeError) {
        }
      }
      throw new Error((error as Error).message);
    }
  }

  private static async readProperty(source: image.ImageSource, key: image.PropertyKey): Promise<string> {
    try {
      return (await source.getImageProperty(key)).trim();
    } catch (_error) {
      return '';
    }
  }

  private static async closeSource(handle: MetadataSourceHandle): Promise<void> {
    try {
      await handle.source.release();
    } catch (_error) {
    }
    try {
      fileIo.closeSync(handle.file);
    } catch (_error) {
    }
  }
}
