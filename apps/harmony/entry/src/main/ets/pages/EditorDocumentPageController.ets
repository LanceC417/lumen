import { common } from '@kit.AbilityKit';
import { EditorLayer, EditorSession } from '../models/EditorSession';
import { ContinuationService } from '../services/continuation/ContinuationService';
import {
  EditorHistoryController,
  EditorHistoryRestore
} from '../services/editor/EditorHistoryController';
import {
  AdjustmentPreviewResult,
  AdjustmentPreviewService
} from '../services/render/AdjustmentPreviewService';
import {
  EditorPreviewCoordinator,
  EditorPreviewCoordinatorBridge
} from '../services/render/EditorPreviewCoordinator';
import {
  AdjustmentPreviewEntry,
  MAX_EDITOR_HISTORY_STEPS
} from './IndexPageContracts';
import {
  EditorChromePageState,
  EditorPreviewPageState
} from './IndexPageState';

export interface EditorDocumentPageBridge {
  chrome: EditorChromePageState;
  preview: EditorPreviewPageState;
  getSession: () => EditorSession;
  setSession: (session: EditorSession) => void;
  getContext: () => common.Context | undefined;
  getDeviceType: () => 'pc' | 'pad' | 'unknown';
  saveSilently: () => Promise<void>;
}

/**
 * 编辑文档生命周期控制器。
 *
 * 撤销历史、自动保存、自由流转活动会话和异步预览都随“当前文档”变化，集中在此处可保证
 * 同一次会话发布只触发一套副作用。页面只保存 ArkUI 可观察的会话与展示状态。
 */
export class EditorDocumentPageController {
  private history: EditorHistoryController = new EditorHistoryController(MAX_EDITOR_HISTORY_STEPS);
  private previewCoordinator: EditorPreviewCoordinator = new EditorPreviewCoordinator();
  private autoSaveTimer: number = -1;

  dispose(): void {
    if (this.autoSaveTimer >= 0) {
      clearTimeout(this.autoSaveTimer);
      this.autoSaveTimer = -1;
    }
  }

  undo(bridge: EditorDocumentPageBridge): void {
    this.publishHistoryRestore(bridge, this.history.undo());
  }

  redo(bridge: EditorDocumentPageBridge): void {
    this.publishHistoryRestore(bridge, this.history.redo());
  }

  resetHistory(bridge: EditorDocumentPageBridge, session: EditorSession): void {
    this.history.reset(session);
    this.updateHistoryState(bridge);
  }

  pushHistory(bridge: EditorDocumentPageBridge, session: EditorSession): void {
    this.history.push(session);
    this.updateHistoryState(bridge);
  }

  latestHistory(): EditorSession | undefined {
    return this.history.latest();
  }

  historySnapshots(): EditorSession[] {
    return this.history.snapshotsForPersistence();
  }

  historyCursor(): number {
    return this.history.cursor();
  }

  replaceHistory(snapshots: EditorSession[], cursor: number, session: EditorSession): void {
    this.history.replaceAll(snapshots, cursor, session);
  }

  replaceCurrentHistory(session: EditorSession): void {
    this.history.replaceCurrent(session);
  }

  updateHistoryState(bridge: EditorDocumentPageBridge): void {
    bridge.chrome.canUndo = this.history.canUndo();
    bridge.chrome.canRedo = this.history.canRedo();
  }

  update(bridge: EditorDocumentPageBridge, nextSession: EditorSession, recordHistory: boolean = true): void {
    const currentSession = bridge.getSession();
    const viewportOnly = !recordHistory && nextSession.document === currentSession.document &&
      nextSession.selectedLayerId === currentSession.selectedLayerId &&
      nextSession.activeTool === currentSession.activeTool &&
      nextSession.activePanel === currentSession.activePanel;
    bridge.setSession(nextSession);
    // 双指缩放和平移只更新查看状态，不能重建历史、重置自动保存或启动像素任务。
    if (viewportOnly) return;
    ContinuationService.publishActiveSession(nextSession);
    if (recordHistory) this.pushHistory(bridge, nextSession);
    this.updateHistoryState(bridge);
    if (nextSession.dirty) this.scheduleAutoSave(bridge);
    if (this.hasStructuredLayers(nextSession)) {
      this.requestCanvasPreview(bridge, nextSession);
    } else {
      this.previewCoordinator.cancelCanvas(this.previewBridge(bridge));
    }
  }

  private scheduleAutoSave(bridge: EditorDocumentPageBridge): void {
    if (this.autoSaveTimer >= 0) clearTimeout(this.autoSaveTimer);
    this.autoSaveTimer = setTimeout(() => {
      this.autoSaveTimer = -1;
      if (bridge.getSession().dirty) void bridge.saveSilently();
    }, 1200);
  }

  private publishHistoryRestore(bridge: EditorDocumentPageBridge,
    restore: EditorHistoryRestore | undefined): void {
    if (restore === undefined) {
      bridge.chrome.editorStatusMessage = '历史记录索引越界';
      return;
    }
    bridge.setSession(restore.session);
    ContinuationService.publishActiveSession(restore.session);
    bridge.chrome.editorStatusMessage = `已回到历史记录 ${restore.index + 1}/${restore.total}`;
    this.updateHistoryState(bridge);
    this.requestAdjustmentPreview(bridge, 0);
    this.requestCanvasPreview(bridge, restore.session, 0, true);
  }

  private previewBridge(bridge: EditorDocumentPageBridge): EditorPreviewCoordinatorBridge {
    return {
      getSession: (): EditorSession => bridge.getSession(),
      getHostContext: (): common.Context | undefined => bridge.getContext(),
      getDeviceType: (): 'pc' | 'pad' | 'unknown' => bridge.getDeviceType(),
      onCanvasStale: (): void => { bridge.preview.canvasCompositePreviewStale = true; },
      onCanvasPublished: (uri: string): void => {
        bridge.preview.canvasCompositePreviewUri = uri;
        bridge.preview.canvasCompositePreviewStale = false;
      },
      onAdjustmentPublished: (result: AdjustmentPreviewResult, signature: string): void => {
        this.publishAdjustmentPreview(bridge, result, signature);
      },
      onAdjustmentRemoved: (layerId: string, removeFile: boolean): void => {
        this.publishAdjustmentPreviewRemoval(bridge, layerId, removeFile);
      },
      onStatusMessage: (message: string): void => { bridge.chrome.editorStatusMessage = message; }
    };
  }

  documentSignature(session: EditorSession): string {
    return EditorPreviewCoordinator.documentSignature(session);
  }

  hasStructuredLayers(session: EditorSession): boolean {
    return EditorPreviewCoordinator.hasStructuredLayers(session);
  }

  layerNeedsRasterPreview(layer: EditorLayer): boolean {
    return EditorPreviewCoordinator.needsRasterPreview(layer);
  }

  adjustmentSignature(session: EditorSession, layer: EditorLayer): string {
    return EditorPreviewCoordinator.adjustmentSignature(layer, session.document.documentVersion);
  }

  requestCanvasPreview(bridge: EditorDocumentPageBridge, session: EditorSession,
    delay: number = 160, force: boolean = false): void {
    this.previewCoordinator.requestCanvas(session, this.previewBridge(bridge), delay, force);
  }

  requestAdjustmentPreview(bridge: EditorDocumentPageBridge, delay: number = 120): void {
    this.previewCoordinator.requestFinalAdjustment(this.previewBridge(bridge), delay);
  }

  requestInteractivePreview(bridge: EditorDocumentPageBridge): void {
    this.previewCoordinator.requestInteractiveAdjustment(this.previewBridge(bridge));
  }

  private publishAdjustmentPreview(bridge: EditorDocumentPageBridge, result: AdjustmentPreviewResult,
    signature: string): void {
    const retained: AdjustmentPreviewEntry[] = [];
    for (let index = 0; index < bridge.preview.adjustmentPreviews.length; index += 1) {
      if (bridge.preview.adjustmentPreviews[index].layerId !== result.layerId) {
        retained.push(bridge.preview.adjustmentPreviews[index]);
      }
    }
    if (!result.usedOriginalSource && result.uri !== result.sourceUri) {
      retained.push({
        layerId: result.layerId,
        sourceUri: result.sourceUri,
        uri: result.uri,
        version: result.version,
        signature
      });
    }
    bridge.preview.adjustmentPreviews = retained;
    if (!result.usedOriginalSource) {
      const context = bridge.getContext();
      if (context !== undefined) {
        AdjustmentPreviewService.retainPublishedPreview(context, result.layerId, result.uri);
      }
    }
  }

  removeAdjustmentPreview(bridge: EditorDocumentPageBridge, layerId: string,
    removeFile: boolean = true): void {
    this.previewCoordinator.cancelAdjustment(layerId);
    this.publishAdjustmentPreviewRemoval(bridge, layerId, removeFile);
  }

  private publishAdjustmentPreviewRemoval(bridge: EditorDocumentPageBridge, layerId: string,
    removeFile: boolean): void {
    const retained: AdjustmentPreviewEntry[] = [];
    for (let index = 0; index < bridge.preview.adjustmentPreviews.length; index += 1) {
      if (bridge.preview.adjustmentPreviews[index].layerId !== layerId) {
        retained.push(bridge.preview.adjustmentPreviews[index]);
      }
    }
    bridge.preview.adjustmentPreviews = retained;
    if (removeFile) {
      const context = bridge.getContext();
      if (context !== undefined) AdjustmentPreviewService.invalidateLayer(context, layerId);
    }
  }
}
