import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import {
  createEyedropperColorSample,
  EyedropperColorSample,
  orientedNormalizedToSourcePixel,
  parseExifOrientation
} from './EyedropperMath';

interface SamplerSourceHandle {
  source: image.ImageSource;
  file?: fileIo.File;
}

const MAX_FALLBACK_EDGE: number = 1600;

/** 只读像素采样器：优先让解码器裁出 1 x 1 区域，不把整张高像素照片常驻内存。 */
export class ColorSamplerService {
  static async sampleUri(
    sourceUri: string,
    normalizedX: number,
    normalizedY: number
  ): Promise<EyedropperColorSample> {
    if (sourceUri.trim() === '') {
      throw new Error('没有可供取色的图像');
    }
    const handle = ColorSamplerService.open(sourceUri);
    try {
      const info = await handle.source.getImageInfo(0);
      if (info.size.width < 1 || info.size.height < 1) {
        throw new Error('图像尺寸无效');
      }
      const orientation = parseExifOrientation(await ColorSamplerService.readOrientation(handle.source));
      const sourcePixel = orientedNormalizedToSourcePixel(
        normalizedX,
        normalizedY,
        info.size.width,
        info.size.height,
        orientation
      );
      try {
        return await ColorSamplerService.sampleRegion(handle.source, sourcePixel.x, sourcePixel.y);
      } catch (_regionError) {
        // 个别图片编码器不支持 desiredRegion；退化为最长边 1600 的只读解码，仍按真实落点采样。
        return await ColorSamplerService.sampleFallback(
          handle.source,
          sourcePixel.x,
          sourcePixel.y,
          info.size.width,
          info.size.height
        );
      }
    } catch (error) {
      const message = (error as Error).message;
      throw new Error(message === '' ? '无法读取取色位置' : `无法读取取色位置：${message}`);
    } finally {
      await ColorSamplerService.close(handle);
    }
  }

  private static async sampleRegion(source: image.ImageSource, x: number, y: number): Promise<EyedropperColorSample> {
    let pixelMap: image.PixelMap | undefined = undefined;
    try {
      pixelMap = await source.createPixelMap({
        desiredRegion: { x, y, size: { width: 1, height: 1 } },
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: false
      });
      const decodedInfo = await pixelMap.getImageInfo();
      if (decodedInfo.size.width !== 1 || decodedInfo.size.height !== 1) {
        throw new Error('区域解码没有返回单个像素');
      }
      const buffer = new ArrayBuffer(4);
      await pixelMap.readPixelsToBuffer(buffer);
      const bytes = new Uint8Array(buffer);
      return createEyedropperColorSample(
        bytes[0], bytes[1], bytes[2], bytes[3], decodedInfo.alphaType === image.AlphaType.PREMUL
      );
    } finally {
      if (pixelMap !== undefined) {
        try {
          await pixelMap.release();
        } catch (_error) {
        }
      }
    }
  }

  private static async sampleFallback(
    source: image.ImageSource,
    sourceX: number,
    sourceY: number,
    sourceWidth: number,
    sourceHeight: number
  ): Promise<EyedropperColorSample> {
    const scale = Math.min(1, MAX_FALLBACK_EDGE / Math.max(sourceWidth, sourceHeight));
    const targetWidth = Math.max(1, Math.round(sourceWidth * scale));
    const targetHeight = Math.max(1, Math.round(sourceHeight * scale));
    let pixelMap: image.PixelMap | undefined = undefined;
    try {
      pixelMap = await source.createPixelMap({
        desiredSize: { width: targetWidth, height: targetHeight },
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: false
      });
      const decodedInfo = await pixelMap.getImageInfo();
      const width = decodedInfo.size.width;
      const height = decodedInfo.size.height;
      if (width < 1 || height < 1 || width * height > MAX_FALLBACK_EDGE * MAX_FALLBACK_EDGE * 2) {
        throw new Error('取色预览尺寸超出安全范围');
      }
      const buffer = new ArrayBuffer(width * height * 4);
      await pixelMap.readPixelsToBuffer(buffer);
      const sampledX = Math.max(0, Math.min(width - 1, Math.floor(sourceX / sourceWidth * width)));
      const sampledY = Math.max(0, Math.min(height - 1, Math.floor(sourceY / sourceHeight * height)));
      const offset = (sampledY * width + sampledX) * 4;
      const bytes = new Uint8Array(buffer);
      return createEyedropperColorSample(
        bytes[offset], bytes[offset + 1], bytes[offset + 2], bytes[offset + 3],
        decodedInfo.alphaType === image.AlphaType.PREMUL
      );
    } finally {
      if (pixelMap !== undefined) {
        try {
          await pixelMap.release();
        } catch (_error) {
        }
      }
    }
  }

  private static open(sourceUri: string): SamplerSourceHandle {
    try {
      const file = fileIo.openSync(sourceUri, fileIo.OpenMode.READ_ONLY);
      const source = image.createImageSource(file.fd);
      if (source === undefined) {
        fileIo.closeSync(file);
        throw new Error('图像解码器不可用');
      }
      return { source, file };
    } catch (_fileError) {
      const source = image.createImageSource(sourceUri);
      if (source === undefined) {
        throw new Error('图像文件无法打开');
      }
      return { source };
    }
  }

  private static async close(handle: SamplerSourceHandle): Promise<void> {
    try {
      await handle.source.release();
    } catch (_error) {
    }
    if (handle.file !== undefined) {
      try {
        fileIo.closeSync(handle.file);
      } catch (_error) {
      }
    }
  }

  private static async readOrientation(source: image.ImageSource): Promise<string> {
    try {
      return await source.getImageProperty(image.PropertyKey.ORIENTATION);
    } catch (_error) {
      return '1';
    }
  }
}
