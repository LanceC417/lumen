import { common } from '@kit.AbilityKit';
import {
  MilkyWayTransientDecision,
  StackMotionObjectDecision,
  TimelapseBadFrameDecision,
  WorkflowJob,
  WorkflowTaskJobBundle
} from '../models/LandscapeWorkflow';
import {
  TemporalCandidateManifestAction,
  TemporalCandidateManifestItem
} from '../models/TemporalCandidateContracts';
import { TimelapseReviewFrame } from '../models/TimelapseReviewContracts';
import { TemporalCandidateDecisionService } from '../services/workflow/TemporalCandidateDecisionService';
import { TimelapseReviewService } from '../services/workflow/TimelapseReviewService';
import { WorkflowJobService } from '../services/workflow/WorkflowJobService';
import { WorkflowPageState } from './IndexPageState';

export interface WorkflowReviewResultBridge {
  state: WorkflowPageState;
  getContext: () => common.Context | undefined;
  gateWorkflow: () => boolean;
  refreshJobs: () => void;
  executeJob: (jobId: string) => Promise<void>;
}

/** 合成结果候选和延时坏帧复核控制器。 */
export class WorkflowReviewResultController {
  hasTemporalManifest(job: WorkflowJob): boolean {
    for (let index = 0; index < job.outputs.length; index += 1) {
      if (job.outputs[index].role === 'milky-way-transient-candidate-manifest' ||
        job.outputs[index].role === 'stack-motion-candidate-manifest') return true;
    }
    return false;
  }

  temporalKind(bridge: WorkflowReviewResultBridge, job: WorkflowJob): string {
    if (job.workflowKind === 'milky-way-star-reduction') return '星空轨迹';
    if (job.workflowKind !== 'stack') return '';
    const context = bridge.getContext();
    const task = context === undefined ? undefined : WorkflowJobService.loadTask(context, job.taskId);
    if (task === undefined) return this.hasTemporalManifest(job) ? '运动区域' : '';
    const legacyRemovePeople = task.parameters.stackIntent === undefined &&
      task.parameters.stackBlendMethod === 'median';
    return task.parameters.stackIntent === 'remove-people' || legacyRemovePeople ? '运动区域' : '';
  }

  openTemporal(bridge: WorkflowReviewResultBridge, job: WorkflowJob): void {
    if (bridge.state.workflowInFlight) {
      bridge.state.workflowStatusMessage = '已有风光任务正在处理，请稍后再调整候选';
      return;
    }
    const context = bridge.getContext();
    if (context === undefined) {
      bridge.state.workflowStatusMessage = '暂时无法读取候选清单';
      return;
    }
    const manifest = TemporalCandidateDecisionService.loadForJob(context, job.jobId);
    if (manifest === undefined) {
      bridge.state.workflowStatusMessage = '候选清单不存在或校验失败，请按原配方重新分析';
      return;
    }
    let overlayUri = '';
    let baseUri = '';
    for (let index = 0; index < job.outputs.length; index += 1) {
      if (job.outputs[index].role === 'milky-way-transient-candidate-overlay' ||
        job.outputs[index].role === 'stack-motion-candidate-overlay') {
        overlayUri = job.outputs[index].uri;
        break;
      }
    }
    for (let index = 0; index < job.outputs.length; index += 1) {
      if (job.outputs[index].role === 'stack-result' || job.outputs[index].role === 'star-reduction-result') {
        baseUri = job.outputs[index].uri;
        break;
      }
    }
    bridge.state.temporalCandidateJobId = job.jobId;
    bridge.state.temporalCandidateManifest = manifest;
    bridge.state.temporalCandidateDraft = JSON.parse(JSON.stringify(manifest.candidates)) as TemporalCandidateManifestItem[];
    bridge.state.temporalCandidateBaseUri = baseUri;
    bridge.state.temporalCandidateOverlayUri = overlayUri;
    bridge.state.temporalCandidateMessage = manifest.candidates.length === 0
      ? manifest.analysisNote
      : `已读取 ${manifest.candidates.length} 个候选；选择会作为新配方持久化，原结果保持不变。`;
    bridge.state.showTemporalCandidateDialog = true;
  }

  resetTemporal(state: WorkflowPageState): void {
    state.showTemporalCandidateDialog = false;
    state.temporalCandidateJobId = '';
    state.temporalCandidateManifest = undefined;
    state.temporalCandidateDraft = [];
    state.temporalCandidateBaseUri = '';
    state.temporalCandidateOverlayUri = '';
    state.temporalCandidateMessage = '';
  }

  setTemporalDecision(state: WorkflowPageState, candidateId: string,
    action: TemporalCandidateManifestAction): void {
    if (state.temporalCandidateBusy) return;
    const next = JSON.parse(JSON.stringify(state.temporalCandidateDraft)) as TemporalCandidateManifestItem[];
    for (let index = 0; index < next.length; index += 1) {
      if (next[index].candidateId === candidateId) {
        next[index].decision = action;
        state.temporalCandidateDraft = next;
        return;
      }
    }
  }

  async applyTemporal(bridge: WorkflowReviewResultBridge): Promise<void> {
    const state = bridge.state;
    if (state.temporalCandidateManifest === undefined || state.temporalCandidateJobId === '' ||
      state.temporalCandidateDraft.length === 0 || state.temporalCandidateBusy || state.workflowInFlight ||
      !bridge.gateWorkflow()) return;
    const context = bridge.getContext();
    if (context === undefined) {
      state.temporalCandidateMessage = '暂时无法创建重算任务';
      return;
    }
    state.temporalCandidateBusy = true;
    state.workflowInFlight = true;
    state.temporalCandidateMessage = '正在保存逐项决定并建立独立重算任务';
    try {
      let bundle: WorkflowTaskJobBundle;
      if (state.temporalCandidateManifest.workflowKind === 'milky-way-star-reduction') {
        const decisions: MilkyWayTransientDecision[] = [];
        for (let index = 0; index < state.temporalCandidateDraft.length; index += 1) {
          const item = state.temporalCandidateDraft[index];
          if (item.decision !== 'delete' && item.decision !== 'keep' && item.decision !== 'separate-output') {
            throw new Error('轨迹候选决定无效');
          }
          decisions.push({ candidateId: item.candidateId, action: item.decision });
        }
        bundle = await TemporalCandidateDecisionService.rerunGalaxy(context, state.temporalCandidateJobId, decisions);
      } else {
        const decisions: StackMotionObjectDecision[] = [];
        for (let index = 0; index < state.temporalCandidateDraft.length; index += 1) {
          const item = state.temporalCandidateDraft[index];
          if (item.decision !== 'delete' && item.decision !== 'keep') throw new Error('运动区域候选决定无效');
          decisions.push({ candidateId: item.candidateId, action: item.decision });
        }
        bundle = await TemporalCandidateDecisionService.rerunRemovePeople(
          context,
          state.temporalCandidateJobId,
          decisions
        );
      }
      this.resetTemporal(state);
      state.workflowStatusMessage = '逐项候选决定已保存，正在按当前素材重新处理';
      bridge.refreshJobs();
      await bridge.executeJob(bundle.job.jobId);
    } catch (error) {
      state.temporalCandidateMessage = `候选重算失败：${WorkflowJobService.formatError(error as Error)}`;
      state.workflowStatusMessage = state.temporalCandidateMessage;
    } finally {
      state.temporalCandidateBusy = false;
      state.workflowInFlight = false;
      bridge.refreshJobs();
    }
  }

  hasTimelapseManifest(job: WorkflowJob): boolean {
    if (job.status !== 'succeeded' || job.workflowKind !== 'timelapse') return false;
    for (let index = 0; index < job.outputs.length; index += 1) {
      if (job.outputs[index].role === 'timelapse-manifest' &&
        job.outputs[index].mimeType === 'application/json') return true;
    }
    return false;
  }

  openTimelapse(bridge: WorkflowReviewResultBridge, job: WorkflowJob): void {
    if (bridge.state.workflowInFlight) {
      bridge.state.workflowStatusMessage = '已有风光任务正在处理，请稍后再检查延时序列';
      return;
    }
    const context = bridge.getContext();
    if (context === undefined) {
      bridge.state.workflowStatusMessage = '暂时无法读取延时分析清单';
      return;
    }
    const manifest = TimelapseReviewService.loadForJob(context, job.jobId);
    if (manifest === undefined) {
      bridge.state.workflowStatusMessage = '延时分析清单不存在或校验失败，请按原配方重新处理';
      return;
    }
    bridge.state.timelapseReviewJobId = job.jobId;
    bridge.state.timelapseReviewManifest = manifest;
    bridge.state.timelapseReviewDraft = JSON.parse(JSON.stringify(manifest.badFrameAnalysis)) as TimelapseReviewFrame[];
    bridge.state.timelapseReviewMessage = `已读取 ${manifest.sourceFrameCount} 帧分析；改选会建立独立新版本。`;
    bridge.state.showTimelapseReviewDialog = true;
  }

  resetTimelapse(state: WorkflowPageState): void {
    state.showTimelapseReviewDialog = false;
    state.timelapseReviewJobId = '';
    state.timelapseReviewManifest = undefined;
    state.timelapseReviewDraft = [];
    state.timelapseReviewMessage = '';
  }

  includedTimelapseCount(state: WorkflowPageState): number {
    let count = 0;
    for (let index = 0; index < state.timelapseReviewDraft.length; index += 1) {
      if (state.timelapseReviewDraft[index].included) count += 1;
    }
    return count;
  }

  setTimelapseIncluded(state: WorkflowPageState, assetId: string, included: boolean): void {
    if (state.timelapseReviewBusy) return;
    const next = JSON.parse(JSON.stringify(state.timelapseReviewDraft)) as TimelapseReviewFrame[];
    for (let index = 0; index < next.length; index += 1) {
      if (next[index].assetId === assetId) {
        next[index].included = included;
        state.timelapseReviewDraft = next;
        return;
      }
    }
  }

  async applyTimelapse(bridge: WorkflowReviewResultBridge): Promise<void> {
    const state = bridge.state;
    const includedCount = this.includedTimelapseCount(state);
    if (state.timelapseReviewManifest === undefined || state.timelapseReviewJobId === '' ||
      state.timelapseReviewBusy || state.workflowInFlight || includedCount < 2) {
      if (includedCount < 2) state.timelapseReviewMessage = '延时输出至少需要保留两帧';
      return;
    }
    if (!bridge.gateWorkflow()) return;
    const context = bridge.getContext();
    if (context === undefined) {
      state.timelapseReviewMessage = '暂时无法建立延时重算任务';
      return;
    }
    const decisions: TimelapseBadFrameDecision[] = [];
    for (let index = 0; index < state.timelapseReviewDraft.length; index += 1) {
      decisions.push({
        assetId: state.timelapseReviewDraft[index].assetId,
        included: state.timelapseReviewDraft[index].included
      });
    }
    state.timelapseReviewBusy = true;
    state.workflowInFlight = true;
    state.timelapseReviewMessage = '正在保存逐帧决定并建立独立重算任务';
    try {
      const bundle = await TimelapseReviewService.rerun(context, state.timelapseReviewJobId, decisions);
      this.resetTimelapse(state);
      state.workflowStatusMessage = '逐帧决定已保存，正在重新渲染延时序列';
      bridge.refreshJobs();
      await bridge.executeJob(bundle.job.jobId);
    } catch (error) {
      state.timelapseReviewMessage = `延时重算失败：${WorkflowJobService.formatError(error as Error)}`;
      state.workflowStatusMessage = state.timelapseReviewMessage;
    } finally {
      state.timelapseReviewBusy = false;
      state.workflowInFlight = false;
      bridge.refreshJobs();
    }
  }
}
