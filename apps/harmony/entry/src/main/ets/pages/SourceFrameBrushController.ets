import { common } from '@kit.AbilityKit';
import { LumenSourceFrameBrushNumberId } from '../components/LumenSourceFrameBrushDialog';
import { EditorSession } from '../models/EditorSession';
import { editorBrushPressure } from '../services/editor/EditorInputPolicy';
import { PixelBrushPoint } from '../models/PixelBrushContracts';
import { SelectionDescriptor } from '../models/SelectionContracts';
import {
  SourceFrameAlignmentManifest,
  SourceFrameBrushError,
  SourceFrameBrushProgress,
  SourceFrameBrushSource
} from '../models/SourceFrameBrushContracts';
import {
  editorToolImagePoint,
  EditorToolViewportPresentation,
  resolveEditorToolViewport,
  SOURCE_FRAME_TOOL_VIEWPORT
} from '../services/editor/EditorToolViewportMath';
import { sourceFrameBrushPhaseLabel } from '../services/editor/EditorOperationPresentationMath';
import {
  SourceFrameBrushCancelToken,
  SourceFrameBrushDocumentService
} from '../services/workflow/SourceFrameBrushDocumentService';
import { WorkflowManualTakeoverResult } from '../services/workflow/WorkflowManualTakeoverService';
import { WorkflowManualTakeoverPlan } from '../services/workflow/WorkflowManualTakeoverRules';
import { EditorPageQuery } from './EditorPageQuery';
import { EditorChromePageState, SourceFrameBrushPageState } from './IndexPageState';

export interface SourceFrameBrushBridge {
  state: SourceFrameBrushPageState;
  chrome: EditorChromePageState;
  getContext: () => common.Context | undefined;
  getSession: () => EditorSession;
  updateSession: (session: EditorSession, recordHistory?: boolean) => void;
  removePreview: (layerId: string) => void;
  requestPreview: (delay?: number) => void;
  prepareTakeover: () => Promise<WorkflowManualTakeoverResult | undefined>;
}

/**
 * HDR 与景深合成来源帧画笔控制器。
 * 配准清单、暂存文件链和取消令牌必须按工具会话成组释放，避免根页面遗漏清理分支。
 */
export class SourceFrameBrushController {
  private manifest: SourceFrameAlignmentManifest | undefined = undefined;
  private layerId: string = '';
  private originalUri: string = '';
  private stagedUris: string[] = [];
  private points: PixelBrushPoint[] = [];
  private cancelToken: SourceFrameBrushCancelToken | undefined = undefined;

  cancellable(): boolean { return this.cancelToken !== undefined; }

  supports(plan: WorkflowManualTakeoverPlan | undefined): boolean {
    return plan !== undefined && (plan.definition.workflowKind === 'hdr' ||
      plan.definition.workflowKind === 'focus-stack');
  }

  viewport(bridge: SourceFrameBrushBridge): EditorToolViewportPresentation {
    return resolveEditorToolViewport(
      bridge.chrome.viewportWidth,
      bridge.chrome.viewportHeight,
      bridge.state.sourceFrameBrushImageWidth,
      bridge.state.sourceFrameBrushImageHeight,
      SOURCE_FRAME_TOOL_VIEWPORT
    );
  }

  async open(bridge: SourceFrameBrushBridge): Promise<void> {
    if (bridge.state.sourceFrameBrushBusy) {
      return;
    }
    const takeover = await bridge.prepareTakeover();
    if (takeover === undefined || !this.supports(takeover.plan)) {
      bridge.chrome.editorStatusMessage = '来源帧逐像素刷只适用于 HDR 与景深合成主结果';
      return;
    }
    const context = bridge.getContext();
    if (context === undefined) {
      bridge.chrome.editorStatusMessage = '暂时无法读取来源帧，请重新打开项目';
      return;
    }
    bridge.state.sourceFrameBrushBusy = true;
    bridge.state.sourceFrameBrushMessage = '正在核验来源素材与完成时配准数据';
    try {
      const preparation = await SourceFrameBrushDocumentService.prepare(
        context, bridge.getSession(), takeover.plan.editLayerId
      );
      this.manifest = preparation.manifest;
      this.layerId = preparation.layerId;
      this.originalUri = preparation.resultUri;
      bridge.state.sourceFrameBrushStagedUri = preparation.resultUri;
      bridge.state.sourceFrameBrushImageWidth = preparation.width;
      bridge.state.sourceFrameBrushImageHeight = preparation.height;
      bridge.state.sourceFrameBrushSources = preparation.sources;
      bridge.state.sourceFrameBrushSelectedAssetId = preparation.selectedSourceAssetId;
      this.stagedUris = [];
      this.points = [];
      bridge.state.sourceFrameBrushStrokeCount = 0;
      bridge.state.sourceFrameBrushCursorVisible = false;
      bridge.state.sourceFrameBrushProgress = 0;
      bridge.state.sourceFrameBrushPhase = '';
      bridge.state.sourceFrameBrushMessage = '选择来源帧后直接在结果原始像素上涂抹；每一笔可在提交前撤销';
      bridge.state.showSourceFrameBrushDialog = true;
    } catch (error) {
      const brushError = error as SourceFrameBrushError;
      bridge.chrome.editorStatusMessage = brushError.message === '' ? '来源帧逐像素刷无法打开' : brushError.message;
    } finally {
      bridge.state.sourceFrameBrushBusy = false;
    }
  }

  selectSource(bridge: SourceFrameBrushBridge, selected: SourceFrameBrushSource): void {
    bridge.state.sourceFrameBrushSelectedAssetId = selected.assetId;
    bridge.state.sourceFrameBrushMessage = `已选择“${selected.displayName}”，下一笔将使用对齐后的源帧像素`;
  }

  private selectedSource(bridge: SourceFrameBrushBridge): SourceFrameBrushSource | undefined {
    for (let index = 0; index < bridge.state.sourceFrameBrushSources.length; index += 1) {
      const source = bridge.state.sourceFrameBrushSources[index];
      if (source.assetId === bridge.state.sourceFrameBrushSelectedAssetId) {
        return source;
      }
    }
    return undefined;
  }

  private point(bridge: SourceFrameBrushBridge, touchX: number, touchY: number): PixelBrushPoint | undefined {
    const mapped = editorToolImagePoint(this.viewport(bridge), touchX, touchY);
    return mapped === undefined ? undefined : { x: mapped.x, y: mapped.y, pressure: 1 };
  }

  handleTouch(bridge: SourceFrameBrushBridge, event: TouchEvent): void {
    if (bridge.state.sourceFrameBrushBusy) {
      return;
    }
    if (event.type === TouchType.Cancel) {
      this.points = [];
      bridge.state.sourceFrameBrushCursorVisible = false;
      return;
    }
    const touches = event.touches.length > 0 ? event.touches : event.changedTouches;
    if (touches.length === 0) {
      return;
    }
    const touch = touches[0];
    const point = this.point(bridge, touch.x, touch.y);
    if (point === undefined) {
      if (event.type === TouchType.Up && this.points.length > 0) {
        const outsideStroke = this.points.slice();
        this.points = [];
        bridge.state.sourceFrameBrushCursorVisible = false;
        void this.stageStroke(bridge, outsideStroke);
      }
      return;
    }
    bridge.state.sourceFrameBrushCursorVisible = true;
    bridge.state.sourceFrameBrushCursorX = touch.x;
    bridge.state.sourceFrameBrushCursorY = touch.y;
    if (event.type === TouchType.Down) {
      this.points = [];
    }
    point.pressure = editorBrushPressure(touch.pressure);
    const previous = this.points.length === 0 ? undefined : this.points[this.points.length - 1];
    if (previous === undefined || Math.abs(previous.x - point.x) + Math.abs(previous.y - point.y) >= 1) {
      this.points.push(point);
    }
    if (event.type === TouchType.Up) {
      const stroke = this.points.slice();
      this.points = [];
      bridge.state.sourceFrameBrushCursorVisible = false;
      void this.stageStroke(bridge, stroke);
    }
  }

  private async stageStroke(bridge: SourceFrameBrushBridge, points: PixelBrushPoint[]): Promise<void> {
    const context = bridge.getContext();
    const source = this.selectedSource(bridge);
    if (context === undefined || this.manifest === undefined || source === undefined || points.length === 0 ||
      bridge.state.sourceFrameBrushBusy || bridge.state.sourceFrameBrushStagedUri === '') {
      return;
    }
    const transform = SourceFrameBrushDocumentService.findTransform(this.manifest, source.assetId);
    if (transform === undefined) {
      bridge.state.sourceFrameBrushMessage = '所选来源帧没有完成时像素配准数据，已阻止处理';
      return;
    }
    const session = bridge.getSession();
    let selection: SelectionDescriptor | undefined = undefined;
    if (bridge.state.sourceFrameBrushUseSelection && session.document.selection !== undefined) {
      if (session.document.selection.targetLayerId !== this.layerId) {
        bridge.state.sourceFrameBrushMessage = '活动选区属于另一图层，请关闭选区限制或切回结果图层';
        return;
      }
      selection = session.document.selection;
    }
    const targetUri = bridge.state.sourceFrameBrushStagedUri;
    const token = SourceFrameBrushDocumentService.createCancelToken();
    this.cancelToken = token;
    bridge.state.sourceFrameBrushBusy = true;
    bridge.state.sourceFrameBrushProgress = 0;
    bridge.state.sourceFrameBrushPhase = '准备处理';
    bridge.state.sourceFrameBrushMessage = `正在从“${source.displayName}”混入对齐后的源帧像素`;
    try {
      const result = await SourceFrameBrushDocumentService.paint(context, {
        targetUri,
        sourceUri: source.localUri,
        sourceAssetId: source.assetId,
        stroke: {
          points,
          radius: bridge.state.sourceFrameBrushRadius,
          hardness: bridge.state.sourceFrameBrushHardness / 100,
          flow: bridge.state.sourceFrameBrushFlow / 100
        },
        manifest: this.manifest,
        transform,
        selection,
        outputBaseName: `${EditorPageQuery.layerName(session, this.layerId)}-${source.displayName}`
      }, token, (progress: SourceFrameBrushProgress): void => {
        bridge.state.sourceFrameBrushProgress = Math.round(progress.fraction * 100);
        bridge.state.sourceFrameBrushPhase = sourceFrameBrushPhaseLabel(progress.phase);
      });
      if (bridge.state.sourceFrameBrushStagedUri !== targetUri || this.layerId === '') {
        SourceFrameBrushDocumentService.discard(context, [result.assetUri]);
        bridge.state.sourceFrameBrushMessage = '暂存状态已变化，本次笔触未叠加';
        return;
      }
      this.stagedUris.push(result.assetUri);
      bridge.state.sourceFrameBrushStagedUri = result.assetUri;
      bridge.state.sourceFrameBrushStrokeCount = this.stagedUris.length;
      bridge.state.sourceFrameBrushProgress = 100;
      bridge.state.sourceFrameBrushPhase = '完成';
      bridge.state.sourceFrameBrushMessage = `已从“${source.displayName}”混入 ${result.affectedPixelCount} 个像素；提交前仍可撤销`;
    } catch (error) {
      const brushError = error as SourceFrameBrushError;
      bridge.state.sourceFrameBrushMessage = brushError.code === 'CANCELLED'
        ? '已取消当前笔触，之前暂存的笔触仍保留'
        : (brushError.message === '' ? '来源帧像素处理失败' : brushError.message);
    } finally {
      if (this.cancelToken === token) {
        this.cancelToken = undefined;
      }
      bridge.state.sourceFrameBrushBusy = false;
    }
  }

  undo(bridge: SourceFrameBrushBridge): void {
    if (bridge.state.sourceFrameBrushBusy || this.stagedUris.length === 0) {
      return;
    }
    const context = bridge.getContext();
    const removed = this.stagedUris.pop();
    if (context !== undefined && removed !== undefined) {
      SourceFrameBrushDocumentService.discard(context, [removed]);
    }
    bridge.state.sourceFrameBrushStagedUri = this.stagedUris.length === 0
      ? this.originalUri : this.stagedUris[this.stagedUris.length - 1];
    bridge.state.sourceFrameBrushStrokeCount = this.stagedUris.length;
    bridge.state.sourceFrameBrushMessage = this.stagedUris.length === 0
      ? '已回到打开来源刷时的结果' : `已撤销一笔，剩余 ${this.stagedUris.length} 笔`;
  }

  updateNumber(bridge: SourceFrameBrushBridge, id: LumenSourceFrameBrushNumberId, value: number): void {
    if (id === 'radius') {
      bridge.state.sourceFrameBrushRadius = value / 2;
    } else if (id === 'hardness') {
      bridge.state.sourceFrameBrushHardness = value;
    } else {
      bridge.state.sourceFrameBrushFlow = value;
    }
  }

  cancel(bridge: SourceFrameBrushBridge): void {
    if (this.cancelToken !== undefined) {
      SourceFrameBrushDocumentService.cancel(this.cancelToken);
      bridge.state.sourceFrameBrushMessage = '正在取消当前笔触';
    }
  }

  close(bridge: SourceFrameBrushBridge): void {
    if (bridge.state.sourceFrameBrushBusy) {
      return;
    }
    const context = bridge.getContext();
    if (context !== undefined) {
      SourceFrameBrushDocumentService.discard(context, this.stagedUris);
    }
    this.reset(bridge);
  }

  private reset(bridge: SourceFrameBrushBridge): void {
    bridge.state.showSourceFrameBrushDialog = false;
    bridge.state.sourceFrameBrushSources = [];
    bridge.state.sourceFrameBrushSelectedAssetId = '';
    bridge.state.sourceFrameBrushStagedUri = '';
    this.manifest = undefined;
    this.layerId = '';
    this.originalUri = '';
    this.stagedUris = [];
    this.points = [];
    bridge.state.sourceFrameBrushStrokeCount = 0;
    bridge.state.sourceFrameBrushCursorVisible = false;
    bridge.state.sourceFrameBrushProgress = 0;
    bridge.state.sourceFrameBrushPhase = '';
    bridge.state.sourceFrameBrushMessage = '';
    this.cancelToken = undefined;
  }

  commit(bridge: SourceFrameBrushBridge): void {
    if (bridge.state.sourceFrameBrushBusy || this.stagedUris.length === 0) {
      return;
    }
    const context = bridge.getContext();
    if (context === undefined) {
      bridge.state.sourceFrameBrushMessage = '暂时无法写入项目，请重试';
      return;
    }
    const finalUri = bridge.state.sourceFrameBrushStagedUri;
    try {
      const committed = SourceFrameBrushDocumentService.commitToLayer(
        bridge.getSession(), this.layerId, this.originalUri, finalUri
      );
      bridge.removePreview(this.layerId);
      bridge.updateSession(committed.session);
      bridge.requestPreview(0);
      SourceFrameBrushDocumentService.discard(context, this.stagedUris, finalUri);
      const count = this.stagedUris.length;
      this.stagedUris = [];
      this.reset(bridge);
      bridge.chrome.editorStatusMessage = `已提交 ${count} 笔来源帧像素，可使用项目撤销恢复`;
    } catch (error) {
      const brushError = error as SourceFrameBrushError;
      bridge.state.sourceFrameBrushMessage = brushError.message === ''
        ? '来源帧像素无法提交到项目' : brushError.message;
    }
  }
}
