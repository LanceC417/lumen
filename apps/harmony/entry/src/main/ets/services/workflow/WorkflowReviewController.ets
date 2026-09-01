import { WorkflowAsset } from '../../models/LandscapeWorkflow';
import {
  bestWorkflowReviewReferenceId,
  nextWorkflowMilkyWayRole,
  workflowMilkyWayRoleLabel,
  workflowReviewMoveTargetIndex,
  workflowReviewRecommendedGroupDecision
} from './WorkflowReviewMath';

/** 页面应用一次素材审阅动作后的完整响应式状态。 */
export interface WorkflowReviewMutation {
  assets: WorkflowAsset[];
  referenceAssetId: string;
  message: string;
}

/**
 * 工作流素材审阅控制器。
 *
 * 纯判定在 WorkflowReviewMath 中；这里仅负责复制完整领域对象并应用动作。
 * 明确逐字段复制是为了替代 JSON 深拷贝：以后模型新增 Date、undefined 或特殊数值时不会静默损坏。
 */
export class WorkflowReviewController {
  private static copyAsset(asset: WorkflowAsset): WorkflowAsset {
    const copy: WorkflowAsset = {
      assetId: asset.assetId,
      sourceUri: asset.sourceUri,
      localUri: asset.localUri,
      displayName: asset.displayName,
      extension: asset.extension,
      sizeBytes: asset.sizeBytes,
      modifiedTimeSeconds: asset.modifiedTimeSeconds,
      pixelWidth: asset.pixelWidth,
      pixelHeight: asset.pixelHeight,
      isRaw: asset.isRaw,
      state: asset.state,
      included: asset.included,
      diagnostics: asset.diagnostics.slice()
    };
    if (asset.sourceWasRaw !== undefined) copy.sourceWasRaw = asset.sourceWasRaw;
    if (asset.rawSourceUri !== undefined) copy.rawSourceUri = asset.rawSourceUri;
    if (asset.rawDevelopedFormat !== undefined) copy.rawDevelopedFormat = asset.rawDevelopedFormat;
    if (asset.rawDevelopedBitsPerChannel !== undefined) {
      copy.rawDevelopedBitsPerChannel = asset.rawDevelopedBitsPerChannel;
    }
    if (asset.userRating !== undefined) copy.userRating = asset.userRating;
    if (asset.milkyWayRole !== undefined) copy.milkyWayRole = asset.milkyWayRole;
    if (asset.qualityAnalysis !== undefined) copy.qualityAnalysis = asset.qualityAnalysis;
    if (asset.captureMetadata !== undefined) copy.captureMetadata = asset.captureMetadata;
    if (asset.groupingRecommendation !== undefined) copy.groupingRecommendation = asset.groupingRecommendation;
    return copy;
  }

  private static copyAssets(assets: WorkflowAsset[]): WorkflowAsset[] {
    const result: WorkflowAsset[] = [];
    for (let index = 0; index < assets.length; index += 1) {
      result.push(WorkflowReviewController.copyAsset(assets[index]));
    }
    return result;
  }

  static applyRecommendedGroup(assets: WorkflowAsset[], groupId: string): WorkflowReviewMutation {
    const decision = workflowReviewRecommendedGroupDecision(assets, groupId);
    const next = WorkflowReviewController.copyAssets(assets);
    for (let index = 0; index < next.length; index += 1) {
      next[index].included = decision.includedIds.indexOf(next[index].assetId) >= 0;
    }
    return {
      assets: next,
      referenceAssetId: decision.referenceAssetId,
      message: `已采用建议组，共 ${decision.includedIds.length} 张；仍可逐张增减`
    };
  }

  static toggleAsset(assets: WorkflowAsset[], assetId: string, referenceAssetId: string): WorkflowReviewMutation {
    const next = WorkflowReviewController.copyAssets(assets);
    let excludedReference = false;
    for (let index = 0; index < next.length; index += 1) {
      if (next[index].assetId === assetId && next[index].state === 'available') {
        next[index].included = !next[index].included;
        excludedReference = !next[index].included && assetId === referenceAssetId;
        break;
      }
    }
    const includedIds: string[] = [];
    for (let index = 0; index < next.length; index += 1) {
      if (next[index].included && next[index].state === 'available') includedIds.push(next[index].assetId);
    }
    return {
      assets: next,
      referenceAssetId: excludedReference ? bestWorkflowReviewReferenceId(next, includedIds) : referenceAssetId,
      message: ''
    };
  }

  /** 星级只记录用户选择，不自动排除素材，也不篡改自动质量分析结果。 */
  static setRating(assets: WorkflowAsset[], assetId: string, rating: number,
    referenceAssetId: string): WorkflowReviewMutation {
    const next = WorkflowReviewController.copyAssets(assets);
    const normalized = Math.max(0, Math.min(5, Math.round(rating)));
    for (let index = 0; index < next.length; index += 1) {
      if (next[index].assetId !== assetId) continue;
      next[index].userRating = next[index].userRating === normalized ? 0 : normalized;
      return {
        assets: next,
        referenceAssetId,
        message: next[index].userRating === 0 ? `已清除 ${next[index].displayName} 的评分` :
          `${next[index].displayName}：${next[index].userRating} 星`
      };
    }
    return { assets, referenceAssetId, message: '' };
  }

  static chooseReference(assets: WorkflowAsset[], assetId: string, milkyWay: boolean,
    referenceAssetId: string): WorkflowReviewMutation {
    const next = WorkflowReviewController.copyAssets(assets);
    for (let index = 0; index < next.length; index += 1) {
      if (next[index].assetId === assetId && next[index].included) {
        if (milkyWay) next[index].milkyWayRole = 'both';
        return { assets: next, referenceAssetId: assetId, message: '' };
      }
    }
    return { assets, referenceAssetId, message: '' };
  }

  static cycleMilkyWayRole(assets: WorkflowAsset[], assetId: string,
    referenceAssetId: string): WorkflowReviewMutation {
    if (assetId === referenceAssetId) {
      return {
        assets,
        referenceAssetId,
        message: '参考帧需要同时包含星空与地景；可先选择另一张参考帧'
      };
    }
    const next = WorkflowReviewController.copyAssets(assets);
    for (let index = 0; index < next.length; index += 1) {
      if (next[index].assetId !== assetId || !next[index].included) continue;
      next[index].milkyWayRole = nextWorkflowMilkyWayRole(next[index].milkyWayRole);
      return {
        assets: next,
        referenceAssetId,
        message: `${next[index].displayName} 参与${workflowMilkyWayRoleLabel(next[index].milkyWayRole)}坐标`
      };
    }
    return { assets, referenceAssetId, message: '' };
  }

  static moveAsset(assets: WorkflowAsset[], assetId: string, direction: number,
    referenceAssetId: string): WorkflowReviewMutation {
    const next = WorkflowReviewController.copyAssets(assets);
    let sourceIndex = -1;
    for (let index = 0; index < next.length; index += 1) {
      if (next[index].assetId === assetId) {
        sourceIndex = index;
        break;
      }
    }
    const targetIndex = workflowReviewMoveTargetIndex(next.length, sourceIndex, direction);
    if (sourceIndex < 0 || sourceIndex === targetIndex) return { assets, referenceAssetId, message: '' };
    const moving = next[sourceIndex];
    next.splice(sourceIndex, 1);
    next.splice(targetIndex, 0, moving);
    return { assets: next, referenceAssetId, message: `已调整顺序：${moving.displayName}` };
  }
}
