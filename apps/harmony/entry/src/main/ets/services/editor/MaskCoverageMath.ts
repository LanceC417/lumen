export function normalizeMaskDensity(value: number | undefined): number {
  if (value === undefined || !Number.isFinite(value)) {
    return 1;
  }
  return Math.max(0, Math.min(1, value));
}

/**
 * 蒙版密度遵循常见影像编辑语义：100% 使用原覆盖率，0% 等价于不限制图层（全显）。
 * 反相先于密度执行，确保密度始终表示“当前蒙版限制的强弱”。
 */
export function resolveMaskCoverage(
  coverage: number,
  inverted: boolean,
  density: number | undefined
): number {
  const source = Math.max(0, Math.min(255, coverage));
  const oriented = inverted ? 255 - source : source;
  const normalizedDensity = normalizeMaskDensity(density);
  return 255 - (255 - oriented) * normalizedDensity;
}
