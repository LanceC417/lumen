import assert from 'node:assert/strict';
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

const PIXELS = Buffer.from([
  20, 40, 80, 255, 100, 120, 140, 255,
  180, 170, 130, 255, 240, 235, 220, 255
]);

describe('workflow regression release gate', () => {
  test('完整真机样片报告重算产物与像素指标，再验证质量、性能与恢复证据', async () => {
    const { draft, directory } = await createDraftFixture(true);
    const report = await buildWorkflowRegressionReport(draft, directory);
    const result = await validateWorkflowRegressionReport(report, { allowSimulator: true });
    assert.deepEqual(result.errors, []);
    assert.equal(result.passed, true);
    assert.equal(report.cases[0].pixelEvidence[0].measured.exactMatch, true);
    assert.equal(report.cases[0].pixelEvidence[0].measured.deltaE2000Max, 0);
  });

  test('缺少工作流、旧版手填报告和模拟器发布结果必须失败关闭', async () => {
    const report = {
      schemaVersion: 1,
      capturedAt: '2026-07-21T08:00:00.000Z',
      device: {
        model: '模拟器', systemVersion: 'HarmonyOS 6.1.0', apiVersion: 23,
        appVersion: '0.1.3 (4)', simulator: true
      },
      cases: []
    };
    const result = await validateWorkflowRegressionReport(report);
    assert.equal(result.passed, false);
    assert.ok(result.errors.some((item) => item.includes('旧版手填画质报告')));
    assert.ok(result.errors.includes('发布验收不能使用模拟器结果'));
    assert.ok(result.errors.some((item) => item.includes('缺少标准样片结果')));
  });

  test('报告生成器不信任手填摘要、字节数或画质指标', async () => {
    const { draft, directory } = await createDraftFixture(false);
    for (const item of draft.cases) {
      item.sha256 = '不能信任的手填摘要';
      item.artifactByteLength = 1;
      item.pixelEvidence[0].measured = { deltaE2000Median: -999 };
    }
    const report = await buildWorkflowRegressionReport(draft, directory);
    assert.equal(report.cases.length, REQUIRED_WORKFLOW_KINDS.length);
    assert.equal(report.cases[0].artifactByteLength, PIXELS.length);
    assert.match(report.cases[0].sha256, /^[0-9a-f]{64}$/);
    assert.notEqual(report.cases[0].sha256, '不能信任的手填摘要');
    assert.equal(report.cases[0].pixelEvidence[0].measured.deltaE2000Median, 0);
    const result = await validateWorkflowRegressionReport(report);
    assert.deepEqual(result.errors, []);
  });

  test('替换图像或篡改自动指标后报告失效', async () => {
    const { draft, directory } = await createDraftFixture(false);
    const report = await buildWorkflowRegressionReport(draft, directory);
    report.cases[0].pixelEvidence[0].measured.deltaE2000Median = 0.1;
    let result = await validateWorkflowRegressionReport(report);
    assert.ok(result.errors.some((item) => item.includes('不是由当前像素自动计算')));
    report.cases[0].pixelEvidence[0].measured.deltaE2000Median = 0;
    await writeFile(report.cases[1].pixelEvidence[0].candidatePath, Buffer.alloc(PIXELS.length, 255));
    result = await validateWorkflowRegressionReport(report);
    assert.ok(result.errors.some((item) => item.includes('SHA-256 不匹配')));
  });
});

async function createDraftFixture(simulator) {
  const directory = await mkdtemp(join(tmpdir(), 'lumen-regression-'));
  const draft = createWorkflowRegressionDraft();
  draft.capturedAt = '2026-07-21T08:00:00.000Z';
  draft.device = {
    model: simulator ? '测试夹具' : 'MatePad Pro 12.2',
    systemVersion: 'HarmonyOS 6.1.0', apiVersion: 23,
    appVersion: '0.1.3 (4)', simulator
  };
  for (const item of draft.cases) {
    const referenceName = `${item.workflow}-reference.rgba`;
    const candidateName = `${item.workflow}-candidate.rgba`;
    await writeFile(join(directory, referenceName), PIXELS);
    await writeFile(join(directory, candidateName), PIXELS);
    Object.assign(item, createCase(item.workflow, candidateName, referenceName));
  }
  return { draft, directory };
}

function createCase(workflow, artifactPath, referencePath) {
  const metrics = {
    sensorLinear: true, outputBitDepth: 16, sourceBitDepth: 14,
    dynamicRangeGainEv: 1.2, alignmentP95Pixels: 1.5, sharpCoverageGain: 0.12,
    noiseReductionDb: 3.0, seamMeanDelta: 5, starRetentionRatio: 0.9,
    frameCount: 120, flickerReductionRatio: 0.5, droppedFrames: 0
  };
  return {
    workflow, status: 'passed', inputCount: workflow === 'raw-development' ? 1 : 12,
    width: 2, height: 2, durationMs: 1200, peakRssMb: 420,
    interruptionResumeVerified: true, artifactPath, metrics,
    pixelEvidence: [{
      name: '预览与导出一致性', relation: 'preview-export', format: 'rgba8',
      colorSpace: 'sRGB', transfer: 'sRGB', width: 2, height: 2,
      referencePath, candidatePath: artifactPath
    }]
  };
}
