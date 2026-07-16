import { common } from '@kit.AbilityKit';
import { EditorLayer, EditorSession } from '../../models/EditorSession';
import { LayerMaskKind, MaskSize } from '../../models/LayerMaskContracts';
import { WorkflowEditableResultMetadata } from '../../models/WorkflowEditableResult';
import { EditorSessionService } from '../editor/EditorSessionService';
import { LocalRepairDocumentService } from '../editor/LocalRepairDocumentService';
import { RasterMaskService } from '../editor/RasterMaskService';
import { WorkflowEditableResultService } from './WorkflowEditableResultService';
import {
  resolveWorkflowManualTakeoverPlan,
  WorkflowManualArtifactLike,
  WorkflowManualLayerLike,
  WorkflowManualTakeoverPlan
} from './WorkflowManualTakeoverRules';

export interface WorkflowManualTakeoverResult {
  session: EditorSession;
  plan: WorkflowManualTakeoverPlan;
  maskReady: boolean;
  message: string;
}

/**
 * 把工作流诊断产物接到现有图层、蒙版和像素修补底座。
 *
 * HDR/景深/全景使用诊断覆盖层与持久化结果遮罩，后续可进入已有像素修补；真正的
 * 来源帧替换只由来源帧刷完成。银河双坐标任务会把星空、地景结果展开，并把天空覆盖率
 * 复制为可撤销、可继续画笔精修的蒙版。
 */
export class WorkflowManualTakeoverService {
  static resolve(context: common.Context, session: EditorSession,
    selectedLayerId: string): WorkflowManualTakeoverPlan | undefined {
    const selected = WorkflowManualTakeoverService.findLayer(session, selectedLayerId);
    if (selected === undefined) {
      return undefined;
    }
    const reopened = WorkflowEditableResultService.reopenLayerRecipe(context, selected);
    return WorkflowManualTakeoverService.resolveFromMetadata(session, reopened.metadata);
  }

  static resolveFromMetadata(session: EditorSession,
    metadata: WorkflowEditableResultMetadata): WorkflowManualTakeoverPlan | undefined {
    const artifacts: WorkflowManualArtifactLike[] = [];
    for (let artifactIndex = 0; artifactIndex < metadata.artifacts.length; artifactIndex += 1) {
      const artifact = metadata.artifacts[artifactIndex];
      artifacts.push({
        artifactId: artifact.artifactId,
        role: artifact.role,
        uri: artifact.uri
      } as WorkflowManualArtifactLike);
    }
    const layers: WorkflowManualLayerLike[] = [];
    for (let layerIndex = 0; layerIndex < session.document.layers.length; layerIndex += 1) {
      const layer = session.document.layers[layerIndex];
      layers.push({
        id: layer.id,
        sourceWorkflowJobId: layer.sourceWorkflowJobId,
        sourceArtifactId: layer.sourceArtifactId
      } as WorkflowManualLayerLike);
    }
    return resolveWorkflowManualTakeoverPlan(
      metadata.workflowKind,
      metadata.jobId,
      artifacts,
      layers
    );
  }

  static async prepare(context: common.Context, session: EditorSession,
    selectedLayerId: string): Promise<WorkflowManualTakeoverResult> {
    const plan = WorkflowManualTakeoverService.resolve(context, session, selectedLayerId);
    if (plan === undefined) {
      throw new Error('当前工作流结果没有可安全接管的结果图层');
    }
    let next = WorkflowManualTakeoverService.setDiagnosticsVisible(session, plan, true);
    for (let index = 0; index < plan.diagnosticLayerIds.length; index += 1) {
      next = EditorSessionService.setLayerOpacity(next, plan.diagnosticLayerIds[index], 0.58);
    }
    if (plan.useEditableGalaxyComposite) {
      next = WorkflowManualTakeoverService.setLayerVisible(next, plan.resultLayerId, true);
      // supportRoles 的稳定顺序是星空、地景。最终缩星结果提供天空，独立地景堆栈在其下托底。
      next = WorkflowManualTakeoverService.setLayerVisible(next, plan.supportLayerIds[0], false);
      next = WorkflowManualTakeoverService.setLayerVisible(next, plan.supportLayerIds[1], true);
      next = WorkflowManualTakeoverService.placeGalaxyResultAboveGround(next, plan);
    }
    next = WorkflowManualTakeoverService.ensureLayerUnlocked(next, plan.editLayerId);
    next = EditorSessionService.updateSelectedLayer(next, plan.editLayerId);

    let maskReady = WorkflowManualTakeoverService.layerHasMask(next, plan.editLayerId);
    let maskFailure = '';
    if (!maskReady) {
      try {
        next = await WorkflowManualTakeoverService.createTakeoverMask(context, next, plan);
        maskReady = WorkflowManualTakeoverService.layerHasMask(next, plan.editLayerId);
      } catch (error) {
        maskFailure = (error as Error).message;
      }
    }
    const diagnosticMessage = plan.diagnosticLayerIds.length === 0
      ? '当前结果没有可精确显示的诊断覆盖层'
      : `${plan.definition.diagnosticLabel}已显示`;
    const missingMessage = plan.missingDiagnosticRoles.length === 0 || plan.diagnosticLayerIds.length === 0
      ? '' : '；部分诊断覆盖层未随结果生成';
    const maskMessage = maskFailure === '' ? '' : `；范围蒙版未建立：${maskFailure}`;
    return {
      session: next,
      plan,
      maskReady,
      message: `${diagnosticMessage}，可继续编辑${plan.definition.maskLabel}或像素修补` +
        `${missingMessage}${maskMessage}`
    };
  }

  static diagnosticsVisible(session: EditorSession, plan: WorkflowManualTakeoverPlan): boolean {
    if (plan.diagnosticLayerIds.length === 0) {
      return false;
    }
    for (let index = 0; index < plan.diagnosticLayerIds.length; index += 1) {
      const layer = WorkflowManualTakeoverService.findLayer(session, plan.diagnosticLayerIds[index]);
      if (layer === undefined || !layer.visible) {
        return false;
      }
    }
    return true;
  }

  static setDiagnosticsVisible(session: EditorSession, plan: WorkflowManualTakeoverPlan,
    visible: boolean): EditorSession {
    let next = session;
    for (let index = 0; index < plan.diagnosticLayerIds.length; index += 1) {
      next = WorkflowManualTakeoverService.setLayerVisible(next, plan.diagnosticLayerIds[index], visible);
    }
    return next;
  }

  private static async createTakeoverMask(context: common.Context, session: EditorSession,
    plan: WorkflowManualTakeoverPlan): Promise<EditorSession> {
    const target = WorkflowManualTakeoverService.findLayer(session, plan.editLayerId);
    if (target === undefined || target.assetUri.trim() === '') {
      throw new Error('接管图层没有可读取的像素结果');
    }
    const probe = await LocalRepairDocumentService.probeUri(target.assetUri);
    const size: MaskSize = { width: probe.width, height: probe.height };
    let coverage: Uint8Array;
    if (plan.useEditableGalaxyComposite && plan.seedMaskUri.trim() !== '') {
      const loaded = await RasterMaskService.load(plan.seedMaskUri, size);
      coverage = loaded.coverage;
    } else {
      coverage = new Uint8Array(probe.pixelCount);
      coverage.fill(255);
    }
    const descriptor = await RasterMaskService.createFromCoverage(
      context,
      size,
      coverage,
      plan.definition.maskKind as LayerMaskKind
    );
    const attached = EditorSessionService.attachLayerMask(session, plan.editLayerId, descriptor);
    if (attached === session) {
      throw new Error('接管图层无法挂接可编辑蒙版');
    }
    return attached;
  }

  private static placeGalaxyResultAboveGround(session: EditorSession,
    plan: WorkflowManualTakeoverPlan): EditorSession {
    if (plan.supportLayerIds.length !== 2) {
      return session;
    }
    const resultLayerId = plan.resultLayerId;
    const groundLayerId = plan.supportLayerIds[1];
    if (groundLayerId === '') {
      return session;
    }
    let next = session;
    let guard = 0;
    while (WorkflowManualTakeoverService.layerIndex(next, resultLayerId) <
      WorkflowManualTakeoverService.layerIndex(next, groundLayerId) && guard < next.document.layers.length) {
      const moved = EditorSessionService.moveLayerUp(next, resultLayerId);
      if (moved === next) {
        break;
      }
      next = moved;
      guard += 1;
    }
    return next;
  }

  private static ensureLayerUnlocked(session: EditorSession, layerId: string): EditorSession {
    const layer = WorkflowManualTakeoverService.findLayer(session, layerId);
    if (layer === undefined || !layer.locked) {
      return session;
    }
    return EditorSessionService.toggleLayerLock(session, layerId);
  }

  private static setLayerVisible(session: EditorSession, layerId: string, visible: boolean): EditorSession {
    const layer = WorkflowManualTakeoverService.findLayer(session, layerId);
    if (layer === undefined || layer.visible === visible) {
      return session;
    }
    return EditorSessionService.updateLayerVisibility(session, layerId);
  }

  private static layerHasMask(session: EditorSession, layerId: string): boolean {
    const layer = WorkflowManualTakeoverService.findLayer(session, layerId);
    return layer !== undefined && layer.maskUri !== undefined && layer.maskUri.trim() !== '';
  }

  private static findLayer(session: EditorSession, layerId: string): EditorLayer | undefined {
    for (let index = 0; index < session.document.layers.length; index += 1) {
      if (session.document.layers[index].id === layerId) {
        return session.document.layers[index];
      }
    }
    return undefined;
  }

  private static layerIndex(session: EditorSession, layerId: string): number {
    for (let index = 0; index < session.document.layers.length; index += 1) {
      if (session.document.layers[index].id === layerId) {
        return index;
      }
    }
    return -1;
  }
}
