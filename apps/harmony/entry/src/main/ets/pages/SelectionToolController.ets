import { common } from '@kit.AbilityKit';
import { LumenSelectionBrushNumberId } from '../components/LumenSelectionBrushDialog';
import { EditorSession } from '../models/EditorSession';
import { editorBrushPressure } from '../services/editor/EditorInputPolicy';
import {
  PixelBrushColor,
  PixelBrushError,
  PixelBrushPoint,
  PixelBrushStroke
} from '../models/PixelBrushContracts';
import { SelectionError, SelectionPoint } from '../models/SelectionContracts';
import {
  editorToolImagePoint,
  editorToolPreviewRect,
  EditorToolPreviewRect,
  EditorToolViewportPresentation,
  SELECTION_TOOL_VIEWPORT,
  resolveEditorToolViewport
} from '../services/editor/EditorToolViewportMath';
import { pixelBrushPhaseLabel } from '../services/editor/EditorOperationPresentationMath';
import {
  PixelBrushDocumentCancelToken,
  PixelBrushDocumentProgress,
  PixelBrushDocumentService
} from '../services/editor/PixelBrushDocumentService';
import { SelectionService, SelectionTargetInput } from '../services/editor/SelectionService';
import {
  ADJUSTMENT_LAYER_TYPE,
  GROUP_LAYER_TYPE
} from '../services/editor/LayerStructureMath';
import { EditorPageQuery } from './EditorPageQuery';
import { EditorChromePageState, SelectionPageState } from './IndexPageState';

export interface SelectionToolBridge {
  state: SelectionPageState;
  chrome: EditorChromePageState;
  getContext: () => common.Context | undefined;
  getSession: () => EditorSession;
  updateSession: (session: EditorSession, recordHistory?: boolean) => void;
  requestPreview: (delay?: number) => void;
}

/**
 * 选区与像素画笔控制器。手势暂存点和取消令牌属于一次工具会话，不再泄漏到根页面。
 * 控制器只通过桥接更新项目会话，因此 ArkUI 组件仍保持无服务依赖。
 */
export class SelectionToolController {
  private strokePoints: PixelBrushPoint[] = [];
  private cancelToken: PixelBrushDocumentCancelToken | undefined = undefined;

  cancellable(): boolean { return this.cancelToken !== undefined; }

  async openSelectionBrushEditor(bridge: SelectionToolBridge, initialTool: string = 'brush'): Promise<void> {
    if (bridge.state.selectionBrushBusy) {
      return;
    }
    const layer = EditorPageQuery.layer(bridge.getSession(), bridge.getSession().selectedLayerId);
    if (layer === undefined || EditorPageQuery.layerLocked(bridge.getSession(), layer.id) || layer.assetUri.trim() === '' || layer.type === 'RAW' ||
      layer.type === GROUP_LAYER_TYPE || layer.type === ADJUSTMENT_LAYER_TYPE) {
      bridge.chrome.editorStatusMessage = '选区与像素画笔需要未锁定的本地像素图层';
      return;
    }
    bridge.state.selectionBrushTool = initialTool;
    bridge.state.selectionBrushBusy = true;
    bridge.state.selectionBrushMessage = '正在读取图层尺寸';
    try {
      const probe = await PixelBrushDocumentService.probeUri(layer.assetUri);
      bridge.state.selectionBrushImageWidth = probe.width;
      bridge.state.selectionBrushImageHeight = probe.height;
      bridge.state.selectionPolygonPreviewPoints = [];
      this.strokePoints = [];
      bridge.state.selectionShapeActive = false;
      bridge.state.selectionBrushCursorVisible = false;
      bridge.state.selectionBrushProgress = 0;
      bridge.state.selectionBrushPhase = '';
      bridge.state.selectionBrushMessage = bridge.getSession().document.selection === undefined
        ? '拖动创建选区，或直接在照片上涂抹'
        : '活动选区会限制画笔与橡皮的作用范围';
      bridge.state.showSelectionBrushDialog = true;
    } catch (error) {
      bridge.chrome.editorStatusMessage = (error as Error).message;
    } finally {
      bridge.state.selectionBrushBusy = false;
    }
  }

  closeSelectionBrushEditor(bridge: SelectionToolBridge): void {
    if (bridge.state.selectionBrushBusy) {
      return;
    }
    bridge.state.showSelectionBrushDialog = false;
    this.strokePoints = [];
    bridge.state.selectionPolygonPreviewPoints = [];
    bridge.state.selectionShapeActive = false;
    bridge.state.selectionBrushCursorVisible = false;
  }

  cancelSelectionBrushTask(bridge: SelectionToolBridge): void {
    if (this.cancelToken !== undefined) {
      PixelBrushDocumentService.cancel(this.cancelToken);
      bridge.state.selectionBrushMessage = '正在取消本次笔触';
    }
  }

  selectSelectionBrushTool(bridge: SelectionToolBridge, tool: string): void {
    bridge.state.selectionBrushTool = tool;
    bridge.state.selectionPolygonPreviewPoints = [];
    this.strokePoints = [];
    bridge.state.selectionShapeActive = false;
    bridge.state.selectionBrushMessage = tool === 'polygon' ? '逐点轻触照片，至少 3 点后完成' : '直接在照片上操作';
  }

  updateSelectionBrushNumber(bridge: SelectionToolBridge, id: LumenSelectionBrushNumberId, value: number): void {
    if (id === 'feather') {
      bridge.state.selectionFeather = value;
    } else if (id === 'radius') {
      bridge.state.selectionBrushRadius = value / 2;
    } else if (id === 'hardness') {
      bridge.state.selectionBrushHardness = value;
    } else {
      bridge.state.selectionBrushFlow = value;
    }
  }

  selectionToolViewport(bridge: SelectionToolBridge): EditorToolViewportPresentation {
    return resolveEditorToolViewport(
      bridge.chrome.viewportWidth,
      bridge.chrome.viewportHeight,
      bridge.state.selectionBrushImageWidth,
      bridge.state.selectionBrushImageHeight,
      SELECTION_TOOL_VIEWPORT
    );
  }

  private selectionEditorPoint(bridge: SelectionToolBridge, touchX: number, touchY: number): SelectionPoint | undefined {
    return editorToolImagePoint(this.selectionToolViewport(bridge), touchX, touchY);
  }

  selectionShapePreviewRect(bridge: SelectionToolBridge): EditorToolPreviewRect {
    return editorToolPreviewRect(
      this.selectionToolViewport(bridge),
      bridge.state.selectionShapeStartX,
      bridge.state.selectionShapeStartY,
      bridge.state.selectionShapeEndX,
      bridge.state.selectionShapeEndY
    );
  }

  handleSelectionBrushTouch(bridge: SelectionToolBridge, event: TouchEvent): void {
    if (bridge.state.selectionBrushBusy) {
      return;
    }
    if (event.type === TouchType.Cancel) {
      this.strokePoints = [];
      bridge.state.selectionShapeActive = false;
      bridge.state.selectionBrushCursorVisible = false;
      return;
    }
    const touches = event.touches.length > 0 ? event.touches : event.changedTouches;
    if (touches.length === 0) {
      return;
    }
    const touch = touches[0];
    const point = this.selectionEditorPoint(bridge, touch.x, touch.y);
    if (point === undefined) {
      if (event.type === TouchType.Up && this.strokePoints.length > 0) {
        const outsideStroke = this.strokePoints.slice();
        this.strokePoints = [];
        bridge.state.selectionBrushCursorVisible = false;
        void this.commitSelectionPixelStroke(bridge, outsideStroke);
      }
      return;
    }
    bridge.state.selectionBrushCursorVisible = bridge.state.selectionBrushTool === 'brush' || bridge.state.selectionBrushTool === 'eraser';
    bridge.state.selectionBrushCursorX = touch.x;
    bridge.state.selectionBrushCursorY = touch.y;
    if (bridge.state.selectionBrushTool === 'rectangle' || bridge.state.selectionBrushTool === 'ellipse') {
      if (event.type === TouchType.Down) {
        bridge.state.selectionShapeActive = true;
        bridge.state.selectionShapeStartX = point.x;
        bridge.state.selectionShapeStartY = point.y;
      }
      bridge.state.selectionShapeEndX = point.x;
      bridge.state.selectionShapeEndY = point.y;
      if (event.type === TouchType.Up && bridge.state.selectionShapeActive) {
        bridge.state.selectionShapeActive = false;
        this.applyDraggedSelection(bridge, bridge.state.selectionBrushTool);
      }
      return;
    }
    if (bridge.state.selectionBrushTool === 'polygon') {
      if (event.type === TouchType.Down) {
        const nextPoints = bridge.state.selectionPolygonPreviewPoints.slice();
        nextPoints.push(point);
        bridge.state.selectionPolygonPreviewPoints = nextPoints;
        bridge.state.selectionBrushMessage = `${nextPoints.length} 个顶点；至少 3 个后点“完成多边形”`;
      }
      return;
    }
    if (event.type === TouchType.Down) {
      this.strokePoints = [];
    }
    const pressure = editorBrushPressure(touch.pressure);
    const brushPoint: PixelBrushPoint = { x: point.x, y: point.y, pressure };
    const previous = this.strokePoints.length === 0
      ? undefined : this.strokePoints[this.strokePoints.length - 1];
    if (previous === undefined || Math.abs(previous.x - brushPoint.x) + Math.abs(previous.y - brushPoint.y) >= 1) {
      this.strokePoints.push(brushPoint);
    }
    if (event.type === TouchType.Up) {
      const strokePoints = this.strokePoints.slice();
      this.strokePoints = [];
      bridge.state.selectionBrushCursorVisible = false;
      void this.commitSelectionPixelStroke(bridge, strokePoints);
    }
  }

  private selectionTarget(bridge: SelectionToolBridge): SelectionTargetInput {
    return {
      targetLayerId: bridge.getSession().selectedLayerId,
      width: bridge.state.selectionBrushImageWidth,
      height: bridge.state.selectionBrushImageHeight,
      combineMode: bridge.state.selectionCombineMode,
      featherRadius: bridge.state.selectionFeather
    };
  }

  private applyDraggedSelection(bridge: SelectionToolBridge, kind: string): void {
    const x = Math.min(bridge.state.selectionShapeStartX, bridge.state.selectionShapeEndX);
    const y = Math.min(bridge.state.selectionShapeStartY, bridge.state.selectionShapeEndY);
    const width = Math.abs(bridge.state.selectionShapeEndX - bridge.state.selectionShapeStartX);
    const height = Math.abs(bridge.state.selectionShapeEndY - bridge.state.selectionShapeStartY);
    if (width < 1 || height < 1) {
      bridge.state.selectionBrushMessage = '选区范围太小，请重新拖动';
      return;
    }
    try {
      const nextSession = kind === 'ellipse'
        ? SelectionService.applyEllipse(bridge.getSession(), this.selectionTarget(bridge), { x, y, width, height })
        : SelectionService.applyRectangle(bridge.getSession(), this.selectionTarget(bridge), { x, y, width, height });
      bridge.updateSession(nextSession);
      bridge.state.selectionBrushMessage = kind === 'ellipse' ? '椭圆选区已建立' : '矩形选区已建立';
      bridge.chrome.editorStatusMessage = bridge.state.selectionBrushMessage;
    } catch (error) {
      bridge.state.selectionBrushMessage = (error as SelectionError).message;
    }
  }

  finishPolygonSelection(bridge: SelectionToolBridge): void {
    if (bridge.state.selectionPolygonPreviewPoints.length < 3) {
      bridge.state.selectionBrushMessage = '自由多边形至少需要 3 个顶点';
      return;
    }
    try {
      const nextSession = SelectionService.applyPolygon(
        bridge.getSession(),
        this.selectionTarget(bridge),
        bridge.state.selectionPolygonPreviewPoints
      );
      bridge.updateSession(nextSession);
      bridge.state.selectionPolygonPreviewPoints = [];
      bridge.state.selectionBrushMessage = '自由多边形选区已建立';
      bridge.chrome.editorStatusMessage = bridge.state.selectionBrushMessage;
    } catch (error) {
      bridge.state.selectionBrushMessage = (error as SelectionError).message;
    }
  }

  invertActiveSelection(bridge: SelectionToolBridge): void {
    try {
      bridge.updateSession(SelectionService.invert(bridge.getSession()));
      bridge.state.selectionBrushMessage = '活动选区已反选';
    } catch (error) {
      bridge.state.selectionBrushMessage = (error as SelectionError).message;
    }
  }

  clearActiveSelection(bridge: SelectionToolBridge): void {
    const nextSession = SelectionService.clear(bridge.getSession());
    if (nextSession !== bridge.getSession()) {
      bridge.updateSession(nextSession);
    }
    bridge.state.selectionBrushMessage = '活动选区已清除';
  }

  private selectedPixelBrushColor(bridge: SelectionToolBridge): PixelBrushColor {
    return {
      red: Math.round(bridge.state.selectionBrushRed),
      green: Math.round(bridge.state.selectionBrushGreen),
      blue: Math.round(bridge.state.selectionBrushBlue),
      alpha: 255
    };
  }

  private async commitSelectionPixelStroke(bridge: SelectionToolBridge, points: PixelBrushPoint[]): Promise<void> {
    const hostContext = bridge.getContext();
    if (hostContext === undefined || points.length === 0 || bridge.state.selectionBrushBusy) {
      return;
    }
    const token = PixelBrushDocumentService.createCancelToken();
    this.cancelToken = token;
    bridge.state.selectionBrushBusy = true;
    bridge.state.selectionBrushProgress = 0;
    bridge.state.selectionBrushMessage = bridge.state.selectionBrushTool === 'eraser' ? '正在擦除像素' : '正在绘制像素';
    const stroke: PixelBrushStroke = {
      mode: bridge.state.selectionBrushTool === 'eraser' ? 'erase' : 'paint',
      points,
      radius: bridge.state.selectionBrushRadius,
      hardness: bridge.state.selectionBrushHardness / 100,
      flow: bridge.state.selectionBrushFlow / 100,
      color: this.selectedPixelBrushColor(bridge)
    };
    try {
      const result = await PixelBrushDocumentService.applyToSelectedLayer(
        hostContext,
        bridge.getSession(),
        {
          stroke,
          useActiveSelection: bridge.state.selectionBrushUseSelection,
          outputBaseName: `${EditorPageQuery.layerName(bridge.getSession(), bridge.getSession().selectedLayerId)}-像素笔触`
        },
        token,
        (progress: PixelBrushDocumentProgress): void => {
          bridge.state.selectionBrushProgress = Math.round(progress.fraction * 100);
          bridge.state.selectionBrushPhase = pixelBrushPhaseLabel(progress.phase);
        }
      );
      bridge.updateSession(result.session);
      bridge.requestPreview(0);
      bridge.state.selectionBrushImageWidth = result.documentResult.width;
      bridge.state.selectionBrushImageHeight = result.documentResult.height;
      bridge.state.selectionBrushProgress = 100;
      bridge.state.selectionBrushPhase = '完成';
      bridge.state.selectionBrushMessage = `${stroke.mode === 'erase' ? '橡皮擦' : '画笔'}已修改 ` +
        `${result.documentResult.affectedPixelCount} 个像素${result.documentResult.selectionApplied ? '（受活动选区限制）' : ''}`;
      bridge.chrome.editorStatusMessage = bridge.state.selectionBrushMessage;
    } catch (error) {
      const brushError = error as PixelBrushError;
      bridge.state.selectionBrushMessage = brushError.code === 'CANCELLED'
        ? '已取消本次笔触' : (brushError.message === '' ? '像素笔触处理失败' : brushError.message);
    } finally {
      if (this.cancelToken === token) {
        this.cancelToken = undefined;
      }
      bridge.state.selectionBrushBusy = false;
    }
  }
}
