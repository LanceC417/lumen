export interface StackModeOptions {
  outlierRejection: number;
  motionSmoothing: number;
  objectSensitivity: number;
  trailGapRepairRadius: number;
}

function byte(value: number): number {
  return Math.max(0, Math.min(255, Math.round(value)));
}

function visibleSamples(samples: Uint8Array[], offset: number): Uint8Array[] {
  const visible: Uint8Array[] = [];
  for (let index = 0; index < samples.length; index += 1) {
    if (samples[index][offset + 3] > 0) visible.push(samples[index]);
  }
  return visible;
}

function sortedChannel(samples: Uint8Array[], offset: number, channel: number): number[] {
  const values: number[] = [];
  for (let index = 0; index < samples.length; index += 1) {
    values.push(samples[index][offset + channel]);
  }
  values.sort((left: number, right: number): number => left - right);
  return values;
}

/**
 * 堆栈结果的 alpha 表示“该像素是否被任何一帧观测到”，不是覆盖率平均值。
 * RGB 已经是非预乘的有效域统计，因此这里必须直接给出 0/255，
 * 否则下游 normalizeAlphaStripe 的反预乘会对同一份数据二次放大。
 */
function visibleAlpha(samples: Uint8Array[], offset: number): number {
  return samples.length > 0 ? 255 : 0;
}

function alphaWeightedMean(samples: Uint8Array[], offset: number, channel: number,
  center?: number, threshold?: number): number {
  let weightedSum = 0;
  let alphaSum = 0;
  for (let index = 0; index < samples.length; index += 1) {
    const value = samples[index][offset + channel];
    if (center !== undefined && threshold !== undefined && Math.abs(value - center) > threshold) continue;
    const alpha = samples[index][offset + 3];
    weightedSum += value * alpha;
    alphaSum += alpha;
  }
  return alphaSum <= 0 ? (center === undefined ? 0 : center) : weightedSum / alphaSum;
}

function median(values: number[]): number {
  const middle = Math.floor(values.length / 2);
  return values.length % 2 === 0 ? (values[middle - 1] + values[middle]) / 2 : values[middle];
}

function alphaAwareMedian(samples: Uint8Array[], offset: number, channel: number): number {
  let allOpaque = true;
  for (let index = 0; index < samples.length; index += 1) {
    if (samples[index][offset + 3] !== 255) { allOpaque = false; break; }
  }
  if (allOpaque) return median(sortedChannel(samples, offset, channel));
  const ordered = samples.slice().sort((left: Uint8Array, right: Uint8Array): number =>
    left[offset + channel] - right[offset + channel]);
  let totalWeight = 0;
  for (let index = 0; index < ordered.length; index += 1) totalWeight += ordered[index][offset + 3];
  let accumulated = 0;
  for (let index = 0; index < ordered.length; index += 1) {
    accumulated += ordered[index][offset + 3];
    if (accumulated * 2 >= totalWeight) return ordered[index][offset + channel];
  }
  return ordered[ordered.length - 1][offset + channel];
}

/** 多帧降噪：围绕中位数做强度可调的离群值裁剪，再对保留样本求均值。 */
export function robustDenoiseStripe(
  samples: Uint8Array[], output: Uint8Array, pixelCount: number, rejectionStrength: number
): void {
  const normalizedStrength = Math.max(0, Math.min(100, rejectionStrength));
  const threshold = normalizedStrength === 0 ? 255 : 128 - normalizedStrength * 1.04;
  for (let pixel = 0; pixel < pixelCount; pixel += 1) {
    const offset = pixel * 4;
    const visible = visibleSamples(samples, offset);
    if (visible.length === 0) {
      output[offset] = 0;
      output[offset + 1] = 0;
      output[offset + 2] = 0;
      output[offset + 3] = 0;
      continue;
    }
    for (let channel = 0; channel < 3; channel += 1) {
      const center = alphaAwareMedian(visible, offset, channel);
      output[offset + channel] = byte(alphaWeightedMean(visible, offset, channel, center, threshold));
    }
    output[offset + 3] = visibleAlpha(visible, offset);
  }
}

/**
 * 去人：仅在跨帧亮度变化超过灵敏度阈值时采用中位背景；静态区域继续均值降噪，
 * 避免整幅图无条件中值化造成纹理损失。
 */
export function removeMovingObjectsStripe(
  samples: Uint8Array[], output: Uint8Array, pixelCount: number, sensitivity: number
): void {
  const threshold = 64 - Math.max(0, Math.min(100, sensitivity)) * 0.5;
  for (let pixel = 0; pixel < pixelCount; pixel += 1) {
    const offset = pixel * 4;
    const visible = visibleSamples(samples, offset);
    if (visible.length === 0) {
      output[offset] = 0;
      output[offset + 1] = 0;
      output[offset + 2] = 0;
      output[offset + 3] = 0;
      continue;
    }
    let minimumLuma = 255;
    let maximumLuma = 0;
    for (let frame = 0; frame < visible.length; frame += 1) {
      const sample = visible[frame];
      const luma = sample[offset] * 0.2126 + sample[offset + 1] * 0.7152 + sample[offset + 2] * 0.0722;
      minimumLuma = Math.min(minimumLuma, luma);
      maximumLuma = Math.max(maximumLuma, luma);
    }
    const moving = maximumLuma - minimumLuma >= threshold;
    for (let channel = 0; channel < 3; channel += 1) {
      if (moving) {
        output[offset + channel] = byte(alphaAwareMedian(visible, offset, channel));
      } else {
        output[offset + channel] = byte(alphaWeightedMean(visible, offset, channel));
      }
    }
    output[offset + 3] = visibleAlpha(visible, offset);
  }
}

export type StackExtremumMode = 'maximum' | 'minimum';

/**
 * 以下四个统计与降噪/去人共用同一套有效域规则：alpha=0 的样本是“该帧没有观测”，
 * 不是一个亮度为 0 的黑色观测。工作线程与大序列执行器必须调用这里，不得各自实现。
 */
export function medianStripe(
  samples: Uint8Array[], output: Uint8Array, pixelCount: number
): void {
  for (let pixel = 0; pixel < pixelCount; pixel += 1) {
    const offset = pixel * 4;
    const visible = visibleSamples(samples, offset);
    if (visible.length === 0) {
      writeEmpty(output, offset);
      continue;
    }
    for (let channel = 0; channel < 3; channel += 1) {
      output[offset + channel] = byte(alphaAwareMedian(visible, offset, channel));
    }
    output[offset + 3] = visibleAlpha(visible, offset);
  }
}

export function extremumStripe(
  samples: Uint8Array[], output: Uint8Array, pixelCount: number, mode: StackExtremumMode
): void {
  for (let pixel = 0; pixel < pixelCount; pixel += 1) {
    const offset = pixel * 4;
    const visible = visibleSamples(samples, offset);
    if (visible.length === 0) {
      writeEmpty(output, offset);
      continue;
    }
    for (let channel = 0; channel < 3; channel += 1) {
      let result = visible[0][offset + channel];
      for (let index = 1; index < visible.length; index += 1) {
        const value = visible[index][offset + channel];
        result = mode === 'maximum' ? Math.max(result, value) : Math.min(result, value);
      }
      output[offset + channel] = byte(result);
    }
    output[offset + 3] = visibleAlpha(visible, offset);
  }
}

export function averageStripe(
  samples: Uint8Array[], output: Uint8Array, pixelCount: number
): void {
  for (let pixel = 0; pixel < pixelCount; pixel += 1) {
    const offset = pixel * 4;
    const visible = visibleSamples(samples, offset);
    if (visible.length === 0) {
      writeEmpty(output, offset);
      continue;
    }
    for (let channel = 0; channel < 3; channel += 1) {
      output[offset + channel] = byte(alphaWeightedMean(visible, offset, channel));
    }
    output[offset + 3] = visibleAlpha(visible, offset);
  }
}

function writeEmpty(output: Uint8Array, offset: number): void {
  output[offset] = 0;
  output[offset + 1] = 0;
  output[offset + 2] = 0;
  output[offset + 3] = 0;
}

/** 大序列逐帧累积用的有效域累加器；语义与 stripe 版本一致，但不持有全部帧。 */
export class StackStreamingAccumulator {
  private readonly mode: string;
  private readonly sums: Float32Array | undefined;
  private readonly values: Uint8Array;
  private readonly visible: Uint16Array;
  private readonly alphaSum: Float32Array;
  private readonly pixelCount: number;

  constructor(pixelCount: number, mode: string) {
    this.pixelCount = pixelCount;
    this.mode = mode;
    this.values = new Uint8Array(pixelCount * 4);
    this.visible = new Uint16Array(pixelCount);
    this.alphaSum = new Float32Array(pixelCount);
    this.sums = mode === 'average' ? new Float32Array(pixelCount * 3) : undefined;
  }

  accept(sample: Uint8Array): void {
    for (let pixel = 0; pixel < this.pixelCount; pixel += 1) {
      const offset = pixel * 4;
      const alpha = sample[offset + 3];
      if (alpha === 0) continue;
      this.alphaSum[pixel] += alpha;
      const seen = this.visible[pixel];
      this.visible[pixel] = seen + 1;
      for (let channel = 0; channel < 3; channel += 1) {
        const value = sample[offset + channel];
        if (this.sums !== undefined) {
          this.sums[pixel * 3 + channel] += value * alpha;
        } else if (seen === 0) {
          this.values[offset + channel] = value;
        } else if (this.mode === 'maximum') {
          this.values[offset + channel] = Math.max(this.values[offset + channel], value);
        } else {
          this.values[offset + channel] = Math.min(this.values[offset + channel], value);
        }
      }
    }
  }

  finish(output: Uint8Array): void {
    for (let pixel = 0; pixel < this.pixelCount; pixel += 1) {
      const offset = pixel * 4;
      const seen = this.visible[pixel];
      if (seen === 0) {
        writeEmpty(output, offset);
        continue;
      }
      const alphaTotal = this.alphaSum[pixel];
      for (let channel = 0; channel < 3; channel += 1) {
        output[offset + channel] = this.sums === undefined
          ? this.values[offset + channel]
          : byte(alphaTotal <= 0 ? 0 : this.sums[pixel * 3 + channel] / alphaTotal);
      }
      output[offset + 3] = 255;
    }
  }
}

/** 运动平滑度在参考帧与完整时间平均之间连续插值。 */
export function applyLongExposureSmoothing(
  averaged: Uint8Array, reference: Uint8Array, smoothing: number
): void {
  const amount = Math.max(0, Math.min(100, smoothing)) / 100;
  for (let offset = 0; offset < averaged.length; offset += 4) {
    averaged[offset] = byte(reference[offset] * (1 - amount) + averaged[offset] * amount);
    averaged[offset + 1] = byte(reference[offset + 1] * (1 - amount) + averaged[offset + 1] * amount);
    averaged[offset + 2] = byte(reference[offset + 2] * (1 - amount) + averaged[offset + 2] * amount);
    averaged[offset + 3] = byte(reference[offset + 3] * (1 - amount) + averaged[offset + 3] * amount);
  }
}

function luma(source: Uint8Array, offset: number): number {
  return source[offset] * 0.2126 + source[offset + 1] * 0.7152 + source[offset + 2] * 0.0722;
}

/**
 * 对最大值轨迹合成做保守的双端点断点修补：只有同方向两侧均明显更亮时才插值，
 * 不对单边高光做无条件膨胀，因此不会把孤立星点整体放大。
 */
export function repairTrailGapsStripe(
  pixels: Uint8Array, width: number, height: number, requestedRadius: number
): void {
  const radius = Math.max(0, Math.min(3, Math.round(requestedRadius)));
  if (radius === 0 || width < 3 || height < 3) {
    return;
  }
  const source = new Uint8Array(pixels);
  const directions: number[][] = [[1, 0], [0, 1], [1, 1], [1, -1]];
  for (let y = radius; y < height - radius; y += 1) {
    for (let x = radius; x < width - radius; x += 1) {
      const targetOffset = (y * width + x) * 4;
      const targetLuma = luma(source, targetOffset);
      let bestLeft = -1;
      let bestRight = -1;
      let bestScore = 0;
      for (let directionIndex = 0; directionIndex < directions.length; directionIndex += 1) {
        const dx = directions[directionIndex][0] * radius;
        const dy = directions[directionIndex][1] * radius;
        const left = ((y - dy) * width + x - dx) * 4;
        const right = ((y + dy) * width + x + dx) * 4;
        const leftLuma = luma(source, left);
        const rightLuma = luma(source, right);
        const score = Math.min(leftLuma, rightLuma) - targetLuma;
        if (score > bestScore && score >= 18) {
          bestScore = score;
          bestLeft = left;
          bestRight = right;
        }
      }
      if (bestLeft >= 0 && bestRight >= 0) {
        pixels[targetOffset] = byte((source[bestLeft] + source[bestRight]) / 2);
        pixels[targetOffset + 1] = byte((source[bestLeft + 1] + source[bestRight + 1]) / 2);
        pixels[targetOffset + 2] = byte((source[bestLeft + 2] + source[bestRight + 2]) / 2);
      }
    }
  }
}
