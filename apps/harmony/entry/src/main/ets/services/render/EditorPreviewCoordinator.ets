import { common } from '@kit.AbilityKit';
import { EditorLayer, EditorSession } from '../../models/EditorSession';
import {
  ADJUSTMENT_LAYER_TYPE,
  buildLayerHierarchy,
  collectEffectivelyVisibleLayerIndexes,
  GROUP_LAYER_TYPE
} from '../editor/LayerStructureMath';
import { EditorSessionService } from '../editor/EditorSessionService';
import { GeometryPipelineService } from './GeometryPipelineService';
import { AdjustmentPipelineService } from './AdjustmentPipelineService';
import {
  AdjustmentPreviewError,
  AdjustmentPreviewResult,
  AdjustmentPreviewService,
  AdjustmentPreviewToken
} from './AdjustmentPreviewService';
import {
  CanvasCompositePreviewError,
  CanvasCompositePreviewService,
  CanvasCompositePreviewToken
} from './CanvasCompositePreviewService';

export type EditorPreviewDeviceType = 'pc' | 'pad' | 'unknown';

/**
 * 协调器与页面之间的最小桥接面。
 *
 * 协调器拥有计时器、取消令牌和 latest-only 状态；页面只提供当前会话/Context，
 * 并接收最终可展示结果。这样新增预览策略不需要理解 Index 的数百个 UI 字段。
 */
export interface EditorPreviewCoordinatorBridge {
  getSession: () => EditorSession;
  getHostContext: () => common.Context | undefined;
  getDeviceType: () => EditorPreviewDeviceType;
  onCanvasStale: () => void;
  onCanvasPublished: (uri: string) => void;
  onAdjustmentPublished: (result: AdjustmentPreviewResult, signature: string) => void;
  onAdjustmentRemoved: (layerId: string, removeFile: boolean) => void;
  onStatusMessage: (message: string) => void;
}

/**
 * 编辑器交互预览调度器。
 *
 * - 全画布合成只处理组、调整图层和剪贴结构；普通单图层由 ArkUI 常驻 Image 代理。
 * - 调整预览同一图层始终只有一个任务在途，拖动期间折叠成最新 720px 请求。
 * - 松手后的最终帧恢复为 Pad 2048px，避免多轮调整后预览逐渐模糊。
 *
 * 此类不保存 ArkUI 状态，也不决定界面文案布局，因此可以安全地由页面长期持有。
 */
export class EditorPreviewCoordinator {
  private adjustmentTimer: number = -1;
  private geometryTimer: number = -1;
  private adjustmentVersion: number = 0;
  private adjustmentTokens: Map<string, AdjustmentPreviewToken> = new Map<string, AdjustmentPreviewToken>();
  private adjustmentLongestEdges: Map<string, number> = new Map<string, number>();
  private pendingInteractive: boolean = false;
  private pendingFinal: boolean = false;
  private canvasTimer: number = -1;
  private canvasVersion: number = 0;
  private canvasToken: CanvasCompositePreviewToken | undefined = undefined;
  private canvasSignature: string = '';

  static documentSignature(session: EditorSession): string {
    try {
      return JSON.stringify(session.document);
    } catch (_error) {
      return `${session.document.projectId}-${session.document.layers.length}-${session.document.documentVersion}`;
    }
  }

  static adjustmentSignature(layer: EditorLayer, documentVersion: number): string {
    try {
      return JSON.stringify({
        assetUri: layer.assetUri,
        displayAssetUri: layer.displayAssetUri,
        exposure: layer.exposure,
        brightness: layer.brightness,
        contrast: layer.contrast,
        temperature: layer.temperature,
        tint: layer.tint,
        saturation: layer.saturation,
        adjustments: layer.adjustments,
        geometry: layer.geometry,
        lut: layer.lut,
        maskUri: layer.maskUri,
        maskEnabled: layer.maskEnabled,
        maskInverted: layer.maskInverted,
        maskDensity: layer.maskDensity
      });
    } catch (_error) {
      return `${layer.id}-${documentVersion}`;
    }
  }

  static hasStructuredLayers(session: EditorSession): boolean {
    for (let index = 0; index < session.document.layers.length; index += 1) {
      const layer = session.document.layers[index];
      if (layer.type === GROUP_LAYER_TYPE || layer.type === ADJUSTMENT_LAYER_TYPE || layer.clipToBelow === true) {
        return true;
      }
    }
    return false;
  }

  static needsRasterPreview(layer: EditorLayer): boolean {
    return AdjustmentPipelineService.requiresRasterPreview(layer) ||
      !GeometryPipelineService.isNeutral(layer.geometry);
  }

  /** 普通图层链路切回常驻 Image 时，立即取消无意义的整画布任务。 */
  cancelCanvas(bridge: EditorPreviewCoordinatorBridge): void {
    if (this.canvasTimer >= 0) {
      clearTimeout(this.canvasTimer);
      this.canvasTimer = -1;
    }
    if (this.canvasToken !== undefined) {
      CanvasCompositePreviewService.cancel(this.canvasToken);
      this.canvasToken = undefined;
    }
    bridge.onCanvasStale();
  }

  requestCanvas(
    session: EditorSession,
    bridge: EditorPreviewCoordinatorBridge,
    delay: number = 160,
    force: boolean = false
  ): void {
    if (!EditorPreviewCoordinator.hasStructuredLayers(session)) {
      this.cancelCanvas(bridge);
      return;
    }
    const signature = EditorPreviewCoordinator.documentSignature(session);
    if (!force && signature === this.canvasSignature) return;
    this.canvasSignature = signature;
    bridge.onCanvasStale();
    if (this.canvasTimer >= 0) clearTimeout(this.canvasTimer);
    if (this.canvasToken !== undefined) CanvasCompositePreviewService.cancel(this.canvasToken);
    this.canvasVersion += 1;
    const token = CanvasCompositePreviewService.createToken(this.canvasVersion);
    const snapshot = EditorSessionService.cloneSession(session);
    this.canvasToken = token;
    const effectiveDelay = bridge.getDeviceType() === 'pad' ? Math.max(520, delay) : Math.max(0, delay);
    this.canvasTimer = setTimeout(() => {
      this.canvasTimer = -1;
      void this.renderCanvas(snapshot, token, bridge);
    }, effectiveDelay);
  }

  requestFinalAdjustment(bridge: EditorPreviewCoordinatorBridge, delay: number = 120): void {
    if (this.adjustmentTimer >= 0) {
      clearTimeout(this.adjustmentTimer);
      this.adjustmentTimer = -1;
    }
    if (this.geometryTimer >= 0) {
      clearTimeout(this.geometryTimer);
      this.geometryTimer = -1;
    }
    const session = bridge.getSession();
    const selectedLayer = EditorPreviewCoordinator.selectedLayer(session);
    if (selectedLayer === undefined || !EditorPreviewCoordinator.needsRasterPreview(selectedLayer)) {
      this.pendingInteractive = false;
      this.pendingFinal = false;
      if (selectedLayer !== undefined) bridge.onAdjustmentRemoved(selectedLayer.id, false);
      return;
    }
    if (this.adjustmentTokens.get(selectedLayer.id) !== undefined) {
      this.pendingInteractive = false;
      this.pendingFinal = true;
      return;
    }
    this.pendingInteractive = false;
    this.pendingFinal = true;
    const effectiveDelay = bridge.getDeviceType() === 'pad' ? Math.max(80, delay) : Math.max(0, delay);
    this.adjustmentTimer = setTimeout(() => {
      this.adjustmentTimer = -1;
      this.pendingFinal = false;
      void this.renderAdjustment(bridge);
    }, effectiveDelay);
  }

  requestInteractiveAdjustment(bridge: EditorPreviewCoordinatorBridge): void {
    const selectedLayer = EditorPreviewCoordinator.selectedLayer(bridge.getSession());
    if (selectedLayer === undefined || !EditorPreviewCoordinator.needsRasterPreview(selectedLayer)) return;
    if (this.adjustmentTimer >= 0) {
      clearTimeout(this.adjustmentTimer);
      this.adjustmentTimer = -1;
    }
    if (this.geometryTimer >= 0) {
      this.pendingInteractive = true;
      return;
    }
    const runningToken = this.adjustmentTokens.get(selectedLayer.id);
    if (runningToken !== undefined && !runningToken.cancelled) {
      const runningLongestEdge = this.adjustmentLongestEdges.get(selectedLayer.id);
      if (runningLongestEdge === 0 || runningLongestEdge === undefined) {
        AdjustmentPreviewService.cancel(runningToken);
        this.adjustmentTokens.delete(selectedLayer.id);
        this.adjustmentLongestEdges.delete(selectedLayer.id);
      } else {
        this.pendingInteractive = true;
        return;
      }
    }
    this.pendingInteractive = true;
    this.geometryTimer = setTimeout(() => {
      this.geometryTimer = -1;
      this.pendingInteractive = false;
      void this.renderAdjustment(bridge, 720);
    }, 140);
  }

  cancelAdjustment(layerId: string): void {
    const token = this.adjustmentTokens.get(layerId);
    if (token !== undefined) {
      AdjustmentPreviewService.cancel(token);
      this.adjustmentTokens.delete(layerId);
      this.adjustmentLongestEdges.delete(layerId);
    }
  }

  private async renderCanvas(
    snapshot: EditorSession,
    token: CanvasCompositePreviewToken,
    bridge: EditorPreviewCoordinatorBridge
  ): Promise<void> {
    if (EditorPreviewCoordinator.hasVisibleRaw(snapshot)) return;
    const hostContext = bridge.getHostContext();
    if (hostContext === undefined) return;
    try {
      const targetWidth = bridge.getDeviceType() === 'pad' ? 540 : 900;
      const result = await CanvasCompositePreviewService.render(hostContext, snapshot, targetWidth, token);
      if (token.cancelled || this.canvasToken !== token || result.version !== this.canvasVersion) return;
      bridge.onCanvasPublished(result.uri);
    } catch (error) {
      const previewError = error as CanvasCompositePreviewError;
      if (previewError.code === 'CANCELLED' || previewError.code === 'STALE_REQUEST') return;
      if (EditorPreviewCoordinator.hasStructuredLayers(snapshot) && this.canvasToken === token) {
        bridge.onStatusMessage(`画布预览暂不可用：${previewError.message}`);
      }
    }
  }

  private async renderAdjustment(
    bridge: EditorPreviewCoordinatorBridge,
    interactiveLongestEdge: number = 0
  ): Promise<void> {
    const session = bridge.getSession();
    const layer = EditorPreviewCoordinator.selectedLayer(session);
    if (layer === undefined || layer.assetUri.trim() === '' || !EditorPreviewCoordinator.needsRasterPreview(layer)) {
      return;
    }
    const layerId = layer.id;
    const hostContext = bridge.getHostContext();
    if (hostContext === undefined) return;
    if (this.adjustmentTokens.get(layerId) !== undefined) {
      if (interactiveLongestEdge > 0) this.pendingInteractive = true;
      else this.pendingFinal = true;
      return;
    }
    const renderSignature = EditorPreviewCoordinator.adjustmentSignature(
      layer, session.document.documentVersion);
    this.adjustmentVersion += 1;
    const token = AdjustmentPreviewService.createToken(this.adjustmentVersion);
    this.adjustmentTokens.set(layerId, token);
    this.adjustmentLongestEdges.set(layerId, interactiveLongestEdge);
    try {
      const longestEdge = interactiveLongestEdge > 0
        ? interactiveLongestEdge : (bridge.getDeviceType() === 'pad' ? 2048 : 2560);
      const result = await AdjustmentPreviewService.render(hostContext, layer, longestEdge, token);
      if (token.cancelled || this.adjustmentTokens.get(layerId) !== token) return;
      const currentSession = bridge.getSession();
      const currentLayer = EditorPreviewCoordinator.layerById(currentSession, layerId);
      if (currentLayer !== undefined && EditorPreviewCoordinator.adjustmentSignature(
        currentLayer, currentSession.document.documentVersion) === renderSignature) {
        bridge.onAdjustmentPublished(result, renderSignature);
      } else if (!this.pendingFinal) {
        this.pendingInteractive = true;
      }
    } catch (error) {
      const previewError = error as AdjustmentPreviewError;
      if (previewError.code !== 'CANCELLED' && previewError.code !== 'STALE_REQUEST') {
        bridge.onStatusMessage(previewError.message === '' ? '无法刷新精调预览' : previewError.message);
      }
    } finally {
      if (this.adjustmentTokens.get(layerId) === token) {
        this.adjustmentTokens.delete(layerId);
        this.adjustmentLongestEdges.delete(layerId);
      }
      if (bridge.getSession().selectedLayerId === layerId && this.pendingFinal) {
        this.pendingFinal = false;
        this.requestFinalAdjustment(bridge, 0);
      } else if (bridge.getSession().selectedLayerId === layerId && this.pendingInteractive) {
        this.pendingInteractive = false;
        this.requestInteractiveAdjustment(bridge);
      }
    }
  }

  private static selectedLayer(session: EditorSession): EditorLayer | undefined {
    return EditorPreviewCoordinator.layerById(session, session.selectedLayerId);
  }

  private static layerById(session: EditorSession, layerId: string): EditorLayer | undefined {
    for (let index = 0; index < session.document.layers.length; index += 1) {
      if (session.document.layers[index].id === layerId) return session.document.layers[index];
    }
    return undefined;
  }

  private static hasVisibleRaw(session: EditorSession): boolean {
    const hierarchy = buildLayerHierarchy(session.document.layers);
    if (!hierarchy.valid) return false;
    const visibleIndexes = collectEffectivelyVisibleLayerIndexes(session.document.layers, hierarchy);
    for (let index = 0; index < visibleIndexes.length; index += 1) {
      if (session.document.layers[visibleIndexes[index]].type === 'RAW') return true;
    }
    return false;
  }
}
