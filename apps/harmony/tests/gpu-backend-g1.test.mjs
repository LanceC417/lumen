import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import {
  GPU_BACKEND_CONTRACT_VERSION,
  GPU_COMPUTE_DEFAULT_ENABLED,
  GPU_KNOWN_ANSWER_INPUT,
  gpuBackendIdentity,
  gpuKnownAnswerExpected,
  snapshotFromGpuProbe,
  verifyGpuKnownAnswer,
  resolveGpuBackendDecision
} from '../entry/src/main/ets/services/render/GpuBackendMath.ts';
import { GpuBackendService } from '../entry/src/main/ets/services/render/GpuBackendService.ts';

const HIGHP = { mode: 'HIGHP', mantissaBits: 23, exponentMin: -126, exponentMax: 127 };

function capabilities(overrides = {}) {
  return snapshotFromGpuProbe({
    api: 'VULKAN_COMPUTE', vendor: 'fixture-vendor', renderer: 'fixture-renderer',
    driver: 'fixture-driver', apiLevel: 24,
    precision: {
      vertex: HIGHP, fragment: HIGHP, compute: HIGHP, canForceHighp: true,
      fp16Arithmetic: true, fp16Storage: true,
      storageImageFormats: ['RGBA16F'], sampledTextureFormats: ['RGBA16F'],
      requiredExtensions: ['VK_KHR_shader_float16_int8'], ...overrides
    }
  });
}

describe('G1 GPU backend contract', () => {
  test('CPU-only is the immutable default and does not fuse the process', () => {
    assert.equal(GPU_COMPUTE_DEFAULT_ENABLED, false);
    const service = new GpuBackendService(capabilities());
    const decision = service.decide();
    assert.deepEqual({ backend: decision.backend, enabled: decision.enabled, code: decision.code },
      { backend: 'CPU_REFERENCE', enabled: false, code: 'CPU_ONLY_DEFAULT' });
    assert.equal(decision.processFuse, false);
    assert.equal(service.isProcessFused(), false);
  });

  test('precision dimensions are required and participate in cache identity', () => {
    const snapshot = capabilities();
    assert.equal(snapshot.available, true);
    assert.equal(snapshot.precision.compute.mantissaBits, 23);
    assert.equal(snapshot.precision.fp16Storage, true);
    assert.match(gpuBackendIdentity(snapshot, 'shader-v1'), /"shader":"shader-v1"/);
    const changed = capabilities({ fp16Storage: false });
    assert.notEqual(gpuBackendIdentity(snapshot, 'shader-v1'), gpuBackendIdentity(changed, 'shader-v1'));
    const invalid = capabilities({ compute: { ...HIGHP, mantissaBits: 9 } });
    assert.equal(invalid.available, false);
    assert.match(invalid.warnings.join(' '), /compute shader 有效精度不足/);
  });

  test('known-answer self-test accepts declared highp precision and rejects alpha or drift', () => {
    const rgbaInput = GPU_KNOWN_ANSWER_INPUT.flatMap(value => [value, value, value, 1]);
    const expected = gpuKnownAnswerExpected(rgbaInput);
    const passed = verifyGpuKnownAnswer(expected.slice(), expected, HIGHP);
    assert.equal(passed.passed, true);
    const alpha = expected.slice();
    alpha[3] = 0.99;
    assert.equal(verifyGpuKnownAnswer(alpha, expected, HIGHP).reason, 'GPU 自检 alpha 不一致');
    const drift = expected.slice();
    drift[0] += 0.001;
    assert.equal(verifyGpuKnownAnswer(drift, expected, HIGHP).passed, false);
  });

  test('explicit opt-in still requires capability and self-test; a failure fuses future attempts', () => {
    const snapshot = capabilities();
    const expected = gpuKnownAnswerExpected([0, 0, 0, 1]);
    const selfTest = verifyGpuKnownAnswer(expected, expected, HIGHP);
    const ready = resolveGpuBackendDecision({
      requested: true, capability: snapshot, selfTest, fault: 'NONE', processFused: false,
      shaderVersion: 'shader-v1'
    });
    assert.equal(ready.code, 'GPU_READY');
    assert.equal(ready.backend, 'GPU_COMPUTE');

    const service = new GpuBackendService(snapshot);
    const failed = service.decide(true, selfTest, 'SELF_TEST_MISMATCH', 'shader-v1');
    assert.equal(failed.code, 'FAULT_INJECTED');
    assert.equal(failed.processFuse, true);
    const fused = service.decide(true, selfTest, 'NONE', 'shader-v1');
    assert.equal(fused.code, 'PROCESS_FUSED');
    assert.equal(fused.backend, 'CPU_REFERENCE');
  });

  test('missing probe facts fail closed before any GPU decision', () => {
    const unavailable = snapshotFromGpuProbe({
      api: 'OPENGL_ES_COMPUTE', vendor: '', renderer: '', driver: '', apiLevel: 24,
      precision: {
        vertex: HIGHP, fragment: HIGHP, compute: { mode: 'NONE', mantissaBits: 0, exponentMin: 0, exponentMax: 0 },
        canForceHighp: false, fp16Arithmetic: false, fp16Storage: false,
        storageImageFormats: [], sampledTextureFormats: [], requiredExtensions: []
      }
    });
    assert.equal(unavailable.available, false);
    const decision = resolveGpuBackendDecision({
      requested: true, capability: unavailable, selfTest: undefined, fault: 'NONE',
      processFused: false, shaderVersion: 'shader-v1'
    });
    assert.equal(decision.code, 'CAPABILITY_UNAVAILABLE');
    assert.equal(decision.backend, 'CPU_REFERENCE');
    assert.equal(unavailable.schemaVersion, GPU_BACKEND_CONTRACT_VERSION);
  });
});
