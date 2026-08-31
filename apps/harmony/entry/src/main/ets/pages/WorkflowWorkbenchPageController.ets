import { common } from '@kit.AbilityKit';
import { LumenHomeJobActionId, LumenHomeJobPresentation } from '../components/LumenHomeComponents';
import { LumenWorkflowReviewPresentation } from '../components/LumenWorkflowStartDialog';
import { WorkflowAsset, WorkflowDiagnostic, WorkflowJob } from '../models/LandscapeWorkflow';
import { AssetSetRepositoryService } from '../services/workflow/AssetSetRepositoryService';
import { WorkflowCatalogService } from '../services/workflow/WorkflowCatalogService';
import { WorkflowJobService } from '../services/workflow/WorkflowJobService';
import { primaryWorkflowImageArtifact } from '../services/workflow/WorkflowPresentationMath';
import { workflowReviewQualityLabel } from '../services/workflow/WorkflowReviewMath';
import { EditorPageQuery } from './EditorPageQuery';
import { WorkflowPageState } from './IndexPageState';

export interface WorkflowWorkbenchPageBridge {
  state: WorkflowPageState;
  presentations: () => LumenHomeJobPresentation[];
  homeAction: (id: LumenHomeJobActionId, job: WorkflowJob) => void;
  hasTimelapseReview: (job: WorkflowJob) => boolean;
  openTimelapseReview: (job: WorkflowJob) => void;
  editRecipe: (job: WorkflowJob) => void;
}

/** 运行工作台只缓存完成时的素材事实；实时进度仍由唯一任务轮询器发布。 */
export class WorkflowWorkbenchPageController {
  static open(context: common.Context | undefined, state: WorkflowPageState, job: WorkflowJob): void {
    state.workflowWorkbenchAssets = [];
    state.workflowWorkbenchFeedback = '';
    state.workflowWorkbenchJobId = job.jobId;
    if (!state.workflowJobs.some((item: WorkflowJob): boolean => item.jobId === job.jobId)) {
      state.workflowJobs = [job, ...state.workflowJobs];
    }
    if (context === undefined) return;
    try {
      const task = WorkflowJobService.loadTask(context, job.taskId);
      const assetSet = task === undefined ? undefined : AssetSetRepositoryService.load(context, task.assetSetId);
      if (task === undefined || assetSet === undefined) return;
      const selected: WorkflowAsset[] = [];
      for (let index = 0; index < task.selectedAssetIds.length; index += 1) {
        const asset = assetSet.assets.find((item: WorkflowAsset): boolean => item.assetId === task.selectedAssetIds[index]);
        if (asset !== undefined) selected.push(asset);
      }
      state.workflowWorkbenchAssets = selected;
    } catch (error) {
      state.workflowStatusMessage = `素材列表暂时无法读取：${WorkflowJobService.formatError(error as Error)}`;
      WorkflowWorkbenchPageController.feedback(state, job.jobId, state.workflowStatusMessage);
    }
  }

  static close(state: WorkflowPageState): void {
    state.workflowWorkbenchJobId = '';
    state.workflowWorkbenchAssets = [];
    state.workflowWorkbenchFeedback = '';
  }

  /** 异步保存/交付反馈只写入对应工作台，不能盖住另一任务的进度。 */
  static feedback(state: WorkflowPageState, jobId: string, message: string): void {
    if (state.workflowWorkbenchJobId === jobId) state.workflowWorkbenchFeedback = message;
  }

  static selected(bridge: WorkflowWorkbenchPageBridge): LumenHomeJobPresentation | undefined {
    return bridge.presentations().find((item: LumenHomeJobPresentation): boolean =>
      item.job.jobId === bridge.state.workflowWorkbenchJobId);
  }

  static assets(state: WorkflowPageState): LumenWorkflowReviewPresentation[] {
    return state.workflowWorkbenchAssets.map((asset: WorkflowAsset): LumenWorkflowReviewPresentation => ({
      asset, previewUri: EditorPageQuery.displayImageUri(asset.localUri),
      qualityLabel: workflowReviewQualityLabel(asset),
      milkyWayRoleLabel: asset.milkyWayRole === 'sky' ? '天空' : (asset.milkyWayRole === 'ground' ? '地景' : '天空与地景')
    }));
  }

  static stageLabel(job: WorkflowJob): string {
    const stage = WorkflowCatalogService.getContract(job.workflowKind).stages.find(
      (item): boolean => item.stageId === job.progress.phase);
    return stage?.displayName ?? '准备处理';
  }

  static resultUri(job: WorkflowJob): string {
    return EditorPageQuery.displayImageUri(primaryWorkflowImageArtifact(job.outputs)?.uri ?? '');
  }

  static diagnosticUri(job: WorkflowJob): string {
    const roles = ['hdr-deghost-map', 'focus-source-map', 'panorama-seam-map',
      'milky-way-sky-boundary-mask', 'star-reduction-mask', 'stack-motion-map'];
    for (let index = 0; index < roles.length; index += 1) {
      const artifact = job.outputs.find((item): boolean => item.role === roles[index] && item.mimeType.startsWith('image/'));
      if (artifact !== undefined) return EditorPageQuery.displayImageUri(artifact.uri);
    }
    return '';
  }

  static diagnostics(job: WorkflowJob): WorkflowDiagnostic[] {
    const result = job.diagnostics.slice();
    if (job.failure !== undefined && !result.some((item: WorkflowDiagnostic): boolean => item.code === job.failure?.code)) {
      result.unshift({ id: `failure-${job.jobId}`, occurredAt: job.failure.occurredAt, severity: 'error',
        scope: 'job', code: job.failure.code, subjectId: job.jobId, message: job.failure.message,
        recoverySuggestion: job.failure.recoverable ? '修正问题后可恢复任务；已完成产物保留。' : '检查素材或调整配方后重新处理。' });
    }
    return result;
  }
}
