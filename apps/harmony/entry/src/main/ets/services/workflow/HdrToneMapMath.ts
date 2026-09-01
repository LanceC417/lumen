import { remapPhotographicLuminance } from '../render/PhotographicToneMath.ts';

/**
 * 单调、有界的 HDR 肩部压缩。旧公式的极限是 1 / shoulder，调节压缩强度时会连带改变
 * 输出白点；这里固定渐近白点为 1，只让 shoulder 控制进入高光肩部的速度。
 */
export function toneMapHdrChannel(value: number, shoulder: number): number {
  const safeValue = Math.max(0, Number.isFinite(value) ? value : 0);
  const safeShoulder = Math.max(0.01, Number.isFinite(shoulder) ? shoulder : 1);
  return safeValue / (safeValue + safeShoulder);
}

/**
 * 肩部作用于线性 Y，而不是分别压缩 R/G/B。用共享的亮度重映射与单一色度边界压缩
 * 保留通道顺序/对手色方向；高亮饱和色进 SDR 必须降低色度，但不应各通道独立削顶改色。
 * 输出数组由条带调用方复用，HDR/PFM 数据不被此显示转换改写。
 */
export function toneMapHdrRgb(red: number, green: number, blue: number,
  shoulder: number, result: number[]): void {
  const r = Math.max(0, Number.isFinite(red) ? red : 0);
  const g = Math.max(0, Number.isFinite(green) ? green : 0);
  const b = Math.max(0, Number.isFinite(blue) ? blue : 0);
  const luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b;
  remapPhotographicLuminance(r, g, b, toneMapHdrChannel(luminance, shoulder), result);
}
