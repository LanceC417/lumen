import assert from 'node:assert/strict';
import {
  analyzeRawPreviewClipping,
  createRawPreviewBaseIdentity,
  createRawPreviewCacheIdentity,
  fitRawPreviewSize,
  isNeutralRawPreviewAdjustments,
  normalizeRawPreviewAdjustments
} from '../entry/src/main/ets/services/raw/RawPreviewMath.ts';
import test, { describe } from 'node:test';

describe('raw preview math', () => {
test('raw preview math 模块行为保持稳定', () => {
  assert.deepEqual(fitRawPreviewSize(6000, 4000, 1, 1500), {
    rawWidth: 1500,
    rawHeight: 1000,
    outputWidth: 1500,
    outputHeight: 1000
  });
  assert.deepEqual(fitRawPreviewSize(6000, 4000, 6, 1500), {
    rawWidth: 1500,
    rawHeight: 1000,
    outputWidth: 1000,
    outputHeight: 1500
  });
  assert.deepEqual(fitRawPreviewSize(1200, 800, 1, 1600), {
    rawWidth: 1200,
    rawHeight: 800,
    outputWidth: 1200,
    outputHeight: 800
  });
  assert.equal(fitRawPreviewSize(6000, 4000, 1, 4096).rawWidth, 0);

  assert.deepEqual(normalizeRawPreviewAdjustments({
    exposureEv: 99,
    temperatureKelvin: Number.NaN,
    tint: -999,
    highlightProtection: 2
  }), {
    exposureEv: 5,
    temperatureKelvin: 6500,
    tint: -150,
    highlightProtection: 1
  });
  assert.equal(isNeutralRawPreviewAdjustments({
    exposureEv: 0,
    temperatureKelvin: 6500,
    tint: 0,
    highlightProtection: 0
  }), true);
  assert.equal(isNeutralRawPreviewAdjustments({
    exposureEv: 0.01,
    temperatureKelvin: 6500,
    tint: 0,
    highlightProtection: 0
  }), false);

  const clipping = analyzeRawPreviewClipping(new Uint8Array([
    0, 0, 0, 255,
    128, 128, 128, 255,
    255, 120, 120, 255,
    255, 255, 255, 0
  ]));
  assert.equal(clipping.sampleCount, 3);
  assert.equal(clipping.shadowClippingRatio, 1 / 3);
  assert.equal(clipping.highlightClippingRatio, 1 / 3);

  const thresholdClipping = analyzeRawPreviewClipping(new Uint8Array([
    4, 4, 4, 255,
    5, 5, 5, 255,
    250, 250, 250, 255,
    251, 10, 10, 255
  ]));
  assert.equal(thresholdClipping.sampleCount, 4);
  assert.equal(thresholdClipping.shadowClippingRatio, 1 / 4);
  assert.equal(thresholdClipping.highlightClippingRatio, 1 / 4);

  const base = createRawPreviewCacheIdentity('/cache', 'uri|100|1', 'A.CR3', {
    exposureEv: 1,
    temperatureKelvin: 7200,
    tint: 5,
    highlightProtection: 0.4
  }, 1500);
  const duplicate = createRawPreviewCacheIdentity('/cache', 'uri|100|1', 'A.CR3', {
    exposureEv: 1,
    temperatureKelvin: 7200,
    tint: 5,
    highlightProtection: 0.4
  }, 1500);
  const changed = createRawPreviewCacheIdentity('/cache', 'uri|100|1', 'A.CR3', {
    exposureEv: 1.1,
    temperatureKelvin: 7200,
    tint: 5,
    highlightProtection: 0.4
  }, 1500);
  assert.deepEqual(base, duplicate);
  assert.notEqual(base.canonicalKey, changed.canonicalKey);
  assert.notEqual(base.fileKey, changed.fileKey);
  assert.match(base.fileKey, /^[0-9a-f]{16}$/);

  const baseDecode = createRawPreviewBaseIdentity('/cache', 'uri|100|1', 'A.CR3', 1500);
  const baseDecodeDuplicate = createRawPreviewBaseIdentity('/cache', 'uri|100|1', 'A.CR3', 1500);
  const baseDecodeChangedSize = createRawPreviewBaseIdentity('/cache', 'uri|100|1', 'A.CR3', 1600);
  assert.deepEqual(baseDecode, baseDecodeDuplicate);
  assert.notEqual(baseDecode.canonicalKey, baseDecodeChangedSize.canonicalKey);
  assert.match(baseDecode.fileKey, /^[0-9a-f]{16}$/);
  const priorPipelineBase = createRawPreviewBaseIdentity(
    '/cache', 'uri|100|1', 'A.CR3', 1500, 'legacy-srgb-v1'
  );
  const priorPipelineRender = createRawPreviewCacheIdentity('/cache', 'uri|100|1', 'A.CR3', {
    exposureEv: 1,
    temperatureKelvin: 7200,
    tint: 5,
    highlightProtection: 0.4
  }, 1500, 'legacy-srgb-v1');
  assert.notEqual(baseDecode.canonicalKey, priorPipelineBase.canonicalKey);
  assert.notEqual(base.canonicalKey, priorPipelineRender.canonicalKey);
});
});
