export type BatchExportMathQueueStatus =
  'queued' |
  'running' |
  'pause-requested' |
  'paused' |
  'cancel-requested' |
  'cancelled' |
  'failed' |
  'succeeded';

export interface BatchExportStateCounts {
  succeeded: number;
  failed: number;
  cancelled: number;
  incomplete: number;
  completed: number;
}

/** 纯状态统计，供 ArkTS 队列和 Node 单元测试共同使用。 */
export function summarizeBatchExportStates(states: string[]): BatchExportStateCounts {
  let succeeded = 0;
  let failed = 0;
  let cancelled = 0;
  let incomplete = 0;
  for (let index = 0; index < states.length; index += 1) {
    if (states[index] === 'succeeded') {
      succeeded += 1;
    } else if (states[index] === 'failed') {
      failed += 1;
    } else if (states[index] === 'cancelled') {
      cancelled += 1;
    } else {
      incomplete += 1;
    }
  }
  const result: BatchExportStateCounts = {
    succeeded,
    failed,
    cancelled,
    incomplete,
    completed: succeeded + failed + cancelled
  };
  return result;
}

/**
 * 进程重启后没有活跃执行器：running 回到 queued，暂停请求停在 paused，取消请求成为 cancelled。
 * 已经进入终态的队列不会因为残留控制布尔值反复迁移。
 */
export function resolveRecoveredBatchExportStatus(
  status: BatchExportMathQueueStatus,
  pauseRequested: boolean,
  cancelRequested: boolean
): BatchExportMathQueueStatus {
  if (status === 'cancel-requested' ||
    (cancelRequested && status !== 'cancelled' && status !== 'succeeded')) {
    return 'cancelled';
  }
  if (status === 'pause-requested' || (pauseRequested && (status === 'queued' || status === 'running'))) {
    return 'paused';
  }
  if (status === 'running') {
    return 'queued';
  }
  return status;
}

/**
 * 进度继续逐帧发给 UI，但队列文件只按固定间隔或阶段完成点落盘。
 * 这把取消/暂停的最坏响应时间限制在 intervalMs 内，同时避免每个像素阶段都
 * 读取并重写包含全部 sessionSnapshot 的大 JSON。
 */
export function shouldCheckpointBatchProgress(
  lastCheckpointAt: number,
  now: number,
  completed: number,
  total: number,
  intervalMs: number = 250
): boolean {
  if (!Number.isFinite(lastCheckpointAt) || !Number.isFinite(now) || !Number.isFinite(intervalMs)) {
    return true;
  }
  if (total > 0 && completed >= total) {
    return true;
  }
  return now - lastCheckpointAt >= Math.max(50, intervalMs);
}
