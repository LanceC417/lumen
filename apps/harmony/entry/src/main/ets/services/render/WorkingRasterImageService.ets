import { image } from '@kit.ImageKit';
import { ImageColorProfileService } from './ImageColorProfileService';
import {
  LINEAR_REC2020_WORKING_IDENTITY,
  SRGB_WORKING_IDENTITY,
  WorkingRasterCancelSignal,
  WorkingRasterColorIdentity,
  WorkingRasterConversionError,
  WorkingRasterConversionFailureStage
} from './WorkingRasterColorContracts';

export interface WorkingRasterDecodeSize {
  width: number;
  height: number;
}

export interface WorkingRasterDecodeRegion {
  x: number;
  y: number;
  size: WorkingRasterDecodeSize;
}

export class WorkingRasterDecodeOptions {
  desiredSize?: WorkingRasterDecodeSize;
  desiredRegion?: WorkingRasterDecodeRegion;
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
    let stage: WorkingRasterConversionFailureStage = 'TARGET_PROFILE';
    try {
      const targetProfile = ImageColorProfileService.workingLinearRec2020();
      stage = 'DECODE';
      pixelMap = await source.createPixelMap({
        desiredSize: options.desiredSize,
        desiredRegion: options.desiredRegion,
        desiredPixelFormat: image.PixelMapFormat.RGBA_F16,
        desiredColorSpace: targetProfile,
        editable: options.editable
      });
      WorkingRasterImageService.assertNotCancelled(options.cancelSignal);
      stage = 'IMAGE_INFO';
      const info = await pixelMap.getImageInfo();
      if (info.pixelFormat !== image.PixelMapFormat.RGBA_F16 || info.size.width <= 0 || info.size.height <= 0) {
        throw new WorkingRasterConversionError('PIXEL_FORMAT',
          'ImageKit 没有返回有效的 RGBA_F16 工作图');
      }
      stage = 'PROFILE_VERIFICATION';
      ImageColorProfileService.assertLinearRec2020PixelMap(pixelMap);
      WorkingRasterImageService.assertNotCancelled(options.cancelSignal);
      const result = WorkingRasterImageService.result(pixelMap, info.size.width, info.size.height,
        LINEAR_REC2020_WORKING_IDENTITY);
      pixelMap = undefined;
      return result;
    } catch (error) {
      throw WorkingRasterImageService.conversionError(error as Error, stage);
    } finally {
      await WorkingRasterImageService.release(pixelMap);
    }
  }

  /** RAW 兼容回退、RAW 预览和设备自检共用的真实像素转换边界。 */
  static async decodeSrgbRgba8888(source: image.ImageSource,
    options: WorkingRasterDecodeOptions): Promise<WorkingRasterDecodeResult> {
    WorkingRasterImageService.assertNotCancelled(options.cancelSignal);
    let pixelMap: image.PixelMap | undefined = undefined;
    let stage: WorkingRasterConversionFailureStage = 'TARGET_PROFILE';
    try {
      const targetProfile = ImageColorProfileService.workingSrgb();
      stage = 'DECODE';
      pixelMap = await source.createPixelMap({
        desiredSize: options.desiredSize,
        desiredRegion: options.desiredRegion,
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
        desiredColorSpace: targetProfile,
        editable: options.editable
      });
      WorkingRasterImageService.assertNotCancelled(options.cancelSignal);
      stage = 'IMAGE_INFO';
      const info = await pixelMap.getImageInfo();
      if (info.pixelFormat !== image.PixelMapFormat.RGBA_8888 || info.size.width <= 0 || info.size.height <= 0) {
        throw new WorkingRasterConversionError('PIXEL_FORMAT',
          'ImageKit 没有返回有效的 RGBA_8888 sRGB 工作图');
      }
      stage = 'PROFILE_VERIFICATION';
      ImageColorProfileService.assertPixelMapProfile(pixelMap, 'sRGB');
      WorkingRasterImageService.assertNotCancelled(options.cancelSignal);
      const result = WorkingRasterImageService.result(pixelMap, info.size.width, info.size.height,
        SRGB_WORKING_IDENTITY);
      pixelMap = undefined;
      return result;
    } catch (error) {
      throw WorkingRasterImageService.conversionError(error as Error, stage);
    } finally {
      await WorkingRasterImageService.release(pixelMap);
    }
  }

  private static assertNotCancelled(signal: WorkingRasterCancelSignal | undefined): void {
    if (signal !== undefined && signal.cancelled) {
      throw new WorkingRasterConversionError('CANCELLED', 'WORKING_RASTER_CONVERSION_CANCELLED');
    }
  }

  private static result(pixelMap: image.PixelMap, width: number, height: number,
    identity: WorkingRasterColorIdentity): WorkingRasterDecodeResult {
    return {
      pixelMap,
      width,
      height,
      colorIdentity: {
        primaries: identity.primaries,
        transfer: identity.transfer,
        profileId: identity.profileId
      }
    };
  }

  private static conversionError(error: Error,
    stage: WorkingRasterConversionFailureStage): WorkingRasterConversionError {
    if (error instanceof WorkingRasterConversionError) return error;
    const detail = error.message.trim() === '' ? '平台未返回详细原因' : error.message.trim();
    return new WorkingRasterConversionError(stage, detail);
  }

  private static async release(pixelMap: image.PixelMap | undefined): Promise<void> {
    if (pixelMap === undefined) return;
    try {
      await pixelMap.release();
    } catch (_error) {
    }
  }
}
