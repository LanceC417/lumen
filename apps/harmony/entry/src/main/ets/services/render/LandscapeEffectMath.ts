export function normalizeLandscapeEffectStrength(value: number): number {
  if (!Number.isFinite(value)) {
    return 0;
  }
  return Math.max(0, Math.min(100, value));
}

/** 所有风光邻域效果都以 1024px 长边为参考，和空间细节共享同一尺度定义。 */
export function landscapeEffectPixelRadius(referenceRadius: number, spatialScale: number): number {
  const safeRadius = Number.isFinite(referenceRadius) ? Math.max(1, referenceRadius) : 1;
  const safeScale = Number.isFinite(spatialScale) ? Math.max(1 / 32, spatialScale) : 1;
  return Math.max(1, Math.round(safeRadius * safeScale));
}

/** Rec.709 亮度；高亮扩散从约 70% 起平滑进入，避免抬起阴影和中间调。 */
export function highlightBloomWeight(red: number, green: number, blue: number, strength: number): number {
  const normalized = normalizeLandscapeEffectStrength(strength) / 100;
  const luminance = (red * 0.2126 + green * 0.7152 + blue * 0.0722) / 255;
  const highlight = Math.max(0, Math.min(1, (luminance - 0.68) / 0.32));
  return highlight * highlight * (0.08 + normalized * 0.46);
}

/** 只在邻域亮度跨度较小时平滑；跨度越大越接近边缘，权重快速归零。 */
export function gradientSmoothingWeight(luminanceSpread: number, strength: number): number {
  const normalized = normalizeLandscapeEffectStrength(strength) / 100;
  const threshold = 4 + normalized * 18;
  if (luminanceSpread >= threshold) {
    return 0;
  }
  const edgeProtection = 1 - Math.max(0, luminanceSpread) / threshold;
  return normalized * 0.55 * edgeProtection * edgeProtection;
}

/** 固定坐标哈希产生 -1/1 抖动；无随机状态，预览、保存和重复导出结果一致。 */
export function gradientDither(x: number, y: number, strength: number): number {
  const normalized = normalizeLandscapeEffectStrength(strength) / 100;
  if (normalized <= 0) {
    return 0;
  }
  const hash = ((x * 73856093) ^ (y * 19349663)) & 1;
  return (hash === 0 ? -1 : 1) * normalized;
}
