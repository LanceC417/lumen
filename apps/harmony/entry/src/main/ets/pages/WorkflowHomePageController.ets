import { common } from '@kit.AbilityKit';
import {
  LumenHomeJobActionId,
  LumenHomeJobPresentation
} from '../components/LumenHomeComponents';
import { WorkflowJob } from '../models/LandscapeWorkflow';
import { AnalyticsOutputKind } from '../services/backend/AnalyticsEventMath';
import {
  WorkflowArtifactSaveController,
  WorkflowArtifactSaveKind
} from '../services/workflow/WorkflowArtifactSaveController';
import { WorkflowCatalogService } from '../services/workflow/WorkflowCatalogService';
import { WorkflowJobService } from '../services/workflow/WorkflowJobService';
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

export interface WorkflowHomePageBridge {
  state: WorkflowPageState;
  getContext: () => common.Context | undefined;
  openProject: (projectId: string) => void;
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
    if (id === 'candidates') bridge.openTemporal(job);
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
    const task = WorkflowJobService.loadTask(context, job.taskId);
    if (task !== undefined) bridge.openProject(task.projectId);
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
    const items: MenuElement[] = [];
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
    try {
      const result = await WorkflowArtifactSaveController.save(
        context as common.UIAbilityContext, job, this.title(job), kind
      );
      bridge.state.workflowStatusMessage = result.message;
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
