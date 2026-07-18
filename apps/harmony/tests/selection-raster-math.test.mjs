import assert from 'node:assert/strict';
import {
  isValidSelectionDescriptor,
  rasterizeSelectionCoverage
} from '../entry/src/main/ets/services/editor/SelectionRasterMath.ts';
import test, { describe } from 'node:test';

describe('selection raster math', () => {
test('selection raster math 模块行为保持稳定', () => {
  const operation = (id, kind, mode, values = {}) => ({
    operationId: id,
    shapeKind: kind,
    combineMode: mode,
    x: values.x ?? 0,
    y: values.y ?? 0,
    width: values.width ?? 0,
    height: values.height ?? 0,
    points: values.points ?? [],
    featherRadius: values.featherRadius ?? 0,
    createdAt: 1
  });
  const descriptor = (operations) => ({
    schemaVersion: 1,
    coordinateSpace: 'layer-pixels',
    targetLayerId: 'layer-1',
    width: 8,
    height: 8,
    operations,
    createdAt: 1,
    updatedAt: 2
  });

  const rectangle = rasterizeSelectionCoverage(descriptor([
    operation('rect', 'rectangle', 'replace', { x: 2, y: 2, width: 4, height: 3 })
  ]));
  assert.equal(rectangle[3 * 8 + 3], 255);
  assert.equal(rectangle[0], 0);
  assert.equal(rectangle[6 * 8 + 3], 0);

  const ellipse = rasterizeSelectionCoverage(descriptor([
    operation('ellipse', 'ellipse', 'replace', { x: 1, y: 1, width: 6, height: 6 })
  ]));
  assert.equal(ellipse[4 * 8 + 4], 255);
  assert.equal(ellipse[1 * 8 + 1], 0);

  const polygon = rasterizeSelectionCoverage(descriptor([
    operation('poly', 'polygon', 'replace', {
      points: [{ x: 1, y: 1 }, { x: 7, y: 1 }, { x: 1, y: 7 }]
    })
  ]));
  assert.equal(polygon[2 * 8 + 2], 255);
  assert.equal(polygon[6 * 8 + 6], 0);

  const combined = rasterizeSelectionCoverage(descriptor([
    operation('base', 'rectangle', 'replace', { x: 1, y: 1, width: 6, height: 6 }),
    operation('remove', 'rectangle', 'subtract', { x: 3, y: 0, width: 2, height: 8 }),
    operation('add', 'rectangle', 'add', { x: 0, y: 0, width: 1, height: 1 }),
    operation('intersect', 'rectangle', 'intersect', { x: 0, y: 0, width: 5, height: 8 })
  ]));
  assert.equal(combined[2 * 8 + 2], 255);
  assert.equal(combined[2 * 8 + 3], 0);
  assert.equal(combined[0], 255);
  assert.equal(combined[2 * 8 + 6], 0);

  const inverted = rasterizeSelectionCoverage(descriptor([
    operation('base', 'rectangle', 'replace', { x: 2, y: 2, width: 4, height: 4 }),
    operation('invert', 'invert', 'replace')
  ]));
  assert.equal(inverted[0], 255);
  assert.equal(inverted[3 * 8 + 3], 0);

  const feathered = rasterizeSelectionCoverage(descriptor([
    operation('soft', 'rectangle', 'replace', { x: 2, y: 2, width: 4, height: 4, featherRadius: 2 })
  ]));
  assert.ok(feathered[2 * 8 + 2] > 0 && feathered[2 * 8 + 2] < 255);
  assert.ok(feathered[4 * 8 + 4] > feathered[2 * 8 + 2]);

  assert.equal(isValidSelectionDescriptor(descriptor([])), false);
  assert.equal(isValidSelectionDescriptor({ ...descriptor([operation('x', 'rectangle', 'replace', {
    x: 1, y: 1, width: 2, height: 2
  })]), targetLayerId: '' }), false);
});
});
