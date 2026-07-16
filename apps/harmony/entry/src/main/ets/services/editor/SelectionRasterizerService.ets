import { common } from '@kit.AbilityKit';
import { taskpool } from '@kit.ArkTS';
import { LayerMaskDescriptor } from '../../models/LayerMaskContracts';
import { SelectionDescriptor, SelectionError } from '../../models/SelectionContracts';
import { RasterMaskService } from './RasterMaskService';
import {
  rasterizeSelectionCoverage,
  RasterSelectionDescriptor,
  validateSelectionDescriptor
} from './SelectionRasterMath';

const SELECTION_CANCELLED_MARKER: string = 'LUMEN_SELECTION_RASTER_CANCELLED';

export interface SelectionRasterProgress {
  completedOperations: number;
  totalOperations: number;
  fraction: number;
}

export type SelectionRasterProgressHandler = (progress: SelectionRasterProgress) => void;

export interface SelectionRasterCancelToken {
  cancelled: boolean;
  activeTask?: taskpool.Task;
}

@Concurrent
function selectionRasterWorker(descriptorJson: string): ArrayBuffer {
  const cancelledMarker = 'LUMEN_SELECTION_RASTER_CANCELLED';
  const descriptor = JSON.parse(descriptorJson) as RasterSelectionDescriptor;
  const coverage = rasterizeSelectionCoverage(
    descriptor,
    (completed: number, total: number): void => {
      if (taskpool.Task.isCanceled()) {
        throw new Error(cancelledMarker);
      }
      taskpool.Task.sendData(completed, total);
    },
    (): void => {
      if (taskpool.Task.isCanceled()) {
        throw new Error(cancelledMarker);
      }
    }
  );
  if (taskpool.Task.isCanceled()) {
    throw new Error(cancelledMarker);
  }
  return coverage.buffer;
}

/** 在 TaskPool 中栅格化选区，并可将结果复用 RasterMaskService 持久化为真实蒙版 PNG。 */
export class SelectionRasterizerService {
  static createCancelToken(): SelectionRasterCancelToken {
    return { cancelled: false };
  }

  static cancel(token: SelectionRasterCancelToken): void {
    token.cancelled = true;
    if (token.activeTask !== undefined) {
      try {
        taskpool.cancel(token.activeTask);
      } catch (_error) {
      }
    }
  }

  static async rasterizeCoverage(
    descriptor: SelectionDescriptor,
    token?: SelectionRasterCancelToken,
    progressHandler?: SelectionRasterProgressHandler
  ): Promise<Uint8Array> {
    try {
      validateSelectionDescriptor(descriptor);
    } catch (error) {
      throw new SelectionError('INVALID_GEOMETRY', (error as Error).message);
    }
    const activeToken = token === undefined ? SelectionRasterizerService.createCancelToken() : token;
    if (activeToken.cancelled) {
      throw new SelectionError('CANCELLED', '选区栅格化已取消');
    }
    if (activeToken.activeTask !== undefined) {
      throw new SelectionError('RASTERIZE_FAILED', '同一取消令牌不能同时执行多个选区任务');
    }
    const task = new taskpool.Task('lumen-selection-raster', selectionRasterWorker, JSON.stringify(descriptor));
    task.onReceiveData((completed: number, total: number): void => {
      if (progressHandler !== undefined) {
        progressHandler({
          completedOperations: completed,
          totalOperations: total,
          fraction: total <= 0 ? 0 : Math.max(0, Math.min(1, completed / total))
        });
      }
    });
    activeToken.activeTask = task;
    try {
      const buffer = await taskpool.execute(task, taskpool.Priority.HIGH) as ArrayBuffer;
      if (activeToken.cancelled) {
        throw new SelectionError('CANCELLED', '选区栅格化已取消');
      }
      if (buffer.byteLength !== descriptor.width * descriptor.height) {
        throw new SelectionError('RASTERIZE_FAILED', '选区栅格任务返回了错误长度的覆盖率');
      }
      return new Uint8Array(buffer);
    } catch (error) {
      if ((error as SelectionError).code !== undefined) {
        throw error as SelectionError;
      }
      const message = (error as Error).message;
      if (activeToken.cancelled || message.indexOf(SELECTION_CANCELLED_MARKER) >= 0 ||
        message.toLowerCase().indexOf('cancel') >= 0) {
        throw new SelectionError('CANCELLED', '选区栅格化已取消');
      }
      throw new SelectionError(
        message.indexOf('work limit') >= 0 ? 'WORK_LIMIT_EXCEEDED' : 'RASTERIZE_FAILED',
        message === '' ? '无法栅格化活动选区' : `无法栅格化活动选区：${message}`
      );
    } finally {
      task.onReceiveData();
      if (activeToken.activeTask === task) {
        activeToken.activeTask = undefined;
      }
    }
  }

  static async rasterizeMask(
    context: common.Context,
    descriptor: SelectionDescriptor,
    token?: SelectionRasterCancelToken,
    progressHandler?: SelectionRasterProgressHandler
  ): Promise<LayerMaskDescriptor> {
    const coverage = await SelectionRasterizerService.rasterizeCoverage(descriptor, token, progressHandler);
    return RasterMaskService.createFromCoverage(
      context,
      { width: descriptor.width, height: descriptor.height },
      coverage,
      'selection'
    );
  }
}
