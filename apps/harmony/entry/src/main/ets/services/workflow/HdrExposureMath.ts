/** HDR 辐照度只能用同一线性光域的测光量进行相对曝光归一化。 */
export function hdrRelativeExposureScale(currentLinearMean: number, referenceLinearMean: number): number {
  if (!Number.isFinite(currentLinearMean) || !Number.isFinite(referenceLinearMean) ||
    currentLinearMean < 0 || referenceLinearMean < 0) {
    throw new RangeError('HDR linear exposure measurements are invalid');
  }
  return Math.max(0.0001, currentLinearMean) / Math.max(0.0001, referenceLinearMean);
}
