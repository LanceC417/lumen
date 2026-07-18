import { common } from '@kit.AbilityKit';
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
    if (!Number.isInteger(parsed) || parsed < 1 || parsed > 100_000) {
      throw new Error('导出宽高必须是 1 到 100000 的整数；0 表示沿用原尺寸或按另一边等比计算');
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
    plan: EditorCanvasExportPlan, onProgress: (progress: CanvasExportProgress) => void):
    Promise<EditorCanvasExportOutcome | undefined> {
    const destinationUri = await ImportService.pickExportDestination(
      context, projectName, plan.settings.format
    );
    if (destinationUri === undefined) return undefined;
    const result = await CanvasExportService.renderCanvas(session, destinationUri, plan.settings, onProgress);
    return {
      result,
      statusMessage: `已导出 ${result.format} · ${result.width}×${result.height} · ${result.colorProfile} · ${
        formatEditorFileSize(result.bytesWritten)}`,
      deliveryMessage: result.containerBitsPerChannel === result.effectiveBitsPerChannel
        ? `${result.effectiveBitsPerChannel} 位/通道 · ${result.colorProfile} · ${
          formatEditorFileSize(result.bytesWritten)}`
        : `${result.containerBitsPerChannel} 位容器 · 当前有效精度 ${result.effectiveBitsPerChannel} 位/通道 · ${
          result.colorProfile} · ${formatEditorFileSize(result.bytesWritten)}`
    };
  }
}
