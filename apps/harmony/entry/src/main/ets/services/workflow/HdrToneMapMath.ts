/**
 * 单调、有界的 HDR 肩部压缩。旧公式的极限是 1 / shoulder，调节压缩强度时会连带改变
 * 输出白点；这里固定渐近白点为 1，只让 shoulder 控制进入高光肩部的速度。
 */
export function toneMapHdrChannel(value: number, shoulder: number): number {
  const safeValue = Math.max(0, Number.isFinite(value) ? value : 0);
  const safeShoulder = Math.max(0.01, Number.isFinite(shoulder) ? shoulder : 1);
  return safeValue / (safeValue + safeShoulder);
}
