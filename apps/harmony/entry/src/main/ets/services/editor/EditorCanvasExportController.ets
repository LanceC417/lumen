import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import {
  CanvasExportFormat,
  CanvasExportProgress,
  CanvasExportResult,
  CanvasExportSettings
} from '../../models/CanvasExportContracts';
import { OutputColorProfile } from '../../models/ColorProfile';
import { EditorSession } from '../../models/EditorSession';
import { ImportService } from '../import/ImportService';
import { CanvasExportService } from '../render/CanvasExportService';
import { formatEditorFileSize } from './EditorOperationPresentationMath';

export interface EditorCanvasExportDraft {
  format: CanvasExportFormat;
  quality: number;
  widthText: string;
  heightText: string;
  transparentBackground: boolean;
  keepMetadata: boolean;
  colorProfile: OutputColorProfile;
  outputSharpening: number;
}

export interface EditorCanvasExportPlan {
  gateWidth: number;
  gateHeight: number;
  settings: CanvasExportSettings;
}

export interface EditorCanvasExportOutcome {
  result: CanvasExportResult;
  statusMessage: string;
  deliveryMessage: string;
}

/**
 * 单张画布导出控制器。
 *
 * 页面负责功能权限与分析事件；本类负责尺寸校验、系统保存位置、编码设置和结果文案。
 * 取消文件选择返回 undefined，不当作失败上报。
 */
export class EditorCanvasExportController {
  private static parseDimension(value: string): number | undefined {
    const trimmed = value.trim();
    if (trimmed === '' || trimmed === '0') return undefined;
    const parsed = Number(trimmed);
    if (!Number.isInteger(parsed) || parsed < 1 || parsed > 50_000) {
      throw new Error('导出宽高必须是 1 到 50000 的整数；0 表示沿用原尺寸或按另一边等比计算');
    }
    return parsed;
  }

  static createPlan(draft: EditorCanvasExportDraft, sourceWidth: number,
    sourceHeight: number): EditorCanvasExportPlan {
    const requestedWidth = EditorCanvasExportController.parseDimension(draft.widthText);
    const requestedHeight = EditorCanvasExportController.parseDimension(draft.heightText);
    const safeWidth = Math.max(1, sourceWidth);
    const safeHeight = Math.max(1, sourceHeight);
    const gateWidth = requestedWidth ?? (requestedHeight === undefined
      ? safeWidth : Math.max(1, Math.round(requestedHeight * safeWidth / safeHeight)));
    const gateHeight = requestedHeight ?? (requestedWidth === undefined
      ? safeHeight : Math.max(1, Math.round(requestedWidth * safeHeight / safeWidth)));
    if (gateWidth > safeWidth || gateHeight > safeHeight) {
      throw new Error(`第一阶段暂不放大照片；最大可导出 ${safeWidth} × ${safeHeight}`);
    }
    return {
      gateWidth,
      gateHeight,
      settings: {
        format: draft.format,
        quality: draft.quality,
        width: requestedWidth,
        height: requestedHeight,
        transparentBackground: draft.format !== 'JPEG' && draft.transparentBackground,
        metadataPolicy: draft.keepMetadata ? '保留基础信息' : '移除全部信息',
        colorProfile: draft.format === 'TIFF' ? 'sRGB' : draft.colorProfile,
        outputSharpening: draft.outputSharpening
      }
    };
  }

  static async execute(context: common.Context, session: EditorSession, projectName: string,
    plan: EditorCanvasExportPlan, onProgress: (progress: CanvasExportProgress) => void,
    isCancelled: () => boolean = (): boolean => false):
    Promise<EditorCanvasExportOutcome | undefined> {
    const extension = plan.settings.format === 'PNG' ? 'png' :
      (plan.settings.format === 'TIFF' ? 'tif' : 'jpg');
    const temporaryPath = `${context.cacheDir}/lumen-export-${Date.now()}-${
      Math.floor(Math.random() * 100000)}.${extension}`;
    let destinationUri: string | undefined = undefined;
    try {
      const checkedProgress = (progress: CanvasExportProgress): void => {
        if (isCancelled()) throw new Error('已取消导出');
        onProgress(progress);
      };
      if (isCancelled()) throw new Error('已取消导出');
      const result = await CanvasExportService.renderCanvas(
        session, temporaryPath, plan.settings, checkedProgress, isCancelled, context
      );
      if (isCancelled()) throw new Error('已取消导出');
      onProgress({
        stage: '完成', completed: 1, total: 1, message: '成片已生成，请选择保存位置'
      });
      destinationUri = await ImportService.pickExportDestination(
        context, projectName, plan.settings.format
      );
      if (destinationUri === undefined) return undefined;
      if (isCancelled()) throw new Error('已取消导出');
      if (fileIo.accessSync(destinationUri) && fileIo.statSync(destinationUri).size > 0) {
        throw new Error('所选位置已有同名文件；Lumen 不会覆盖原文件，请在系统窗口中更换名称');
      }
      await EditorCanvasExportController.copyVerifiedOutput(temporaryPath, destinationUri, result.bytesWritten, isCancelled);
      result.path = destinationUri;
      return {
        result,
        statusMessage: `已导出 ${result.format} · ${result.width}×${result.height} · ${result.colorProfile} · ${
          formatEditorFileSize(result.bytesWritten)}`,
        deliveryMessage: `${result.effectiveBitsPerChannel} 位/通道 · ${result.colorProfile} · ${
          formatEditorFileSize(result.bytesWritten)}`
      };
    } catch (error) {
      throw error as Error;
    } finally {
      try {
        if (fileIo.accessSync(temporaryPath)) fileIo.unlinkSync(temporaryPath);
      } catch (_error) {
      }
    }
  }

  private static async copyVerifiedOutput(sourcePath: string, destinationUri: string,
    expectedBytes: number, isCancelled: () => boolean = (): boolean => false): Promise<void> {
    let source: fileIo.File | undefined = undefined;
    let destination: fileIo.File | undefined = undefined;
    let startedWriting: boolean = false;
    try {
      if (isCancelled()) throw new Error('已取消导出');
      source = fileIo.openSync(sourcePath, fileIo.OpenMode.READ_ONLY);
      destination = fileIo.openSync(
        destinationUri, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE
      );
      if (fileIo.statSync(destination.fd).size > 0) {
        throw new Error('保存目标在写入前已存在内容，已中止以避免覆盖');
      }
      if (isCancelled()) throw new Error('已取消导出');
      // 只有确认空目标并进入本次写入后才拥有清理权；拒绝覆盖绝不能反过来清空旧文件。
      startedWriting = true;
      await fileIo.copyFile(source.fd, destination.fd, 0);
      if (isCancelled()) throw new Error('已取消导出');
      fileIo.fsyncSync(destination.fd);
      const copiedBytes = fileIo.statSync(destination.fd).size;
      if (copiedBytes !== expectedBytes) {
        throw new Error(`导出文件写入不完整：${copiedBytes}/${expectedBytes} 字节`);
      }
    } catch (error) {
      if (destination !== undefined && startedWriting) {
        try { fileIo.truncateSync(destination.fd, 0); } catch (_cleanupError) {}
      }
      throw error as Error;
    } finally {
      if (destination !== undefined) {
        try { fileIo.closeSync(destination); } catch (_error) {}
      }
      if (source !== undefined) {
        try { fileIo.closeSync(source); } catch (_error) {}
      }
    }
  }
}
