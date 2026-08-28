import assert from 'node:assert/strict';
import test, { describe } from 'node:test';
import { transformInteractiveHistogram } from
  '../entry/src/main/ets/services/render/InteractiveHistogramMath.ts';

function snapshot() {
  const bins = new Array(64).fill(0);
  bins[8] = 0.4;
  bins[24] = 1;
  bins[48] = 0.7;
  return {
    bins,
    redBins: bins.slice(),
    greenBins: bins.slice(),
    blueBins: bins.slice(),
    redMean: 0.4,
    greenMean: 0.4,
    blueMean: 0.4,
    shadowClippingRatio: 0.01,
    highlightClippingRatio: 0.02
  };
}

describe('interactive histogram math', () => {
  test('零增量严格保持已发布直方图', () => {
    const source = snapshot();
    const result = transformInteractiveHistogram(source, 'exposure', -0.5, -0.5);
    assert.deepEqual(result, source);
    assert.notEqual(result.bins, source.bins);
  });

  test('提高曝光会把峰值和均值向高光移动', () => {
    const source = snapshot();
    const result = transformInteractiveHistogram(source, 'exposure', 0, 1);
    assert.ok(result.redMean > source.redMean);
    assert.ok(result.redBins.findIndex((value) => value === 1) > 24);
    assert.equal(result.redBins[24], 0);
  });

  test('色温只对红蓝通道施加相反方向的轻量反馈', () => {
    const source = snapshot();
    const result = transformInteractiveHistogram(source, 'temperature', 0, 80);
    assert.ok(result.redMean > source.redMean);
    assert.ok(result.blueMean < source.blueMean);
    assert.equal(result.greenMean, source.greenMean);
  });
});
