/** L4 标定样片与目标设备验收合同；没有真实证据时报告必须保持 BLOCKED。 */

export type LensCalibrationSampleKind = 'GRID' | 'STAR_FIELD' | 'VIGNETTE';
export type LensL4Status = 'PASS' | 'BLOCKED';

export interface LensCalibrationSample {
  id: string;
  kind: LensCalibrationSampleKind;
  sourceFingerprint: string;
  deviceModel: string;
  lensProfileId: string;
  focalLengthMm: number;
  apertureFNumber: number;
  focusDistanceM: number;
  measuredCoefficientFingerprint: string;
  measuredAt: string;
}

export interface LensDevicePerformanceSample {
  deviceModel: string;
  durationMs: number;
  peakWorkingBytes: number;
  outputHash: string;
}

export interface LensL4Evidence {
  profileId: string;
  samples: LensCalibrationSample[];
  performance: LensDevicePerformanceSample[];
  reviewedBy: string;
  reviewCommit: string;
}

export interface LensL4Policy {
  minimumGridSamples: number;
  minimumStarSamples: number;
  minimumVignetteSamples: number;
  maximumDurationMs: number;
  maximumWorkingBytes: number;
}

export interface LensL4Report {
  status: LensL4Status;
  reasons: string[];
  sampleKinds: LensCalibrationSampleKind[];
  deviceModels: string[];
  performanceWithinBudget: boolean;
  reproducibleOutput: boolean;
}

export function evaluateLensL4Evidence(evidence: LensL4Evidence, policy: LensL4Policy): LensL4Report {
  const reasons: string[] = [];
  const grid = evidence.samples.filter(sample => sample.kind === 'GRID');
  const stars = evidence.samples.filter(sample => sample.kind === 'STAR_FIELD');
  const vignette = evidence.samples.filter(sample => sample.kind === 'VIGNETTE');
  if (grid.length < policy.minimumGridSamples) reasons.push('网格标定样片不足');
  if (stars.length < policy.minimumStarSamples) reasons.push('星点标定样片不足');
  if (vignette.length < policy.minimumVignetteSamples) reasons.push('暗角标定样片不足');
  if (evidence.reviewedBy.trim() === '' || !/^[0-9a-f]{40,64}$/i.test(evidence.reviewCommit)) {
    reasons.push('缺少可追溯评审提交');
  }
  for (const sample of evidence.samples) {
    if (sample.lensProfileId !== evidence.profileId || sample.deviceModel.trim() === '' ||
      !/^[0-9a-f]{64}$/i.test(sample.sourceFingerprint) || sample.measuredCoefficientFingerprint.trim() === '' ||
      sample.measuredAt.trim() === '') reasons.push(`标定样片 ${sample.id} 证据不完整`);
  }
  const performanceWithinBudget = evidence.performance.length > 0 && evidence.performance.every(sample =>
    sample.deviceModel.trim() !== '' && Number.isFinite(sample.durationMs) && sample.durationMs <= policy.maximumDurationMs &&
    Number.isFinite(sample.peakWorkingBytes) && sample.peakWorkingBytes <= policy.maximumWorkingBytes);
  if (!performanceWithinBudget) reasons.push('目标设备性能证据不足或超预算');
  const outputHashes = evidence.performance.map(sample => sample.outputHash).filter(hash => hash.trim() !== '');
  const reproducibleOutput = outputHashes.length > 0 && outputHashes.every(hash => hash === outputHashes[0]);
  if (!reproducibleOutput) reasons.push('目标设备输出不可重现');
  return {
    status: reasons.length === 0 ? 'PASS' : 'BLOCKED', reasons,
    sampleKinds: Array.from(new Set(evidence.samples.map(sample => sample.kind))),
    deviceModels: Array.from(new Set(evidence.performance.map(sample => sample.deviceModel))).sort(),
    performanceWithinBudget, reproducibleOutput
  };
}
