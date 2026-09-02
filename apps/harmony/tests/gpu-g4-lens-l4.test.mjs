import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import { evaluateGpuG4Evidence, resolveGpuExportDecision } from '../entry/src/main/ets/services/render/GpuG4EvaluationMath.ts';
import { evaluateLensL4Evidence } from '../entry/src/main/ets/services/render/LensProfileL4Math.ts';

const gpuPolicy = { minimumCompletedRuns: 2, maximumDurationMs: 2000, maximumWorkingBytes: 8 * 1024 * 1024,
  maximumEnergyMah: 4, maximumCancellationLatencyMs: 100, maximumThermalState: 'SERIOUS' };
const gpuSamples = [
  { id: 'a', durationMs: 800, peakWorkingBytes: 5e6, thermalState: 'NOMINAL', energyMah: 1.2,
    cancellationLatencyMs: 20, completed: true, cancelled: false, outputHash: 'hash' },
  { id: 'b', durationMs: 900, peakWorkingBytes: 5.2e6, thermalState: 'FAIR', energyMah: 1.4,
    cancellationLatencyMs: 22, completed: true, cancelled: false, outputHash: 'hash' }
];

describe('G4 GPU 导出评审与 L4 镜头设备验收合同', () => {
  test('G4 汇总长任务、内存、热、能耗、取消和稳定哈希', () => {
    const report = evaluateGpuG4Evidence(gpuSamples, gpuPolicy);
    assert.equal(report.status, 'PASS');
    assert.equal(report.completedRuns, 2);
    assert.equal(report.stableOutputHash, true);
    assert.equal(resolveGpuExportDecision(true, true, report).backend, 'GPU_COMPUTE');
  });

  test('G4 任一设备证据超限就阻止 GPU 导出，不返回旧帧', () => {
    const report = evaluateGpuG4Evidence([{ ...gpuSamples[0], thermalState: 'CRITICAL', outputHash: 'one' },
      { ...gpuSamples[1], outputHash: 'two' }], gpuPolicy);
    assert.equal(report.status, 'BLOCKED');
    assert.equal(resolveGpuExportDecision(true, true, report).backend, 'CPU_REFERENCE');
  });

  test('L4 必须同时具备网格/星点/暗角样片、评审和设备性能证据', () => {
    const sample = kind => ({ id: kind, kind, sourceFingerprint: 'a'.repeat(64), deviceModel: 'MatePad',
      lensProfileId: 'profile', focalLengthMm: 35, apertureFNumber: 4, focusDistanceM: 2,
      measuredCoefficientFingerprint: 'coeff', measuredAt: '2026-09-03T00:00:00Z' });
    const evidence = { profileId: 'profile', samples: [sample('GRID'), sample('STAR_FIELD'), sample('VIGNETTE')],
      performance: [{ deviceModel: 'MatePad', durationMs: 400, peakWorkingBytes: 6e6, outputHash: 'stable' },
        { deviceModel: 'MatePad', durationMs: 410, peakWorkingBytes: 6e6, outputHash: 'stable' }], reviewedBy: 'qa', reviewCommit: 'b'.repeat(40) };
    const report = evaluateLensL4Evidence(evidence, { minimumGridSamples: 1, minimumStarSamples: 1,
      minimumVignetteSamples: 1, maximumDurationMs: 2000, maximumWorkingBytes: 8e6 });
    assert.equal(report.status, 'PASS');
    assert.deepEqual(report.sampleKinds.sort(), ['GRID', 'STAR_FIELD', 'VIGNETTE']);
    assert.deepEqual(evaluateLensL4Evidence({ ...evidence, samples: [] }, {
      minimumGridSamples: 1, minimumStarSamples: 1, minimumVignetteSamples: 1, maximumDurationMs: 2000, maximumWorkingBytes: 8e6
    }).status, 'BLOCKED');
  });
});
