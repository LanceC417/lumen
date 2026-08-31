import { WORKFLOW_MAX_PANORAMA_OUTPUT_PIXELS } from './WorkflowStripeMath.ts';

const MIB = 1024 * 1024;
const GIB = 1024 * MIB;

export interface WorkflowDiskFrame {
  assetId: string;
  width: number;
  height: number;
  milkyWayRole?: string;
}

export interface WorkflowDiskBudgetRequest {
  workflowKind: string;
  frames: WorkflowDiskFrame[];
  referenceAssetId: string;
  hdrMergeMode?: string;
  timelapseOutputFormat?: string;
  timelapseFramesPerSecond?: number;
  /** 只扣除当前算法版本且封套完整的已渲染延时帧，不把一般 scratch 当作可复用缓存。 */
  reusableTimelapseFrames?: number;
}

export interface WorkflowDiskBudget {
  sourceFrameCount: number;
  outputPixels: number;
  scratchBytes: number;
  outputBytes: number;
  temporaryBytes: number;
  safetyBytes: number;
  requiredAdditionalBytes: number;
}

export interface WorkflowDiskBudgetDecision {
  availableBytes: number;
  shortageBytes: number;
  sufficient: boolean;
}

function safeBytes(value: number): number {
  if (!Number.isSafeInteger(value) || value < 0) {
    throw new RangeError('Workflow disk estimate exceeds the supported numeric range');
  }
  return value;
}

function framePixels(frame: WorkflowDiskFrame): number {
  if (!Number.isInteger(frame.width) || !Number.isInteger(frame.height) ||
    frame.width <= 0 || frame.height <= 0) {
    throw new RangeError('Workflow disk estimate requires validated image dimensions');
  }
  return safeBytes(frame.width * frame.height);
}

/** 使用未压缩 RGBA 上界，加过滤字节、编码块/色彩元数据余量；不假设照片一定高压缩。 */
export function workflowPngDiskUpperBound(pixels: number, height: number): number {
  if (!Number.isSafeInteger(pixels) || pixels <= 0 || !Number.isInteger(height) || height <= 0) {
    throw new RangeError('Workflow PNG disk dimensions are invalid');
  }
  return safeBytes(Math.ceil(safeBytes(pixels * 4) * 1.002) + height + 64 * 1024);
}

/**
 * 估算尚需写入应用沙箱的空间，不重复计算已经复制好的输入素材。
 * 全景未求解前按归一化素材面积总和的2倍估算画布，受真实120MP输出门禁约束；
 * 延时按所有参与帧保留计算，不提前假定坏帧剔除会减少输出。
 */
export function estimateWorkflowDiskBudget(request: WorkflowDiskBudgetRequest): WorkflowDiskBudget {
  if (request.frames.length === 0) throw new RangeError('Workflow disk estimate requires source frames');
  let sourcePixels = 0;
  let maximumPixels = 0;
  let maximumHeight = 0;
  let galaxySourcePixels = 0;
  let reference: WorkflowDiskFrame | undefined = undefined;
  for (const frame of request.frames) {
    const pixels = framePixels(frame);
    sourcePixels = safeBytes(sourcePixels + pixels);
    maximumPixels = Math.max(maximumPixels, pixels);
    maximumHeight = Math.max(maximumHeight, frame.height, frame.width);
    const coordinateCount = frame.milkyWayRole === 'sky' || frame.milkyWayRole === 'ground' ? 1 : 2;
    galaxySourcePixels = safeBytes(galaxySourcePixels + pixels * coordinateCount);
    if (frame.assetId === request.referenceAssetId) reference = frame;
  }
  if (reference === undefined) throw new RangeError('Workflow disk estimate reference frame is missing');
  const frameCount = request.frames.length;
  const rgba = safeBytes(maximumPixels * 4);
  const png = workflowPngDiskUpperBound(maximumPixels, maximumHeight);
  let outputPixels = maximumPixels;
  let scratchBytes = 0;
  let outputBytes = 0;
  // 一份原子写入/宽色域转换临时文件，以及最终主图的项目挂接副本。
  let temporaryBytes = png * 2;
  switch (request.workflowKind) {
    case 'hdr': {
      const radiance = request.hdrMergeMode === 'natural-fusion' ? 0 : maximumPixels * 12;
      scratchBytes = sourcePixels * 4 + rgba * 2 + radiance;
      outputBytes = png * 2 + radiance;
      break;
    }
    case 'focus-stack':
    case 'stack':
      scratchBytes = sourcePixels * 4 + rgba * 2;
      outputBytes = png * 2;
      break;
    case 'milky-way-star-reduction':
      scratchBytes = frameCount <= 1 ? rgba * 2 : galaxySourcePixels * 4 + rgba * 5;
      outputBytes = png * (frameCount <= 1 ? 3 : 7);
      break;
    case 'panorama': {
      let normalizedPixels = 0;
      // EXIF旋转在解码后才应用；两种轴向都计算，避免纵向参考帧使估计偏小。
      let swappedNormalizedPixels = 0;
      for (const frame of request.frames) {
        normalizedPixels = safeBytes(normalizedPixels +
          Math.max(1, Math.round(frame.width * reference.height / frame.height)) * reference.height);
        swappedNormalizedPixels = safeBytes(swappedNormalizedPixels +
          Math.max(1, Math.round(frame.height * reference.width / frame.width)) * reference.width);
      }
      const normalizedSourcePixels = Math.max(normalizedPixels, swappedNormalizedPixels);
      outputPixels = Math.min(WORKFLOW_MAX_PANORAMA_OUTPUT_PIXELS, safeBytes(normalizedSourcePixels * 2));
      const outputPng = workflowPngDiskUpperBound(outputPixels, outputPixels);
      // 来源RGBA、原始合成/接缝图、裁切副本、两个最终PNG会同时存在。
      scratchBytes = normalizedSourcePixels * 4 + outputPixels * 4 * 4;
      outputBytes = outputPng * 2;
      temporaryBytes = outputPng * 2;
      break;
    }
    case 'timelapse': {
      const reused = request.reusableTimelapseFrames ?? 0;
      if (!Number.isInteger(reused) || reused < 0 || reused > frameCount) {
        throw new RangeError('Workflow reusable frame count is invalid');
      }
      outputBytes = png * (frameCount - reused);
      temporaryBytes = png;
      if (request.timelapseOutputFormat === 'mp4') {
        const fps = request.timelapseFramesPerSecond ?? 25;
        if (!Number.isInteger(fps) || fps < 1 || fps > 120) {
          throw new RangeError('Workflow video frame rate is invalid');
        }
        const bitrate = Math.max(2_000_000, Math.min(80_000_000, Math.round(maximumPixels * fps * 0.1)));
        const videoBytes = safeBytes(Math.ceil(bitrate * frameCount / fps / 8 * 1.25) + MIB);
        outputBytes += videoBytes;
        temporaryBytes += videoBytes; // 成片复制/交付不与帧序列互斥。
      }
      break;
    }
    default:
      throw new RangeError('Workflow disk estimate kind is unsupported');
  }
  scratchBytes = safeBytes(scratchBytes);
  outputBytes = safeBytes(outputBytes + MIB); // 诊断清单、索引及路径元数据。
  temporaryBytes = safeBytes(temporaryBytes);
  const payloadBytes = safeBytes(scratchBytes + outputBytes + temporaryBytes);
  const safetyBytes = Math.max(16 * MIB, Math.min(512 * MIB, Math.ceil(payloadBytes * 0.1)));
  return {
    sourceFrameCount: frameCount, outputPixels, scratchBytes, outputBytes, temporaryBytes, safetyBytes,
    requiredAdditionalBytes: safeBytes(payloadBytes + safetyBytes)
  };
}

export function evaluateWorkflowDiskBudget(requiredBytes: number, freeBytes: number,
  reservedBytes: number = 0): WorkflowDiskBudgetDecision {
  safeBytes(requiredBytes);
  safeBytes(freeBytes);
  safeBytes(reservedBytes);
  const availableBytes = Math.max(0, freeBytes - reservedBytes);
  const shortageBytes = Math.max(0, requiredBytes - availableBytes);
  return { availableBytes, shortageBytes, sufficient: shortageBytes === 0 };
}

export function formatWorkflowDiskBytes(bytes: number): string {
  const value = Math.max(0, bytes);
  return value >= GIB ? `${(value / GIB).toFixed(1)} GB` : `${Math.ceil(value / MIB)} MB`;
}
