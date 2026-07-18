export interface AdjustmentSpatialInput {
  texture: number;
  clarity: number;
  sharpening: number;
  noiseReduction: number;
}

export interface AdjustmentSpatialKernel {
  noiseMix: number;
  textureGain: number;
  clarityGain: number;
  sharpeningGain: number;
}

function clamp(value: number, minimum: number, maximum: number): number {
  return Math.max(minimum, Math.min(maximum, value));
}

function finiteOrZero(value: number): number {
  return Number.isFinite(value) ? value : 0;
}

/**
 * 细节调节的共享数学核。纹理作用于所有局部边缘，清晰度重点作用于中间调，
 * 锐化增强高频；降噪把像素向邻域均值拉近。预览和导出共用该核。
 */
export function createAdjustmentSpatialKernel(input: AdjustmentSpatialInput): AdjustmentSpatialKernel {
  return {
    noiseMix: clamp(finiteOrZero(input.noiseReduction), 0, 100) / 100 * 0.82,
    textureGain: clamp(finiteOrZero(input.texture), -100, 100) / 100 * 0.56,
    clarityGain: clamp(finiteOrZero(input.clarity), -100, 100) / 100 * 0.74,
    sharpeningGain: clamp(finiteOrZero(input.sharpening), 0, 100) / 100
  };
}

export function adjustmentSpatialDetailGain(
  kernel: AdjustmentSpatialKernel,
  normalizedLuminance: number
): number {
  const luminance = clamp(normalizedLuminance, 0, 1);
  const midtoneWeight = Math.max(0, 1 - Math.abs(luminance - 0.5) * 2);
  return kernel.sharpeningGain + kernel.textureGain + kernel.clarityGain * midtoneWeight;
}

export function resolveAdjustmentSpatialChannel(
  base: number,
  neighborhoodAverage: number,
  kernel: AdjustmentSpatialKernel,
  normalizedLuminance: number
): number {
  const smoothed = base + (neighborhoodAverage - base) * kernel.noiseMix;
  const detail = (base - neighborhoodAverage) *
    adjustmentSpatialDetailGain(kernel, normalizedLuminance);
  return Math.max(0, Math.min(255, Math.round(smoothed + detail)));
}
