import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { EditorSession } from '../../models/EditorSession';
import {
  LUMEN_HISTORY_FILE_KIND,
  LUMEN_HISTORY_SCHEMA_VERSION,
  ProjectHistoryState,
  StoredProjectHistory
} from '../../models/ProjectHistory';
import { EditorSessionService } from '../editor/EditorSessionService';

const PROJECT_DIRECTORY_NAME: string = 'lumen-projects';
const HISTORY_FILE_SUFFIX: string = '.history.json';
// 与编辑器会话合同保持一致；落盘不得静默丢掉第 25—50 步。
const MAX_HISTORY_SNAPSHOTS: number = 50;

// 撤销历史与项目快照分开落盘，项目主体损坏时不会连带覆盖历史恢复依据。
export class ProjectHistoryRepositoryService {
  static save(context: common.Context, projectId: string, snapshots: EditorSession[], cursor: number): void {
    ProjectHistoryRepositoryService.assertProjectId(projectId);
    ProjectHistoryRepositoryService.ensureDirectory(context);
    if (snapshots.length === 0 || !Number.isInteger(cursor) || cursor < 0 || cursor >= snapshots.length) {
      throw new Error('撤销历史为空或游标无效');
    }

    const firstIndex = Math.max(0, snapshots.length - MAX_HISTORY_SNAPSHOTS);
    const persistedSnapshots: EditorSession[] = [];
    for (let index = firstIndex; index < snapshots.length; index++) {
      // 历史快照沿用编辑器的显式复制策略，避免 JSON 克隆把 undefined、NaN
      // 或未来新增的非 JSON 字段静默改写，恢复时却无法定位数据损坏来源。
      const snapshot = EditorSessionService.cloneSession(snapshots[index]);
      if (snapshot.document.projectId !== projectId) {
        throw new Error('撤销历史包含其他项目的快照');
      }
      persistedSnapshots.push(snapshot);
    }
    const adjustedCursor = Math.max(0, Math.min(persistedSnapshots.length - 1, cursor - firstIndex));
    const history: StoredProjectHistory = {
      kind: LUMEN_HISTORY_FILE_KIND,
      schemaVersion: LUMEN_HISTORY_SCHEMA_VERSION,
      projectId,
      cursor: adjustedCursor,
      savedAt: new Date().toISOString(),
      snapshots: persistedSnapshots
    };
    ProjectHistoryRepositoryService.atomicWrite(
      ProjectHistoryRepositoryService.getPath(context, projectId),
      JSON.stringify(history)
    );
  }

  static load(context: common.Context, projectId: string): ProjectHistoryState | undefined {
    ProjectHistoryRepositoryService.assertProjectId(projectId);
    const path = ProjectHistoryRepositoryService.getPath(context, projectId);
    if (!fileIo.accessSync(path)) {
      return undefined;
    }
    try {
      const parsed = JSON.parse(fileIo.readTextSync(path)) as StoredProjectHistory;
      if (!ProjectHistoryRepositoryService.isValid(parsed, projectId)) {
        ProjectHistoryRepositoryService.quarantine(path);
        return undefined;
      }
      const snapshots: EditorSession[] = [];
      for (let index = 0; index < parsed.snapshots.length; index += 1) {
        snapshots.push(EditorSessionService.cloneSession(parsed.snapshots[index]));
      }
      return { cursor: parsed.cursor, snapshots };
    } catch (_error) {
      ProjectHistoryRepositoryService.quarantine(path);
      return undefined;
    }
  }

  static delete(context: common.Context, projectId: string): void {
    ProjectHistoryRepositoryService.assertProjectId(projectId);
    const path = ProjectHistoryRepositoryService.getPath(context, projectId);
    if (fileIo.accessSync(path)) {
      fileIo.unlinkSync(path);
    }
  }

  /** 撤销快照也可能恢复旧像素资产，回收文件前必须把它们计入引用集合。 */
  static collectReferencedAssetUris(context: common.Context, excludingProjectId?: string): string[] {
    ProjectHistoryRepositoryService.ensureDirectory(context);
    const directory = `${context.filesDir}/${PROJECT_DIRECTORY_NAME}`;
    const names = fileIo.listFileSync(directory);
    const result: string[] = [];
    for (let fileIndex = 0; fileIndex < names.length; fileIndex++) {
      const name = names[fileIndex];
      if (name.includes(`${HISTORY_FILE_SUFFIX}.`) && name.endsWith('.corrupt')) {
        // load()隔离的旧历史仍可能恢复独有素材，不能因后缀变化就退出引用保护。
        throw new Error('存在待恢复历史，暂缓素材回收');
      }
      if (!name.endsWith(HISTORY_FILE_SUFFIX)) {
        continue;
      }
      const expectedId = name.substring(0, name.length - HISTORY_FILE_SUFFIX.length);
      if (expectedId === excludingProjectId) continue;
      const path = `${directory}/${name}`;
      try {
        const parsed = JSON.parse(fileIo.readTextSync(path)) as StoredProjectHistory;
        if (!ProjectHistoryRepositoryService.isValid(parsed, expectedId)) {
          throw new Error('历史引用结构无效');
        }
        for (let snapshotIndex = 0; snapshotIndex < parsed.snapshots.length; snapshotIndex++) {
          const snapshot = parsed.snapshots[snapshotIndex];
          ProjectHistoryRepositoryService.appendUri(result, snapshot.document.importedAsset.uri);
          ProjectHistoryRepositoryService.appendUri(result, snapshot.document.importedAsset.displayUri);
          for (let layerIndex = 0; layerIndex < snapshot.document.layers.length; layerIndex++) {
            const layer = snapshot.document.layers[layerIndex];
            ProjectHistoryRepositoryService.appendUri(result, layer.assetUri);
            ProjectHistoryRepositoryService.appendUri(result, layer.displayAssetUri);
            ProjectHistoryRepositoryService.appendUri(result, layer.maskUri);
            ProjectHistoryRepositoryService.appendUri(result, layer.maskGradientEdit?.baseMaskUri);
            ProjectHistoryRepositoryService.appendUri(result, layer.rawSourceUri);
          }
        }
      } catch (_error) {
        // 当前正文不包含全部撤销素材；返回部分结果会把旧像素误判为孤儿资产。
        throw new Error('历史引用读取不完整，暂缓素材回收');
      }
    }
    return result;
  }

  private static isValid(history: StoredProjectHistory, projectId: string): boolean {
    if (history === undefined || history === null || history.kind !== LUMEN_HISTORY_FILE_KIND ||
      history.schemaVersion !== LUMEN_HISTORY_SCHEMA_VERSION || history.projectId !== projectId ||
      !Array.isArray(history.snapshots) || history.snapshots.length === 0 || history.snapshots.length > MAX_HISTORY_SNAPSHOTS ||
      !Number.isInteger(history.cursor) || history.cursor < 0 || history.cursor >= history.snapshots.length) {
      return false;
    }
    for (let index = 0; index < history.snapshots.length; index++) {
      const snapshot = history.snapshots[index];
      if (snapshot === undefined || snapshot === null || snapshot.document === undefined ||
        snapshot.document.projectId !== projectId || !Array.isArray(snapshot.document.layers)) {
        return false;
      }
    }
    return true;
  }

  private static appendUri(target: string[], candidate?: string): void {
    if (candidate !== undefined && candidate.trim() !== '' && target.indexOf(candidate) < 0) {
      target.push(candidate);
    }
  }

  private static ensureDirectory(context: common.Context): void {
    const directory = `${context.filesDir}/${PROJECT_DIRECTORY_NAME}`;
    if (!fileIo.accessSync(directory)) {
      fileIo.mkdirSync(directory);
    }
  }

  private static getPath(context: common.Context, projectId: string): string {
    return `${context.filesDir}/${PROJECT_DIRECTORY_NAME}/${projectId}${HISTORY_FILE_SUFFIX}`;
  }

  private static atomicWrite(path: string, content: string): void {
    const temporaryPath = `${path}.tmp-${Date.now()}`;
    let file: fileIo.File | undefined = undefined;
    try {
      file = fileIo.openSync(temporaryPath, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      const encoded = new util.TextEncoder('utf-8').encodeInto(content);
      const written = fileIo.writeSync(file.fd, encoded.buffer);
      if (written !== encoded.byteLength) {
        throw new Error('撤销历史未完整写入');
      }
      fileIo.fsyncSync(file.fd);
      fileIo.closeSync(file);
      file = undefined;
      fileIo.moveFileSync(temporaryPath, path, 0);
    } catch (error) {
      if (file !== undefined) {
        try {
          fileIo.closeSync(file);
        } catch (_closeError) {
        }
      }
      try {
        fileIo.unlinkSync(temporaryPath);
      } catch (_cleanupError) {
      }
      const message = (error as Error).message;
      throw new Error(message === '' ? '撤销历史写入失败' : message);
    }
  }

  private static quarantine(path: string): void {
    if (!fileIo.accessSync(path)) {
      return;
    }
    try {
      fileIo.moveFileSync(path, `${path}.${Date.now()}.corrupt`, 0);
    } catch (_error) {
    }
  }

  private static assertProjectId(projectId: string): void {
    if (projectId === '' || projectId === '.' || projectId === '..') {
      throw new Error('项目 ID 无效');
    }
    for (let index = 0; index < projectId.length; index++) {
      const code = projectId.charCodeAt(index);
      const allowed = (code >= 48 && code <= 57) || (code >= 65 && code <= 90) ||
        (code >= 97 && code <= 122) || code === 45 || code === 46 || code === 95;
      if (!allowed) {
        throw new Error('项目 ID 无效');
      }
    }
  }
}
