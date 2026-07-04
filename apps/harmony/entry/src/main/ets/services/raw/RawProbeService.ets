import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { ImportedAsset } from '../../models/ImportedAsset';
import { RawExifItem, RawProbeResult } from '../../models/M1SpikeResult';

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

export class RawProbeService {
  static async probe(asset: ImportedAsset): Promise<RawProbeResult> {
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
      const info = await source.getImageInfo();
      return `${info.size.width} x ${info.size.height}`;
    } catch (error) {
      return RawProbeService.formatError(error as Error);
    }
  }

  private static createSource(uri: string): RawSourceHandle {
    try {
      // Picker 返回的 file://media URI 在真机上不一定能被 ImageKit 直接识别，
      // 先打开文件描述符再创建 ImageSource，能更接近真实 RAW 管线的读取方式。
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
      // fd 入口失败后继续尝试 URI 入口，最终错误由下面的空对象检查给出。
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
      // M1 只验证是否能生成低采样预览，正式 RAW 管线后续再做色彩和缓存策略。
      const pixelMap = await source.createPixelMap({ sampleSize: 16 });
      await pixelMap.release();
      return '可生成低采样预览';
    } catch (error) {
      const message = RawProbeService.describeError(error as Error);
      if (message === '') {
        return 'ImageKit 当前未生成 RAW PixelMap 预览，需进入 RAW 解码引擎评审';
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
      // 释放失败不影响门禁结论，只避免后续扩展时误判为 RAW 探测失败。
    }
  }

  private static closeFile(file: fileIo.File | undefined): void {
    if (file === undefined) {
      return;
    }
    try {
      fileIo.closeSync(file);
    } catch (error) {
      // 关闭失败不影响门禁结论，后续真实 RAW 管线会统一做资源生命周期管理。
    }
  }
}
