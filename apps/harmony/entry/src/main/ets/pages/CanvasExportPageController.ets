import { common } from '@kit.AbilityKit';
import { LumenEditorExportDraft } from '../components/LumenEditorExportDialog';
import { CanvasExportFormat } from '../models/CanvasExportContracts';
import { AnalyticsEventName, AnalyticsPropertyValue, resolveAnalyticsMediaFormat } from '../services/backend/AnalyticsEventMath';
import { AnalyticsController } from '../services/backend/AnalyticsController';
import {
  EditorCanvasExportController,
  EditorCanvasExportDraft,
  EditorCanvasExportPlan
} from '../services/editor/EditorCanvasExportController';
import {
  CanvasExportProgress,
  CanvasExportService,
  ExportDeliveryService
} from '../services/render/CanvasExportService';
import { EditorSession } from '../models/EditorSession';
import { EditorChromePageState, ExportPageState } from './IndexPageState';

export interface CanvasExportPageBridge {
  state: ExportPageState;
  chrome: EditorChromePageState;
  getContext: () => common.Context | undefined;
  getSession: () => EditorSession;
  gate: (format: CanvasExportFormat, width: number, height: number) => boolean;
  openFailure: (title: string, description: string) => void;
  track: (name: AnalyticsEventName, properties: Record<string, AnalyticsPropertyValue>) => void;
}

/**
 * 单张画布导出的页面流程控制器。
 * 尺寸校验、权限门禁、编码、结果交付和分析事件按固定顺序执行，页面不再复制失败分支。
 */
export class CanvasExportPageController {
  async export(bridge: CanvasExportPageBridge, draft: LumenEditorExportDraft): Promise<void> {
    const context = bridge.getContext();
    const session = bridge.getSession();
    if (context === undefined) {
      bridge.chrome.editorStatusMessage = '导出失败：暂时无法访问系统导出服务';
      bridge.openFailure('成片导出失败',
        `项目：${session.document.projectName}\n格式：${bridge.state.exportFormat}\n问题：${bridge.chrome.editorStatusMessage}`);
      return;
    }
    let plan: EditorCanvasExportPlan;
    try {
      const controllerDraft: EditorCanvasExportDraft = {
        format: draft.format,
        quality: draft.quality,
        widthText: draft.widthText,
        heightText: draft.heightText,
        transparentBackground: draft.transparentBackground,
        keepMetadata: draft.keepMetadata,
        colorProfile: draft.colorProfile,
        outputSharpening: draft.outputSharpening
      };
      plan = EditorCanvasExportController.createPlan(
        controllerDraft, session.document.width, session.document.height
      );
    } catch (error) {
      bridge.chrome.editorStatusMessage = `导出失败：${(error as Error).message}`;
      return;
    }
    if (!bridge.gate(draft.format, plan.gateWidth, plan.gateHeight)) {
      return;
    }

    const exportStartedAt = Date.now();
    bridge.state.isExporting = true;
    bridge.state.exportCancelRequested = false;
    bridge.state.exportProgress = 0;
    bridge.state.exportProgressMessage = '正在准备导出';
    bridge.state.showExportDeliveryDialog = false;
    try {
      const outcome = await EditorCanvasExportController.execute(
        context,
        session,
        session.document.projectName,
        plan,
        (progress: CanvasExportProgress): void => {
          bridge.chrome.editorStatusMessage = progress.message;
          bridge.state.exportProgressMessage = progress.message;
          bridge.state.exportProgress = progress.total <= 0 ? 0 :
            Math.max(0, Math.min(100, Math.round(progress.completed / progress.total * 100)));
        },
        (): boolean => bridge.state.exportCancelRequested
      );
      if (outcome === undefined) {
        bridge.chrome.editorStatusMessage = '已取消导出';
        return;
      }
      const result = outcome.result;
      bridge.chrome.editorStatusMessage = outcome.statusMessage;
      bridge.state.lastExportPath = result.path;
      bridge.state.lastExportFormat = result.format;
      bridge.state.lastExportWidth = result.width;
      bridge.state.lastExportHeight = result.height;
      bridge.state.lastExportEffectiveBits = result.effectiveBitsPerChannel;
      bridge.state.exportDeliveryMessage = outcome.deliveryMessage;
      bridge.state.showExportDialog = false;
      // 系统文件选择器回到应用时可能仍有一个收尾的 Back 事件；延后一帧展示完成态，
      // 避免刚挂载的弹窗被这次系统返回误关。
      setTimeout((): void => {
        bridge.state.showExportDeliveryDialog = true;
      }, 120);
      const properties: Record<string, AnalyticsPropertyValue> = {};
      properties['format'] = resolveAnalyticsMediaFormat(result.format);
      properties['width'] = result.width;
      properties['height'] = result.height;
      properties['colorProfile'] = result.colorProfile;
      properties['effectiveBits'] = result.effectiveBitsPerChannel;
      properties['stage'] = 'encode';
      properties['durationMs'] = Math.max(0, Date.now() - exportStartedAt);
      bridge.track('export_success', properties);
    } catch (error) {
      if ((error as Error).message === '已取消导出') {
        bridge.chrome.editorStatusMessage = '已取消导出，项目和原始照片未受影响';
        bridge.state.exportProgressMessage = bridge.chrome.editorStatusMessage;
        return;
      }
      bridge.chrome.editorStatusMessage = CanvasExportService.formatError(error as Error);
      bridge.openFailure('成片导出失败',
        `项目：${session.document.projectName}\n格式：${bridge.state.exportFormat}\n尺寸：${
          plan.gateWidth} × ${plan.gateHeight}\n问题：${bridge.chrome.editorStatusMessage}`);
      const properties: Record<string, AnalyticsPropertyValue> = {};
      properties['format'] = resolveAnalyticsMediaFormat(bridge.state.exportFormat);
      properties['width'] = plan.gateWidth;
      properties['height'] = plan.gateHeight;
      properties['colorProfile'] = bridge.state.exportFormat === 'TIFF' ? 'sRGB' : bridge.state.exportColorProfile;
      properties['stage'] = 'encode';
      properties['failureCategory'] = AnalyticsController.failureCategory(error as Error);
      properties['durationMs'] = Math.max(0, Date.now() - exportStartedAt);
      bridge.track('export_failed', properties);
    } finally {
      bridge.state.isExporting = false;
      bridge.state.exportCancelRequested = false;
    }
  }

  confirm(bridge: CanvasExportPageBridge, draft: LumenEditorExportDraft): void {
    if (bridge.state.isExporting) {
      return;
    }
    // 只有确认后的参数才成为后续单张与批量导出的默认值。
    bridge.state.exportFormat = draft.format;
    bridge.state.exportQuality = draft.quality;
    bridge.state.exportTransparentBackground = draft.transparentBackground;
    bridge.state.exportKeepMetadata = draft.keepMetadata;
    bridge.state.exportColorProfile = draft.colorProfile;
    bridge.state.exportOutputSharpening = draft.outputSharpening;
    void this.export(bridge, draft);
  }

  cancel(bridge: CanvasExportPageBridge): void {
    if (!bridge.state.isExporting || bridge.state.exportCancelRequested) return;
    bridge.state.exportCancelRequested = true;
    bridge.state.exportProgressMessage = '正在安全取消并清理临时文件';
  }

  async viewLast(bridge: CanvasExportPageBridge): Promise<string> {
    const context = bridge.getContext();
    if (context === undefined || bridge.state.lastExportPath === '') {
      throw new Error('导出文件尚未准备完成');
    }
    return ExportDeliveryService.viewImage(
      context as common.UIAbilityContext,
      bridge.state.lastExportPath,
      bridge.state.lastExportFormat
    );
  }

  async shareLast(bridge: CanvasExportPageBridge): Promise<string> {
    const context = bridge.getContext();
    const session = bridge.getSession();
    if (context === undefined || bridge.state.lastExportPath === '') {
      throw new Error('导出文件尚未准备完成');
    }
    const result = await ExportDeliveryService.shareImage(
      context as common.UIAbilityContext,
      bridge.state.lastExportPath,
      bridge.state.lastExportFormat,
      session.document.projectName
    );
    return result.message;
  }

  async saveLastToGallery(bridge: CanvasExportPageBridge): Promise<string> {
    const context = bridge.getContext();
    const session = bridge.getSession();
    if (context === undefined || bridge.state.lastExportPath === '') {
      throw new Error('导出文件尚未准备完成');
    }
    const result = await ExportDeliveryService.saveImageToGallery(
      context as common.UIAbilityContext,
      bridge.state.lastExportPath,
      bridge.state.lastExportFormat,
      session.document.projectName
    );
    return result.message;
  }
}
