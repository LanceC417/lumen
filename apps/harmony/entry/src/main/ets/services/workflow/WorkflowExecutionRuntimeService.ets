import { common } from '@kit.AbilityKit';
import { fileIo, statfs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import {
  WorkflowExecutionEnvelope,
  WorkflowJob
} from '../../models/LandscapeWorkflow';
import { WorkflowJobService } from './WorkflowJobService';
import {
  estimateWorkflowDiskBudget,
  evaluateWorkflowDiskBudget,
  formatWorkflowDiskBytes,
  WorkflowDiskBudget,
  WorkflowDiskFrame
} from './WorkflowDiskBudgetMath';
import { hasCompleteWorkflowPngEnvelope } from './WorkflowPngIntegrityMath';

const OUTPUT_DIRECTORY_NAME: string = 'lumen-workflow-outputs';
const LOCAL_RASTER_CHECKPOINT_VERSION: string = 'local-raster-v6-file-position';

/**
 * 可持久化的本地工作流运行状态。
 *
 * 新人接手时要注意：这里仅保存恢复任务必需的小字段，绝不能把像素缓冲区写进
 * checkpoint；像素中间结果统一落在 outputDirectory 下的临时文件中。
 */
export interface EngineCheckpointState {
  outputDirectory: string;
  algorithm: string;
  width: number;
  height: number;
  detail: string;
  /** false 表示系统未授予 taskKeeping，本次只能在前台持续执行。 */
  continuousBackgroundAvailable?: boolean;
}

/** 运行时只依赖的最小原始图描述，避免反向依赖具体算法的帧类型。 */
export interface WorkflowRawRasterStore {
  path: string;
  width: number;
  height: number;
}

/** 带稳定错误码的工作流错误，UI 和作业仓库据此决定是否允许重试。 */
export class WorkflowExecutionError extends Error {
  code: string;
  recoverable: boolean;

  constructor(code: string, message: string, recoverable: boolean = true) {
    super(message);
    this.name = 'WorkflowExecutionError';
    this.code = code;
    this.recoverable = recoverable;
  }
}

/** 暂停和取消属于正常控制流，不应被记录成算法失败。 */
export class WorkflowStopSignal extends Error {
  job: WorkflowJob;

  constructor(job: WorkflowJob) {
    super(job.status === 'paused' ? '任务已暂停' : '任务已取消');
    this.name = 'WorkflowStopSignal';
    this.job = job;
  }
}

/**
 * 工作流运行时边界。
 *
 * 该服务只负责作业状态、checkpoint、协作式让出主线程和临时文件 I/O；堆栈、
 * 全景、缩星等像素算法必须留在各自执行器中。这样可以在不理解算法细节的前提下
 * 单独维护暂停、恢复、取消和磁盘错误处理。
 */
export class WorkflowExecutionRuntimeService {
  private static diskReservations: Map<string, number> = new Map<string, number>();

  /** 领取任务后、像素解码前预检；仅保留预算，不删除输入、不通过偷偷缩图规避不足。 */
  static preflightDiskBudget(context: common.Context, envelope: WorkflowExecutionEnvelope,
    state: EngineCheckpointState): void {
    const frames: WorkflowDiskFrame[] = [];
    for (const asset of envelope.assetSet.assets) {
      frames.push({
        assetId: asset.assetId, width: asset.pixelWidth, height: asset.pixelHeight,
        milkyWayRole: asset.milkyWayRole
      });
    }
    let budget: WorkflowDiskBudget;
    try {
      budget = estimateWorkflowDiskBudget({
        workflowKind: envelope.task.workflowKind, frames, referenceAssetId: envelope.task.referenceAssetId,
        hdrMergeMode: envelope.task.parameters.hdrMergeMode,
        timelapseOutputFormat: envelope.task.parameters.timelapseOutputFormat,
        timelapseFramesPerSecond: envelope.task.parameters.timelapseFramesPerSecond,
        reusableTimelapseFrames: WorkflowExecutionRuntimeService.reusableTimelapseFrameCount(envelope, state)
      });
    } catch (_error) {
      throw new WorkflowExecutionError(
        'WORKFLOW_STORAGE_ESTIMATE_FAILED', '素材尺寸或输出参数不足以安全估算存储空间，请重新校验素材后重试', true
      );
    }
    let freeBytes: number;
    try {
      freeBytes = statfs.getFreeSizeSync(context.filesDir);
      if (!Number.isSafeInteger(freeBytes) || freeBytes < 0) throw new Error('Invalid free size');
    } catch (_error) {
      throw new WorkflowExecutionError(
        'WORKFLOW_STORAGE_STATUS_UNAVAILABLE', '无法读取设备剩余存储空间，尚未开始解码；请检查存储状态后重试', true
      );
    }
    let reservedBytes = 0;
    WorkflowExecutionRuntimeService.diskReservations.forEach((bytes: number, jobId: string): void => {
      if (jobId !== envelope.job.jobId) reservedBytes += bytes;
    });
    const decision = evaluateWorkflowDiskBudget(budget.requiredAdditionalBytes, freeBytes, reservedBytes);
    if (!decision.sufficient) {
      throw new WorkflowExecutionError(
        'WORKFLOW_DISK_SPACE_LOW',
        `${envelope.contract.displayName}预计额外需要 ${formatWorkflowDiskBytes(budget.requiredAdditionalBytes)}` +
        `（含 ${formatWorkflowDiskBytes(budget.safetyBytes)} 安全余量）；` +
        `当前可用 ${formatWorkflowDiskBytes(decision.availableBytes)}` +
        `${reservedBytes > 0 ? '（已预留其他运行任务所需空间）' : ''}，` +
        `还差 ${formatWorkflowDiskBytes(decision.shortageBytes)}。请减少参与帧数或释放空间后重试，原素材未改动。`,
        true
      );
    }
    WorkflowExecutionRuntimeService.diskReservations.set(envelope.job.jobId, budget.requiredAdditionalBytes);
  }

  static releaseDiskBudget(jobId: string): void {
    WorkflowExecutionRuntimeService.diskReservations.delete(jobId);
  }

  private static reusableTimelapseFrameCount(envelope: WorkflowExecutionEnvelope,
    state: EngineCheckpointState): number {
    if (envelope.task.workflowKind !== 'timelapse' || state.width <= 0 || state.height <= 0) return 0;
    let reusable = 0;
    for (let index = 0; index < envelope.assetSet.assets.length; index += 1) {
      const path = `${state.outputDirectory}/frame-${(index + 1).toString().padStart(6, '0')}.png`;
      try {
        if (!fileIo.accessSync(path)) continue;
        const size = fileIo.statSync(path).size;
        if (size >= 57 && hasCompleteWorkflowPngEnvelope(
          WorkflowExecutionRuntimeService.readExactBytes(path, 0, 33),
          WorkflowExecutionRuntimeService.readExactBytes(path, size - 12, 12),
          size, state.width, state.height
        )) reusable += 1;
      } catch (_error) {
        // 损坏或未完成帧不提供预算抵扣，后续会重新渲染。
      }
    }
    return reusable;
  }

  static restoreOrCreateState(context: common.Context,
    envelope: WorkflowExecutionEnvelope): EngineCheckpointState {
    const checkpointJson = envelope.job.checkpoint.engineStateJson;
    if (checkpointJson !== '') {
      try {
        const restored = JSON.parse(checkpointJson) as EngineCheckpointState;
        const belongsToCurrentJob =
          WorkflowExecutionRuntimeService.isOwnedAttemptDirectory(context, envelope.job.jobId, restored.outputDirectory) &&
          restored.algorithm === envelope.task.workflowKind &&
          restored.detail === LOCAL_RASTER_CHECKPOINT_VERSION &&
          Number.isSafeInteger(restored.width) && restored.width >= 0 &&
          Number.isSafeInteger(restored.height) && restored.height >= 0;
        if (belongsToCurrentJob) {
          WorkflowExecutionRuntimeService.ensureDirectory(restored.outputDirectory);
          return restored;
        }
      } catch (_error) {
        // 旧版或损坏的 checkpoint 不阻塞任务，下面会创建一次干净的新尝试。
      }
    }
    const root = `${context.filesDir}/${OUTPUT_DIRECTORY_NAME}`;
    WorkflowExecutionRuntimeService.ensureDirectory(root);
    const outputDirectory = `${root}/${envelope.job.jobId}-attempt-${envelope.job.attemptCount}`;
    WorkflowExecutionRuntimeService.ensureDirectory(outputDirectory);
    return {
      outputDirectory,
      algorithm: envelope.task.workflowKind,
      width: 0,
      height: 0,
      detail: LOCAL_RASTER_CHECKPOINT_VERSION
    };
  }

  static assertJobRunning(context: common.Context, jobId: string): void {
    const job = WorkflowJobService.loadJob(context, jobId);
    if (job === undefined || job.status !== 'running') {
      throw new WorkflowExecutionError(
        job === undefined ? 'JOB_STATE_MISSING' : 'JOB_STOP_REQUESTED',
        job === undefined ? '处理作业状态文件不存在' : '处理作业正在停止',
        job !== undefined
      );
    }
  }

  static async report(context: common.Context, envelope: WorkflowExecutionEnvelope,
    phase: string, completedUnits: number, totalUnits: number, message: string,
    completedAssetIds: string[], temporaryOutputUris: string[], state: EngineCheckpointState): Promise<WorkflowJob> {
    await WorkflowExecutionRuntimeService.cooperate(context, envelope.job.jobId, state.outputDirectory);
    const current = WorkflowJobService.loadJob(context, envelope.job.jobId);
    if (current === undefined) {
      throw new WorkflowExecutionError('JOB_STATE_MISSING', '处理作业状态文件不存在', false);
    }
    const currentStageIndex = WorkflowExecutionRuntimeService.stageIndex(envelope, current.checkpoint.phase);
    const requestedStageIndex = WorkflowExecutionRuntimeService.stageIndex(envelope, phase);
    if (requestedStageIndex < 0) {
      throw new WorkflowExecutionError('CONTRACT_STAGE_INVALID', `工作流合同不包含阶段 ${phase}`, false);
    }
    if (currentStageIndex > requestedStageIndex) {
      return current;
    }
    if (current.checkpoint.phase === phase && completedUnits < current.checkpoint.completedUnits) {
      // 恢复时会重新计算内存缓冲区；追上持久化进度前不能把进度条写回更小的值。
      return current;
    }
    const visibleMessage = state.continuousBackgroundAvailable === false
      ? `此设备不支持退到后台继续，处理期间请保持 Lumen 在前台。${message}`
      : message;
    return WorkflowJobService.reportProgress(context, envelope.job.jobId, {
      phase,
      completedUnits,
      totalUnits,
      message: visibleMessage,
      completedAssetIds: WorkflowExecutionRuntimeService.unionStrings(
        current.checkpoint.completedAssetIds, completedAssetIds
      ),
      temporaryOutputUris: WorkflowExecutionRuntimeService.unionStrings(
        current.checkpoint.temporaryOutputUris, temporaryOutputUris
      ),
      engineStateJson: JSON.stringify(state)
    });
  }

  static async cooperate(context: common.Context, jobId: string, outputDirectory: string): Promise<void> {
    await WorkflowExecutionRuntimeService.yieldToEventLoop();
    const job = WorkflowJobService.loadJob(context, jobId);
    if (job === undefined) {
      throw new WorkflowExecutionError('JOB_STATE_MISSING', '处理作业状态文件不存在', false);
    }
    if (job.status === 'cancel-requested') {
      WorkflowExecutionRuntimeService.cleanupDirectory(context, jobId, outputDirectory);
      throw new WorkflowStopSignal(WorkflowJobService.acknowledgeCancelled(context, jobId));
    }
    if (job.status === 'pause-requested') {
      throw new WorkflowStopSignal(WorkflowJobService.acknowledgePaused(context, jobId));
    }
    if (job.status !== 'running') {
      throw new WorkflowExecutionError('JOB_NOT_RUNNING', '处理作业已不在运行状态', false);
    }
  }

  static scratchPath(state: EngineCheckpointState, label: string, extension: string): string {
    return `${state.outputDirectory}/.${label}-${util.generateRandomUUID()}.${extension}`;
  }

  static readRawRows(store: WorkflowRawRasterStore, startRow: number, rowCount: number): Uint8Array {
    if (startRow < 0 || rowCount <= 0 || startRow + rowCount > store.height) {
      throw new WorkflowExecutionError('SCRATCH_READ_FAILED', '请求的原始条带超出边界', false);
    }
    return WorkflowExecutionRuntimeService.readExactBytes(
      store.path, startRow * store.width * 4, rowCount * store.width * 4
    );
  }

  static readExactBytes(path: string, position: number, length: number): Uint8Array {
    let source: fileIo.File | undefined = undefined;
    try {
      source = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      fileIo.lseek(source.fd, position, fileIo.WhenceType.SEEK_SET);
      const output = new Uint8Array(length);
      let completed = 0;
      while (completed < length) {
        const buffer = new ArrayBuffer(length - completed);
        // lseek 已设置文件位置；省略 offset，避免平台将显式 0 当作文件起点覆盖 seek。
        const read = fileIo.readSync(source.fd, buffer, { length: buffer.byteLength });
        if (read <= 0) {
          throw new WorkflowExecutionError('SCRATCH_READ_FAILED', '原始条带文件提前结束', true);
        }
        output.set(new Uint8Array(buffer, 0, read), completed);
        completed += read;
      }
      return output;
    } catch (error) {
      if ((error as WorkflowExecutionError).code !== undefined) {
        throw error as WorkflowExecutionError;
      }
      throw new WorkflowExecutionError(
        'SCRATCH_READ_FAILED', `无法读取原始条带：${(error as Error).message}`, true
      );
    } finally {
      if (source !== undefined) {
        try {
          fileIo.closeSync(source);
        } catch (_error) {
        }
      }
    }
  }

  static writeAllBytes(fd: number, bytes: Uint8Array): void {
    let completed = 0;
    while (completed < bytes.length) {
      const remaining = bytes.subarray(completed);
      const buffer = remaining.byteOffset === 0 && remaining.byteLength === remaining.buffer.byteLength
        ? remaining.buffer
        : remaining.buffer.slice(remaining.byteOffset, remaining.byteOffset + remaining.byteLength);
      const written = fileIo.writeSync(fd, buffer);
      if (written <= 0) {
        throw new WorkflowExecutionError('SCRATCH_WRITE_FAILED', '原始条带写入中断', true);
      }
      completed += written;
    }
  }

  static assertRawSize(path: string, width: number, height: number, bytesPerPixel: number): void {
    const expected = width * height * bytesPerPixel;
    if (!fileIo.accessSync(path) || fileIo.statSync(path).size !== expected) {
      throw new WorkflowExecutionError('SCRATCH_WRITE_FAILED', '原始条带输出长度不完整', true);
    }
  }

  static removeScratchFiles(paths: string[]): void {
    for (let index = 0; index < paths.length; index += 1) {
      try {
        if (fileIo.accessSync(paths[index])) {
          fileIo.unlinkSync(paths[index]);
        }
      } catch (_error) {
      }
    }
  }

  /** 写清单采用“临时文件 + fsync + 原子替换”，避免崩溃后留下半个 JSON。 */
  static atomicWriteText(path: string, content: string): void {
    const temporaryPath = `${path}.tmp-${util.generateRandomUUID()}`;
    let target: fileIo.File | undefined = undefined;
    try {
      target = fileIo.openSync(
        temporaryPath,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      const encoded = new util.TextEncoder('utf-8').encodeInto(content);
      const written = fileIo.writeSync(target.fd, encoded.buffer);
      if (written !== encoded.byteLength) {
        throw new Error(`只写入 ${written} / ${encoded.byteLength} 字节`);
      }
      fileIo.fsyncSync(target.fd);
      fileIo.closeSync(target);
      target = undefined;
      fileIo.moveFileSync(temporaryPath, path, 0);
      if (!fileIo.accessSync(path) || fileIo.statSync(path).size <= 0) {
        throw new Error('清单写入后为空');
      }
    } catch (error) {
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
        } catch (_closeError) {
        }
      }
      if (fileIo.accessSync(temporaryPath)) {
        try {
          fileIo.unlinkSync(temporaryPath);
        } catch (_cleanupError) {
        }
      }
      throw new WorkflowExecutionError(
        'MANIFEST_WRITE_FAILED', `无法写入序列清单：${(error as Error).message}`, true
      );
    }
  }

  /** 只接受该 job 的平铺 attempt 目录；checkpoint 属于持久化输入，不能仅用前缀信任。 */
  static isOwnedAttemptDirectory(context: common.Context, jobId: string, path: string): boolean {
    if (typeof path !== 'string' || !/^[a-zA-Z0-9_-]+$/.test(jobId)) return false;
    const prefix = `${context.filesDir}/${OUTPUT_DIRECTORY_NAME}/${jobId}-attempt-`;
    if (!path.startsWith(prefix)) return false;
    const attempt = path.substring(prefix.length);
    return /^[1-9][0-9]*$/.test(attempt) && Number.isSafeInteger(Number(attempt));
  }

  static cleanupDirectory(context: common.Context, jobId: string, path: string): void {
    if (!WorkflowExecutionRuntimeService.isOwnedAttemptDirectory(context, jobId, path) || !fileIo.accessSync(path)) {
      return;
    }
    try {
      const names = fileIo.listFileSync(path);
      for (let index = 0; index < names.length; index += 1) {
        const child = `${path}/${names[index]}`;
        if (fileIo.accessSync(child)) {
          try {
            fileIo.unlinkSync(child);
          } catch (_error) {
          }
        }
      }
      fileIo.rmdirSync(path);
    } catch (_error) {
    }
  }

  private static ensureDirectory(path: string): void {
    if (!fileIo.accessSync(path)) {
      fileIo.mkdirSync(path);
    }
  }

  private static stageIndex(envelope: WorkflowExecutionEnvelope, phase: string): number {
    for (let index = 0; index < envelope.contract.stages.length; index += 1) {
      if (envelope.contract.stages[index].stageId === phase) {
        return index;
      }
    }
    return phase === 'ready' ? -1 : -2;
  }

  private static unionStrings(left: string[], right: string[]): string[] {
    const result: string[] = [];
    for (let index = 0; index < left.length; index += 1) {
      if (result.indexOf(left[index]) < 0) {
        result.push(left[index]);
      }
    }
    for (let index = 0; index < right.length; index += 1) {
      if (result.indexOf(right[index]) < 0) {
        result.push(right[index]);
      }
    }
    return result;
  }

  private static yieldToEventLoop(): Promise<void> {
    return new Promise<void>((resolve: () => void): void => {
      setTimeout(resolve, 0);
    });
  }
}
