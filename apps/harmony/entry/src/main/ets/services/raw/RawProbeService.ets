import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { ImportedAsset } from '../../models/ImportedAsset';
import { RawExifItem, RawProbeResult } from '../../models/ImageProbeContracts';
import { NativeRawEngineService } from './NativeRawEngineService';

const EXIF_KEYS: Array<image.PropertyKey> = [
  image.PropertyKey.MAKE,
  image.PropertyKey.MODEL,
  image.PropertyKey.DATE_TIME_ORIGINAL,
  image.PropertyKey.EXPOSURE_TIME,
  image.PropertyKey.F_NUMBER,
  image.PropertyKey.ISO_SPEED_RATINGS,
  image.PropertyKey.LENS_MODEL
];

const EXIF_LABELS: string[] = ['品牌', '机型', '拍摄时间', '快门', '光圈', 'ISO', '镜头'];

interface RawSourceHandle {
  source: image.ImageSource;
  file?: fileIo.File;
  openMethod: string;
}

interface RawImageInfoSize {
  width: number;
  height: number;
}

interface RawImageInfo {
  size: RawImageInfoSize;
}

export class RawProbeService {
  static async probe(asset: ImportedAsset): Promise<RawProbeResult> {
    const nativeProbe = await NativeRawEngineService.probe(asset.uri);
    if (nativeProbe !== undefined) {
      return nativeProbe;
    }

    const handle = RawProbeService.createSource(asset.uri);
    const exifItems = await RawProbeService.readExifItems(handle.source);
    const imageInfo = await RawProbeService.readImageInfo(handle.source);
    const previewStatus = await RawProbeService.readPreviewStatus(handle.source);

    await RawProbeService.releaseSource(handle.source);
    RawProbeService.closeFile(handle.file);

    return {
      status: `RAW 探测完成：${handle.openMethod}`,
      imageInfo,
      previewStatus,
      exifItems
    };
  }

  static formatError(error: BusinessError | Error): string {
    const message = RawProbeService.describeError(error);
    if (message === '') {
      return 'RAW 探测失败：ImageKit 未返回具体错误信息';
    }
    return `RAW 探测失败：${message}`;
  }

  private static describeError(error: BusinessError | Error): string {
    const businessError = error as BusinessError;
    if (businessError.code !== undefined) {
      return `${businessError.code} ${businessError.message}`;
    }
    if (error.message !== undefined && error.message !== '') {
      return error.message;
    }
    return '';
  }

  private static async readImageInfo(source: image.ImageSource): Promise<string> {
    try {
      const info = await source.getImageInfo() as RawImageInfo;
      return `${info.size.width} x ${info.size.height} · 基础信息已读取`;
    } catch (error) {
      return RawProbeService.formatError(error as Error);
    }
  }

  private static createSource(uri: string): RawSourceHandle {
    try {
      // 图库/文件 URI 有差异时先尝试 fd 入口，最大化兼容真机文件系统访问路径。
      const file = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      const source = image.createImageSource(file.fd);
      if (source !== undefined) {
        return {
          source,
          file,
          openMethod: 'fd'
        };
      }
      RawProbeService.closeFile(file);
    } catch (error) {
      // fd 入口失败后继续尝试 URI 入口，避免单一路径导致 RAW 探测中断。
    }

    const source = image.createImageSource(uri);
    if (source === undefined) {
      throw new Error('ImageKit 无法从 URI 或 fd 创建 ImageSource');
    }
    return {
      source,
      openMethod: 'uri'
    };
  }

  private static async readPreviewStatus(source: image.ImageSource): Promise<string> {
    try {
      // 先做低采样预览，确认解码链路可用；后续再接入 C++ 引擎增强色彩和缓存。
      const pixelMap = await source.createPixelMap({ sampleSize: 16 });
      await pixelMap.release();
      return '可生成低采样预览';
    } catch (error) {
      const message = RawProbeService.describeError(error as Error);
      if (message === '') {
        return 'ImageKit 当前未生成 RAW PixelMap 预览，可尝试更换文件路径后重试';
      }
      return `ImageKit 预览失败：${message}`;
    }
  }

  private static async readExifItems(source: image.ImageSource): Promise<RawExifItem[]> {
    const result: RawExifItem[] = [];

    for (let index = 0; index < EXIF_KEYS.length; index++) {
      try {
        const value = await source.getImageProperty(EXIF_KEYS[index]);
        result.push({
          label: EXIF_LABELS[index],
          value: value === '' ? '空' : value
        });
      } catch (error) {
        result.push({
          label: EXIF_LABELS[index],
          value: '不支持或未读取'
        });
      }
    }

    return result;
  }

  private static async releaseSource(source: image.ImageSource): Promise<void> {
    try {
      await source.release();
    } catch (error) {
      // 资源释放失败不影响探测结果，后续会话会重新建立文件句柄。
    }
  }

  private static closeFile(file: fileIo.File | undefined): void {
    if (file === undefined) {
      return;
    }
    try {
      fileIo.closeSync(file);
    } catch (error) {
      // 关闭失败不影响当前探测，关闭异常会在下次导入时重试建立句柄。
    }
  }
}
