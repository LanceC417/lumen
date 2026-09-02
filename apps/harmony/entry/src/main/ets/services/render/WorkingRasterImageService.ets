import { image } from '@kit.ImageKit';
import { ImageColorProfileService } from './ImageColorProfileService';
import {
  LINEAR_REC2020_WORKING_IDENTITY,
  WorkingRasterCancelSignal,
  WorkingRasterColorIdentity
} from './WorkingRasterColorContracts';

export interface WorkingRasterDecodeSize {
  width: number;
  height: number;
}

export class WorkingRasterDecodeOptions {
  desiredSize?: WorkingRasterDecodeSize;
  editable: boolean = false;
  cancelSignal?: WorkingRasterCancelSignal;
}

export interface WorkingRasterDecodeResult {
  pixelMap: image.PixelMap;
  width: number;
  height: number;
  colorIdentity: WorkingRasterColorIdentity;
}

/**
 * 普通栅格和 Native RAW 基础 TIFF 共用的 M2 输入边界。
 *
 * desiredColorSpace 会要求 ImageKit 根据源文件的真实 ICC/profile 改写像素；这里只接受
 * RGBA_F16 + LINEAR_BT2020 的复检结果。禁止用 setColorSpace 给未转换像素换标签。
 */
export class WorkingRasterImageService {
  static async decodeLinearRec2020F16(source: image.ImageSource,
    options: WorkingRasterDecodeOptions): Promise<WorkingRasterDecodeResult> {
    WorkingRasterImageService.assertNotCancelled(options.cancelSignal);
    let pixelMap: image.PixelMap | undefined = undefined;
    try {
      pixelMap = await source.createPixelMap({
        desiredSize: options.desiredSize,
        desiredPixelFormat: image.PixelMapFormat.RGBA_F16,
        desiredColorSpace: ImageColorProfileService.workingLinearRec2020(),
        editable: options.editable
      });
      WorkingRasterImageService.assertNotCancelled(options.cancelSignal);
      const info = await pixelMap.getImageInfo();
      if (info.pixelFormat !== image.PixelMapFormat.RGBA_F16 || info.size.width <= 0 || info.size.height <= 0) {
        throw new Error('ImageKit 没有返回有效的 RGBA_F16 工作图');
      }
      ImageColorProfileService.assertLinearRec2020PixelMap(pixelMap);
      WorkingRasterImageService.assertNotCancelled(options.cancelSignal);
      const result: WorkingRasterDecodeResult = {
        pixelMap,
        width: info.size.width,
        height: info.size.height,
        colorIdentity: {
          primaries: LINEAR_REC2020_WORKING_IDENTITY.primaries,
          transfer: LINEAR_REC2020_WORKING_IDENTITY.transfer,
          profileId: LINEAR_REC2020_WORKING_IDENTITY.profileId
        }
      };
      pixelMap = undefined;
      return result;
    } finally {
      if (pixelMap !== undefined) {
        try {
          await pixelMap.release();
        } catch (_error) {
        }
      }
    }
  }

  private static assertNotCancelled(signal: WorkingRasterCancelSignal | undefined): void {
    if (signal !== undefined && signal.cancelled) {
      throw new Error('WORKING_RASTER_CONVERSION_CANCELLED');
    }
  }
}
