import { common } from '@kit.AbilityKit';
import { LumenLocalRepairNumberId } from '../components/LumenLocalRepairDialog';
import { EditorSession } from '../models/EditorSession';
import { editorBrushPressure } from '../services/editor/EditorInputPolicy';
import {
  editorToolImagePoint,
  EditorToolViewportPresentation,
  LOCAL_REPAIR_TOOL_VIEWPORT,
  resolveEditorToolViewport
} from '../services/editor/EditorToolViewportMath';
import {
  LocalRepairDocumentCancelToken,
  LocalRepairDocumentError,
  LocalRepairDocumentProgress,
  LocalRepairDocumentService
} from '../services/editor/LocalRepairDocumentService';
import { LocalRepairPointInput } from '../services/editor/LocalRepairMath';
import { localRepairPhaseLabel } from '../services/editor/EditorOperationPresentationMath';
import { EditorSessionService } from '../services/editor/EditorSessionService';
import { EditorPageQuery } from './EditorPageQuery';
import { EditorChromePageState, LocalRepairPageState } from './IndexPageState';

export interface LocalRepairToolBridge {
  state: LocalRepairPageState;
  chrome: EditorChromePageState;
  getContext: () => common.Context | undefined;
  getSession: () => EditorSession;
  updateSession: (session: EditorSession, recordHistory?: boolean) => void;
  removePreview: (layerId: string) => void;
  requestPreview: (delay?: number) => void;
}

/**
 * 局部修复与克隆工具控制器。
 * 一次工具会话的笔触、采样手势和取消令牌由控制器持有，根页面只负责提供会话写入口。
 */
export class LocalRepairToolController {
  private strokePoints: LocalRepairPointInput[] = [];
  private cancelToken: LocalRepairDocumentCancelToken | undefined = undefined;
  private samplingGesture: boolean = false;

  cancellable(): boolean { return this.cancelToken !== undefined; }

  async open(bridge: LocalRepairToolBridge, mode: string): Promise<void> {
    const session = bridge.getSession();
    const layer = EditorPageQuery.layer(session, session.selectedLayerId);
    if (layer === undefined || layer.assetUri.trim() === '') {
      bridge.chrome.editorStatusMessage = '请先选择可编辑的图像图层';
      return;
    }
    if (layer.type === 'RAW') {
      bridge.chrome.editorStatusMessage = 'RAW 原片需要先显影，再进行局部修复';
      return;
    }
    if (layer.locked) {
      bridge.chrome.editorStatusMessage = '请先解锁图层再进行局部修复';
      return;
    }
    bridge.state.localRepairMode = mode === 'clone' ? 'clone' : 'heal';
    bridge.state.localRepairPickingSource = bridge.state.localRepairMode === 'clone';
    bridge.state.localRepairSourceReady = false;
    this.strokePoints = [];
    this.samplingGesture = false;
    bridge.state.localRepairProgress = 0;
    bridge.state.localRepairPhase = '';
    bridge.state.localRepairCursorVisible = false;
    bridge.state.localRepairBusy = true;
    bridge.state.localRepairMessage = '正在读取图像尺寸';
    bridge.state.showLocalRepairDialog = true;
    try {
      const size = await LocalRepairDocumentService.probeUri(layer.assetUri);
      bridge.state.localRepairImageWidth = size.width;
      bridge.state.localRepairImageHeight = size.height;
      bridge.state.localRepairMessage = bridge.state.localRepairMode === 'clone'
        ? '轻点照片设置取样点，然后在目标区域涂抹'
        : '直接在瑕疵上涂抹；修复会自动从邻近区域取样';
    } catch (error) {
      const message = (error as Error).message;
      bridge.state.showLocalRepairDialog = false;
      bridge.chrome.editorStatusMessage = message === '' ? '无法读取局部修复图层' : message;
    } finally {
      bridge.state.localRepairBusy = false;
    }
  }

  close(bridge: LocalRepairToolBridge): void {
    if (bridge.state.localRepairBusy) {
      return;
    }
    bridge.state.showLocalRepairDialog = false;
    this.strokePoints = [];
    this.samplingGesture = false;
    bridge.state.localRepairCursorVisible = false;
  }

  setMode(bridge: LocalRepairToolBridge, mode: string): void {
    if (bridge.state.localRepairBusy) {
      return;
    }
    bridge.state.localRepairMode = mode === 'clone' ? 'clone' : 'heal';
    this.strokePoints = [];
    bridge.state.localRepairCursorVisible = false;
    if (bridge.state.localRepairMode === 'clone' && !bridge.state.localRepairSourceReady) {
      bridge.state.localRepairPickingSource = true;
      bridge.state.localRepairMessage = '轻点照片设置克隆取样点';
    } else {
      bridge.state.localRepairPickingSource = false;
      bridge.state.localRepairMessage = bridge.state.localRepairMode === 'clone'
        ? '在目标区域涂抹，取样点会保持固定偏移'
        : '直接在瑕疵上涂抹；修复会自动从邻近区域取样';
    }
  }

  updateNumber(bridge: LocalRepairToolBridge, id: LumenLocalRepairNumberId, value: number): void {
    if (id === 'radius') {
      bridge.state.localRepairBrushRadius = value / 2;
    } else if (id === 'hardness') {
      bridge.state.localRepairBrushHardness = value;
    } else {
      bridge.state.localRepairBrushOpacity = value;
    }
  }

  beginSourcePick(bridge: LocalRepairToolBridge): void {
    if (bridge.state.localRepairBusy) {
      return;
    }
    bridge.state.localRepairPickingSource = true;
    this.strokePoints = [];
    bridge.state.localRepairCursorVisible = false;
    bridge.state.localRepairMessage = '轻点照片设置取样点';
  }

  viewport(bridge: LocalRepairToolBridge): EditorToolViewportPresentation {
    return resolveEditorToolViewport(
      bridge.chrome.viewportWidth,
      bridge.chrome.viewportHeight,
      bridge.state.localRepairImageWidth,
      bridge.state.localRepairImageHeight,
      LOCAL_REPAIR_TOOL_VIEWPORT
    );
  }

  handleTouch(bridge: LocalRepairToolBridge, event: TouchEvent): void {
    if (bridge.state.localRepairBusy) {
      return;
    }
    if (event.type === TouchType.Cancel) {
      this.strokePoints = [];
      this.samplingGesture = false;
      bridge.state.localRepairCursorVisible = false;
      return;
    }
    const touches = event.touches.length > 0 ? event.touches : event.changedTouches;
    if (touches.length === 0) {
      return;
    }
    if (this.samplingGesture) {
      if (event.type === TouchType.Up) {
        this.samplingGesture = false;
      }
      return;
    }
    if (bridge.state.localRepairMode === 'clone' && !bridge.state.localRepairSourceReady &&
      !bridge.state.localRepairPickingSource) {
      this.beginSourcePick(bridge);
      return;
    }
    const touch = touches[0];
    const mappedPoint = editorToolImagePoint(this.viewport(bridge), touch.x, touch.y);
    if (mappedPoint === undefined) {
      if (event.type === TouchType.Up && this.strokePoints.length > 0) {
        const points = this.strokePoints.slice();
        this.strokePoints = [];
        bridge.state.localRepairCursorVisible = false;
        void this.commitStroke(bridge, points);
      }
      return;
    }
    const pressure = editorBrushPressure(touch.pressure);
    const point: LocalRepairPointInput = { x: mappedPoint.x, y: mappedPoint.y, pressure };
    if (bridge.state.localRepairPickingSource && event.type === TouchType.Down) {
      bridge.state.localRepairSourceX = point.x;
      bridge.state.localRepairSourceY = point.y;
      bridge.state.localRepairSourceReady = true;
      bridge.state.localRepairPickingSource = false;
      this.samplingGesture = true;
      bridge.state.localRepairMessage = '取样点已设置；现在在目标区域涂抹';
      return;
    }
    if (event.type === TouchType.Down) {
      this.strokePoints = [];
    }
    bridge.state.localRepairCursorVisible = event.type !== TouchType.Up;
    bridge.state.localRepairCursorX = touch.x;
    bridge.state.localRepairCursorY = touch.y;
    const previous = this.strokePoints.length === 0 ? undefined : this.strokePoints[this.strokePoints.length - 1];
    if (previous === undefined || Math.abs(previous.x - point.x) + Math.abs(previous.y - point.y) >= 0.75) {
      this.strokePoints.push(point);
    }
    if (event.type === TouchType.Up) {
      const points = this.strokePoints.slice();
      this.strokePoints = [];
      bridge.state.localRepairCursorVisible = false;
      void this.commitStroke(bridge, points);
    }
  }

  private async commitStroke(bridge: LocalRepairToolBridge, points: LocalRepairPointInput[]): Promise<void> {
    const context = bridge.getContext();
    const session = bridge.getSession();
    const layerId = session.selectedLayerId;
    const layer = EditorPageQuery.layer(session, layerId);
    if (context === undefined || layer === undefined || layer.assetUri.trim() === '' || layer.locked ||
      layer.type === 'RAW' || points.length === 0 || bridge.state.localRepairBusy) {
      return;
    }
    if (bridge.state.localRepairMode === 'clone' && !bridge.state.localRepairSourceReady) {
      this.beginSourcePick(bridge);
      return;
    }
    const first = points[0];
    let sourceOffsetX = 0;
    let sourceOffsetY = 0;
    if (bridge.state.localRepairSourceReady) {
      sourceOffsetX = bridge.state.localRepairSourceX - first.x;
      sourceOffsetY = bridge.state.localRepairSourceY - first.y;
    } else {
      const spacing = Math.max(bridge.state.localRepairBrushRadius * 3,
        bridge.state.localRepairImageWidth * 0.04);
      const sourceX = first.x + spacing < bridge.state.localRepairImageWidth
        ? first.x + spacing : Math.max(0, first.x - spacing);
      sourceOffsetX = sourceX - first.x;
    }
    const sourceUri = layer.assetUri;
    const token = LocalRepairDocumentService.createCancelToken();
    this.cancelToken = token;
    bridge.state.localRepairBusy = true;
    bridge.state.localRepairProgress = 0;
    bridge.state.localRepairPhase = '准备处理';
    bridge.state.localRepairMessage = bridge.state.localRepairMode === 'clone'
      ? '正在克隆取样区域' : '正在融合邻近区域';
    try {
      const result = await LocalRepairDocumentService.repairUri(context, {
        sourceUri,
        outputBaseName: `${layer.name}-${bridge.state.localRepairMode === 'clone' ? '克隆' : '修复'}`,
        stroke: {
          mode: bridge.state.localRepairMode === 'clone' ? 'clone' : 'heal',
          points,
          radius: bridge.state.localRepairBrushRadius,
          hardness: bridge.state.localRepairBrushHardness / 100,
          opacity: bridge.state.localRepairBrushOpacity / 100,
          sourceOffsetX,
          sourceOffsetY
        }
      }, token, (progress: LocalRepairDocumentProgress): void => {
        bridge.state.localRepairProgress = Math.round(progress.fraction * 100);
        bridge.state.localRepairPhase = localRepairPhaseLabel(
          progress.phase, bridge.state.localRepairMode === 'clone'
        );
      });
      const currentLayer = EditorPageQuery.layer(bridge.getSession(), layerId);
      if (currentLayer === undefined || currentLayer.assetUri !== sourceUri) {
        bridge.state.localRepairMessage = '图层已发生变化，本次结果未覆盖当前编辑状态';
        return;
      }
      const currentSession = bridge.getSession();
      const nextSession = EditorSessionService.replaceLayerRasterAsset(currentSession, layerId, result.uri);
      if (nextSession === currentSession) {
        bridge.state.localRepairMessage = '当前图层无法写入局部修复结果';
        return;
      }
      bridge.removePreview(layerId);
      bridge.updateSession(nextSession);
      bridge.requestPreview(0);
      bridge.state.localRepairImageWidth = result.width;
      bridge.state.localRepairImageHeight = result.height;
      bridge.state.localRepairProgress = 100;
      bridge.state.localRepairPhase = '完成';
      bridge.state.localRepairMessage = bridge.state.localRepairMode === 'clone'
        ? `已克隆 ${result.affectedPixelCount} 个像素，可撤销`
        : `已修复 ${result.affectedPixelCount} 个像素，可撤销`;
      bridge.chrome.editorStatusMessage = bridge.state.localRepairMode === 'clone'
        ? '克隆笔触已应用' : '局部修复已应用';
    } catch (error) {
      const repairError = error as LocalRepairDocumentError;
      bridge.state.localRepairMessage = repairError.code === 'CANCELLED'
        ? '已取消本次局部修复'
        : (repairError.message === '' ? '局部修复失败' : repairError.message);
    } finally {
      if (this.cancelToken === token) {
        this.cancelToken = undefined;
      }
      bridge.state.localRepairBusy = false;
    }
  }

  cancel(bridge: LocalRepairToolBridge): void {
    if (this.cancelToken === undefined) {
      return;
    }
    LocalRepairDocumentService.cancel(this.cancelToken);
    bridge.state.localRepairMessage = '正在取消本次处理';
  }
}
