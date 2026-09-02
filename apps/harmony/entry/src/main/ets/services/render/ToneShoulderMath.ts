/** 发行版 display-referred 明暗算子与 M3A 共用的配方驱动肩部。 */
export function recipeToneShoulderKnee(peakGain: number): number {
  if (!Number.isFinite(peakGain) || peakGain < 1 || peakGain > 65504) {
    throw new Error('配方峰值增益无效');
  }
  return 1 - 0.2 * (1 - 1 / peakGain);
}

/** knee 以下严格恒等；以上使用 C1 连续、渐近 1 的指数肩部。 */
export function applyRecipeToneShoulder(value: number, knee: number): number {
  if (value <= knee) return value;
  const width = 1 - knee;
  return width > 0
    ? knee + width * (1 - Math.exp(-(value - knee) / width))
    : Math.min(value, 1);
}
