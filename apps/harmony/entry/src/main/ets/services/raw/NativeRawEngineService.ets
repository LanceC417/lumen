import { fileIo } from '@kit.CoreFileKit';
import lumenNativeRaw, {
  NativeRawDecodeOptions,
  NativeRawDecodeResult
} from 'liblumen_raw.so';
import { isManagedRawOutputDirectory } from './RawManagedOutputMath';

const NATIVE_RAW_DIRECTORY_NAME: string = 'lumen-native-raw';

/**
 * LibRaw 的强类型 ArkTS 边界。
 *
 * Native 端只接受应用可直接访问的本地路径；系统选择器返回的 URI 必须先由导入服务
 * 持久化进应用目录。这里不回退到 ImageKit，避免把已处理 RGB 静默冒充传感器 RAW。
 */
export class NativeRawEngineService {
  static async decodeToLinearTiff(sourceUri: string, outputPath: string,
    halfSize: boolean): Promise<NativeRawDecodeResult> {
    const sourcePath = NativeRawEngineService.resolveLocalPath(sourceUri);
    const options: NativeRawDecodeOptions = {
      halfSize,
      exposureEv: 0,
      highlightMode: 5
    };
    try {
      return await lumenNativeRaw.decodeToLinearTiff(sourcePath, outputPath, options);
    } catch {
      throw new Error('Native RAW 显影失败，请确认相机格式受支持且文件没有损坏');
    }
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
      const safeKey = key.replace(/[^a-zA-Z0-9_-]/g, '').substring(0, 64) || 'raw';
      const timestamp = Date.now();
      let outputPath = `${directory}/${safeKey}-${timestamp}.tif`;
      let suffix = 1;
      while (fileIo.accessSync(outputPath)) {
        outputPath = `${directory}/${safeKey}-${timestamp}-${suffix}.tif`;
        suffix += 1;
      }
      return outputPath;
    } catch {
      throw new Error('无法创建 Native RAW 临时输出文件');
    }
  }

  static deleteTemporaryOutput(path: string): void {
    if (path === '') {
      return;
    }
    try {
      if (fileIo.accessSync(path)) {
        fileIo.unlinkSync(path);
      }
    } catch (_error) {
      // 清理失败不能覆盖显影主错误，应用下次启动会统一清理过期缓存。
    }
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
