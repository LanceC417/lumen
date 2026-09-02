import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import {
  f16MaskCoverageFromRgbaTile,
  inspectF16MaskRgbaTile
} from '../entry/src/main/ets/services/render/F16MaskTileMath.ts';

describe('M3B regional mask channel contract', () => {
  test('a frame-level alpha decision remains stable across otherwise ambiguous tiles', () => {
    const opaqueGray = new Uint8Array([30, 30, 30, 255, 190, 190, 190, 255]);
    const alphaTile = new Uint8Array([255, 255, 255, 80, 60, 60, 60, 255]);
    assert.equal(inspectF16MaskRgbaTile(opaqueGray), false);
    assert.equal(inspectF16MaskRgbaTile(alphaTile), true);
    assert.deepEqual(f16MaskCoverageFromRgbaTile(opaqueGray, 'GRAY'), new Uint8Array([30, 190]));
    assert.deepEqual(f16MaskCoverageFromRgbaTile(opaqueGray, 'ALPHA'), new Uint8Array([255, 255]));
    assert.deepEqual(f16MaskCoverageFromRgbaTile(alphaTile, 'ALPHA'), new Uint8Array([80, 255]));
  });

  test('non-gray and malformed buffers fail closed', () => {
    assert.throws(() => inspectF16MaskRgbaTile(new Uint8Array([1, 2, 1, 255])), /不是灰度/);
    assert.throws(() => inspectF16MaskRgbaTile(new Uint8Array(3)), /尺寸/);
  });
});
