import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
import { EditorSession } from '../../models/EditorSession';
import { ImportedAsset } from '../../models/ImportedAsset';
import {
  ExportPreviewResult,
  LayerPreviewItem,
  ProjectRoundTripResult,
  ProjectSessionResult
} from '../../models/M1SpikeResult';

interface LumenM1ProjectFile {
  lumenVersion: number;
  savedAt: string;
  importedUri: string;
  layers: LayerPreviewItem[];
}

interface LumenSessionFile {
  lumenVersion: number;
  savedAt: string;
  session: EditorSession;
}

interface LumenExportRecord {
  lumenVersion: number;
  createdAt: string;
  path: string;
  format: string;
  width: number;
  height: number;
  sourceProjectId: string;
}

const SESSION_FILE_PATH_SUFFIX = 'lumen-session-current.json';
// M9 预检和验收页面要展示会话文件路径，统一通过这个方法返回真实路径。
function getSessionFilePath(context: common.Context): string {
  return `${context.filesDir}/${SESSION_FILE_PATH_SUFFIX}`;
}
export class ProjectFileService {
  static getSessionFilePath(context: common.Context): string {
    return getSessionFilePath(context);
  }

  // M5 的基础目标：真实项目会话能读写并验证版本字段，保证“保存后可继续修图”的最小闭环。
  static runRoundTrip(context: common.Context, importedAsset: ImportedAsset, layers: LayerPreviewItem[]): ProjectRoundTripResult {
    const path = `${context.filesDir}/lumen-m1-project.json`;
    const projectFile: LumenM1ProjectFile = {
      lumenVersion: 1,
      savedAt: new Date().toISOString(),
      importedUri: importedAsset.uri,
      layers
    };

    try {
      ProjectFileService.writeText(path, JSON.stringify(projectFile, null, 2));
      const loadedText = fileIo.readTextSync(path);
      const loadedProject = JSON.parse(loadedText) as LumenM1ProjectFile;

      return {
        status: '项目 JSON 保存并读取成功',
        path,
        layerCount: loadedProject.layers.length,
        documentVersion: loadedProject.lumenVersion,
        importedUri: loadedProject.importedUri
      };
    } catch (error) {
      throw new Error(ProjectFileService.formatError(error as Error));
    }
  }

  // M5 / M6 共享会话持久化：保存当前编辑会话，恢复后继续历史会话操作。
  static saveSession(context: common.Context, session: EditorSession): ProjectSessionResult {
    const path = getSessionFilePath(context);
    const projectFile: LumenSessionFile = {
      lumenVersion: 1,
      savedAt: new Date().toISOString(),
      session
    };

    ProjectFileService.writeText(path, JSON.stringify(projectFile, null, 2));
    const loadedSession = ProjectFileService.readSession(context);
    if (loadedSession === undefined) {
      throw new Error('项目会话保存后读取失败：当前会话内容为空');
    }

    return {
      status: '会话保存并读取成功',
      path,
      layerCount: loadedSession.document.layers.length,
      documentVersion: loadedSession.document.documentVersion,
      importedUri: loadedSession.document.importedAsset.uri
    };
  }

  // M5 需求核心是“可恢复编辑现场”，这里返回完整会话对象给编辑页直接恢复。
  static loadSession(context: common.Context): EditorSession | undefined {
    const loaded = ProjectFileService.readSession(context);
    if (loaded === undefined) {
      return undefined;
    }

    return loaded;
  }

  // M5 导出闭环占位：先产出一份可追踪的导出记录。
  // 后续替换时只要改写这个方法即可挂接真实渲染结果或文件流。
  static exportAsPreview(context: common.Context, session: EditorSession, format: 'jpeg' | 'png' = 'jpeg'): ExportPreviewResult {
    const timestamp = new Date().toISOString().replace(/[.:]/g, '-');
    const path = `${context.filesDir}/lumen-export-${timestamp}.${format}`;
    const payload: LumenExportRecord = {
      lumenVersion: 1,
      createdAt: new Date().toISOString(),
      path,
      format,
      width: session.document.width,
      height: session.document.height,
      sourceProjectId: session.document.projectId
    };

    ProjectFileService.writeText(path, JSON.stringify(payload, null, 2));

    return {
      path,
      format,
      width: payload.width,
      height: payload.height,
      exportedAt: payload.createdAt
    };
  }

  static writeSessionSnapshot(context: common.Context, session: EditorSession): void {
    const autoSavePath = `${context.filesDir}/lumen-session-autosave.json`;
    const projectFile: LumenSessionFile = {
      lumenVersion: 1,
      savedAt: new Date().toISOString(),
      session
    };

    ProjectFileService.writeText(autoSavePath, JSON.stringify(projectFile, null, 2));
  }

  static formatError(error: BusinessError | Error): string {
    const businessError = error as BusinessError;
    if (businessError.code !== undefined) {
      return `项目文件验证失败：${businessError.code} ${businessError.message}`;
    }
    return `项目文件验证失败：${error.message}`;
  }

  private static readSession(context: common.Context): EditorSession | undefined {
    const path = getSessionFilePath(context);
    try {
      const loadedText = fileIo.readTextSync(path);
      const loadedProject = JSON.parse(loadedText) as LumenSessionFile;
      return loadedProject.session;
    } catch (error) {
      return undefined;
    }
  }

  private static writeText(path: string, content: string): void {
    let file: fileIo.File | undefined = undefined;
    try {
      // 使用 File 句柄而不是 Stream 类型；当前 Harmony 6.1 编译环境不暴露 Stream 类型名。
      const openMode = fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC;
      file = fileIo.openSync(path, openMode);
      fileIo.writeSync(file.fd, content);
    } catch (error) {
      throw new Error(ProjectFileService.formatError(error as Error));
    } finally {
      if (file !== undefined) {
        try {
          fileIo.closeSync(file);
        } catch (error) {
          // 关闭文件失败不覆盖前面的读写错误；下一次读写会重新打开文件。
        }
      }
    }
  }
}
