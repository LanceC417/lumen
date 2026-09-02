export const M4_DEFAULT_ENABLEMENT_REVIEW_VERSION: string = 'M4_DEFAULT_REVIEW_V1';

export interface M4DefaultEnablementEvidence {
  gitCommit: string;
  targetDeviceModel: string;
  f16CanvasPassed: boolean;
  rec2020ConversionPassed: boolean;
  exifOrientationsPassed: number[];
  geometry32MpPassed: boolean;
  identity50MpPassed: boolean;
  cachePassed: boolean;
  cancellationPassed: boolean;
  peakMemoryMeasured: boolean;
  energyMeasured: boolean;
  hilogSha256: string;
  sampleCategoriesPassed: string[];
  historicalProjectCount: number;
  blockingDifferenceCount: number;
}

export interface M4DefaultEnablementReview {
  version: string;
  eligibleForProductReview: boolean;
  blockers: string[];
}

const REQUIRED_SAMPLE_CATEGORIES: string[] = [
  'COLORCHECKER', 'SUNSET', 'BLUE_SKY', 'NEON', 'SNOW', 'GLOW_BLOOM', 'TRANSPARENT_EDGE'
];

/** 只判定证据是否足以进入产品评审；它本身永远不会修改新项目默认值。 */
export function evaluateM4DefaultEnablement(evidence: M4DefaultEnablementEvidence):
  M4DefaultEnablementReview {
  const blockers: string[] = [];
  if (!/^[0-9a-f]{40}$/.test(evidence.gitCommit)) blockers.push('缺少可复现的 40 位 Git commit');
  if (evidence.targetDeviceModel.trim() === '') blockers.push('缺少目标 MatePad 型号');
  if (!evidence.f16CanvasPassed) blockers.push('目标设备 F16 画布门禁未通过');
  if (!evidence.rec2020ConversionPassed) blockers.push('目标设备 Rec.2020 转换门禁未通过');
  for (const orientation of [1, 3, 6, 8]) {
    if (evidence.exifOrientationsPassed.indexOf(orientation) < 0) {
      blockers.push(`目标设备缺少 EXIF ${orientation} 方向证据`);
    }
  }
  if (!evidence.geometry32MpPassed) blockers.push('32MP 几何分块证据未通过');
  if (!evidence.identity50MpPassed) blockers.push('50MP 恒等分块证据未通过');
  if (!evidence.cachePassed) blockers.push('持久缓存复用证据未通过');
  if (!evidence.cancellationPassed) blockers.push('取消不发布证据未通过');
  if (!evidence.peakMemoryMeasured) blockers.push('缺少目标设备峰值内存记录');
  if (!evidence.energyMeasured) blockers.push('缺少目标设备能耗记录');
  if (!/^[0-9a-f]{64}$/.test(evidence.hilogSha256)) blockers.push('缺少完整 hilog 指纹');
  for (let index = 0; index < REQUIRED_SAMPLE_CATEGORIES.length; index += 1) {
    if (evidence.sampleCategoriesPassed.indexOf(REQUIRED_SAMPLE_CATEGORIES[index]) < 0) {
      blockers.push(`真实样片未通过：${REQUIRED_SAMPLE_CATEGORIES[index]}`);
    }
  }
  if (!Number.isInteger(evidence.historicalProjectCount) || evidence.historicalProjectCount < 1) {
    blockers.push('尚未完成历史项目重开与导出对照');
  }
  if (!Number.isInteger(evidence.blockingDifferenceCount) || evidence.blockingDifferenceCount !== 0) {
    blockers.push('真实样片或历史项目仍有阻断差异');
  }
  return {
    version: M4_DEFAULT_ENABLEMENT_REVIEW_VERSION,
    eligibleForProductReview: blockers.length === 0,
    blockers
  };
}
