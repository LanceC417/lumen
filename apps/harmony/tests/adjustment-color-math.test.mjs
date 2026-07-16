import assert from 'node:assert/strict';
import {
  applyThreeWayColorGrading,
  createAdjustmentCurveLut,
  isAdjustmentCurveIdentity,
  isAdjustmentRgbCurvesNeutral,
  isThreeWayColorGradingNeutral,
  resolveThreeWayColorWeights
} from '../entry/src/main/ets/services/render/AdjustmentColorMath.ts';

const identity = [{ input: 0, output: 0 }, { input: 1, output: 1 }];
const identityLut = createAdjustmentCurveLut(identity);
assert.equal(identityLut[0], 0);
assert.equal(identityLut[128], 128);
assert.equal(identityLut[255], 255);
assert.equal(isAdjustmentCurveIdentity(identity), true);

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

console.log('Adjustment color math: PASS');
