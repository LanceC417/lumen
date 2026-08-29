import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import {
  GeometryPipelineCapability,
  GeometryPipelineError,
  GeometryRgbaRequest,
  GeometryRgbaResult,
  GeometrySize,
  GeometryTransformParameters,
  GeometryUriRequest,
  NormalizedGeometryTransformParameters
} from '../../models/GeometryContracts';
import {
  GEOMETRY_MAXIMUM_INPUT_PIXELS,
  GEOMETRY_MAXIMUM_OUTPUT_PIXELS,
  GEOMETRY_MAXIMUM_WORKING_BYTES,
  GEOMETRY_MAXIMUM_EDGE_LENGTH,
  GeometryMathError,
  GeometryMaskResult,
  GeometryMathParameters,
  GeometryMathParametersInput,
  GeometryMathResult,
  normalizeGeometryMathParameters,
  transformMaskCoverage,
  transformRgba8888
} from './GeometryMath';

export interface GeometryPixelMapResult extends GeometryRgbaResult {
  /** 新创建的 PixelMap，所有权交给调用方；使用完毕后必须 release。 */
  pixelMap: image.PixelMap;
}

interface GeometrySourceHandle {
  source: image.ImageSource;
  file: fileIo.File;
}

/**
 * 镜头与几何校正的真实像素底座。
 *
 * 管线把畸变、横向色差、暗角、旋转/地平线、透视、缩放和裁切合并为一次逆向
 * 双线性重采样。服务不包含镜头数据库，也不会依据 EXIF 猜测校正参数。
 */
export class GeometryPipelineService {
  static getCapability(): GeometryPipelineCapability {
    return {
      brownConrady: true,
      lateralChromaticAberration: true,
      vignetteCorrection: true,
      rotationAndHorizon: true,
      perspectiveCorrection: true,
      scaleAndCrop: true,
      interpolation: 'BILINEAR_PREMULTIPLIED_ALPHA',
      edgeMode: 'TRANSPARENT',
      maximumEdgeLength: GEOMETRY_MAXIMUM_EDGE_LENGTH,
      maximumInputPixels: GEOMETRY_MAXIMUM_INPUT_PIXELS,
      maximumOutputPixels: GEOMETRY_MAXIMUM_OUTPUT_PIXELS,
      maximumWorkingBytes: GEOMETRY_MAXIMUM_WORKING_BYTES,
      lensProfilesBundled: false,
      lensProfileReason: '当前没有随应用交付并经过相机、镜头和焦段标定验证的镜头配置文件'
    };
  }

  static normalizeParameters(parameters?: GeometryTransformParameters): NormalizedGeometryTransformParameters {
    return GeometryPipelineService.toContractParameters(
      normalizeGeometryMathParameters(GeometryPipelineService.toMathInput(parameters))
    );
  }

  /** 屏幕预览与导出共用同一套中性判断。 */
  static isNeutral(parameters?: GeometryTransformParameters): boolean {
    const value = GeometryPipelineService.normalizeParameters(parameters);
    return Math.abs(value.k1) < 0.0000001 && Math.abs(value.k2) < 0.0000001 &&
      Math.abs(value.k3) < 0.0000001 && Math.abs(value.p1) < 0.0000001 &&
      Math.abs(value.p2) < 0.0000001 && Math.abs(value.redScale - 1) < 0.0000001 &&
      Math.abs(value.blueScale - 1) < 0.0000001 && Math.abs(value.vignetteAmount) < 0.0000001 &&
      Math.abs(value.rotationDegrees) < 0.0000001 && Math.abs(value.horizonDegrees) < 0.0000001 &&
      Math.abs(value.verticalPerspective) < 0.0000001 && Math.abs(value.horizontalPerspective) < 0.0000001 &&
      Math.abs(value.scale - 1) < 0.0000001 && Math.abs(value.cropLeft) < 0.0000001 &&
      Math.abs(value.cropTop) < 0.0000001 && Math.abs(value.cropRight) < 0.0000001 &&
      Math.abs(value.cropBottom) < 0.0000001;
  }

  /** 对调用方提供的 RGBA_8888 直通 Alpha 像素执行变换。输入缓冲区不会被修改。 */
  static transformRgba(request: GeometryRgbaRequest): GeometryRgbaResult {
    GeometryPipelineService.assertRequestSize(request.width, request.height, true);
    if (request.pixels.byteLength !== request.width * request.height * 4) {
      throw new GeometryPipelineError(
        'BUFFER_SIZE_MISMATCH', 'RGBA 像素缓冲区长度与输入尺寸不一致', false
      );
    }
    if (request.outputSize !== undefined) {
      GeometryPipelineService.assertRequestSize(request.outputSize.width, request.outputSize.height, false);
    }
    try {
      return GeometryPipelineService.toContractResult(transformRgba8888(
        request.pixels,
        request.width,
        request.height,
        GeometryPipelineService.toMathInput(request.parameters),
        request.outputSize
      ));
    } catch (error) {
      throw GeometryPipelineService.normalizeMathError(error as Error);
    }
  }

  /** 原图坐标蒙版与像素共用同一几何逆映射，供预览、直方图和导出统一采样。 */
  static transformMask(coverage: Uint8Array, maskWidth: number, maskHeight: number,
    inputWidth: number, inputHeight: number, parameters?: GeometryTransformParameters,
    outputSize?: GeometrySize): GeometryMaskResult {
    try {
      return transformMaskCoverage(
        coverage, maskWidth, maskHeight, inputWidth, inputHeight,
        GeometryPipelineService.toMathInput(parameters), outputSize
      );
    } catch (error) {
      throw GeometryPipelineService.normalizeMathError(error as Error);
    }
  }

  /**
   * 读取 RGBA_8888 PixelMap 并返回新的 PixelMap。该方法不修改或释放输入 PixelMap。
   * 其他像素格式应通过 transformUri 解码为 RGBA_8888，避免错误解释行宽和通道布局。
   */
  static async transformPixelMap(
    pixelMap: image.PixelMap,
    parameters?: GeometryTransformParameters,
    outputSize?: GeometrySize
  ): Promise<GeometryPixelMapResult> {
    let info: image.ImageInfo;
    try {
      info = await pixelMap.getImageInfo();
    } catch (error) {
      throw new GeometryPipelineError(
        'PIXEL_READ_FAILED', `无法读取输入 PixelMap 信息：${GeometryPipelineService.messageOf(error as Error)}`
      );
    }
    if (info.pixelFormat !== image.PixelMapFormat.RGBA_8888) {
      throw new GeometryPipelineError(
        'UNSUPPORTED_PIXEL_FORMAT', '几何管线的 PixelMap 入口只接受 RGBA_8888；请使用 URI 入口完成安全解码', true
      );
    }
    GeometryPipelineService.assertRequestSize(info.size.width, info.size.height, true);
    const buffer = new ArrayBuffer(info.size.width * info.size.height * 4);
    try {
      await pixelMap.readPixelsToBuffer(buffer);
    } catch (error) {
      throw new GeometryPipelineError(
        'PIXEL_READ_FAILED', `无法读取 PixelMap 像素：${GeometryPipelineService.messageOf(error as Error)}`
      );
    }
    const result = GeometryPipelineService.transformRgba({
      pixels: new Uint8Array(buffer),
      width: info.size.width,
      height: info.size.height,
      parameters,
      outputSize
    });
    return GeometryPipelineService.createPixelMapResult(result);
  }

  /** 从真实本地编码图像按 RGBA_8888 解码，再执行同一条单次重采样管线。 */
  static async transformUri(request: GeometryUriRequest): Promise<GeometryPixelMapResult> {
    const handle = GeometryPipelineService.openSource(request.sourceUri);
    let decoded: image.PixelMap | undefined = undefined;
    try {
      const sourceInfo = await handle.source.getImageInfo(0);
      GeometryPipelineService.assertRequestSize(sourceInfo.size.width, sourceInfo.size.height, true);
      decoded = await handle.source.createPixelMap({
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: false
      });
      return await GeometryPipelineService.transformPixelMap(decoded, request.parameters, request.outputSize);
    } catch (error) {
      if ((error as GeometryPipelineError).name === 'GeometryPipelineError') {
        throw error as GeometryPipelineError;
      }
      throw new GeometryPipelineError(
        'SOURCE_DECODE_FAILED', `当前设备无法解码输入图像：${GeometryPipelineService.messageOf(error as Error)}`
      );
    } finally {
      if (decoded !== undefined) {
        try {
          await decoded.release();
        } catch (_error) {
        }
      }
      try {
        await handle.source.release();
      } catch (_error) {
      }
      try {
        fileIo.closeSync(handle.file);
      } catch (_error) {
      }
    }
  }

  private static async createPixelMapResult(result: GeometryRgbaResult): Promise<GeometryPixelMapResult> {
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
        parameters: result.parameters,
        fullyTransparentPixelCount: result.fullyTransparentPixelCount,
        partiallyTransparentPixelCount: result.partiallyTransparentPixelCount
      };
    } catch (error) {
      throw new GeometryPipelineError(
        'PIXEL_MAP_CREATE_FAILED', `无法创建几何结果 PixelMap：${GeometryPipelineService.messageOf(error as Error)}`
      );
    }
  }

  private static openSource(sourceUri: string): GeometrySourceHandle {
    if (sourceUri.trim() === '' || !fileIo.accessSync(sourceUri)) {
      throw new GeometryPipelineError('SOURCE_MISSING', '待校正的本地图像不存在', true);
    }
    let opened: fileIo.File | undefined = undefined;
    try {
      opened = fileIo.openSync(sourceUri, fileIo.OpenMode.READ_ONLY);
      const source = image.createImageSource(opened.fd);
      if (source === undefined) {
        throw new Error('系统没有返回图像解码器');
      }
      return { source, file: opened };
    } catch (error) {
      if (opened !== undefined) {
        try {
          fileIo.closeSync(opened);
        } catch (_closeError) {
        }
      }
      throw new GeometryPipelineError(
        'SOURCE_DECODE_FAILED', `无法打开待校正图像：${GeometryPipelineService.messageOf(error as Error)}`
      );
    }
  }

  private static assertRequestSize(width: number, height: number, input: boolean): void {
    if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0) {
      throw new GeometryPipelineError('INVALID_DIMENSIONS', '图像宽高必须是正整数', false);
    }
    if (width > GEOMETRY_MAXIMUM_EDGE_LENGTH || height > GEOMETRY_MAXIMUM_EDGE_LENGTH) {
      throw new GeometryPipelineError(
        'INVALID_DIMENSIONS', `图像单边不能超过 ${GEOMETRY_MAXIMUM_EDGE_LENGTH} 像素`, false
      );
    }
    const pixelCount = width * height;
    const limit = input ? GEOMETRY_MAXIMUM_INPUT_PIXELS : GEOMETRY_MAXIMUM_OUTPUT_PIXELS;
    if (!Number.isSafeInteger(pixelCount) || pixelCount > limit) {
      throw new GeometryPipelineError(
        'PIXEL_LIMIT_EXCEEDED', `图像像素数超过本地几何管线的 ${limit} 像素上限`, false
      );
    }
  }

  private static toMathInput(parameters?: GeometryTransformParameters): GeometryMathParametersInput | undefined {
    if (parameters === undefined) {
      return undefined;
    }
    return {
      lens: parameters.lens,
      chromaticAberration: parameters.chromaticAberration,
      vignette: parameters.vignette,
      rotationDegrees: parameters.rotationDegrees,
      horizonDegrees: parameters.horizonDegrees,
      verticalPerspective: parameters.verticalPerspective,
      horizontalPerspective: parameters.horizontalPerspective,
      scale: parameters.scale,
      crop: parameters.crop
    };
  }

  private static toContractParameters(parameters: GeometryMathParameters): NormalizedGeometryTransformParameters {
    return {
      k1: parameters.k1,
      k2: parameters.k2,
      k3: parameters.k3,
      p1: parameters.p1,
      p2: parameters.p2,
      redScale: parameters.redScale,
      blueScale: parameters.blueScale,
      vignetteAmount: parameters.vignetteAmount,
      vignetteFalloff: parameters.vignetteFalloff,
      rotationDegrees: parameters.rotationDegrees,
      horizonDegrees: parameters.horizonDegrees,
      verticalPerspective: parameters.verticalPerspective,
      horizontalPerspective: parameters.horizontalPerspective,
      scale: parameters.scale,
      cropLeft: parameters.cropLeft,
      cropTop: parameters.cropTop,
      cropRight: parameters.cropRight,
      cropBottom: parameters.cropBottom
    };
  }

  private static toContractResult(result: GeometryMathResult): GeometryRgbaResult {
    return {
      pixels: result.pixels,
      width: result.width,
      height: result.height,
      parameters: GeometryPipelineService.toContractParameters(result.parameters),
      fullyTransparentPixelCount: result.fullyTransparentPixelCount,
      partiallyTransparentPixelCount: result.partiallyTransparentPixelCount
    };
  }

  private static normalizeMathError(error: Error): GeometryPipelineError {
    if (error instanceof GeometryMathError) {
      if (error.code === 'BUFFER_SIZE_MISMATCH') {
        return new GeometryPipelineError(
          'BUFFER_SIZE_MISMATCH', 'RGBA 像素缓冲区长度与输入尺寸不一致', false
        );
      }
      if (error.code === 'PIXEL_LIMIT_EXCEEDED') {
        return new GeometryPipelineError(
          'PIXEL_LIMIT_EXCEEDED', '图像像素数超过本地几何管线安全上限', false
        );
      }
      if (error.code === 'WORKING_MEMORY_LIMIT_EXCEEDED') {
        return new GeometryPipelineError(
          'WORKING_MEMORY_LIMIT_EXCEEDED', '本次几何变换超过本地工作内存上限', false
        );
      }
      if (error.code === 'EDGE_LIMIT_EXCEEDED') {
        return new GeometryPipelineError(
          'INVALID_DIMENSIONS', '图像单边尺寸超过本地几何管线安全上限', false
        );
      }
      if (error.code === 'INVALID_DIMENSIONS' || error.code === 'COORDINATE_OUT_OF_RANGE') {
        return new GeometryPipelineError('INVALID_DIMENSIONS', '图像宽高或采样坐标无效', false);
      }
    }
    return new GeometryPipelineError(
      'TRANSFORM_FAILED', `几何变换失败：${GeometryPipelineService.messageOf(error)}`, true
    );
  }

  private static messageOf(error: Error): string {
    return error.message === '' ? '未知系统错误' : error.message;
  }
}
