import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';

export interface CrashRecoveryMarker {
  kind: 'lumen-crash-recovery';
  occurredAt: string;
}

const MARKER_FILE_NAME = 'lumen-crash-recovery.json';
const MARKER_KIND = 'lumen-crash-recovery';
const MAX_MARKER_AGE_MS = 30 * 24 * 60 * 60 * 1000;

/**
 * 只记录异常时间，不写项目路径、原图或个人元数据。项目内容继续由原子项目仓储恢复，
 * 这个标记只决定首页是否应主动提示用户继续最近一次可用版本。
 */
export class CrashRecoveryService {
  static mark(context: common.Context): void {
    const marker: CrashRecoveryMarker = { kind: MARKER_KIND, occurredAt: new Date().toISOString() };
    const path = CrashRecoveryService.path(context);
    let opened: fileIo.File | undefined = undefined;
    try {
      opened = fileIo.openSync(path, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      const encoded = new util.TextEncoder('utf-8').encodeInto(JSON.stringify(marker));
      if (fileIo.writeSync(opened.fd, encoded.buffer) !== encoded.byteLength) return;
      fileIo.fsyncSync(opened.fd);
    } catch (_error) {
    } finally {
      if (opened !== undefined) try { fileIo.closeSync(opened); } catch (_error) {}
    }
  }

  static load(context: common.Context): CrashRecoveryMarker | undefined {
    const path = CrashRecoveryService.path(context);
    try {
      if (!fileIo.accessSync(path)) return undefined;
      const parsed = JSON.parse(fileIo.readTextSync(path)) as CrashRecoveryMarker;
      const timestamp = Date.parse(parsed.occurredAt);
      if (parsed.kind !== MARKER_KIND || !Number.isFinite(timestamp) ||
        timestamp > Date.now() + 60_000 || Date.now() - timestamp > MAX_MARKER_AGE_MS) {
        CrashRecoveryService.clear(context);
        return undefined;
      }
      return { kind: MARKER_KIND, occurredAt: new Date(timestamp).toISOString() };
    } catch (_error) {
      CrashRecoveryService.clear(context);
      return undefined;
    }
  }

  static clear(context: common.Context): void {
    const path = CrashRecoveryService.path(context);
    try { if (fileIo.accessSync(path)) fileIo.unlinkSync(path); } catch (_error) {}
  }

  private static path(context: common.Context): string {
    return `${context.filesDir}/${MARKER_FILE_NAME}`;
  }
}
