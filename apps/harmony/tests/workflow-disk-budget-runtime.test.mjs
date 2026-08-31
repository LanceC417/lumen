import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import { describe, test } from 'node:test';
import {
  estimateWorkflowDiskBudget, evaluateWorkflowDiskBudget, formatWorkflowDiskBytes
} from '../entry/src/main/ets/services/workflow/WorkflowDiskBudgetMath.ts';

const source = readFileSync(new URL('../entry/src/main/ets/services/workflow/WorkflowExecutionRuntimeService.ets', import.meta.url), 'utf8');
const methods = source.slice(source.indexOf('  private static diskReservations:'), source.indexOf('  static restoreOrCreateState('));
const runtime = stripTypeScriptTypes(`class WorkflowExecutionRuntimeService {\n${methods}\n}\nWorkflowExecutionRuntimeService;`);
const MIB = 1024 * 1024;

function fixture(freeBytes) {
  class WorkflowExecutionError extends Error {
    constructor(code, message, recoverable) { super(message); this.code = code; this.recoverable = recoverable; }
  }
  let statFails = false;
  const subject = runInNewContext(runtime, {
    WorkflowExecutionError, estimateWorkflowDiskBudget, evaluateWorkflowDiskBudget, formatWorkflowDiskBytes,
    statfs: { getFreeSizeSync() { if (statFails) throw new Error('injected statfs failure'); return freeBytes; } },
    fileIo: { accessSync() { return false; }, unlinkSync() { assert.fail('磁盘预检不能删除任何文件'); } }
  });
  const envelope = {
    job: { jobId: 'a' }, contract: { displayName: '曝光融合 HDR' },
    task: { workflowKind: 'hdr', referenceAssetId: '0', parameters: { hdrMergeMode: 'natural-fusion' } },
    assetSet: { assets: [0, 1, 2].map((id) => ({ assetId: String(id), pixelWidth: 320, pixelHeight: 240 })) }
  };
  return { subject, envelope, state: { width: 0, height: 0 }, failStat() { statFails = true; } };
}

describe('workflow disk budget runtime preflight', () => {
  test('真实预检空间不足时返回还差多少及减帧/释放建议，不删除输入', () => {
    const { subject, envelope, state } = fixture(MIB);
    assert.throws(() => subject.preflightDiskBudget({ filesDir: '/sandbox' }, envelope, state), (error) => {
      assert.equal(error.code, 'WORKFLOW_DISK_SPACE_LOW');
      assert.equal(error.recoverable, true);
      assert.match(error.message, /预计额外需要.*当前可用.*还差.*减少参与帧数或释放空间/);
      assert.match(error.message, /原素材未改动/);
      return true;
    });
  });

  test('并发任务尊重预留额度，完成释放后可以启动下一项', () => {
    const { subject, envelope, state } = fixture(32 * MIB);
    subject.preflightDiskBudget({ filesDir: '/sandbox' }, envelope, state);
    const second = { ...envelope, job: { jobId: 'b' } };
    assert.throws(() => subject.preflightDiskBudget({ filesDir: '/sandbox' }, second, state), /预留其他运行任务/);
    subject.releaseDiskBudget('a');
    assert.doesNotThrow(() => subject.preflightDiskBudget({ filesDir: '/sandbox' }, second, state));
    subject.releaseDiskBudget('b');
  });

  test('statfs失败不会当成无限空间', () => {
    const state = fixture(32 * MIB);
    state.failStat();
    assert.throws(() => state.subject.preflightDiskBudget({ filesDir: '/sandbox' }, state.envelope, state.state),
      (error) => error.code === 'WORKFLOW_STORAGE_STATUS_UNAVAILABLE' && error.recoverable);
  });

  test('预检接在算法分派前且finally释放，失败保留旧恢复帧', () => {
    const coordinator = readFileSync(new URL('../entry/src/main/ets/services/workflow/WorkflowExecutionService.ets', import.meta.url), 'utf8');
    assert.ok(coordinator.indexOf('preflightDiskBudget(context') < coordinator.indexOf('await WorkflowExecutionService.dispatch('));
    assert.match(coordinator, /finally\s*\{\s*WorkflowExecutionRuntimeService\.releaseDiskBudget/);
    assert.match(coordinator, /executionError\.code !== 'WORKFLOW_DISK_SPACE_LOW'/);
    assert.match(coordinator, /executionError\.code !== 'WORKFLOW_STORAGE_STATUS_UNAVAILABLE'/);
  });
});
