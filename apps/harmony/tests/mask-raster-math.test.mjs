import assert from 'node:assert/strict';
import {
  combineMasks,
  createColorRangeMask,
  createLinearGradientMask,
  createLuminanceRangeMask,
  createRadialGradientMask,
  createSolidMask,
  invertMask,
  paintBrushStroke,
  resampleMaskBilinear,
  sampleMaskBilinear
} from '../entry/src/main/ets/services/editor/MaskRasterMath.ts';
import test, { describe } from 'node:test';

describe('mask raster math', () => {
test('mask raster math 模块行为保持稳定', () => {
  const blank = createSolidMask(9, 9, 0);
  assert.equal(blank.length, 81);
  assert.equal(blank.some((value) => value !== 0), false);

  const painted = paintBrushStroke(blank, 9, 9, {
    points: [
      { x: 2.5, y: 4.5, pressure: 1 },
      { x: 6.5, y: 4.5, pressure: 1 }
    ],
    radius: 2,
    hardness: 0.5,
    flow: 1,
    erase: false
  });
  assert.ok(painted[4 * 9 + 2] > 240, 'brush should cover its first center');
  assert.ok(painted[4 * 9 + 4] > 240, 'interpolation should not leave gaps');
  assert.ok(painted[4 * 9 + 6] > 240, 'brush should cover its final center');
  assert.ok(painted[2 * 9 + 4] < painted[4 * 9 + 4], 'soft edge should reduce coverage');

  const erased = paintBrushStroke(painted, 9, 9, {
    points: [{ x: 4.5, y: 4.5, pressure: 1 }],
    radius: 1.5,
    hardness: 1,
    flow: 1,
    erase: true
  });
  assert.equal(erased[4 * 9 + 4], 0, 'erase stroke should remove center coverage');
  assert.ok(painted[4 * 9 + 4] > erased[4 * 9 + 4], 'painting must be non-destructive to input');

  const linear = createLinearGradientMask(5, 1, {
    startX: 0.5,
    startY: 0.5,
    endX: 4.5,
    endY: 0.5,
    hardness: 0,
    invert: false
  });
  assert.equal(linear[0], 0);
  assert.ok(linear[2] > linear[1]);
  assert.ok(linear[3] > linear[2]);
  assert.equal(linear[4], 255);

  const radial = createRadialGradientMask(5, 5, {
    centerX: 2.5,
    centerY: 2.5,
    radiusX: 2.5,
    radiusY: 2.5,
    hardness: 0,
    invert: false
  });
  assert.equal(radial[2 * 5 + 2], 255);
  assert.ok(radial[0] < radial[2 * 5 + 2]);

  const source = new Uint8Array([
    0, 0, 0, 255,
    128, 128, 128, 255,
    255, 255, 255, 255,
    255, 0, 0, 128
  ]);
  const luminance = createLuminanceRangeMask(source, 4, 1, 100, 180, 20, false);
  assert.equal(luminance[0], 0);
  assert.equal(luminance[1], 255);
  assert.equal(luminance[2], 0);

  const redRange = createColorRangeMask(source, 4, 1, 255, 0, 0, 5, 10, false);
  assert.equal(redRange[0], 0);
  assert.equal(redRange[3], 128, 'source alpha should constrain range coverage');

  assert.deepEqual([...combineMasks(
    new Uint8Array([0, 64, 200]), new Uint8Array([32, 128, 100]), 'union'
  )], [32, 128, 200]);
  assert.deepEqual([...combineMasks(
    new Uint8Array([0, 64, 200]), new Uint8Array([32, 128, 100]), 'intersection'
  )], [0, 64, 100]);
  assert.deepEqual([...combineMasks(
    new Uint8Array([0, 64, 200]), new Uint8Array([32, 128, 100]), 'subtract'
  )], [0, 0, 100]);
  assert.deepEqual([...invertMask(new Uint8Array([0, 64, 255]))], [255, 191, 0]);

  const resampleSource = new Uint8Array([0, 64, 128, 255]);
  assert.equal(sampleMaskBilinear(resampleSource, 2, 2, 0, 0), 0);
  assert.equal(sampleMaskBilinear(resampleSource, 2, 2, 1, 1), 255);
  assert.equal(sampleMaskBilinear(resampleSource, 2, 2, 0.5, 0.5), 111.75);

  const upsampled = resampleMaskBilinear(resampleSource, 2, 2, 3, 3);
  assert.deepEqual([...upsampled], [0, 32, 64, 64, 112, 160, 128, 192, 255]);
  assert.notEqual(upsampled, resampleSource, 'resampling must return an immutable copy');
  const downsampledCenter = resampleMaskBilinear(resampleSource, 2, 2, 1, 1);
  assert.deepEqual([...downsampledCenter], [112], 'single-pixel target should sample the normalized center');
  assert.deepEqual([...combineMasks(
    new Uint8Array([0, 80, 160, 255]),
    resampleMaskBilinear(new Uint8Array([255]), 1, 1, 2, 2),
    'intersection'
  )], [0, 80, 160, 255], 'different mask sizes can be normalized before a real combination');

  assert.throws(() => createSolidMask(0, 1, 0), /positive integers/);
  assert.throws(() => paintBrushStroke(blank, 9, 9, {
    points: [], radius: 1, hardness: 1, flow: 1, erase: false
  }), /at least one point/);
  assert.throws(() => combineMasks(new Uint8Array([0]), new Uint8Array([0, 1]), 'union'), /same/);
  assert.throws(() => resampleMaskBilinear(resampleSource, 2, 2, 0, 1), /positive integers/);
});
});
