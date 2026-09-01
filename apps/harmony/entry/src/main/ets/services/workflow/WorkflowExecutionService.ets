import { common } from '@kit.AbilityKit';
import {
  LandscapeWorkflowKind,
  WorkflowExecutionEnvelope,
  WorkflowJob
} from '../../models/LandscapeWorkflow';
import { FocusStackWorkflowExecutor } from './FocusStackWorkflowExecutor';
import { HdrWorkflowExecutor } from './HdrWorkflowExecutor';
import { MilkyWayWorkflowExecutor } from './MilkyWayWorkflowExecutor';
import { PanoramaWorkflowService } from './PanoramaWorkflowService';
import { StackWorkflowExecutor } from './StackWorkflowExecutor';
import { TimelapseWorkflowService } from './TimelapseWorkflowService';
import { WorkflowContinuousTaskService } from './WorkflowContinuousTaskService';
import { WorkflowExecutionResult } from './WorkflowExecutionContracts';
import {
  EngineCheckpointState,
  WorkflowExecutionError,
  WorkflowExecutionRuntimeService,
  WorkflowStopSignal
} from './WorkflowExecutionRuntimeService';
import { WorkflowJobService } from './WorkflowJobService';

/**
 * 工作流总协调器。
 *
 * 本类只负责领取任务、获取后台运行能力、分派专项执行器和统一收口状态。像素算法、
 * 条带 I/O、诊断清单与题材策略必须留在对应执行器中，避免再次形成总执行器巨石。
 */
export class WorkflowExecutionService {
  static async executeJob(context: common.Context, jobId: string): Promise<WorkflowJob> {
    const envelope = WorkflowJobService.claimJob(context, jobId);
    return WorkflowExecutionService.executeClaimedEnvelope(context, envelope);
  }

  /** 兼容旧调用点；新代码优先使用语义更明确的 executeJob。 */
  static async execute(context: common.Context, jobId: string): Promise<WorkflowJob> {
    return WorkflowExecutionService.executeJob(context, jobId);
  }

  static async executeNextReady(context: common.Context,
    workflowKind?: LandscapeWorkflowKind): Promise<WorkflowJob | undefined> {
    const envelope = WorkflowJobService.claimNextReadyJob(context, workflowKind);
    if (envelope === undefined) return undefined;
    return WorkflowExecutionService.executeClaimedEnvelope(context, envelope);
  }

  /**
   * 已领取任务只能从信封继续执行，不能再次调用 claim。该边界同时供指定任务和队列
   * 执行复用，确保失败、暂停、取消以及后台任务释放逻辑只有一份实现。
   */
  private static async executeClaimedEnvelope(context: common.Context,
    envelope: WorkflowExecutionEnvelope): Promise<WorkflowJob> {
    const state = WorkflowExecutionRuntimeService.restoreOrCreateState(context, envelope);
    const continuousTask = await WorkflowContinuousTaskService.acquire(context);
    state.continuousBackgroundAvailable = continuousTask.active;
    try {
      WorkflowExecutionRuntimeService.preflightDiskBudget(context, envelope, state);
      const result = await WorkflowExecutionService.dispatch(context, envelope, state);
      return WorkflowJobService.completeJob(context, envelope.job.jobId, result.candidates);
    } catch (error) {
      return WorkflowExecutionService.finishFailure(context, envelope.job.jobId, state, error);
    } finally {
      WorkflowExecutionRuntimeService.releaseDiskBudget(envelope.job.jobId);
      await WorkflowContinuousTaskService.release(context, continuousTask);
    }
  }

  /** 题材分派表只选择执行器，不承载任何题材算法。 */
  private static async dispatch(context: common.Context, envelope: WorkflowExecutionEnvelope,
    state: EngineCheckpointState): Promise<WorkflowExecutionResult> {
    switch (envelope.task.workflowKind) {
      case 'stack':
        return StackWorkflowExecutor.execute(context, envelope, state);
      case 'hdr':
        return HdrWorkflowExecutor.execute(context, envelope, state);
      case 'focus-stack':
        return FocusStackWorkflowExecutor.execute(context, envelope, state);
      case 'panorama':
        return PanoramaWorkflowService.executePanorama(context, envelope, state);
      case 'milky-way-star-reduction':
        return MilkyWayWorkflowExecutor.execute(context, envelope, state);
      case 'timelapse':
        return TimelapseWorkflowService.executeTimelapse(context, envelope, state);
      default:
        throw new WorkflowExecutionError(
          'WORKFLOW_NOT_SUPPORTED', '当前工作流没有可执行的本地引擎', false
        );
    }
  }

  /**
   * 统一把异常映射为持久任务状态。取消清理临时目录；暂停保留 checkpoint；普通失败
   * 清理当前 attempt 的半成品，恢复时会依据持久配方重新创建目录。
   */
  private static finishFailure(context: common.Context, jobId: string,
    state: EngineCheckpointState, error: Error): WorkflowJob {
    const stopSignal = error as WorkflowStopSignal;
    if (stopSignal.name === 'WorkflowStopSignal') return stopSignal.job;

    const current = WorkflowJobService.loadJob(context, jobId);
    if (current === undefined) throw new Error(error.message);
    if (current.status === 'cancel-requested') {
      WorkflowExecutionRuntimeService.cleanupDirectory(context, jobId, state.outputDirectory);
      return WorkflowJobService.acknowledgeCancelled(context, jobId);
    }
    if (current.status === 'pause-requested') {
      return WorkflowJobService.acknowledgePaused(context, jobId);
    }
    if (current.status !== 'running') return current;

    const executionError = error as WorkflowExecutionError;
    // 预检尚未生成新像素产物；空间不足时保留此前已完成帧，让释放空间后仍可恢复。
    if (executionError.code !== 'WORKFLOW_DISK_SPACE_LOW' &&
      executionError.code !== 'WORKFLOW_STORAGE_STATUS_UNAVAILABLE' &&
      executionError.code !== 'WORKFLOW_STORAGE_ESTIMATE_FAILED') {
      WorkflowExecutionRuntimeService.cleanupDirectory(context, jobId, state.outputDirectory);
    }
    return WorkflowJobService.failJob(
      context,
      jobId,
      executionError.code === undefined ? 'WORKFLOW_EXECUTION_FAILED' : executionError.code,
      executionError.message === '' ? '本地处理失败，请检查素材和剩余空间' : executionError.message,
      executionError.recoverable === undefined ? true : executionError.recoverable
    );
  }
}
