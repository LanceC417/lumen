/** HDR 辐照度只能用同一线性光域的测光量进行相对曝光归一化。 */
export function hdrRelativeExposureScale(currentLinearMean: number, referenceLinearMean: number): number {
  if (!Number.isFinite(currentLinearMean) || !Number.isFinite(referenceLinearMean) ||
    currentLinearMean < 0 || referenceLinearMean < 0) {
    throw new RangeError('HDR linear exposure measurements are invalid');
  }
  return Math.max(0.0001, currentLinearMean) / Math.max(0.0001, referenceLinearMean);
}

/** 去鬼影比较量：先做线性曝光归一，再映射到有界的感知亮度；不是对编码 RGB 求曝光比。 */
export function hdrMotionBrightness(linearLuminance: number): number {
  const value = Math.max(0, Math.min(1, linearLuminance));
  return value <= 0.0031308 ? value * 12.92 : 1.055 * Math.pow(value, 1 / 2.4) - 0.055;
}

/**
 * referenceBrightness 已由 hdrMotionBrightness 缓存在当前条带，避免每帧重复编码参考像素。
 * 包围曝光的静态像素归一后应得到权重 1；只有剩余差异参与原有的连续抑制曲线。
 * 过曝裁切/严重欠曝无法仅由此差值可靠识别运动，不能把抑制图当作精确光流置信图。
 */
export function hdrDeghostWeight(referenceBrightness: number, currentLinearLuminance: number,
  relativeExposureScale: number, strength: number): number {
  const normalizedBrightness = hdrMotionBrightness(currentLinearLuminance / relativeExposureScale);
  const difference = Math.abs(referenceBrightness - normalizedBrightness);
  return 1 / (1 + difference * difference * 24 * Math.max(0, Math.min(1, strength)));
}
