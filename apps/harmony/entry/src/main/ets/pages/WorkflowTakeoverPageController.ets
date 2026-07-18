import { common } from '@kit.AbilityKit';
import { EditorSession } from '../models/EditorSession';
import { WorkflowManualTakeoverResult, WorkflowManualTakeoverService } from
  '../services/workflow/WorkflowManualTakeoverService';
import { WorkflowManualTakeoverPlan } from '../services/workflow/WorkflowManualTakeoverRules';
import { WorkflowJobService } from '../services/workflow/WorkflowJobService';
import { EditorPageQuery } from './EditorPageQuery';
import { EditorChromePageState, WorkflowPageState } from './IndexPageState';

export interface WorkflowTakeoverPageBridge {
  state: WorkflowPageState;
  chrome: EditorChromePageState;
  getContext: () => common.Context | undefined;
  getSession: () => EditorSession;
  pixelOperationBusy: () => boolean;
  updateSession: (session: EditorSession, recordHistory?: boolean) => void;
  syncDraft: (session: EditorSession) => void;
  selectInspector: () => void;
  openMask: () => Promise<void>;
  openRepair: (mode: string) => Promise<void>;
}

/** 工作流结果的诊断覆盖层、结果遮罩和像素修补接管控制器。 */
export class WorkflowTakeoverPageController {
  hasRecipe(bridge: WorkflowTakeoverPageBridge): boolean {
    const session = bridge.getSession();
    const layer = EditorPageQuery.layer(session, session.selectedLayerId);
    return layer !== undefined && (layer.workflowResult !== undefined ||
      (layer.sourceWorkflowJobId !== undefined && layer.sourceArtifactId !== undefined));
  }

  plan(bridge: WorkflowTakeoverPageBridge): WorkflowManualTakeoverPlan | undefined {
    const session = bridge.getSession();
    const layer = EditorPageQuery.layer(session, session.selectedLayerId);
    if (layer === undefined || layer.workflowResult === undefined) return undefined;
    return WorkflowManualTakeoverService.resolveFromMetadata(session, layer.workflowResult);
  }

  title(bridge: WorkflowTakeoverPageBridge): string {
    const plan = this.plan(bridge);
    return plan === undefined ? '手动接管' : plan.definition.title;
  }

  guidance(bridge: WorkflowTakeoverPageBridge): string {
    const plan = this.plan(bridge);
    return plan === undefined
      ? '显示诊断图，并把结果接入遮罩和像素修补。'
      : plan.definition.guidance;
  }

  maskActionLabel(bridge: WorkflowTakeoverPageBridge): string {
    const plan = this.plan(bridge);
    return plan?.definition.workflowKind === 'milky-way-star-reduction' ? '编辑天空边界' : '编辑结果遮罩';
  }

  diagnosticsVisible(bridge: WorkflowTakeoverPageBridge): boolean {
    const plan = this.plan(bridge);
    return plan !== undefined && WorkflowManualTakeoverService.diagnosticsVisible(bridge.getSession(), plan);
  }

  async prepare(bridge: WorkflowTakeoverPageBridge): Promise<WorkflowManualTakeoverResult | undefined> {
    const context = bridge.getContext();
    if (context === undefined || bridge.state.workflowInFlight || bridge.pixelOperationBusy()) {
      bridge.chrome.editorStatusMessage = bridge.state.workflowInFlight
        ? '工作流仍在处理，完成后才能手动接管'
        : '当前像素操作尚未完成，请稍后再试';
      return undefined;
    }
    try {
      const session = bridge.getSession();
      const prepared = await WorkflowManualTakeoverService.prepare(context, session, session.selectedLayerId);
      bridge.updateSession(prepared.session);
      bridge.syncDraft(prepared.session);
      bridge.selectInspector();
      bridge.chrome.editorStatusMessage = prepared.message;
      return prepared;
    } catch (error) {
      bridge.chrome.editorStatusMessage = WorkflowJobService.formatError(error as Error);
      return undefined;
    }
  }

  toggleDiagnostics(bridge: WorkflowTakeoverPageBridge): void {
    const plan = this.plan(bridge);
    if (plan === undefined) {
      void this.prepare(bridge);
      return;
    }
    if (plan.diagnosticLayerIds.length === 0) {
      bridge.chrome.editorStatusMessage = '当前结果没有可精确显示的诊断覆盖层，可直接编辑结果遮罩或像素修补';
      return;
    }
    const session = bridge.getSession();
    const nextVisible = !WorkflowManualTakeoverService.diagnosticsVisible(session, plan);
    bridge.updateSession(WorkflowManualTakeoverService.setDiagnosticsVisible(session, plan, nextVisible));
    bridge.chrome.editorStatusMessage = nextVisible
      ? `${plan.definition.diagnosticLabel}已显示`
      : `${plan.definition.diagnosticLabel}已隐藏`;
  }

  async editMask(bridge: WorkflowTakeoverPageBridge): Promise<void> {
    const prepared = await this.prepare(bridge);
    if (prepared === undefined) return;
    if (!prepared.maskReady) {
      bridge.chrome.editorStatusMessage = '诊断图已打开，但当前结果尺寸无法建立可编辑结果遮罩';
      return;
    }
    await bridge.openMask();
  }

  async openRepair(bridge: WorkflowTakeoverPageBridge, mode: string): Promise<void> {
    const prepared = await this.prepare(bridge);
    if (prepared !== undefined) await bridge.openRepair(mode === 'clone' ? 'clone' : 'heal');
  }
}
