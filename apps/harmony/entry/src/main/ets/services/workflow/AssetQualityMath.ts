export interface AssetQualityMetrics {
  meanLuminance: number;
  contrast: number;
  sharpness: number;
  noiseLevel: number;
  shadowClippingRatio: number;
  highlightClippingRatio: number;
  qualityScore: number;
}

export type AssetQualityReasonCode =
  'low-score' |
  'low-sharpness' |
  'high-noise' |
  'shadow-clipping' |
  'highlight-clipping' |
  'underexposed' |
  'overexposed';

export interface ReferenceCandidate {
  assetId: string;
  meanLuminance: number;
  contrast: number;
  sharpness: number;
  noiseLevel?: number;
  clippingRatio: number;
  qualityScore: number;
}

/**
 * 把缩略图压缩为 3×3 明度指纹，用于判断相邻素材是否仍属于同一机位/序列。
 * 指纹只描述真实像素的低频布局，不做人脸、地标或题材识别。
 */
export function createLumaGridSignature(pixels: Uint8Array, width: number, height: number): number[] {
  if (width <= 0 || height <= 0 || pixels.length !== width * height * 4) {
    throw new Error('明度指纹的像素尺寸不匹配');
  }
  const gridSize = 3;
  const sums = new Float64Array(gridSize * gridSize);
  const counts = new Uint32Array(gridSize * gridSize);
  for (let y = 0; y < height; y += 1) {
    const gridY = Math.min(gridSize - 1, Math.floor(y * gridSize / height));
    for (let x = 0; x < width; x += 1) {
      const gridX = Math.min(gridSize - 1, Math.floor(x * gridSize / width));
      const target = gridY * gridSize + gridX;
      const offset = (y * width + x) * 4;
      const alpha = pixels[offset + 3] / 255;
      const luma = (pixels[offset] * 0.2126 + pixels[offset + 1] * 0.7152 +
        pixels[offset + 2] * 0.0722) / 255;
      sums[target] += luma * alpha;
      counts[target] += alpha > 0 ? 1 : 0;
    }
  }
  const signature: number[] = [];
  for (let index = 0; index < sums.length; index += 1) {
    signature.push(counts[index] === 0 ? 0 : sums[index] / counts[index]);
  }
  return signature;
}

const ANALYSIS_SAMPLE_LIMIT: number = 65_536;

function clamp(value: number, minimum: number, maximum: number): number {
  return Math.max(minimum, Math.min(maximum, value));
}

function luma(red: number, green: number, blue: number): number {
  return (red * 0.2126 + green * 0.7152 + blue * 0.0722) / 255;
}

/**
 * 在缩略图 RGBA 上计算可复现的曝光、反差、边缘清晰度与剪切比例。
 * 这些数值只用于素材筛选/参考帧推荐，不会冒充镜头 MTF 或 RAW 传感器测量。
 */
export function analyzeRgbaQuality(pixels: Uint8Array, width: number, height: number): AssetQualityMetrics {
  if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 1 || height <= 1 ||
    pixels.byteLength < width * height * 4) {
    throw new Error('像素缓冲区与尺寸不匹配');
  }
  const pixelCount = width * height;
  const step = Math.max(1, Math.floor(Math.sqrt(pixelCount / ANALYSIS_SAMPLE_LIMIT)));
  let count = 0;
  let sum = 0;
  let sumSquares = 0;
  let shadowCount = 0;
  let highlightCount = 0;
  let edgeSum = 0;
  let edgeCount = 0;
  let noiseResidualSum = 0;
  let noiseSampleCount = 0;
  for (let y = 0; y < height; y += step) {
    for (let x = 0; x < width; x += step) {
      const index = (y * width + x) * 4;
      const value = luma(pixels[index], pixels[index + 1], pixels[index + 2]);
      count += 1;
      sum += value;
      sumSquares += value * value;
      if (value <= 4 / 255) {
        shadowCount += 1;
      }
      if (value >= 251 / 255) {
        highlightCount += 1;
      }
      if (x + step < width) {
        const rightIndex = (y * width + x + step) * 4;
        const right = luma(pixels[rightIndex], pixels[rightIndex + 1], pixels[rightIndex + 2]);
        edgeSum += Math.abs(value - right);
        edgeCount += 1;
      }
      if (y + step < height) {
        const lowerIndex = ((y + step) * width + x) * 4;
        const lower = luma(pixels[lowerIndex], pixels[lowerIndex + 1], pixels[lowerIndex + 2]);
        edgeSum += Math.abs(value - lower);
        edgeCount += 1;
      }
      if (x >= step && y >= step && x + step < width && y + step < height &&
        value > 0.04 && value < 0.96) {
        const leftIndex = (y * width + x - step) * 4;
        const rightIndex = (y * width + x + step) * 4;
        const upperIndex = ((y - step) * width + x) * 4;
        const lowerIndex = ((y + step) * width + x) * 4;
        const left = luma(pixels[leftIndex], pixels[leftIndex + 1], pixels[leftIndex + 2]);
        const right = luma(pixels[rightIndex], pixels[rightIndex + 1], pixels[rightIndex + 2]);
        const upper = luma(pixels[upperIndex], pixels[upperIndex + 1], pixels[upperIndex + 2]);
        const lower = luma(pixels[lowerIndex], pixels[lowerIndex + 1], pixels[lowerIndex + 2]);
        const localMinimum = Math.min(value, left, right, upper, lower);
        const localMaximum = Math.max(value, left, right, upper, lower);
        // 只在低梯度区域估计高频残差，避免把树枝、建筑边缘或星点当作噪声。
        if (localMaximum - localMinimum <= 0.12) {
          noiseResidualSum += Math.abs(value - (left + right + upper + lower) / 4);
          noiseSampleCount += 1;
        }
      }
    }
  }
  const mean = count === 0 ? 0 : sum / count;
  const variance = count === 0 ? 0 : Math.max(0, sumSquares / count - mean * mean);
  const contrast = clamp(Math.sqrt(variance) / 0.35, 0, 1);
  const sharpness = clamp((edgeCount === 0 ? 0 : edgeSum / edgeCount) / 0.18, 0, 1);
  const noiseLevel = clamp((noiseSampleCount === 0 ? 0 : noiseResidualSum / noiseSampleCount) / 0.055, 0, 1);
  const shadow = count === 0 ? 0 : shadowCount / count;
  const highlight = count === 0 ? 0 : highlightCount / count;
  const exposureBalance = clamp(1 - Math.abs(mean - 0.45) / 0.45, 0, 1);
  const clippingPenalty = clamp((shadow + highlight) * 4, 0, 1);
  const score = 100 * (
    sharpness * 0.38 + contrast * 0.17 + exposureBalance * 0.22 + (1 - clippingPenalty) * 0.10 +
      (1 - noiseLevel) * 0.13
  );
  return {
    meanLuminance: mean,
    contrast,
    sharpness,
    noiseLevel,
    shadowClippingRatio: shadow,
    highlightClippingRatio: highlight,
    qualityScore: clamp(score, 0, 100)
  };
}

/** 为每张素材返回稳定原因码，避免只展示一个不可解释的总分。 */
export function qualityReasonCodes(metrics: AssetQualityMetrics): AssetQualityReasonCode[] {
  const reasons: AssetQualityReasonCode[] = [];
  if (metrics.qualityScore < 28) {
    reasons.push('low-score');
  }
  if (metrics.sharpness < 0.18) {
    reasons.push('low-sharpness');
  }
  if (metrics.noiseLevel > 0.48) {
    reasons.push('high-noise');
  }
  if (metrics.shadowClippingRatio > 0.15) {
    reasons.push('shadow-clipping');
  }
  if (metrics.highlightClippingRatio > 0.15) {
    reasons.push('highlight-clipping');
  }
  if (metrics.meanLuminance < 0.16) {
    reasons.push('underexposed');
  } else if (metrics.meanLuminance > 0.82) {
    reasons.push('overexposed');
  }
  return reasons;
}

function median(values: number[]): number {
  if (values.length === 0) {
    return 0;
  }
  const ordered = values.slice().sort((left: number, right: number): number => left - right);
  const middle = Math.floor(ordered.length / 2);
  return ordered.length % 2 === 0 ? (ordered[middle - 1] + ordered[middle]) / 2 : ordered[middle];
}

/**
 * 推荐参考帧：HDR/全景/延时优先接近序列中位曝光且清晰、少剪切；
 * 景深/堆栈优先清晰度；银河兼顾清晰、剪切和总体质量。
 */
export function recommendReferenceAsset(candidates: ReferenceCandidate[], workflowKind: string): string {
  if (candidates.length === 0) {
    return '';
  }
  const medianLuminance = median(candidates.map((candidate: ReferenceCandidate): number => candidate.meanLuminance));
  let bestId = candidates[0].assetId;
  let bestScore = Number.NEGATIVE_INFINITY;
  for (let index = 0; index < candidates.length; index += 1) {
    const candidate = candidates[index];
    const exposureProximity = clamp(1 - Math.abs(candidate.meanLuminance - medianLuminance), 0, 1);
    let score: number;
    if (workflowKind === 'focus-stack' || workflowKind === 'stack') {
      score = candidate.sharpness * 0.62 + candidate.qualityScore / 100 * 0.28 +
        (1 - candidate.clippingRatio) * 0.10;
    } else if (workflowKind === 'hdr' || workflowKind === 'panorama' || workflowKind === 'timelapse') {
      score = exposureProximity * 0.42 + candidate.sharpness * 0.32 +
        candidate.qualityScore / 100 * 0.16 + (1 - candidate.clippingRatio) * 0.10;
    } else {
      score = candidate.sharpness * 0.45 + candidate.qualityScore / 100 * 0.35 +
        exposureProximity * 0.10 + (1 - candidate.clippingRatio) * 0.10;
    }
    score -= (candidate.noiseLevel ?? 0) * 0.08;
    if (score > bestScore) {
      bestScore = score;
      bestId = candidate.assetId;
    }
  }
  return bestId;
}
