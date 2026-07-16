import { fileIo } from '@kit.CoreFileKit';
import { buildTiff16Layout, Tiff16Metadata } from './Tiff16Layout';

export interface Tiff16EncodeProgress {
  completedPixels: number;
  totalPixels: number;
}

export type Tiff16EncodeProgressHandler = (progress: Tiff16EncodeProgress) => void;

export interface Tiff16EncodeResult {
  bytesWritten: number;
  metadataItemCount: number;
  channelCount: 3 | 4;
}

const PIXELS_PER_CHUNK = 32_768;

/**
 * 将 RGBA8888 合成结果编码为真正的 16-bit/通道 Classic TIFF。
 * 当前编辑管线的源画布为 8-bit，因此使用 value * 257 无损映射到完整 16-bit 数值域；
 * 编码器不会宣称恢复源文件中已经丢失的精度。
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
    const totalPixels = width * height;
    if (!Number.isSafeInteger(totalPixels) || rgbaPixels.length < totalPixels * 4) {
      throw new Error('RGBA 画布尺寸与像素缓冲区不一致');
    }
    const layout = buildTiff16Layout(width, height, preserveAlpha, metadata, iccProfile);
    await Tiff16Encoder.writeAll(destinationFd, layout.header);

    let completedPixels = 0;
    while (completedPixels < totalPixels) {
      const chunkPixels = Math.min(PIXELS_PER_CHUNK, totalPixels - completedPixels);
      const chunkBuffer = new ArrayBuffer(chunkPixels * layout.channelCount * 2);
      const chunkView = new DataView(chunkBuffer);
      for (let pixelIndex = 0; pixelIndex < chunkPixels; pixelIndex += 1) {
        const sourceOffset = (completedPixels + pixelIndex) * 4;
        const targetOffset = pixelIndex * layout.channelCount * 2;
        chunkView.setUint16(targetOffset, rgbaPixels[sourceOffset] * 257, true);
        chunkView.setUint16(targetOffset + 2, rgbaPixels[sourceOffset + 1] * 257, true);
        chunkView.setUint16(targetOffset + 4, rgbaPixels[sourceOffset + 2] * 257, true);
        if (layout.channelCount === 4) {
          chunkView.setUint16(targetOffset + 6, rgbaPixels[sourceOffset + 3] * 257, true);
        }
      }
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
      channelCount: layout.channelCount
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
