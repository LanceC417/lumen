import assert from 'node:assert/strict';
import test, { describe } from 'node:test';
import {
  resolveAdjustmentRenderProfile
} from '../entry/src/main/ets/services/render/AdjustmentRenderPolicy.ts';

describe('adjustment render policy', () => {
  test('同一引擎只按用途改变分辨率与调度', () => {
    const interactive = resolveAdjustmentRenderProfile('pad', 'interactive');
    const settled = resolveAdjustmentRenderProfile('pad', 'settled');
    const histogram = resolveAdjustmentRenderProfile('pad', 'histogram');
    const exported = resolveAdjustmentRenderProfile('pad', 'export');

    assert.equal(interactive.longestEdge, 1280);
    assert.equal(settled.longestEdge, 2048);
    assert.ok(interactive.longestEdge < settled.longestEdge);
    assert.equal(histogram.longestEdge, 256);
    assert.equal(exported.longestEdge, 0, 'export must retain the caller-selected full output size');
    assert.ok(interactive.debounceMs >= 16 && interactive.debounceMs <= 100);
    for (const profile of [interactive, settled, histogram, exported]) {
      assert.ok(profile.tileSize >= 64 && profile.tileSize <= 256);
    }
  });
});
