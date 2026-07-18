import assert from 'node:assert/strict';
import {
  adjustmentSpatialDetailGain,
  createAdjustmentSpatialKernel,
  resolveAdjustmentSpatialChannel
} from '../entry/src/main/ets/services/render/AdjustmentSpatialMath.ts';
import test, { describe } from 'node:test';

describe('adjustment spatial math', () => {
test('adjustment spatial math 模块行为保持稳定', () => {
  function kernel(overrides = {}) {
    return createAdjustmentSpatialKernel({
      texture: 0,
      clarity: 0,
      sharpening: 0,
      noiseReduction: 0,
      ...overrides
    });
  }

  const neutral = kernel();
  assert.equal(resolveAdjustmentSpatialChannel(170, 120, neutral, 0.5), 170,
    'neutral detail settings must preserve a channel exactly');

  const sharpened = resolveAdjustmentSpatialChannel(170, 120, kernel({ sharpening: 100 }), 0.5);
  assert.ok(sharpened >= 215, 'sharpening must visibly increase a local edge');

  const textured = resolveAdjustmentSpatialChannel(170, 120, kernel({ texture: 100 }), 0.5);
  assert.ok(textured > 190, 'positive texture must visibly increase local detail');

  const clarifiedMidtone = resolveAdjustmentSpatialChannel(170, 120, kernel({ clarity: 100 }), 0.5);
  const clarifiedHighlight = resolveAdjustmentSpatialChannel(170, 120, kernel({ clarity: 100 }), 1);
  assert.ok(clarifiedMidtone > clarifiedHighlight,
    'clarity must emphasize midtone edges more strongly than extreme highlights');

  const denoised = resolveAdjustmentSpatialChannel(220, 100, kernel({ noiseReduction: 100 }), 0.5);
  assert.ok(denoised < 130, 'noise reduction must pull an isolated channel toward its neighborhood');

  const softened = resolveAdjustmentSpatialChannel(170, 120, kernel({ texture: -100 }), 0.5);
  assert.ok(softened < 150, 'negative texture must soften rather than sharpen a local edge');

  assert.ok(adjustmentSpatialDetailGain(kernel({ clarity: 100 }), 0.5) > 0.7);
  assert.equal(adjustmentSpatialDetailGain(kernel({ clarity: 100 }), 0), 0);
});
});
