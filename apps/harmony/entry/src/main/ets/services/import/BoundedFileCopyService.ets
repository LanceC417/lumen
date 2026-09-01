import { fileIo, statfs } from '@kit.CoreFileKit';
import { evaluateExternalImportStorageBudget } from './ExternalImportMath';

/**
 * 对已授权 FD 做有界异步复制。只写预检的字节数，禁止源文件在复制期间增长后
 * 绕过容量预算；短读、部分写入均处理，工作缓冲不随素材大小增长。
 * FD 与失败目标的所有权仍由调用者负责，本方法不会打开、覆盖或删除任何路径。
 */
export class BoundedFileCopyService {
  /** Picker 直入工作流也须在复制之前预留系统空间，不能等到算法阶段才预检。 */
  static assertStorageBudget(storagePath: string, fileBytes: number, reservedBytes: number = 0): void {
    if (evaluateExternalImportStorageBudget(fileBytes, statfs.getFreeSizeSync(storagePath) - reservedBytes,
      statfs.getTotalSizeSync(storagePath)) !== 'accepted') {
      throw new Error('剩余存储空间不足，未复制此素材；请清理空间后重试');
    }
  }

  static async copyExactBytes(sourceFd: number, targetFd: number, expectedBytes: number,
    isCancelled?: () => boolean): Promise<void> {
    if (!Number.isSafeInteger(expectedBytes) || expectedBytes <= 0) throw new Error('文件大小无效');
    const buffer = new ArrayBuffer(Math.min(1024 * 1024, expectedBytes));
    let copied = 0;
    while (copied < expectedBytes) {
      BoundedFileCopyService.assertNotCancelled(isCancelled);
      const length = Math.min(buffer.byteLength, expectedBytes - copied);
      // 不传 offset：平台的 offset 表示文件位置，不是数组偏移；两个新 FD 均顺序前进。
      const read = await fileIo.read(sourceFd, buffer, { length });
      if (!Number.isSafeInteger(read) || read <= 0 || read > length) {
        throw new Error('文件复制前后大小不一致');
      }
      let written = 0;
      while (written < read) {
        BoundedFileCopyService.assertNotCancelled(isCancelled);
        const remaining = written === 0 && read === buffer.byteLength ? buffer : buffer.slice(written, read);
        const count = await fileIo.write(targetFd, remaining);
        if (!Number.isSafeInteger(count) || count <= 0 || count > remaining.byteLength) {
          throw new Error('文件复制未完整写入');
        }
        written += count;
      }
      copied += read;
    }
    BoundedFileCopyService.assertNotCancelled(isCancelled);
    if (await fileIo.read(sourceFd, new ArrayBuffer(1), { length: 1 }) !== 0) {
      throw new Error('文件复制前后大小不一致');
    }
  }

  private static assertNotCancelled(isCancelled?: () => boolean): void {
    if (isCancelled !== undefined && isCancelled()) throw new Error('IMPORT_CANCELLED');
  }
}
