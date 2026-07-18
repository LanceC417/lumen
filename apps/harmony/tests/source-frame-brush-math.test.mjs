import assert from 'node:assert/strict';
import test, { describe } from 'node:test';
import {
  compositeSourceFrameBrush,
  firstSourceFrameBrushRoundTripMismatch,
  isSourceFrameBrushMappingSafe,
  mapSourceFrameBrushPoint
} from '../entry/src/main/ets/services/workflow/SourceFrameBrushMath.ts';

const identity = { a: 1, b: 0, c: 0, d: 1, tx: 0, ty: 0 };

describe('source frame brush math', () => {
test('source frame mapping includes the immutable common crop origin', () => {
  assert.deepEqual(
    mapSourceFrameBrushPoint(2, 3, { x: 10, y: 20, width: 40, height: 30 }, identity),
    { x: 12, y: 23 }
  );
});

test('unsafe or singular source mappings are rejected before painting', () => {
  assert.equal(isSourceFrameBrushMappingSafe(
    4, 3, 8, 8, { x: 2, y: 1, width: 4, height: 3 }, identity
  ), true);
  assert.equal(isSourceFrameBrushMappingSafe(
    4, 3, 4, 3, { x: 2, y: 1, width: 4, height: 3 }, identity
  ), false);
  assert.equal(isSourceFrameBrushMappingSafe(
    4, 3, 8, 8, { x: 0, y: 0, width: 4, height: 3 },
    { a: 0, b: 0, c: 0, d: 0, tx: 0, ty: 0 }
  ), false);
});

test('来源刷按清单复现单应和局部残差，而不是退回旧仿射', () => {
  const mapping = {
    ...identity,
    mappingModel: 'PROJECTIVE_DENSE',
    projectiveH: [1, 0, 1, 0, 1, 1, 0, 0, 1],
    denseColumns: 2,
    denseRows: 2,
    denseSpacingX: 4,
    denseSpacingY: 4,
    denseNodes: [
      { referenceX: 0, referenceY: 0, residualX: 0.5, residualY: 0.25, confidence: 1 },
      { referenceX: 4, referenceY: 0, residualX: 0.5, residualY: 0.25, confidence: 1 },
      { referenceX: 0, referenceY: 4, residualX: 0.5, residualY: 0.25, confidence: 1 },
      { referenceX: 4, referenceY: 4, residualX: 0.5, residualY: 0.25, confidence: 1 }
    ]
  };
  assert.deepEqual(
    mapSourceFrameBrushPoint(2, 1, { x: 0, y: 0, width: 4, height: 4 }, mapping),
    { x: 3.5, y: 2.25 }
  );
  assert.equal(isSourceFrameBrushMappingSafe(
    4, 4, 8, 8, { x: 0, y: 0, width: 4, height: 4 }, mapping
  ), true);
});

test('source frame brush blends the selected aligned source and respects selection coverage', () => {
  const target = new Uint8Array([
    0, 0, 0, 255, 0, 0, 0, 255,
    0, 0, 0, 255, 0, 0, 0, 255
  ]);
  const source = new Uint8Array([
    10, 20, 30, 255, 40, 50, 60, 255,
    70, 80, 90, 255, 100, 110, 120, 255
  ]);
  const result = compositeSourceFrameBrush(
    target, 2, 2, source, 2, 2,
    new Uint8Array([255, 128, 255, 255]),
    new Uint8Array([255, 255, 0, 255]),
    { x: 0, y: 0, width: 2, height: 2 }, identity
  );
  assert.deepEqual(Array.from(result.pixels), [
    10, 20, 30, 255, 20, 25, 30, 255,
    0, 0, 0, 255, 100, 110, 120, 255
  ]);
  assert.equal(result.affectedPixelCount, 3);
  assert.deepEqual(result.bounds, { left: 0, top: 0, right: 1, bottom: 1 });
});

test('bilinear source sampling uses subpixel alignment instead of nearest-neighbour guessing', () => {
  const target = new Uint8Array([0, 0, 0, 255]);
  const source = new Uint8Array([
    0, 0, 0, 255, 100, 0, 0, 255,
    0, 100, 0, 255, 100, 100, 0, 255
  ]);
  const result = compositeSourceFrameBrush(
    target, 1, 1, source, 2, 2, new Uint8Array([255]), new Uint8Array(0),
    { x: 0, y: 0, width: 1, height: 1 },
    { a: 1, b: 0, c: 0, d: 1, tx: 0.5, ty: 0.5 }
  );
  assert.deepEqual(Array.from(result.pixels), [50, 50, 0, 255]);
});

test('no-op pixels do not fabricate an affected range', () => {
  const pixels = new Uint8Array([12, 34, 56, 255]);
  const result = compositeSourceFrameBrush(
    pixels, 1, 1, pixels, 1, 1, new Uint8Array([255]), new Uint8Array(0),
    { x: 0, y: 0, width: 1, height: 1 }, identity
  );
  assert.equal(result.affectedPixelCount, 0);
  assert.equal(result.bounds, undefined);
});

test('wide-gamut round-trip verification allows only bounded RGB quantization and exact alpha', () => {
  const expected = new Uint8Array([10, 20, 30, 255, 40, 50, 60, 128]);
  assert.equal(firstSourceFrameBrushRoundTripMismatch(
    expected, new Uint8Array([12, 18, 31, 255, 42, 49, 60, 128]), false, 2
  ), 0);
  assert.equal(firstSourceFrameBrushRoundTripMismatch(
    expected, new Uint8Array([13, 20, 30, 255, 40, 50, 60, 128]), false, 2
  ), 1);
  assert.equal(firstSourceFrameBrushRoundTripMismatch(
    expected, new Uint8Array([10, 20, 30, 254, 40, 50, 60, 128]), false, 2
  ), 4);
});
});
