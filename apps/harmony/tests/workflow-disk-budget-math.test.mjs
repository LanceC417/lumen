import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import {
  estimateWorkflowDiskBudget,
  evaluateWorkflowDiskBudget,
  formatWorkflowDiskBytes,
  workflowPngDiskUpperBound
} from '../entry/src/main/ets/services/workflow/WorkflowDiskBudgetMath.ts';

const MIB = 1024 * 1024;
function request(workflowKind, frameCount = 3, width = 320, height = 240, overrides = {}) {
  return {
    workflowKind, referenceAssetId: 'frame-0',
    frames: Array.from({ length: frameCount }, (_, index) => ({ assetId: `frame-${index}`, width, height })),
    ...overrides
  };
}

describe('workflow pre-decode disk budget math', () => {
  test('六类320×240夹具按真实像素估算，不被24MP/120MP最坏值误挡', () => {
    for (const workflow of ['hdr', 'focus-stack', 'stack', 'panorama', 'milky-way-star-reduction', 'timelapse']) {
      const budget = estimateWorkflowDiskBudget(request(workflow));
      assert.ok(budget.requiredAdditionalBytes > 16 * MIB);
      assert.ok(budget.requiredAdditionalBytes < 64 * MIB, `${workflow}小图预算不应超过64MB`);
      assert.equal(evaluateWorkflowDiskBudget(budget.requiredAdditionalBytes, 64 * MIB).sufficient, true);
      assert.equal(budget.requiredAdditionalBytes,
        budget.scratchBytes + budget.outputBytes + budget.temporaryBytes + budget.safetyBytes);
    }
  });

  test('500张24MP堆栈覆盖48GB来源RGBA，不猜测PNG压缩收益', () => {
    const budget = estimateWorkflowDiskBudget(request('stack', 500, 6000, 4000));
    assert.ok(budget.scratchBytes >= 500 * 6000 * 4000 * 4);
    assert.ok(budget.requiredAdditionalBytes > 48_000_000_000);
    assert.equal(evaluateWorkflowDiskBudget(budget.requiredAdditionalBytes, 32 * 1024 * MIB).sufficient, false);
    assert.ok(workflowPngDiskUpperBound(24_000_000, 4000) > 24_000_000 * 4);
  });

  test('32F HDR、银河双坐标和全景裁切副本显式计入预算', () => {
    const natural = estimateWorkflowDiskBudget(request('hdr', 3, 6000, 4000, { hdrMergeMode: 'natural-fusion' }));
    const radiance = estimateWorkflowDiskBudget(request('hdr', 3, 6000, 4000, { hdrMergeMode: 'radiance-32f' }));
    assert.equal(radiance.scratchBytes - natural.scratchBytes, 24_000_000 * 12);
    assert.equal(radiance.outputBytes - natural.outputBytes, 24_000_000 * 12);
    const galaxy = estimateWorkflowDiskBudget(request('milky-way-star-reduction', 10, 6000, 4000));
    assert.ok(galaxy.scratchBytes >= 2 * 10 * 24_000_000 * 4);
    const panorama = estimateWorkflowDiskBudget(request('panorama', 10, 6000, 4000));
    assert.equal(panorama.outputPixels, 120_000_000);
    assert.ok(panorama.scratchBytes >= panorama.outputPixels * 16);
  });

  test('延时按全部帧PNG和MP4估算，已校验完成帧可抵扣新增空间', () => {
    const initial = request('timelapse', 500, 320, 240, { timelapseOutputFormat: 'mp4', timelapseFramesPerSecond: 25 });
    const fresh = estimateWorkflowDiskBudget(initial);
    const resumed = estimateWorkflowDiskBudget({ ...initial, reusableTimelapseFrames: 499 });
    assert.equal(fresh.outputBytes - resumed.outputBytes, workflowPngDiskUpperBound(320 * 240, 320) * 499);
    assert.ok(fresh.outputBytes > 500 * 320 * 240 * 4);
    assert.ok(resumed.temporaryBytes > workflowPngDiskUpperBound(320 * 240, 320));
    assert.ok(resumed.requiredAdditionalBytes < fresh.requiredAdditionalBytes);
  });

  test('临界可用值精确通过，缺少1字节及其他任务预留得到明确缺口', () => {
    assert.deepEqual(evaluateWorkflowDiskBudget(100, 100), { availableBytes: 100, shortageBytes: 0, sufficient: true });
    assert.deepEqual(evaluateWorkflowDiskBudget(100, 99), { availableBytes: 99, shortageBytes: 1, sufficient: false });
    assert.deepEqual(evaluateWorkflowDiskBudget(100, 120, 50), { availableBytes: 70, shortageBytes: 30, sufficient: false });
    assert.equal(formatWorkflowDiskBytes(1), '1 MB');
    assert.equal(formatWorkflowDiskBytes(1024 * MIB), '1.0 GB');
  });

  test('无尺寸、缺参考帧和数值溢出失败关闭，不生成假小图预算', () => {
    assert.throws(() => estimateWorkflowDiskBudget(request('stack', 2, 0, 240)), /validated/);
    assert.throws(() => estimateWorkflowDiskBudget(request('stack', 0)), /source frames/);
    assert.throws(() => estimateWorkflowDiskBudget(request('stack', 2, 320, 240, { referenceAssetId: 'missing' })), /reference/);
    assert.throws(() => estimateWorkflowDiskBudget(request('stack', 2, Number.MAX_SAFE_INTEGER, 240)), /numeric range/);
    assert.throws(() => evaluateWorkflowDiskBudget(100, NaN), /numeric range/);
    assert.throws(() => workflowPngDiskUpperBound(100, -1), /dimensions/);
  });
});
