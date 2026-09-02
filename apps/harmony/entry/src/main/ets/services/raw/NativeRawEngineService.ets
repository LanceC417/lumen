import { fileIo, statfs } from '@kit.CoreFileKit';
import lumenNativeRaw, {
  NativeRawDecodeOptions,
  NativeRawDecodeResult
} from 'liblumen_raw.so';
import { isManagedRawOutputDirectory } from './RawManagedOutputMath';
import { RawDevelopmentCancelToken, RawDevelopmentError } from './RawDevelopmentContracts';
import {
  hasNativeRawWriteBudget,
  isManagedNativeRawCacheName,
  NATIVE_RAW_MAXIMUM_EXPECTED_OUTPUT_BYTES,
  NATIVE_RAW_MAXIMUM_CONCURRENT_OUTPUTS
} from './NativeRawCacheMath';
import { LIBRAW_REC2020_LINEAR_PROFILE_ID } from '../render/WorkingRasterColorContracts';

const NATIVE_RAW_DIRECTORY_NAME: string = 'lumen-native-raw';

interface NativeRawThrownError extends Error {
  code?: string;
}

/**
 * LibRaw 的强类型 ArkTS 边界。
 *
 * Native 端只接受应用可直接访问的本地路径；系统选择器返回的 URI 必须先由导入服务
 * 持久化进应用目录。这里不回退到 ImageKit，避免把已处理 RGB 静默冒充传感器 RAW。
 */
export class NativeRawEngineService {
  private static nextRequestId: number = 1;
  private static activeOutputPaths: string[] = [];

  static async decodeToLinearTiff(sourceUri: string, outputPath: string,
    halfSize: boolean, cancelToken?: RawDevelopmentCancelToken): Promise<NativeRawDecodeResult> {
    const sourcePath = NativeRawEngineService.resolveLocalPath(sourceUri);
    if (cancelToken !== undefined && cancelToken.cancelled) {
      throw new RawDevelopmentError('CANCELLED', '已取消 RAW 显影');
    }
    const requestId = NativeRawEngineService.allocateRequestId();
    const options: NativeRawDecodeOptions = {
      halfSize,
      exposureEv: 0,
      highlightMode: 5,
      requestId
    };
    let cancellationTimer: number = -1;
    try {
      if (cancelToken !== undefined) {
        cancellationTimer = setInterval((): void => {
          if (cancelToken.cancelled) lumenNativeRaw.cancelDecode(requestId);
        }, 25);
      }
      const result = await lumenNativeRaw.decodeToLinearTiff(sourcePath, outputPath, options);
      if (cancelToken !== undefined && cancelToken.cancelled) {
        throw new RawDevelopmentError('CANCELLED', '已取消 RAW 显影');
      }
      NativeRawEngineService.assertLinearRec2020Contract(result);
      return result;
    } catch (error) {
      throw NativeRawEngineService.normalizeNativeError(error as Error);
    } finally {
      if (cancellationTimer >= 0) clearInterval(cancellationTimer);
    }
  }

  private static assertLinearRec2020Contract(result: NativeRawDecodeResult): void {
    if (result.outputBits !== 16 || result.outputColor !== 8 || result.outputPrimaries !== 'REC2020_D65' ||
      result.outputTransfer !== 'SCENE_LINEAR' || result.outputProfileId !== LIBRAW_REC2020_LINEAR_PROFILE_ID) {
      throw new RawDevelopmentError(
        'DECODE_FAILED',
        `Native RAW 输出合同不一致：${result.outputBits}bit / output_color=${result.outputColor} / ` +
        `${result.outputPrimaries} / ${result.outputTransfer} / ${result.outputProfileId}`
      );
    }
  }

  private static allocateRequestId(): number {
    const value = NativeRawEngineService.nextRequestId;
    NativeRawEngineService.nextRequestId += 1;
    if (NativeRawEngineService.nextRequestId > 2_000_000_000) {
      NativeRawEngineService.nextRequestId = 1;
    }
    return value;
  }

  private static normalizeNativeError(error: Error): RawDevelopmentError {
    if (error instanceof RawDevelopmentError) return error;
    const code = (error as NativeRawThrownError).code ?? '';
    const detail = error.message.trim();
    if (code === 'RAW_CANCELLED') return new RawDevelopmentError('CANCELLED', '已取消 RAW 显影');
    if (code === 'RAW_UNSUPPORTED') {
      return new RawDevelopmentError('UNSUPPORTED_RAW',
        detail === '' ? '当前相机 RAW 尚未进入支持范围' : detail);
    }
    if (code === 'RAW_RESOURCE_LIMIT') {
      return new RawDevelopmentError('IMAGE_TOO_LARGE',
        detail === '' ? 'RAW 超过当前设备的安全内存预算' : detail);
    }
    if (code === 'INVALID_SOURCE') {
      return new RawDevelopmentError('INVALID_SOURCE', detail === '' ? 'RAW 源文件无效' : detail);
    }
    if (code === 'RAW_WRITE_FAILED') {
      return new RawDevelopmentError('WRITE_FAILED', detail === '' ? 'RAW 基础文件写入失败' : detail);
    }
    if (code === 'RAW_CORRUPT') {
      return new RawDevelopmentError('CORRUPT_RAW',
        detail === '' ? 'RAW 文件损坏或结构不完整' : detail);
    }
    if (code === 'RAW_PRECISION_UNKNOWN') {
      return new RawDevelopmentError('PRECISION_UNKNOWN',
        detail === '' ? '无法确认 RAW 传感器有效位深，已停止显影' : detail);
    }
    return new RawDevelopmentError('DECODE_FAILED',
      detail === '' ? 'Native RAW 显影失败，文件可能损坏或格式不完整' : detail);
  }

  static createTemporaryOutputPath(cacheDir: string, key: string): string {
    const directory = `${cacheDir}/${NATIVE_RAW_DIRECTORY_NAME}`;
    if (!isManagedRawOutputDirectory(cacheDir, directory)) {
      throw new Error('Native RAW 缓存目录必须位于应用缓存目录内');
    }
    try {
      if (!fileIo.accessSync(directory)) {
        fileIo.mkdirSync(directory);
      }
      NativeRawEngineService.cleanupAbandonedOutputsInDirectory(directory);
      if (NativeRawEngineService.activeOutputPaths.length >= NATIVE_RAW_MAXIMUM_CONCURRENT_OUTPUTS) {
        throw new RawDevelopmentError('IMAGE_TOO_LARGE', '同时进行的 RAW 显影任务过多，请等待当前任务完成');
      }
      const freeBytes = statfs.getFreeSizeSync(cacheDir);
      const totalBytes = statfs.getTotalSizeSync(cacheDir);
      const reservedBytes = NativeRawEngineService.activeOutputPaths.length * NATIVE_RAW_MAXIMUM_EXPECTED_OUTPUT_BYTES;
      if (!hasNativeRawWriteBudget(freeBytes - reservedBytes, totalBytes)) {
        throw new RawDevelopmentError(
          'IMAGE_TOO_LARGE',
          '剩余存储空间不足以安全生成 Native RAW 中间文件，请清理空间后重试'
        );
      }
      const safeKey = key.replace(/[^a-zA-Z0-9_-]/g, '').substring(0, 64) || 'raw';
      const timestamp = Date.now();
      let outputPath = `${directory}/${safeKey}-${timestamp}.tif`;
      let suffix = 1;
      // 异步 native 写入前文件尚不存在，但已预约的同毫秒路径同样不能重用。
      while (fileIo.accessSync(outputPath) || NativeRawEngineService.activeOutputPaths.indexOf(outputPath) >= 0) {
        outputPath = `${directory}/${safeKey}-${timestamp}-${suffix}.tif`;
        suffix += 1;
      }
      NativeRawEngineService.activeOutputPaths.push(outputPath);
      return outputPath;
    } catch (error) {
      if (error instanceof RawDevelopmentError) throw error;
      throw new Error('无法创建 Native RAW 临时输出文件');
    }
  }

  /** 应用启动时清理上次异常退出留下的 Native TIFF；只处理受管目录和已知后缀。 */
  static cleanupAbandonedOutputs(cacheDir: string): number {
    const directory = `${cacheDir}/${NATIVE_RAW_DIRECTORY_NAME}`;
    if (!isManagedRawOutputDirectory(cacheDir, directory) || !fileIo.accessSync(directory)) return 0;
    return NativeRawEngineService.cleanupAbandonedOutputsInDirectory(directory);
  }

  static deleteTemporaryOutput(path: string): void {
    if (path === '' || NativeRawEngineService.activeOutputPaths.indexOf(path) < 0) {
      return;
    }
    try {
      if (fileIo.accessSync(path)) {
        fileIo.unlinkSync(path);
      }
    } catch (_error) {
      // 清理失败不能覆盖显影主错误；启动与下一次任务会再次清理未被占用的受管文件。
    } finally {
      const activeIndex = NativeRawEngineService.activeOutputPaths.indexOf(path);
      if (activeIndex >= 0) NativeRawEngineService.activeOutputPaths.splice(activeIndex, 1);
    }
  }

  private static cleanupAbandonedOutputsInDirectory(directory: string): number {
    let removed = 0;
    const names = fileIo.listFileSync(directory);
    for (let index = 0; index < names.length; index += 1) {
      if (!isManagedNativeRawCacheName(names[index])) continue;
      const path = `${directory}/${names[index]}`;
      if (NativeRawEngineService.activeOutputPaths.indexOf(path) >= 0) continue;
      try {
        if (fileIo.accessSync(path)) {
          fileIo.unlinkSync(path);
          removed += 1;
        }
      } catch (_error) {
      }
    }
    return removed;
  }

  private static resolveLocalPath(uri: string): string {
    let candidate = uri.trim();
    if (candidate.startsWith('file://')) {
      try {
        candidate = decodeURIComponent(candidate.substring('file://'.length));
      } catch (_error) {
        throw new Error('RAW 本地文件 URI 编码无效');
      }
    }
    if (candidate === '') {
      throw new Error('RAW 尚未持久化到应用可访问的本地路径');
    }
    try {
      if (!fileIo.accessSync(candidate)) {
        throw new Error('RAW 尚未持久化到应用可访问的本地路径');
      }
      return candidate;
    } catch {
      throw new Error('RAW 尚未持久化到应用可访问的本地路径');
    }
  }
}
