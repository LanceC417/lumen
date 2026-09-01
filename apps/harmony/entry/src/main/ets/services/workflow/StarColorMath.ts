const STAR_LINEAR_LUT: Float32Array = new Float32Array(256);
const STAR_ENCODE_LUT: Uint8Array = new Uint8Array(4097);
for (let index = 0; index < STAR_LINEAR_LUT.length; index += 1) {
  const value = index / 255;
  STAR_LINEAR_LUT[index] = value <= 0.04045 ? value / 12.92 : Math.pow((value + 0.055) / 1.055, 2.4);
}
for (let index = 0; index < STAR_ENCODE_LUT.length; index += 1) {
  const value = index / 4096;
  STAR_ENCODE_LUT[index] = Math.round(255 *
    (value <= 0.0031308 ? value * 12.92 : 1.055 * Math.pow(value, 1 / 2.4) - 0.055));
}

export function starLinearChannel(value: number): number {
  return STAR_LINEAR_LUT[value];
}

export function starEncodeLinear(value: number): number {
  return STAR_ENCODE_LUT[Math.round(Math.max(0, Math.min(1, value)) * 4096)];
}

/**
 * 在星点外环估计实际 RGB 背景，而不是把一个灰度值填入三个通道。
 * 排除透明、越界和明显高于背景的邻星样本；线性光按 alpha 加权，三个通道共享同一权重。
 * target 由调用方复用，没有逐像素或逐星分配；没有可靠背景时不凭空补灰。
 */
export function sampleStarBackgroundLinearRgb(pixels: Uint8Array, width: number, height: number,
  centerX: number, centerY: number, radius: number, maximumLuma: number, target: Float32Array): boolean {
  target.fill(0);
  let weightSum = 0;
  const innerSquared = Math.max(4, (radius - 1) * (radius - 1));
  const outerSquared = (radius + 1) * (radius + 1);
  for (let dy = -radius - 1; dy <= radius + 1; dy += 1) {
    for (let dx = -radius - 1; dx <= radius + 1; dx += 1) {
      const distance = dx * dx + dy * dy;
      const x = centerX + dx;
      const y = centerY + dy;
      if (distance < innerSquared || distance > outerSquared || x < 0 || y < 0 || x >= width || y >= height) continue;
      const offset = (y * width + x) * 4;
      const alpha = pixels[offset + 3] / 255;
      const luma = (0.2126 * pixels[offset] + 0.7152 * pixels[offset + 1] + 0.0722 * pixels[offset + 2]) / 255;
      if (alpha === 0 || luma > maximumLuma) continue;
      target[0] += STAR_LINEAR_LUT[pixels[offset]] * alpha;
      target[1] += STAR_LINEAR_LUT[pixels[offset + 1]] * alpha;
      target[2] += STAR_LINEAR_LUT[pixels[offset + 2]] * alpha;
      weightSum += alpha;
    }
  }
  if (weightSum < 3) return false;
  target[0] /= weightSum;
  target[1] /= weightSum;
  target[2] /= weightSum;
  return true;
}
