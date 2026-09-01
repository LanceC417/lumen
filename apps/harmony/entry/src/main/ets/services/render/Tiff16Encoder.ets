import { fileIo } from '@kit.CoreFileKit';
import { buildTiff16Layout, Tiff16Metadata } from './Tiff16Layout';
import {
  createRgba16SrgbDescriptor,
  createRgba8SrgbDescriptor,
  PixelBufferDescriptor
} from './PixelBufferDescriptor';
import { encodeTiff16PixelChunk } from './Tiff16PixelMath';

export interface Tiff16EncodeProgress {
  completedPixels: number;
  totalPixels: number;
}

export type Tiff16EncodeProgressHandler = (progress: Tiff16EncodeProgress) => void;

export interface Tiff16EncodeResult {
  bytesWritten: number;
  metadataItemCount: number;
  channelCount: 3 | 4;
  sourceEffectiveBitsPerChannel: number;
}

const PIXELS_PER_CHUNK = 32_768;

/**
 * 将 RGBA8888 合成结果写入 16-bit/通道 Classic TIFF 容器。
 * 当前入口的有效精度仍为 8-bit；value × 257 只是无损数值扩展，不恢复已经丢失的色阶。
 * 真正的 UINT16 工作缓冲必须走 encodeUint16ToFile，并显式携带有效位深。
 */
export class Tiff16Encoder {
  static async encodeToFile(
    destinationFd: number,
    rgbaPixels: Uint8Array,
    width: number,
    height: number,
    preserveAlpha: boolean,
    metadata?: Tiff16Metadata,
    iccProfile?: Uint8Array,
    onProgress?: Tiff16EncodeProgressHandler
  ): Promise<Tiff16EncodeResult> {
    const alpha = preserveAlpha ? 'STRAIGHT' : 'OPAQUE';
    return Tiff16Encoder.encodeBufferToFile(destinationFd, rgbaPixels,
      createRgba8SrgbDescriptor(width, height, alpha), preserveAlpha, metadata, iccProfile, onProgress);
  }

  /** 供真正的 UINT16 sRGB 渲染结果使用；不会把 RGBA8888 冒充成高有效精度。 */
  static async encodeUint16ToFile(
    destinationFd: number,
    rgbaPixels: Uint16Array,
    width: number,
    height: number,
    preserveAlpha: boolean,
    effectiveBitsPerChannel: number,
    metadata?: Tiff16Metadata,
    iccProfile?: Uint8Array,
    onProgress?: Tiff16EncodeProgressHandler
  ): Promise<Tiff16EncodeResult> {
    const alpha = preserveAlpha ? 'STRAIGHT' : 'OPAQUE';
    return Tiff16Encoder.encodeBufferToFile(destinationFd, rgbaPixels,
      createRgba16SrgbDescriptor(width, height, alpha, effectiveBitsPerChannel),
      preserveAlpha, metadata, iccProfile, onProgress);
  }

  private static async encodeBufferToFile(
    destinationFd: number,
    rgbaPixels: Uint8Array | Uint16Array,
    descriptor: PixelBufferDescriptor,
    preserveAlpha: boolean,
    metadata?: Tiff16Metadata,
    iccProfile?: Uint8Array,
    onProgress?: Tiff16EncodeProgressHandler
  ): Promise<Tiff16EncodeResult> {
    const width = descriptor.width;
    const height = descriptor.height;
    const totalPixels = width * height;
    const layout = buildTiff16Layout(width, height, preserveAlpha, metadata, iccProfile);
    await Tiff16Encoder.writeAll(destinationFd, layout.header);

    let completedPixels = 0;
    while (completedPixels < totalPixels) {
      const chunkPixels = Math.min(PIXELS_PER_CHUNK, totalPixels - completedPixels);
      const chunkBuffer = encodeTiff16PixelChunk(
        rgbaPixels, descriptor, completedPixels, chunkPixels, preserveAlpha);
      await Tiff16Encoder.writeAll(destinationFd, chunkBuffer);
      completedPixels += chunkPixels;
      if (onProgress !== undefined) {
        try {
          onProgress({ completedPixels, totalPixels });
        } catch (_error) {
        }
      }
      await Tiff16Encoder.yieldToUi();
    }
    fileIo.fsyncSync(destinationFd);
    return {
      bytesWritten: layout.pixelOffset + layout.pixelByteCount,
      metadataItemCount: layout.metadataItemCount,
      channelCount: layout.channelCount,
      sourceEffectiveBitsPerChannel: descriptor.effectiveBitsPerChannel
    };
  }

  private static async writeAll(fd: number, buffer: ArrayBuffer): Promise<void> {
    let writtenTotal = 0;
    while (writtenTotal < buffer.byteLength) {
      const remaining = writtenTotal === 0 ? buffer : buffer.slice(writtenTotal);
      const written = await fileIo.write(fd, remaining);
      if (written <= 0) {
        throw new Error('写入 TIFF 文件时没有写入任何数据');
      }
      writtenTotal += written;
    }
  }

  private static async yieldToUi(): Promise<void> {
    return new Promise<void>((resolve: () => void) => {
      setTimeout(resolve, 0);
    });
  }
}
