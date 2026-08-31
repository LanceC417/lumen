import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import { hdrRelativeExposureScale } from '../entry/src/main/ets/services/workflow/HdrExposureMath.ts';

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
});
