/** 去闪本身有安全限幅，但不能把用户的 ±5 EV 关键帧一并截成 ±2 EV。 */
export function timelapseExposureCorrection(deflickerRatio: number, strength: number,
  exposureEv: number): number {
  if (!Number.isFinite(deflickerRatio) || !Number.isFinite(strength) || !Number.isFinite(exposureEv)) {
    throw new RangeError('Timelapse exposure correction is invalid');
  }
  const boundedRatio = Math.max(0.5, Math.min(2, deflickerRatio));
  const boundedStrength = Math.max(0, Math.min(1, strength));
  const deflicker = 1 + (boundedRatio - 1) * boundedStrength;
  return deflicker * Math.pow(2, Math.max(-5, Math.min(5, exposureEv)));
}

/** 编码恢复会重新提交帧，追上持久 write 水位之前不允许写回较小进度。 */
export function timelapseVideoProgressWatermark(phase: string, completedUnits: number,
  totalUnits: number): number {
  if (phase !== 'write' || !Number.isFinite(completedUnits) || completedUnits < 0 ||
    !Number.isFinite(totalUnits) || totalUnits <= 0) return -1;
  return Math.min(totalUnits, completedUnits);
}
