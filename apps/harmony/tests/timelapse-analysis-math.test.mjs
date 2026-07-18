import assert from 'node:assert/strict';
import {
  analyzeTimelapseFrames,
  createTimelapseBrightnessTrend,
  describeTimelapseSafeCrop,
  measureCentralLuminance,
  measureTimelapseSharpness
} from '../entry/src/main/ets/services/workflow/TimelapseAnalysisMath.ts';
import test, { describe } from 'node:test';

describe('timelapse analysis math', () => {
test('timelapse analysis math 模块行为保持稳定', () => {
  const roiPixels = new Float32Array(100);
  roiPixels.fill(0.1);
  for (let y = 3; y < 7; y += 1) {
    for (let x = 3; x < 7; x += 1) {
      roiPixels[y * 10 + x] = 0.8;
    }
  }
  assert.ok(measureCentralLuminance(roiPixels, 10, 10, 40) > 0.79);
  assert.ok(measureCentralLuminance(roiPixels, 10, 10, 100) < 0.22);

  const checker = new Float32Array(64);
  const flat = new Float32Array(64);
  flat.fill(0.5);
  for (let y = 0; y < 8; y += 1) {
    for (let x = 0; x < 8; x += 1) {
      checker[y * 8 + x] = (x + y) % 2;
    }
  }
  assert.ok(measureTimelapseSharpness(checker, 8, 8) > measureTimelapseSharpness(flat, 8, 8));

  const goodAlignment = { score: 0.8, confidence: 0.9, overlapRatio: 0.95 };
  const analyses = analyzeTimelapseFrames([
    { luminance: 0.3, sharpness: 0.5, alignment: goodAlignment },
    { luminance: 0.31, sharpness: 0.48, alignment: goodAlignment },
    { luminance: 0.9, sharpness: 0.02, alignment: { score: 0.02, confidence: 0.05, overlapRatio: 0.5 } },
    { luminance: 0.32, sharpness: 0.52, alignment: goodAlignment },
    { luminance: 0.33, sharpness: 0.5, alignment: goodAlignment }
  ], 'exclude');
  assert.equal(analyses[2].badFrame, true);
  assert.equal(analyses[2].included, false);
  assert.deepEqual(analyses[2].reasons, [
    'exposure-jump', 'severe-blur', 'low-alignment-confidence'
  ]);
  assert.equal(analyzeTimelapseFrames([
    { luminance: 0.3, sharpness: 0.5, alignment: goodAlignment },
    { luminance: 0.9, sharpness: 0.02, alignment: goodAlignment }
  ], 'keep')[1].included, true);
  assert.equal(analyzeTimelapseFrames([
    { luminance: 0.3, sharpness: 0, alignment: goodAlignment },
    { luminance: 0.31, sharpness: 0, alignment: goodAlignment }
  ], 'exclude').some((frame) => frame.reasons.includes('severe-blur')), false);

  const trend = createTimelapseBrightnessTrend([0.3, 0.31, 0.8, 0.32, 0.33]);
  assert.equal(trend.length, 5);
  assert.ok(trend[2].correction < 0.5 + 0.000001);
  assert.ok(trend.every((point) => Number.isFinite(point.smoothedLuminance)));

  const crop = describeTimelapseSafeCrop(100, 50, 1800, 900, 2000, 1000);
  assert.equal(crop.retainedAreaRatio, 0.81);
  assert.equal(crop.outputAspectRatio, 2);
  assert.deepEqual(crop.previewRectNormalized, { left: 0.05, top: 0.05, right: 0.95, bottom: 0.95 });
  assert.throws(() => describeTimelapseSafeCrop(0, 0, 2100, 1000, 2000, 1000), /invalid/);
});
});
