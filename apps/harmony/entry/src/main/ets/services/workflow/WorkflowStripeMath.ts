export const WORKFLOW_MEMORY_BUDGET_BYTES = 320 * 1024 * 1024;
export const WORKFLOW_STRIPE_WORKING_BUDGET_BYTES = 56 * 1024 * 1024;
export const WORKFLOW_MAX_SOURCE_PIXELS = 24_000_000;
/** 100MP 是 MVP 压力验收下限；实际合成必须走条带，不能据此分配整图缓冲。 */
export const WORKFLOW_MAX_PANORAMA_OUTPUT_PIXELS = 120_000_000;
export const WORKFLOW_MAX_STRIPE_PIXELS = 1_048_576;

export interface WorkflowStripePlan {
  rows: number;
  stripePixels: number;
  workingBytes: number;
}

export interface WorkflowRasterPlacement {
  x: number;
  y: number;
  width: number;
  height: number;
}

export interface WorkflowPanoramaBounds {
  minimumX: number;
  minimumY: number;
  maximumX: number;
  maximumY: number;
  width: number;
  height: number;
  pixelCount: number;
}

/**
 * 以工作缓冲字节数而非整图像素数规划条带。即使中值堆栈达到合同上限的 500 帧，
 * 每条带也会自动收窄，而不会把所有帧或整图统计量同时放进堆内存。
 * haloRows 用于需要上下邻域的后处理：rows 只计最终写出的核心行，stripePixels / workingBytes
 * 则包含两侧邻域的最坏情况，不能先用满预算再额外追加邻域缓冲。整图已可容纳时不重复预留。
 */
export function planWorkflowStripe(
  width: number,
  height: number,
  workingBytesPerPixel: number,
  workingBudgetBytes: number = WORKFLOW_STRIPE_WORKING_BUDGET_BYTES,
  haloRows: number = 0
): WorkflowStripePlan {
  if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0 ||
    !Number.isFinite(workingBytesPerPixel) || workingBytesPerPixel <= 0 ||
    !Number.isInteger(haloRows) || haloRows < 0 ||
    !Number.isFinite(workingBudgetBytes) || workingBudgetBytes < width * workingBytesPerPixel) {
    throw new RangeError('Workflow stripe dimensions or memory budget are invalid');
  }
  const budgetPixels = Math.max(1, Math.floor(workingBudgetBytes / workingBytesPerPixel));
  const stripePixelsLimit = Math.min(WORKFLOW_MAX_STRIPE_PIXELS, budgetPixels);
  const availableRows = Math.max(1, Math.min(height, Math.floor(stripePixelsLimit / width)));
  const rows = availableRows === height ? height : availableRows - haloRows * 2;
  if (rows < 1) {
    // 无法容纳一个核心行及完整邻域时必须拒绝，不能静默截短邻域而改变星轨结果。
    throw new RangeError('条带内存预算不足以容纳核心行及完整邻域');
  }
  const stripePixels = width * Math.min(height, rows + haloRows * 2);
  return {
    rows,
    stripePixels,
    workingBytes: stripePixels * workingBytesPerPixel
  };
}

/** PixelMap 解码期间按“系统像素面 + JS RGBA 拷贝 + 一个对齐条带”保守估算。 */
export function estimateStripedDecodePeakBytes(width: number, height: number): number {
  const pixelCount = width * height;
  if (!Number.isSafeInteger(pixelCount) || pixelCount <= 0) {
    throw new RangeError('Workflow decode dimensions are invalid');
  }
  const stripe = planWorkflowStripe(width, height, 4);
  return pixelCount * 8 + stripe.stripePixels * 4;
}

export function calculateWorkflowPanoramaBounds(
  placements: WorkflowRasterPlacement[]
): WorkflowPanoramaBounds {
  if (placements.length === 0) {
    throw new RangeError('Panorama requires at least one placement');
  }
  let minimumX = Number.POSITIVE_INFINITY;
  let minimumY = Number.POSITIVE_INFINITY;
  let maximumX = Number.NEGATIVE_INFINITY;
  let maximumY = Number.NEGATIVE_INFINITY;
  for (let index = 0; index < placements.length; index += 1) {
    const placement = placements[index];
    if (!Number.isInteger(placement.x) || !Number.isInteger(placement.y) ||
      !Number.isInteger(placement.width) || !Number.isInteger(placement.height) ||
      placement.width <= 0 || placement.height <= 0) {
      throw new RangeError('Panorama placement is invalid');
    }
    minimumX = Math.min(minimumX, placement.x);
    minimumY = Math.min(minimumY, placement.y);
    maximumX = Math.max(maximumX, placement.x + placement.width);
    maximumY = Math.max(maximumY, placement.y + placement.height);
  }
  const width = maximumX - minimumX;
  const height = maximumY - minimumY;
  const pixelCount = width * height;
  if (!Number.isSafeInteger(pixelCount) || width <= 0 || height <= 0) {
    throw new RangeError('Panorama bounds are invalid');
  }
  return { minimumX, minimumY, maximumX, maximumY, width, height, pixelCount };
}

export type WorkflowPanoramaAxis = 'horizontal' | 'vertical';

export function classifyWorkflowPanoramaAxis(
  deltaX: number,
  deltaY: number,
  frameWidth: number,
  frameHeight: number
): WorkflowPanoramaAxis {
  const normalizedX = Math.abs(deltaX) / Math.max(1, frameWidth);
  const normalizedY = Math.abs(deltaY) / Math.max(1, frameHeight);
  return normalizedX >= normalizedY ? 'horizontal' : 'vertical';
}

/** PNG chunk CRC-32。initial 可用于先喂入类型字节，再喂入数据。 */
export function updateWorkflowCrc32(initial: number, bytes: Uint8Array): number {
  let crc = initial ^ 0xFFFFFFFF;
  for (let index = 0; index < bytes.length; index += 1) {
    crc ^= bytes[index];
    for (let bit = 0; bit < 8; bit += 1) {
      crc = (crc & 1) !== 0 ? (crc >>> 1) ^ 0xEDB88320 : crc >>> 1;
    }
  }
  return (crc ^ 0xFFFFFFFF) >>> 0;
}

/** zlib Adler-32，可跨条带增量调用。 */
export function updateWorkflowAdler32(initial: number, bytes: Uint8Array): number {
  const modulus = 65521;
  let a = initial & 0xFFFF;
  let b = (initial >>> 16) & 0xFFFF;
  for (let index = 0; index < bytes.length; index += 1) {
    a += bytes[index];
    b += a;
    if (index % 4096 === 4095) {
      a %= modulus;
      b %= modulus;
    }
  }
  return (((b % modulus) << 16) | (a % modulus)) >>> 0;
}

/** 构造一个 RFC 1951 stored block；最大 65535 字节，不额外压缩占用整图内存。 */
export function createWorkflowStoredDeflateBlock(data: Uint8Array, finalBlock: boolean): Uint8Array {
  if (data.length <= 0 || data.length > 65_535) {
    throw new RangeError('Stored deflate block length is invalid');
  }
  const output = new Uint8Array(data.length + 5);
  output[0] = finalBlock ? 1 : 0;
  output[1] = data.length & 0xFF;
  output[2] = (data.length >>> 8) & 0xFF;
  const inverse = (~data.length) & 0xFFFF;
  output[3] = inverse & 0xFF;
  output[4] = (inverse >>> 8) & 0xFF;
  output.set(data, 5);
  return output;
}
