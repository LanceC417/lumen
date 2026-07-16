import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import {
  MilkyWayTransientDecision,
  StackMotionObjectDecision,
  WorkflowJob,
  WorkflowParameters,
  WorkflowTaskJobBundle
} from '../../models/LandscapeWorkflow';
import {
  TEMPORAL_CANDIDATE_MANIFEST_KIND,
  TemporalCandidateManifest,
  TemporalCandidateManifestItem
} from '../../models/TemporalCandidateContracts';
import { WorkflowJobService } from './WorkflowJobService';

/**
 * 候选决定通过“不可变旧任务 + 新配方重算”持久化。服务只读取引擎真实清单，
 * 不制造候选，也不会把 UI 临时选择直接写进已完成作业。
 */
export class TemporalCandidateDecisionService {
  static loadForJob(context: common.Context, jobId: string): TemporalCandidateManifest | undefined {
    const job = WorkflowJobService.loadJob(context, jobId);
    if (job === undefined) {
      return undefined;
    }
    const artifactRole = job.workflowKind === 'milky-way-star-reduction'
      ? 'milky-way-transient-candidate-manifest' : 'stack-motion-candidate-manifest';
    let manifestPath = '';
    for (let index = 0; index < job.outputs.length; index += 1) {
      if (job.outputs[index].role === artifactRole && job.outputs[index].mimeType === 'application/json') {
        manifestPath = job.outputs[index].uri;
        break;
      }
    }
    if (manifestPath === '' || !fileIo.accessSync(manifestPath)) {
      return undefined;
    }
    try {
      const manifest = JSON.parse(fileIo.readTextSync(manifestPath)) as TemporalCandidateManifest;
      TemporalCandidateDecisionService.validateManifest(manifest, job);
      return TemporalCandidateDecisionService.copyManifest(manifest);
    } catch (_error) {
      return undefined;
    }
  }

  static async rerunGalaxy(context: common.Context, jobId: string,
    decisions: MilkyWayTransientDecision[]): Promise<WorkflowTaskJobBundle> {
    const job = TemporalCandidateDecisionService.requireSucceededJob(context, jobId, 'milky-way-star-reduction');
    const manifest = TemporalCandidateDecisionService.requireManifest(context, jobId);
    if (manifest.workflowKind !== 'milky-way-star-reduction') {
      throw new Error('当前清单不是星空轨迹候选');
    }
    TemporalCandidateDecisionService.validateGalaxyDecisions(manifest, decisions);
    const task = WorkflowJobService.loadTask(context, job.taskId);
    if (task === undefined) {
      throw new Error('候选来源任务不存在，无法应用决定');
    }
    const parameters = TemporalCandidateDecisionService.copyParameters(task.parameters);
    const persisted: MilkyWayTransientDecision[] = [];
    for (let index = 0; index < decisions.length; index += 1) {
      const item: MilkyWayTransientDecision = {
        candidateId: decisions[index].candidateId,
        action: decisions[index].action
      };
      persisted.push(item);
    }
    parameters.milkyWayTransientDecisions = persisted;
    return WorkflowJobService.rerunTaskWithParameters(context, task.taskId, parameters);
  }

  static async rerunRemovePeople(context: common.Context, jobId: string,
    decisions: StackMotionObjectDecision[]): Promise<WorkflowTaskJobBundle> {
    const job = TemporalCandidateDecisionService.requireSucceededJob(context, jobId, 'stack');
    const manifest = TemporalCandidateDecisionService.requireManifest(context, jobId);
    if (manifest.workflowKind !== 'stack-remove-people') {
      throw new Error('当前清单不是运动区域候选');
    }
    TemporalCandidateDecisionService.validateMotionDecisions(manifest, decisions);
    const task = WorkflowJobService.loadTask(context, job.taskId);
    if (task === undefined || task.parameters.stackIntent !== 'remove-people') {
      throw new Error('候选来源任务不是去运动对象堆栈');
    }
    const parameters = TemporalCandidateDecisionService.copyParameters(task.parameters);
    const persisted: StackMotionObjectDecision[] = [];
    for (let index = 0; index < decisions.length; index += 1) {
      const item: StackMotionObjectDecision = {
        candidateId: decisions[index].candidateId,
        action: decisions[index].action
      };
      persisted.push(item);
    }
    parameters.stackMotionObjectDecisions = persisted;
    return WorkflowJobService.rerunTaskWithParameters(context, task.taskId, parameters);
  }

  private static requireSucceededJob(context: common.Context, jobId: string,
    workflowKind: 'milky-way-star-reduction' | 'stack'): WorkflowJob {
    const job = WorkflowJobService.loadJob(context, jobId);
    if (job === undefined || job.status !== 'succeeded' || job.workflowKind !== workflowKind) {
      throw new Error('只有已完成且类型匹配的任务可以调整候选决定');
    }
    return job;
  }

  private static requireManifest(context: common.Context, jobId: string): TemporalCandidateManifest {
    const manifest = TemporalCandidateDecisionService.loadForJob(context, jobId);
    if (manifest === undefined) {
      throw new Error('候选清单不存在或校验失败，请先重新分析该序列');
    }
    return manifest;
  }

  private static validateManifest(manifest: TemporalCandidateManifest, job: WorkflowJob): void {
    if (manifest === undefined || manifest === null || manifest.kind !== TEMPORAL_CANDIDATE_MANIFEST_KIND ||
      manifest.version !== 1 || manifest.jobId !== job.jobId || manifest.taskId !== job.taskId ||
      manifest.assetSetId.trim() === '' || !Number.isInteger(manifest.outputWidth) ||
      !Number.isInteger(manifest.outputHeight) || manifest.outputWidth <= 0 || manifest.outputHeight <= 0 ||
      !Number.isInteger(manifest.proxyWidth) || !Number.isInteger(manifest.proxyHeight) ||
      manifest.proxyWidth <= 0 || manifest.proxyHeight <= 0 || !Array.isArray(manifest.candidates) ||
      manifest.candidates.length > 64 || typeof manifest.analysisAvailable !== 'boolean') {
      throw new Error('候选清单结构无效');
    }
    if ((job.workflowKind === 'milky-way-star-reduction' && manifest.workflowKind !== job.workflowKind) ||
      (job.workflowKind === 'stack' && manifest.workflowKind !== 'stack-remove-people')) {
      throw new Error('候选清单与作业类型不匹配');
    }
    const ids: string[] = [];
    for (let index = 0; index < manifest.candidates.length; index += 1) {
      const item = manifest.candidates[index];
      if (!TemporalCandidateDecisionService.validItem(item) || ids.indexOf(item.candidateId) >= 0) {
        throw new Error('候选清单包含无效或重复项目');
      }
      ids.push(item.candidateId);
    }
  }

  private static validItem(item: TemporalCandidateManifestItem): boolean {
    return item !== undefined && item !== null && typeof item.candidateId === 'string' &&
      /^[A-Za-z0-9_-]{1,80}$/.test(item.candidateId) && typeof item.label === 'string' &&
      typeof item.sourceAssetId === 'string' && Number.isInteger(item.sourceFrameIndex) &&
      item.sourceFrameIndex >= 0 && item.normalizedBounds !== undefined &&
      Number.isFinite(item.normalizedBounds.x) && Number.isFinite(item.normalizedBounds.y) &&
      Number.isFinite(item.normalizedBounds.width) && Number.isFinite(item.normalizedBounds.height) &&
      item.normalizedBounds.x >= 0 && item.normalizedBounds.y >= 0 && item.normalizedBounds.width > 0 &&
      item.normalizedBounds.height > 0 && item.normalizedBounds.x + item.normalizedBounds.width <= 1.000001 &&
      item.normalizedBounds.y + item.normalizedBounds.height <= 1.000001 &&
      Number.isFinite(item.confidence) && item.confidence >= 0 && item.confidence <= 1;
  }

  private static validateGalaxyDecisions(manifest: TemporalCandidateManifest,
    decisions: MilkyWayTransientDecision[]): void {
    if (!Array.isArray(decisions) || decisions.length !== manifest.candidates.length) {
      throw new Error('请为每个星空轨迹候选选择删除、保留或单独输出');
    }
    const decided: string[] = [];
    for (let index = 0; index < decisions.length; index += 1) {
      const decision = decisions[index];
      if (TemporalCandidateDecisionService.findCandidate(manifest, decision.candidateId) === undefined ||
        decided.indexOf(decision.candidateId) >= 0 ||
        (decision.action !== 'delete' && decision.action !== 'keep' &&
          decision.action !== 'separate-output')) {
        throw new Error('星空轨迹候选决定不完整或无效');
      }
      decided.push(decision.candidateId);
    }
  }

  private static validateMotionDecisions(manifest: TemporalCandidateManifest,
    decisions: StackMotionObjectDecision[]): void {
    if (!Array.isArray(decisions) || decisions.length !== manifest.candidates.length) {
      throw new Error('请为每个运动区域候选选择删除或保留');
    }
    const decided: string[] = [];
    for (let index = 0; index < decisions.length; index += 1) {
      const decision = decisions[index];
      if (TemporalCandidateDecisionService.findCandidate(manifest, decision.candidateId) === undefined ||
        decided.indexOf(decision.candidateId) >= 0 ||
        (decision.action !== 'delete' && decision.action !== 'keep')) {
        throw new Error('运动区域候选决定不完整或无效');
      }
      decided.push(decision.candidateId);
    }
  }

  private static findCandidate(manifest: TemporalCandidateManifest,
    candidateId: string): TemporalCandidateManifestItem | undefined {
    for (let index = 0; index < manifest.candidates.length; index += 1) {
      if (manifest.candidates[index].candidateId === candidateId) {
        return manifest.candidates[index];
      }
    }
    return undefined;
  }

  private static copyManifest(manifest: TemporalCandidateManifest): TemporalCandidateManifest {
    return JSON.parse(JSON.stringify(manifest)) as TemporalCandidateManifest;
  }

  private static copyParameters(parameters: WorkflowParameters): WorkflowParameters {
    return JSON.parse(JSON.stringify(parameters)) as WorkflowParameters;
  }
}
