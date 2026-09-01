import { image } from '@kit.ImageKit';
import {
  LOCAL_REPAIR_MAXIMUM_EDGE,
  LOCAL_REPAIR_MAXIMUM_HEAL_PIXELS,
  LOCAL_REPAIR_MAXIMUM_PATH_POINTS,
  LOCAL_REPAIR_MAXIMUM_PIXELS,
  LOCAL_REPAIR_MAXIMUM_RADIUS,
  LOCAL_REPAIR_MAXIMUM_STAMPS,
  LOCAL_REPAIR_MAXIMUM_STAMP_VISITS,
  LOCAL_REPAIR_MAXIMUM_WORKING_BYTES,
  LocalRepairCheckpoint,
  LocalRepairRgbaResult,
  LocalRepairStrokeInput,
  repairRgba8888,
  unpremultiplyLocalRepairRgba8888
} from './LocalRepairMath';

export {
  LocalRepairBounds,
  LocalRepairCheckpoint,
  LocalRepairMode,
  LocalRepairPoint,
  LocalRepairPointInput,
  LocalRepairRgbaResult,
  LocalRepairStroke,
  LocalRepairStrokeInput,
  normalizeLocalRepairStroke,
  repairRgba8888
} from './LocalRepairMath';

export interface LocalRepairCancelToken {
  cancelled: boolean;
}

export interface LocalRepairCapability {
  modes: string[];
  sampling: string;
  healingMethod: string;
  maximumPixels: number;
  maximumEdge: number;
  maximumRadius: number;
  maximumPathPoints: number;
  maximumStamps: number;
  maximumStampVisits: number;
  maximumHealPixels: number;
  maximumWorkingBytes: number;
  supportedPixelFormat: string;
}

export interface LocalRepairPixelMapResult extends LocalRepairRgbaResult {
  /** 新 PixelMap 的所有权交给调用方，使用结束后必须 release。 */
  pixelMap: image.PixelMap;
}

export class LocalRepairError extends Error {
  code: string;
  recoverable: boolean;

  constructor(code: string, message: string, recoverable: boolean = true) {
    super(message);
    this.name = 'LocalRepairError';
    this.code = code;
    this.recoverable = recoverable;
  }
}

/**
 * 局部修复与克隆的 ImageKit 入口。输入 PixelMap 和 RGBA 都保持不可变，结果始终使用新缓冲区。
 */
export class LocalRepairService {
  static getCapability(): LocalRepairCapability {
    return {
      modes: ['clone', 'heal'],
      sampling: 'BILINEAR_SOURCE_OFFSET',
      healingMethod: 'MULTISCALE_WEIGHTED_TEXTURE_RESIDUAL',
      maximumPixels: LOCAL_REPAIR_MAXIMUM_PIXELS,
      maximumEdge: LOCAL_REPAIR_MAXIMUM_EDGE,
      maximumRadius: LOCAL_REPAIR_MAXIMUM_RADIUS,
      maximumPathPoints: LOCAL_REPAIR_MAXIMUM_PATH_POINTS,
      maximumStamps: LOCAL_REPAIR_MAXIMUM_STAMPS,
      maximumStampVisits: LOCAL_REPAIR_MAXIMUM_STAMP_VISITS,
      maximumHealPixels: LOCAL_REPAIR_MAXIMUM_HEAL_PIXELS,
      maximumWorkingBytes: LOCAL_REPAIR_MAXIMUM_WORKING_BYTES,
      supportedPixelFormat: 'RGBA_8888'
    };
  }

  static createCancelToken(): LocalRepairCancelToken {
    return { cancelled: false };
  }

  static cancel(token: LocalRepairCancelToken): void {
    token.cancelled = true;
  }

  static repairRgba(
    pixels: Uint8Array,
    width: number,
    height: number,
    stroke: LocalRepairStrokeInput,
    cancelToken?: LocalRepairCancelToken,
    checkpoint?: LocalRepairCheckpoint
  ): LocalRepairRgbaResult {
    LocalRepairService.assertNotCancelled(cancelToken);
    try {
      const result = repairRgba8888(
        pixels,
        width,
        height,
        stroke,
        (completed: number, total: number): void => {
          LocalRepairService.assertNotCancelled(cancelToken);
          if (checkpoint !== undefined) {
            checkpoint(completed, total);
          }
          // 进度回调也能发起取消，尤其小笔画可能不再经过下一个检查点。
          LocalRepairService.assertNotCancelled(cancelToken);
        }
      );
      LocalRepairService.assertNotCancelled(cancelToken);
      return result;
    } catch (error) {
      if ((error as LocalRepairError).code !== undefined) {
        throw error as LocalRepairError;
      }
      throw LocalRepairService.normalizeMathError(error as Error);
    }
  }

  /**
   * 只接受真实 RGBA_8888 PixelMap。服务不释放也不修改输入；返回的新 PixelMap 由调用方释放。
   */
  static async repairPixelMap(
    pixelMap: image.PixelMap,
    stroke: LocalRepairStrokeInput,
    cancelToken?: LocalRepairCancelToken,
    checkpoint?: LocalRepairCheckpoint
  ): Promise<LocalRepairPixelMapResult> {
    LocalRepairService.assertNotCancelled(cancelToken);
    let info: image.ImageInfo;
    try {
      info = await pixelMap.getImageInfo();
    } catch (error) {
      throw new LocalRepairError('PIXEL_READ_FAILED', `无法读取修复图层信息：${LocalRepairService.message(error as Error)}`);
    }
    if (info.pixelFormat !== image.PixelMapFormat.RGBA_8888) {
      throw new LocalRepairError(
        'UNSUPPORTED_PIXEL_FORMAT',
        '局部修复 PixelMap 入口只接受 RGBA_8888；其他格式必须先由 ImageKit 安全解码',
        false
      );
    }
    LocalRepairService.assertPixelMapSize(info.size.width, info.size.height);
    LocalRepairService.assertNotCancelled(cancelToken);
    const buffer = new ArrayBuffer(info.size.width * info.size.height * 4);
    try {
      await pixelMap.readPixelsToBuffer(buffer);
    } catch (error) {
      throw new LocalRepairError('PIXEL_READ_FAILED', `无法读取修复图层像素：${LocalRepairService.message(error as Error)}`);
    }
    LocalRepairService.assertNotCancelled(cancelToken);
    const pixels = new Uint8Array(buffer);
    if (info.alphaType === image.AlphaType.PREMUL) {
      unpremultiplyLocalRepairRgba8888(pixels, (): void => {
        LocalRepairService.assertNotCancelled(cancelToken);
      });
    }
    const result = LocalRepairService.repairRgba(
      pixels,
      info.size.width,
      info.size.height,
      stroke,
      cancelToken,
      checkpoint
    );
    LocalRepairService.assertNotCancelled(cancelToken);
    const created = await LocalRepairService.createPixelMapResult(result);
    if (cancelToken !== undefined && cancelToken.cancelled) {
      // 结果尚未交给调用方，晚到的 PixelMap 必须由本服务回收，绝不能释放借用输入。
      try {
        await created.pixelMap.release();
      } catch (_error) {
        throw new LocalRepairError('CANCELLED', '局部修复已取消；系统未能释放临时图像', true);
      }
      throw new LocalRepairError('CANCELLED', '局部修复已取消', true);
    }
    return created;
  }

  private static async createPixelMapResult(result: LocalRepairRgbaResult): Promise<LocalRepairPixelMapResult> {
    try {
      const pixelMap = await image.createPixelMap(result.pixels.buffer, {
        size: { width: result.width, height: result.height },
        srcPixelFormat: image.PixelMapFormat.RGBA_8888,
        pixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: true,
        alphaType: image.AlphaType.UNPREMUL
      });
      return {
        pixelMap,
        pixels: result.pixels,
        width: result.width,
        height: result.height,
        stroke: result.stroke,
        affectedPixelCount: result.affectedPixelCount,
        bounds: result.bounds
      };
    } catch (error) {
      throw new LocalRepairError(
        'PIXEL_MAP_CREATE_FAILED',
        `无法创建局部修复结果 PixelMap：${LocalRepairService.message(error as Error)}`
      );
    }
  }

  private static assertNotCancelled(token: LocalRepairCancelToken | undefined): void {
    if (token !== undefined && token.cancelled) {
      throw new LocalRepairError('CANCELLED', '局部修复已取消', true);
    }
  }

  private static assertPixelMapSize(width: number, height: number): void {
    if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0 ||
      width > LOCAL_REPAIR_MAXIMUM_EDGE || height > LOCAL_REPAIR_MAXIMUM_EDGE) {
      throw new LocalRepairError('INVALID_DIMENSIONS', '局部修复图像尺寸无效或超过单边上限', false);
    }
    const pixelCount = width * height;
    if (!Number.isSafeInteger(pixelCount) || pixelCount > LOCAL_REPAIR_MAXIMUM_PIXELS) {
      throw new LocalRepairError('PIXEL_LIMIT_EXCEEDED', '图像超过局部修复的安全像素上限', false);
    }
    if (pixelCount * 12 > LOCAL_REPAIR_MAXIMUM_WORKING_BYTES) {
      throw new LocalRepairError('WORKING_MEMORY_LIMIT_EXCEEDED', 'PixelMap 修复超过安全工作内存上限', false);
    }
  }

  private static normalizeMathError(error: Error): LocalRepairError {
    const message = LocalRepairService.message(error);
    if (message.indexOf('byte length') >= 0) {
      return new LocalRepairError('BUFFER_SIZE_MISMATCH', 'RGBA 像素缓冲区长度与图像尺寸不一致', false);
    }
    if (message.indexOf('multiscale pixel limit') >= 0) {
      return new LocalRepairError('STROKE_TOO_COMPLEX', '修复笔刷覆盖范围超过多尺度合成安全上限', false);
    }
    if (message.indexOf('pixel limit') >= 0 || message.indexOf('edge exceeds') >= 0) {
      return new LocalRepairError('PIXEL_LIMIT_EXCEEDED', '图像超过局部修复的安全尺寸上限', false);
    }
    if (message.indexOf('memory budget') >= 0) {
      return new LocalRepairError('WORKING_MEMORY_LIMIT_EXCEEDED', '本次局部修复超过安全工作内存上限', false);
    }
    if (message.indexOf('work limit') >= 0 || message.indexOf('too many brush stamps') >= 0) {
      return new LocalRepairError('STROKE_TOO_COMPLEX', '笔刷路径超过本地可安全处理的工作量', false);
    }
    if (message.indexOf('cancel') >= 0) {
      return new LocalRepairError('CANCELLED', '局部修复已取消', true);
    }
    if (message.indexOf('dimensions') >= 0 || message.indexOf('mode') >= 0 ||
      message.indexOf('Path') >= 0 || message.indexOf('Brush') >= 0 || message.indexOf('Source') >= 0) {
      return new LocalRepairError('INVALID_ARGUMENT', `局部修复参数无效：${message}`, false);
    }
    return new LocalRepairError('REPAIR_FAILED', `局部修复失败：${message}`, true);
  }

  private static message(error: Error): string {
    return error.message === '' ? '未知系统错误' : error.message;
  }
}
