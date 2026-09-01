import { taskpool } from '@kit.ArkTS';
import { blendRgbaMultiBand, estimateMultiBandBlendPeakBytes, MultiBandBlendOptions } from './MultiBandBlendMath';
import {
  AlignmentEstimate,
  AlignmentLumaImage,
  estimateSubpixelSimilarity
} from './MultiScaleAlignmentMath';
import {
  decodeWorkflowAlignmentResult,
  encodeWorkflowAlignmentResult,
  fuseWorkflowStackStripe,
  isWorkflowTaskPoolCancellation,
  WorkflowStackStripeOptions
} from './WorkflowTaskPoolMath';

const WORKFLOW_TASKPOOL_CANCELLED_MARKER: string = 'LUMEN_WORKFLOW_TASKPOOL_CANCELLED';

export interface WorkflowTaskPoolCancelToken {
  cancelled: boolean;
  activeTask?: taskpool.Task;
}

export interface WorkflowTaskPoolProgress {
  completedOperations: number;
  totalOperations: number;
  fraction: number;
}

export type WorkflowTaskPoolProgressHandler = (progress: WorkflowTaskPoolProgress) => void;

export class WorkflowTaskPoolError extends Error {
  code: string;
  recoverable: boolean;

  constructor(code: string, message: string, recoverable: boolean = true) {
    super(message);
    this.name = 'WorkflowTaskPoolError';
    this.code = code;
    this.recoverable = recoverable;
  }
}

@Concurrent
function workflowAlignmentWorker(
  referenceBuffer: ArrayBuffer,
  referenceWidth: number,
  referenceHeight: number,
  currentBuffer: ArrayBuffer,
  currentWidth: number,
  currentHeight: number,
  maximumShiftRatio: number,
  maximumRotationRadians: number,
  maximumScaleDelta: number
): string {
  const reference: AlignmentLumaImage = {
    pixels: new Float32Array(referenceBuffer), width: referenceWidth, height: referenceHeight
  };
  const current: AlignmentLumaImage = {
    pixels: new Float32Array(currentBuffer), width: currentWidth, height: currentHeight
  };
  let checkpoints = 0;
  const result = estimateSubpixelSimilarity(
    reference, current, maximumShiftRatio, maximumRotationRadians, maximumScaleDelta,
    {
      checkpoint: (): void => {
        if (taskpool.Task.isCanceled()) {
          throw new Error('LUMEN_WORKFLOW_TASKPOOL_CANCELLED');
        }
        checkpoints += 1;
        if (checkpoints === 1 || checkpoints % 4 === 0) {
          taskpool.Task.sendData(checkpoints, 0);
        }
      }
    }
  );
  if (taskpool.Task.isCanceled()) {
    throw new Error('LUMEN_WORKFLOW_TASKPOOL_CANCELLED');
  }
  taskpool.Task.sendData(checkpoints, checkpoints);
  return encodeWorkflowAlignmentResult(result);
}

@Concurrent
function workflowStackStripeWorker(
  sourceBuffers: ArrayBuffer[],
  width: number,
  height: number,
  optionsJson: string
): ArrayBuffer {
  const samples: Uint8Array[] = [];
  for (let index = 0; index < sourceBuffers.length; index += 1) {
    samples.push(new Uint8Array(sourceBuffers[index]));
  }
  const options = JSON.parse(optionsJson) as WorkflowStackStripeOptions;
  const output = fuseWorkflowStackStripe(samples, width, height, options, {
    checkpoint: (completed: number, total: number): void => {
      if (taskpool.Task.isCanceled()) {
        throw new Error('LUMEN_WORKFLOW_TASKPOOL_CANCELLED');
      }
      taskpool.Task.sendData(completed, total);
    }
  });
  if (taskpool.Task.isCanceled()) {
    throw new Error('LUMEN_WORKFLOW_TASKPOOL_CANCELLED');
  }
  return output.buffer;
}

@Concurrent
function workflowPanoramaBlendWorker(
  previousBuffer: ArrayBuffer,
  incomingBuffer: ArrayBuffer,
  maskBuffer: ArrayBuffer,
  width: number,
  height: number,
  optionsJson: string
): ArrayBuffer {
  const previous = new Uint8Array(previousBuffer);
  const incoming = new Uint8Array(incomingBuffer);
  const mask = new Uint8Array(maskBuffer);
  const options = JSON.parse(optionsJson) as MultiBandBlendOptions;
  const blended = blendRgbaMultiBand(previous, incoming, mask, width, height, options, {
    checkpoint: (): void => {
      if (taskpool.Task.isCanceled()) throw new Error('LUMEN_WORKFLOW_TASKPOOL_CANCELLED');
    }
  });
  // 三个输入的所有权已转到当前线程；透明域恢复必须在这里完成，不能回主线程读 detached 输入。
  for (let pixel = 0; pixel < width * height; pixel += 1) {
    if (pixel % 1024 === 0 && taskpool.Task.isCanceled()) {
      throw new Error('LUMEN_WORKFLOW_TASKPOOL_CANCELLED');
    }
    const offset = pixel * 4;
    const hadPrevious = previous[offset + 3] > 0;
    const hasIncoming = incoming[offset + 3] > 0;
    if (!hadPrevious && hasIncoming) {
      blended[offset] = incoming[offset];
      blended[offset + 1] = incoming[offset + 1];
      blended[offset + 2] = incoming[offset + 2];
      blended[offset + 3] = 255;
    } else if (hadPrevious && !hasIncoming) {
      blended[offset] = previous[offset];
      blended[offset + 1] = previous[offset + 1];
      blended[offset + 2] = previous[offset + 2];
      blended[offset + 3] = 255;
    } else if (hadPrevious && hasIncoming) {
      blended[offset + 3] = 255;
    } else {
      blended[offset] = 0;
      blended[offset + 1] = 0;
      blended[offset + 2] = 0;
      blended[offset + 3] = 0;
    }
  }
  if (taskpool.Task.isCanceled()) throw new Error('LUMEN_WORKFLOW_TASKPOOL_CANCELLED');
  return blended.buffer;
}

/**
 * 长工作流的纯计算 TaskPool 适配层。它不接收 Context、ImageSource、文件句柄或仓储对象，
 * 因而不会把 Ability 生命周期对象带进并发线程，也不宣称应用退到系统后台后仍可持续运行。
 */
export class WorkflowTaskPoolService {
  static createCancelToken(): WorkflowTaskPoolCancelToken {
    return { cancelled: false };
  }

  static cancel(token: WorkflowTaskPoolCancelToken): void {
    token.cancelled = true;
    if (token.activeTask !== undefined) {
      try {
        taskpool.cancel(token.activeTask);
      } catch (_error) {
      }
    }
  }

  static async estimateAlignment(
    reference: AlignmentLumaImage,
    current: AlignmentLumaImage,
    token?: WorkflowTaskPoolCancelToken,
    progressHandler?: WorkflowTaskPoolProgressHandler
  ): Promise<AlignmentEstimate> {
    WorkflowTaskPoolService.assertAlignmentImage(reference, '参考帧');
    WorkflowTaskPoolService.assertAlignmentImage(current, '当前帧');
    if (reference.width !== current.width || reference.height !== current.height) {
      throw new WorkflowTaskPoolError('WORKFLOW_ALIGNMENT_DIMENSIONS_MISMATCH', '配准缩略图尺寸不一致');
    }
    const activeToken = token === undefined ? WorkflowTaskPoolService.createCancelToken() : token;
    WorkflowTaskPoolService.assertAvailable(activeToken);
    const referenceCopy = new Float32Array(reference.pixels.length);
    referenceCopy.set(reference.pixels);
    const currentCopy = new Float32Array(current.pixels.length);
    currentCopy.set(current.pixels);
    const task = new taskpool.Task(
      'lumen-workflow-alignment', workflowAlignmentWorker,
      referenceCopy.buffer, reference.width, reference.height,
      currentCopy.buffer, current.width, current.height,
      0.18, Math.PI * 8 / 180, 0.08
    );
    try {
      task.setTransferList([referenceCopy.buffer, currentCopy.buffer]);
    } catch (error) {
      throw new WorkflowTaskPoolError(
        'WORKFLOW_TASKPOOL_TRANSFER_FAILED', `无法转移配准像素缓冲区：${(error as Error).message}`
      );
    }
    task.onReceiveData((completed: number, total: number): void => {
      WorkflowTaskPoolService.emit(progressHandler, completed, total);
    });
    activeToken.activeTask = task;
    try {
      WorkflowTaskPoolService.assertNotCancelled(activeToken);
      const payload = await taskpool.execute(task, taskpool.Priority.HIGH) as string;
      WorkflowTaskPoolService.assertNotCancelled(activeToken);
      return decodeWorkflowAlignmentResult(payload);
    } catch (error) {
      throw WorkflowTaskPoolService.normalizeError(error as Error, activeToken, '配准计算');
    } finally {
      task.onReceiveData();
      if (activeToken.activeTask === task) {
        activeToken.activeTask = undefined;
      }
    }
  }

  static async fuseStackStripe(
    samples: Uint8Array[],
    width: number,
    height: number,
    options: WorkflowStackStripeOptions,
    token?: WorkflowTaskPoolCancelToken,
    progressHandler?: WorkflowTaskPoolProgressHandler
  ): Promise<Uint8Array> {
    const pixelCount = width * height;
    if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0 ||
      samples.length === 0) {
      throw new WorkflowTaskPoolError('WORKFLOW_STACK_INPUT_INVALID', '堆栈条带尺寸或素材为空', false);
    }
    for (let index = 0; index < samples.length; index += 1) {
      if (samples[index].length !== pixelCount * 4) {
        throw new WorkflowTaskPoolError('WORKFLOW_STACK_INPUT_INVALID', '堆栈条带像素长度不一致', false);
      }
    }
    const activeToken = token === undefined ? WorkflowTaskPoolService.createCancelToken() : token;
    WorkflowTaskPoolService.assertAvailable(activeToken);
    const buffers: ArrayBuffer[] = [];
    for (let index = 0; index < samples.length; index += 1) {
      // 不直接转移调用方 Uint8Array 的底层缓冲区：subarray 可能带 byteOffset，且转移会
      // detach 主线程仍持有的对象。独立紧凑副本同时满足 TaskPool 的显式 ArrayBuffer 合同。
      const compactBuffer = new ArrayBuffer(samples[index].length);
      const compactCopy = new Uint8Array(compactBuffer);
      compactCopy.set(samples[index]);
      buffers.push(compactBuffer);
    }
    const task = new taskpool.Task(
      'lumen-workflow-stack-stripe', workflowStackStripeWorker,
      buffers, width, height, JSON.stringify(options)
    );
    try {
      task.setTransferList(buffers);
    } catch (error) {
      throw new WorkflowTaskPoolError(
        'WORKFLOW_TASKPOOL_TRANSFER_FAILED', `无法转移堆栈条带缓冲区：${(error as Error).message}`
      );
    }
    task.onReceiveData((completed: number, total: number): void => {
      WorkflowTaskPoolService.emit(progressHandler, completed, total);
    });
    activeToken.activeTask = task;
    try {
      WorkflowTaskPoolService.assertNotCancelled(activeToken);
      const payload = await taskpool.execute(task, taskpool.Priority.HIGH) as ArrayBuffer;
      WorkflowTaskPoolService.assertNotCancelled(activeToken);
      if (payload.byteLength !== pixelCount * 4) {
        throw new WorkflowTaskPoolError(
          'WORKFLOW_TASKPOOL_RESULT_INVALID', '堆栈工作线程返回了错误长度的像素缓冲区', false
        );
      }
      return new Uint8Array(payload);
    } catch (error) {
      if ((error as WorkflowTaskPoolError).code !== undefined) {
        throw error as WorkflowTaskPoolError;
      }
      throw WorkflowTaskPoolService.normalizeError(error as Error, activeToken, '堆栈融合');
    } finally {
      task.onReceiveData();
      if (activeToken.activeTask === task) {
        activeToken.activeTask = undefined;
      }
    }
  }

  /**
   * 消费本次条带独占的三个紧凑缓冲区。提交后不论成功或取消，调用者均不得再读取输入。
   * 显式转移而非克隆，维持既有金字塔内存预算；共享视图/别名必须在提交前拒绝。
   */
  static async blendPanoramaStripeOwned(
    previous: Uint8Array,
    incoming: Uint8Array,
    mask: Uint8Array,
    width: number,
    height: number,
    options: MultiBandBlendOptions,
    token?: WorkflowTaskPoolCancelToken
  ): Promise<Uint8Array> {
    const pixelCount = width * height;
    if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0 ||
      !Number.isSafeInteger(pixelCount) || previous.length !== pixelCount * 4 ||
      incoming.length !== pixelCount * 4 || mask.length !== pixelCount ||
      previous.byteOffset !== 0 || incoming.byteOffset !== 0 || mask.byteOffset !== 0 ||
      previous.byteLength !== previous.buffer.byteLength || incoming.byteLength !== incoming.buffer.byteLength ||
      mask.byteLength !== mask.buffer.byteLength || previous.buffer === incoming.buffer ||
      previous.buffer === mask.buffer || incoming.buffer === mask.buffer) {
      throw new WorkflowTaskPoolError('WORKFLOW_PANORAMA_INPUT_INVALID', '全景条带必须使用尺寸一致且独占的紧凑缓冲区', false);
    }
    if (!Number.isInteger(options.levels) || options.levels < 2 || options.levels > 8 ||
      !Number.isSafeInteger(options.maximumPixels) || options.maximumPixels < pixelCount ||
      (options.maximumBytes !== undefined && (!Number.isFinite(options.maximumBytes) ||
        estimateMultiBandBlendPeakBytes(width, height, options.levels) > options.maximumBytes))) {
      throw new WorkflowTaskPoolError('WORKFLOW_PANORAMA_BUDGET_INVALID', '全景多带条带超过像素或内存预算', false);
    }
    const activeToken = token === undefined ? WorkflowTaskPoolService.createCancelToken() : token;
    WorkflowTaskPoolService.assertAvailable(activeToken);
    try {
      const task = new taskpool.Task(
        'lumen-workflow-panorama-blend', workflowPanoramaBlendWorker,
        previous.buffer, incoming.buffer, mask.buffer, width, height, JSON.stringify(options)
      );
      task.setTransferList([previous.buffer, incoming.buffer, mask.buffer]);
      activeToken.activeTask = task;
      const payload = await taskpool.execute(task, taskpool.Priority.HIGH) as ArrayBuffer;
      WorkflowTaskPoolService.assertNotCancelled(activeToken);
      if (!(payload instanceof ArrayBuffer) || payload.byteLength !== pixelCount * 4) {
        throw new WorkflowTaskPoolError(
          'WORKFLOW_TASKPOOL_RESULT_INVALID', '全景工作线程返回了错误长度的像素缓冲区', false
        );
      }
      return new Uint8Array(payload);
    } catch (error) {
      if (error instanceof WorkflowTaskPoolError) throw error;
      throw WorkflowTaskPoolService.normalizeError(error as Error, activeToken, '全景多带融合');
    } finally {
      activeToken.activeTask = undefined;
    }
  }

  private static assertAlignmentImage(source: AlignmentLumaImage, label: string): void {
    if (!Number.isInteger(source.width) || !Number.isInteger(source.height) ||
      source.width < 16 || source.height < 16 || source.pixels.length !== source.width * source.height) {
      throw new WorkflowTaskPoolError('WORKFLOW_ALIGNMENT_INPUT_INVALID', `${label}配准像素尺寸无效`, false);
    }
  }

  private static assertAvailable(token: WorkflowTaskPoolCancelToken): void {
    WorkflowTaskPoolService.assertNotCancelled(token);
    if (token.activeTask !== undefined) {
      throw new WorkflowTaskPoolError(
        'WORKFLOW_TASKPOOL_TOKEN_BUSY', '同一取消令牌不能同时执行多个工作流计算任务', false
      );
    }
  }

  private static assertNotCancelled(token: WorkflowTaskPoolCancelToken): void {
    if (token.cancelled) {
      throw new WorkflowTaskPoolError('WORKFLOW_TASKPOOL_CANCELLED', '工作流计算已取消');
    }
  }

  private static normalizeError(error: Error, token: WorkflowTaskPoolCancelToken,
    operation: string): WorkflowTaskPoolError {
    if (isWorkflowTaskPoolCancellation(token.cancelled, error.message)) {
      return new WorkflowTaskPoolError('WORKFLOW_TASKPOOL_CANCELLED', `${operation}已取消`);
    }
    const message = error.message === '' ? `${operation}工作线程执行失败` : `${operation}工作线程执行失败：${error.message}`;
    return new WorkflowTaskPoolError('WORKFLOW_TASKPOOL_FAILED', message);
  }

  private static emit(handler: WorkflowTaskPoolProgressHandler | undefined,
    completed: number, total: number): void {
    if (handler !== undefined) {
      handler({
        completedOperations: completed,
        totalOperations: total,
        fraction: total <= 0 ? 0 : Math.max(0, Math.min(1, completed / total))
      });
    }
  }
}
