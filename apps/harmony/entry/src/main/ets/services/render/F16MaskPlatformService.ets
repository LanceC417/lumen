import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import {
  MAXIMUM_MASK_EDGE,
  MAXIMUM_MASK_PIXELS
} from '../editor/RasterMaskService';
import {
  f16MaskCoverageFromRgbaTile,
  inspectF16MaskRgbaTile
} from './F16MaskTileMath';
import type { F16MaskCoverageChannel } from './F16MaskTileMath';
import type { GeometryTileRect } from './GeometryMath';

const MASK_PREFLIGHT_TILE_SIZE: number = 512;

export interface F16MaskPlatformHandle {
  source: image.ImageSource;
  file?: fileIo.File;
  width: number;
  height: number;
  coverageChannel: F16MaskCoverageChannel;
}

/** 有界区域读取器；全图预检只扫描小 tile，不常驻完整 RGBA/coverage 蒙版。 */
export class F16MaskPlatformService {
  static async open(uri: string, expectedWidth: number | undefined,
    expectedHeight: number | undefined, isCancelled: () => boolean): Promise<F16MaskPlatformHandle> {
    F16MaskPlatformService.assertNotCancelled(isCancelled);
    if (uri.trim() === '') throw new Error('F16 蒙版像素文件不存在');
    try {
      if (!fileIo.accessSync(uri)) throw new Error('F16 蒙版像素文件不存在');
    } catch (_error) {
      throw new Error('F16 蒙版像素文件不存在');
    }
    const opened = F16MaskPlatformService.openSource(uri);
    try {
      const info = await opened.source.getImageInfo(0);
      F16MaskPlatformService.assertSize(info.size.width, info.size.height);
      if ((expectedWidth !== undefined && expectedWidth !== info.size.width) ||
        (expectedHeight !== undefined && expectedHeight !== info.size.height)) {
        throw new Error(`F16 蒙版尺寸 ${info.size.width} × ${info.size.height} 与项目记录不一致`);
      }
      const coverageChannel = await F16MaskPlatformService.inspectFrame(
        opened.source, info.size.width, info.size.height, isCancelled
      );
      return {
        source: opened.source,
        file: opened.file,
        width: info.size.width,
        height: info.size.height,
        coverageChannel
      };
    } catch (error) {
      await F16MaskPlatformService.close(opened);
      throw error as Error;
    }
  }

  static async readCoverage(handle: F16MaskPlatformHandle, rect: GeometryTileRect,
    isCancelled: () => boolean): Promise<Uint8Array> {
    F16MaskPlatformService.assertRect(rect, handle.width, handle.height, true);
    if (rect.width === 0 || rect.height === 0) return new Uint8Array(0);
    const rgba = await F16MaskPlatformService.decodeRgbaRegion(handle.source, rect, isCancelled);
    return f16MaskCoverageFromRgbaTile(rgba, handle.coverageChannel);
  }

  static async close(handle: F16MaskPlatformHandle): Promise<void> {
    try { await handle.source.release(); } catch (_error) {}
    if (handle.file !== undefined) {
      try { fileIo.closeSync(handle.file); } catch (_error) {}
    }
  }

  private static async inspectFrame(source: image.ImageSource, width: number, height: number,
    isCancelled: () => boolean): Promise<F16MaskCoverageChannel> {
    let hasNonOpaqueAlpha = false;
    for (let y = 0; y < height; y += MASK_PREFLIGHT_TILE_SIZE) {
      for (let x = 0; x < width; x += MASK_PREFLIGHT_TILE_SIZE) {
        const rect: GeometryTileRect = {
          x,
          y,
          width: Math.min(MASK_PREFLIGHT_TILE_SIZE, width - x),
          height: Math.min(MASK_PREFLIGHT_TILE_SIZE, height - y)
        };
        const rgba = await F16MaskPlatformService.decodeRgbaRegion(source, rect, isCancelled);
        if (inspectF16MaskRgbaTile(rgba)) hasNonOpaqueAlpha = true;
      }
    }
    return hasNonOpaqueAlpha ? 'ALPHA' : 'GRAY';
  }

  private static async decodeRgbaRegion(source: image.ImageSource, rect: GeometryTileRect,
    isCancelled: () => boolean): Promise<Uint8Array> {
    F16MaskPlatformService.assertNotCancelled(isCancelled);
    let pixelMap: image.PixelMap | undefined = undefined;
    try {
      pixelMap = await source.createPixelMap({
        desiredRegion: { x: rect.x, y: rect.y, size: { width: rect.width, height: rect.height } },
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: false
      });
      const info = await pixelMap.getImageInfo();
      if (info.size.width !== rect.width || info.size.height !== rect.height ||
        info.pixelFormat !== image.PixelMapFormat.RGBA_8888) {
        throw new Error('ImageKit 没有返回请求的 F16 蒙版区域');
      }
      const buffer = new ArrayBuffer(rect.width * rect.height * 4);
      await pixelMap.readPixelsToBuffer(buffer);
      F16MaskPlatformService.assertNotCancelled(isCancelled);
      return new Uint8Array(buffer);
    } finally {
      if (pixelMap !== undefined) {
        try { await pixelMap.release(); } catch (_error) {}
      }
    }
  }

  private static openSource(uri: string): F16MaskPlatformHandle {
    let file: fileIo.File | undefined = undefined;
    try {
      file = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      const source = image.createImageSource(file.fd);
      if (source !== undefined) {
        return { source, file, width: 0, height: 0, coverageChannel: 'ALPHA' };
      }
    } catch (_error) {}
    if (file !== undefined) try { fileIo.closeSync(file); } catch (_error) {}
    const source = image.createImageSource(uri);
    if (source === undefined) throw new Error('无法打开 F16 蒙版像素文件');
    return { source, width: 0, height: 0, coverageChannel: 'ALPHA' };
  }

  private static assertSize(width: number, height: number): void {
    const pixels = width * height;
    if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0 ||
      width > MAXIMUM_MASK_EDGE || height > MAXIMUM_MASK_EDGE || !Number.isSafeInteger(pixels) ||
      pixels > MAXIMUM_MASK_PIXELS) {
      throw new Error('F16 蒙版尺寸超过本地安全上限');
    }
  }

  private static assertRect(rect: GeometryTileRect, width: number, height: number,
    allowEmpty: boolean): void {
    const minimum = allowEmpty ? 0 : 1;
    if (!Number.isInteger(rect.x) || !Number.isInteger(rect.y) || !Number.isInteger(rect.width) ||
      !Number.isInteger(rect.height) || rect.x < 0 || rect.y < 0 || rect.width < minimum ||
      rect.height < minimum || rect.x + rect.width > width || rect.y + rect.height > height) {
      throw new Error('F16 蒙版区域超出源图');
    }
  }

  private static assertNotCancelled(isCancelled: () => boolean): void {
    if (isCancelled()) throw new Error('已取消导出');
  }
}
