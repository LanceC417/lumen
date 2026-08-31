import assert from 'node:assert/strict';
import {
  applyAdjustmentGlobalTone,
  applyThreeWayColorGrading,
  createAdjustmentGlobalToneKernel,
  createAdjustmentCurveLut,
  createAdjustmentCurveLutFloat,
  createLinearToSrgbLut,
  createSrgbToLinearByteLut,
  isAdjustmentCurveIdentity,
  isAdjustmentRgbCurvesNeutral,
  isThreeWayColorGradingNeutral,
  linearToSrgbChannel,
  resolveThreeWayColorWeights,
  sampleAdjustmentCurveLut,
  sampleAdjustmentCurveLutExtended,
  srgbToLinearChannel
} from '../entry/src/main/ets/services/render/AdjustmentColorMath.ts';
import test, { describe } from 'node:test';

describe('adjustment color math', () => {
test('adjustment color math 模块行为保持稳定', () => {
  function toneKernel(overrides = {}) {
    return createAdjustmentGlobalToneKernel({
      exposure: 0,
      contrast: 0,
      highlights: 0,
      shadows: 0,
      whites: 0,
      blacks: 0,
      temperature: 0,
      tint: 0,
      vibrance: 0,
      saturation: 0,
      dehaze: 0,
      brightness: 0,
      ...overrides
    });
  }

  function applyTone(red, green, blue, overrides = {}) {
    const output = [0, 0, 0];
    applyAdjustmentGlobalTone(red, green, blue, toneKernel(overrides), output);
    return output;
  }

  const identity = [{ input: 0, output: 0 }, { input: 1, output: 1 }];
  const identityLut = createAdjustmentCurveLut(identity);
  assert.equal(identityLut[0], 0);
  assert.equal(identityLut[128], 128);
  assert.equal(identityLut[255], 255);
  assert.equal(isAdjustmentCurveIdentity(identity), true);

  for (const encoded of [0, 0.003, 0.04045, 0.18, 0.5, 0.9, 1]) {
    const roundTrip = linearToSrgbChannel(srgbToLinearChannel(encoded));
    assert.ok(Math.abs(roundTrip - encoded) < 1e-6,
      `sRGB/linear round trip must preserve ${encoded}`);
  }
  const floatIdentity = createAdjustmentCurveLutFloat(identity);
  assert.equal(floatIdentity.length, 4096, 'precision curve must use a 12-bit index');
  assert.ok(Math.abs(sampleAdjustmentCurveLut(floatIdentity, 0.50013) - 0.50013) < 1e-6,
    'float lookup interpolation must not introduce visible 8-bit stair steps');
  assert.ok(sampleAdjustmentCurveLutExtended(floatIdentity, 1.5) > 1.49,
    'HDR highlight headroom must survive until the final output boundary');
  const decodeLut = createSrgbToLinearByteLut();
  const encodeLut = createLinearToSrgbLut();
  for (const byte of [0, 1, 10, 64, 128, 220, 255]) {
    const encoded = sampleAdjustmentCurveLut(encodeLut, decodeLut[byte]);
    assert.ok(Math.abs(encoded - byte / 255) < 2e-5,
      'fast conversion LUTs must remain visually equivalent to the transfer functions');
  }

  const liftedRed = createAdjustmentCurveLut([
    { input: 1, output: 1 },
    { input: 0.5, output: 0.7 },
    { input: 0, output: 0.1 }
  ]);
  assert.equal(liftedRed[0], 26, 'channel black point should be independently liftable');
  assert.ok(liftedRed[128] > identityLut[128], 'RGB channel curve should alter only the selected lookup table');
  assert.equal(isAdjustmentRgbCurvesNeutral({ red: identity, green: identity, blue: identity }), true);
  assert.equal(isAdjustmentRgbCurvesNeutral({
    red: [{ input: 0, output: 0.1 }, { input: 1, output: 1 }], green: identity, blue: identity
  }), false);

  const neutralGrading = {
    shadows: { hue: 220, saturation: 0, luminance: 0 },
    midtones: { hue: 30, saturation: 0, luminance: 0 },
    highlights: { hue: 45, saturation: 0, luminance: 0 },
    balance: 80,
    blending: 0
  };
  assert.equal(isThreeWayColorGradingNeutral(neutralGrading), true,
    'hue, balance and blending alone must not change pixels');

  const weights = [0, 0, 0];
  resolveThreeWayColorWeights(0.08, 0, 50, weights);
  assert.ok(weights[0] > weights[1] && weights[0] > weights[2], 'dark pixels must be shadow weighted');
  assert.ok(Math.abs(weights[0] + weights[1] + weights[2] - 1) < 1e-12);
  resolveThreeWayColorWeights(0.92, 0, 50, weights);
  assert.ok(weights[2] > weights[0] && weights[2] > weights[1], 'bright pixels must be highlight weighted');

  const grading = {
    shadows: { hue: 220, saturation: 100, luminance: 0 },
    midtones: { hue: 0, saturation: 0, luminance: 12 },
    highlights: { hue: 42, saturation: 100, luminance: 0 },
    balance: 0,
    blending: 45
  };
  const result = [0, 0, 0];
  const gradingWeights = [0, 0, 0];
  const hueVector = [0, 0, 0];
  applyThreeWayColorGrading(0.08, 0.08, 0.08, grading, result, gradingWeights, hueVector);
  assert.ok(result[2] > result[0], 'blue shadow grade should cool a dark neutral pixel');
  applyThreeWayColorGrading(0.92, 0.92, 0.92, grading, result, gradingWeights, hueVector);
  assert.ok(result[0] > result[2], 'warm highlight grade should warm a bright neutral pixel');
  for (const channel of result) {
    assert.ok(channel >= 0 && channel <= 1, 'grading output must remain in normalized RGB bounds');
  }

  const neutralDark = applyTone(0.1, 0.1, 0.1);
  assert.ok(applyTone(0.1, 0.1, 0.1, { shadows: 100 })[0] > neutralDark[0] + 0.2,
    'positive shadows must visibly lift a dark pixel');
  assert.ok(applyTone(0.1, 0.1, 0.1, { blacks: -100 })[0] < neutralDark[0] - 0.05,
    'negative blacks must visibly deepen a dark pixel');
  const neutralBright = applyTone(0.9, 0.9, 0.9);
  assert.ok(applyTone(0.9, 0.9, 0.9, { highlights: 100 })[0] > neutralBright[0] + 0.2,
    'positive highlights must visibly lift a bright pixel');
  assert.ok(applyTone(0.9, 0.9, 0.9, { whites: -100 })[0] < neutralBright[0] - 0.15,
    'negative whites must visibly recover a bright pixel');
  const neutralColor = applyTone(0.68, 0.48, 0.42);
  const vibrantColor = applyTone(0.68, 0.48, 0.42, { vibrance: 100 });
  assert.ok((vibrantColor[0] - vibrantColor[2]) > (neutralColor[0] - neutralColor[2]) + 0.03,
    'natural saturation must still affect an already colorful landscape pixel');
});
});
