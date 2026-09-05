import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import {
  decodeF16TileCacheEntry,
  encodeF16TileCacheEntry,
  f16TileCacheFileStem
} from './F16TileCacheFormatMath';

const CACHE_DIRECTORY_NAME: string = 'lumen-f16-tile-cache';
const CACHE_FILE_SUFFIX: string = '.tile';
const MAXIMUM_CACHE_BYTES: number = 256 * 1024 * 1024;
const MAXIMUM_CACHE_ENTRIES: number = 2048;

export interface F16TileCacheCancelSignal {
  cancelled: boolean;
}

export type F16TileCacheReadStatus = 'HIT' | 'MISS' | 'CORRUPT' | 'IO_ERROR';

export interface F16TileCacheReadResult {
  status: F16TileCacheReadStatus;
  pixels?: Uint16Array;
}

export interface F16TileCacheCleanupResult {
  removedTemporaryFiles: number;
  removedEntries: number;
  retainedEntries: number;
  retainedBytes: number;
}

interface CacheFileInfo {
  name: string;
  size: number;
}

/** M3B-B3 的持久 tile 缓存：单文件自校验、临时文件 fsync 后原子发布、明确容量上限。 */
export class F16TileCacheService {
  static read(context: common.Context, identity: string,
    width: number, height: number): F16TileCacheReadResult {
    let buffer: ArrayBuffer;
    // 缓存是可选加速。身份不可缓存（例如超长）时按未命中处理并重算，
    // 绝不能让文件名校验穿透成渲染失败。
    let path: string;
    try {
      path = F16TileCacheService.entryPath(context, identity);
    } catch (_identityError) {
      return { status: 'MISS' };
    }
    let file: fileIo.File | undefined = undefined;
    try {
      if (!fileIo.accessSync(path)) return { status: 'MISS' };
      const size = fileIo.statSync(path).size;
      if (!Number.isSafeInteger(size) || size <= 0 || size > 3 * 1024 * 1024) {
        F16TileCacheService.removeOwnedFile(path);
        return { status: 'CORRUPT' };
      }
      buffer = new ArrayBuffer(size);
      file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      const read = fileIo.readSync(file.fd, buffer, { offset: 0, length: size });
      if (read !== size) throw new Error('F16 tile 缓存未完整读取');
      fileIo.closeSync(file);
      file = undefined;
    } catch (_error) {
      if (file !== undefined) {
        try { fileIo.closeSync(file); } catch (_closeError) {}
      }
      return { status: 'IO_ERROR' };
    }
    try {
      const decoded = decodeF16TileCacheEntry(buffer, identity, width, height);
      return { status: 'HIT', pixels: decoded.pixels };
    } catch (_error) {
      F16TileCacheService.removeOwnedFile(path);
      return { status: 'CORRUPT' };
    }
  }

  static write(context: common.Context, identity: string, width: number, height: number,
    pixels: Uint16Array, cancelSignal?: F16TileCacheCancelSignal): void {
    let encoded: ArrayBuffer;
    let finalPath: string;
    try {
      encoded = encodeF16TileCacheEntry(identity, width, height, pixels);
      finalPath = F16TileCacheService.entryPath(context, identity);
    } catch (_identityError) {
      // 不可缓存的身份只放弃这次写入；渲染结果已经产生，不受影响。
      return;
    }
    F16TileCacheService.assertNotCancelled(cancelSignal);
    const directory = F16TileCacheService.ensureDirectory(context);
    const temporaryPath = `${finalPath}.part-${util.generateRandomUUID()}`;
    let file: fileIo.File | undefined = undefined;
    let published = false;
    try {
      file = fileIo.openSync(temporaryPath,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      const written = fileIo.writeSync(file.fd, encoded, { offset: 0, length: encoded.byteLength });
      if (written !== encoded.byteLength) throw new Error('F16 tile 缓存未完整写入');
      fileIo.fsyncSync(file.fd);
      fileIo.closeSync(file);
      file = undefined;
      F16TileCacheService.assertNotCancelled(cancelSignal);
      fileIo.moveFileSync(temporaryPath, finalPath, 0);
      published = true;
      F16TileCacheService.enforceCapacity(directory, F16TileCacheService.fileName(identity));
    } catch (error) {
      if (file !== undefined) {
        try { fileIo.closeSync(file); } catch (_closeError) {}
      }
      F16TileCacheService.removeOwnedFile(temporaryPath);
      if (published) F16TileCacheService.removeOwnedFile(finalPath);
      const message = (error as Error).message;
      throw new Error(message === '' ? 'F16 tile 缓存发布失败' : message);
    }
  }

  /** 启动只清本服务的 part 文件，并把完整 entry 收敛到固定容量；相似文件不触碰。 */
  static cleanupAbandoned(context: common.Context): F16TileCacheCleanupResult {
    const directory = F16TileCacheService.directory(context);
    try {
      if (!fileIo.accessSync(directory)) {
        return { removedTemporaryFiles: 0, removedEntries: 0, retainedEntries: 0, retainedBytes: 0 };
      }
      const names = fileIo.listFileSync(directory);
      let removedTemporaryFiles = 0;
      for (let index = 0; index < names.length; index += 1) {
        if (F16TileCacheService.isTemporaryFileName(names[index]) &&
          F16TileCacheService.removeOwnedFile(`${directory}/${names[index]}`)) {
          removedTemporaryFiles += 1;
        }
      }
      const capacity = F16TileCacheService.enforceCapacity(directory);
      return {
        removedTemporaryFiles,
        removedEntries: capacity.removedEntries,
        retainedEntries: capacity.retainedEntries,
        retainedBytes: capacity.retainedBytes
      };
    } catch (_error) {
      throw new Error('F16 tile 缓存清理失败');
    }
  }

  private static enforceCapacity(directory: string, keepName?: string): F16TileCacheCleanupResult {
    try {
      const names = fileIo.listFileSync(directory);
      const entries: CacheFileInfo[] = [];
      let totalBytes = 0;
      for (let index = 0; index < names.length; index += 1) {
        if (!F16TileCacheService.isEntryFileName(names[index])) continue;
        const size = fileIo.statSync(`${directory}/${names[index]}`).size;
        if (!Number.isSafeInteger(size) || size < 0) continue;
        entries.push({ name: names[index], size });
        totalBytes += size;
      }
      entries.sort((left: CacheFileInfo, right: CacheFileInfo): number =>
        left.name < right.name ? -1 : left.name > right.name ? 1 : 0);
      let removedEntries = 0;
      for (let index = 0; index < entries.length &&
        (entries.length - removedEntries > MAXIMUM_CACHE_ENTRIES || totalBytes > MAXIMUM_CACHE_BYTES); index += 1) {
        const entry = entries[index];
        if (entry.name === keepName) continue;
        if (F16TileCacheService.removeOwnedFile(`${directory}/${entry.name}`)) {
          removedEntries += 1;
          totalBytes -= entry.size;
        }
      }
      return {
        removedTemporaryFiles: 0,
        removedEntries,
        retainedEntries: entries.length - removedEntries,
        retainedBytes: totalBytes
      };
    } catch (_error) {
      throw new Error('F16 tile 缓存容量收敛失败');
    }
  }

  private static directory(context: common.Context): string {
    return `${context.cacheDir}/${CACHE_DIRECTORY_NAME}`;
  }

  private static ensureDirectory(context: common.Context): string {
    const directory = F16TileCacheService.directory(context);
    try {
      if (!fileIo.accessSync(directory)) fileIo.mkdirSync(directory);
      return directory;
    } catch (_error) {
      throw new Error('F16 tile 缓存目录不可用');
    }
  }

  private static entryPath(context: common.Context, identity: string): string {
    return `${F16TileCacheService.directory(context)}/${F16TileCacheService.fileName(identity)}`;
  }

  private static fileName(identity: string): string {
    return `${f16TileCacheFileStem(identity)}${CACHE_FILE_SUFFIX}`;
  }

  private static isEntryFileName(name: string): boolean {
    return /^[0-9a-f]{16}-[0-9]+\.tile$/.test(name);
  }

  private static isTemporaryFileName(name: string): boolean {
    return /^[0-9a-f]{16}-[0-9]+\.tile\.part-[0-9a-fA-F-]+$/.test(name);
  }

  private static removeOwnedFile(path: string): boolean {
    try {
      if (!fileIo.accessSync(path)) return false;
      fileIo.unlinkSync(path);
      return true;
    } catch (_error) {
      return false;
    }
  }

  private static assertNotCancelled(cancelSignal?: F16TileCacheCancelSignal): void {
    if (cancelSignal !== undefined && cancelSignal.cancelled) {
      throw new Error('F16 tile 缓存发布已取消');
    }
  }
}
