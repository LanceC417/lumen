export type TimelapseBadFramePolicy = 'keep' | 'exclude';

export interface TimelapseAlignmentQuality {
  score: number;
  confidence: number;
  overlapRatio: number;
}

export interface TimelapseAnalysisInput {
  luminance: number;
  sharpness: number;
  alignment: TimelapseAlignmentQuality;
}

export interface TimelapseBadFrameAnalysis {
  luminance: number;
  expectedLuminance: number;
  exposureDeltaEv: number;
  sharpness: number;
  relativeSharpness: number;
  alignmentScore: number;
  alignmentConfidence: number;
  overlapRatio: number;
  badFrame: boolean;
  reasons: string[];
  included: boolean;
}

export interface TimelapseBrightnessTrendPoint {
  luminance: number;
  smoothedLuminance: number;
  correction: number;
}

export interface TimelapseSafeCropInfo {
  x: number;
  y: number;
  width: number;
  height: number;
  sourceWidth: number;
  sourceHeight: number;
  retainedWidthRatio: number;
  retainedHeightRatio: number;
  retainedAreaRatio: number;
  outputAspectRatio: number;
  /** UI 可直接叠加到全画面的归一化安全框，不需要重新推导配准坐标。 */
  previewRectNormalized: TimelapseNormalizedRect;
}

export interface TimelapseNormalizedRect {
  left: number;
  top: number;
  right: number;
  bottom: number;
}

function clamp(value: number, minimum: number, maximum: number): number {
  return Math.max(minimum, Math.min(maximum, value));
}

function finite(value: number, fallback: number): number {
  return Number.isFinite(value) ? value : fallback;
}

function median(values: number[]): number {
  if (values.length === 0) {
    return 0;
  }
  const sorted = values.slice().sort((left: number, right: number): number => left - right);
  const middle = Math.floor(sorted.length / 2);
  return sorted.length % 2 === 0 ? (sorted[middle - 1] + sorted[middle]) * 0.5 : sorted[middle];
}

/**
 * 在缩略图中央按面积百分比测光。ROI 使用相同的宽高比例，因此 50 表示中央 50% 宽 × 50% 高，
 * 能避开延时序列边缘进入画面的车辆、树枝和黑边，全部指标直接来自本次输入序列。
 */
export function measureCentralLuminance(
  pixels: Float32Array,
  width: number,
  height: number,
  roiPercent: number
): number {
  if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0 ||
    pixels.length !== width * height) {
    throw new RangeError('Timelapse luminance buffer dimensions are invalid');
  }
  const fraction = clamp(finite(roiPercent, 60), 10, 100) / 100;
  const roiWidth = Math.max(1, Math.round(width * fraction));
  const roiHeight = Math.max(1, Math.round(height * fraction));
  const left = Math.max(0, Math.floor((width - roiWidth) * 0.5));
  const top = Math.max(0, Math.floor((height - roiHeight) * 0.5));
  let sum = 0;
  let count = 0;
  for (let y = top; y < top + roiHeight; y += 1) {
    for (let x = left; x < left + roiWidth; x += 1) {
      sum += clamp(finite(pixels[y * width + x], 0), 0, 1);
      count += 1;
    }
  }
  return count === 0 ? 0 : sum / count;
}

/**
 * ImageKit 已统一为 sRGB 的 RGBA 缩略图，先逐通道解码到线性光再测 ROI。
 * 不能对 sRGB 加权亮度直接求曝光比：该比值随后会在线性 RGB 渲染中应用。
 */
export function measureCentralLinearLuminance(pixels: Uint8Array, width: number,
  height: number, roiPercent: number): number {
  if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0 ||
    pixels.length !== width * height * 4) {
    throw new RangeError('Timelapse linear luminance buffer dimensions are invalid');
  }
  const fraction = clamp(finite(roiPercent, 60), 10, 100) / 100;
  const roiWidth = Math.max(1, Math.round(width * fraction));
  const roiHeight = Math.max(1, Math.round(height * fraction));
  const left = Math.max(0, Math.floor((width - roiWidth) * 0.5));
  const top = Math.max(0, Math.floor((height - roiHeight) * 0.5));
  let sum = 0;
  let weightSum = 0;
  for (let y = top; y < top + roiHeight; y += 1) {
    for (let x = left; x < left + roiWidth; x += 1) {
      const offset = (y * width + x) * 4;
      const weight = pixels[offset + 3] / 255;
      sum += (decodeSrgbChannel(pixels[offset] / 255) * 0.2126 +
        decodeSrgbChannel(pixels[offset + 1] / 255) * 0.7152 +
        decodeSrgbChannel(pixels[offset + 2] / 255) * 0.0722) * weight;
      weightSum += weight;
    }
  }
  return weightSum <= 0 ? 0 : sum / weightSum;
}

function decodeSrgbChannel(value: number): number {
  return value <= 0.04045 ? value / 12.92 : Math.pow((value + 0.055) / 1.055, 2.4);
}

/** 归一化 Laplacian 能量；只用于同一延时序列内的相对严重模糊检测。 */
export function measureTimelapseSharpness(pixels: Float32Array, width: number, height: number): number {
  if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0 ||
    pixels.length !== width * height) {
    throw new RangeError('Timelapse sharpness buffer dimensions are invalid');
  }
  if (width < 3 || height < 3) {
    return 0;
  }
  let energy = 0;
  let count = 0;
  for (let y = 1; y < height - 1; y += 1) {
    for (let x = 1; x < width - 1; x += 1) {
      const index = y * width + x;
      const center = pixels[index];
      const laplacian = center * 4 - pixels[index - 1] - pixels[index + 1] -
        pixels[index - width] - pixels[index + width];
      energy += Math.abs(laplacian);
      count += 1;
    }
  }
  return count === 0 ? 0 : energy / count;
}

function localExpectedLuminance(inputs: TimelapseAnalysisInput[], index: number): number {
  const neighbors: number[] = [];
  const start = Math.max(0, index - 2);
  const end = Math.min(inputs.length - 1, index + 2);
  for (let sample = start; sample <= end; sample += 1) {
    if (sample !== index) {
      neighbors.push(Math.max(0.0001, finite(inputs[sample].luminance, 0.0001)));
    }
  }
  return neighbors.length === 0
    ? Math.max(0.0001, finite(inputs[index].luminance, 0.0001))
    : Math.max(0.0001, median(neighbors));
}

/**
 * 自动坏帧检测只标记“明显异常”：相邻趋势偏差超过 0.75 EV、清晰度低于序列中值 28%，
 * 或配准相关/置信/重叠低于执行引擎的安全线。保留策略只改变 included，不抹掉诊断。
 */
export function analyzeTimelapseFrames(
  inputs: TimelapseAnalysisInput[],
  policy: TimelapseBadFramePolicy
): TimelapseBadFrameAnalysis[] {
  if (inputs.length < 2) {
    throw new RangeError('At least two timelapse frames are required');
  }
  const sharpnessMedian = Math.max(0, median(inputs.map(
    (input: TimelapseAnalysisInput): number => Math.max(0, finite(input.sharpness, 0))
  )));
  const output: TimelapseBadFrameAnalysis[] = [];
  for (let index = 0; index < inputs.length; index += 1) {
    const input = inputs[index];
    const luminance = Math.max(0.0001, finite(input.luminance, 0.0001));
    const expectedLuminance = localExpectedLuminance(inputs, index);
    const exposureDeltaEv = Math.abs(Math.log2(luminance / expectedLuminance));
    const sharpness = Math.max(0, finite(input.sharpness, 0));
    const relativeSharpness = sharpnessMedian <= 0.000001 ? 1 : sharpness / sharpnessMedian;
    const reasons: string[] = [];
    if (exposureDeltaEv > 0.75) {
      reasons.push('exposure-jump');
    }
    if (relativeSharpness < 0.28) {
      reasons.push('severe-blur');
    }
    const alignmentScore = clamp(finite(input.alignment.score, 0), -1, 1);
    const alignmentConfidence = clamp(finite(input.alignment.confidence, 0), 0, 1);
    const overlapRatio = clamp(finite(input.alignment.overlapRatio, 0), 0, 1);
    if (alignmentScore < 0.08 || alignmentConfidence < 0.18 || overlapRatio < 0.68) {
      reasons.push('low-alignment-confidence');
    }
    const badFrame = reasons.length > 0;
    output.push({
      luminance,
      expectedLuminance,
      exposureDeltaEv,
      sharpness,
      relativeSharpness,
      alignmentScore,
      alignmentConfidence,
      overlapRatio,
      badFrame,
      reasons,
      included: policy === 'keep' || !badFrame
    });
  }
  return output;
}

/** 五帧稳健中值趋势和对应曝光修正，结果可直接持久化进 manifest。 */
export function createTimelapseBrightnessTrend(luminances: number[]): TimelapseBrightnessTrendPoint[] {
  if (luminances.length === 0) {
    return [];
  }
  const output: TimelapseBrightnessTrendPoint[] = [];
  for (let index = 0; index < luminances.length; index += 1) {
    const window: number[] = [];
    for (let sample = Math.max(0, index - 2); sample <= Math.min(luminances.length - 1, index + 2); sample += 1) {
      window.push(Math.max(0.0001, finite(luminances[sample], 0.0001)));
    }
    const luminance = Math.max(0.0001, finite(luminances[index], 0.0001));
    const smoothedLuminance = Math.max(0.0001, median(window));
    output.push({
      luminance,
      smoothedLuminance,
      correction: clamp(smoothedLuminance / luminance, 0.5, 2)
    });
  }
  return output;
}

export function describeTimelapseSafeCrop(
  x: number,
  y: number,
  width: number,
  height: number,
  sourceWidth: number,
  sourceHeight: number
): TimelapseSafeCropInfo {
  if (![x, y, width, height, sourceWidth, sourceHeight].every((value: number): boolean => Number.isFinite(value)) ||
    x < 0 || y < 0 || width <= 0 || height <= 0 || sourceWidth <= 0 || sourceHeight <= 0 ||
    x + width > sourceWidth + 1 || y + height > sourceHeight + 1) {
    throw new RangeError('Timelapse safe crop is invalid');
  }
  const retainedWidthRatio = clamp(width / sourceWidth, 0, 1);
  const retainedHeightRatio = clamp(height / sourceHeight, 0, 1);
  return {
    x: Math.round(x),
    y: Math.round(y),
    width: Math.round(width),
    height: Math.round(height),
    sourceWidth: Math.round(sourceWidth),
    sourceHeight: Math.round(sourceHeight),
    retainedWidthRatio,
    retainedHeightRatio,
    retainedAreaRatio: retainedWidthRatio * retainedHeightRatio,
    outputAspectRatio: width / height,
    previewRectNormalized: {
      left: clamp(x / sourceWidth, 0, 1),
      top: clamp(y / sourceHeight, 0, 1),
      right: clamp((x + width) / sourceWidth, 0, 1),
      bottom: clamp((y + height) / sourceHeight, 0, 1)
    }
  };
}
