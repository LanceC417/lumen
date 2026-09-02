import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { EditorLayer, EditorSession } from '../models/EditorSession';
import { ContinuationService } from '../services/continuation/ContinuationService';
import {
  EditorHistoryController,
  EditorHistoryRestore
} from '../services/editor/EditorHistoryController';
import { EditorSessionService } from '../services/editor/EditorSessionService';
import {
  identityLiveEffects,
  requiresEditorRasterDraft,
  resolveEditorCanvasInteractiveTransition,
  supportsEditorRealtimeGpuProxy
} from '../services/editor/EditorCanvasPresentationMath';
import { AdjustmentPipelineService } from '../services/render/AdjustmentPipelineService';
import {
  AdjustmentPreviewResult,
  AdjustmentPreviewService
} from '../services/render/AdjustmentPreviewService';
import {
  EditorPreviewCoordinator,
  EditorPreviewCoordinatorBridge
} from '../services/render/EditorPreviewCoordinator';
import { EditorHistogramService } from '../services/render/EditorHistogramService';
import {
  InteractiveHistogramSnapshot,
  transformInteractiveHistogram
} from '../services/render/InteractiveHistogramMath';
import {
  LandscapeEffectStrengths,
  landscapeEffectProxyStrength,
  landscapeEffectsFromRenderSignature
} from '../services/render/LandscapeEffectMath';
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
  autoSaveSuppressed: () => boolean;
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
  private histogramVersion: number = 0;
  private histogramTimer: number = -1;
  private pendingHistogramBridge: EditorDocumentPageBridge | undefined = undefined;
  private pendingHistogramSession: EditorSession | undefined = undefined;
  // 中性直方图按“素材 + 几何”保留一份小型 64 桶快照。重置所有时先同步恢复它，
  // 再后台复核警告遮罩，避免参数已经归零、图表却短暂停留在上一帧。
  private neutralHistogramCache: Map<string, InteractiveHistogramSnapshot> =
    new Map<string, InteractiveHistogramSnapshot>();
  private interactiveHistogramBase: InteractiveHistogramSnapshot | undefined = undefined;
  private interactiveHistogramTimer: number = -1;
  private interactiveSettleTimer: number = -1;
  // 像素参数拖动时只保留 latest-only 草稿，不把每个触点发布成 ArkUI 文档状态。
  // 预览协调器从这里读取最新草稿；松手后真正的 EditorSession 才成为唯一事实源。
  private interactiveDraftSession: EditorSession | undefined = undefined;
  private interactiveRevision: number = 0;

  dispose(bridge?: EditorDocumentPageBridge): void {
    if (this.autoSaveTimer >= 0) {
      clearTimeout(this.autoSaveTimer);
      this.autoSaveTimer = -1;
    }
    if (this.histogramTimer >= 0) {
      clearTimeout(this.histogramTimer);
      this.histogramTimer = -1;
    }
    this.pendingHistogramBridge = undefined;
    this.pendingHistogramSession = undefined;
    if (this.interactiveHistogramTimer >= 0) clearTimeout(this.interactiveHistogramTimer);
    if (this.interactiveSettleTimer >= 0) clearTimeout(this.interactiveSettleTimer);
    this.interactiveHistogramTimer = -1;
    this.interactiveSettleTimer = -1;
    this.interactiveHistogramBase = undefined;
    this.interactiveDraftSession = undefined;
    this.neutralHistogramCache.clear();
    this.histogramVersion += 1;
    this.previewCoordinator.dispose();
    if (bridge !== undefined) this.releaseAllAdjustmentPreviews(bridge);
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

  historyLength(): number {
    return this.history.length();
  }

  restoreHistoryAt(bridge: EditorDocumentPageBridge, index: number): void {
    this.publishHistoryRestore(bridge, this.history.restoreAt(index));
  }

  confirmHistoryBranch(bridge: EditorDocumentPageBridge): void {
    const removed = this.history.truncateFuture();
    if (removed > 0) {
      bridge.chrome.editorStatusMessage = `已从当前节点继续，移除 ${removed} 个未来步骤`;
      this.updateHistoryState(bridge);
    }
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
    const projectChanged = currentSession.document.projectId !== nextSession.document.projectId;
    const selectedSourceChanged = currentSession.selectedLayerId !== nextSession.selectedLayerId;
    const viewportOnly = !recordHistory && nextSession.document === currentSession.document &&
      nextSession.selectedLayerId === currentSession.selectedLayerId &&
      nextSession.activeTool === currentSession.activeTool &&
      nextSession.activePanel === currentSession.activePanel;
    const uncommittedPixelChange = !recordHistory && nextSession.document !== currentSession.document &&
      nextSession.selectedLayerId !== '' && nextSession.selectedLayerId === currentSession.selectedLayerId;
    if (projectChanged) {
      this.previewCoordinator.cancelAllAdjustments();
      this.releaseAllAdjustmentPreviews(bridge);
      this.neutralHistogramCache.clear();
      this.clearInteractiveAdjustment(bridge);
      this.cancelScheduledHistogram();
      this.histogramVersion += 1;
      this.clearWarningOverlays(bridge);
      this.clearHistogramData(bridge);
      bridge.preview.histogramBusy = false;
    }
    bridge.setSession(nextSession);
    if (selectedSourceChanged && !projectChanged) this.cancelInteractiveAdjustment(bridge);
    bridge.chrome.projectSavePhase = nextSession.dirty ? 'dirty' : 'saved';
    // 双指缩放和平移只更新查看状态，不能重建历史、重置自动保存或启动像素任务。
    if (viewportOnly) return;
    ContinuationService.publishActiveSession(nextSession);
    if (recordHistory) this.pushHistory(bridge, nextSession);
    this.updateHistoryState(bridge);
    if (nextSession.dirty && !bridge.autoSaveSuppressed()) this.scheduleAutoSave(bridge);
    if (this.requiresCompositeCanvas(nextSession)) {
      this.requestCanvasPreview(bridge, nextSession);
    } else {
      this.previewCoordinator.cancelCanvas(this.previewBridge(bridge));
      // 高频拖动由 interactiveAdjustment 状态提供 GPU 和轻量桶映射反馈；正式会话提交时仍处于
      // settling，不能再并行启动逐像素直方图，否则会与松手后的精确帧争抢 UI 线程。
      if (selectedSourceChanged || bridge.preview.histogramBins.length === 0) {
        this.cancelScheduledHistogram();
        this.requestHistogramForSession(bridge, nextSession, true);
      } else if (nextSession.document !== currentSession.document &&
        !bridge.preview.interactiveAdjustmentActive) {
        this.scheduleHistogramForSession(bridge, nextSession, uncommittedPixelChange ? 64 : 0);
      }
    }
  }

  /** 高频滑轨入口：真实草稿保留在控制器中，不将每个触点保存成项目或历史。 */
  previewInteractiveAdjustment(bridge: EditorDocumentPageBridge, controlId: string,
    baseValue: number, value: number, begin: boolean, draftSession?: EditorSession): void {
    const session = draftSession === undefined ? bridge.getSession() : draftSession;
    const selected = EditorPreviewCoordinator.selectedDisplayLayer(session);
    if (selected === undefined) return;
    const selectedLayerId = selected.id;
    if (begin || !bridge.preview.interactiveAdjustmentActive ||
      bridge.preview.interactiveAdjustmentLayerId !== selectedLayerId ||
      bridge.preview.interactiveAdjustmentControlId !== controlId) {
      // 只有真正开始一轮新手势时才抢占旧精确任务。不能在通用 update() 中取消：
      // 自动保存也会发布一份等价会话，曾因此在松手约 1 秒后误杀刚启动的最终帧。
      this.previewCoordinator.cancelAdjustment(selectedLayerId);
      this.clearInteractiveAdjustment(bridge);
      this.interactiveHistogramBase = this.histogramSnapshot(bridge.preview);
      bridge.preview.interactiveAdjustmentActive = true;
      bridge.preview.interactiveAdjustmentSettling = false;
      bridge.preview.interactiveAdjustmentLayerId = selectedLayerId;
      bridge.preview.interactiveAdjustmentControlId = controlId;
      bridge.preview.interactiveAdjustmentBaseValue = baseValue;
    }
    if (draftSession !== undefined) this.interactiveDraftSession = draftSession;
    bridge.preview.interactiveAdjustmentValue = value;
    let hasExactFrame = false;
    let renderedLandscape: LandscapeEffectStrengths | undefined = undefined;
    for (let index = 0; index < bridge.preview.adjustmentPreviews.length; index += 1) {
      const entry = bridge.preview.adjustmentPreviews[index];
      if (entry.layerId === selectedLayerId && entry.sourceUri === selected.assetUri) {
        hasExactFrame = true;
        renderedLandscape = landscapeEffectsFromRenderSignature(entry.signature);
        break;
      }
    }
    const rasterDraft = requiresEditorRasterDraft(controlId);
    const gpuProxy = supportsEditorRealtimeGpuProxy(controlId);
    const committedSelected = EditorPreviewCoordinator.selectedDisplayLayer(bridge.getSession());
    const proxyBase = committedSelected === undefined ? selected : committedSelected;
    const effects = gpuProxy ? resolveEditorCanvasInteractiveTransition(
      AdjustmentPipelineService.fromLayer(proxyBase),
      proxyBase.brightness === undefined ? 0 : proxyBase.brightness,
      controlId, bridge.preview.interactiveAdjustmentBaseValue, value, hasExactFrame
    ) : identityLiveEffects();
    const live = bridge.preview.canvasInteractiveState;
    live.layerId = selectedLayerId;
    live.draftLayer = draftSession === undefined ? undefined : selected;
    live.brightness = effects.brightness;
    live.contrast = effects.contrast;
    live.saturation = effects.saturation;
    live.blur = effects.blur;
    live.colorMatrix = effects.colorMatrix;
    live.glow = landscapeEffectProxyStrength(
      renderedLandscape === undefined ? 0 : renderedLandscape.glow,
      selected.glow === undefined ? 0 : selected.glow,
      renderedLandscape !== undefined
    );
    live.highlightBloom = landscapeEffectProxyStrength(
      renderedLandscape === undefined ? 0 : renderedLandscape.highlightBloom,
      selected.highlightBloom === undefined ? 0 : selected.highlightBloom,
      renderedLandscape !== undefined
    );
    live.gradientSmoothing = landscapeEffectProxyStrength(
      renderedLandscape === undefined ? 0 : renderedLandscape.gradientSmoothing,
      selected.gradientSmoothing === undefined ? 0 : selected.gradientSmoothing,
      renderedLandscape !== undefined
    );
    live.x = selected.x;
    live.y = selected.y;
    live.scaleX = selected.scaleX;
    live.scaleY = selected.scaleY;
    live.rotation = selected.rotation;
    if (controlId === 'layer-x') live.x = value;
    else if (controlId === 'layer-y') live.y = value;
    else if (controlId === 'layer-scale') {
      live.scaleX = value / 100;
      live.scaleY = value / 100;
    } else if (controlId === 'layer-rotation') live.rotation = value;
    live.active = true;
    if (!rasterDraft) this.scheduleInteractiveHistogram(bridge);
    if (draftSession !== undefined) {
      // GPU 代理先在当前触摸事件内跟手；latest-only 原生草稿随后用正式色调管线校准
      // 颜色和局部曲线。画布 Image 节点使用稳定 key 后，更新 PixelMap 不再卸载整棵
      // 子树，因此可以恢复全参数真实草稿而不会出现空白帧。交互档最长边覆盖 Pad 的
      // 实际画布像素，既不肉眼降质，也不会让每个 Moving 样本排队。
      if (this.requiresCompositeCanvas(session)) {
        this.requestCanvasPreview(bridge, session);
      } else if (rasterDraft) {
        this.requestInteractivePreview(bridge);
      }
    }
  }

  /** 切层/切色段是取消而非提交：旧像素任务与独立草稿都不能带入新的控件上下文。 */
  cancelInteractiveAdjustment(bridge: EditorDocumentPageBridge): void {
    if (!bridge.preview.interactiveAdjustmentActive) return;
    const layerId = bridge.preview.interactiveAdjustmentLayerId;
    this.previewCoordinator.cancelAdjustment(layerId);
    // 整画布旧文件可能已在发布草稿时被回收；不能保留已取消的成片并等待一次可能失败的恢复。
    if (this.interactiveDraftSession !== undefined && this.requiresCompositeCanvas(bridge.getSession())) {
      bridge.preview.canvasCompositePreviewUri = '';
    }
    this.clearInteractiveAdjustment(bridge);
    this.publishAdjustmentPreviewRemoval(bridge, layerId, false);
    if (this.requiresCompositeCanvas(bridge.getSession())) {
      this.requestCanvasPreview(bridge, bridge.getSession(), 0, true);
    } else {
      this.requestAdjustmentPreview(bridge, 0);
    }
  }

  /** 松手后保留最后完整帧，直到同一像素管线的新帧就绪，避免闪回原图或切换色调算法。 */
  settleInteractiveAdjustment(bridge: EditorDocumentPageBridge): void {
    if (!bridge.preview.interactiveAdjustmentActive) return;
    const revision = this.interactiveRevision;
    if (bridge.preview.interactiveAdjustmentControlId === 'layer-opacity' ||
      bridge.preview.interactiveAdjustmentControlId === 'layer-crop') {
      bridge.preview.interactiveAdjustmentSettling = true;
      setTimeout(() => {
        if (revision !== this.interactiveRevision) return;
        this.clearInteractiveAdjustment(bridge);
        this.requestCanvasPreview(bridge, bridge.getSession(), 0, true);
      }, 0);
      return;
    }
    const needsRasterFrame = this.interactiveDraftSession !== undefined;
    const selected = EditorPreviewCoordinator.selectedDisplayLayer(bridge.getSession());
    if (selected !== undefined && !EditorPreviewCoordinator.needsRasterPreview(selected) &&
      this.interactiveDraftSession === undefined) {
      this.clearInteractiveAdjustment(bridge);
      this.publishAdjustmentPreviewRemoval(bridge, selected.id, true);
      this.requestHistogramForSession(bridge, bridge.getSession(), true);
      return;
    }
    bridge.preview.interactiveAdjustmentSettling = true;
    // ArkUI 会在当前输入事件结束后发布新的 @State 会话。把最终任务放到下一事件周期，
    // 避免 End 回调同栈读取到旧图层并重复生成上一帧；Coordinator 会继续合并重复请求。
    setTimeout(() => {
      if (revision === this.interactiveRevision && bridge.preview.interactiveAdjustmentActive &&
        bridge.preview.interactiveAdjustmentSettling) {
        // 当前输入事件结束后 @State 会话才稳定可见；此时再释放交互草稿并启动最终帧。
        this.interactiveDraftSession = undefined;
        const compositeRequired = this.requiresCompositeCanvas(bridge.getSession());
        if (compositeRequired) {
          this.requestCanvasPreview(bridge, bridge.getSession(), 0, true);
        } else if (needsRasterFrame) {
          // 任意像素调整松手后都先发布一张正式管线的可见分辨率帧，再后台精确化。
          // GPU 代理只覆盖触点到这张帧之间的几十毫秒，不能让用户等待 2K PNG 才看到真实结果。
          this.previewCoordinator.requestFastThenFinalAdjustment(this.previewBridge(bridge));
        } else {
          this.requestAdjustmentPreview(bridge, 0);
        }
      }
    }, 0);
    if (this.interactiveSettleTimer >= 0) clearTimeout(this.interactiveSettleTimer);
    this.interactiveSettleTimer = setTimeout(() => {
      this.interactiveSettleTimer = -1;
      if (!bridge.preview.interactiveAdjustmentActive ||
        !bridge.preview.interactiveAdjustmentSettling) return;
      // 慢设备上绝不能因精确帧尚未完成而撤销已经可见的 GPU 反馈，否则画面会闪回旧值。
      // 这里只更新说明并继续等待：再次 request 会把仍在途的任务标成 pendingFinal，完成后重复渲染。
      bridge.chrome.editorStatusMessage = '调整已实时显示，正在精确化预览';
    }, 8000);
  }

  private scheduleInteractiveHistogram(bridge: EditorDocumentPageBridge): void {
    if (this.interactiveHistogramTimer >= 0 || this.interactiveHistogramBase === undefined) return;
    this.interactiveHistogramTimer = setTimeout(() => {
      this.interactiveHistogramTimer = -1;
      const base = this.interactiveHistogramBase;
      if (base === undefined || !bridge.preview.interactiveAdjustmentActive) return;
      const result = transformInteractiveHistogram(
        base,
        bridge.preview.interactiveAdjustmentControlId,
        bridge.preview.interactiveAdjustmentBaseValue,
        bridge.preview.interactiveAdjustmentValue
      );
      bridge.preview.histogramBins = result.bins;
      bridge.preview.histogramRedBins = result.redBins;
      bridge.preview.histogramGreenBins = result.greenBins;
      bridge.preview.histogramBlueBins = result.blueBins;
      bridge.preview.histogramRedMean = result.redMean;
      bridge.preview.histogramGreenMean = result.greenMean;
      bridge.preview.histogramBlueMean = result.blueMean;
      bridge.preview.histogramShadowClipping = result.shadowClippingRatio;
      bridge.preview.histogramHighlightClipping = result.highlightClippingRatio;
    }, 100);
  }

  private histogramSnapshot(preview: EditorPreviewPageState): InteractiveHistogramSnapshot {
    return {
      bins: preview.histogramBins.slice(),
      redBins: preview.histogramRedBins.slice(),
      greenBins: preview.histogramGreenBins.slice(),
      blueBins: preview.histogramBlueBins.slice(),
      redMean: preview.histogramRedMean,
      greenMean: preview.histogramGreenMean,
      blueMean: preview.histogramBlueMean,
      shadowClippingRatio: preview.histogramShadowClipping,
      highlightClippingRatio: preview.histogramHighlightClipping
    };
  }

  private clearInteractiveAdjustment(bridge: EditorDocumentPageBridge): void {
    this.interactiveRevision += 1;
    if (this.interactiveHistogramTimer >= 0) clearTimeout(this.interactiveHistogramTimer);
    if (this.interactiveSettleTimer >= 0) clearTimeout(this.interactiveSettleTimer);
    this.interactiveHistogramTimer = -1;
    this.interactiveSettleTimer = -1;
    this.interactiveHistogramBase = undefined;
    this.interactiveDraftSession = undefined;
    bridge.preview.interactiveAdjustmentActive = false;
    bridge.preview.interactiveAdjustmentSettling = false;
    bridge.preview.interactiveAdjustmentLayerId = '';
    bridge.preview.interactiveAdjustmentControlId = '';
    bridge.preview.interactiveAdjustmentBaseValue = 0;
    bridge.preview.interactiveAdjustmentValue = 0;
    const live = bridge.preview.canvasInteractiveState;
    live.active = false;
    live.layerId = '';
    live.draftLayer = undefined;
    live.brightness = 1;
    live.contrast = 1;
    live.saturation = 1;
    live.blur = 0;
    live.glow = 0;
    live.highlightBloom = 0;
    live.gradientSmoothing = 0;
    live.x = 0;
    live.y = 0;
    live.scaleX = 1;
    live.scaleY = 1;
    live.rotation = 0;
    live.colorMatrix = [
      1, 0, 0, 0, 0,
      0, 1, 0, 0, 0,
      0, 0, 1, 0, 0,
      0, 0, 0, 1, 0
    ];
  }

  private scheduleAutoSave(bridge: EditorDocumentPageBridge): void {
    if (this.autoSaveTimer >= 0) clearTimeout(this.autoSaveTimer);
    this.autoSaveTimer = setTimeout(() => {
      this.autoSaveTimer = -1;
      if (bridge.getSession().dirty && !bridge.autoSaveSuppressed()) void bridge.saveSilently();
    }, 1200);
  }

  private publishHistoryRestore(bridge: EditorDocumentPageBridge,
    restore: EditorHistoryRestore | undefined): void {
    if (restore === undefined) {
      bridge.chrome.editorStatusMessage = '历史记录索引越界';
      return;
    }
    // 历史快照中的 dirty 只记录它当时是否已保存，不能代表当前磁盘仍是该版本。
    // 任意撤销/重做都会改变当前文档，必须重新标脏并覆盖持久项目，否则重启会回到撤销前画面。
    const restoredSession = EditorSessionService.cloneSession(restore.session);
    this.clearInteractiveAdjustment(bridge);
    restoredSession.dirty = true;
    bridge.setSession(restoredSession);
    bridge.chrome.projectSavePhase = 'dirty';
    ContinuationService.publishActiveSession(restoredSession);
    bridge.chrome.editorStatusMessage = `已回到历史记录 ${restore.index + 1}/${restore.total}`;
    this.updateHistoryState(bridge);
    if (!bridge.autoSaveSuppressed()) this.scheduleAutoSave(bridge);
    this.requestAdjustmentPreview(bridge, 0);
    this.requestCanvasPreview(bridge, restoredSession, 0, true);
    this.requestHistogramForSession(bridge, restoredSession, true);
  }

  private previewBridge(bridge: EditorDocumentPageBridge): EditorPreviewCoordinatorBridge {
    return {
      getSession: (): EditorSession => this.interactiveDraftSession === undefined
        ? bridge.getSession() : this.interactiveDraftSession,
      getHostContext: (): common.Context | undefined => bridge.getContext(),
      getDeviceType: (): 'pc' | 'pad' | 'unknown' => bridge.getDeviceType(),
      isRasterGestureActive: (layerId: string): boolean => bridge.preview.interactiveAdjustmentActive &&
        !bridge.preview.interactiveAdjustmentSettling && bridge.preview.interactiveAdjustmentLayerId === layerId &&
        requiresEditorRasterDraft(bridge.preview.interactiveAdjustmentControlId),
      onCanvasStale: (): void => { bridge.preview.canvasCompositePreviewStale = true; },
      onCanvasStateChanged: (phase, message): void => {
        bridge.preview.canvasPreviewPhase = phase;
        bridge.preview.canvasPreviewMessage = message;
      },
      onCanvasPublished: (uri: string): void => {
        bridge.preview.canvasCompositePreviewUri = uri;
        bridge.preview.canvasCompositePreviewStale = false;
        this.requestHistogram(bridge, uri);
      },
      onAdjustmentPublished: (result: AdjustmentPreviewResult, signature: string,
        renderedLayer: EditorLayer): void => {
        this.publishAdjustmentPreview(bridge, result, signature, renderedLayer);
      },
      onAdjustmentRemoved: (layerId: string, removeFile: boolean): void => {
        if (bridge.preview.interactiveAdjustmentSettling &&
          bridge.preview.interactiveAdjustmentLayerId === layerId) this.clearInteractiveAdjustment(bridge);
        this.publishAdjustmentPreviewRemoval(bridge, layerId, removeFile);
        this.requestHistogramForSession(bridge, bridge.getSession());
      },
      onStatusMessage: (message: string): void => { bridge.chrome.editorStatusMessage = message; }
    };
  }

  documentSignature(session: EditorSession): string {
    return EditorPreviewCoordinator.documentSignature(session);
  }

  requiresCompositeCanvas(session: EditorSession): boolean {
    return EditorPreviewCoordinator.requiresCompositeCanvas(session);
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

  cancelCanvasPreview(bridge: EditorDocumentPageBridge): void {
    this.previewCoordinator.cancelCanvas(this.previewBridge(bridge), 'cancelled');
  }

  requestAdjustmentPreview(bridge: EditorDocumentPageBridge, delay: number = 120): void {
    this.previewCoordinator.requestFinalAdjustment(this.previewBridge(bridge), delay);
  }

  requestInteractivePreview(bridge: EditorDocumentPageBridge): void {
    this.previewCoordinator.requestInteractiveAdjustment(this.previewBridge(bridge));
  }

  resetAdjustmentSectionPreview(bridge: EditorDocumentPageBridge, layerId: string,
    resetSession: EditorSession): boolean {
    this.clearInteractiveAdjustment(bridge);
    this.cancelScheduledHistogram();
    this.previewCoordinator.cancelAdjustment(layerId);
    const selected = EditorPreviewCoordinator.selectedDisplayLayer(resetSession);
    if (selected === undefined || !EditorPreviewCoordinator.needsRasterPreview(selected)) {
      this.resetNeutralAdjustmentPreview(bridge, layerId, resetSession);
      return false;
    }
    // 仍有其他像素调整时不能直接退回原图；先生成真实低延迟帧，再后台精确化。
    this.previewCoordinator.requestFastThenFinalAdjustment(this.previewBridge(bridge));
    bridge.chrome.editorStatusMessage = '正在还原光学校正';
    return true;
  }

  /** 中性重置必须同步撤下旧精确帧，不能等待 @State 发布后再反查会话。 */
  resetNeutralAdjustmentPreview(bridge: EditorDocumentPageBridge, layerId: string,
    resetSession: EditorSession): void {
    this.clearInteractiveAdjustment(bridge);
    this.cancelScheduledHistogram();
    this.previewCoordinator.cancelAdjustment(layerId);
    this.publishAdjustmentPreviewRemoval(bridge, layerId, true);
    // 警告 PNG 属于上一份参数结果，必须和旧精确帧在同一个同步事务中撤下。
    this.clearWarningOverlays(bridge);
    const selected = EditorPreviewCoordinator.selectedDisplayLayer(resetSession);
    if (selected !== undefined) {
      const displayUri = selected.displayAssetUri === undefined ? '' : selected.displayAssetUri.trim();
      const uri = displayUri === '' ? selected.assetUri : displayUri;
      const cached = this.neutralHistogramCache.get(this.neutralHistogramKey(uri, selected));
      if (cached !== undefined) this.publishHistogramSnapshot(bridge, cached);
    }
    this.requestHistogramForSession(bridge, resetSession, true);
  }

  private cancelScheduledHistogram(): void {
    if (this.histogramTimer >= 0) {
      clearTimeout(this.histogramTimer);
      this.histogramTimer = -1;
    }
    this.pendingHistogramBridge = undefined;
    this.pendingHistogramSession = undefined;
  }

  private scheduleHistogramForSession(bridge: EditorDocumentPageBridge, session: EditorSession,
    delay: number): void {
    this.pendingHistogramBridge = bridge;
    this.pendingHistogramSession = session;
    if (this.histogramTimer >= 0) return;
    this.histogramTimer = setTimeout(() => {
      this.histogramTimer = -1;
      const pendingBridge = this.pendingHistogramBridge;
      const pendingSession = this.pendingHistogramSession;
      this.pendingHistogramBridge = undefined;
      this.pendingHistogramSession = undefined;
      if (pendingBridge !== undefined && pendingSession !== undefined) {
        this.requestHistogramForSession(pendingBridge, pendingSession, false);
      }
    }, Math.max(0, delay));
  }

  private requestHistogramForSession(bridge: EditorDocumentPageBridge, session: EditorSession,
    updateWarnings: boolean = true): void {
    const selected = EditorPreviewCoordinator.selectedDisplayLayer(session);
    if (selected === undefined || selected.type === 'RAW') {
      // 新页面没有可采样照片时也必须推进版本，禁止旧照片异步结果重新写回。
      this.histogramVersion += 1;
      this.cancelScheduledHistogram();
      this.clearWarningOverlays(bridge);
      this.clearHistogramData(bridge);
      bridge.preview.histogramBusy = false;
      return;
    }
    const displayUri = selected.displayAssetUri === undefined ? '' : selected.displayAssetUri.trim();
    this.requestHistogram(
      bridge,
      displayUri === '' ? selected.assetUri : displayUri,
      selected,
      updateWarnings
    );
  }

  private requestHistogram(bridge: EditorDocumentPageBridge, uri: string,
    layer?: EditorLayer, updateWarnings: boolean = true): void {
    if (uri.trim() === '') return;
    const neutralKey = layer !== undefined && AdjustmentPipelineService.isNeutral(layer)
      ? this.neutralHistogramKey(uri, layer) : '';
    this.histogramVersion += 1;
    const version = this.histogramVersion;
    bridge.preview.histogramBusy = true;
    const context = updateWarnings ? bridge.getContext() : undefined;
    void EditorHistogramService.create(uri, context, layer).then((result) => {
      if (version !== this.histogramVersion) {
        this.replaceWarningOverlay(result.shadowWarningUri, '');
        this.replaceWarningOverlay(result.highlightWarningUri, '');
        return;
      }
      if (neutralKey !== '') this.rememberNeutralHistogram(neutralKey, result);
      if (updateWarnings) {
        this.replaceWarningOverlay(bridge.preview.histogramShadowWarningUri, result.shadowWarningUri);
        this.replaceWarningOverlay(bridge.preview.histogramHighlightWarningUri, result.highlightWarningUri);
      }
      bridge.preview.histogramBins = result.bins;
      bridge.preview.histogramRedBins = result.redBins;
      bridge.preview.histogramGreenBins = result.greenBins;
      bridge.preview.histogramBlueBins = result.blueBins;
      bridge.preview.histogramRedMean = result.redMean;
      bridge.preview.histogramGreenMean = result.greenMean;
      bridge.preview.histogramBlueMean = result.blueMean;
      bridge.preview.histogramShadowClipping = result.shadowClippingRatio;
      bridge.preview.histogramHighlightClipping = result.highlightClippingRatio;
      if (updateWarnings) {
        bridge.preview.histogramShadowWarningUri = result.shadowWarningUri;
        bridge.preview.histogramHighlightWarningUri = result.highlightWarningUri;
      }
      bridge.preview.histogramBusy = false;
    }).catch((_error: Error) => {
      if (version !== this.histogramVersion) return;
      // 实时采样失败时保留上一份有效图形；完整刷新失败才清空，避免拖动中闪白。
      if (updateWarnings) {
        this.clearWarningOverlays(bridge);
        this.clearHistogramData(bridge);
      }
      bridge.preview.histogramBusy = false;
    });
  }

  private clearHistogramData(bridge: EditorDocumentPageBridge): void {
    bridge.preview.histogramBins = [];
    bridge.preview.histogramRedBins = [];
    bridge.preview.histogramGreenBins = [];
    bridge.preview.histogramBlueBins = [];
    bridge.preview.histogramRedMean = 0;
    bridge.preview.histogramGreenMean = 0;
    bridge.preview.histogramBlueMean = 0;
    bridge.preview.histogramShadowClipping = 0;
    bridge.preview.histogramHighlightClipping = 0;
  }

  private neutralHistogramKey(uri: string, layer: EditorLayer): string {
    let geometry = '';
    try { geometry = JSON.stringify(layer.geometry); } catch (_error) {}
    return `${uri.trim()}|${geometry}`;
  }

  private rememberNeutralHistogram(key: string, result: InteractiveHistogramSnapshot): void {
    // 项目内实际只会命中少数素材/裁切组合；仍设置硬上限，避免长时间编辑无限增长。
    if (!this.neutralHistogramCache.has(key) && this.neutralHistogramCache.size >= 12) {
      const oldest = this.neutralHistogramCache.keys().next();
      if (!oldest.done) this.neutralHistogramCache.delete(oldest.value);
    }
    this.neutralHistogramCache.set(key, {
      bins: result.bins.slice(),
      redBins: result.redBins.slice(),
      greenBins: result.greenBins.slice(),
      blueBins: result.blueBins.slice(),
      redMean: result.redMean,
      greenMean: result.greenMean,
      blueMean: result.blueMean,
      shadowClippingRatio: result.shadowClippingRatio,
      highlightClippingRatio: result.highlightClippingRatio
    });
  }

  private publishHistogramSnapshot(bridge: EditorDocumentPageBridge,
    snapshot: InteractiveHistogramSnapshot): void {
    bridge.preview.histogramBins = snapshot.bins.slice();
    bridge.preview.histogramRedBins = snapshot.redBins.slice();
    bridge.preview.histogramGreenBins = snapshot.greenBins.slice();
    bridge.preview.histogramBlueBins = snapshot.blueBins.slice();
    bridge.preview.histogramRedMean = snapshot.redMean;
    bridge.preview.histogramGreenMean = snapshot.greenMean;
    bridge.preview.histogramBlueMean = snapshot.blueMean;
    bridge.preview.histogramShadowClipping = snapshot.shadowClippingRatio;
    bridge.preview.histogramHighlightClipping = snapshot.highlightClippingRatio;
  }

  private clearWarningOverlays(bridge: EditorDocumentPageBridge): void {
    this.replaceWarningOverlay(bridge.preview.histogramShadowWarningUri, '');
    this.replaceWarningOverlay(bridge.preview.histogramHighlightWarningUri, '');
    bridge.preview.histogramShadowWarningUri = '';
    bridge.preview.histogramHighlightWarningUri = '';
  }

  private replaceWarningOverlay(previous: string, next: string): void {
    if (previous === '' || previous === next) return;
    try {
      if (fileIo.accessSync(previous)) fileIo.unlinkSync(previous);
    } catch (_error) {}
  }

  private publishAdjustmentPreview(bridge: EditorDocumentPageBridge, result: AdjustmentPreviewResult,
    signature: string, renderedLayer?: EditorLayer): void {
    const retained: AdjustmentPreviewEntry[] = [];
    for (let index = 0; index < bridge.preview.adjustmentPreviews.length; index += 1) {
      const entry = bridge.preview.adjustmentPreviews[index];
      if (entry.layerId !== result.layerId) {
        retained.push(entry);
      } else if (entry.pixelMap !== undefined && entry.pixelMap !== result.pixelMap) {
        EditorDocumentPageController.releasePixelMapLater(entry.pixelMap);
      }
    }
    if (!result.usedOriginalSource && (result.pixelMap !== undefined || result.uri !== result.sourceUri)) {
      retained.push({
        layerId: result.layerId,
        sourceUri: result.sourceUri,
        uri: result.uri,
        pixelMap: result.pixelMap,
        frameKey: result.frameKey,
        version: result.version,
        width: result.width,
        height: result.height,
        signature,
        histogram: result.histogram
      });
    }
    bridge.preview.adjustmentPreviews = retained;
    if (bridge.preview.interactiveAdjustmentActive && bridge.preview.interactiveAdjustmentSettling &&
      bridge.preview.interactiveAdjustmentLayerId === result.layerId) {
      this.clearInteractiveAdjustment(bridge);
      bridge.chrome.editorStatusMessage = '';
    } else if (bridge.preview.interactiveAdjustmentActive &&
      bridge.preview.interactiveAdjustmentLayerId === result.layerId) {
      // 真实帧可能略落后于触点。上屏时把 GPU 增量改为“已渲染值 -> 当前触点值”，
      // 防止把完整手势增量再次叠在新帧上；触点停住时会严格回到单位效果。
      const controlId = bridge.preview.interactiveAdjustmentControlId;
      const live = bridge.preview.canvasInteractiveState;
      if (renderedLayer !== undefined && supportsEditorRealtimeGpuProxy(controlId)) {
        const renderedValue = this.interactiveControlValue(
          renderedLayer, controlId, bridge.preview.interactiveAdjustmentBaseValue
        );
        bridge.preview.interactiveAdjustmentBaseValue = renderedValue;
        const effects = resolveEditorCanvasInteractiveTransition(
          AdjustmentPipelineService.fromLayer(renderedLayer),
          renderedLayer.brightness === undefined ? 0 : renderedLayer.brightness,
          controlId,
          renderedValue,
          bridge.preview.interactiveAdjustmentValue,
          true
        );
        live.brightness = effects.brightness;
        live.contrast = effects.contrast;
        live.saturation = effects.saturation;
        live.blur = effects.blur;
        live.colorMatrix = effects.colorMatrix;
      }
      if (renderedLayer !== undefined) {
        const targetLayer = EditorPreviewCoordinator.selectedDisplayLayer(
          this.interactiveDraftSession === undefined ? bridge.getSession() : this.interactiveDraftSession
        );
        if (targetLayer !== undefined) {
          live.glow = landscapeEffectProxyStrength(
            renderedLayer.glow === undefined ? 0 : renderedLayer.glow,
            targetLayer.glow === undefined ? 0 : targetLayer.glow,
            true
          );
          live.highlightBloom = landscapeEffectProxyStrength(
            renderedLayer.highlightBloom === undefined ? 0 : renderedLayer.highlightBloom,
            targetLayer.highlightBloom === undefined ? 0 : targetLayer.highlightBloom,
            true
          );
          live.gradientSmoothing = landscapeEffectProxyStrength(
            renderedLayer.gradientSmoothing === undefined ? 0 : renderedLayer.gradientSmoothing,
            targetLayer.gradientSmoothing === undefined ? 0 : targetLayer.gradientSmoothing,
            true
          );
        }
      }
    }
    if (!result.usedOriginalSource && result.uri !== '') {
      const context = bridge.getContext();
      if (context !== undefined) {
        AdjustmentPreviewService.retainPublishedPreview(context, result.layerId, result.uri);
      }
    }
    // 中性结果返回的是无损原片，但画布仍显示已经定向的显示代理；直方图必须与画面同源。
    if (result.usedOriginalSource) {
      const selected = EditorPreviewCoordinator.selectedDisplayLayer(bridge.getSession());
      const displayUri = selected === undefined || selected.displayAssetUri === undefined
        ? '' : selected.displayAssetUri.trim();
      // 完成的帧可能落后于触点；不能重新套用当前草稿的非零参数。
      this.requestHistogram(bridge, displayUri === '' ? result.uri : displayUri);
    } else if (result.histogram !== undefined) {
      this.histogramVersion += 1;
      bridge.preview.histogramBins = result.histogram.bins;
      bridge.preview.histogramRedBins = result.histogram.redBins;
      bridge.preview.histogramGreenBins = result.histogram.greenBins;
      bridge.preview.histogramBlueBins = result.histogram.blueBins;
      bridge.preview.histogramRedMean = result.histogram.redMean;
      bridge.preview.histogramGreenMean = result.histogram.greenMean;
      bridge.preview.histogramBlueMean = result.histogram.blueMean;
      bridge.preview.histogramShadowClipping = result.histogram.shadowClippingRatio;
      bridge.preview.histogramHighlightClipping = result.histogram.highlightClippingRatio;
      bridge.preview.histogramBusy = false;
      if (bridge.chrome.showShadowClippingWarning || bridge.chrome.showHighlightClippingWarning) {
        this.requestHistogram(bridge, result.uri);
      }
    } else {
      this.requestHistogram(bridge, result.uri);
    }
  }

  /** 从实际完成渲染的快照读取控件值，作为下一段即时增量的可信基线。 */
  private interactiveControlValue(layer: EditorLayer, controlId: string, fallback: number): number {
    if (controlId === 'brightness') return layer.brightness === undefined ? 0 : layer.brightness;
    const adjustments = AdjustmentPipelineService.fromLayer(layer);
    if (controlId === 'exposure') return adjustments.exposure;
    if (controlId === 'contrast') return adjustments.contrast;
    if (controlId === 'highlights') return adjustments.highlights;
    if (controlId === 'shadows') return adjustments.shadows;
    if (controlId === 'whites') return adjustments.whites;
    if (controlId === 'blacks') return adjustments.blacks;
    if (controlId === 'temperature') return adjustments.temperature;
    if (controlId === 'tint') return adjustments.tint;
    if (controlId === 'vibrance') return adjustments.vibrance;
    if (controlId === 'saturation') return adjustments.saturation;
    if (controlId === 'texture') return adjustments.texture;
    if (controlId === 'clarity') return adjustments.clarity;
    if (controlId === 'dehaze') return adjustments.dehaze;
    if (controlId === 'sharpening') return adjustments.sharpening;
    if (controlId === 'noise-reduction') return adjustments.noiseReduction;
    return fallback;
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
      const entry = bridge.preview.adjustmentPreviews[index];
      if (entry.layerId !== layerId) {
        retained.push(entry);
      } else if (entry.pixelMap !== undefined) {
        EditorDocumentPageController.releasePixelMapLater(entry.pixelMap);
      }
    }
    bridge.preview.adjustmentPreviews = retained;
    if (removeFile) {
      const context = bridge.getContext();
      if (context !== undefined) AdjustmentPreviewService.invalidateLayer(context, layerId);
    }
  }

  private static releasePixelMapLater(pixelMap: image.PixelMap): void {
    setTimeout(() => {
      try { void pixelMap.release(); } catch (_error) {}
    }, 480);
  }

  private releaseAllAdjustmentPreviews(bridge: EditorDocumentPageBridge): void {
    for (let index = 0; index < bridge.preview.adjustmentPreviews.length; index += 1) {
      const pixelMap = bridge.preview.adjustmentPreviews[index].pixelMap;
      if (pixelMap !== undefined) EditorDocumentPageController.releasePixelMapLater(pixelMap);
    }
    bridge.preview.adjustmentPreviews = [];
  }
}
