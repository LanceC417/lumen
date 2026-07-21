import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { mkdtemp, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test, { describe } from 'node:test';
import {
  buildWorkflowRegressionReport,
  createWorkflowRegressionDraft,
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
      capturedAt: '2026-07-21T08:00:00.000Z',
      device: {
        model: '测试夹具',
        systemVersion: 'HarmonyOS 6.1.0',
        apiVersion: 23,
        appVersion: '0.1.3 (4)',
        simulator: true
      },
      cases
    };
    const result = await validateWorkflowRegressionReport(report, { allowSimulator: true });
    assert.deepEqual(result.errors, []);
    assert.equal(result.passed, true);
  });

  test('缺少工作流、伪造摘要和模拟器发布结果必须失败关闭', async () => {
    const report = {
      schemaVersion: 1,
      capturedAt: '2026-07-21T08:00:00.000Z',
      device: {
        model: '模拟器',
        systemVersion: 'HarmonyOS 6.1.0',
        apiVersion: 23,
        appVersion: '0.1.3 (4)',
        simulator: true
      },
      cases: []
    };
    const result = await validateWorkflowRegressionReport(report);
    assert.equal(result.passed, false);
    assert.ok(result.errors.includes('发布验收不能使用模拟器结果'));
    assert.ok(result.errors.some((item) => item.includes('缺少标准样片结果')));
  });

  test('报告生成器提供完整草稿并重新计算产物摘要与字节数', async () => {
    const directory = await mkdtemp(join(tmpdir(), 'lumen-regression-builder-'));
    const draft = createWorkflowRegressionDraft();
    draft.capturedAt = '2026-07-21T08:00:00.000Z';
    draft.device = {
      model: 'MatePad Pro 12.2',
      systemVersion: 'HarmonyOS 6.1.0',
      apiVersion: 23,
      appVersion: '0.1.3 (4)',
      simulator: false
    };
    for (const item of draft.cases) {
      const artifactName = `${item.workflow}.bin`;
      const bytes = Buffer.from(`generated-evidence-${item.workflow}`);
      await writeFile(join(directory, artifactName), bytes);
      Object.assign(item, createCase(item.workflow, artifactName, '不能信任的手填摘要'));
    }

    const report = await buildWorkflowRegressionReport(draft, directory);
    assert.equal(report.cases.length, REQUIRED_WORKFLOW_KINDS.length);
    assert.equal(report.cases[0].artifactByteLength > 0, true);
    assert.match(report.cases[0].sha256, /^[0-9a-f]{64}$/);
    assert.notEqual(report.cases[0].sha256, '不能信任的手填摘要');
    const result = await validateWorkflowRegressionReport(report);
    assert.deepEqual(result.errors, []);
    assert.equal(result.passed, true);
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
    artifactByteLength: Buffer.byteLength(`real-pixel-fixture-${workflow}`),
    sha256,
    metrics
  };
}
