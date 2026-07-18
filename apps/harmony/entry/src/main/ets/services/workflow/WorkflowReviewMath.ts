/**
 * 工作流素材审阅的纯判定规则。
 *
 * 这里不导入 .ets 领域模型，确保 CI 可以直接运行规则测试。字段采用最小结构定义，
 * 页面和控制器传入完整 WorkflowAsset 时会通过结构类型兼容，不会复制另一套领域模型。
 */

export type WorkflowReviewRole = 'both' | 'sky' | 'ground';

export interface WorkflowReviewQuality {
  status: 'analyzed' | 'unavailable';
  qualityScore: number;
  sharpness: number;
  noiseLevel?: number;
  shadowClippingRatio: number;
  highlightClippingRatio: number;
  reasonCodes?: string[];
}

export interface WorkflowReviewAssetLike {
  assetId: string;
  displayName: string;
  state: string;
  included: boolean;
  milkyWayRole?: WorkflowReviewRole;
  qualityAnalysis?: WorkflowReviewQuality;
  captureMetadata?: {
    capturedAtMs?: number;
    exposureSeconds?: number;
    focalLengthMm?: number;
  };
  groupingRecommendation?: {
    groupId: string;
    groupNumber: number;
  };
}

export interface WorkflowReviewSelectionDecision {
  includedIds: string[];
  referenceAssetId: string;
}

export function workflowReviewIncludedIds(assets: WorkflowReviewAssetLike[]): string[] {
  const ids: string[] = [];
  for (let index = 0; index < assets.length; index += 1) {
    if (assets[index].included && assets[index].state === 'available') ids.push(assets[index].assetId);
  }
  return ids;
}

export function workflowReviewRecommendedGroupSize(assets: WorkflowReviewAssetLike[], groupId: string): number {
  if (groupId === '') return 0;
  let count = 0;
  for (let index = 0; index < assets.length; index += 1) {
    if (assets[index].state === 'available' && assets[index].groupingRecommendation?.groupId === groupId) count += 1;
  }
  return count;
}

function qualityScore(asset: WorkflowReviewAssetLike): number {
  const analysis = asset.qualityAnalysis;
  return analysis === undefined || analysis.status !== 'analyzed' ? 0 : analysis.qualityScore;
}

/** 在指定候选集合中选质量分最高的参考帧；质量不可用时仍保持稳定的原始顺序。 */
export function bestWorkflowReviewReferenceId(assets: WorkflowReviewAssetLike[], includedIds: string[]): string {
  let bestId = '';
  let bestScore = -1;
  for (let index = 0; index < assets.length; index += 1) {
    if (includedIds.indexOf(assets[index].assetId) < 0) continue;
    const score = qualityScore(assets[index]);
    if (score > bestScore) {
      bestScore = score;
      bestId = assets[index].assetId;
    }
  }
  return bestId;
}

export function workflowReviewRecommendedGroupDecision(assets: WorkflowReviewAssetLike[], groupId: string):
  WorkflowReviewSelectionDecision {
  const includedIds: string[] = [];
  for (let index = 0; index < assets.length; index += 1) {
    if (assets[index].state === 'available' && assets[index].groupingRecommendation?.groupId === groupId) {
      includedIds.push(assets[index].assetId);
    }
  }
  return {
    includedIds,
    referenceAssetId: bestWorkflowReviewReferenceId(assets, includedIds)
  };
}

export function workflowReviewQualityLabel(asset: WorkflowReviewAssetLike): string {
  const facts: string[] = [];
  if (asset.groupingRecommendation !== undefined) facts.push(`建议组 ${asset.groupingRecommendation.groupNumber}`);
  const metadata = asset.captureMetadata;
  if (metadata?.capturedAtMs !== undefined) {
    const captured = new Date(metadata.capturedAtMs);
    facts.push(`${captured.getHours().toString().padStart(2, '0')}:${
      captured.getMinutes().toString().padStart(2, '0')}:${captured.getSeconds().toString().padStart(2, '0')}`);
  }
  if (metadata?.exposureSeconds !== undefined) {
    facts.push(metadata.exposureSeconds >= 1 ? `${metadata.exposureSeconds.toFixed(1)}s` :
      `1/${Math.max(1, Math.round(1 / metadata.exposureSeconds))}s`);
  }
  if (metadata?.focalLengthMm !== undefined) facts.push(`${Math.round(metadata.focalLengthMm)}mm`);
  const prefix = facts.length === 0 ? '' : `${facts.join(' · ')} · `;
  const analysis = asset.qualityAnalysis;
  if (analysis === undefined || analysis.status !== 'analyzed') {
    return `${prefix}质量分析不可用，可手动决定是否参与`;
  }
  const reasons: string[] = [];
  const codes = analysis.reasonCodes ?? [];
  if (codes.indexOf('low-sharpness') >= 0) reasons.push('清晰度偏低');
  if (codes.indexOf('high-noise') >= 0) reasons.push('噪声偏高');
  if (codes.indexOf('underexposed') >= 0 || codes.indexOf('overexposed') >= 0) reasons.push('曝光偏离');
  if (codes.indexOf('shadow-clipping') >= 0 || codes.indexOf('highlight-clipping') >= 0) reasons.push('存在剪切');
  const clipped = Math.round((analysis.shadowClippingRatio + analysis.highlightClippingRatio) * 100);
  return `${prefix}评分 ${Math.round(analysis.qualityScore)} · 清晰度 ${Math.round(analysis.sharpness * 100)} · ` +
    `噪声 ${Math.round((analysis.noiseLevel ?? 0) * 100)}% · 剪切 ${clipped}%${
      reasons.length === 0 ? '' : ` · ${reasons.slice(0, 2).join('、')}`}`;
}

export function workflowMilkyWayRoleLabel(role: WorkflowReviewRole | undefined): string {
  return role === 'sky' ? '星空' : role === 'ground' ? '地景' : '天地';
}

export function nextWorkflowMilkyWayRole(role: WorkflowReviewRole | undefined): WorkflowReviewRole {
  return role === 'sky' ? 'ground' : role === 'ground' ? 'both' : 'sky';
}

/** 银河审阅除数量外，还要求天空、地景都存在且参考帧同时覆盖二者。 */
export function workflowReviewCanStart(assets: WorkflowReviewAssetLike[], referenceAssetId: string,
  minimumCount: number, maximumCount: number, requireMilkyWayRoles: boolean): boolean {
  const includedIds = workflowReviewIncludedIds(assets);
  if (referenceAssetId === '' || includedIds.indexOf(referenceAssetId) < 0 ||
    includedIds.length < minimumCount || includedIds.length > maximumCount) return false;
  if (!requireMilkyWayRoles) return true;
  let hasSky = false;
  let hasGround = false;
  let referenceIsBoth = false;
  for (let index = 0; index < assets.length; index += 1) {
    const asset = assets[index];
    if (!asset.included || asset.state !== 'available') continue;
    const role = asset.milkyWayRole === 'sky' || asset.milkyWayRole === 'ground' ? asset.milkyWayRole : 'both';
    hasSky = hasSky || role === 'sky' || role === 'both';
    hasGround = hasGround || role === 'ground' || role === 'both';
    if (asset.assetId === referenceAssetId) referenceIsBoth = role === 'both';
  }
  return hasSky && hasGround && referenceIsBoth;
}

export function workflowReviewMoveTargetIndex(length: number, sourceIndex: number, direction: number): number {
  const target = sourceIndex + (direction < 0 ? -1 : 1);
  return sourceIndex < 0 || target < 0 || target >= length ? sourceIndex : target;
}
