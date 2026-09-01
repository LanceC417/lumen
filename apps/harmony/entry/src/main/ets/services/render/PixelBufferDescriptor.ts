export type PixelSampleStorage = 'UINT8' | 'UINT16' | 'FLOAT16' | 'FLOAT32';
export type PixelTransfer = 'SRGB_ENCODED' | 'SCENE_LINEAR';
export type PixelPrimaries = 'SRGB' | 'DISPLAY_P3' | 'ADOBE_RGB' | 'PROPHOTO_RGB';
export type PixelAlphaMode = 'OPAQUE' | 'STRAIGHT' | 'PREMULTIPLIED';
export type PixelComponentOrder = 'RGBA';

export interface PixelBufferDescriptor {
  width: number;
  height: number;
  rowStrideBytes: number;
  storage: PixelSampleStorage;
  transfer: PixelTransfer;
  primaries: PixelPrimaries;
  alpha: PixelAlphaMode;
  componentOrder: PixelComponentOrder;
  effectiveBitsPerChannel: number;
}

export interface PixelBufferValidation {
  bytesPerComponent: number;
  minimumRowBytes: number;
  requiredByteLength: number;
}

/**
 * 像素缓冲的位深、传递函数、原色、alpha 和行跨度必须作为一个整体传递。
 * 仅有 Uint8Array/Float32Array 类型不足以说明像素含义，尤其不能由容器位深反推有效精度。
 */
export function validatePixelBufferDescriptor(descriptor: PixelBufferDescriptor): PixelBufferValidation {
  if (!Number.isSafeInteger(descriptor.width) || descriptor.width < 1 ||
    !Number.isSafeInteger(descriptor.height) || descriptor.height < 1) {
    throw new RangeError('像素缓冲尺寸必须是正安全整数');
  }
  const bytesPerComponent = bytesForStorage(descriptor.storage);
  const storageBits = bytesPerComponent * 8;
  if (!Number.isInteger(descriptor.effectiveBitsPerChannel) || descriptor.effectiveBitsPerChannel < 1 ||
    descriptor.effectiveBitsPerChannel > storageBits) {
    throw new RangeError('有效位深必须是正整数，且不能超过样本存储位宽');
  }
  if (descriptor.componentOrder !== 'RGBA') throw new RangeError('当前缓冲契约只接受 RGBA 通道顺序');
  if (!['SRGB_ENCODED', 'SCENE_LINEAR'].includes(descriptor.transfer) ||
    !['SRGB', 'DISPLAY_P3', 'ADOBE_RGB', 'PROPHOTO_RGB'].includes(descriptor.primaries) ||
    !['OPAQUE', 'STRAIGHT', 'PREMULTIPLIED'].includes(descriptor.alpha)) {
    throw new RangeError('像素缓冲包含不受支持的色彩或 alpha 语义');
  }
  const minimumRowBytes = descriptor.width * 4 * bytesPerComponent;
  if (!Number.isSafeInteger(descriptor.rowStrideBytes) || descriptor.rowStrideBytes < minimumRowBytes ||
    descriptor.rowStrideBytes % bytesPerComponent !== 0) {
    throw new RangeError('像素缓冲行跨度小于有效像素行，或没有按样本宽度对齐');
  }
  const requiredByteLength = descriptor.rowStrideBytes * descriptor.height;
  if (!Number.isSafeInteger(requiredByteLength)) throw new RangeError('像素缓冲字节数超过安全整数范围');
  return { bytesPerComponent, minimumRowBytes, requiredByteLength };
}

export function assertPixelBufferByteLength(descriptor: PixelBufferDescriptor, byteLength: number): void {
  const validated = validatePixelBufferDescriptor(descriptor);
  if (!Number.isSafeInteger(byteLength) || byteLength < validated.requiredByteLength) {
    throw new RangeError(`像素缓冲不足：至少需要 ${validated.requiredByteLength} 字节`);
  }
}

export function createRgba8SrgbDescriptor(width: number, height: number,
  alpha: PixelAlphaMode = 'STRAIGHT'): PixelBufferDescriptor {
  return {
    width, height, rowStrideBytes: width * 4, storage: 'UINT8', transfer: 'SRGB_ENCODED',
    primaries: 'SRGB', alpha, componentOrder: 'RGBA', effectiveBitsPerChannel: 8
  };
}

export function createRgba16SrgbDescriptor(width: number, height: number,
  alpha: PixelAlphaMode = 'STRAIGHT', effectiveBitsPerChannel: number = 16): PixelBufferDescriptor {
  return {
    width, height, rowStrideBytes: width * 8, storage: 'UINT16', transfer: 'SRGB_ENCODED',
    primaries: 'SRGB', alpha, componentOrder: 'RGBA', effectiveBitsPerChannel
  };
}

function bytesForStorage(storage: PixelSampleStorage): number {
  if (storage === 'UINT8') return 1;
  if (storage === 'UINT16' || storage === 'FLOAT16') return 2;
  if (storage === 'FLOAT32') return 4;
  throw new RangeError(`不受支持的像素样本存储：${storage}`);
}
