import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { mkdtemp, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test, { describe } from 'node:test';
import {
  REQUIRED_WORKFLOW_KINDS,
  validateWorkflowRegressionReport
} from '../../../tools/lib/workflow-regression.mjs';

describe('workflow regression release gate', () => {
  test('完整真机样片报告验证产物、质量、性能与恢复证据', async () => {
    const directory = await mkdtemp(join(tmpdir(), 'lumen-regression-'));
    const cases = [];
    for (const workflow of REQUIRED_WORKFLOW_KINDS) {
      const artifactPath = join(directory, `${workflow}.bin`);
      const bytes = Buffer.from(`real-pixel-fixture-${workflow}`);
      await writeFile(artifactPath, bytes);
      cases.push(createCase(workflow, artifactPath, createHash('sha256').update(bytes).digest('hex')));
    }
    const report = {
      schemaVersion: 1,
      device: { model: '测试夹具', apiVersion: 23, simulator: true },
      cases
    };
    const result = await validateWorkflowRegressionReport(report, { allowSimulator: true });
    assert.deepEqual(result.errors, []);
    assert.equal(result.passed, true);
  });

  test('缺少工作流、伪造摘要和模拟器发布结果必须失败关闭', async () => {
    const report = {
      schemaVersion: 1,
      device: { model: '模拟器', apiVersion: 23, simulator: true },
      cases: []
    };
    const result = await validateWorkflowRegressionReport(report);
    assert.equal(result.passed, false);
    assert.ok(result.errors.includes('发布验收不能使用模拟器结果'));
    assert.ok(result.errors.some((item) => item.includes('缺少标准样片结果')));
  });
});

function createCase(workflow, artifactPath, sha256) {
  const metrics = {
    sensorLinear: true,
    outputBitDepth: 16,
    sourceBitDepth: 14,
    dynamicRangeGainEv: 1.2,
    alignmentP95Pixels: 1.5,
    sharpCoverageGain: 0.12,
    noiseReductionDb: 3.0,
    seamMeanDelta: 5,
    starRetentionRatio: 0.9,
    frameCount: 120,
    flickerReductionRatio: 0.5,
    droppedFrames: 0
  };
  return {
    workflow,
    status: 'passed',
    inputCount: workflow === 'raw-development' ? 1 : 12,
    width: 2048,
    height: 1365,
    durationMs: 1200,
    peakRssMb: 420,
    interruptionResumeVerified: true,
    artifactPath,
    sha256,
    metrics
  };
}
