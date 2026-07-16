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
