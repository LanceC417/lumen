import type { AlignmentEstimate } from './MultiScaleAlignmentMath';

export type WorkflowTaskPoolBlendMethod = 'average' | 'median' | 'maximum' | 'minimum';
export type WorkflowTaskPoolStackIntent = 'denoise' | 'long-exposure' | 'remove-people' | 'light-trails';

export interface WorkflowStackStripeOptions {
  method: WorkflowTaskPoolBlendMethod;
  intent: WorkflowTaskPoolStackIntent;
  referenceIndex: number;
  outlierRejection: number;
  motionSmoothing: number;
  objectSensitivity: number;
  trailGapRepairRadius: number;
}

export interface WorkflowTaskPoolComputationControl {
  checkpoint?: (completedOperations: number, totalOperations: number) => void;
}

const CHECKPOINT_PIXEL_INTERVAL: number = 1024;

function byte(value: number): number {
  return Math.max(0, Math.min(255, Math.round(value)));
}

function median(values: number[]): number {
  values.sort((left: number, right: number): number => left - right);
  const middle = Math.floor(values.length / 2);
  return values.length % 2 === 0 ? (values[middle - 1] + values[middle]) / 2 : values[middle];
}

function checkpoint(control: WorkflowTaskPoolComputationControl | undefined,
  completed: number, total: number, force: boolean = false): void {
  if (control?.checkpoint !== undefined &&
    (force || completed === 0 || completed === total || completed % CHECKPOINT_PIXEL_INTERVAL === 0)) {
    control.checkpoint(completed, total);
  }
}

function requireStripe(samples: Uint8Array[], pixelCount: number, options: WorkflowStackStripeOptions): void {
  if (!Number.isInteger(pixelCount) || pixelCount <= 0 || samples.length === 0) {
    throw new RangeError('Stack stripe requires at least one non-empty pixel buffer');
  }
  const requiredLength = pixelCount * 4;
  for (let index = 0; index < samples.length; index += 1) {
    if (samples[index].length !== requiredLength) {
      throw new RangeError('Stack stripe sample length does not match pixel count');
    }
  }
  if (!Number.isInteger(options.referenceIndex) || options.referenceIndex < 0 ||
    options.referenceIndex >= samples.length) {
    throw new RangeError('Stack stripe reference index is outside the sample set');
  }
}

function stackBase(samples: Uint8Array[], output: Uint8Array, pixelCount: number,
  options: WorkflowStackStripeOptions, completedBase: number, totalOperations: number,
  control?: WorkflowTaskPoolComputationControl): number {
  const values: number[] = [];
  const rejectionStrength = Math.max(0, Math.min(100, options.outlierRejection));
  const rejectionThreshold = rejectionStrength === 0 ? 255 : 128 - rejectionStrength * 1.04;
  const movingThreshold = 64 - Math.max(0, Math.min(100, options.objectSensitivity)) * 0.5;
  for (let pixel = 0; pixel < pixelCount; pixel += 1) {
    checkpoint(control, completedBase + pixel, totalOperations);
    const offset = pixel * 4;
    let moving = false;
    if (options.intent === 'remove-people') {
      let minimumLuma = 255;
      let maximumLuma = 0;
      for (let frame = 0; frame < samples.length; frame += 1) {
        const source = samples[frame];
        const luma = source[offset] * 0.2126 + source[offset + 1] * 0.7152 + source[offset + 2] * 0.0722;
        minimumLuma = Math.min(minimumLuma, luma);
        maximumLuma = Math.max(maximumLuma, luma);
      }
      moving = maximumLuma - minimumLuma >= movingThreshold;
    }
    for (let channel = 0; channel < 4; channel += 1) {
      values.length = 0;
      let sum = 0;
      let minimum = 255;
      let maximum = 0;
      for (let frame = 0; frame < samples.length; frame += 1) {
        const value = samples[frame][offset + channel];
        values.push(value);
        sum += value;
        minimum = Math.min(minimum, value);
        maximum = Math.max(maximum, value);
      }
      if (options.intent === 'denoise') {
        const center = median(values);
        let acceptedSum = 0;
        let acceptedCount = 0;
        for (let index = 0; index < values.length; index += 1) {
          if (Math.abs(values[index] - center) <= rejectionThreshold) {
            acceptedSum += values[index];
            acceptedCount += 1;
          }
        }
        output[offset + channel] = byte(acceptedCount === 0 ? center : acceptedSum / acceptedCount);
      } else if (options.intent === 'remove-people') {
        output[offset + channel] = byte(moving ? median(values) : sum / samples.length);
      } else if (options.method === 'median') {
        output[offset + channel] = byte(median(values));
      } else if (options.method === 'maximum') {
        output[offset + channel] = maximum;
      } else if (options.method === 'minimum') {
        output[offset + channel] = minimum;
      } else {
        output[offset + channel] = byte(sum / samples.length);
      }
    }
  }
  const completed = completedBase + pixelCount;
  checkpoint(control, completed, totalOperations, true);
  return completed;
}

function smoothLongExposure(output: Uint8Array, reference: Uint8Array, pixelCount: number,
  smoothing: number, completedBase: number, totalOperations: number,
  control?: WorkflowTaskPoolComputationControl): number {
  const amount = Math.max(0, Math.min(100, smoothing)) / 100;
  for (let pixel = 0; pixel < pixelCount; pixel += 1) {
    checkpoint(control, completedBase + pixel, totalOperations);
    const offset = pixel * 4;
    output[offset] = byte(reference[offset] * (1 - amount) + output[offset] * amount);
    output[offset + 1] = byte(reference[offset + 1] * (1 - amount) + output[offset + 1] * amount);
    output[offset + 2] = byte(reference[offset + 2] * (1 - amount) + output[offset + 2] * amount);
    output[offset + 3] = byte(reference[offset + 3] * (1 - amount) + output[offset + 3] * amount);
  }
  const completed = completedBase + pixelCount;
  checkpoint(control, completed, totalOperations, true);
  return completed;
}

function luma(source: Uint8Array, offset: number): number {
  return source[offset] * 0.2126 + source[offset + 1] * 0.7152 + source[offset + 2] * 0.0722;
}

function repairTrailGaps(output: Uint8Array, width: number, height: number, requestedRadius: number,
  completedBase: number, totalOperations: number,
  control?: WorkflowTaskPoolComputationControl): number {
  const radius = Math.max(0, Math.min(3, Math.round(requestedRadius)));
  const pixelCount = width * height;
  if (radius > 0 && width >= 3 && height >= 3) {
    const source = new Uint8Array(output);
    const directions: number[][] = [[1, 0], [0, 1], [1, 1], [1, -1]];
    for (let y = 0; y < height; y += 1) {
      checkpoint(control, completedBase + y * width, totalOperations);
      if (y < radius || y >= height - radius) {
        continue;
      }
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
          const score = Math.min(luma(source, left), luma(source, right)) - targetLuma;
          if (score > bestScore && score >= 18) {
            bestScore = score;
            bestLeft = left;
            bestRight = right;
          }
        }
        if (bestLeft >= 0 && bestRight >= 0) {
          output[targetOffset] = byte((source[bestLeft] + source[bestRight]) / 2);
          output[targetOffset + 1] = byte((source[bestLeft + 1] + source[bestRight + 1]) / 2);
          output[targetOffset + 2] = byte((source[bestLeft + 2] + source[bestRight + 2]) / 2);
        }
      }
    }
  }
  const completed = completedBase + pixelCount;
  checkpoint(control, completed, totalOperations, true);
  return completed;
}

function normalizeAlpha(output: Uint8Array, pixelCount: number, completedBase: number,
  totalOperations: number, control?: WorkflowTaskPoolComputationControl): void {
  for (let pixel = 0; pixel < pixelCount; pixel += 1) {
    checkpoint(control, completedBase + pixel, totalOperations);
    const offset = pixel * 4;
    const alpha = output[offset + 3];
    if (alpha !== 0 && alpha !== 255) {
      const scale = 255 / alpha;
      output[offset] = byte(output[offset] * scale);
      output[offset + 1] = byte(output[offset + 1] * scale);
      output[offset + 2] = byte(output[offset + 2] * scale);
      output[offset + 3] = 255;
    }
  }
  checkpoint(control, totalOperations, totalOperations, true);
}

/**
 * 纯 CPU 的完整堆栈条带融合。输入、参数和返回值均可序列化，供 HarmonyOS TaskPool
 * 工作线程直接调用；文件读取、条带落盘和作业仓储仍由调用方负责。
 */
export function fuseWorkflowStackStripe(samples: Uint8Array[], width: number, height: number,
  options: WorkflowStackStripeOptions, control?: WorkflowTaskPoolComputationControl): Uint8Array {
  const pixelCount = width * height;
  requireStripe(samples, pixelCount, options);
  const hasPostProcess = options.intent === 'long-exposure' || options.intent === 'light-trails';
  const totalOperations = pixelCount * (hasPostProcess ? 3 : 2);
  checkpoint(control, 0, totalOperations, true);
  const output = new Uint8Array(pixelCount * 4);
  let completed = stackBase(samples, output, pixelCount, options, 0, totalOperations, control);
  if (options.intent === 'long-exposure') {
    completed = smoothLongExposure(
      output, samples[options.referenceIndex], pixelCount, options.motionSmoothing,
      completed, totalOperations, control
    );
  } else if (options.intent === 'light-trails') {
    completed = repairTrailGaps(
      output, width, height, options.trailGapRepairRadius, completed, totalOperations, control
    );
  }
  normalizeAlpha(output, pixelCount, completed, totalOperations, control);
  return output;
}

export function encodeWorkflowAlignmentResult(result: AlignmentEstimate): string {
  return JSON.stringify(result);
}

export function decodeWorkflowAlignmentResult(payload: string): AlignmentEstimate {
  const result = JSON.parse(payload) as AlignmentEstimate;
  if (!Number.isFinite(result.dx) || !Number.isFinite(result.dy) ||
    !Number.isFinite(result.rotationRadians) || !Number.isFinite(result.scale) || result.scale <= 0 ||
    !Number.isFinite(result.score) || !Number.isFinite(result.confidence) ||
    !Number.isFinite(result.overlapRatio) || !Number.isFinite(result.peakMargin)) {
    throw new RangeError('Alignment worker returned an invalid result');
  }
  return result;
}

export function isWorkflowTaskPoolCancellation(cancelled: boolean, message: string): boolean {
  const normalized = message.toLowerCase();
  return cancelled || message.indexOf('LUMEN_WORKFLOW_TASKPOOL_CANCELLED') >= 0 ||
    normalized.indexOf('cancel') >= 0 || normalized.indexOf('取消') >= 0;
}
