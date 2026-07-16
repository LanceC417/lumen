import assert from 'node:assert/strict';
import {
  resolveRecoveredBatchExportStatus,
  summarizeBatchExportStates
} from '../entry/src/main/ets/services/render/BatchExportStateMath.ts';

assert.deepEqual(
  summarizeBatchExportStates(['succeeded', 'failed', 'cancelled', 'pending', 'running']),
  {
    succeeded: 1,
    failed: 1,
    cancelled: 1,
    incomplete: 2,
    completed: 3
  }
);

// 进程退出时处于 running 的队列必须回到 queued，不能伪装为完成。
assert.equal(resolveRecoveredBatchExportStatus('running', false, false), 'queued');
// 暂停/取消请求在重启后进入稳定终点，等待 UI 继续或由用户显式重试。
assert.equal(resolveRecoveredBatchExportStatus('pause-requested', true, false), 'paused');
assert.equal(resolveRecoveredBatchExportStatus('running', true, false), 'paused');
assert.equal(resolveRecoveredBatchExportStatus('cancel-requested', false, true), 'cancelled');
assert.equal(resolveRecoveredBatchExportStatus('running', false, true), 'cancelled');
// 已完成和已取消是终态，残留控制布尔值不能让它们反复迁移。
assert.equal(resolveRecoveredBatchExportStatus('succeeded', true, true), 'succeeded');
assert.equal(resolveRecoveredBatchExportStatus('cancelled', true, true), 'cancelled');
assert.equal(resolveRecoveredBatchExportStatus('failed', true, false), 'failed');

console.log('Batch export state: PASS');
