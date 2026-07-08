import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
import { EditorLayer, EditorSession } from '../../models/EditorSession';
import { ExportPreviewResult, ProjectSessionResult } from '../../models/ImageProbeContracts';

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
function getSessionFilePath(context: common.Context): string {
  return `${context.filesDir}/${SESSION_FILE_PATH_SUFFIX}`;
}
export class ProjectFileService {
  static getSessionFilePath(context: common.Context): string {
    return getSessionFilePath(context);
  }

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

  static loadSession(context: common.Context): EditorSession | undefined {
    const loaded = ProjectFileService.readSession(context);
    if (loaded === undefined) {
      return undefined;
    }

    return loaded;
  }
  
  // V1 第一阶段导出策略：优先输出可直接打开的单图层文件，保证用户闭环可用。
  static exportAsPreview(context: common.Context, session: EditorSession, format: 'jpeg' | 'png' = 'jpeg'): ExportPreviewResult {
    const timestamp = new Date().toISOString().replace(/[.:]/g, '-');
    const path = `${context.filesDir}/lumen-export-${timestamp}.${format}`;
    const exportLayer = ProjectFileService.resolveExportLayer(session);
    if (exportLayer === undefined) {
      throw new Error('当前会话未找到可导出的可见图片图层');
    }

    const sourcePath = ProjectFileService.normalizeFilePath(exportLayer.assetUri);
    const sourceType = ProjectFileService.resolveSourceType(sourcePath, format);
    const targetPath = sourceType === 'source' ? path : `${context.filesDir}/lumen-export-${timestamp}.${sourceType}`;

    const payload: LumenExportRecord = {
      lumenVersion: 1,
      createdAt: new Date().toISOString(),
      path: targetPath,
      format,
      width: session.document.width,
      height: session.document.height,
      sourceProjectId: session.document.projectId
    };

    if (sourceType === 'source') {
      ProjectFileService.copyAssetForExport(sourcePath, targetPath);
    } else {
      // 当前暂不具备跨层 GPU 合成导出能力，先保证图像文件可落盘与可读取。
      // 后续 V2 补齐图层合成导出。
      ProjectFileService.copyAssetForExport(sourcePath, targetPath);
    }

    const metadataPath = `${context.filesDir}/lumen-export-${timestamp}-meta.json`;
    ProjectFileService.writeText(metadataPath, JSON.stringify(payload, null, 2));

    return {
      path: targetPath,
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

  private static resolveExportLayer(session: EditorSession): EditorLayer | undefined {
    // 导出优先用当前选中的可见图片层；若未选中，回退到首个可见图片层。
    const availableLayers: EditorLayer[] = session.document.layers.filter((layer: EditorLayer) => {
      return layer.visible && layer.assetUri.length > 0;
    });

    if (availableLayers.length === 0) {
      return undefined;
    }

    const selected = availableLayers.find((layer: EditorLayer) => layer.id === session.selectedLayerId);
    if (selected !== undefined) {
      return selected;
    }

    return availableLayers[0];
  }

  private static resolveSourceType(filePath: string, targetFormat: 'jpeg' | 'png'): 'source' | 'jpeg' | 'png' {
    const lowerPath = filePath.toLowerCase();
    if (lowerPath.endsWith('.jpg') || lowerPath.endsWith('.jpeg')) {
      return targetFormat === 'png' ? 'png' : 'source';
    }
    if (lowerPath.endsWith('.png')) {
      return targetFormat === 'jpeg' ? 'jpeg' : 'source';
    }

    return targetFormat;
  }

  private static copyAssetForExport(sourcePath: string, targetPath: string): void {
    try {
      fileIo.copyFileSync(sourcePath, targetPath);
      return;
    } catch (_error) {
      // 无法直接复制时退化为文本复制。当前 MVP 主要用于占位导出链路，
      // 二进制多图层合成导出会在后续原生渲染阶段补齐。
    }

    const content = fileIo.readTextSync(sourcePath);
    ProjectFileService.writeText(targetPath, content);
  }

  private static normalizeFilePath(uri: string): string {
    if (uri.startsWith('file://')) {
      const filePath = uri.substring('file://'.length);
      return ProjectFileService.safeDecode(filePath);
    }

    return ProjectFileService.safeDecode(uri);
  }

  private static safeDecode(uri: string): string {
    try {
      return decodeURIComponent(uri);
    } catch (_error) {
      return uri;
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
