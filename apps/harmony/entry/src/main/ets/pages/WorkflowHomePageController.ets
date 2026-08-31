import { common } from '@kit.AbilityKit';
import {
  LumenHomeJobActionId,
  LumenHomeJobPresentation
} from '../components/LumenHomeComponents';
import { WorkflowJob } from '../models/LandscapeWorkflow';
import { AnalyticsOutputKind } from '../services/backend/AnalyticsEventMath';
import { ProjectRepositoryService } from '../services/project/ProjectRepositoryService';
import {
  WorkflowArtifactSaveController,
  WorkflowArtifactSaveKind
} from '../services/workflow/WorkflowArtifactSaveController';
import { WorkflowCatalogService } from '../services/workflow/WorkflowCatalogService';
import { WorkflowJobService } from '../services/workflow/WorkflowJobService';
import { findWorkflowOutputLayerId } from '../services/workflow/WorkflowOutputDeliveryMath';
import {
  hasWorkflowImageSequence,
  primaryWorkflowImageArtifact,
  primaryWorkflowRadianceArtifact,
  primaryWorkflowVideoArtifact,
  workflowCanCancel,
  workflowCanResume,
  WorkflowJobMenuAction,
  workflowJobMenuSpecs,
  workflowStatusLabel
} from '../services/workflow/WorkflowPresentationMath';
import { WorkflowPageState } from './IndexPageState';
import { WorkflowWorkbenchPageController } from './WorkflowWorkbenchPageController';

export interface WorkflowHomePageBridge {
  state: WorkflowPageState;
  getContext: () => common.Context | undefined;
  openProject: (projectId: string, preferredLayerId?: string) => boolean;
  openWorkbench: (job: WorkflowJob) => void;
  openTemporal: (job: WorkflowJob) => void;
  openTimelapse: (job: WorkflowJob) => void;
  hasTemporalManifest: (job: WorkflowJob) => boolean;
  hasTimelapseManifest: (job: WorkflowJob) => boolean;
  temporalKind: (job: WorkflowJob) => string;
  rerun: (job: WorkflowJob) => Promise<void>;
  resume: (jobId: string) => Promise<void>;
  pause: (jobId: string) => void;
  cancel: (jobId: string) => void;
  retryDelivery: (job: WorkflowJob) => Promise<void>;
  editRecipe: (job: WorkflowJob) => void;
  reportFailure: (title: string, description: string) => void;
  trackDeliveryFailure: (job: WorkflowJob, kind: AnalyticsOutputKind, error: Error) => void;
  trackDeliveryFailureCode: (job: WorkflowJob, kind: AnalyticsOutputKind, code?: string) => void;
}

/** 首页工作流任务的展示、菜单分发和结果保存控制器。 */
export class WorkflowHomePageController {
  title(job: WorkflowJob): string {
    try {
      return WorkflowCatalogService.getContract(job.workflowKind).displayName;
    } catch (_error) {
      return '风光任务';
    }
  }

  presentations(bridge: WorkflowHomePageBridge): LumenHomeJobPresentation[] {
    const result: LumenHomeJobPresentation[] = [];
    for (let index = 0; index < bridge.state.workflowJobs.length; index += 1) {
      const job = bridge.state.workflowJobs[index];
      result.push({
        job,
        title: this.title(job),
        statusLabel: workflowStatusLabel(job.status),
        deliveryBusy: bridge.state.workflowDeliveryBusyJobId === job.jobId,
        hasTemporalCandidates: bridge.hasTemporalManifest(job),
        hasVideo: primaryWorkflowVideoArtifact(job.outputs) !== undefined,
        hasImageSequence: hasWorkflowImageSequence(job.outputs),
        hasImage: primaryWorkflowImageArtifact(job.outputs) !== undefined,
        canResume: workflowCanResume(job.status, job.failure?.recoverable === true),
        canCancel: workflowCanCancel(job.status),
        menuItems: this.menu(bridge, job)
      });
    }
    return result;
  }

  handleAction(bridge: WorkflowHomePageBridge, id: LumenHomeJobActionId, job: WorkflowJob): void {
    if (id === 'open-workbench') bridge.openWorkbench(job);
    else if (id === 'candidates') bridge.openTemporal(job);
    else if (id === 'save-video') void this.saveArtifact(bridge, job, 'video');
    else if (id === 'save-sequence') void this.saveArtifact(bridge, job, 'sequence');
    else if (id === 'save-image') void this.saveArtifact(bridge, job, 'image');
    else if (id === 'open-project') this.openProject(bridge, job);
    else if (id === 'resume') void bridge.resume(job.jobId);
    else if (id === 'pause') bridge.pause(job.jobId);
    else if (id === 'cancel') bridge.cancel(job.jobId);
  }

  private openProject(bridge: WorkflowHomePageBridge, job: WorkflowJob): void {
    const context = bridge.getContext();
    if (context === undefined) return;
    try {
      const task = WorkflowJobService.loadTask(context, job.taskId);
      if (task === undefined) throw new Error('任务关联的项目记录已不存在');
      const primary = primaryWorkflowImageArtifact(job.outputs);
      let preferredLayerId: string | undefined = undefined;
      if (primary !== undefined) {
        const project = ProjectRepositoryService.loadProjectSnapshot(context, task.projectId);
        if (project === undefined) throw new Error('任务关联的项目无法读取');
        preferredLayerId = findWorkflowOutputLayerId(project.document.layers, job.jobId, primary.artifactId);
        if (preferredLayerId === undefined) {
          throw new Error('成片尚未加入项目，请在任务菜单选择「核对并重新加入项目」后再继续精调');
        }
      }
      // 按稳定来源ID定位当前任务成片，不能沿用旧项目最后选中的锁定诊断图。
      if (!bridge.openProject(task.projectId, preferredLayerId)) throw new Error('项目未能打开，请稍后重试');
      WorkflowWorkbenchPageController.close(bridge.state);
    } catch (error) {
      bridge.state.workflowStatusMessage = `无法继续精调：${WorkflowJobService.formatError(error as Error)}`;
      WorkflowWorkbenchPageController.feedback(bridge.state, job.jobId, bridge.state.workflowStatusMessage);
    }
  }

  private menu(bridge: WorkflowHomePageBridge, job: WorkflowJob): MenuElement[] {
    const specs = workflowJobMenuSpecs({
      status: job.status,
      failureRecoverable: job.failure?.recoverable === true,
      hasFailure: job.failure !== undefined,
      temporalKind: bridge.temporalKind(job),
      hasTemporalManifest: bridge.hasTemporalManifest(job),
      hasTimelapseReview: bridge.hasTimelapseManifest(job),
      hasImage: primaryWorkflowImageArtifact(job.outputs) !== undefined,
      hasRadiance: primaryWorkflowRadianceArtifact(job.outputs) !== undefined
    });
    const items: MenuElement[] = [{ value: '打开工作台', action: () => bridge.openWorkbench(job) }];
    for (let index = 0; index < specs.length; index += 1) {
      const spec = specs[index];
      items.push({ value: spec.label, action: () => this.handleMenuAction(bridge, spec.action, job) });
    }
    return items;
  }

  private handleMenuAction(bridge: WorkflowHomePageBridge, action: WorkflowJobMenuAction,
    job: WorkflowJob): void {
    if (action === 'open-project') this.openProject(bridge, job);
    else if (action === 'candidates') bridge.openTemporal(job);
    else if (action === 'rerun') void bridge.rerun(job);
    else if (action === 'timelapse-review') bridge.openTimelapse(job);
    else if (action === 'resume') void bridge.resume(job.jobId);
    else if (action === 'edit-recipe') bridge.editRecipe(job);
    else if (action === 'save-image') void this.saveArtifact(bridge, job, 'image');
    else if (action === 'retry-delivery') void bridge.retryDelivery(job);
    else if (action === 'save-radiance') void this.saveArtifact(bridge, job, 'radiance');
    else if (action === 'show-failure') {
      bridge.state.workflowStatusMessage = `处理失败：${job.failure?.message ?? '请检查素材后重试'}`;
      WorkflowWorkbenchPageController.feedback(bridge.state, job.jobId, bridge.state.workflowStatusMessage);
    } else {
      const failure = job.failure?.message ?? '处理失败，请检查素材后重试';
      const title = this.title(job);
      bridge.reportFailure(`${title}处理失败`, `任务：${title}\n问题：${failure}`);
    }
  }

  private async saveArtifact(bridge: WorkflowHomePageBridge, job: WorkflowJob,
    kind: WorkflowArtifactSaveKind): Promise<void> {
    const context = bridge.getContext();
    if (context === undefined || bridge.state.workflowDeliveryBusyJobId !== '') return;
    bridge.state.workflowDeliveryBusyJobId = job.jobId;
    bridge.state.workflowStatusMessage = WorkflowArtifactSaveController.pendingMessage(kind);
    WorkflowWorkbenchPageController.feedback(bridge.state, job.jobId, bridge.state.workflowStatusMessage);
    try {
      const result = await WorkflowArtifactSaveController.save(
        context as common.UIAbilityContext, job, this.title(job), kind
      );
      bridge.state.workflowStatusMessage = result.message;
      WorkflowWorkbenchPageController.feedback(bridge.state, job.jobId, result.message);
      if (result.failed) {
        if (result.error !== undefined) {
          bridge.trackDeliveryFailure(job, result.analyticsKind, result.error);
        } else {
          bridge.trackDeliveryFailureCode(job, result.analyticsKind, result.errorCode);
        }
      }
    } finally {
      bridge.state.workflowDeliveryBusyJobId = '';
    }
  }
}
