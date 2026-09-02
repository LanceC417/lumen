import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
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
  AdjustmentPreviewRenderPolicy,
  AdjustmentPreviewResult,
  AdjustmentPreviewService,
  AdjustmentPreviewToken
} from './AdjustmentPreviewService';
import {
  AdjustmentRenderProfile,
  resolveAdjustmentRenderProfile
} from './AdjustmentRenderPolicy';
import {
  CanvasCompositePreviewError,
  CanvasCompositePreviewService,
  CanvasCompositePreviewToken
} from './CanvasCompositePreviewService';

// 应用 hilog domain 必须落在 0x0000..0xFFFF；超出范围会被系统静默丢弃。
const PREVIEW_LOG_DOMAIN: number = 0x57C1;
const PREVIEW_LOG_TAG: string = 'LumenPreview';

export type EditorPreviewDeviceType = 'pc' | 'pad' | 'unknown';
export type EditorCanvasPreviewPhase =
  'idle' | 'resolvingSource' | 'renderingPreview' | 'ready' | 'failed' | 'cancelled';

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
  /** 仅同一仍在拖动的真实像素手势允许展示已完成的较早草稿；松手后严格匹配提交签名。 */
  isRasterGestureActive?: (layerId: string) => boolean;
  onCanvasStale: () => void;
  onCanvasStateChanged: (phase: EditorCanvasPreviewPhase, message: string) => void;
  onCanvasPublished: (uri: string) => void;
  onAdjustmentPublished: (result: AdjustmentPreviewResult, signature: string,
    renderedLayer: EditorLayer) => void;
  onAdjustmentRemoved: (layerId: string, removeFile: boolean) => void;
  onStatusMessage: (message: string) => void;
}

/**
 * 编辑器交互预览调度器。
 *
 * - 旧工作域只有组、调整图层和剪贴结构使用全画布；F16 项目无论层数都必须走
 *   与导出相同的完整画布执行器，不能让单图层预览回退到旧 RGBA8 调整服务。
 * - 调整预览同一图层始终只有一个任务在途，拖动期间按交互策略折叠成最新请求。
 * - 松手后的 Pad 最终帧使用 2048px：与实际编辑画布像素密度匹配，同时避免 6MP
 *   逐像素任务长时间占用 TaskPool；原图和导出始终保持原始分辨率。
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
  private pendingInteractiveBridge: EditorPreviewCoordinatorBridge | undefined = undefined;
  private pendingFinalBridge: EditorPreviewCoordinatorBridge | undefined = undefined;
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

  static adjustmentSignature(layer: EditorLayer, _documentVersion: number): string {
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
        glow: layer.glow,
        highlightBloom: layer.highlightBloom,
        gradientSmoothing: layer.gradientSmoothing,
        adjustments: layer.adjustments,
        geometry: layer.geometry,
        lut: layer.lut,
        maskUri: layer.maskUri,
        maskEnabled: layer.maskEnabled,
        maskInverted: layer.maskInverted,
        maskDensity: layer.maskDensity
      });
    } catch (_error) {
      // documentVersion 会在自动保存时递增，但保存本身没有改变任何像素参数。
      // 精确帧只由图层源和渲染参数决定，不能因此把刚完成的裁切帧误判为过期。
      return `${layer.id}-${layer.assetUri}-${layer.displayAssetUri === undefined ? '' : layer.displayAssetUri}`;
    }
  }

  private static canvasRenderSignature(session: EditorSession): string {
    // 正文保存会递增 documentVersion；它、选区和项目名称均不改变画布像素，不能抢占在途合成。
    return JSON.stringify({
      projectId: session.document.projectId,
      width: session.document.width,
      height: session.document.height,
      colorProfile: session.document.colorProfile,
      colorPipeline: session.document.colorPipeline,
      layers: session.document.layers
    });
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

  static requiresCompositeCanvas(session: EditorSession): boolean {
    return EditorPreviewCoordinator.hasStructuredLayers(session) ||
      session.document.colorPipeline?.mode === 'LINEAR_REC2020_F16';
  }

  static needsRasterPreview(layer: EditorLayer): boolean {
    return AdjustmentPipelineService.requiresRasterPreview(layer) ||
      !GeometryPipelineService.isNeutral(layer.geometry);
  }

  static selectedDisplayLayer(session: EditorSession): EditorLayer | undefined {
    const selected = EditorPreviewCoordinator.selectedLayer(session);
    if (selected !== undefined && selected.assetUri.trim() !== '') return selected;
    for (let index = session.document.layers.length - 1; index >= 0; index -= 1) {
      const layer = session.document.layers[index];
      if (layer.visible && layer.assetUri.trim() !== '') return layer;
    }
    return undefined;
  }

  /** 普通图层链路切回常驻 Image 时，立即取消无意义的整画布任务。 */
  cancelCanvas(bridge: EditorPreviewCoordinatorBridge,
    phase: EditorCanvasPreviewPhase = 'idle'): void {
    if (this.canvasTimer >= 0) {
      clearTimeout(this.canvasTimer);
      this.canvasTimer = -1;
    }
    if (this.canvasToken !== undefined) {
      CanvasCompositePreviewService.cancel(this.canvasToken);
      this.canvasToken = undefined;
    }
    // 取消后同一文档仍允许重试，签名只去重有效的在途或已发布结果。
    this.canvasSignature = '';
    bridge.onCanvasStale();
    bridge.onCanvasStateChanged(phase, phase === 'cancelled' ? '已取消合成预览，可随时重试' : '');
  }

  requestCanvas(
    session: EditorSession,
    bridge: EditorPreviewCoordinatorBridge,
    delay: number = 160,
    force: boolean = false
  ): void {
    if (!EditorPreviewCoordinator.requiresCompositeCanvas(session)) {
      this.cancelCanvas(bridge);
      return;
    }
    const signature = EditorPreviewCoordinator.canvasRenderSignature(session);
    if (!force && signature === this.canvasSignature) return;
    this.canvasSignature = signature;
    bridge.onCanvasStale();
    bridge.onCanvasStateChanged('resolvingSource', '正在准备照片');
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
    if (EditorPreviewCoordinator.requiresCompositeCanvas(session)) {
      const selected = EditorPreviewCoordinator.selectedLayer(session);
      if (selected !== undefined) {
        this.cancelAdjustment(selected.id);
        bridge.onAdjustmentRemoved(selected.id, false);
      }
      this.requestCanvas(session, bridge, delay, true);
      return;
    }
    const selectedLayer = EditorPreviewCoordinator.selectedLayer(session);
    hilog.info(PREVIEW_LOG_DOMAIN, PREVIEW_LOG_TAG, 'final request layer=%{public}s exposure=%{public}s',
      selectedLayer === undefined ? 'none' : selectedLayer.id,
      selectedLayer === undefined ? 'none' : String(selectedLayer.exposure));
    if (selectedLayer === undefined || !EditorPreviewCoordinator.needsRasterPreview(selectedLayer)) {
      this.pendingInteractive = false;
      this.pendingFinal = false;
      this.pendingInteractiveBridge = undefined;
      this.pendingFinalBridge = undefined;
      if (selectedLayer !== undefined) {
        // “重置所有”必须立即撤下旧精确帧，并抢占仍在后台计算的旧参数任务。
        // 否则任务虽会在签名检查处丢弃，画布在此之前却一直停留在重置前的效果。
        this.cancelAdjustment(selectedLayer.id);
        bridge.onAdjustmentRemoved(selectedLayer.id, false);
      }
      return;
    }
    if (this.adjustmentTokens.get(selectedLayer.id) !== undefined) {
      this.pendingInteractive = false;
      this.pendingInteractiveBridge = undefined;
      this.pendingFinal = true;
      this.pendingFinalBridge = bridge;
      return;
    }
    this.pendingInteractive = false;
    this.pendingInteractiveBridge = undefined;
    this.pendingFinal = true;
    this.pendingFinalBridge = bridge;
    const profile = resolveAdjustmentRenderProfile(bridge.getDeviceType(), 'settled');
    const effectiveDelay = Math.max(profile.debounceMs, delay);
    this.adjustmentTimer = setTimeout(() => {
      this.adjustmentTimer = -1;
      this.pendingFinal = false;
      this.pendingFinalBridge = undefined;
      hilog.info(PREVIEW_LOG_DOMAIN, PREVIEW_LOG_TAG, 'final timer fired');
      void this.renderAdjustment(bridge);
    }, effectiveDelay);
  }

  requestInteractiveAdjustment(bridge: EditorPreviewCoordinatorBridge): void {
    const selectedLayer = EditorPreviewCoordinator.selectedLayer(bridge.getSession());
    // 草稿拖回零值也必须发布中性结果，否则画面会一直保留上一张非中性草稿。
    if (selectedLayer === undefined || selectedLayer.assetUri.trim() === '') return;
    this.pendingInteractiveBridge = bridge;
    this.pendingFinal = false;
    this.pendingFinalBridge = undefined;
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
    const profile = resolveAdjustmentRenderProfile(bridge.getDeviceType(), 'interactive');
    this.geometryTimer = setTimeout(() => {
      this.geometryTimer = -1;
      const latestBridge = this.pendingInteractiveBridge === undefined ? bridge : this.pendingInteractiveBridge;
      this.pendingInteractive = false;
      this.pendingInteractiveBridge = undefined;
      void this.renderAdjustment(latestBridge, profile.longestEdge);
    }, profile.debounceMs);
  }

  /**
   * 分组重置可能仍保留其他需要像素管线的调整。先发布一张有界、低延迟的
   * 真实帧，然后自动精确化；不能让数值已归零时画布还等待 2048px 最终帧。
   */
  requestFastThenFinalAdjustment(bridge: EditorPreviewCoordinatorBridge): void {
    const selectedLayer = EditorPreviewCoordinator.selectedLayer(bridge.getSession());
    if (selectedLayer === undefined || !EditorPreviewCoordinator.needsRasterPreview(selectedLayer)) {
      this.requestFinalAdjustment(bridge, 0);
      return;
    }
    this.cancelAdjustment(selectedLayer.id);
    this.pendingFinal = true;
    this.pendingFinalBridge = bridge;
    const profile = resolveAdjustmentRenderProfile(bridge.getDeviceType(), 'interactive');
    void this.renderAdjustment(bridge, profile.longestEdge);
  }

  cancelAdjustment(layerId: string): void {
    if (this.adjustmentTimer >= 0) {
      clearTimeout(this.adjustmentTimer);
      this.adjustmentTimer = -1;
    }
    if (this.geometryTimer >= 0) {
      clearTimeout(this.geometryTimer);
      this.geometryTimer = -1;
    }
    this.pendingInteractive = false;
    this.pendingFinal = false;
    this.pendingInteractiveBridge = undefined;
    this.pendingFinalBridge = undefined;
    const token = this.adjustmentTokens.get(layerId);
    if (token !== undefined) {
      AdjustmentPreviewService.cancel(token);
      this.adjustmentTokens.delete(layerId);
      this.adjustmentLongestEdges.delete(layerId);
    }
  }

  /** 页面切换或销毁时抢占全部在途精确帧，避免旧项目继续占用 TaskPool 与原生内存。 */
  cancelAllAdjustments(): void {
    if (this.adjustmentTimer >= 0) clearTimeout(this.adjustmentTimer);
    if (this.geometryTimer >= 0) clearTimeout(this.geometryTimer);
    this.adjustmentTimer = -1;
    this.geometryTimer = -1;
    this.pendingInteractive = false;
    this.pendingFinal = false;
    this.pendingInteractiveBridge = undefined;
    this.pendingFinalBridge = undefined;
    this.adjustmentTokens.forEach((token: AdjustmentPreviewToken) => {
      AdjustmentPreviewService.cancel(token);
    });
    this.adjustmentTokens.clear();
    this.adjustmentLongestEdges.clear();
  }

  dispose(): void {
    this.cancelAllAdjustments();
    if (this.canvasTimer >= 0) clearTimeout(this.canvasTimer);
    this.canvasTimer = -1;
    if (this.canvasToken !== undefined) CanvasCompositePreviewService.cancel(this.canvasToken);
    this.canvasToken = undefined;
  }

  private async renderCanvas(
    snapshot: EditorSession,
    token: CanvasCompositePreviewToken,
    bridge: EditorPreviewCoordinatorBridge
  ): Promise<void> {
    if (EditorPreviewCoordinator.hasVisibleRaw(snapshot)) {
      if (this.canvasToken === token) {
        bridge.onCanvasStateChanged('failed', '当前 RAW 图层的中性预览尚未就绪，请等待显影预览完成');
        this.canvasSignature = '';
        this.canvasToken = undefined;
      }
      return;
    }
    const hostContext = bridge.getHostContext();
    if (hostContext === undefined) {
      if (this.canvasToken === token) {
        bridge.onCanvasStateChanged('failed', '无法访问应用文件，请返回首页后重试');
        this.canvasSignature = '';
        this.canvasToken = undefined;
      }
      return;
    }
    try {
      bridge.onCanvasStateChanged('renderingPreview', '正在生成合成预览');
      // 新建画布和多图层工程在 2.8K Pad 上的主视区通常超过 1000px。
      // 1200px 预览可避免文字和边缘明显发虚，完尺寸导出仍走独立管线。
      const targetWidth = bridge.getDeviceType() === 'pad' ? 1200 : 1600;
      const result = await CanvasCompositePreviewService.render(hostContext, snapshot, targetWidth, token);
      if (token.cancelled || this.canvasToken !== token || result.version !== this.canvasVersion) {
        CanvasCompositePreviewService.discardUnpublishedPreview(result);
        return;
      }
      bridge.onCanvasPublished(result.uri);
      CanvasCompositePreviewService.retainPublishedPreview(hostContext, result.uri);
      bridge.onCanvasStateChanged('ready', '');
    } catch (error) {
      const previewError = error as CanvasCompositePreviewError;
      if (this.canvasToken === token) this.canvasSignature = '';
      if (previewError.code === 'CANCELLED' || previewError.code === 'STALE_REQUEST') return;
      if (EditorPreviewCoordinator.requiresCompositeCanvas(snapshot) && this.canvasToken === token) {
        const message = EditorPreviewCoordinator.canvasFailureMessage(previewError.message);
        bridge.onCanvasStateChanged('failed', message);
        bridge.onStatusMessage(`画布预览暂不可用：${message}`);
      }
    } finally {
      if (this.canvasToken === token) this.canvasToken = undefined;
    }
  }

  private async renderAdjustment(
    bridge: EditorPreviewCoordinatorBridge,
    interactiveLongestEdge: number = 0
  ): Promise<void> {
    const session = bridge.getSession();
    const layer = EditorPreviewCoordinator.selectedLayer(session);
    if (layer === undefined || layer.assetUri.trim() === '' ||
      (interactiveLongestEdge <= 0 && !EditorPreviewCoordinator.needsRasterPreview(layer))) {
      return;
    }
    const layerId = layer.id;
    const hostContext = bridge.getHostContext();
    if (hostContext === undefined) return;
    if (this.adjustmentTokens.get(layerId) !== undefined) {
      if (interactiveLongestEdge > 0) {
        this.pendingInteractive = true;
        this.pendingInteractiveBridge = bridge;
      } else {
        this.pendingFinal = true;
        this.pendingFinalBridge = bridge;
      }
      return;
    }
    const renderSignature = EditorPreviewCoordinator.adjustmentSignature(
      layer, session.document.documentVersion);
    const renderProjectId = session.document.projectId;
    const logAdjustments = AdjustmentPipelineService.fromLayer(layer);
    hilog.info(PREVIEW_LOG_DOMAIN, PREVIEW_LOG_TAG,
      'render start exposure=%{public}s contrast=%{public}s edge=%{public}d',
      String(logAdjustments.exposure), String(logAdjustments.contrast), interactiveLongestEdge);
    this.adjustmentVersion += 1;
    const token = AdjustmentPreviewService.createToken(this.adjustmentVersion);
    this.adjustmentTokens.set(layerId, token);
    this.adjustmentLongestEdges.set(layerId, interactiveLongestEdge);
    try {
      const profile = resolveAdjustmentRenderProfile(
        bridge.getDeviceType(), interactiveLongestEdge > 0 ? 'interactive' : 'settled'
      );
      const longestEdge = interactiveLongestEdge > 0 ? interactiveLongestEdge : profile.longestEdge;
      const result = await AdjustmentPreviewService.render(
        hostContext, layer, longestEdge, token,
        EditorPreviewCoordinator.previewPriority(session, layer, profile),
        interactiveLongestEdge > 0
      );
      hilog.info(PREVIEW_LOG_DOMAIN, PREVIEW_LOG_TAG,
        'render completed exposure=%{public}s contrast=%{public}s size=%{public}dx%{public}d',
        String(logAdjustments.exposure), String(logAdjustments.contrast), result.width, result.height);
      if (token.cancelled || this.adjustmentTokens.get(layerId) !== token) {
        await EditorPreviewCoordinator.releaseResult(result);
        return;
      }
      const latestBridge = this.pendingFinalBridge === undefined
        ? (this.pendingInteractiveBridge === undefined ? bridge : this.pendingInteractiveBridge)
        : this.pendingFinalBridge;
      const currentSession = latestBridge.getSession();
      const currentLayer = EditorPreviewCoordinator.layerById(currentSession, layerId);
      const currentSignature = currentLayer === undefined ? '' : EditorPreviewCoordinator.adjustmentSignature(
        currentLayer, currentSession.document.documentVersion);
      const sameTarget = currentSession.document.projectId === renderProjectId &&
        currentSession.selectedLayerId === layerId && currentLayer !== undefined &&
        currentLayer.assetUri === layer.assetUri && currentLayer.displayAssetUri === layer.displayAssetUri;
      // 手指持续移动会快于像素渲染。如果每张稍早的完整草稿都丢弃，画面会一直
      // 冻结到松手。只在页面明确确认同一真实手势仍在进行时发布完成帧，队列保留
      // 最新值继续计算；新手势取消令牌、松手 pendingFinal、项目/源变化均禁止此例外。
      const canPublishMovingDraft = sameTarget && interactiveLongestEdge > 0 && !this.pendingFinal &&
        latestBridge.isRasterGestureActive !== undefined && latestBridge.isRasterGestureActive(layerId);
      if (sameTarget && (currentSignature === renderSignature || canPublishMovingDraft)) {
        hilog.info(PREVIEW_LOG_DOMAIN, PREVIEW_LOG_TAG,
          'publish exact exposure=%{public}s contrast=%{public}s uri=%{public}s',
          String(logAdjustments.exposure), String(logAdjustments.contrast), result.uri);
        latestBridge.onAdjustmentPublished(result, renderSignature, layer);
      } else if (!this.pendingFinal) {
        hilog.warn(PREVIEW_LOG_DOMAIN, PREVIEW_LOG_TAG,
          'discard stale exact renderedExposure=%{public}s currentExposure=%{public}s',
          String(layer.exposure), currentLayer === undefined ? 'none' : String(currentLayer.exposure));
        this.pendingInteractive = true;
        this.pendingInteractiveBridge = latestBridge;
        await EditorPreviewCoordinator.releaseResult(result);
      } else {
        await EditorPreviewCoordinator.releaseResult(result);
      }
    } catch (error) {
      // 新手势会主动抢占上一帧。即使平台把 TaskPool 取消异常原样抛出，
      // 已取消或已被替换的令牌也属于正常状态，绝不能显示成用户错误。
      if (token.cancelled || this.adjustmentTokens.get(layerId) !== token) return;
      const previewError = error as AdjustmentPreviewError;
      hilog.error(PREVIEW_LOG_DOMAIN, PREVIEW_LOG_TAG, 'render failed code=%{public}s message=%{public}s',
        previewError.code, previewError.message);
      if (previewError.code !== 'CANCELLED' && previewError.code !== 'STALE_REQUEST') {
        bridge.onStatusMessage(previewError.message === '' ? '无法刷新精调预览' : previewError.message);
      }
    } finally {
      if (this.adjustmentTokens.get(layerId) === token) {
        this.adjustmentTokens.delete(layerId);
        this.adjustmentLongestEdges.delete(layerId);
        // 取消后的旧 Promise 仍会进入 finally，但它不再拥有队列。只有当前令牌
        // 可以消费待办；待办使用最新请求方的会话桥，不能把旧草稿当成松手提交。
        if (this.pendingFinal && this.pendingFinalBridge !== undefined) {
          const finalBridge = this.pendingFinalBridge;
          if (finalBridge.getSession().selectedLayerId === layerId) {
            this.pendingFinal = false;
            this.pendingFinalBridge = undefined;
            this.requestFinalAdjustment(finalBridge, 0);
          }
        } else if (this.pendingInteractive && this.pendingInteractiveBridge !== undefined) {
          const interactiveBridge = this.pendingInteractiveBridge;
          if (interactiveBridge.getSession().selectedLayerId === layerId) {
            this.pendingInteractive = false;
            this.pendingInteractiveBridge = undefined;
            this.requestInteractiveAdjustment(interactiveBridge);
          }
        }
      }
    }
  }

  private static selectedLayer(session: EditorSession): EditorLayer | undefined {
    return EditorPreviewCoordinator.layerById(session, session.selectedLayerId);
  }

  /** 当前缩放/平移中心优先生成，完整帧仍在同一次任务中补齐。 */
  private static previewPriority(session: EditorSession,
    layer: EditorLayer, profile: AdjustmentRenderProfile): AdjustmentPreviewRenderPolicy {
    const zoom = Math.max(0.25, session.viewport.zoom);
    const width = Math.max(1, layer.width);
    const height = Math.max(1, layer.height);
    const policy: AdjustmentPreviewRenderPolicy = {
      priorityCenterX: Math.max(0, Math.min(1, 0.5 - session.viewport.offsetX / width / zoom)),
      priorityCenterY: Math.max(0, Math.min(1, 0.5 - session.viewport.offsetY / height / zoom)),
      tileSize: profile.tileSize
    };
    return policy;
  }

  private static async releaseResult(result: AdjustmentPreviewResult): Promise<void> {
    AdjustmentPreviewService.discardUnpublishedPreview(result);
    if (result.pixelMap === undefined) return;
    try { await result.pixelMap.release(); } catch (_error) {}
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
      const layer = session.document.layers[visibleIndexes[index]];
      // RAW 原片不能直接进入合成管线，但 LibRaw 生成的中性显示代理可以。
      // 只拦截真正还没有显示像素的 RAW，不再把已就绪的 RAW 图层永久判为不兼容。
      if (layer.type === 'RAW' && (layer.displayAssetUri === undefined || layer.displayAssetUri.trim() === '')) {
        return true;
      }
    }
    return false;
  }

  private static canvasFailureMessage(technicalMessage: string): string {
    if (technicalMessage.includes('色彩空间') || technicalMessage.includes('ColorSpace')) {
      return '设备暂时无法确认照片的色彩配置。原图和项目不会被修改，请重试。';
    }
    if (technicalMessage.includes('内存') || technicalMessage.includes('memory')) {
      return '照片较大，暂时无法生成完整预览。原图和项目不会被修改。';
    }
    return technicalMessage.trim() === ''
      ? '暂时无法生成完整预览。原图和项目不会被修改。'
      : '暂时无法生成完整预览。原图和项目不会被修改，请重试。';
  }
}
