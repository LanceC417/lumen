import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';

const RECENCY_FILE_NAME: string = '.lumen-project-recency.json';
const RECENCY_FILE_KIND: string = 'lumen-project-recency';
const RECENCY_VERSION: number = 1;
const MAX_RECENCY_FILE_BYTES: number = 1024 * 1024;

export interface ProjectRecencyEntry {
  projectId: string;
  lastOpenedAt: string;
}

interface StoredProjectRecency {
  kind: string;
  version: number;
  entries: ProjectRecencyEntry[];
}

/**
 * 项目“最近打开”轻量索引。
 *
 * 项目正文可能包含大量图层和蒙版。过去仅为了更新 lastOpenedAt 就重写整份项目，
 * 大项目打开时会产生明显 I/O 写放大。本仓储把高频访问时间拆到一个小型原子文件；
 * 项目正文中的同名字段继续作为兼容回退值，因此旧项目无需一次性迁移。
 */
export class ProjectRecencyRepositoryService {
  static load(projectDirectory: string): ProjectRecencyEntry[] {
    const path = ProjectRecencyRepositoryService.path(projectDirectory);
    if (!fileIo.accessSync(path)) {
      return [];
    }
    try {
      if (fileIo.statSync(path).size > MAX_RECENCY_FILE_BYTES) {
        return [];
      }
      const stored = JSON.parse(fileIo.readTextSync(path)) as StoredProjectRecency;
      if (stored.kind !== RECENCY_FILE_KIND || stored.version !== RECENCY_VERSION ||
        !Array.isArray(stored.entries)) {
        return [];
      }
      const entries: ProjectRecencyEntry[] = [];
      for (let index = 0; index < stored.entries.length; index += 1) {
        const entry = stored.entries[index];
        if (!ProjectRecencyRepositoryService.isValidEntry(entry)) {
          continue;
        }
        let duplicate = false;
        for (let compared = 0; compared < entries.length; compared += 1) {
          if (entries[compared].projectId === entry.projectId) {
            duplicate = true;
            if (Date.parse(entry.lastOpenedAt) > Date.parse(entries[compared].lastOpenedAt)) {
              entries[compared] = entry;
            }
            break;
          }
        }
        if (!duplicate) {
          entries.push({ projectId: entry.projectId, lastOpenedAt: entry.lastOpenedAt });
        }
      }
      return entries;
    } catch (_error) {
      // 索引损坏不影响项目正文读取；下次 touch 会用有效内容重新生成。
      return [];
    }
  }

  static resolve(entries: ProjectRecencyEntry[], projectId: string, fallback: string): string {
    for (let index = 0; index < entries.length; index += 1) {
      if (entries[index].projectId === projectId) {
        return entries[index].lastOpenedAt;
      }
    }
    return fallback;
  }

  static touch(projectDirectory: string, projectId: string): string {
    const timestamp = new Date().toISOString();
    ProjectRecencyRepositoryService.set(projectDirectory, projectId, timestamp);
    return timestamp;
  }

  static set(projectDirectory: string, projectId: string, timestamp: string): void {
    if (projectId.trim() === '' || !ProjectRecencyRepositoryService.isValidTimestamp(timestamp)) {
      throw new Error('项目最近打开索引参数无效');
    }
    const entries = ProjectRecencyRepositoryService.load(projectDirectory);
    let replaced = false;
    for (let index = 0; index < entries.length; index += 1) {
      if (entries[index].projectId === projectId) {
        entries[index] = { projectId, lastOpenedAt: timestamp };
        replaced = true;
        break;
      }
    }
    if (!replaced) {
      entries.push({ projectId, lastOpenedAt: timestamp });
    }
    ProjectRecencyRepositoryService.write(projectDirectory, entries);
  }

  static remove(projectDirectory: string, projectId: string): void {
    const entries = ProjectRecencyRepositoryService.load(projectDirectory);
    const retained: ProjectRecencyEntry[] = [];
    for (let index = 0; index < entries.length; index += 1) {
      if (entries[index].projectId !== projectId) {
        retained.push(entries[index]);
      }
    }
    if (retained.length !== entries.length) {
      ProjectRecencyRepositoryService.write(projectDirectory, retained);
    }
  }

  private static write(projectDirectory: string, entries: ProjectRecencyEntry[]): void {
    const path = ProjectRecencyRepositoryService.path(projectDirectory);
    const temporaryPath = `${path}.tmp-${util.generateRandomUUID()}`;
    const stored: StoredProjectRecency = {
      kind: RECENCY_FILE_KIND,
      version: RECENCY_VERSION,
      entries
    };
    let target: fileIo.File | undefined = undefined;
    try {
      target = fileIo.openSync(
        temporaryPath,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      const bytes = new util.TextEncoder('utf-8').encodeInto(JSON.stringify(stored));
      const written = fileIo.writeSync(target.fd, bytes.buffer);
      if (written !== bytes.byteLength) {
        throw new Error(`最近打开索引只写入 ${written} / ${bytes.byteLength} 字节`);
      }
      fileIo.fsyncSync(target.fd);
      fileIo.closeSync(target);
      target = undefined;
      fileIo.moveFileSync(temporaryPath, path, 0);
    } catch (error) {
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
        } catch (_closeError) {
        }
      }
      if (fileIo.accessSync(temporaryPath)) {
        try {
          fileIo.unlinkSync(temporaryPath);
        } catch (_cleanupError) {
        }
      }
      throw new Error(`无法更新项目最近打开索引：${(error as Error).message}`);
    }
  }

  private static path(projectDirectory: string): string {
    return `${projectDirectory}/${RECENCY_FILE_NAME}`;
  }

  private static isValidEntry(entry: ProjectRecencyEntry): boolean {
    return entry !== undefined && entry !== null && typeof entry.projectId === 'string' &&
      entry.projectId.trim() !== '' && typeof entry.lastOpenedAt === 'string' &&
      ProjectRecencyRepositoryService.isValidTimestamp(entry.lastOpenedAt);
  }

  private static isValidTimestamp(value: string): boolean {
    return value.trim() !== '' && Number.isFinite(Date.parse(value));
  }
}
