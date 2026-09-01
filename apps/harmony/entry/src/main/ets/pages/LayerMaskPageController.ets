import { common } from '@kit.AbilityKit';
import {
  LumenLayerMaskAction,
  LumenLayerMaskParameterId
} from '../components/LumenLayerMaskDialog';
import { EditorLayer, EditorSession } from '../models/EditorSession';
import { LayerMaskGradientEdit } from '../models/LayerMaskGradientEditMath';
import { editorBrushPressure } from '../services/editor/EditorInputPolicy';
import {
  LinearGradientMaskSpec,
  MaskBrushPoint,
  MaskSize,
  RadialGradientMaskSpec
} from '../models/LayerMaskContracts';
import {
  LayerMaskPlacement,
  layerMaskPlacementHasExtent,
  linearGradientSpecFromPlacement,
  normalizeLayerMaskPlacement,
  radialGradientSpecFromPlacement
} from '../services/editor/LayerMaskPlacementMath';
import { EditorSessionService } from '../services/editor/EditorSessionService';
import {
  LayerMaskController,
  LayerMaskControllerBridge
} from '../services/editor/LayerMaskController';
import {
  ADJUSTMENT_LAYER_TYPE,
  GROUP_LAYER_TYPE
} from '../services/editor/LayerStructureMath';
import {
  EditorChromePageState,
  EditorPreviewPageState,
  LayerMaskPageState
} from './IndexPageState';
import { EditorPageQuery } from './EditorPageQuery';

export interface LayerMaskPageBridge {
  state: LayerMaskPageState;
  chrome: EditorChromePageState;
  preview: EditorPreviewPageState;
  getContext: () => common.Context | undefined;
  getSession: () => EditorSession;
  gateMaskTools: () => boolean;
  updateSession: (session: EditorSession, recordHistory?: boolean) => void;
  removeAdjustmentPreview: (layerId: string) => void;
  requestAdjustmentPreview: (delay?: number) => void;
  requestCanvasPreview: (session: EditorSession) => void;
  pushHistory: (session: EditorSession) => void;
}

/** 图层蒙版工具控制器，统一持有服务实例、语义任务和当前笔触缓存。 */
export class LayerMaskPageController {
  private brushPoints: MaskBrushPoint[] = [];
  private controller: LayerMaskController = new LayerMaskController();
  private placementSnapshot: LayerMaskPlacement | undefined = undefined;
  private draggingGradientHandle: string = '';
  private gradientBaseMaskUri: string = '';
  private multiTouchActive: boolean = false;

  semanticRunning(): boolean {
    return this.controller.semanticRunning();
  }

  private preferredMaskSize(bridge: LayerMaskPageBridge): MaskSize {
    const session = bridge.getSession();
    const layer = EditorPageQuery.selectedMaskLayer(session);
    if (layer !== undefined && layer.maskWidth !== undefined && layer.maskHeight !== undefined) {
      return { width: layer.maskWidth, height: layer.maskHeight };
    }
    let width = layer?.rasterWidth === undefined ? 900 : layer.rasterWidth;
    let height = layer?.rasterHeight === undefined ? 600 : layer.rasterHeight;
    const imported = session.document.importedAsset;
    if (layer !== undefined && layer.assetUri === imported.uri &&
      imported.pixelWidth !== undefined && imported.pixelHeight !== undefined) {
      width = imported.pixelWidth;
      height = imported.pixelHeight;
    }
    const scale = Math.min(1, 1600 / Math.max(width, height));
    return { width: Math.max(1, Math.round(width * scale)), height: Math.max(1, Math.round(height * scale)) };
  }

  private serviceBridge(bridge: LayerMaskPageBridge): LayerMaskControllerBridge {
    return {
      getContext: (): common.Context | undefined => bridge.getContext(),
      getSession: (): EditorSession => bridge.getSession(),
      getSelectedLayer: (): EditorLayer | undefined => EditorPageQuery.selectedMaskLayer(bridge.getSession()),
      getLayer: (layerId: string): EditorLayer | undefined => EditorPageQuery.layer(bridge.getSession(), layerId),
      getPreferredMaskSize: (): MaskSize => this.preferredMaskSize(bridge),
      getSettings: () => ({
        combineMode: bridge.state.layerMaskCombineMode,
        paintMode: bridge.state.layerMaskPaintMode,
        brushRadius: bridge.state.layerMaskBrushRadius,
        brushHardness: bridge.state.layerMaskBrushHardness,
        brushFlow: bridge.state.layerMaskBrushFlow,
        luminanceMinimum: bridge.state.layerMaskLuminanceMinimum,
        luminanceMaximum: bridge.state.layerMaskLuminanceMaximum,
        luminanceFeather: bridge.state.layerMaskLuminanceFeather,
        targetRed: bridge.state.layerMaskTargetRed,
        targetGreen: bridge.state.layerMaskTargetGreen,
        targetBlue: bridge.state.layerMaskTargetBlue,
        colorTolerance: bridge.state.layerMaskColorTolerance,
        colorFeather: bridge.state.layerMaskColorFeather,
        skySensitivity: bridge.state.layerMaskSkySensitivity,
        skyFeather: bridge.state.layerMaskSkyFeather,
        skyEdgeProtection: bridge.state.layerMaskSkyEdgeProtection,
        starSensitivity: bridge.state.layerMaskStarSensitivity,
        starRadius: bridge.state.layerMaskStarRadius,
        starMinimumBrightness: bridge.state.layerMaskStarMinimumBrightness
      }),
      updateSession: (session: EditorSession, recordHistory?: boolean): void =>
        bridge.updateSession(session, recordHistory === undefined ? true : recordHistory),
      removeAdjustmentPreview: (layerId: string): void => bridge.removeAdjustmentPreview(layerId),
      requestAdjustmentPreview: (): void => bridge.requestAdjustmentPreview(0),
      setBusy: (busy: boolean): void => { bridge.state.layerMaskBusy = busy; },
      setMessage: (message: string): void => { bridge.state.layerMaskMessage = message; },
      setStatus: (message: string): void => { bridge.chrome.editorStatusMessage = message; },
      setSemanticProgress: (progress: number): void => { bridge.state.layerMaskSemanticProgress = progress; },
      setPaintMode: (mode: string): void => { bridge.state.layerMaskPaintMode = mode; },
      setDialogVisible: (visible: boolean): void => { bridge.state.showLayerMaskDialog = visible; },
      setHasCopiedMask: (hasCopied: boolean): void => { bridge.state.hasCopiedLayerMask = hasCopied; }
    };
  }

  action(bridge: LayerMaskPageBridge, action: LumenLayerMaskAction): void {
    const serviceBridge = this.serviceBridge(bridge);
    if (action === 'close') {
      if (!bridge.state.layerMaskBusy) {
        bridge.state.showLayerMaskDialog = false;
        this.brushPoints = [];
        this.clearGradientPlacement(bridge);
      }
    } else if (action === 'cancel-semantic') this.controller.cancelSemantic(serviceBridge);
    else if (action === 'solid-show') {
      this.clearGradientPlacement(bridge); void this.controller.createSolid(serviceBridge, true);
    } else if (action === 'solid-hide') {
      this.clearGradientPlacement(bridge); void this.controller.createSolid(serviceBridge, false);
    } else if (action === 'linear') {
      this.beginGradientPlacement(bridge, 'linear'); void this.controller.createLinear(serviceBridge);
    } else if (action === 'radial') {
      this.beginGradientPlacement(bridge, 'radial'); void this.controller.createRadial(serviceBridge);
    } else if (action === 'semantic-sky') {
      this.clearGradientPlacement(bridge); void this.controller.createSemantic(serviceBridge, 'sky');
    } else if (action === 'semantic-ground') {
      this.clearGradientPlacement(bridge); void this.controller.createSemantic(serviceBridge, 'ground');
    } else if (action === 'semantic-stars') {
      this.clearGradientPlacement(bridge); void this.controller.createSemantic(serviceBridge, 'stars');
    } else if (action === 'luminance') {
      this.clearGradientPlacement(bridge); void this.controller.createLuminance(serviceBridge);
    } else if (action === 'color') {
      this.clearGradientPlacement(bridge); void this.controller.createColor(serviceBridge);
    }
    else if (action === 'copy') void this.controller.copySelected(serviceBridge);
    else if (action === 'paste') {
      this.clearGradientPlacement(bridge); void this.controller.pasteSelected(serviceBridge);
    }
    else if (action === 'toggle-enabled') this.controller.toggleEnabled(serviceBridge);
    else if (action === 'invert') this.controller.toggleInverted(serviceBridge);
    else if (action === 'remove') {
      this.clearGradientPlacement(bridge); this.controller.remove(serviceBridge);
    }
  }

  /**
   * 局部面板的一键识别必须先展示蒙版工作台，让进度、阶段和停止按钮立即可见。
   * 不预先创建全显蒙版，避免一次无意义的 PNG 写入和历史节点拖慢识别启动。
   */
  async openAndRunAction(bridge: LayerMaskPageBridge, action: LumenLayerMaskAction): Promise<void> {
    if (bridge.state.layerMaskBusy) return;
    await this.open(bridge, false);
    if (!bridge.state.showLayerMaskDialog) return;
    this.action(bridge, action);
  }

  dockAction(bridge: LayerMaskPageBridge, action: LumenLayerMaskAction): void {
    if (action === 'semantic-sky' || action === 'semantic-ground' || action === 'semantic-stars' ||
      action === 'luminance' || action === 'color' || action === 'linear' || action === 'radial') {
      void this.openAndRunAction(bridge, action);
      return;
    }
    this.action(bridge, action);
  }

  parameter(bridge: LayerMaskPageBridge, id: LumenLayerMaskParameterId, value: number): void {
    if (id === 'brush-radius') bridge.state.layerMaskBrushRadius = value / 2;
    else if (id === 'brush-hardness') bridge.state.layerMaskBrushHardness = value;
    else if (id === 'brush-flow') bridge.state.layerMaskBrushFlow = value;
    else if (id === 'gradient-hardness') bridge.state.layerMaskGradientHardness = value;
    else if (id === 'sky-sensitivity') bridge.state.layerMaskSkySensitivity = value;
    else if (id === 'sky-feather') bridge.state.layerMaskSkyFeather = value;
    else if (id === 'sky-edge-protection') bridge.state.layerMaskSkyEdgeProtection = value;
    else if (id === 'star-sensitivity') bridge.state.layerMaskStarSensitivity = value;
    else if (id === 'star-radius') bridge.state.layerMaskStarRadius = Math.round(value * 10) / 10;
    else if (id === 'star-minimum-brightness') bridge.state.layerMaskStarMinimumBrightness = value;
    else if (id === 'luminance-minimum') bridge.state.layerMaskLuminanceMinimum = value;
    else if (id === 'luminance-maximum') bridge.state.layerMaskLuminanceMaximum = value;
    else if (id === 'luminance-feather') bridge.state.layerMaskLuminanceFeather = value;
    else if (id === 'target-red') bridge.state.layerMaskTargetRed = value;
    else if (id === 'target-green') bridge.state.layerMaskTargetGreen = value;
    else if (id === 'target-blue') bridge.state.layerMaskTargetBlue = value;
    else if (id === 'color-tolerance') bridge.state.layerMaskColorTolerance = value;
    else if (id === 'color-feather') bridge.state.layerMaskColorFeather = value;
  }

  setDensity(bridge: LayerMaskPageBridge, value: number): void {
    const session = bridge.getSession();
    const layerId = session.selectedLayerId;
    const next = EditorSessionService.setLayerMaskDensity(session, layerId, value / 100);
    if (next === session) return;
    bridge.updateSession(next, false);
    bridge.removeAdjustmentPreview(layerId);
    bridge.requestAdjustmentPreview();
    bridge.state.layerMaskMessage = `蒙版密度：${Math.round(value)}%`;
  }

  commitDensity(bridge: LayerMaskPageBridge): void {
    bridge.pushHistory(bridge.getSession());
    bridge.requestAdjustmentPreview();
  }

  async open(bridge: LayerMaskPageBridge, createInitialMask: boolean = true): Promise<void> {
    if (!bridge.gateMaskTools()) return;
    const session = bridge.getSession();
    const layer = EditorPageQuery.selectedMaskLayer(session);
    if (layer === undefined) {
      bridge.chrome.editorStatusMessage = '请先选择可编辑的图像图层';
      return;
    }
    if (layer.assetUri.trim() === '' && layer.type !== GROUP_LAYER_TYPE && layer.type !== ADJUSTMENT_LAYER_TYPE) {
      bridge.chrome.editorStatusMessage = '当前图层没有可用于蒙版的画布内容';
      return;
    }
    if (layer.locked) {
      bridge.chrome.editorStatusMessage = '请先解锁图层再编辑蒙版';
      return;
    }
    if (EditorPageQuery.selectedMaskUsesCanvasPreview(session) &&
      (bridge.preview.canvasCompositePreviewUri.trim() === '' || bridge.preview.canvasCompositePreviewStale)) {
      bridge.requestCanvasPreview(session);
    }
    bridge.state.showLayerMaskDialog = true;
    bridge.chrome.editorDockGroup = 'local';
    bridge.chrome.editorInspectorVisible = true;
    bridge.state.layerMaskOverlayVisible = true;
    bridge.state.layerMaskMessage = '';
    this.controller.resetForOpen(this.serviceBridge(bridge));
    this.brushPoints = [];
    this.restoreGradientPlacement(bridge, layer);
    if (createInitialMask && !EditorPageQuery.selectedHasMask(session)) {
      await this.controller.createSolid(this.serviceBridge(bridge), true);
    }
  }

  touch(bridge: LayerMaskPageBridge, event: TouchEvent,
    displayWidth: number, displayHeight: number, interactionScale: number = 1,
    brushReferenceWidth?: number): void {
    const session = bridge.getSession();
    if (bridge.state.layerMaskBusy) return;
    if (event.touches.length > 1) {
      this.brushPoints = [];
      if (this.placementSnapshot !== undefined) this.setPlacement(bridge, this.placementSnapshot);
      bridge.state.layerMaskGradientActive = false;
      this.placementSnapshot = undefined;
      this.draggingGradientHandle = '';
      this.multiTouchActive = true;
      return;
    }
    if (this.multiTouchActive) {
      if ((event.type === TouchType.Up || event.type === TouchType.Cancel) && event.touches.length === 0) {
        this.multiTouchActive = false;
      }
      return;
    }
    const resolvedWidth = Math.max(1, displayWidth);
    const resolvedHeight = Math.max(1, displayHeight);
    if (bridge.state.layerMaskGradientMode !== '') {
      this.touchGradientPlacement(bridge, event, resolvedWidth, resolvedHeight,
        Math.max(0.01, interactionScale));
      return;
    }
    if (!EditorPageQuery.selectedHasMask(session)) return;
    if (EditorPageQuery.selectedMaskUsesCanvasPreview(session) && bridge.preview.canvasCompositePreviewStale) {
      bridge.state.layerMaskMessage = '合成预览仍在更新，完成后即可落笔';
      return;
    }
    if (event.type === TouchType.Cancel) {
      this.brushPoints = [];
      return;
    }
    const touches = event.touches.length > 0 ? event.touches : event.changedTouches;
    if (touches.length === 0) return;
    if (event.type === TouchType.Down) this.brushPoints = [];
    const touch = touches[0];
    const size: MaskSize = LayerMaskController.maskSize(
      EditorPageQuery.selectedMaskLayer(session), this.preferredMaskSize(bridge)
    );
    const pressure = editorBrushPressure(touch.pressure);
    const point: MaskBrushPoint = {
      x: Math.max(0, Math.min(size.width - 1, touch.x / resolvedWidth * size.width)),
      y: Math.max(0, Math.min(size.height - 1, touch.y / resolvedHeight * size.height)),
      pressure
    };
    const previous = this.brushPoints.length === 0 ? undefined : this.brushPoints[this.brushPoints.length - 1];
    if (previous === undefined || Math.abs(previous.x - point.x) + Math.abs(previous.y - point.y) >= 1) {
      this.brushPoints.push(point);
    }
    if (event.type === TouchType.Up) {
      const points = this.brushPoints.slice();
      this.brushPoints = [];
      void this.controller.commitBrushStroke(this.serviceBridge(bridge), points,
        brushReferenceWidth === undefined ? resolvedWidth : Math.max(1, brushReferenceWidth));
    }
  }

  canvasTouch(bridge: LayerMaskPageBridge, event: TouchEvent, canvasScale: number): void {
    const layer = EditorPageQuery.selectedMaskLayer(bridge.getSession());
    if (layer === undefined) return;
    const resolvedScale = Math.max(0.01, canvasScale);
    this.touch(bridge, event, Math.max(1, layer.width), Math.max(1, layer.height), resolvedScale,
      Math.max(1, layer.width * Math.abs(layer.scaleX) * resolvedScale));
  }

  setPaintMode(bridge: LayerMaskPageBridge, mode: string): void {
    bridge.state.layerMaskPaintMode = mode;
    this.clearGradientPlacement(bridge);
  }

  commitGradientHardness(bridge: LayerMaskPageBridge): void {
    if (bridge.state.layerMaskBusy || bridge.state.layerMaskGradientMode === '') return;
    void this.commitGradientPlacement(bridge);
  }

  private beginGradientPlacement(bridge: LayerMaskPageBridge, mode: string): void {
    const layer = EditorPageQuery.selectedMaskLayer(bridge.getSession());
    this.gradientBaseMaskUri = layer === undefined || layer.maskUri === undefined ? '' : layer.maskUri;
    bridge.state.layerMaskGradientMode = mode;
    bridge.state.layerMaskGradientActive = false;
    bridge.state.layerMaskGradientStartX = 0.5;
    bridge.state.layerMaskGradientStartY = mode === 'linear' ? 0 : 0.5;
    bridge.state.layerMaskGradientEndX = mode === 'linear' ? 0.5 : 0.92;
    bridge.state.layerMaskGradientEndY = mode === 'linear' ? 1 : 0.92;
    bridge.state.layerMaskGradientHardness = mode === 'linear' ? 25 : 20;
    bridge.state.layerMaskMessage = mode === 'linear'
      ? '在线性渐变的两个手柄间拖动，可调整角度、位置和范围'
      : '拖动中心或范围手柄，可调整径向渐变的位置与大小';
  }

  private clearGradientPlacement(bridge: LayerMaskPageBridge): void {
    bridge.state.layerMaskGradientMode = '';
    bridge.state.layerMaskGradientActive = false;
    this.placementSnapshot = undefined;
    this.draggingGradientHandle = '';
    this.gradientBaseMaskUri = '';
    this.multiTouchActive = false;
  }

  private restoreGradientPlacement(bridge: LayerMaskPageBridge, layer: EditorLayer): void {
    const edit = layer.maskGradientEdit;
    if (edit === undefined) {
      this.clearGradientPlacement(bridge);
      return;
    }
    bridge.state.layerMaskGradientMode = edit.mode;
    bridge.state.layerMaskGradientActive = false;
    bridge.state.layerMaskGradientStartX = edit.startX;
    bridge.state.layerMaskGradientStartY = edit.startY;
    bridge.state.layerMaskGradientEndX = edit.endX;
    bridge.state.layerMaskGradientEndY = edit.endY;
    bridge.state.layerMaskGradientHardness = edit.hardness * 100;
    bridge.state.layerMaskCombineMode = edit.combineMode;
    this.gradientBaseMaskUri = edit.baseMaskUri === undefined ? '' : edit.baseMaskUri;
    this.placementSnapshot = undefined;
    this.draggingGradientHandle = '';
    this.multiTouchActive = false;
    bridge.state.layerMaskMessage = edit.mode === 'linear'
      ? '已恢复可编辑的线性渐变手柄'
      : '已恢复可编辑的径向渐变手柄';
  }

  private currentPlacement(bridge: LayerMaskPageBridge): LayerMaskPlacement {
    return normalizeLayerMaskPlacement(
      bridge.state.layerMaskGradientStartX, bridge.state.layerMaskGradientStartY,
      bridge.state.layerMaskGradientEndX, bridge.state.layerMaskGradientEndY
    );
  }

  private setPlacement(bridge: LayerMaskPageBridge, placement: LayerMaskPlacement): void {
    bridge.state.layerMaskGradientStartX = placement.startX;
    bridge.state.layerMaskGradientStartY = placement.startY;
    bridge.state.layerMaskGradientEndX = placement.endX;
    bridge.state.layerMaskGradientEndY = placement.endY;
  }

  private touchGradientPlacement(bridge: LayerMaskPageBridge, event: TouchEvent,
    displayWidth: number, displayHeight: number, interactionScale: number): void {
    if (event.type === TouchType.Cancel) {
      if (this.placementSnapshot !== undefined) this.setPlacement(bridge, this.placementSnapshot);
      bridge.state.layerMaskGradientActive = false;
      this.placementSnapshot = undefined;
      this.draggingGradientHandle = '';
      return;
    }
    const touches = event.touches.length > 0 ? event.touches : event.changedTouches;
    if (touches.length === 0) return;
    const touch = touches[0];
    const x = Math.max(0, Math.min(1, touch.x / displayWidth));
    const y = Math.max(0, Math.min(1, touch.y / displayHeight));
    if (event.type === TouchType.Down) {
      const current = this.currentPlacement(bridge);
      this.placementSnapshot = current;
      const startDistance = Math.sqrt(
        Math.pow((x - current.startX) * displayWidth, 2) +
        Math.pow((y - current.startY) * displayHeight, 2)
      );
      const endDistance = Math.sqrt(
        Math.pow((x - current.endX) * displayWidth, 2) +
        Math.pow((y - current.endY) * displayHeight, 2)
      );
      if (Math.min(startDistance, endDistance) * interactionScale <= 28) {
        this.draggingGradientHandle = startDistance <= endDistance ? 'start' : 'end';
      } else {
        this.draggingGradientHandle = 'end';
        this.setPlacement(bridge, { startX: x, startY: y, endX: x, endY: y });
      }
      bridge.state.layerMaskGradientActive = true;
    }
    const placement = this.currentPlacement(bridge);
    if (this.draggingGradientHandle === 'start') {
      placement.startX = x; placement.startY = y;
    } else if (this.draggingGradientHandle === 'end') {
      placement.endX = x; placement.endY = y;
    }
    this.setPlacement(bridge, placement);
    if (event.type === TouchType.Up) {
      bridge.state.layerMaskGradientActive = false;
      this.placementSnapshot = undefined;
      this.draggingGradientHandle = '';
      if (!layerMaskPlacementHasExtent(
        placement, displayWidth * interactionScale, displayHeight * interactionScale
      )) {
        bridge.state.layerMaskMessage = '渐变范围过小，请拉开两个手柄后重试';
        return;
      }
      void this.commitGradientPlacement(bridge);
    }
  }

  private async commitGradientPlacement(bridge: LayerMaskPageBridge): Promise<void> {
    const layer = EditorPageQuery.selectedMaskLayer(bridge.getSession());
    if (layer === undefined) return;
    const placement = this.currentPlacement(bridge);
    const size = LayerMaskController.maskSize(layer, this.preferredMaskSize(bridge));
    const hardness = bridge.state.layerMaskGradientHardness / 100;
    const combineMode = bridge.state.layerMaskCombineMode === 'union' ||
      bridge.state.layerMaskCombineMode === 'intersection' ||
      bridge.state.layerMaskCombineMode === 'subtract'
      ? bridge.state.layerMaskCombineMode as 'union' | 'intersection' | 'subtract' : 'replace';
    const edit: LayerMaskGradientEdit = {
      mode: bridge.state.layerMaskGradientMode === 'radial' ? 'radial' : 'linear',
      startX: placement.startX,
      startY: placement.startY,
      endX: placement.endX,
      endY: placement.endY,
      hardness: Math.max(0, Math.min(1, hardness)),
      combineMode,
      baseMaskUri: combineMode === 'replace' || this.gradientBaseMaskUri.trim() === ''
        ? undefined : this.gradientBaseMaskUri
    };
    if (bridge.state.layerMaskGradientMode === 'linear') {
      const calculated = linearGradientSpecFromPlacement(placement, size, hardness);
      const spec: LinearGradientMaskSpec = {
        startX: calculated.startX, startY: calculated.startY,
        endX: calculated.endX, endY: calculated.endY,
        hardness: calculated.hardness, invert: calculated.invert
      };
      await this.controller.createLinearWithSpec(
        this.serviceBridge(bridge), spec, this.gradientBaseMaskUri, edit
      );
    } else if (bridge.state.layerMaskGradientMode === 'radial') {
      const calculated = radialGradientSpecFromPlacement(placement, size, hardness);
      const spec: RadialGradientMaskSpec = {
        centerX: calculated.centerX, centerY: calculated.centerY,
        radiusX: calculated.radiusX, radiusY: calculated.radiusY,
        hardness: calculated.hardness, invert: calculated.invert
      };
      await this.controller.createRadialWithSpec(
        this.serviceBridge(bridge), spec, this.gradientBaseMaskUri, edit
      );
    }
  }
}
