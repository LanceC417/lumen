import assert from 'node:assert/strict';
import {
  gradientDither,
  gradientSmoothingWeight,
  highlightBloomWeight,
  landscapeEffectProxyStrength,
  landscapeEffectsFromRenderSignature,
  landscapeEffectPixelRadius,
  normalizeLandscapeEffectStrength
} from '../entry/src/main/ets/services/render/LandscapeEffectMath.ts';
import test, { describe } from 'node:test';

describe('landscape effect math', () => {
test('landscape effect math 模块行为保持稳定', () => {
  assert.equal(normalizeLandscapeEffectStrength(Number.NaN), 0);
  assert.equal(normalizeLandscapeEffectStrength(-10), 0);
  assert.equal(normalizeLandscapeEffectStrength(130), 100);

  assert.equal(highlightBloomWeight(20, 20, 20, 100), 0);
  assert.ok(highlightBloomWeight(255, 255, 255, 80) > highlightBloomWeight(210, 210, 210, 80));
  assert.ok(highlightBloomWeight(255, 255, 255, 100) > highlightBloomWeight(255, 255, 255, 20));

  assert.ok(gradientSmoothingWeight(1, 80) > 0);
  assert.equal(gradientSmoothingWeight(80, 100), 0);
  assert.ok(gradientSmoothingWeight(2, 90) > gradientSmoothingWeight(2, 20));
  assert.equal(gradientDither(10, 12, 0), 0);
  assert.equal(gradientDither(10, 12, 60), gradientDither(10, 12, 60));
  assert.equal(Math.abs(gradientDither(10, 12, 60)), 0.6);

  assert.equal(landscapeEffectPixelRadius(8, 1), 8);
  assert.equal(landscapeEffectPixelRadius(8, 0.5), 4);
  assert.equal(landscapeEffectPixelRadius(8, 6000 / 1024), 47);

  assert.equal(landscapeEffectProxyStrength(0, 60, false), 60);
  assert.equal(landscapeEffectProxyStrength(40, 60, true), 20);
  assert.equal(landscapeEffectProxyStrength(60, 40, true), 0,
    'a SCREEN-style proxy must not double-apply or fake a negative correction');
  assert.deepEqual(landscapeEffectsFromRenderSignature(JSON.stringify({
    glow: 20, highlightBloom: 30, gradientSmoothing: 40
  })), { glow: 20, highlightBloom: 30, gradientSmoothing: 40 });
  assert.equal(landscapeEffectsFromRenderSignature('not-json'), undefined);
});
});
