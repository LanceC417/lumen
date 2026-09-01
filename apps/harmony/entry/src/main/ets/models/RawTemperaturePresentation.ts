/** 旧配方值只代表相机白平衡后的相对冷暖，不是经过相机标定的 Kelvin 白点。 */
export function rawTemperatureToPercent(value: number): number {
  const normalized = Number.isFinite(value) ? Math.max(2000, Math.min(15000, value)) : 6500;
  return normalized < 6500 ? (normalized - 6500) / 45 : (normalized - 6500) / 85;
}

/** 显示层百分比回映到原配方范围，保持旧项目与渲染算法的数值契约。 */
export function rawTemperatureFromPercent(value: number): number {
  const normalized = Number.isFinite(value) ? Math.max(-100, Math.min(100, value)) : 0;
  return 6500 + normalized * (normalized < 0 ? 45 : 85);
}
