import assert from 'node:assert/strict';
import test, { describe } from 'node:test';
import { createLuminanceHistogram } from '../entry/src/main/ets/services/render/HistogramMath.ts';

describe('histogram math', () => {
test('亮度直方图忽略透明像素并报告两端裁切', () => {
  const pixels = new Uint8Array([
    0, 0, 0, 255,
    255, 255, 255, 255,
    128, 128, 128, 255,
    255, 0, 0, 0
  ]);
  const result = createLuminanceHistogram(pixels, 8);
  assert.equal(result.bins.length, 8);
  assert.equal(result.bins[0], 1);
  assert.equal(result.bins[4], 1);
  assert.equal(result.bins[7], 1);
  assert.deepEqual(result.luminanceBins, result.bins);
  assert.equal(result.redBins[0], 1);
  assert.equal(result.redBins[4], 1);
  assert.equal(result.redBins[7], 1);
  assert.equal(result.greenBins[0], 1);
  assert.equal(result.greenBins[4], 1);
  assert.equal(result.greenBins[7], 1);
  assert.equal(result.blueBins[0], 1);
  assert.equal(result.blueBins[4], 1);
  assert.equal(result.blueBins[7], 1);
  assert.ok(Math.abs(result.redMean - 383 / 765) < 1e-12);
  assert.ok(Math.abs(result.greenMean - 383 / 765) < 1e-12);
  assert.ok(Math.abs(result.blueMean - 383 / 765) < 1e-12);
  assert.equal(result.shadowClippingRatio, 1 / 3);
  assert.equal(result.highlightClippingRatio, 1 / 3);
});
});
