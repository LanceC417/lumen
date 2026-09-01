import {
  assertPixelBufferByteLength,
  validatePixelBufferDescriptor
} from './PixelBufferDescriptor.ts';
import type { PixelBufferDescriptor } from './PixelBufferDescriptor.ts';

/**
 * 将 RGBA UINT8/UINT16 的一个像素区间编码为 TIFF little-endian unsigned 16-bit chunky 数据。
 * UINT8 仅作 value×257 的无损数值扩展；UINT16 原样写入，二者的有效精度由 descriptor 保留。
 */
export function encodeTiff16PixelChunk(
  source: Uint8Array | Uint16Array,
  descriptor: PixelBufferDescriptor,
  firstPixel: number,
  pixelCount: number,
  preserveAlpha: boolean
): ArrayBuffer {
  const validation = validatePixelBufferDescriptor(descriptor);
  assertPixelBufferByteLength(descriptor, source.byteLength);
  if (descriptor.storage !== 'UINT8' && descriptor.storage !== 'UINT16') {
    throw new RangeError('TIFF 16-bit 整数编码只接受 UINT8 或 UINT16 RGBA 缓冲');
  }
  if ((descriptor.storage === 'UINT8') !== (source instanceof Uint8Array)) {
    throw new RangeError('像素数组类型与 descriptor.storage 不一致');
  }
  const totalPixels = descriptor.width * descriptor.height;
  if (!Number.isSafeInteger(firstPixel) || !Number.isSafeInteger(pixelCount) || firstPixel < 0 ||
    pixelCount < 0 || firstPixel + pixelCount > totalPixels) {
    throw new RangeError('TIFF 像素分块范围越界');
  }
  const channelCount = preserveAlpha ? 4 : 3;
  const target = new ArrayBuffer(pixelCount * channelCount * 2);
  const view = new DataView(target);
  const componentsPerStride = descriptor.rowStrideBytes / validation.bytesPerComponent;
  for (let index = 0; index < pixelCount; index += 1) {
    const sourcePixel = firstPixel + index;
    const row = Math.floor(sourcePixel / descriptor.width);
    const column = sourcePixel % descriptor.width;
    const sourceOffset = row * componentsPerStride + column * 4;
    const targetOffset = index * channelCount * 2;
    for (let channel = 0; channel < channelCount; channel += 1) {
      const value = source[sourceOffset + channel];
      view.setUint16(targetOffset + channel * 2,
        descriptor.storage === 'UINT8' ? value * 257 : value, true);
    }
  }
  return target;
}
