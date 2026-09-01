import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import nativeVideo from 'liblumen_video.so';
import { ImageColorProfileService } from '../render/ImageColorProfileService';
import {
  TimelapseFrameSortMode,
  TimelapseVideoBackground,
  TimelapseVideoCapability,
  TimelapseVideoError,
  TimelapseVideoExportRequest,
  TimelapseVideoExportResult,
  TimelapseVideoFrame,
  TimelapseVideoProgress,
  TimelapseVideoProgressHandler,
  TimelapseVideoSize
} from '../../models/TimelapseVideoContracts';
import {
  FrameMathInput,
  FrameMathSize,
  resolveEvenVideoSize,
  sortTimelapseFrames
} from './TimelapseFrameMath';

// 统一暴露“编码 + 交付”的视频能力；同时让交付实现进入 ArkTS 构建图。
export { TimelapseVideoDeliveryService } from './TimelapseVideoDeliveryService';
export {
  TimelapseVideoDeliveryAction,
  TimelapseVideoDeliveryCleanupStatus,
  TimelapseVideoDeliveryError,
  TimelapseVideoDeliveryErrorCode,
  TimelapseVideoDeliveryResult,
  TimelapseVideoDeliveryStatus
} from '../../models/TimelapseVideoDeliveryContracts';
// PNG 序列与 MP4 共用延时导出的公开入口，并确保序列交付实现进入 ArkTS 构建图。
export { TimelapseSequenceDeliveryService } from './TimelapseSequenceDeliveryService';
export {
  TimelapseSequenceDeliveryCleanupStatus,
  TimelapseSequenceDeliveryError,
  TimelapseSequenceDeliveryErrorCode,
  TimelapseSequenceDeliveryExtraTargetResult,
  TimelapseSequenceDeliveryItemResult,
  TimelapseSequenceDeliveryItemStatus,
  TimelapseSequenceDeliveryResult,
  TimelapseSequenceDeliveryStatus
} from '../../models/TimelapseSequenceDeliveryContracts';

const OUTPUT_DIRECTORY_NAME: string = 'lumen-timelapse-videos';
const MAXIMUM_FRAME_COUNT: number = 20_000;
const MAXIMUM_EDGE_LENGTH: number = 8192;
const MAXIMUM_PIXELS_PER_FRAME: number = 32_000_000;

interface FrameDescriptor {
  frame: TimelapseVideoFrame;
  displayName: string;
  rawWidth: number;
  rawHeight: number;
  width: number;
  height: number;
  orientation: number;
}

interface ImageSourceHandle {
  source: image.ImageSource;
  file: fileIo.File;
}

interface NativeFinishResult {
  sampleCount: number;
  fileSize: number;
}

/**
 * PNG/JPEG 等静态帧到真实 MP4(H.264) 的本地导出管线。
 *
 * ImageKit 负责逐帧验证、缩放、方向标准化和 RGBA_8888 解码；Native AVCodecKit
 * 将 RGBA 合成背景色后转换为 BT.709 limited-range NV12，提交 H.264 编码器并通过
 * OH_AVMuxer 写入 MPEG-4。失败或取消时不会留下可被误认为成片的伪 MP4。
 */
export class TimelapseVideoExportService {
  static getCapability(): TimelapseVideoCapability {
    return {
      pngAndJpegFrameInput: true,
      h264Avc: true,
      mp4Muxer: true,
      nativeNv12BufferInput: true,
      bt709LimitedRange: true,
      pureArktsRawFrameEncoder: false,
      pureArktsUnavailableReason: 'API 24 的 ArkTS media 声明只有 AVRecorder Surface 输入，没有原始帧 VideoEncoder/AVMuxer 接口',
      maximumFrameCount: MAXIMUM_FRAME_COUNT,
      maximumEdgeLength: MAXIMUM_EDGE_LENGTH,
      maximumPixelsPerFrame: MAXIMUM_PIXELS_PER_FRAME,
      notes: [
        'H.264 与 MP4 由系统 Native AVCodecKit/AVMuxer 真实生成，不会把帧清单或图片改扩展名伪装为视频。',
        '编码前会查询当前设备的 H.264 尺寸、帧率、码率和 NV12 输入能力，不虚构跨设备能力。',
        'MP4 不携带透明通道，透明像素会合成到用户指定背景色。'
      ]
    };
  }

  static async export(
    context: common.Context,
    request: TimelapseVideoExportRequest,
    onProgress?: TimelapseVideoProgressHandler
  ): Promise<TimelapseVideoExportResult> {
    TimelapseVideoExportService.validateRequest(request);
    const sortedFrames = TimelapseVideoExportService.sortFrames(request.frames, request.sortMode);
    const descriptors: FrameDescriptor[] = [];
    const warnings: string[] = [];
    let outputPath = '';
    let nativeSessionId = 0;
    try {
      TimelapseVideoExportService.emit(onProgress, {
        stage: '校验素材', completed: 0, total: sortedFrames.length, message: '正在读取帧尺寸与方向信息'
      });
      for (let index = 0; index < sortedFrames.length; index += 1) {
        TimelapseVideoExportService.assertNotCancelled(request);
        descriptors.push(await TimelapseVideoExportService.inspectFrame(sortedFrames[index]));
        TimelapseVideoExportService.emit(onProgress, {
          stage: '校验素材', completed: index + 1, total: sortedFrames.length,
          message: `已校验 ${index + 1}/${sortedFrames.length} 帧`
        });
      }
      TimelapseVideoExportService.assertUniformDimensions(descriptors);
      const outputSize = TimelapseVideoExportService.resolveOutputSize(descriptors[0], request.outputSize);
      TimelapseVideoExportService.assertAspectRatio(descriptors[0], outputSize);
      if (request.outputSize === undefined &&
        (outputSize.width !== descriptors[0].width || outputSize.height !== descriptors[0].height)) {
        warnings.push('源帧存在奇数边长，H.264/NV12 成片已向下取整到最近的偶数尺寸。');
      }
      outputPath = TimelapseVideoExportService.createOutputPath(
        context.filesDir, request.outputBaseName, request.outputDirectory
      );
      const background = TimelapseVideoExportService.normalizeBackground(request.background);

      try {
        nativeSessionId = nativeVideo.createEncoder(
          outputPath, outputSize.width, outputSize.height, request.frameRate, request.bitrate
        );
      } catch (error) {
        throw new TimelapseVideoError(
          'NATIVE_ENCODER_UNAVAILABLE', TimelapseVideoExportService.errorMessage(error as Error), true
        );
      }

      for (let index = 0; index < descriptors.length; index += 1) {
        TimelapseVideoExportService.assertNotCancelled(request);
        TimelapseVideoExportService.emit(onProgress, {
          stage: '解码帧', completed: index, total: descriptors.length,
          message: `正在解码 ${descriptors[index].displayName}`
        });
        const rgba = await TimelapseVideoExportService.decodeFrame(descriptors[index], outputSize);
        TimelapseVideoExportService.assertNotCancelled(request);
        const ptsUs = Math.round(index * 1_000_000 / request.frameRate);
        try {
          await nativeVideo.pushRgbaFrame(
            nativeSessionId,
            rgba.buffer,
            ptsUs,
            background.red,
            background.green,
            background.blue,
            0
          );
        } catch (error) {
          throw new TimelapseVideoError(
            'H264_ENCODE_FAILED', TimelapseVideoExportService.errorMessage(error as Error), true
          );
        }
        TimelapseVideoExportService.emit(onProgress, {
          stage: '编码帧', completed: index + 1, total: descriptors.length,
          message: `已提交 ${index + 1}/${descriptors.length} 帧到 H.264 编码器`
        });
      }

      TimelapseVideoExportService.assertNotCancelled(request);
      TimelapseVideoExportService.emit(onProgress, {
        stage: '封装 MP4', completed: 0, total: 1, message: '正在刷新 H.264 编码器并写入 MP4 索引'
      });
      const eosPtsUs = Math.round(descriptors.length * 1_000_000 / request.frameRate);
      let nativeResult: NativeFinishResult;
      try {
        nativeResult = await TimelapseVideoExportService.finishWithCancellation(
          nativeSessionId, eosPtsUs, request
        );
        nativeSessionId = 0;
      } catch (error) {
        try {
          await nativeVideo.cancelEncoder(nativeSessionId);
        } catch (_cancelError) {
        }
        nativeSessionId = 0;
        if (request.cancelToken !== undefined && request.cancelToken.cancelled) {
          throw new TimelapseVideoError('CANCELLED', '已取消延时视频导出', true);
        }
        throw new TimelapseVideoError(
          'MP4_MUX_FAILED', TimelapseVideoExportService.errorMessage(error as Error), true
        );
      }
      TimelapseVideoExportService.emit(onProgress, {
        stage: '封装 MP4', completed: 1, total: 1, message: 'MP4 视频轨道与索引已写入'
      });

      TimelapseVideoExportService.emit(onProgress, {
        stage: '验证成片', completed: 0, total: 1, message: '正在验证文件大小与 MPEG-4 文件头'
      });
      const bytesWritten = TimelapseVideoExportService.validateMp4(outputPath, nativeResult);
      TimelapseVideoExportService.emit(onProgress, {
        stage: '验证成片', completed: 1, total: 1, message: '真实 MP4 成片已通过文件验证'
      });
      TimelapseVideoExportService.assertNotCancelled(request);
      return {
        outputPath,
        mimeType: 'video/mp4',
        container: 'MPEG-4',
        videoCodec: 'H.264/AVC',
        width: outputSize.width,
        height: outputSize.height,
        frameRate: request.frameRate,
        bitrate: request.bitrate,
        frameCount: descriptors.length,
        encodedSampleCount: nativeResult.sampleCount,
        durationMs: Math.round(descriptors.length * 1000 / request.frameRate),
        bytesWritten,
        sortedFrameUris: descriptors.map((descriptor: FrameDescriptor): string => descriptor.frame.uri),
        warnings
      };
    } catch (error) {
      if (nativeSessionId > 0) {
        try {
          await nativeVideo.cancelEncoder(nativeSessionId);
        } catch (_cancelError) {
        }
      }
      TimelapseVideoExportService.deleteIncompleteOutput(outputPath);
      throw TimelapseVideoExportService.normalizeError(error as Error);
    }
  }

  private static validateRequest(request: TimelapseVideoExportRequest): void {
    if (request.frames.length < 2 || request.frames.length > MAXIMUM_FRAME_COUNT) {
      throw new TimelapseVideoError(
        'INVALID_REQUEST', `延时视频需要 2 到 ${MAXIMUM_FRAME_COUNT} 张帧图片`, false
      );
    }
    if (!Number.isInteger(request.frameRate) || request.frameRate < 1 || request.frameRate > 120) {
      throw new TimelapseVideoError('INVALID_REQUEST', '帧率必须是 1 到 120 的整数', false);
    }
    if (!Number.isInteger(request.bitrate) || request.bitrate < 100_000 || request.bitrate > 200_000_000) {
      throw new TimelapseVideoError('INVALID_REQUEST', '码率必须在 100 Kbps 到 200 Mbps 之间', false);
    }
  }

  private static sortFrames(
    frames: TimelapseVideoFrame[], mode?: TimelapseFrameSortMode
  ): TimelapseVideoFrame[] {
    const mathFrames: FrameMathInput[] = [];
    for (let index = 0; index < frames.length; index += 1) {
      mathFrames.push({
        uri: frames[index].uri,
        displayName: TimelapseVideoExportService.frameName(frames[index]),
        sequence: frames[index].sequence,
        capturedAtMs: frames[index].capturedAtMs,
        originalIndex: index
      });
    }
    try {
      const sorted = sortTimelapseFrames(mathFrames, mode === undefined ? 'AUTO' : mode);
      const result: TimelapseVideoFrame[] = [];
      for (let index = 0; index < sorted.length; index += 1) {
        result.push(frames[sorted[index].originalIndex]);
      }
      return result;
    } catch (error) {
      throw new TimelapseVideoError(
        'FRAME_ORDER_INVALID', `无法确定帧顺序：${TimelapseVideoExportService.errorMessage(error as Error)}`, false
      );
    }
  }

  private static async inspectFrame(frame: TimelapseVideoFrame): Promise<FrameDescriptor> {
    const displayName = TimelapseVideoExportService.frameName(frame);
    if (frame.uri.trim() === '' || !fileIo.accessSync(frame.uri)) {
      throw new TimelapseVideoError('FRAME_MISSING', `${displayName} 不存在`, true);
    }
    const handle = TimelapseVideoExportService.openSource(frame.uri, displayName);
    try {
      const info = await handle.source.getImageInfo(0);
      const orientation = TimelapseVideoExportService.parseOrientation(
        await TimelapseVideoExportService.readOrientation(handle.source)
      );
      const swapsAxes = orientation >= 5 && orientation <= 8;
      return {
        frame,
        displayName,
        rawWidth: info.size.width,
        rawHeight: info.size.height,
        width: swapsAxes ? info.size.height : info.size.width,
        height: swapsAxes ? info.size.width : info.size.height,
        orientation
      };
    } catch (error) {
      if ((error as TimelapseVideoError).name === 'TimelapseVideoError') {
        throw error as TimelapseVideoError;
      }
      throw new TimelapseVideoError(
        'FRAME_INFO_FAILED', `无法读取 ${displayName}：${TimelapseVideoExportService.errorMessage(error as Error)}`, true
      );
    } finally {
      await TimelapseVideoExportService.closeSource(handle);
    }
  }

  private static assertUniformDimensions(descriptors: FrameDescriptor[]): void {
    const width = descriptors[0].width;
    const height = descriptors[0].height;
    for (let index = 1; index < descriptors.length; index += 1) {
      if (descriptors[index].width !== width || descriptors[index].height !== height) {
        throw new TimelapseVideoError(
          'FRAME_DIMENSION_MISMATCH',
          `${descriptors[index].displayName} 的方向标准化尺寸为 ${descriptors[index].width} × ${descriptors[index].height}，` +
          `与首帧 ${width} × ${height} 不一致`,
          true
        );
      }
    }
  }

  private static resolveOutputSize(
    descriptor: FrameDescriptor, requested?: TimelapseVideoSize
  ): TimelapseVideoSize {
    const source: FrameMathSize = { width: descriptor.width, height: descriptor.height };
    const desired: FrameMathSize | undefined = requested === undefined ? undefined : {
      width: requested.width, height: requested.height
    };
    try {
      return resolveEvenVideoSize(source, desired);
    } catch (error) {
      throw new TimelapseVideoError(
        'VIDEO_SIZE_UNSUPPORTED', TimelapseVideoExportService.errorMessage(error as Error), false
      );
    }
  }

  private static assertAspectRatio(descriptor: FrameDescriptor, outputSize: TimelapseVideoSize): void {
    const sourceRatio = descriptor.width / descriptor.height;
    const outputRatio = outputSize.width / outputSize.height;
    if (Math.abs(sourceRatio - outputRatio) / sourceRatio > 0.01) {
      throw new TimelapseVideoError(
        'VIDEO_SIZE_UNSUPPORTED', '输出尺寸必须保持源帧宽高比，当前管线不会静默拉伸画面', false
      );
    }
  }

  private static async decodeFrame(
    descriptor: FrameDescriptor, outputSize: TimelapseVideoSize
  ): Promise<Uint8Array> {
    const handle = TimelapseVideoExportService.openSource(descriptor.frame.uri, descriptor.displayName);
    let pixelMap: image.PixelMap | undefined = undefined;
    try {
      const swapsAxes = descriptor.orientation >= 5 && descriptor.orientation <= 8;
      pixelMap = await handle.source.createPixelMap({
        desiredSize: {
          width: swapsAxes ? outputSize.height : outputSize.width,
          height: swapsAxes ? outputSize.width : outputSize.height
        },
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
        desiredColorSpace: ImageColorProfileService.workingSrgb(),
        editable: true
      });
      ImageColorProfileService.assertPixelMapProfile(pixelMap, 'sRGB');
      await TimelapseVideoExportService.applyOrientation(pixelMap, descriptor.orientation);
      const info = await pixelMap.getImageInfo();
      if (info.pixelFormat !== image.PixelMapFormat.RGBA_8888 ||
        info.size.width !== outputSize.width || info.size.height !== outputSize.height) {
        throw new Error('设备解码器没有返回请求的 RGBA_8888 偶数尺寸帧');
      }
      const buffer = new ArrayBuffer(outputSize.width * outputSize.height * 4);
      await pixelMap.readPixelsToBuffer(buffer);
      return new Uint8Array(buffer);
    } catch (error) {
      throw new TimelapseVideoError(
        'FRAME_DECODE_FAILED',
        `${descriptor.displayName} 解码失败：${TimelapseVideoExportService.errorMessage(error as Error)}`,
        true
      );
    } finally {
      if (pixelMap !== undefined) {
        try {
          await pixelMap.release();
        } catch (_error) {
        }
      }
      await TimelapseVideoExportService.closeSource(handle);
    }
  }

  private static normalizeBackground(background?: TimelapseVideoBackground): TimelapseVideoBackground {
    if (background === undefined) {
      return { red: 0, green: 0, blue: 0 };
    }
    const values: number[] = [background.red, background.green, background.blue];
    for (let index = 0; index < values.length; index += 1) {
      if (!Number.isInteger(values[index]) || values[index] < 0 || values[index] > 255) {
        throw new TimelapseVideoError('INVALID_REQUEST', '视频背景色通道必须是 0 到 255 的整数', false);
      }
    }
    return { red: background.red, green: background.green, blue: background.blue };
  }

  private static createOutputPath(
    filesDir: string, requestedName?: string, requestedDirectory?: string
  ): string {
    const directory = requestedDirectory === undefined || requestedDirectory.trim() === ''
      ? `${filesDir}/${OUTPUT_DIRECTORY_NAME}` : requestedDirectory.trim();
    if ((directory !== filesDir && directory.indexOf(`${filesDir}/`) !== 0) ||
      directory.indexOf('/../') >= 0 || directory.endsWith('/..')) {
      throw new TimelapseVideoError(
        'INVALID_REQUEST', '视频输出目录必须位于当前应用的私有文件目录内', false
      );
    }
    if (!fileIo.accessSync(directory)) {
      fileIo.mkdirSync(directory, true);
    }
    const source = requestedName === undefined ? '延时视频' : requestedName.trim();
    let safeName = '';
    for (let index = 0; index < source.length && safeName.length < 80; index += 1) {
      const character = source.charAt(index);
      safeName += character === '/' || character === '\\' || character === ':' ? '_' : character;
    }
    if (safeName === '') {
      safeName = '延时视频';
    }
    return `${directory}/${safeName}-${Date.now()}.mp4`;
  }

  private static validateMp4(path: string, nativeResult: NativeFinishResult): number {
    if (!fileIo.accessSync(path)) {
      throw new TimelapseVideoError('OUTPUT_INVALID', 'MP4 输出文件不存在', false);
    }
    const stat = fileIo.statSync(path);
    if (stat.size < 32 || nativeResult.fileSize !== stat.size || nativeResult.sampleCount <= 0) {
      throw new TimelapseVideoError('OUTPUT_INVALID', 'MP4 输出为空或编码样本计数无效', false);
    }
    let opened: fileIo.File | undefined = undefined;
    try {
      opened = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      const header = new ArrayBuffer(12);
      const bytesRead = fileIo.readSync(opened.fd, header);
      const bytes = new Uint8Array(header);
      if (bytesRead < 12 || bytes[4] !== 0x66 || bytes[5] !== 0x74 || bytes[6] !== 0x79 || bytes[7] !== 0x70) {
        throw new TimelapseVideoError('OUTPUT_INVALID', '输出文件缺少标准 MPEG-4 ftyp 文件头', false);
      }
      return stat.size;
    } finally {
      if (opened !== undefined) {
        fileIo.closeSync(opened);
      }
    }
  }

  private static frameName(frame: TimelapseVideoFrame): string {
    if (frame.displayName !== undefined && frame.displayName.trim() !== '') {
      return frame.displayName.trim();
    }
    const normalized = frame.uri.replace(/\\/g, '/');
    const slash = normalized.lastIndexOf('/');
    return slash >= 0 ? normalized.substring(slash + 1) : normalized;
  }

  private static openSource(uri: string, displayName: string): ImageSourceHandle {
    let opened: fileIo.File | undefined = undefined;
    try {
      opened = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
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
      throw new TimelapseVideoError(
        'FRAME_INFO_FAILED', `无法打开 ${displayName}：${TimelapseVideoExportService.errorMessage(error as Error)}`, true
      );
    }
  }

  private static async closeSource(handle: ImageSourceHandle): Promise<void> {
    try {
      await handle.source.release();
    } catch (_error) {
    }
    try {
      fileIo.closeSync(handle.file);
    } catch (_error) {
    }
  }

  private static async readOrientation(source: image.ImageSource): Promise<string> {
    try {
      return await source.getImageProperty(image.PropertyKey.ORIENTATION, { defaultValue: '1' });
    } catch (_error) {
      return '1';
    }
  }

  private static parseOrientation(value: string): number {
    const normalized = value.trim().toLowerCase();
    const numeric = Number(normalized);
    if (Number.isInteger(numeric) && numeric >= 1 && numeric <= 8) {
      return numeric;
    }
    if (normalized.indexOf('top-right') >= 0) return 2;
    if (normalized.indexOf('bottom-right') >= 0) return 3;
    if (normalized.indexOf('bottom-left') >= 0) return 4;
    if (normalized.indexOf('left-top') >= 0) return 5;
    if (normalized.indexOf('right-top') >= 0) return 6;
    if (normalized.indexOf('right-bottom') >= 0) return 7;
    if (normalized.indexOf('left-bottom') >= 0) return 8;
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

  private static assertNotCancelled(request: TimelapseVideoExportRequest): void {
    if (request.cancelToken !== undefined && request.cancelToken.cancelled) {
      throw new TimelapseVideoError('CANCELLED', '已取消延时视频导出', true);
    }
  }

  private static async finishWithCancellation(
    nativeSessionId: number,
    eosPtsUs: number,
    request: TimelapseVideoExportRequest
  ): Promise<NativeFinishResult> {
    let cancelRequested = false;
    const timer = setInterval(() => {
      if (!cancelRequested && request.cancelToken !== undefined && request.cancelToken.cancelled) {
        cancelRequested = true;
        nativeVideo.cancelEncoder(nativeSessionId).catch((_error: Error): void => {
        });
      }
    }, 100);
    try {
      return await nativeVideo.finishEncoder(nativeSessionId, eosPtsUs) as NativeFinishResult;
    } finally {
      clearInterval(timer);
    }
  }

  private static deleteIncompleteOutput(path: string): void {
    if (path !== '' && fileIo.accessSync(path)) {
      try {
        fileIo.unlinkSync(path);
      } catch (_error) {
      }
    }
  }

  private static emit(handler: TimelapseVideoProgressHandler | undefined, progress: TimelapseVideoProgress): void {
    if (handler !== undefined) {
      handler(progress);
    }
  }

  private static normalizeError(error: Error): TimelapseVideoError {
    const existing = error as TimelapseVideoError;
    if (existing.name === 'TimelapseVideoError') {
      return existing;
    }
    return new TimelapseVideoError(
      'H264_ENCODE_FAILED', TimelapseVideoExportService.errorMessage(error), true
    );
  }

  private static errorMessage(error: Error): string {
    return error.message === '' ? '未知视频处理错误' : error.message;
  }
}
