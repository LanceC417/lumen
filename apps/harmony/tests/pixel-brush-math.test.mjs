import assert from 'node:assert/strict';
import { compositePixelBrush } from '../entry/src/main/ets/services/editor/PixelBrushMath.ts';
import test, { describe } from 'node:test';

describe('pixel brush math', () => {
test('pixel brush math 模块行为保持稳定', () => {
  const source = new Uint8Array([
    0, 0, 0, 0,       10, 20, 30, 255,
    50, 60, 70, 128,  90, 100, 110, 255
  ]);
  const stroke = new Uint8Array([255, 255, 128, 0]);
  const selection = new Uint8Array([255, 0, 255, 255]);

  const painted = compositePixelBrush(source, 2, 2, stroke, selection, 'paint', {
    red: 255, green: 0, blue: 0, alpha: 255
  });
  assert.deepEqual(Array.from(painted.pixels.slice(0, 4)), [255, 0, 0, 255]);
  assert.deepEqual(Array.from(painted.pixels.slice(4, 8)), [10, 20, 30, 255]);
  assert.ok(painted.pixels[8] > 50);
  assert.equal(painted.affectedPixelCount, 2);
  assert.deepEqual(painted.bounds, { left: 0, top: 0, right: 0, bottom: 1 });

  const erased = compositePixelBrush(source, 2, 2, stroke, new Uint8Array(0), 'erase', {
    red: 0, green: 0, blue: 0, alpha: 255
  });
  assert.equal(erased.pixels[3], 0);
  assert.equal(erased.pixels[7], 0);
  assert.ok(erased.pixels[11] > 0 && erased.pixels[11] < 128);
  assert.equal(erased.pixels[15], 255);
  assert.equal(erased.affectedPixelCount, 2);

  const noOp = compositePixelBrush(source, 2, 2, new Uint8Array(4), new Uint8Array(0), 'paint', {
    red: 255, green: 255, blue: 255, alpha: 255
  });
  assert.equal(noOp.affectedPixelCount, 0);
  assert.deepEqual(noOp.pixels, source);

  assert.throws(() => compositePixelBrush(source, 2, 2, new Uint8Array(3), new Uint8Array(0), 'paint', {
    red: 0, green: 0, blue: 0, alpha: 255
  }), /buffers/);
});
});
