import assert from 'node:assert/strict';
import test, { describe } from 'node:test';
import { createClippingWarningOverlay } from
  '../entry/src/main/ets/services/render/ClippingWarningMath.ts';

describe('clipping warning overlay math', () => {
  test('分别标记不透明高光与阴影像素，并忽略透明像素', () => {
    const pixels = new Uint8Array([
      0, 0, 0, 255,
      255, 252, 250, 255,
      128, 128, 128, 255,
      255, 255, 255, 0
    ]);
    const shadows = createClippingWarningOverlay(pixels, false);
    const highlights = createClippingWarningOverlay(pixels, true);
    assert.deepEqual(Array.from(shadows.slice(0, 4)), [38, 117, 255, 220]);
    assert.deepEqual(Array.from(shadows.slice(4)), new Array(12).fill(0));
    assert.deepEqual(Array.from(highlights.slice(4, 8)), [255, 38, 58, 220]);
    assert.equal(highlights[3], 0);
    assert.equal(highlights[15], 0);
  });
});
