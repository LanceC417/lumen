import assert from 'node:assert/strict';
import {
  alignLayers,
  distributeLayers,
  moveLayersWithSnap,
  updateLayerSelectionIds
} from '../entry/src/main/ets/services/editor/LayerLayoutMath.ts';
import test, { describe } from 'node:test';

describe('layer layout math', () => {
test('layer layout math 模块行为保持稳定', () => {
  const layers = [
    { id: 'a', x: 10, y: 20, width: 100, height: 50, scaleX: 1, scaleY: 1, rotation: 0, visible: true, locked: false },
    { id: 'b', x: 180, y: 80, width: 80, height: 60, scaleX: 1, scaleY: 1, rotation: 0, visible: true, locked: false },
    { id: 'c', x: 390, y: 160, width: 60, height: 40, scaleX: 1, scaleY: 1, rotation: 0, visible: true, locked: false }
  ];

  assert.deepEqual(updateLayerSelectionIds(['a'], 'a', 'c', 'range', ['a', 'b', 'c']), ['a', 'b', 'c']);
  assert.deepEqual(updateLayerSelectionIds(['a', 'b'], 'b', 'a', 'toggle', ['a', 'b', 'c']), ['b']);

  const aligned = alignLayers(layers, ['a', 'b'], 'left');
  assert.equal(aligned.length, 2);
  assert.equal(aligned[0].x, 10);
  assert.equal(aligned[1].x, 10);

  const distributed = distributeLayers(layers, ['a', 'b', 'c'], 'horizontal');
  assert.equal(distributed.length, 3);
  const centers = distributed.map((update, index) => update.x + layers.find(layer => layer.id === update.id).width / 2);
  assert.ok(Math.abs((centers[1] - centers[0]) - (centers[2] - centers[1])) < 1e-9);

  const snapped = moveLayersWithSnap(layers, ['a'], -8, -18, 900, 600, 6);
  assert.equal(snapped.snappedX, true);
  assert.equal(snapped.snappedY, true);
  assert.equal(snapped.updates[0].x, 0);
  assert.equal(snapped.updates[0].y, 0);
});
});
