import { EditorLayer, EditorSession } from '../models/EditorSession';
import {
  EditorDesktopInputController
} from '../services/editor/EditorDesktopInputController';
import { EditorDesktopModifierState } from '../services/editor/EditorKeyboardController';
import { EditorSessionService } from '../services/editor/EditorSessionService';
import { desktopEditorInputEnabled } from '../services/editor/EditorInputPolicy';
import { zoomDesktopViewportAroundPointer } from '../services/editor/DesktopInputMath';
import { EditorPageQuery } from './EditorPageQuery';
import { EditorChromePageState } from './IndexPageState';

const EDITOR_CANVAS_WIDTH = 900;
const EDITOR_CANVAS_HEIGHT = 600;
const FIT_ZOOM = 1;

export interface EditorCanvasInteractionBridge {
  chrome: EditorChromePageState;
  getSession: () => EditorSession;
  updateSession: (session: EditorSession, recordHistory?: boolean) => void;
  syncDraft: (session: EditorSession) => void;
  pushHistory: (session: EditorSession) => void;
  fitScale: () => number;
  shortcutBlocked: () => boolean;
  isLayerSelected: (layerId: string) => boolean;
}

/**
 * 画布输入控制器统一处理触屏、手写笔、鼠标和触控板的瞬时交互。
 *
 * 手势采样偏移、捏合起始缩放和桌面修饰键都不是项目数据，不应进入 ArkUI 响应式状态；
 * 控制器只通过桥接发布最终会话，保证视口更新、图层移动和撤销历史仍走同一个入口。
 */
export class EditorCanvasInteractionController {
  private desktopInput: EditorDesktopInputController = new EditorDesktopInputController();
  private inputHintTimer: number = -1;
  private viewportPublishTimer: number = -1;
  private transientViewportActive: boolean = false;
  private transientViewportZoom: number = 1;
  private transientViewportOffsetX: number = 0;
  private transientViewportOffsetY: number = 0;
  private transientViewportRotation: number = 0;
  private layerMoveBlockedByDesktopPan: boolean = false;
  private canvasPinchStartZoom: number = 1;
  private canvasPinchLastCenterX: number = 0;
  private canvasPinchLastCenterY: number = 0;
  private canvasPinchTranslationActive: boolean = false;
  private layerLastPanOffsetX: number = 0;
  private layerLastPanOffsetY: number = 0;
  private layerGestureChanged: boolean = false;
  private layerSnapHint: string = '';

  modifiers(): EditorDesktopModifierState {
    return this.desktopInput.modifiers();
  }

  setModifiers(value: EditorDesktopModifierState): void {
    this.desktopInput.setModifiers(value);
  }

  setSpacePressed(value: boolean): void {
    this.desktopInput.setSpacePressed(value);
  }

  shiftPressed(): boolean {
    return this.desktopInput.shiftPressed();
  }

  commandPressed(): boolean {
    return this.desktopInput.commandPressed();
  }

  /** 页面离开后停止短时提示，避免计时器继续改写已经卸载的页面状态。 */
  dispose(chrome: EditorChromePageState): void {
    if (this.inputHintTimer >= 0) {
      clearTimeout(this.inputHintTimer);
      this.inputHintTimer = -1;
    }
    if (this.viewportPublishTimer >= 0) {
      clearTimeout(this.viewportPublishTimer);
      this.viewportPublishTimer = -1;
    }
    this.transientViewportActive = false;
    chrome.desktopInputHintVisible = false;
  }

  private beginTransientViewport(bridge: EditorCanvasInteractionBridge): void {
    const viewport = bridge.getSession().viewport;
    this.transientViewportZoom = viewport.zoom;
    this.transientViewportOffsetX = viewport.offsetX;
    this.transientViewportOffsetY = viewport.offsetY;
    this.transientViewportRotation = viewport.rotation;
    this.transientViewportActive = true;
  }

  /** 高频手势最多按屏幕帧率发布一次，避免每个触点采样重建整页 ArkUI 节点。 */
  private publishTransientViewport(bridge: EditorCanvasInteractionBridge, immediately: boolean = false): void {
    if (!this.transientViewportActive) return;
    if (immediately) {
      if (this.viewportPublishTimer >= 0) clearTimeout(this.viewportPublishTimer);
      this.viewportPublishTimer = -1;
      this.commitTransientViewport(bridge);
      return;
    }
    if (this.viewportPublishTimer >= 0) return;
    this.viewportPublishTimer = setTimeout((): void => {
      this.viewportPublishTimer = -1;
      this.commitTransientViewport(bridge);
    }, 16);
  }

  private commitTransientViewport(bridge: EditorCanvasInteractionBridge): void {
    if (!this.transientViewportActive) return;
    const session = bridge.getSession();
    bridge.updateSession(EditorSessionService.updateViewport(session, {
      zoom: this.transientViewportZoom,
      offsetX: this.transientViewportOffsetX,
      offsetY: this.transientViewportOffsetY,
      rotation: this.transientViewportRotation
    }), false);
  }

  private finishTransientViewport(bridge: EditorCanvasInteractionBridge): void {
    this.publishTransientViewport(bridge, true);
    this.transientViewportActive = false;
  }

  /**
   * 画布在适合屏幕或缩小时固定居中；放大后最多移动到画布边缘，不能把整张照片拖出视口。
   * offset 是缩放后的 vp 位移，因此边界要包含 fitScale，不能直接使用 900×600 的逻辑尺寸。
   */
  private boundedOffsets(bridge: EditorCanvasInteractionBridge, zoom: number,
    offsetX: number, offsetY: number): number[] {
    if (zoom <= FIT_ZOOM) return [0, 0];
    const fitScale = Math.max(0.01, bridge.fitScale());
    const horizontalLimit = EDITOR_CANVAS_WIDTH * fitScale * (zoom - FIT_ZOOM) / 2;
    const verticalLimit = EDITOR_CANVAS_HEIGHT * fitScale * (zoom - FIT_ZOOM) / 2;
    return [
      Math.max(-horizontalLimit, Math.min(horizontalLimit, offsetX)),
      Math.max(-verticalLimit, Math.min(verticalLimit, offsetY))
    ];
  }

  private boundTransientViewport(bridge: EditorCanvasInteractionBridge): void {
    const offsets = this.boundedOffsets(
      bridge,
      this.transientViewportZoom,
      this.transientViewportOffsetX,
      this.transientViewportOffsetY
    );
    this.transientViewportOffsetX = offsets[0];
    this.transientViewportOffsetY = offsets[1];
  }

  updateInputMode(chrome: EditorChromePageState, _event: GestureEvent | TouchEvent): void {
    // 当前没有笔专用模式，手写笔产生的普通触点与手指保持一致。
    chrome.activePanInputType = 'touch';
  }

  private calculatePanStep(rawDelta: number): number {
    return rawDelta;
  }

  resetPanOffsets(chrome: EditorChromePageState): void {
    chrome.editorLastPanOffsetX = 0;
    chrome.editorLastPanOffsetY = 0;
  }

  zoom(bridge: EditorCanvasInteractionBridge, delta: number): void {
    this.transientViewportActive = false;
    const session = bridge.getSession();
    const nextZoom = Math.max(0.25, Math.min(4, session.viewport.zoom + delta));
    const offsets = this.boundedOffsets(
      bridge,
      nextZoom,
      session.viewport.offsetX,
      session.viewport.offsetY
    );
    bridge.updateSession(EditorSessionService.updateViewport(session, {
      zoom: nextZoom,
      offsetX: offsets[0],
      offsetY: offsets[1],
      rotation: session.viewport.rotation
    }), false);
  }

  reset(bridge: EditorCanvasInteractionBridge): void {
    this.transientViewportActive = false;
    const session = bridge.getSession();
    bridge.updateSession(EditorSessionService.updateViewport(session, {
      zoom: 1,
      offsetX: 0,
      offsetY: 0,
      rotation: 0
    }), false);
    this.resetPanOffsets(bridge.chrome);
    bridge.chrome.editorStatusMessage = '画布已恢复为 100%';
  }

  startPinch(bridge: EditorCanvasInteractionBridge, event: GestureEvent,
    translateCenter: boolean = false): void {
    this.beginTransientViewport(bridge);
    this.canvasPinchStartZoom = this.transientViewportZoom;
    this.canvasPinchTranslationActive = translateCenter &&
      Number.isFinite(event.pinchCenterX) && Number.isFinite(event.pinchCenterY);
    this.canvasPinchLastCenterX = this.canvasPinchTranslationActive ? event.pinchCenterX : 0;
    this.canvasPinchLastCenterY = this.canvasPinchTranslationActive ? event.pinchCenterY : 0;
  }

  updatePinch(bridge: EditorCanvasInteractionBridge, event: GestureEvent): void {
    this.transientViewportZoom = Math.max(0.25, Math.min(4, this.canvasPinchStartZoom * event.scale));
    if (this.canvasPinchTranslationActive &&
      Number.isFinite(event.pinchCenterX) && Number.isFinite(event.pinchCenterY)) {
      const zoom = Math.max(0.25, this.transientViewportZoom);
      this.transientViewportOffsetX += (event.pinchCenterX - this.canvasPinchLastCenterX) / zoom;
      this.transientViewportOffsetY += (event.pinchCenterY - this.canvasPinchLastCenterY) / zoom;
      this.canvasPinchLastCenterX = event.pinchCenterX;
      this.canvasPinchLastCenterY = event.pinchCenterY;
    }
    this.boundTransientViewport(bridge);
    this.publishTransientViewport(bridge);
  }

  finishPinch(bridge: EditorCanvasInteractionBridge): void {
    this.finishTransientViewport(bridge);
    this.canvasPinchTranslationActive = false;
    bridge.chrome.editorStatusMessage = `画布缩放：${Math.round(bridge.getSession().viewport.zoom * 100)}%`;
  }

  private applyDesktopPan(bridge: EditorCanvasInteractionBridge, deltaX: number, deltaY: number): void {
    const session = bridge.getSession();
    const viewportZoom = Math.max(0.25, session.viewport.zoom);
    bridge.updateSession(EditorSessionService.updateViewport(session, {
      zoom: session.viewport.zoom,
      offsetX: session.viewport.offsetX + deltaX / viewportZoom,
      offsetY: session.viewport.offsetY + deltaY / viewportZoom,
      rotation: session.viewport.rotation
    }), false);
  }

  private zoomDesktopAt(bridge: EditorCanvasInteractionBridge, pointerX: number, pointerY: number,
    zoomFactor: number): void {
    const session = bridge.getSession();
    const nextViewport = zoomDesktopViewportAroundPointer(
      session.viewport,
      session.viewport.zoom * zoomFactor,
      pointerX,
      pointerY,
      bridge.chrome.viewportWidth,
      bridge.chrome.viewportHeight
    );
    bridge.updateSession(EditorSessionService.updateViewport(session, {
      zoom: nextViewport.zoom,
      offsetX: nextViewport.offsetX,
      offsetY: nextViewport.offsetY,
      rotation: session.viewport.rotation
    }), false);
    bridge.chrome.editorStatusMessage = `画布缩放：${Math.round(nextViewport.zoom * 100)}%`;
  }

  handleAxis(bridge: EditorCanvasInteractionBridge, event: AxisEvent): void {
    if (!desktopEditorInputEnabled()) return;
    const motion = this.desktopInput.resolveAxis(event, bridge.shortcutBlocked());
    if (motion === undefined) return;
    if (Math.abs(motion.zoomFactor - 1) > 0.0001) {
      this.zoomDesktopAt(bridge, event.x, event.y, motion.zoomFactor);
      return;
    }
    if (Math.abs(motion.panX) > 0.0001 || Math.abs(motion.panY) > 0.0001) {
      this.applyDesktopPan(bridge, motion.panX, motion.panY);
      bridge.chrome.editorStatusMessage = '滚轮平移画布 · 按 Ctrl 滚动可缩放';
    }
  }

  handleMouse(bridge: EditorCanvasInteractionBridge, event: MouseEvent): void {
    if (!desktopEditorInputEnabled()) return;
    const resolution = this.desktopInput.resolveMouse(event);
    if (resolution.action === 'show-hint') {
      bridge.chrome.desktopInputHintVisible = true;
      bridge.chrome.editorStatusMessage = '桌面操作：滚轮平移，Ctrl + 滚轮缩放，空格拖拽，右键打开命令';
      this.inputHintTimer = setTimeout(() => {
        this.inputHintTimer = -1;
        bridge.chrome.desktopInputHintVisible = false;
      }, 3600);
      return;
    }
    if (resolution.action === 'pan-update') {
      this.applyDesktopPan(bridge, resolution.deltaX, resolution.deltaY);
    } else if (resolution.action === 'pan-end') {
      bridge.chrome.editorStatusMessage = '画布位置已更新';
    }
    if (resolution.consume) event.stopPropagation();
  }

  selectFromDesktopContext(bridge: EditorCanvasInteractionBridge, layerId: string, event: MouseEvent): void {
    if (!desktopEditorInputEnabled()) return;
    if (event.action !== MouseAction.Press || event.button !== MouseButton.Right ||
      bridge.isLayerSelected(layerId)) return;
    const selectedSession = EditorSessionService.updateSelectedLayer(bridge.getSession(), layerId);
    bridge.updateSession(selectedSession, false);
    bridge.syncDraft(selectedSession);
  }

  startLayerMove(bridge: EditorCanvasInteractionBridge, layer: EditorLayer, event: GestureEvent): void {
    if (layer.locked) return;
    this.updateInputMode(bridge.chrome, event);
    bridge.chrome.layerMoveBlockedByStylus = false;
    this.layerMoveBlockedByDesktopPan = this.desktopInput.layerMoveBlocked();
    this.layerLastPanOffsetX = 0;
    this.layerLastPanOffsetY = 0;
    this.layerGestureChanged = false;
    this.layerSnapHint = '';
    if (!bridge.isLayerSelected(layer.id)) {
      const selectedSession = EditorSessionService.updateLayerSelection(
        bridge.getSession(), layer.id, 'replace'
      );
      bridge.updateSession(selectedSession, false);
      bridge.syncDraft(selectedSession);
    }
    if (this.layerMoveBlockedByDesktopPan) {
      bridge.chrome.editorStatusMessage = '正在平移画布';
    }
  }

  updateLayerMove(bridge: EditorCanvasInteractionBridge, layer: EditorLayer, event: GestureEvent): void {
    if (layer.locked || bridge.chrome.layerMoveBlockedByStylus || this.layerMoveBlockedByDesktopPan) return;
    const session = bridge.getSession();
    const deltaX = this.calculatePanStep(event.offsetX - this.layerLastPanOffsetX);
    const deltaY = this.calculatePanStep(event.offsetY - this.layerLastPanOffsetY);
    const viewportZoom = Math.max(0.1, bridge.fitScale() * session.viewport.zoom);
    const move = EditorSessionService.moveSelectedLayersWithSnap(
      session,
      deltaX / viewportZoom,
      deltaY / viewportZoom,
      6 / viewportZoom
    );
    bridge.updateSession(move.session, false);
    if (move.snappedX || move.snappedY) {
      this.layerSnapHint = move.snappedX && move.snappedY ? '已吸附横纵参考线' :
        (move.snappedX ? '已吸附垂直参考线' : '已吸附水平参考线');
      bridge.chrome.editorStatusMessage = this.layerSnapHint;
    } else {
      this.layerSnapHint = '';
    }
    this.layerLastPanOffsetX = event.offsetX;
    this.layerLastPanOffsetY = event.offsetY;
    this.layerGestureChanged = true;
  }

  finishLayerMove(bridge: EditorCanvasInteractionBridge, layer: EditorLayer): void {
    if (this.layerGestureChanged) {
      // 连续拖动只在结束时写入一次撤销历史，避免每个采样点占用历史记录。
      bridge.pushHistory(bridge.getSession());
      const selectedCount = EditorPageQuery.selectedCount(bridge.getSession());
      bridge.chrome.editorStatusMessage = `${this.layerSnapHint === '' ? '' : `${this.layerSnapHint} · `}${
        selectedCount > 1 ? `已移动 ${selectedCount} 个图层` : `已移动图层：${layer.name}`}`;
    }
    this.layerLastPanOffsetX = 0;
    this.layerLastPanOffsetY = 0;
    this.layerGestureChanged = false;
    this.layerSnapHint = '';
    bridge.chrome.layerMoveBlockedByStylus = false;
    this.layerMoveBlockedByDesktopPan = false;
  }

  inspectLayer(bridge: EditorCanvasInteractionBridge, layerId: string): void {
    const selectedSession = EditorSessionService.updateSelectedLayer(bridge.getSession(), layerId);
    const inspectedSession = EditorSessionService.updateActivePanel(selectedSession, '检查器');
    bridge.updateSession(inspectedSession, false);
    bridge.chrome.editorDockGroup = 'adjust';
    bridge.chrome.editorAdjustSection = 'tone';
    bridge.syncDraft(inspectedSession);
    bridge.chrome.editorStatusMessage = `正在调整：${EditorPageQuery.layerName(bridge.getSession(), layerId)}`;
  }

  focusLayer(bridge: EditorCanvasInteractionBridge, layerId: string): void {
    const selectedSession = EditorSessionService.updateSelectedLayer(bridge.getSession(), layerId);
    bridge.updateSession(selectedSession, false);
    bridge.syncDraft(selectedSession);
    bridge.chrome.editorStatusMessage = `已选中图层：${EditorPageQuery.layerName(bridge.getSession(), layerId)}`;
  }

  beginPan(bridge: EditorCanvasInteractionBridge, event: GestureEvent): void {
    this.updateInputMode(bridge.chrome, event);
    this.resetPanOffsets(bridge.chrome);
    this.beginTransientViewport(bridge);
  }

  /** 单指拖动只更新视口，不写项目历史、不移动照片图层，也不触发像素重算。 */
  updatePan(bridge: EditorCanvasInteractionBridge, event: GestureEvent): void {
    const deltaX = this.calculatePanStep(event.offsetX - bridge.chrome.editorLastPanOffsetX);
    const deltaY = this.calculatePanStep(event.offsetY - bridge.chrome.editorLastPanOffsetY);
    const zoom = this.transientViewportZoom;
    const scaledDeltaX = zoom <= 0 ? deltaX : deltaX / zoom;
    const scaledDeltaY = zoom <= 0 ? deltaY : deltaY / zoom;
    this.transientViewportOffsetX += scaledDeltaX;
    this.transientViewportOffsetY += scaledDeltaY;
    this.boundTransientViewport(bridge);
    this.publishTransientViewport(bridge);
    bridge.chrome.editorLastPanOffsetX = event.offsetX;
    bridge.chrome.editorLastPanOffsetY = event.offsetY;
  }

  finishPan(bridge: EditorCanvasInteractionBridge): void {
    this.finishTransientViewport(bridge);
    bridge.chrome.editorStatusMessage = '画布位置已更新';
    this.resetPanOffsets(bridge.chrome);
  }

  cancelPan(bridge: EditorCanvasInteractionBridge): void {
    this.finishTransientViewport(bridge);
    this.resetPanOffsets(bridge.chrome);
  }
}
