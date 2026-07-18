import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import {
  DngSensorEvidence,
  RawDevelopmentAdjustments,
  RawDevelopmentCapability,
  RawDevelopmentCancelToken,
  RawDevelopmentError,
  RawDevelopmentProgress,
  RawDevelopmentProgressHandler,
  RawDevelopmentPreviewAdjustRequest,
  RawDevelopmentPreviewBaseRequest,
  RawDevelopmentPreviewBaseResult,
  RawDevelopmentPreviewRenderResult,
  RawDevelopmentRequest,
  RawDevelopmentResult,
  RawExifField,
  RawProbeRequest,
  RawProbeResult,
  RawWorkingPrecision
} from './RawDevelopmentContracts';
import { RawOutputFormat } from '../../models/RawOutputContracts';
import {
  inspectDngSensorEvidence,
  nonDngSensorEvidence,
  uninspectedDngSensorEvidence
} from './DngSensorEvidenceMath';
import { describeNativeRawPipeline } from './RawPipelineEvidenceMath';
import { NativeRawEngineService } from './NativeRawEngineService';
import { createRawDevelopmentCapability } from './RawCapabilityFactory';
import { NativeRawDecodeResult } from 'liblumen_raw.so';
import { toUserFacingErrorMessage } from '../UserFacingErrorMath';
import { isManagedRawOutputDirectory } from './RawManagedOutputMath';
import {
  analyzeRawPreviewClipping,
  fitRawPreviewSize,
  RawPreviewSize
} from './RawPreviewMath';

const RAW_EXTENSIONS: string[] = ['dng', 'raw', 'cr2', 'cr3', 'nef', 'arw', 'raf', 'orf', 'rw2'];
const DNG_MIME_TYPES: string[] = ['image/dng', 'image/x-adobe-dng', 'image/x-dng'];
const PNG_MIME_TYPES: string[] = ['image/png'];
const TIFF_MIME_TYPES: string[] = ['image/tiff', 'image/tif', 'image/x-tiff'];
const MAXIMUM_PIXEL_MAP_BYTES = 480 * 1024 * 1024;
const MAXIMUM_TILE_BYTES = 16 * 1024 * 1024;
const MINIMUM_FULL_RESOLUTION_RATIO = 0.88;
const API_LEVEL = 24;
const RAW_PREVIEW_DIRECTORY_NAME: string = 'lumen-raw-previews';
const DNG_METADATA_PREFIX_BYTES = 4 * 1024 * 1024;

interface RawSourceHandle {
  source: image.ImageSource;
  file?: fileIo.File;
}

interface ExifDefinition {
  key: image.PropertyKey;
  label: string;
}

interface MetadataValue {
  key: image.PropertyKey;
  value: string;
}

interface RawDimensions {
  width: number;
  height: number;
}

interface SourceInspection {
  result: RawProbeResult;
  expectedDimensions: RawDimensions;
  metadataValues: MetadataValue[];
}

interface DecodedPixelMap {
  pixelMap: image.PixelMap;
  precision: RawWorkingPrecision;
  width: number;
  height: number;
}

interface ToneParameters {
  exposureGain: number;
  redGain: number;
  greenGain: number;
  blueGain: number;
  highlightProtection: number;
  decodeLut: Float32Array;
  encodeLut: Uint8Array;
}

interface MetadataWriteResult {
  itemCount: number;
  warning: string;
}

interface EncodedFileDescriptor {
  format?: RawOutputFormat;
  bitsPerChannel?: number;
}

interface OutputFormatSelection {
  format: RawOutputFormat;
  mimeType: string;
  warning: string;
}

const EXIF_DEFINITIONS: ExifDefinition[] = [
  { key: image.PropertyKey.MAKE, label: '品牌' },
  { key: image.PropertyKey.MODEL, label: '机型' },
  { key: image.PropertyKey.LENS_MODEL, label: '镜头' },
  { key: image.PropertyKey.DATE_TIME_ORIGINAL, label: '拍摄时间' },
  { key: image.PropertyKey.EXPOSURE_TIME, label: '快门' },
  { key: image.PropertyKey.F_NUMBER, label: '光圈' },
  { key: image.PropertyKey.ISO_SPEED_RATINGS, label: 'ISO' },
  { key: image.PropertyKey.FOCAL_LENGTH, label: '焦距' },
  { key: image.PropertyKey.EXPOSURE_BIAS_VALUE, label: '曝光补偿' },
  { key: image.PropertyKey.WHITE_BALANCE, label: '拍摄白平衡' }
];

const PRESERVED_METADATA_KEYS: image.PropertyKey[] = [
  image.PropertyKey.MAKE,
  image.PropertyKey.MODEL,
  image.PropertyKey.LENS_MODEL,
  image.PropertyKey.DATE_TIME_ORIGINAL,
  image.PropertyKey.EXPOSURE_TIME,
  image.PropertyKey.F_NUMBER,
  image.PropertyKey.ISO_SPEED_RATINGS,
  image.PropertyKey.FOCAL_LENGTH,
  image.PropertyKey.EXPOSURE_BIAS_VALUE,
  image.PropertyKey.COPYRIGHT,
  image.PropertyKey.ARTIST
];

export class RawDevelopmentService {
  static getCapability(): RawDevelopmentCapability {
    return RawDevelopmentService.capability();
  }

  static capability(): RawDevelopmentCapability {
    const sourceFormats = RawDevelopmentService.readSourceFormats();
    const outputFormats = RawDevelopmentService.readOutputFormats();
    const supportsDng = RawDevelopmentService.findSupportedMime(sourceFormats, DNG_MIME_TYPES) !== undefined;
    const supportsPng = RawDevelopmentService.findSupportedMime(outputFormats, PNG_MIME_TYPES) !== undefined;
    const supportsTiff = RawDevelopmentService.findSupportedMime(outputFormats, TIFF_MIME_TYPES) !== undefined;
    return createRawDevelopmentCapability({
      apiLevel: API_LEVEL,
      sourceFormats,
      outputFormats,
      supportsDng,
      supportsPng,
      supportsTiff,
      maximumPixelMapBytes: MAXIMUM_PIXEL_MAP_BYTES,
      maximumTileBytes: MAXIMUM_TILE_BYTES
    });
  }

  static async probe(request: RawProbeRequest): Promise<RawProbeResult> {
    RawDevelopmentService.validateSource(request.uri);
    const handle = RawDevelopmentService.openSource(request.uri);
    try {
      const inspection = await RawDevelopmentService.inspectSource(
        handle.source,
        request.uri,
        request.fileName,
        request.verifyFullResolution !== false
      );
      return inspection.result;
    } catch (error) {
      throw RawDevelopmentService.normalizeError(error as Error, 'UNSUPPORTED_RAW');
    } finally {
      await RawDevelopmentService.closeSource(handle);
    }
  }

  static async develop(
    request: RawDevelopmentRequest,
    onProgress?: RawDevelopmentProgressHandler
  ): Promise<RawDevelopmentResult> {
    const startedAt = Date.now();
    RawDevelopmentService.validateSource(request.uri);
    RawDevelopmentService.assertNotCancelled(request.cancelToken);
    const adjustments = RawDevelopmentService.normalizeAdjustments(request.adjustments);
    const warnings: string[] = [];
    let outputPath = '';
    let nativeBasePath = '';
    let decoded: DecodedPixelMap | undefined = undefined;
    let nativeSourceHandle: RawSourceHandle | undefined = undefined;
    const handle = RawDevelopmentService.openSource(request.uri);

    try {
      RawDevelopmentService.emitProgress(onProgress, {
        stage: '探测', completed: 0, total: 1, message: '正在确认 RAW 尺寸、方向与设备解码能力'
      });
      const inspection = await RawDevelopmentService.inspectSource(
        handle.source,
        request.uri,
        request.fileName,
        false
      );
      warnings.push(...inspection.result.warnings);
      const formatSelection = RawDevelopmentService.selectOutputFormat(
        request.outputFormat,
        request.allowPngFallback !== false
      );
      if (formatSelection.warning !== '') {
        warnings.push(formatSelection.warning);
      }

      RawDevelopmentService.assertNotCancelled(request.cancelToken);
      RawDevelopmentService.emitProgress(onProgress, {
        stage: '解码', completed: 0, total: 1, message: '正在按原始像素尺寸解码 RAW'
      });
      nativeBasePath = NativeRawEngineService.createTemporaryOutputPath(
        request.context.cacheDir,
        inspection.result.fileName
      );
      const nativeResult: NativeRawDecodeResult = await NativeRawEngineService.decodeToLinearTiff(
        request.uri, nativeBasePath, false
      );
      const openedNativeSource = RawDevelopmentService.openSource(nativeBasePath);
      nativeSourceHandle = openedNativeSource;
      const nativeDimensions: RawDimensions = { width: nativeResult.width, height: nativeResult.height };
      decoded = await RawDevelopmentService.decodeFullResolution(
        openedNativeSource.source,
        nativeDimensions,
        request.cancelToken
      );
      RawDevelopmentService.verifyDecodedDimensions(decoded, nativeDimensions);
      if (decoded.precision === 'RGBA_8888') {
        warnings.push('当前设备或内存预算未提供 F16 全尺寸工作图，本次显影工作精度为 8 位/通道。');
      }
      RawDevelopmentService.emitProgress(onProgress, {
        stage: '解码', completed: 1, total: 1,
        message: `已完成 ${decoded.width} × ${decoded.height} 全尺寸解码`
      });

      await RawDevelopmentService.processPixelMap(
        decoded.pixelMap,
        decoded.precision,
        adjustments,
        request.cancelToken,
        onProgress
      );
      RawDevelopmentService.assertNotCancelled(request.cancelToken);
      RawDevelopmentService.emitProgress(onProgress, {
        stage: '方向校正', completed: 0, total: 1, message: '正在应用相机方向信息'
      });
      // LibRaw TIFF writer 已按相机方向写出标准方向，不能再次应用 EXIF 旋转。
      RawDevelopmentService.emitProgress(onProgress, {
        stage: '方向校正', completed: 1, total: 1, message: '方向信息已标准化'
      });

      const outputInfo = await decoded.pixelMap.getImageInfo();
      outputPath = RawDevelopmentService.createOutputPath(
        request.context.filesDir,
        request.outputBaseName === undefined ? inspection.result.fileName : request.outputBaseName,
        formatSelection.format,
        request.outputDirectory
      );
      RawDevelopmentService.emitProgress(onProgress, {
        stage: '编码', completed: 0, total: 1, message: `正在编码高质量 ${formatSelection.format}`
      });

      let metadataResult: MetadataWriteResult;
      try {
        metadataResult = await RawDevelopmentService.encodePixelMap(
          decoded.pixelMap,
          outputPath,
          formatSelection.mimeType,
          inspection.metadataValues
        );
      } catch (error) {
        const normalized = RawDevelopmentService.normalizeError(error as Error, 'ENCODE_FAILED');
        if (decoded.precision !== 'RGBA_F16' || normalized.code !== 'ENCODE_FAILED') {
          throw normalized;
        }
        warnings.push('当前编码器不能直接写入 F16 工作图，已改用 RGBA_8888 全尺寸缓冲显影并编码。');
        await RawDevelopmentService.releasePixelMap(decoded.pixelMap);
        decoded = await RawDevelopmentService.decodeRgba8888(
          openedNativeSource.source,
          { width: nativeResult.width, height: nativeResult.height },
          request.cancelToken
        );
        RawDevelopmentService.verifyDecodedDimensions(decoded, {
          width: nativeResult.width,
          height: nativeResult.height
        });
        await RawDevelopmentService.processPixelMap(
          decoded.pixelMap,
          decoded.precision,
          adjustments,
          request.cancelToken,
          onProgress
        );
        metadataResult = await RawDevelopmentService.encodePixelMap(
          decoded.pixelMap,
          outputPath,
          formatSelection.mimeType,
          inspection.metadataValues
        );
      }
      if (metadataResult.warning !== '') {
        warnings.push(metadataResult.warning);
      }
      RawDevelopmentService.emitProgress(onProgress, {
        stage: '编码', completed: 1, total: 1, message: `${formatSelection.format} 文件已写入应用目录`
      });

      RawDevelopmentService.assertNotCancelled(request.cancelToken);
      RawDevelopmentService.emitProgress(onProgress, {
        stage: '验证', completed: 0, total: 1, message: '正在验证成片格式、位深与文件大小'
      });
      const encodedDescriptor = await RawDevelopmentService.inspectEncodedFile(outputPath);
      const outputContainerBits = encodedDescriptor.bitsPerChannel;
      const pipelineEvidence = describeNativeRawPipeline(
        decoded.precision, nativeResult.sourceBits, outputContainerBits
      );
      const workingBits = pipelineEvidence.workingStorageBitsPerChannel;
      warnings.push(...pipelineEvidence.warnings);
      if (outputContainerBits === undefined) {
        warnings.push('成片已生成，但当前编码格式未提供可验证的每通道位深；结果不会标记为 16 位或 32 位。');
      } else if (outputContainerBits < workingBits) {
        warnings.push(`设备编码器将 ${workingBits} 位存储缓冲写成了实际 ${outputContainerBits} 位/通道容器。`);
      }
      if (encodedDescriptor.format !== undefined && encodedDescriptor.format !== formatSelection.format) {
        warnings.push(`设备实际写入 ${encodedDescriptor.format}，与请求的 ${formatSelection.format} 不一致。`);
      }
      const stat = await fileIo.stat(outputPath);
      if (stat.size <= 0) {
        throw new RawDevelopmentError('WRITE_FAILED', '成片文件为空');
      }
      RawDevelopmentService.emitProgress(onProgress, {
        stage: '验证', completed: 1, total: 1, message: '成片已完成并通过文件验证'
      });
      const actualFormat = encodedDescriptor.format === undefined ? formatSelection.format : encodedDescriptor.format;

      return {
        path: outputPath,
        requestedFormat: request.outputFormat,
        actualFormat,
        mimeType: actualFormat === 'TIFF' ? 'image/tiff' : 'image/png',
        width: outputInfo.size.width,
        height: outputInfo.size.height,
        workingPrecision: decoded.precision,
        workingBitsPerChannel: workingBits,
        workingStorageBitsPerChannel: workingBits,
        decoderBackend: pipelineEvidence.decoderBackend,
        processingDomain: pipelineEvidence.processingDomain,
        sourceSignalPrecisionStatus: pipelineEvidence.sourceSignalPrecisionStatus,
        sensorPipelineVerified: pipelineEvidence.sensorPipelineVerified,
        sceneLinearVerified: pipelineEvidence.sceneLinearVerified,
        outputContainerBitsPerChannel: pipelineEvidence.outputContainerBitsPerChannel,
        outputContainerBitDepthVerified: pipelineEvidence.outputContainerBitDepthVerified,
        outputBitsPerChannel: pipelineEvidence.outputEffectiveBitsPerChannel,
        outputEffectiveBitsPerChannel: pipelineEvidence.outputEffectiveBitsPerChannel,
        outputBitDepthVerified: pipelineEvidence.outputEffectiveBitDepthVerified,
        bytesWritten: stat.size,
        adjustments,
        metadataItemsWritten: metadataResult.itemCount,
        durationMs: Date.now() - startedAt,
        warnings
      };
    } catch (error) {
      if (outputPath !== '') {
        RawDevelopmentService.deleteIncompleteOutput(outputPath);
      }
      throw RawDevelopmentService.normalizeError(error as Error, 'DECODE_FAILED');
    } finally {
      if (decoded !== undefined) {
        await RawDevelopmentService.releasePixelMap(decoded.pixelMap);
      }
      if (nativeSourceHandle !== undefined) {
        await RawDevelopmentService.closeSource(nativeSourceHandle);
      }
      NativeRawEngineService.deleteTemporaryOutput(nativeBasePath);
      await RawDevelopmentService.closeSource(handle);
    }
  }

  /**
   * 只执行一次 Native RAW 半尺寸显影，再从线性 16-bit TIFF 生成 neutral PNG。
   * LibRaw 写出的 TIFF 已标准化方向，返回 pixels 可被后续调参直接复用；
   * RawPreviewService 会把它作为不可变 LRU 基础缓存，避免调节滑杆时重复去马赛克。
   */
  static async preparePreviewBase(
    request: RawDevelopmentPreviewBaseRequest,
    onProgress?: RawDevelopmentProgressHandler
  ): Promise<RawDevelopmentPreviewBaseResult> {
    const startedAt = Date.now();
    RawDevelopmentService.validateSource(request.uri);
    if (!Number.isInteger(request.maximumLongEdge) || request.maximumLongEdge < 64 ||
      request.maximumLongEdge > 2048) {
      throw new RawDevelopmentError('INVALID_SOURCE', 'RAW 预览最长边必须是 64 到 2048 之间的整数');
    }
    RawDevelopmentService.assertNotCancelled(request.cancelToken);
    const warnings: string[] = [];
    let decoded: DecodedPixelMap | undefined = undefined;
    let temporaryPath = '';
    let finalPath = '';
    let nativeBasePath = '';
    let nativeSourceHandle: RawSourceHandle | undefined = undefined;
    const handle = RawDevelopmentService.openSource(request.uri);
    try {
      RawDevelopmentService.emitProgress(onProgress, {
        stage: '探测', completed: 0, total: 1, message: '正在确认 RAW 预览尺寸、方向与解码能力'
      });
      const inspection = await RawDevelopmentService.inspectSource(
        handle.source, request.uri, request.fileName, false
      );
      warnings.push(...inspection.result.warnings);
      warnings.push('预览从 Native 半尺寸线性 TIFF 转为 RGBA_8888；最终细节以全分辨率显影为准。');
      nativeBasePath = NativeRawEngineService.createTemporaryOutputPath(
        request.context.cacheDir, `${request.outputKey}-preview`
      );
      const nativeResult: NativeRawDecodeResult = await NativeRawEngineService.decodeToLinearTiff(
        request.uri, nativeBasePath, true
      );
      const openedNativeSource = RawDevelopmentService.openSource(nativeBasePath);
      nativeSourceHandle = openedNativeSource;
      const target = fitRawPreviewSize(
        nativeResult.width,
        nativeResult.height,
        1,
        request.maximumLongEdge
      );
      if (target.rawWidth <= 0 || target.rawHeight <= 0) {
        throw new RawDevelopmentError('INVALID_SOURCE', '无法计算安全的 RAW 预览尺寸');
      }
      RawDevelopmentService.assertNotCancelled(request.cancelToken);
      RawDevelopmentService.emitProgress(onProgress, {
        stage: '解码', completed: 0, total: 1,
        message: `正在解码 ${target.outputWidth} × ${target.outputHeight} RAW 基础预览`
      });
      decoded = await RawDevelopmentService.decodePreviewRgba8888(
        openedNativeSource.source, target, request.cancelToken
      );
      const outputWidth = decoded.width;
      const outputHeight = decoded.height;
      const basePixels = await RawDevelopmentService.readPreviewPixels(decoded.pixelMap, request.cancelToken);
      const clipping = analyzeRawPreviewClipping(basePixels);
      RawDevelopmentService.emitProgress(onProgress, {
        stage: '解码', completed: 1, total: 1,
        message: `已完成 ${decoded.width} × ${decoded.height} Native RAW 基础预览`
      });

      RawDevelopmentService.emitProgress(onProgress, {
        stage: '方向校正', completed: 0, total: 1, message: '正在确认 Native TIFF 标准方向'
      });
      const outputInfo = await decoded.pixelMap.getImageInfo();
      if (outputInfo.size.width !== outputWidth || outputInfo.size.height !== outputHeight) {
        throw new RawDevelopmentError(
          'DECODE_FAILED',
          `RAW 基础预览方向校正后尺寸为 ${outputInfo.size.width} × ${outputInfo.size.height}，` +
          `与目标 ${outputWidth} × ${outputHeight} 不一致`
        );
      }
      RawDevelopmentService.emitProgress(onProgress, {
        stage: '方向校正', completed: 1, total: 1, message: 'Native RAW 预览方向已标准化'
      });

      finalPath = RawDevelopmentService.createPreviewOutputPath(
        request.context.cacheDir, `${request.outputKey}-neutral`
      );
      temporaryPath = `${finalPath}.tmp.png`;
      const pngSelection = RawDevelopmentService.selectOutputFormat('PNG', false);
      RawDevelopmentService.emitProgress(onProgress, {
        stage: '编码', completed: 0, total: 1, message: '正在编码未调整 RAW 预览 PNG'
      });
      await RawDevelopmentService.encodePixelMap(decoded.pixelMap, temporaryPath, pngSelection.mimeType, []);
      RawDevelopmentService.assertNotCancelled(request.cancelToken);
      RawDevelopmentService.emitProgress(onProgress, {
        stage: '验证', completed: 0, total: 1, message: '正在完整解码校验未调整 RAW 预览'
      });
      await RawDevelopmentService.verifyPreviewPng(temporaryPath, outputWidth, outputHeight);
      RawDevelopmentService.assertNotCancelled(request.cancelToken);
      fileIo.moveFileSync(temporaryPath, finalPath, 0);
      temporaryPath = '';
      await RawDevelopmentService.verifyPreviewPng(finalPath, outputWidth, outputHeight);
      RawDevelopmentService.assertNotCancelled(request.cancelToken);
      const stat = fileIo.statSync(finalPath);
      RawDevelopmentService.emitProgress(onProgress, {
        stage: '验证', completed: 1, total: 1, message: '未调整 RAW 预览已通过完整解码校验'
      });
      return {
        neutralPath: finalPath,
        pixels: basePixels,
        rawWidth: decoded.width,
        rawHeight: decoded.height,
        orientation: 1,
        width: outputWidth,
        height: outputHeight,
        sourceWidth: inspection.result.displayWidth,
        sourceHeight: inspection.result.displayHeight,
        neutralBytesWritten: stat.size,
        shadowClippingRatio: clipping.shadowClippingRatio,
        highlightClippingRatio: clipping.highlightClippingRatio,
        clippingSampleCount: clipping.sampleCount,
        durationMs: Date.now() - startedAt,
        warnings
      };
    } catch (error) {
      RawDevelopmentService.deleteIncompleteOutput(temporaryPath);
      RawDevelopmentService.deleteIncompleteOutput(finalPath);
      throw RawDevelopmentService.normalizeError(error as Error, 'DECODE_FAILED');
    } finally {
      if (decoded !== undefined) {
        await RawDevelopmentService.releasePixelMap(decoded.pixelMap);
      }
      if (nativeSourceHandle !== undefined) {
        await RawDevelopmentService.closeSource(nativeSourceHandle);
      }
      NativeRawEngineService.deleteTemporaryOutput(nativeBasePath);
      await RawDevelopmentService.closeSource(handle);
    }
  }

  /** 从不可变基础像素复制工作缓冲，再按成片相同的显影、方向、编码顺序生成参数预览。 */
  static async renderAdjustedPreview(
    request: RawDevelopmentPreviewAdjustRequest,
    onProgress?: RawDevelopmentProgressHandler
  ): Promise<RawDevelopmentPreviewRenderResult> {
    const startedAt = Date.now();
    RawDevelopmentService.assertNotCancelled(request.cancelToken);
    if (request.rawWidth <= 0 || request.rawHeight <= 0 || request.width <= 0 || request.height <= 0 ||
      request.rawWidth * request.rawHeight * 4 !== request.pixels.length ||
      Math.max(request.width, request.height) > 2048) {
      throw new RawDevelopmentError('INVALID_SOURCE', 'RAW 预览基础像素尺寸无效');
    }
    const adjustments = RawDevelopmentService.normalizeAdjustments(request.adjustments);
    const workingPixels = new Uint8Array(request.pixels.length);
    workingPixels.set(request.pixels);
    let pixelMap: image.PixelMap | undefined = undefined;
    let temporaryPath = '';
    let finalPath = '';
    try {
      pixelMap = await image.createPixelMap(workingPixels.buffer, {
        size: { width: request.rawWidth, height: request.rawHeight },
        srcPixelFormat: image.PixelMapFormat.RGBA_8888,
        pixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: true,
        alphaType: image.AlphaType.UNPREMUL
      });
      RawDevelopmentService.assertNotCancelled(request.cancelToken);
      await RawDevelopmentService.processPixelMap(
        pixelMap, 'RGBA_8888', adjustments, request.cancelToken, onProgress, 64
      );
      RawDevelopmentService.assertNotCancelled(request.cancelToken);
      RawDevelopmentService.emitProgress(onProgress, {
        stage: '方向校正', completed: 0, total: 1, message: '正在应用相机方向信息'
      });
      await RawDevelopmentService.applyOrientation(pixelMap, request.orientation);
      const outputInfo = await pixelMap.getImageInfo();
      if (outputInfo.size.width !== request.width || outputInfo.size.height !== request.height) {
        throw new RawDevelopmentError('DECODE_FAILED', 'RAW 参数预览方向校正后尺寸发生漂移');
      }
      RawDevelopmentService.emitProgress(onProgress, {
        stage: '方向校正', completed: 1, total: 1, message: 'RAW 参数预览方向已标准化'
      });
      const adjustedPixels = await RawDevelopmentService.readPreviewPixels(pixelMap, request.cancelToken);
      const clipping = analyzeRawPreviewClipping(adjustedPixels);
      finalPath = RawDevelopmentService.createPreviewOutputPath(request.context.cacheDir, request.outputKey);
      temporaryPath = `${finalPath}.tmp.png`;
      const pngSelection = RawDevelopmentService.selectOutputFormat('PNG', false);
      RawDevelopmentService.emitProgress(onProgress, {
        stage: '编码', completed: 0, total: 1, message: '正在编码 RAW 调参预览 PNG'
      });
      await RawDevelopmentService.encodePixelMap(pixelMap, temporaryPath, pngSelection.mimeType, []);
      RawDevelopmentService.assertNotCancelled(request.cancelToken);
      RawDevelopmentService.emitProgress(onProgress, {
        stage: '验证', completed: 0, total: 1, message: '正在完整解码校验 RAW 调参预览'
      });
      await RawDevelopmentService.verifyPreviewPng(temporaryPath, request.width, request.height);
      RawDevelopmentService.assertNotCancelled(request.cancelToken);
      fileIo.moveFileSync(temporaryPath, finalPath, 0);
      temporaryPath = '';
      await RawDevelopmentService.verifyPreviewPng(finalPath, request.width, request.height);
      RawDevelopmentService.assertNotCancelled(request.cancelToken);
      const stat = fileIo.statSync(finalPath);
      RawDevelopmentService.emitProgress(onProgress, {
        stage: '验证', completed: 1, total: 1, message: 'RAW 调参预览已通过完整解码校验'
      });
      return {
        path: finalPath,
        width: request.width,
        height: request.height,
        sourceWidth: request.sourceWidth,
        sourceHeight: request.sourceHeight,
        bytesWritten: stat.size,
        adjustments,
        shadowClippingRatio: clipping.shadowClippingRatio,
        highlightClippingRatio: clipping.highlightClippingRatio,
        clippingSampleCount: clipping.sampleCount,
        durationMs: Date.now() - startedAt,
        warnings: request.warnings.slice()
      };
    } catch (error) {
      RawDevelopmentService.deleteIncompleteOutput(temporaryPath);
      RawDevelopmentService.deleteIncompleteOutput(finalPath);
      throw RawDevelopmentService.normalizeError(error as Error, 'DECODE_FAILED');
    } finally {
      if (pixelMap !== undefined) {
        await RawDevelopmentService.releasePixelMap(pixelMap);
      }
    }
  }

  static formatError(error: Error): string {
    const rawError = RawDevelopmentService.normalizeError(error, 'DECODE_FAILED');
    return toUserFacingErrorMessage(rawError.message, 'RAW 处理失败，请检查文件后重试');
  }

  private static async inspectSource(
    source: image.ImageSource,
    uri: string,
    requestedFileName: string | undefined,
    verifyFullResolution: boolean
  ): Promise<SourceInspection> {
    const info = await source.getImageInfo(0);
    const fileName = RawDevelopmentService.resolveFileName(uri, requestedFileName);
    const extension = RawDevelopmentService.resolveExtension(fileName);
    const dngVersion = await RawDevelopmentService.readOptionalProperty(source, image.PropertyKey.DNG_VERSION);
    RawDevelopmentService.assertRawCandidate(extension, dngVersion, info.mimeType);
    const orientation = RawDevelopmentService.parseOrientation(
      await RawDevelopmentService.readOptionalProperty(source, image.PropertyKey.ORIENTATION)
    );
    const metadataDimensions = await RawDevelopmentService.readMetadataDimensions(source);
    const expectedDimensions = RawDevelopmentService.largestDimensions(
      { width: info.size.width, height: info.size.height },
      metadataDimensions
    );
    RawDevelopmentService.validateDimensions(expectedDimensions);
    const bitsPerSample = RawDevelopmentService.parseLargestNumber(
      await RawDevelopmentService.readOptionalProperty(source, image.PropertyKey.BITS_PER_SAMPLE)
    );
    const dngSensorEvidence = RawDevelopmentService.readDngSensorEvidence(uri, extension);
    const exif = await RawDevelopmentService.readExif(source);
    const metadataValues = await RawDevelopmentService.readPreservedMetadata(source);
    const warnings: string[] = [
      '完整显影将由固定版本 LibRaw 读取传感器样本，并生成线性 16-bit TIFF 基础像素；原始 RAW 不会被改写。'
    ];
    if (dngSensorEvidence.status === 'COMPLETE_METADATA') {
      warnings.push(
        `已验证 DNG ${dngSensorEvidence.sensorBitsPerSample ?? 0}-bit ${dngSensorEvidence.cfaPattern ?? 'CFA'} ` +
        '传感器标签；完整显影会由 Native RAW 引擎直接消费对应样本。'
      );
    } else if (extension === 'dng') {
      warnings.push(`DNG 传感器标签未完成白名单验证：${dngSensorEvidence.reason}`);
    }
    let verifiedPrecision: RawWorkingPrecision | undefined = undefined;

    if (verifyFullResolution) {
      const decoded = await RawDevelopmentService.decodeFullResolution(source, expectedDimensions, undefined);
      try {
        RawDevelopmentService.verifyDecodedDimensions(decoded, expectedDimensions);
        verifiedPrecision = decoded.precision;
        if (decoded.precision === 'RGBA_8888') {
          warnings.push('系统兼容探测只能提供 8 位/通道全尺寸 RGB；该结果不代表 Native RAW 有效精度。');
        }
      } finally {
        await RawDevelopmentService.releasePixelMap(decoded.pixelMap);
      }
    } else {
      warnings.push('尚未执行全尺寸像素解码；开始显影时会再次验证，绝不会用嵌入预览代替成片。');
    }

    const swapsAxes = orientation >= 5 && orientation <= 8;
    return {
      expectedDimensions,
      metadataValues,
      result: {
        uri,
        fileName,
        extension,
        rawKind: dngVersion === '' ? extension.toUpperCase() : 'DNG',
        mimeType: info.mimeType,
        encodedWidth: expectedDimensions.width,
        encodedHeight: expectedDimensions.height,
        displayWidth: swapsAxes ? expectedDimensions.height : expectedDimensions.width,
        displayHeight: swapsAxes ? expectedDimensions.width : expectedDimensions.height,
        orientation,
        bitsPerSample,
        isHdr: info.isHdr,
        dngVersion: dngVersion === '' ? undefined : dngVersion,
        fullResolutionStatus: verifyFullResolution ? 'VERIFIED' : 'NOT_VERIFIED',
        verifiedWorkingPrecision: verifiedPrecision,
        decoderBackend: 'IMAGEKIT_RENDERED_RGB',
        processingDomain: 'RENDERED_RGB_UNKNOWN_TRANSFER',
        sourceSignalPrecisionStatus: 'UNVERIFIED',
        sensorPipelineVerified: false,
        sceneLinearVerified: false,
        dngSensorEvidence,
        exif,
        warnings
      }
    };
  }

  private static readDngSensorEvidence(uri: string, extension: string): DngSensorEvidence {
    if (extension !== 'dng') {
      return nonDngSensorEvidence();
    }
    let file: fileIo.File | undefined = undefined;
    try {
      file = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      const buffer = new ArrayBuffer(DNG_METADATA_PREFIX_BYTES);
      const bytesRead = fileIo.readSync(file.fd, buffer, {
        offset: 0,
        length: DNG_METADATA_PREFIX_BYTES
      });
      if (bytesRead <= 0) {
        return uninspectedDngSensorEvidence('无法读取 DNG 元数据前缀');
      }
      return inspectDngSensorEvidence(new Uint8Array(buffer, 0, bytesRead));
    } catch (_error) {
      return uninspectedDngSensorEvidence('当前文件 URI 不允许独立读取 DNG 传感器目录');
    } finally {
      if (file !== undefined) {
        try {
          fileIo.closeSync(file);
        } catch (_error) {
        }
      }
    }
  }

  private static async decodeFullResolution(
    source: image.ImageSource,
    expectedDimensions: RawDimensions,
    cancelToken: RawDevelopmentCancelToken | undefined
  ): Promise<DecodedPixelMap> {
    RawDevelopmentService.assertNotCancelled(cancelToken);
    const f16Bytes = expectedDimensions.width * expectedDimensions.height * 8;
    if (f16Bytes <= MAXIMUM_PIXEL_MAP_BYTES) {
      let f16PixelMap: image.PixelMap | undefined = undefined;
      try {
        f16PixelMap = await source.createPixelMap({
          desiredPixelFormat: image.PixelMapFormat.RGBA_F16,
          editable: true
        });
        const info = await f16PixelMap.getImageInfo();
        if (info.pixelFormat === image.PixelMapFormat.RGBA_F16) {
          return {
            pixelMap: f16PixelMap,
            precision: 'RGBA_F16',
            width: info.size.width,
            height: info.size.height
          };
        }
      } catch (_error) {
      }
      if (f16PixelMap !== undefined) {
        await RawDevelopmentService.releasePixelMap(f16PixelMap);
      }
    }
    return RawDevelopmentService.decodeRgba8888(source, expectedDimensions, cancelToken);
  }

  private static async decodeRgba8888(
    source: image.ImageSource,
    expectedDimensions: RawDimensions,
    cancelToken: RawDevelopmentCancelToken | undefined
  ): Promise<DecodedPixelMap> {
    RawDevelopmentService.assertNotCancelled(cancelToken);
    const rgbaBytes = expectedDimensions.width * expectedDimensions.height * 4;
    if (rgbaBytes > MAXIMUM_PIXEL_MAP_BYTES) {
      throw new RawDevelopmentError(
        'IMAGE_TOO_LARGE',
        `照片需要约 ${RawDevelopmentService.formatBytes(rgbaBytes)} 像素内存，超过本机单次显影上限 ${RawDevelopmentService.formatBytes(MAXIMUM_PIXEL_MAP_BYTES)}`
      );
    }
    try {
      const pixelMap = await source.createPixelMap({
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: true
      });
      const info = await pixelMap.getImageInfo();
      if (info.pixelFormat !== image.PixelMapFormat.RGBA_8888) {
        await RawDevelopmentService.releasePixelMap(pixelMap);
        throw new RawDevelopmentError('UNSUPPORTED_RAW', '设备没有提供可编辑的 RGBA RAW 解码结果');
      }
      return {
        pixelMap,
        precision: 'RGBA_8888',
        width: info.size.width,
        height: info.size.height
      };
    } catch (error) {
      throw RawDevelopmentService.normalizeError(error as Error, 'UNSUPPORTED_RAW');
    }
  }

  private static async decodePreviewRgba8888(
    source: image.ImageSource,
    target: RawPreviewSize,
    cancelToken: RawDevelopmentCancelToken
  ): Promise<DecodedPixelMap> {
    RawDevelopmentService.assertNotCancelled(cancelToken);
    try {
      const pixelMap = await source.createPixelMap({
        desiredSize: { width: target.rawWidth, height: target.rawHeight },
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: true
      });
      const info = await pixelMap.getImageInfo();
      const widthDelta = Math.abs(info.size.width - target.rawWidth);
      const heightDelta = Math.abs(info.size.height - target.rawHeight);
      if (info.pixelFormat !== image.PixelMapFormat.RGBA_8888 || info.size.width <= 0 ||
        info.size.height <= 0 || Math.max(info.size.width, info.size.height) > 2048 ||
        widthDelta > 2 || heightDelta > 2) {
        await RawDevelopmentService.releasePixelMap(pixelMap);
        throw new RawDevelopmentError(
          'DECODE_FAILED',
          `设备返回的 RAW 预览为 ${info.size.width} × ${info.size.height}，` +
          `未遵守 ${target.rawWidth} × ${target.rawHeight} 的低分辨率解码请求（允许 2 像素取整误差）`
        );
      }
      RawDevelopmentService.assertNotCancelled(cancelToken);
      return {
        pixelMap,
        precision: 'RGBA_8888',
        width: info.size.width,
        height: info.size.height
      };
    } catch (error) {
      throw RawDevelopmentService.normalizeError(error as Error, 'UNSUPPORTED_RAW');
    }
  }

  private static async readPreviewPixels(
    pixelMap: image.PixelMap,
    cancelToken: RawDevelopmentCancelToken
  ): Promise<Uint8Array> {
    RawDevelopmentService.assertNotCancelled(cancelToken);
    const info = await pixelMap.getImageInfo();
    const pixelCount = info.size.width * info.size.height;
    if (info.pixelFormat !== image.PixelMapFormat.RGBA_8888 || pixelCount <= 0 ||
      pixelCount > 2048 * 2048) {
      throw new RawDevelopmentError('DECODE_FAILED', 'RAW 预览剪切统计没有安全的 RGBA 像素缓冲');
    }
    const buffer = new ArrayBuffer(pixelCount * 4);
    await pixelMap.readPixelsToBuffer(buffer);
    RawDevelopmentService.assertNotCancelled(cancelToken);
    return new Uint8Array(buffer);
  }

  private static verifyDecodedDimensions(decoded: DecodedPixelMap, expected: RawDimensions): void {
    const directRatio = Math.min(decoded.width / expected.width, decoded.height / expected.height);
    const swappedRatio = Math.min(decoded.width / expected.height, decoded.height / expected.width);
    if (Math.max(directRatio, swappedRatio) < MINIMUM_FULL_RESOLUTION_RATIO) {
      throw new RawDevelopmentError(
        'EMBEDDED_PREVIEW_ONLY',
        `设备只解码出 ${decoded.width} × ${decoded.height}，低于 RAW 记录的 ${expected.width} × ${expected.height}；为避免把嵌入预览冒充成片，已停止显影`
      );
    }
  }

  private static async processPixelMap(
    pixelMap: image.PixelMap,
    precision: RawWorkingPrecision,
    adjustments: RawDevelopmentAdjustments,
    cancelToken: RawDevelopmentCancelToken | undefined,
    onProgress: RawDevelopmentProgressHandler | undefined,
    maximumRowsPerTile?: number
  ): Promise<void> {
    const info = await pixelMap.getImageInfo();
    const bytesPerPixel = precision === 'RGBA_F16' ? 8 : 4;
    const rowBytes = info.size.width * bytesPerPixel;
    let rowsPerTile = Math.max(1, Math.floor(MAXIMUM_TILE_BYTES / Math.max(1, rowBytes)));
    if (maximumRowsPerTile !== undefined) {
      rowsPerTile = Math.min(rowsPerTile, Math.max(1, Math.floor(maximumRowsPerTile)));
    }
    const tileCount = Math.ceil(info.size.height / rowsPerTile);
    const buffer = new ArrayBuffer(rowBytes * Math.min(rowsPerTile, info.size.height));
    const tone = RawDevelopmentService.createToneParameters(adjustments);

    for (let tileIndex = 0; tileIndex < tileCount; tileIndex += 1) {
      RawDevelopmentService.assertNotCancelled(cancelToken);
      const y = tileIndex * rowsPerTile;
      const tileHeight = Math.min(rowsPerTile, info.size.height - y);
      const area: image.PositionArea = {
        pixels: buffer,
        offset: 0,
        stride: rowBytes,
        region: {
          x: 0,
          y,
          size: { width: info.size.width, height: tileHeight }
        }
      };
      await pixelMap.readPixels(area);
      if (precision === 'RGBA_F16') {
        RawDevelopmentService.processF16Tile(buffer, info.size.width * tileHeight, tone);
      } else {
        RawDevelopmentService.processRgba8888Tile(buffer, info.size.width * tileHeight, tone);
      }
      await pixelMap.writePixels(area);
      RawDevelopmentService.emitProgress(onProgress, {
        stage: '显影',
        completed: tileIndex + 1,
        total: tileCount,
        message: `正在显影第 ${tileIndex + 1}/${tileCount} 个像素分块`
      });
      await RawDevelopmentService.yieldToUi();
    }
  }

  private static processRgba8888Tile(buffer: ArrayBuffer, pixelCount: number, tone: ToneParameters): void {
    const pixels = new Uint8Array(buffer);
    const output = new Float32Array(3);
    for (let index = 0; index < pixelCount; index += 1) {
      const offset = index * 4;
      const red = tone.decodeLut[pixels[offset]];
      const green = tone.decodeLut[pixels[offset + 1]];
      const blue = tone.decodeLut[pixels[offset + 2]];
      RawDevelopmentService.applyTone(red, green, blue, tone, output);
      pixels[offset] = tone.encodeLut[Math.round(output[0] * 4096)];
      pixels[offset + 1] = tone.encodeLut[Math.round(output[1] * 4096)];
      pixels[offset + 2] = tone.encodeLut[Math.round(output[2] * 4096)];
    }
  }

  private static processF16Tile(buffer: ArrayBuffer, pixelCount: number, tone: ToneParameters): void {
    const pixels = new Uint16Array(buffer);
    const output = new Float32Array(3);
    for (let index = 0; index < pixelCount; index += 1) {
      const offset = index * 4;
      const red = RawDevelopmentService.halfToFloat(pixels[offset]);
      const green = RawDevelopmentService.halfToFloat(pixels[offset + 1]);
      const blue = RawDevelopmentService.halfToFloat(pixels[offset + 2]);
      RawDevelopmentService.applyTone(red, green, blue, tone, output);
      pixels[offset] = RawDevelopmentService.floatToHalf(output[0]);
      pixels[offset + 1] = RawDevelopmentService.floatToHalf(output[1]);
      pixels[offset + 2] = RawDevelopmentService.floatToHalf(output[2]);
    }
  }

  private static applyTone(
    red: number,
    green: number,
    blue: number,
    tone: ToneParameters,
    output: Float32Array
  ): void {
    let adjustedRed = Math.max(0, red) * tone.redGain;
    let adjustedGreen = Math.max(0, green) * tone.greenGain;
    let adjustedBlue = Math.max(0, blue) * tone.blueGain;
    const sourcePeak = Math.max(adjustedRed, Math.max(adjustedGreen, adjustedBlue));
    let exposureGain = tone.exposureGain;
    if (exposureGain > 1 && tone.highlightProtection > 0) {
      const highlightPosition = RawDevelopmentService.smoothStep(0.45, 1, sourcePeak);
      exposureGain = 1 + (exposureGain - 1) * (1 - tone.highlightProtection * highlightPosition);
    }
    adjustedRed *= exposureGain;
    adjustedGreen *= exposureGain;
    adjustedBlue *= exposureGain;
    const exposedPeak = Math.max(adjustedRed, Math.max(adjustedGreen, adjustedBlue));
    if (tone.highlightProtection > 0 && exposedPeak > 0.72) {
      const excess = exposedPeak - 0.72;
      const compressedPeak = Math.min(1, 0.72 + excess / (1 + tone.highlightProtection * 2.8 * excess));
      const scale = compressedPeak / exposedPeak;
      adjustedRed *= scale;
      adjustedGreen *= scale;
      adjustedBlue *= scale;
    }
    output[0] = RawDevelopmentService.clamp01(adjustedRed);
    output[1] = RawDevelopmentService.clamp01(adjustedGreen);
    output[2] = RawDevelopmentService.clamp01(adjustedBlue);
  }

  private static createToneParameters(adjustments: RawDevelopmentAdjustments): ToneParameters {
    const temperatureOffset = Math.log(adjustments.temperatureKelvin / 6500);
    const tintOffset = adjustments.tint / 150;
    const decodeLut = new Float32Array(256);
    const encodeLut = new Uint8Array(4097);
    for (let index = 0; index < decodeLut.length; index += 1) {
      const encoded = index / 255;
      decodeLut[index] = encoded <= 0.04045 ? encoded / 12.92 : Math.pow((encoded + 0.055) / 1.055, 2.4);
    }
    for (let index = 0; index < encodeLut.length; index += 1) {
      const linear = index / 4096;
      const encoded = linear <= 0.0031308 ? linear * 12.92 : 1.055 * Math.pow(linear, 1 / 2.4) - 0.055;
      encodeLut[index] = Math.round(RawDevelopmentService.clamp01(encoded) * 255);
    }
    return {
      exposureGain: Math.pow(2, adjustments.exposureEv),
      redGain: Math.exp(temperatureOffset * 0.45 + tintOffset * 0.08),
      greenGain: Math.exp(-tintOffset * 0.18),
      blueGain: Math.exp(-temperatureOffset * 0.55 + tintOffset * 0.08),
      highlightProtection: adjustments.highlightProtection,
      decodeLut,
      encodeLut
    };
  }

  private static async encodePixelMap(
    pixelMap: image.PixelMap,
    path: string,
    mimeType: string,
    metadataValues: MetadataValue[]
  ): Promise<MetadataWriteResult> {
    let target: fileIo.File | undefined = undefined;
    let packer: image.ImagePacker | undefined = undefined;
    try {
      target = fileIo.openSync(path, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      packer = image.createImagePacker();
      await packer.packToFile(pixelMap, target.fd, {
        format: mimeType,
        quality: 100,
        needsPackProperties: false
      });
      fileIo.fsyncSync(target.fd);
      return await RawDevelopmentService.writeMetadata(target.fd, metadataValues);
    } catch (error) {
      RawDevelopmentService.deleteIncompleteOutput(path);
      throw RawDevelopmentService.normalizeError(error as Error, 'ENCODE_FAILED');
    } finally {
      if (packer !== undefined) {
        try {
          await packer.release();
        } catch (_error) {
        }
      }
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
        } catch (_error) {
        }
      }
    }
  }

  private static async writeMetadata(fd: number, values: MetadataValue[]): Promise<MetadataWriteResult> {
    const destinationSource = image.createImageSource(fd);
    if (destinationSource === undefined) {
      return { itemCount: 0, warning: '成片有效，但当前格式不支持追加相机 EXIF。' };
    }
    let itemCount = 0;
    let failedCount = 0;
    try {
      for (let index = 0; index < values.length; index += 1) {
        try {
          await destinationSource.modifyImageProperty(values[index].key, values[index].value);
          itemCount += 1;
        } catch (_error) {
          failedCount += 1;
        }
      }
      try {
        await destinationSource.modifyImageProperty(image.PropertyKey.ORIENTATION, '1');
        itemCount += 1;
      } catch (_error) {
        failedCount += 1;
      }
      try {
        await destinationSource.modifyImageProperty(image.PropertyKey.SOFTWARE, 'Lumen RAW Development');
        itemCount += 1;
      } catch (_error) {
        failedCount += 1;
      }
    } finally {
      try {
        await destinationSource.release();
      } catch (_error) {
      }
    }
    try {
      fileIo.fsyncSync(fd);
    } catch (_error) {
      failedCount += 1;
    }
    return {
      itemCount,
      warning: failedCount === 0 ? '' : `成片有效，但有 ${failedCount} 项 EXIF 无法写入当前格式。`
    };
  }

  private static async inspectEncodedFile(path: string): Promise<EncodedFileDescriptor> {
    let file: fileIo.File | undefined = undefined;
    try {
      const stat = await fileIo.stat(path);
      const readLength = Math.max(0, Math.min(stat.size, 1024 * 1024));
      if (readLength === 0) {
        return {};
      }
      const buffer = new ArrayBuffer(readLength);
      file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      const bytesRead = fileIo.readSync(file.fd, buffer, { offset: 0, length: readLength });
      const bytes = new Uint8Array(buffer, 0, bytesRead);
      const descriptor = RawDevelopmentService.parseEncodedHeader(bytes);
      if (descriptor.bitsPerChannel !== undefined) {
        return descriptor;
      }
      const propertyBits = await RawDevelopmentService.readOutputBitsFromMetadata(path);
      return {
        format: descriptor.format,
        bitsPerChannel: propertyBits
      };
    } catch (_error) {
      return {};
    } finally {
      if (file !== undefined) {
        try {
          fileIo.closeSync(file);
        } catch (_error) {
        }
      }
    }
  }

  private static parseEncodedHeader(bytes: Uint8Array): EncodedFileDescriptor {
    if (bytes.length >= 25 && bytes[0] === 137 && bytes[1] === 80 && bytes[2] === 78 && bytes[3] === 71 &&
      bytes[4] === 13 && bytes[5] === 10 && bytes[6] === 26 && bytes[7] === 10) {
      return { format: 'PNG', bitsPerChannel: bytes[24] };
    }
    if (bytes.length < 8) {
      return {};
    }
    const littleEndian = bytes[0] === 73 && bytes[1] === 73;
    const bigEndian = bytes[0] === 77 && bytes[1] === 77;
    if (!littleEndian && !bigEndian) {
      return {};
    }
    if (RawDevelopmentService.readUint16(bytes, 2, littleEndian) !== 42) {
      return {};
    }
    const ifdOffset = RawDevelopmentService.readUint32(bytes, 4, littleEndian);
    if (ifdOffset + 2 > bytes.length) {
      return { format: 'TIFF' };
    }
    const entryCount = RawDevelopmentService.readUint16(bytes, ifdOffset, littleEndian);
    for (let index = 0; index < entryCount; index += 1) {
      const entryOffset = ifdOffset + 2 + index * 12;
      if (entryOffset + 12 > bytes.length) {
        break;
      }
      const tag = RawDevelopmentService.readUint16(bytes, entryOffset, littleEndian);
      if (tag !== 258) {
        continue;
      }
      const type = RawDevelopmentService.readUint16(bytes, entryOffset + 2, littleEndian);
      const count = RawDevelopmentService.readUint32(bytes, entryOffset + 4, littleEndian);
      if (type !== 3 || count <= 0 || count > 16) {
        return { format: 'TIFF' };
      }
      const valuesOffset = count * 2 <= 4 ? entryOffset + 8 : RawDevelopmentService.readUint32(
        bytes, entryOffset + 8, littleEndian
      );
      if (valuesOffset + count * 2 > bytes.length) {
        return { format: 'TIFF' };
      }
      let maximumBits = 0;
      for (let valueIndex = 0; valueIndex < count; valueIndex += 1) {
        maximumBits = Math.max(
          maximumBits,
          RawDevelopmentService.readUint16(bytes, valuesOffset + valueIndex * 2, littleEndian)
        );
      }
      return { format: 'TIFF', bitsPerChannel: maximumBits > 0 ? maximumBits : undefined };
    }
    return { format: 'TIFF' };
  }

  private static async readOutputBitsFromMetadata(path: string): Promise<number | undefined> {
    const handle = RawDevelopmentService.openSource(path);
    try {
      return RawDevelopmentService.parseLargestNumber(
        await RawDevelopmentService.readOptionalProperty(handle.source, image.PropertyKey.BITS_PER_SAMPLE)
      );
    } catch (_error) {
      return undefined;
    } finally {
      await RawDevelopmentService.closeSource(handle);
    }
  }

  private static readUint16(bytes: Uint8Array, offset: number, littleEndian: boolean): number {
    if (offset < 0 || offset + 2 > bytes.length) {
      return 0;
    }
    return littleEndian ? bytes[offset] + bytes[offset + 1] * 256 : bytes[offset] * 256 + bytes[offset + 1];
  }

  private static readUint32(bytes: Uint8Array, offset: number, littleEndian: boolean): number {
    if (offset < 0 || offset + 4 > bytes.length) {
      return 0;
    }
    if (littleEndian) {
      return bytes[offset] + bytes[offset + 1] * 256 + bytes[offset + 2] * 65536 + bytes[offset + 3] * 16777216;
    }
    return bytes[offset] * 16777216 + bytes[offset + 1] * 65536 + bytes[offset + 2] * 256 + bytes[offset + 3];
  }

  private static async readExif(source: image.ImageSource): Promise<RawExifField[]> {
    const fields: RawExifField[] = [];
    for (let index = 0; index < EXIF_DEFINITIONS.length; index += 1) {
      const definition = EXIF_DEFINITIONS[index];
      const value = await RawDevelopmentService.readOptionalProperty(source, definition.key);
      if (RawDevelopmentService.isUsefulMetadata(value)) {
        fields.push({ key: definition.key, label: definition.label, value });
      }
    }
    return fields;
  }

  private static async readPreservedMetadata(source: image.ImageSource): Promise<MetadataValue[]> {
    const values: MetadataValue[] = [];
    for (let index = 0; index < PRESERVED_METADATA_KEYS.length; index += 1) {
      const key = PRESERVED_METADATA_KEYS[index];
      const value = await RawDevelopmentService.readOptionalProperty(source, key);
      if (RawDevelopmentService.isUsefulMetadata(value)) {
        values.push({ key, value });
      }
    }
    return values;
  }

  private static async readMetadataDimensions(source: image.ImageSource): Promise<RawDimensions> {
    const pixelWidth = RawDevelopmentService.parseLargestNumber(
      await RawDevelopmentService.readOptionalProperty(source, image.PropertyKey.PIXEL_X_DIMENSION)
    );
    const pixelHeight = RawDevelopmentService.parseLargestNumber(
      await RawDevelopmentService.readOptionalProperty(source, image.PropertyKey.PIXEL_Y_DIMENSION)
    );
    const imageWidth = RawDevelopmentService.parseLargestNumber(
      await RawDevelopmentService.readOptionalProperty(source, image.PropertyKey.IMAGE_WIDTH)
    );
    const imageHeight = RawDevelopmentService.parseLargestNumber(
      await RawDevelopmentService.readOptionalProperty(source, image.PropertyKey.IMAGE_LENGTH)
    );
    const defaultCrop = RawDevelopmentService.parseNumberList(
      await RawDevelopmentService.readOptionalProperty(source, image.PropertyKey.DEFAULT_CROP_SIZE)
    );
    let result: RawDimensions = { width: 0, height: 0 };
    if (pixelWidth !== undefined && pixelHeight !== undefined) {
      result = RawDevelopmentService.largestDimensions(result, { width: pixelWidth, height: pixelHeight });
    }
    if (imageWidth !== undefined && imageHeight !== undefined) {
      result = RawDevelopmentService.largestDimensions(result, { width: imageWidth, height: imageHeight });
    }
    if (defaultCrop.length >= 2) {
      result = RawDevelopmentService.largestDimensions(result, { width: defaultCrop[0], height: defaultCrop[1] });
    }
    return result;
  }

  private static async readOptionalProperty(source: image.ImageSource, key: image.PropertyKey): Promise<string> {
    try {
      return (await source.getImageProperty(key)).trim();
    } catch (_error) {
      return '';
    }
  }

  private static isUsefulMetadata(value: string): boolean {
    const normalized = value.trim().toLowerCase();
    return normalized !== '' && normalized.indexOf('unknown value') < 0 && normalized !== 'undefined';
  }

  private static parseNumberList(value: string): number[] {
    const normalized = value.replace(/[^0-9./-]+/g, ' ').trim();
    if (normalized === '') {
      return [];
    }
    const tokens = normalized.split(/\s+/);
    const result: number[] = [];
    for (let index = 0; index < tokens.length; index += 1) {
      const token = tokens[index];
      const slash = token.indexOf('/');
      let parsed = 0;
      if (slash > 0 && slash < token.length - 1) {
        const numerator = Number.parseFloat(token.substring(0, slash));
        const denominator = Number.parseFloat(token.substring(slash + 1));
        parsed = denominator === 0 ? 0 : numerator / denominator;
      } else {
        parsed = Number.parseFloat(token);
      }
      if (Number.isFinite(parsed) && parsed > 0) {
        result.push(Math.round(parsed));
      }
    }
    return result;
  }

  private static parseLargestNumber(value: string): number | undefined {
    const values = RawDevelopmentService.parseNumberList(value);
    if (values.length === 0) {
      return undefined;
    }
    let maximum = values[0];
    for (let index = 1; index < values.length; index += 1) {
      maximum = Math.max(maximum, values[index]);
    }
    return maximum;
  }

  private static largestDimensions(first: RawDimensions, second: RawDimensions): RawDimensions {
    const firstArea = Math.max(0, first.width) * Math.max(0, first.height);
    const secondArea = Math.max(0, second.width) * Math.max(0, second.height);
    return secondArea > firstArea ? second : first;
  }

  private static validateDimensions(dimensions: RawDimensions): void {
    if (!Number.isFinite(dimensions.width) || !Number.isFinite(dimensions.height) ||
      dimensions.width <= 0 || dimensions.height <= 0 || dimensions.width > 200000 || dimensions.height > 200000) {
      throw new RawDevelopmentError('INVALID_SOURCE', 'RAW 没有提供可信的像素尺寸');
    }
  }

  private static assertRawCandidate(extension: string, dngVersion: string, mimeType: string): void {
    if (RAW_EXTENSIONS.indexOf(extension) < 0 && dngVersion === '' &&
      RawDevelopmentService.findSupportedMime([mimeType], DNG_MIME_TYPES) === undefined) {
      throw new RawDevelopmentError('NOT_RAW', '所选文件不是可识别的 RAW 照片');
    }
  }

  private static selectOutputFormat(
    requested: RawOutputFormat,
    allowPngFallback: boolean
  ): OutputFormatSelection {
    const supported = RawDevelopmentService.readOutputFormats();
    if (requested === 'TIFF') {
      const tiffMime = RawDevelopmentService.findSupportedMime(supported, TIFF_MIME_TYPES);
      if (tiffMime !== undefined) {
        return { format: 'TIFF', mimeType: tiffMime, warning: '' };
      }
      if (!allowPngFallback) {
        throw new RawDevelopmentError('OUTPUT_FORMAT_UNSUPPORTED', '当前设备的 ImageKit 编码器不支持 TIFF');
      }
      const pngMime = RawDevelopmentService.findSupportedMime(supported, PNG_MIME_TYPES);
      if (pngMime === undefined) {
        throw new RawDevelopmentError('OUTPUT_FORMAT_UNSUPPORTED', '当前设备既不支持 TIFF，也不支持无损 PNG 编码');
      }
      return {
        format: 'PNG',
        mimeType: pngMime,
        warning: '当前设备不支持 TIFF 编码，已明确改为无损 PNG；实际格式会在结果中返回。'
      };
    }
    const pngMime = RawDevelopmentService.findSupportedMime(supported, PNG_MIME_TYPES);
    if (pngMime === undefined) {
      throw new RawDevelopmentError('OUTPUT_FORMAT_UNSUPPORTED', '当前设备的 ImageKit 编码器不支持 PNG');
    }
    return { format: 'PNG', mimeType: pngMime, warning: '' };
  }

  private static readSourceFormats(): string[] {
    try {
      return image.getImageSourceSupportedFormats();
    } catch (_error) {
      return [];
    }
  }

  private static readOutputFormats(): string[] {
    try {
      return image.getImagePackerSupportedFormats();
    } catch (_error) {
      return [];
    }
  }

  private static findSupportedMime(formats: string[], candidates: string[]): string | undefined {
    for (let formatIndex = 0; formatIndex < formats.length; formatIndex += 1) {
      const format = formats[formatIndex].trim().toLowerCase();
      for (let candidateIndex = 0; candidateIndex < candidates.length; candidateIndex += 1) {
        if (format === candidates[candidateIndex]) {
          return formats[formatIndex];
        }
      }
    }
    return undefined;
  }

  private static normalizeAdjustments(adjustments: RawDevelopmentAdjustments): RawDevelopmentAdjustments {
    return {
      exposureEv: RawDevelopmentService.clamp(adjustments.exposureEv, -5, 5),
      temperatureKelvin: RawDevelopmentService.clamp(adjustments.temperatureKelvin, 2000, 50000),
      tint: RawDevelopmentService.clamp(adjustments.tint, -150, 150),
      highlightProtection: RawDevelopmentService.clamp(adjustments.highlightProtection, 0, 1)
    };
  }

  private static validateSource(uri: string): void {
    if (uri.trim() === '') {
      throw new RawDevelopmentError('INVALID_SOURCE', '没有选择 RAW 文件');
    }
  }

  private static openSource(uri: string): RawSourceHandle {
    try {
      const file = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      const source = image.createImageSource(file.fd);
      if (source !== undefined) {
        return { source, file };
      }
      fileIo.closeSync(file);
    } catch (_error) {
    }
    try {
      const source = image.createImageSource(uri);
      if (source !== undefined) {
        return { source };
      }
    } catch (error) {
      throw RawDevelopmentService.normalizeError(error as Error, 'UNSUPPORTED_RAW');
    }
    throw new RawDevelopmentError('UNSUPPORTED_RAW', '当前设备无法打开该 RAW；请保留原文件并转换为 DNG 后重试');
  }

  private static async closeSource(handle: RawSourceHandle): Promise<void> {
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

  private static async releasePixelMap(pixelMap: image.PixelMap): Promise<void> {
    try {
      await pixelMap.release();
    } catch (_error) {
    }
  }

  private static createOutputPath(filesDir: string, requestedBaseName: string, format: RawOutputFormat,
    requestedDirectory?: string): string {
    const directory = requestedDirectory === undefined
      ? `${filesDir}/lumen-raw-developed`
      : requestedDirectory;
    if (requestedDirectory !== undefined && !isManagedRawOutputDirectory(filesDir, requestedDirectory)) {
      throw new RawDevelopmentError('WRITE_FAILED', 'RAW 显影输出目录必须位于应用托管目录内');
    }
    if (!fileIo.accessSync(directory)) {
      fileIo.mkdirSync(directory);
    }
    const withoutExtension = requestedBaseName.replace(/\.[^.]+$/, '');
    const safeBaseName = withoutExtension.replace(/[\\/:*?"<>|]/g, '-').trim().substring(0, 64) || 'Lumen-RAW';
    const extension = format === 'TIFF' ? 'tif' : 'png';
    const timestamp = Date.now();
    let path = `${directory}/${safeBaseName}-${timestamp}.${extension}`;
    let suffix = 1;
    while (fileIo.accessSync(path)) {
      path = `${directory}/${safeBaseName}-${timestamp}-${suffix}.${extension}`;
      suffix += 1;
    }
    return path;
  }

  private static createPreviewOutputPath(cacheDir: string, outputKey: string): string {
    const directory = `${cacheDir}/${RAW_PREVIEW_DIRECTORY_NAME}`;
    if (!isManagedRawOutputDirectory(cacheDir, directory)) {
      throw new RawDevelopmentError('WRITE_FAILED', 'RAW 预览目录必须位于应用缓存目录内');
    }
    if (!fileIo.accessSync(directory)) {
      fileIo.mkdirSync(directory);
    }
    const safeKey = outputKey.replace(/[^a-zA-Z0-9_-]/g, '').substring(0, 80);
    if (safeKey === '') {
      throw new RawDevelopmentError('WRITE_FAILED', 'RAW 预览缓存键无效');
    }
    const timestamp = Date.now();
    let path = `${directory}/raw-preview-${safeKey}-${timestamp}.png`;
    let suffix = 1;
    while (fileIo.accessSync(path) || fileIo.accessSync(`${path}.tmp.png`)) {
      path = `${directory}/raw-preview-${safeKey}-${timestamp}-${suffix}.png`;
      suffix += 1;
    }
    return path;
  }

  private static async verifyPreviewPng(path: string, width: number, height: number): Promise<void> {
    const descriptor = await RawDevelopmentService.inspectEncodedFile(path);
    if (descriptor.format !== 'PNG') {
      throw new RawDevelopmentError('ENCODE_FAILED', 'RAW 调参预览没有写成有效的 PNG 文件');
    }
    const handle = RawDevelopmentService.openSource(path);
    let pixelMap: image.PixelMap | undefined = undefined;
    try {
      pixelMap = await handle.source.createPixelMap({
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: false
      });
      const info = await pixelMap.getImageInfo();
      if (info.size.width !== width || info.size.height !== height) {
        throw new RawDevelopmentError(
          'ENCODE_FAILED',
          `RAW 预览 PNG 验证尺寸为 ${info.size.width} × ${info.size.height}，预期为 ${width} × ${height}`
        );
      }
      const buffer = new ArrayBuffer(width * height * 4);
      await pixelMap.readPixelsToBuffer(buffer);
      const stat = fileIo.statSync(path);
      if (stat.size <= 0) {
        throw new RawDevelopmentError('WRITE_FAILED', 'RAW 调参预览 PNG 文件为空');
      }
    } finally {
      if (pixelMap !== undefined) {
        await RawDevelopmentService.releasePixelMap(pixelMap);
      }
      await RawDevelopmentService.closeSource(handle);
    }
  }

  private static deleteIncompleteOutput(path: string): void {
    try {
      if (fileIo.accessSync(path)) {
        fileIo.unlinkSync(path);
      }
    } catch (_error) {
    }
  }

  private static resolveFileName(uri: string, requestedFileName: string | undefined): string {
    if (requestedFileName !== undefined && requestedFileName.trim() !== '') {
      return requestedFileName.trim();
    }
    let decoded = uri;
    try {
      decoded = decodeURIComponent(uri);
    } catch (_error) {
    }
    const queryIndex = decoded.indexOf('?');
    const clean = queryIndex >= 0 ? decoded.substring(0, queryIndex) : decoded;
    const segments = clean.split('/');
    const fileName = segments[segments.length - 1];
    return fileName === '' ? '未命名-RAW' : fileName;
  }

  private static resolveExtension(fileName: string): string {
    const dot = fileName.lastIndexOf('.');
    return dot < 0 || dot === fileName.length - 1 ? '' : fileName.substring(dot + 1).toLowerCase();
  }

  private static parseOrientation(value: string): number {
    const normalized = value.trim().toLowerCase();
    if (normalized === '2' || normalized.indexOf('top-right') >= 0) {
      return 2;
    }
    if (normalized === '3' || normalized.indexOf('bottom-right') >= 0) {
      return 3;
    }
    if (normalized === '4' || normalized.indexOf('bottom-left') >= 0) {
      return 4;
    }
    if (normalized === '5' || normalized.indexOf('left-top') >= 0) {
      return 5;
    }
    if (normalized === '6' || normalized.indexOf('right-top') >= 0) {
      return 6;
    }
    if (normalized === '7' || normalized.indexOf('right-bottom') >= 0) {
      return 7;
    }
    if (normalized === '8' || normalized.indexOf('left-bottom') >= 0) {
      return 8;
    }
    return 1;
  }

  private static async applyOrientation(pixelMap: image.PixelMap, orientation: number): Promise<void> {
    if (orientation === 2) {
      await pixelMap.flip(true, false);
    } else if (orientation === 3) {
      await pixelMap.rotate(180);
    } else if (orientation === 4) {
      await pixelMap.flip(false, true);
    } else if (orientation === 5) {
      await pixelMap.flip(true, false);
      await pixelMap.rotate(270);
    } else if (orientation === 6) {
      await pixelMap.rotate(90);
    } else if (orientation === 7) {
      await pixelMap.flip(true, false);
      await pixelMap.rotate(90);
    } else if (orientation === 8) {
      await pixelMap.rotate(270);
    }
  }

  private static normalizeError(error: Error, fallbackCode: 'UNSUPPORTED_RAW' | 'DECODE_FAILED' | 'ENCODE_FAILED'):
    RawDevelopmentError {
    const existing = error as RawDevelopmentError;
    if (existing.code !== undefined) {
      return existing;
    }
    const businessError = error as BusinessError;
    const systemCode = businessError.code;
    if (systemCode === 7700103) {
      return new RawDevelopmentError('IMAGE_TOO_LARGE', 'RAW 尺寸超过设备解码器上限', systemCode);
    }
    if (systemCode === 7700102 || systemCode === 7700203) {
      return new RawDevelopmentError(
        'UNSUPPORTED_RAW',
        '当前设备不支持该相机 RAW 的完整解码；请转换为 DNG 后重试',
        systemCode
      );
    }
    if (systemCode === 7700301 || systemCode === 7700101) {
      return new RawDevelopmentError('DECODE_FAILED', 'RAW 解码失败，文件可能损坏或格式不完整', systemCode);
    }
    if (systemCode === 7800301) {
      return new RawDevelopmentError('ENCODE_FAILED', '设备编码器无法写入请求的成片格式', systemCode);
    }
    const message = error.message === '' ? 'RAW 处理失败' : error.message;
    return new RawDevelopmentError(fallbackCode, message, systemCode);
  }

  private static assertNotCancelled(token: RawDevelopmentCancelToken | undefined): void {
    if (token !== undefined && token.cancelled) {
      throw new RawDevelopmentError('CANCELLED', '已取消 RAW 显影');
    }
  }

  private static emitProgress(
    handler: RawDevelopmentProgressHandler | undefined,
    progress: RawDevelopmentProgress
  ): void {
    if (handler === undefined) {
      return;
    }
    try {
      handler(progress);
    } catch (_error) {
    }
  }

  private static async yieldToUi(): Promise<void> {
    return new Promise<void>((resolve: () => void) => {
      setTimeout(resolve, 0);
    });
  }

  private static smoothStep(edge0: number, edge1: number, value: number): number {
    const position = RawDevelopmentService.clamp((value - edge0) / (edge1 - edge0), 0, 1);
    return position * position * (3 - 2 * position);
  }

  private static clamp01(value: number): number {
    return RawDevelopmentService.clamp(value, 0, 1);
  }

  private static clamp(value: number, minimum: number, maximum: number): number {
    if (!Number.isFinite(value)) {
      return minimum;
    }
    return Math.max(minimum, Math.min(maximum, value));
  }

  private static halfToFloat(value: number): number {
    const sign = (value & 0x8000) === 0 ? 1 : -1;
    const exponent = (value >> 10) & 0x1f;
    const fraction = value & 0x03ff;
    if (exponent === 0) {
      return sign * Math.pow(2, -14) * (fraction / 1024);
    }
    if (exponent === 31) {
      return fraction === 0 ? sign * 65504 : 0;
    }
    return sign * Math.pow(2, exponent - 15) * (1 + fraction / 1024);
  }

  private static floatToHalf(value: number): number {
    const signBit = value < 0 ? 0x8000 : 0;
    const absolute = Math.min(65504, Math.abs(Number.isFinite(value) ? value : 0));
    if (absolute === 0) {
      return signBit;
    }
    if (absolute < Math.pow(2, -14)) {
      return signBit | Math.min(0x03ff, Math.round(absolute / Math.pow(2, -24)));
    }
    let exponent = Math.floor(Math.log(absolute) / Math.LN2);
    let fraction = Math.round((absolute / Math.pow(2, exponent) - 1) * 1024);
    if (fraction >= 1024) {
      exponent += 1;
      fraction = 0;
    }
    const biasedExponent = Math.min(30, exponent + 15);
    return signBit | (biasedExponent << 10) | (fraction & 0x03ff);
  }

  private static formatBytes(bytes: number): string {
    if (bytes >= 1024 * 1024 * 1024) {
      return `${(bytes / (1024 * 1024 * 1024)).toFixed(1)} GB`;
    }
    return `${Math.ceil(bytes / (1024 * 1024))} MB`;
  }
}
