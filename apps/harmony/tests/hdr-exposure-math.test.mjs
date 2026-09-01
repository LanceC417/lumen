import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import { hdrDeghostWeight, hdrMotionBrightness, hdrRelativeExposureScale }
  from '../entry/src/main/ets/services/workflow/HdrExposureMath.ts';

describe('HDR linear exposure normalization', () => {
  test('参考帧自身曝光倍率恒为1，包围曝光在线性域归一到同一辐照度', () => {
    const reference = 0.2;
    assert.equal(hdrRelativeExposureScale(reference, reference), 1);
    for (const stops of [-4, -2, -1, 0, 1, 2]) {
      const current = reference * 2 ** stops;
      const scale = hdrRelativeExposureScale(current, reference);
      assert.equal(scale, 2 ** stops);
      assert.ok(Math.abs(current / scale - reference) < 1e-12);
    }
  });

  test('黑场保持有限值，非法线性读数明确拒绝', () => {
    assert.equal(hdrRelativeExposureScale(0, 0), 1);
    assert.ok(Number.isFinite(hdrRelativeExposureScale(0.5, 0)));
    assert.throws(() => hdrRelativeExposureScale(NaN, 0.2), /invalid/);
    assert.throws(() => hdrRelativeExposureScale(0.2, -1), /invalid/);
  });

  test('静态包围曝光先在线性光域匹配，不能把曝光差当作鬼影', () => {
    for (const reference of [0.001, 0.01, 0.05, 0.18, 0.5]) {
      for (const ev of [-4, -2, -1, 0, 1, 2]) {
        const scale = 2 ** ev;
        if (reference * scale > 1) continue;
        assert.equal(hdrDeghostWeight(hdrMotionBrightness(reference), reference * scale, scale, 1), 1);
      }
    }
    // 旧实现直接比较两帧编码亮度，会把这一静态 -2 EV 样本的权重压到 42% 以下。
    const oldDifference = hdrMotionBrightness(0.25) - hdrMotionBrightness(0.0625);
    assert.ok(1 / (1 + oldDifference ** 2 * 24) < 0.42);
  });

  test('曝光补偿后仍有运动差异才抑制，强度连续且关闭时完全不抑制', () => {
    const referenceBrightness = hdrMotionBrightness(0.2);
    const weak = hdrDeghostWeight(referenceBrightness, 0.05, 1, 0.2);
    const strong = hdrDeghostWeight(referenceBrightness, 0.05, 1, 1);
    assert.ok(strong > 0 && strong < weak && weak < 1);
    assert.equal(hdrDeghostWeight(referenceBrightness, 0.05, 1, 0), 1);
    assert.equal(hdrDeghostWeight(0, 0, 1, 1), 1);
    assert.equal(hdrMotionBrightness(2), hdrMotionBrightness(1));
  });
});
