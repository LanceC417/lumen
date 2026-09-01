import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import {
  AssetSet,
  LandscapeWorkflowKind,
  LUMEN_WORKFLOW_JOB_FILE_KIND,
  LUMEN_WORKFLOW_SCHEMA_VERSION,
  LUMEN_WORKFLOW_TASK_FILE_KIND,
  WorkflowCheckpoint,
  WorkflowContract,
  WorkflowDiagnostic,
  WorkflowExecutionEnvelope,
  WorkflowExecutionPlan,
  WorkflowFailure,
  WorkflowJob,
  WorkflowJobStatus,
  WorkflowAsset,
  WorkflowOutputArtifact,
  WorkflowOutputCandidate,
  WorkflowParameters,
  WorkflowProgress,
  WorkflowProgressUpdate,
  WorkflowTask,
  WorkflowTaskJobBundle
} from '../../models/LandscapeWorkflow';
import { toUserFacingErrorMessage } from '../UserFacingErrorMath';
import { AssetSetRepositoryService } from './AssetSetRepositoryService';
import { WorkflowCatalogService } from './WorkflowCatalogService';

const WORKFLOW_DIRECTORY_NAME: string = 'lumen-workflows';
const TASK_DIRECTORY_NAME: string = 'tasks';
const JOB_DIRECTORY_NAME: string = 'jobs';
const QUARANTINE_DIRECTORY_NAME: string = 'quarantine';
const TASK_FILE_SUFFIX: string = '.workflow-task.json';
const JOB_FILE_SUFFIX: string = '.workflow-job.json';
const MAX_ENGINE_STATE_LENGTH: number = 1024 * 1024;

export interface WorkflowProjectRecordSnapshot {
  projectId: string;
  taskIds: string[];
  jobIds: string[];
  assetSetIds: string[];
  outputs: WorkflowOutputArtifact[];
  hasActiveExecution: boolean;
}

/**
 * 风光工作流任务与执行仓储。
 *
 * 本服务只负责可恢复调度，不内置“假算法”。ready 表示输入和合同已通过真实
 * 校验；只有引擎写出真实文件并调用 completeJob，通过 stat 校验后才会 succeeded。
 */
export class WorkflowJobService {
  static async createTask(context: common.Context, projectId: string, assetSetId: string,
    workflowKind: LandscapeWorkflowKind, parameters?: WorkflowParameters,
    selectedAssetIds?: string[], referenceAssetId?: string): Promise<WorkflowTaskJobBundle> {
    WorkflowJobService.ensureDirectories(context);
    const contract = WorkflowCatalogService.getContract(workflowKind);
    const sourceSet = AssetSetRepositoryService.load(context, assetSetId);
    if (sourceSet === undefined) {
      throw new Error('素材集不存在，无法创建任务');
    }
    const now = new Date().toISOString();
    const taskId = util.generateRandomUUID();
    const chosenAssets = selectedAssetIds === undefined ? WorkflowJobService.assetIds(sourceSet) : selectedAssetIds.slice();
    const chosenParameters = parameters === undefined ? WorkflowCatalogService.createDefaultParameters(workflowKind) :
      WorkflowJobService.copyParameters(parameters);
    const chosenReference = WorkflowJobService.resolveReferenceAssetId(
      chosenAssets, referenceAssetId === undefined ? sourceSet.recommendedReferenceAssetId : referenceAssetId
    );
    const task: WorkflowTask = {
      kind: LUMEN_WORKFLOW_TASK_FILE_KIND,
      schemaVersion: LUMEN_WORKFLOW_SCHEMA_VERSION,
      taskId,
      projectId,
      assetSetId,
      workflowKind,
      contractId: contract.contractId,
      contractVersion: contract.contractVersion,
      selectedAssetIds: chosenAssets,
      referenceAssetId: chosenReference,
      executionPlan: WorkflowJobService.createExecutionPlan(
        contract, chosenAssets, chosenReference, chosenParameters, now
      ),
      parameters: chosenParameters,
      createdAt: now,
      updatedAt: now,
      diagnostics: []
    };
    const job = WorkflowJobService.createJobRecord(task, now);
    WorkflowJobService.writeTask(context, task);
    WorkflowJobService.writeJob(context, job);
    return WorkflowJobService.prepareJob(context, job.jobId);
  }

  /** 重新检查素材与参数，并将 job 落到 ready 或可恢复 failed。 */
  static async prepareJob(context: common.Context, jobId: string): Promise<WorkflowTaskJobBundle> {
    const job = WorkflowJobService.requireJob(context, jobId);
    const task = WorkflowJobService.requireTask(context, job.taskId);
    if (job.status === 'validating' || job.status === 'running' || job.status === 'cancel-requested' || job.status === 'pause-requested' ||
      job.status === 'succeeded' || job.status === 'cancelled') {
      throw new Error('当前任务状态不能重新校验');
    }
    job.status = 'validating';
    job.updatedAt = new Date().toISOString();
    job.failure = undefined;
    job.progress = WorkflowJobService.progress('validate', 0, 1, '正在校验本地素材');
    WorkflowJobService.writeJob(context, job);

    let assetSet: AssetSet | undefined;
    try {
      assetSet = await AssetSetRepositoryService.revalidate(context, task.assetSetId);
    } catch (error) {
      // 异步读取失败时也要留下可恢复状态；已经持久化的取消意图优先于迟到的失败。
      const latestJob = WorkflowJobService.requireJob(context, jobId);
      if (latestJob.status !== 'validating') {
        return { task: WorkflowJobService.copyTask(task), job: latestJob };
      }
      WorkflowJobService.failJob(context, jobId, 'INPUT_REVALIDATION_FAILED',
        '素材重新校验失败，请检查存储与素材后重试', true);
      throw error as Error;
    }
    // 校验期间用户可能已取消。禁止用 await 之前的快照把 cancelled 覆盖回 ready。
    const latestJob = WorkflowJobService.requireJob(context, jobId);
    if (latestJob.status !== 'validating') {
      return { task: WorkflowJobService.copyTask(task), job: latestJob };
    }
    const diagnostics = WorkflowJobService.validateTask(task, assetSet);
    task.diagnostics = diagnostics;
    task.updatedAt = new Date().toISOString();
    WorkflowJobService.writeTask(context, task);
    job.diagnostics = WorkflowJobService.keepJobDiagnostics(job.diagnostics);

    if (WorkflowJobService.hasErrors(diagnostics)) {
      job.status = 'failed';
      job.failure = WorkflowJobService.failure(
        'INPUT_VALIDATION_FAILED', '素材或任务参数未通过校验', 'validate', true
      );
      job.progress = WorkflowJobService.progress('validate', 0, 1, '素材校验未通过');
      job.finishedAt = new Date().toISOString();
      WorkflowJobService.appendDiagnostics(job, diagnostics);
    } else {
      job.status = 'ready';
      if (job.checkpoint.phase === 'queued' || job.checkpoint.phase === 'ready') {
        job.progress = WorkflowJobService.progress('ready', 0, 1, '素材已校验，等待处理引擎');
        job.checkpoint = WorkflowJobService.checkpoint('ready', [], [], '');
      } else {
        // 恢复任务时只更新可领取状态，绝不清空引擎已经落盘的 checkpoint。
        job.progress = WorkflowJobService.progress(
          job.checkpoint.phase,
          job.checkpoint.completedUnits,
          job.checkpoint.totalUnits,
          '素材已重新校验，可从上次进度继续'
        );
      }
      job.finishedAt = '';
    }
    job.updatedAt = new Date().toISOString();
    WorkflowJobService.writeJob(context, job);
    return { task: WorkflowJobService.copyTask(task), job: WorkflowJobService.copyJob(job) };
  }

  static loadTask(context: common.Context, taskId: string): WorkflowTask | undefined {
    WorkflowJobService.ensureDirectories(context);
    WorkflowJobService.assertSafeId(taskId, '任务');
    const path = WorkflowJobService.getTaskPath(context, taskId);
    const task = WorkflowJobService.readTask(path, taskId);
    if (task === undefined && fileIo.accessSync(path)) {
      WorkflowJobService.quarantine(context, path, `${taskId}${TASK_FILE_SUFFIX}`);
    }
    return task;
  }

  static loadJob(context: common.Context, jobId: string): WorkflowJob | undefined {
    WorkflowJobService.ensureDirectories(context);
    WorkflowJobService.assertSafeId(jobId, '作业');
    const path = WorkflowJobService.getJobPath(context, jobId);
    const job = WorkflowJobService.readJob(path, jobId);
    if (job === undefined && fileIo.accessSync(path)) {
      WorkflowJobService.quarantine(context, path, `${jobId}${JOB_FILE_SUFFIX}`);
    }
    return job;
  }

  static listTasks(context: common.Context): WorkflowTask[] {
    WorkflowJobService.ensureDirectories(context);
    const names = fileIo.listFileSync(WorkflowJobService.getTaskDirectory(context));
    const tasks: WorkflowTask[] = [];
    for (let index = 0; index < names.length; index++) {
      const name = names[index];
      if (!name.endsWith(TASK_FILE_SUFFIX)) {
        continue;
      }
      const path = `${WorkflowJobService.getTaskDirectory(context)}/${name}`;
      const task = WorkflowJobService.readTask(path);
      if (task === undefined) {
        WorkflowJobService.quarantine(context, path, name);
      } else {
        tasks.push(task);
      }
    }
    tasks.sort((left: WorkflowTask, right: WorkflowTask): number =>
      Date.parse(right.updatedAt) - Date.parse(left.updatedAt));
    return tasks;
  }

  static listJobs(context: common.Context, status?: WorkflowJobStatus): WorkflowJob[] {
    WorkflowJobService.ensureDirectories(context);
    const names = fileIo.listFileSync(WorkflowJobService.getJobDirectory(context));
    const jobs: WorkflowJob[] = [];
    for (let index = 0; index < names.length; index++) {
      const name = names[index];
      if (!name.endsWith(JOB_FILE_SUFFIX)) {
        continue;
      }
      const path = `${WorkflowJobService.getJobDirectory(context)}/${name}`;
      const job = WorkflowJobService.readJob(path);
      if (job === undefined) {
        WorkflowJobService.quarantine(context, path, name);
      } else if (status === undefined || job.status === status) {
        jobs.push(job);
      }
    }
    jobs.sort((left: WorkflowJob, right: WorkflowJob): number =>
      Date.parse(right.createdAt) - Date.parse(left.createdAt));
    return jobs;
  }

  /** 收集项目关联记录的稳定删除快照；本方法只读，不改变任务状态。 */
  static collectProjectRecords(context: common.Context, projectId: string): WorkflowProjectRecordSnapshot {
    WorkflowJobService.assertSafeId(projectId, '项目');
    const tasks = WorkflowJobService.listTasks(context);
    const taskIds: string[] = [];
    const assetSetIds: string[] = [];
    for (let index = 0; index < tasks.length; index += 1) {
      if (tasks[index].projectId !== projectId) {
        continue;
      }
      taskIds.push(tasks[index].taskId);
      if (assetSetIds.indexOf(tasks[index].assetSetId) < 0) {
        assetSetIds.push(tasks[index].assetSetId);
      }
    }
    const jobs = WorkflowJobService.listJobs(context);
    const jobIds: string[] = [];
    const outputs: WorkflowOutputArtifact[] = [];
    let hasActiveExecution = false;
    for (let index = 0; index < jobs.length; index += 1) {
      const job = jobs[index];
      if (taskIds.indexOf(job.taskId) < 0) {
        continue;
      }
      jobIds.push(job.jobId);
      if (job.status === 'running' || job.status === 'validating' || job.status === 'pause-requested' ||
        job.status === 'cancel-requested') {
        hasActiveExecution = true;
      }
      for (let outputIndex = 0; outputIndex < job.outputs.length; outputIndex += 1) {
        outputs.push(JSON.parse(JSON.stringify(job.outputs[outputIndex])) as WorkflowOutputArtifact);
      }
    }
    return { projectId, taskIds, jobIds, assetSetIds, outputs, hasActiveExecution };
  }

  /**
   * 删除日志已经持久化后调用。缺失文件视为已完成，便于崩溃恢复重复执行；
   * 作业先于任务删除，避免留下引用不存在 task 的 job。
   */
  static deleteRecordFiles(context: common.Context, taskIds: string[], jobIds: string[]): void {
    WorkflowJobService.ensureDirectories(context);
    for (let index = 0; index < jobIds.length; index += 1) {
      WorkflowJobService.assertSafeId(jobIds[index], '作业');
      WorkflowJobService.removeRecordFile(WorkflowJobService.getJobPath(context, jobIds[index]), '作业');
    }
    for (let index = 0; index < taskIds.length; index += 1) {
      WorkflowJobService.assertSafeId(taskIds[index], '任务');
      WorkflowJobService.removeRecordFile(WorkflowJobService.getTaskPath(context, taskIds[index]), '任务');
    }
  }

  static isAssetSetReferenced(context: common.Context, assetSetId: string): boolean {
    const tasks = WorkflowJobService.listTasks(context);
    for (let index = 0; index < tasks.length; index += 1) {
      if (tasks[index].assetSetId === assetSetId) {
        return true;
      }
    }
    return false;
  }

  static collectOutputUris(context: common.Context): string[] {
    const jobs = WorkflowJobService.listJobs(context);
    const result: string[] = [];
    for (let jobIndex = 0; jobIndex < jobs.length; jobIndex += 1) {
      for (let outputIndex = 0; outputIndex < jobs[jobIndex].outputs.length; outputIndex += 1) {
        const uri = jobs[jobIndex].outputs[outputIndex].uri;
        if (uri !== '' && result.indexOf(uri) < 0) {
          result.push(uri);
        }
      }
    }
    return result;
  }

  /** 使用持久化配方创建新一轮作业；旧输出与旧作业保留，便于比较和回退。 */
  static async rerunTask(context: common.Context, taskId: string, parameters?: WorkflowParameters,
    selectedAssetIds?: string[], referenceAssetId?: string): Promise<WorkflowTaskJobBundle> {
    const sourceTask = WorkflowJobService.requireTask(context, taskId);
    const chosenParameters = parameters === undefined
      ? WorkflowJobService.copyParameters(sourceTask.parameters)
      : WorkflowJobService.copyParameters(parameters);
    return WorkflowJobService.rerunTaskWithParameters(
      context, taskId, chosenParameters, selectedAssetIds, referenceAssetId
    );
  }

  /**
   * 用调整后的配方创建全新 task/job。source task、旧 job 与旧输出均保持不可变，
   * 因而任务页可以比较、回退，也不会让旧 job 的 task 配方发生漂移。
   */
  static async rerunTaskWithParameters(context: common.Context, sourceTaskId: string,
    parameters: WorkflowParameters, selectedAssetIds?: string[],
    referenceAssetId?: string): Promise<WorkflowTaskJobBundle> {
    const task = WorkflowJobService.requireTask(context, sourceTaskId);
    const jobs = WorkflowJobService.listJobs(context);
    for (let index = 0; index < jobs.length; index += 1) {
      if (jobs[index].taskId === sourceTaskId && (jobs[index].status === 'running' ||
        jobs[index].status === 'validating' || jobs[index].status === 'pause-requested' ||
        jobs[index].status === 'cancel-requested')) {
        throw new Error('当前任务仍在处理中，不能同时重算');
      }
    }
    const assetSet = await AssetSetRepositoryService.revalidate(context, task.assetSetId);
    if (assetSet === undefined || assetSet.state !== 'valid') {
      throw new Error('素材集已失效，无法重算');
    }
    const contract = WorkflowCatalogService.getContract(task.workflowKind);
    const sourceIds = selectedAssetIds === undefined ? task.selectedAssetIds.slice() : selectedAssetIds.slice();
    const chosenReference = WorkflowJobService.resolveReferenceAssetId(
      sourceIds, referenceAssetId === undefined ? task.referenceAssetId : referenceAssetId
    );
    const chosenParameters = WorkflowJobService.copyParameters(parameters);
    const parameterDiagnostics = WorkflowCatalogService.validateParameters(
      task.workflowKind, chosenParameters, sourceTaskId
    );
    for (let index = 0; index < parameterDiagnostics.length; index += 1) {
      if (parameterDiagnostics[index].severity === 'error') {
        throw new Error(parameterDiagnostics[index].message);
      }
    }
    return WorkflowJobService.createTask(
      context,
      task.projectId,
      task.assetSetId,
      contract.workflowKind,
      chosenParameters,
      sourceIds,
      chosenReference
    );
  }

  /**
   * 引擎领取指定 ready job。返回值包含按用户顺序排列的真实本地素材路径与 checkpoint。
   */
  static claimJob(context: common.Context, jobId: string): WorkflowExecutionEnvelope {
    const job = WorkflowJobService.requireJob(context, jobId);
    if (job.status !== 'ready') {
      throw new Error('只有已完成校验的任务可以开始处理');
    }
    const task = WorkflowJobService.requireTask(context, job.taskId);
    const assetSet = AssetSetRepositoryService.load(context, task.assetSetId);
    if (assetSet === undefined || assetSet.state !== 'valid') {
      throw new Error('素材集已失效，请重新校验任务');
    }
    const contract = WorkflowCatalogService.getContract(task.workflowKind);
    if (contract.contractId !== task.contractId || contract.contractVersion !== task.contractVersion) {
      throw new Error('工作流合同版本已变化，请重新创建任务');
    }

    job.status = 'running';
    job.cancelRequested = false;
    job.pauseRequested = false;
    job.attemptCount += 1;
    job.startedAt = new Date().toISOString();
    job.finishedAt = '';
    job.updatedAt = job.startedAt;
    job.progress = WorkflowJobService.progress(
      job.checkpoint.phase === 'ready' ? contract.stages[0].stageId : job.checkpoint.phase,
      job.progress.completedUnits, job.progress.totalUnits, '处理引擎已领取任务'
    );
    WorkflowJobService.writeJob(context, job);
    return {
      contract,
      assetSet: WorkflowJobService.orderedAssetSet(assetSet, task.selectedAssetIds),
      task: WorkflowJobService.copyTask(task),
      job: WorkflowJobService.copyJob(job)
    };
  }

  static claimNextReadyJob(context: common.Context,
    workflowKind?: LandscapeWorkflowKind): WorkflowExecutionEnvelope | undefined {
    const jobs = WorkflowJobService.listJobs(context, 'ready');
    for (let index = 0; index < jobs.length; index++) {
      if (workflowKind === undefined || jobs[index].workflowKind === workflowKind) {
        return WorkflowJobService.claimJob(context, jobs[index].jobId);
      }
    }
    return undefined;
  }

  /** 引擎每完成一段真实工作后调用；会原子写入进度与 checkpoint。 */
  static reportProgress(context: common.Context, jobId: string, update: WorkflowProgressUpdate): WorkflowJob {
    const job = WorkflowJobService.requireJob(context, jobId);
    if (job.status !== 'running' && job.status !== 'pause-requested' && job.status !== 'cancel-requested') {
      throw new Error('当前作业未在运行，不能写入进度');
    }
    const task = WorkflowJobService.requireTask(context, job.taskId);
    const contract = WorkflowCatalogService.getContract(task.workflowKind);
    if (!WorkflowJobService.isContractStage(contract, update.phase)) {
      throw new Error('进度阶段不在当前工作流合同中');
    }
    if (!Number.isFinite(update.completedUnits) || !Number.isFinite(update.totalUnits) ||
      update.completedUnits < 0 || update.totalUnits <= 0 || update.completedUnits > update.totalUnits) {
      throw new Error('进度数值无效');
    }
    if (update.engineStateJson.length > MAX_ENGINE_STATE_LENGTH) {
      throw new Error('任务恢复信息超过 1 MB 限制');
    }
    WorkflowJobService.assertAssetIdsBelongToTask(task, update.completedAssetIds);
    if (!WorkflowJobService.containsAll(update.completedAssetIds, job.checkpoint.completedAssetIds)) {
      throw new Error('任务恢复信息缺少已完成的素材记录');
    }
    const currentStageIndex = WorkflowJobService.stageIndex(contract, job.checkpoint.phase);
    const nextStageIndex = WorkflowJobService.stageIndex(contract, update.phase);
    if (currentStageIndex >= 0 && nextStageIndex < currentStageIndex) {
      throw new Error('进度不能回退到已完成阶段之前');
    }
    if (job.progress.phase === update.phase && update.completedUnits < job.progress.completedUnits) {
      throw new Error('同一处理阶段的进度不能倒退');
    }
    const now = new Date().toISOString();
    job.progress = {
      phase: update.phase,
      completedUnits: update.completedUnits,
      totalUnits: update.totalUnits,
      fraction: update.completedUnits / update.totalUnits,
      message: update.message,
      updatedAt: now
    };
    job.checkpoint = {
      checkpointVersion: 1,
      phase: update.phase,
      completedUnits: update.completedUnits,
      totalUnits: update.totalUnits,
      completedAssetIds: update.completedAssetIds.slice(),
      temporaryOutputUris: update.temporaryOutputUris.slice(),
      engineStateJson: update.engineStateJson,
      updatedAt: now
    };
    job.updatedAt = now;
    WorkflowJobService.writeJob(context, job);
    return WorkflowJobService.copyJob(job);
  }

  static requestPause(context: common.Context, jobId: string): WorkflowJob {
    const job = WorkflowJobService.requireJob(context, jobId);
    if (job.status === 'paused' || job.status === 'pause-requested') {
      return job;
    }
    if (job.status !== 'running') {
      throw new Error('只有正在运行的任务可以暂停');
    }
    job.pauseRequested = true;
    job.status = 'pause-requested';
    job.updatedAt = new Date().toISOString();
    WorkflowJobService.writeJob(context, job);
    return WorkflowJobService.copyJob(job);
  }

  static acknowledgePaused(context: common.Context, jobId: string): WorkflowJob {
    const job = WorkflowJobService.requireJob(context, jobId);
    if (job.status !== 'pause-requested') {
      throw new Error('作业没有等待暂停确认');
    }
    job.status = 'paused';
    job.pauseRequested = false;
    job.progress.message = '任务已暂停，可从上次进度继续';
    job.progress.updatedAt = new Date().toISOString();
    job.updatedAt = job.progress.updatedAt;
    WorkflowJobService.writeJob(context, job);
    return WorkflowJobService.copyJob(job);
  }

  static requestCancel(context: common.Context, jobId: string): WorkflowJob {
    const job = WorkflowJobService.requireJob(context, jobId);
    if (job.status === 'succeeded') {
      throw new Error('已完成的任务不能取消');
    }
    if (job.status === 'cancelled' || job.status === 'cancel-requested') {
      return job;
    }
    const now = new Date().toISOString();
    job.cancelRequested = true;
    if (job.status === 'running' || job.status === 'pause-requested') {
      job.status = 'cancel-requested';
      job.progress.message = '正在安全停止任务';
      job.progress.updatedAt = now;
    } else {
      job.status = 'cancelled';
      job.finishedAt = now;
      job.progress.message = '任务已取消';
      job.progress.updatedAt = now;
    }
    job.updatedAt = now;
    WorkflowJobService.writeJob(context, job);
    return WorkflowJobService.copyJob(job);
  }

  static acknowledgeCancelled(context: common.Context, jobId: string): WorkflowJob {
    const job = WorkflowJobService.requireJob(context, jobId);
    if (job.status !== 'cancel-requested') {
      throw new Error('作业没有等待取消确认');
    }
    const now = new Date().toISOString();
    job.status = 'cancelled';
    job.cancelRequested = true;
    job.finishedAt = now;
    job.updatedAt = now;
    job.progress.message = '任务已安全取消';
    job.progress.updatedAt = now;
    WorkflowJobService.writeJob(context, job);
    return WorkflowJobService.copyJob(job);
  }

  static shouldStop(context: common.Context, jobId: string): boolean {
    const job = WorkflowJobService.loadJob(context, jobId);
    return job === undefined || job.cancelRequested || job.pauseRequested;
  }

  static failJob(context: common.Context, jobId: string, code: string, message: string,
    recoverable: boolean): WorkflowJob {
    const job = WorkflowJobService.requireJob(context, jobId);
    if (job.status !== 'running' && job.status !== 'pause-requested' && job.status !== 'cancel-requested' &&
      job.status !== 'validating') {
      throw new Error('当前状态不能记录处理失败');
    }
    const now = new Date().toISOString();
    job.status = 'failed';
    job.failure = WorkflowJobService.failure(code, message, job.progress.phase, recoverable);
    job.cancelRequested = false;
    job.pauseRequested = false;
    job.finishedAt = now;
    job.updatedAt = now;
    job.progress.message = message;
    job.progress.updatedAt = now;
    job.diagnostics.push(WorkflowJobService.diagnostic(
      'error', 'job', code, jobId, message,
      recoverable ? '检查素材或设置后从上次进度继续。' : '创建新任务并重新处理。'
    ));
    WorkflowJobService.writeJob(context, job);
    return WorkflowJobService.copyJob(job);
  }

  /** paused 或 recoverable failed 会先重新校验素材，再回到 ready。 */
  static async resumeJob(context: common.Context, jobId: string): Promise<WorkflowTaskJobBundle> {
    const job = WorkflowJobService.requireJob(context, jobId);
    if (job.status !== 'paused' && (job.status !== 'failed' || job.failure === undefined ||
      !job.failure.recoverable)) {
      throw new Error('当前任务不能从上次进度继续');
    }
    job.status = 'queued';
    job.cancelRequested = false;
    job.pauseRequested = false;
    job.finishedAt = '';
    job.updatedAt = new Date().toISOString();
    job.progress.message = '正在为恢复任务重新校验素材';
    job.progress.updatedAt = job.updatedAt;
    WorkflowJobService.writeJob(context, job);
    return WorkflowJobService.prepareJob(context, jobId);
  }

  /**
   * 只有真实输出文件存在且非空时才完成任务；候选路径不会原样信任。
   */
  static completeJob(context: common.Context, jobId: string,
    candidates: WorkflowOutputCandidate[]): WorkflowJob {
    const job = WorkflowJobService.requireJob(context, jobId);
    if (job.status !== 'running') {
      throw new Error('只有正在运行的任务可以完成');
    }
    if (job.cancelRequested || job.pauseRequested) {
      throw new Error('任务正在停止，不能标记为完成');
    }
    if (candidates.length === 0) {
      throw new Error('没有可验证的输出文件');
    }
    const task = WorkflowJobService.requireTask(context, job.taskId);
    const contract = WorkflowCatalogService.getContract(task.workflowKind);
    const assetSet = AssetSetRepositoryService.load(context, task.assetSetId);
    if (assetSet === undefined) {
      throw new Error('任务素材集不存在，不能验证输出');
    }
    const finalStage = contract.stages[contract.stages.length - 1].stageId;
    if (job.progress.phase !== finalStage || job.progress.completedUnits !== job.progress.totalUnits) {
      throw new Error('处理引擎尚未完成合同中的写入阶段');
    }
    const now = new Date().toISOString();
    const outputs: WorkflowOutputArtifact[] = [];
    for (let index = 0; index < candidates.length; index++) {
      const candidate = candidates[index];
      if (candidate.uri.trim() === '' || !fileIo.accessSync(candidate.uri)) {
        throw new Error(`输出文件不存在：${candidate.role}`);
      }
      if (WorkflowJobService.isInputUri(assetSet, candidate.uri)) {
        throw new Error(`输出文件不能复用输入素材：${candidate.role}`);
      }
      const stat = fileIo.statSync(candidate.uri);
      if (stat.size <= 0) {
        throw new Error(`输出文件为空：${candidate.role}`);
      }
      outputs.push({
        artifactId: util.generateRandomUUID(),
        role: candidate.role,
        uri: candidate.uri,
        mimeType: candidate.mimeType,
        sizeBytes: stat.size,
        createdAt: now
      });
    }
    job.outputs = outputs;
    job.status = 'succeeded';
    job.failure = undefined;
    job.progress = WorkflowJobService.progress('complete', 1, 1, '处理完成');
    job.checkpoint = WorkflowJobService.checkpoint(
      'complete', job.checkpoint.completedAssetIds, job.checkpoint.temporaryOutputUris,
      job.checkpoint.engineStateJson, 1, 1
    );
    job.finishedAt = now;
    job.updatedAt = now;
    WorkflowJobService.writeJob(context, job);
    return WorkflowJobService.copyJob(job);
  }

  /**
   * 启动时调用。崩溃前 running 的作业转为 paused 并保留 checkpoint；
   * cancel-requested 则落实用户已持久化的取消意图。
   */
  static recoverInterruptedJobs(context: common.Context): WorkflowJob[] {
    const jobs = WorkflowJobService.listJobs(context);
    const recovered: WorkflowJob[] = [];
    for (let index = 0; index < jobs.length; index++) {
      const job = jobs[index];
      const now = new Date().toISOString();
      if (job.status === 'running' || job.status === 'pause-requested' || job.status === 'validating') {
        job.status = 'paused';
        job.pauseRequested = false;
        job.progress.message = '上次处理意外中断，可从已保存进度继续';
        job.progress.updatedAt = now;
        job.updatedAt = now;
        job.diagnostics.push(WorkflowJobService.diagnostic(
          'warning', 'job', 'JOB_INTERRUPTED', job.jobId,
          '上次处理未正常结束', '确认素材仍在后恢复任务。'
        ));
        WorkflowJobService.writeJob(context, job);
        recovered.push(WorkflowJobService.copyJob(job));
      } else if (job.status === 'cancel-requested') {
        job.status = 'cancelled';
        job.finishedAt = now;
        job.updatedAt = now;
        job.progress.message = '任务已取消';
        job.progress.updatedAt = now;
        WorkflowJobService.writeJob(context, job);
        recovered.push(WorkflowJobService.copyJob(job));
      }
    }
    return recovered;
  }

  static formatError(error: BusinessError | Error): string {
    const businessError = error as BusinessError;
    if (businessError.code !== undefined) {
      return '任务文件读写失败，请检查剩余空间并重试';
    }
    return toUserFacingErrorMessage(error.message, '任务处理失败，请稍后重试');
  }

  private static validateTask(task: WorkflowTask, assetSet: AssetSet | undefined): WorkflowDiagnostic[] {
    const diagnostics: WorkflowDiagnostic[] = [];
    const contract = WorkflowCatalogService.getContract(task.workflowKind);
    if (task.contractId !== contract.contractId || task.contractVersion !== contract.contractVersion) {
      diagnostics.push(WorkflowJobService.diagnostic(
        'error', 'task', 'CONTRACT_VERSION_MISMATCH', task.taskId,
        '任务合同版本与当前应用不一致', '重新创建该工作流任务。'
      ));
    }
    if (assetSet === undefined) {
      diagnostics.push(WorkflowJobService.diagnostic(
        'error', 'task', 'ASSET_SET_MISSING', task.taskId,
        '任务引用的素材集不存在', '重新选择素材并创建任务。'
      ));
      return diagnostics;
    }
    if (assetSet.workflowKind !== task.workflowKind) {
      diagnostics.push(WorkflowJobService.diagnostic(
        'error', 'task', 'WORKFLOW_KIND_MISMATCH', task.taskId,
        '素材集与任务类型不一致', '为当前工作流重新选择素材。'
      ));
    }
    if (assetSet.state !== 'valid') {
      diagnostics.push(WorkflowJobService.diagnostic(
        'error', 'task', 'ASSET_SET_INVALID', task.taskId,
        '素材集未通过读取校验', '查看素材诊断并重新导入失效文件。'
      ));
      WorkflowJobService.appendToArray(diagnostics, assetSet.diagnostics);
    }
    if (task.selectedAssetIds.length < contract.minimumAssetCount ||
      task.selectedAssetIds.length > contract.maximumAssetCount) {
      diagnostics.push(WorkflowJobService.diagnostic(
        'error', 'task', 'SELECTION_COUNT_OUT_OF_RANGE', task.taskId,
        `该工作流需要 ${contract.minimumAssetCount} 到 ${contract.maximumAssetCount} 张素材`,
        '调整任务素材清单后重新创建任务。'
      ));
    }
    const seenIds: string[] = [];
    for (let index = 0; index < task.selectedAssetIds.length; index++) {
      const assetId = task.selectedAssetIds[index];
      if (seenIds.indexOf(assetId) >= 0) {
        diagnostics.push(WorkflowJobService.diagnostic(
          'error', 'task', 'DUPLICATE_SELECTED_ASSET', task.taskId,
          '任务清单包含重复素材', '移除重复项后重试。'
        ));
        break;
      }
      seenIds.push(assetId);
      if (WorkflowJobService.findAsset(assetSet, assetId) === undefined) {
        diagnostics.push(WorkflowJobService.diagnostic(
          'error', 'task', 'SELECTED_ASSET_MISSING', task.taskId,
          '任务清单引用了不存在的素材', '重新选择素材后创建任务。'
        ));
      }
    }
    if (task.selectedAssetIds.indexOf(task.referenceAssetId) < 0) {
      diagnostics.push(WorkflowJobService.diagnostic(
        'error', 'task', 'REFERENCE_ASSET_INVALID', task.taskId,
        '参考帧不在当前参与素材中', '重新选择一张参与处理的素材作为参考帧。'
      ));
    }
    if (!WorkflowJobService.sameStringArray(task.executionPlan.sourceAssetIds, task.selectedAssetIds) ||
      task.executionPlan.referenceAssetId !== task.referenceAssetId) {
      diagnostics.push(WorkflowJobService.diagnostic(
        'error', 'task', 'EXECUTION_PLAN_STALE', task.taskId,
        '任务的可重算配方与当前素材选择不一致', '保存当前选择并重新创建处理作业。'
      ));
    }
    WorkflowJobService.appendToArray(
      diagnostics,
      WorkflowCatalogService.validateParameters(task.workflowKind, task.parameters, task.taskId)
    );
    return diagnostics;
  }

  private static orderedAssetSet(assetSet: AssetSet, selectedAssetIds: string[]): AssetSet {
    const ordered = WorkflowJobService.copyAssetSet(assetSet);
    ordered.assets = [];
    for (let index = 0; index < selectedAssetIds.length; index++) {
      const asset = WorkflowJobService.findAsset(assetSet, selectedAssetIds[index]);
      if (asset !== undefined) {
        ordered.assets.push(JSON.parse(JSON.stringify(asset)) as WorkflowAsset);
      }
    }
    return ordered;
  }

  private static assertAssetIdsBelongToTask(task: WorkflowTask, assetIds: string[]): void {
    for (let index = 0; index < assetIds.length; index++) {
      if (task.selectedAssetIds.indexOf(assetIds[index]) < 0) {
        throw new Error('任务恢复信息包含任务清单之外的素材');
      }
    }
  }

  private static containsAll(values: string[], requiredValues: string[]): boolean {
    for (let index = 0; index < requiredValues.length; index++) {
      if (values.indexOf(requiredValues[index]) < 0) {
        return false;
      }
    }
    return true;
  }

  private static isInputUri(assetSet: AssetSet, uri: string): boolean {
    for (let index = 0; index < assetSet.assets.length; index++) {
      if (assetSet.assets[index].localUri === uri || assetSet.assets[index].sourceUri === uri ||
        assetSet.assets[index].rawSourceUri === uri) {
        return true;
      }
    }
    return false;
  }

  private static findAsset(assetSet: AssetSet, assetId: string): WorkflowAsset | undefined {
    for (let index = 0; index < assetSet.assets.length; index++) {
      if (assetSet.assets[index].assetId === assetId) {
        return assetSet.assets[index];
      }
    }
    return undefined;
  }

  private static isContractStage(contract: WorkflowContract, phase: string): boolean {
    for (let index = 0; index < contract.stages.length; index++) {
      if (contract.stages[index].stageId === phase) {
        return true;
      }
    }
    return false;
  }

  private static stageIndex(contract: WorkflowContract, phase: string): number {
    for (let index = 0; index < contract.stages.length; index++) {
      if (contract.stages[index].stageId === phase) {
        return index;
      }
    }
    return -1;
  }

  private static createJobRecord(task: WorkflowTask, now: string): WorkflowJob {
    return {
      kind: LUMEN_WORKFLOW_JOB_FILE_KIND,
      schemaVersion: LUMEN_WORKFLOW_SCHEMA_VERSION,
      jobId: util.generateRandomUUID(),
      taskId: task.taskId,
      workflowKind: task.workflowKind,
      status: 'queued',
      progress: WorkflowJobService.progress('queued', 0, 1, '等待校验'),
      checkpoint: WorkflowJobService.checkpoint('queued', [], [], ''),
      cancelRequested: false,
      pauseRequested: false,
      attemptCount: 0,
      createdAt: now,
      updatedAt: now,
      startedAt: '',
      finishedAt: '',
      outputs: [],
      diagnostics: []
    };
  }

  private static progress(phase: string, completedUnits: number, totalUnits: number,
    message: string): WorkflowProgress {
    const now = new Date().toISOString();
    return {
      phase,
      completedUnits,
      totalUnits,
      fraction: totalUnits <= 0 ? 0 : completedUnits / totalUnits,
      message,
      updatedAt: now
    };
  }

  private static checkpoint(phase: string, completedAssetIds: string[], temporaryOutputUris: string[],
    engineStateJson: string, completedUnits: number = 0, totalUnits: number = 1): WorkflowCheckpoint {
    return {
      checkpointVersion: 1,
      phase,
      completedUnits,
      totalUnits,
      completedAssetIds: completedAssetIds.slice(),
      temporaryOutputUris: temporaryOutputUris.slice(),
      engineStateJson,
      updatedAt: new Date().toISOString()
    };
  }

  private static failure(code: string, message: string, phase: string, recoverable: boolean): WorkflowFailure {
    return { code, message, phase, recoverable, occurredAt: new Date().toISOString() };
  }

  private static diagnostic(severity: 'info' | 'warning' | 'error', scope: 'task' | 'job', code: string,
    subjectId: string, message: string, recoverySuggestion: string): WorkflowDiagnostic {
    return {
      id: util.generateRandomUUID(),
      occurredAt: new Date().toISOString(),
      severity,
      scope,
      code,
      subjectId,
      message,
      recoverySuggestion
    };
  }

  private static hasErrors(diagnostics: WorkflowDiagnostic[]): boolean {
    for (let index = 0; index < diagnostics.length; index++) {
      if (diagnostics[index].severity === 'error') {
        return true;
      }
    }
    return false;
  }

  private static appendDiagnostics(job: WorkflowJob, diagnostics: WorkflowDiagnostic[]): void {
    WorkflowJobService.appendToArray(job.diagnostics, diagnostics);
  }

  private static appendToArray(target: WorkflowDiagnostic[], source: WorkflowDiagnostic[]): void {
    for (let index = 0; index < source.length; index++) {
      target.push(source[index]);
    }
  }

  private static keepJobDiagnostics(source: WorkflowDiagnostic[]): WorkflowDiagnostic[] {
    const result: WorkflowDiagnostic[] = [];
    for (let index = 0; index < source.length; index++) {
      if (source[index].scope === 'job') {
        result.push(source[index]);
      }
    }
    return result;
  }

  private static assetIds(assetSet: AssetSet): string[] {
    const ids: string[] = [];
    for (let index = 0; index < assetSet.assets.length; index++) {
      if (assetSet.assets[index].included && assetSet.assets[index].state === 'available') {
        ids.push(assetSet.assets[index].assetId);
      }
    }
    return ids;
  }

  private static resolveReferenceAssetId(sourceAssetIds: string[], preferred: string): string {
    if (preferred !== '' && sourceAssetIds.indexOf(preferred) >= 0) {
      return preferred;
    }
    return sourceAssetIds.length === 0 ? '' : sourceAssetIds[0];
  }

  private static createExecutionPlan(contract: WorkflowContract, sourceAssetIds: string[], referenceAssetId: string,
    parameters: WorkflowParameters, createdAt: string): WorkflowExecutionPlan {
    return {
      planVersion: 1,
      engineId: contract.engineId,
      engineVersion: `contract-${contract.contractVersion}`,
      algorithmVersion: `${contract.workflowKind}-local-1`,
      sourceAssetIds: sourceAssetIds.slice(),
      referenceAssetId,
      parameters: WorkflowJobService.copyParameters(parameters),
      createdAt
    };
  }

  private static sameStringArray(left: string[], right: string[]): boolean {
    if (left.length !== right.length) {
      return false;
    }
    for (let index = 0; index < left.length; index += 1) {
      if (left[index] !== right[index]) {
        return false;
      }
    }
    return true;
  }

  private static copyParameters(parameters: WorkflowParameters): WorkflowParameters {
    return JSON.parse(JSON.stringify(parameters)) as WorkflowParameters;
  }

  private static copyTask(task: WorkflowTask): WorkflowTask {
    return JSON.parse(JSON.stringify(task)) as WorkflowTask;
  }

  private static copyJob(job: WorkflowJob): WorkflowJob {
    return JSON.parse(JSON.stringify(job)) as WorkflowJob;
  }

  private static copyAssetSet(assetSet: AssetSet): AssetSet {
    return JSON.parse(JSON.stringify(assetSet)) as AssetSet;
  }

  private static requireTask(context: common.Context, taskId: string): WorkflowTask {
    const task = WorkflowJobService.loadTask(context, taskId);
    if (task === undefined) {
      throw new Error('工作流任务不存在或文件已损坏');
    }
    return task;
  }

  private static requireJob(context: common.Context, jobId: string): WorkflowJob {
    const job = WorkflowJobService.loadJob(context, jobId);
    if (job === undefined) {
      throw new Error('工作流作业不存在或文件已损坏');
    }
    return job;
  }

  private static writeTask(context: common.Context, task: WorkflowTask): void {
    const path = WorkflowJobService.getTaskPath(context, task.taskId);
    WorkflowJobService.atomicWrite(path, JSON.stringify(task, null, 2));
    if (WorkflowJobService.readTask(path, task.taskId) === undefined) {
      throw new Error('工作流任务保存后校验失败');
    }
  }

  private static writeJob(context: common.Context, job: WorkflowJob): void {
    const path = WorkflowJobService.getJobPath(context, job.jobId);
    WorkflowJobService.atomicWrite(path, JSON.stringify(job, null, 2));
    if (WorkflowJobService.readJob(path, job.jobId) === undefined) {
      throw new Error('工作流作业保存后校验失败');
    }
  }

  private static readTask(path: string, expectedId?: string): WorkflowTask | undefined {
    if (!fileIo.accessSync(path)) {
      return undefined;
    }
    try {
      const task = JSON.parse(fileIo.readTextSync(path)) as WorkflowTask;
      WorkflowJobService.normalizeTask(task);
      if (!WorkflowJobService.isValidTask(task) || (expectedId !== undefined && task.taskId !== expectedId)) {
        return undefined;
      }
      return WorkflowJobService.copyTask(task);
    } catch (_error) {
      return undefined;
    }
  }

  private static readJob(path: string, expectedId?: string): WorkflowJob | undefined {
    if (!fileIo.accessSync(path)) {
      return undefined;
    }
    try {
      const job = JSON.parse(fileIo.readTextSync(path)) as WorkflowJob;
      if (!WorkflowJobService.isValidJob(job) || (expectedId !== undefined && job.jobId !== expectedId)) {
        return undefined;
      }
      return WorkflowJobService.copyJob(job);
    } catch (_error) {
      return undefined;
    }
  }

  private static isValidTask(task: WorkflowTask): boolean {
    if (task === undefined || task === null || task.kind !== LUMEN_WORKFLOW_TASK_FILE_KIND ||
      task.schemaVersion !== LUMEN_WORKFLOW_SCHEMA_VERSION || !WorkflowJobService.isSafeId(task.taskId) ||
      !WorkflowJobService.isSafeId(task.assetSetId) || typeof task.projectId !== 'string' ||
      typeof task.contractId !== 'string' || !Number.isFinite(task.contractVersion) ||
      !Array.isArray(task.selectedAssetIds) || typeof task.referenceAssetId !== 'string' ||
      !Array.isArray(task.diagnostics) || task.executionPlan === undefined || task.executionPlan === null ||
      task.executionPlan.planVersion !== 1 || typeof task.executionPlan.engineId !== 'string' ||
      typeof task.executionPlan.engineVersion !== 'string' || typeof task.executionPlan.algorithmVersion !== 'string' ||
      !Array.isArray(task.executionPlan.sourceAssetIds) || typeof task.executionPlan.referenceAssetId !== 'string' ||
      task.executionPlan.parameters === undefined || task.executionPlan.parameters === null ||
      !WorkflowJobService.isTimestamp(task.executionPlan.createdAt) ||
      !WorkflowJobService.isTimestamp(task.createdAt) || !WorkflowJobService.isTimestamp(task.updatedAt) ||
      task.parameters === undefined || task.parameters === null) {
      return false;
    }
    try {
      WorkflowCatalogService.getContract(task.workflowKind);
    } catch (_error) {
      return false;
    }
    return true;
  }

  private static normalizeTask(task: WorkflowTask): void {
    if (!Array.isArray(task.selectedAssetIds)) {
      return;
    }
    if (typeof task.referenceAssetId !== 'string' || task.referenceAssetId === '') {
      task.referenceAssetId = task.selectedAssetIds.length === 0 ? '' : task.selectedAssetIds[0];
    }
    if (task.executionPlan === undefined || task.executionPlan === null) {
      let contract: WorkflowContract;
      try {
        contract = WorkflowCatalogService.getContract(task.workflowKind);
      } catch (_error) {
        return;
      }
      task.executionPlan = WorkflowJobService.createExecutionPlan(
        contract, task.selectedAssetIds, task.referenceAssetId, task.parameters, task.createdAt
      );
    }
  }

  private static isValidJob(job: WorkflowJob): boolean {
    if (job === undefined || job === null || job.kind !== LUMEN_WORKFLOW_JOB_FILE_KIND ||
      job.schemaVersion !== LUMEN_WORKFLOW_SCHEMA_VERSION || !WorkflowJobService.isSafeId(job.jobId) ||
      !WorkflowJobService.isSafeId(job.taskId) || !WorkflowJobService.isJobStatus(job.status) ||
      job.progress === undefined || job.progress === null || job.checkpoint === undefined || job.checkpoint === null ||
      !Number.isFinite(job.progress.completedUnits) || !Number.isFinite(job.progress.totalUnits) ||
      !Number.isFinite(job.progress.fraction) || typeof job.progress.phase !== 'string' ||
      typeof job.progress.message !== 'string' || !WorkflowJobService.isTimestamp(job.progress.updatedAt) ||
      !Number.isFinite(job.attemptCount) || job.attemptCount < 0 || typeof job.cancelRequested !== 'boolean' ||
      typeof job.pauseRequested !== 'boolean' || !WorkflowJobService.isTimestamp(job.createdAt) ||
      !WorkflowJobService.isTimestamp(job.updatedAt) || !Array.isArray(job.outputs) ||
      !Array.isArray(job.diagnostics) || !Array.isArray(job.checkpoint.completedAssetIds) ||
      !Array.isArray(job.checkpoint.temporaryOutputUris) || typeof job.checkpoint.engineStateJson !== 'string') {
      return false;
    }
    if (!Number.isFinite(job.checkpoint.completedUnits) || !Number.isFinite(job.checkpoint.totalUnits) ||
      job.checkpoint.completedUnits < 0 || job.checkpoint.totalUnits <= 0 ||
      job.checkpoint.completedUnits > job.checkpoint.totalUnits) {
      return false;
    }
    if (job.startedAt !== '' && !WorkflowJobService.isTimestamp(job.startedAt)) {
      return false;
    }
    if (job.finishedAt !== '' && !WorkflowJobService.isTimestamp(job.finishedAt)) {
      return false;
    }
    try {
      WorkflowCatalogService.getContract(job.workflowKind);
    } catch (_error) {
      return false;
    }
    return true;
  }

  private static isJobStatus(status: WorkflowJobStatus): boolean {
    return status === 'queued' || status === 'validating' || status === 'ready' || status === 'running' ||
      status === 'pause-requested' || status === 'paused' || status === 'cancel-requested' ||
      status === 'cancelled' || status === 'failed' || status === 'succeeded';
  }

  private static atomicWrite(path: string, content: string): void {
    const temporaryPath = `${path}.tmp-${util.generateRandomUUID()}`;
    let file: fileIo.File | undefined = undefined;
    try {
      file = fileIo.openSync(
        temporaryPath,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      const encoded = new util.TextEncoder('utf-8').encodeInto(content);
      const written = fileIo.writeSync(file.fd, encoded.buffer);
      if (written !== encoded.byteLength) {
        throw new Error(`任务状态未完整写入：${written}/${encoded.byteLength} 字节`);
      }
      fileIo.fsyncSync(file.fd);
      fileIo.closeSync(file);
      file = undefined;
      fileIo.moveFileSync(temporaryPath, path, 0);
    } catch (error) {
      if (file !== undefined) {
        try {
          fileIo.closeSync(file);
        } catch (_closeError) {
        }
      }
      if (fileIo.accessSync(temporaryPath)) {
        try {
          fileIo.unlinkSync(temporaryPath);
        } catch (_cleanupError) {
        }
      }
      throw new Error(`任务状态写入失败：${WorkflowJobService.formatError(error as Error)}`);
    }
  }

  private static removeRecordFile(path: string, label: string): void {
    if (!fileIo.accessSync(path)) {
      return;
    }
    fileIo.unlinkSync(path);
    if (fileIo.accessSync(path)) {
      throw new Error(`${label}记录删除后仍然存在`);
    }
  }

  private static ensureDirectories(context: common.Context): void {
    const directories: string[] = [
      WorkflowJobService.getWorkflowDirectory(context),
      WorkflowJobService.getTaskDirectory(context),
      WorkflowJobService.getJobDirectory(context),
      WorkflowJobService.getQuarantineDirectory(context)
    ];
    for (let index = 0; index < directories.length; index++) {
      if (!fileIo.accessSync(directories[index])) {
        fileIo.mkdirSync(directories[index]);
      }
    }
  }

  private static getWorkflowDirectory(context: common.Context): string {
    return `${context.filesDir}/${WORKFLOW_DIRECTORY_NAME}`;
  }

  private static getTaskDirectory(context: common.Context): string {
    return `${WorkflowJobService.getWorkflowDirectory(context)}/${TASK_DIRECTORY_NAME}`;
  }

  private static getJobDirectory(context: common.Context): string {
    return `${WorkflowJobService.getWorkflowDirectory(context)}/${JOB_DIRECTORY_NAME}`;
  }

  private static getQuarantineDirectory(context: common.Context): string {
    return `${WorkflowJobService.getWorkflowDirectory(context)}/${QUARANTINE_DIRECTORY_NAME}`;
  }

  private static getTaskPath(context: common.Context, taskId: string): string {
    return `${WorkflowJobService.getTaskDirectory(context)}/${taskId}${TASK_FILE_SUFFIX}`;
  }

  private static getJobPath(context: common.Context, jobId: string): string {
    return `${WorkflowJobService.getJobDirectory(context)}/${jobId}${JOB_FILE_SUFFIX}`;
  }

  private static quarantine(context: common.Context, sourcePath: string, sourceName: string): void {
    if (!fileIo.accessSync(sourcePath)) {
      return;
    }
    const safeName = sourceName.replace(/[\\/:*?"<>|]/g, '-');
    const destination = `${WorkflowJobService.getQuarantineDirectory(context)}/${Date.now()}-${safeName}`;
    try {
      fileIo.moveFileSync(sourcePath, destination, 0);
    } catch (_error) {
    }
  }

  private static assertSafeId(value: string, label: string): void {
    if (!WorkflowJobService.isSafeId(value)) {
      throw new Error(`${label} ID 无效`);
    }
  }

  private static isSafeId(value: string): boolean {
    if (typeof value !== 'string' || value.length < 1 || value.length > 128 || value === '.' || value === '..') {
      return false;
    }
    for (let index = 0; index < value.length; index++) {
      const code = value.charCodeAt(index);
      const digit = code >= 48 && code <= 57;
      const uppercase = code >= 65 && code <= 90;
      const lowercase = code >= 97 && code <= 122;
      const punctuation = code === 45 || code === 46 || code === 95;
      if (!digit && !uppercase && !lowercase && !punctuation) {
        return false;
      }
    }
    return true;
  }

  private static isTimestamp(value: string): boolean {
    return typeof value === 'string' && value !== '' && Number.isFinite(Date.parse(value));
  }
}
