import assert from 'node:assert/strict';
import {
  findVisibleClippingBaseIndex,
  resolveClippedSourceAlpha
} from '../entry/src/main/ets/services/editor/LayerClippingMath.ts';
import test, { describe } from 'node:test';

describe('layer clipping math', () => {
test('layer clipping math 模块行为保持稳定', () => {
  const layers = [
    { id: 'background', type: '背景', visible: true },
    { id: 'base', type: '图片', visible: true },
    { id: 'clip', type: '图片', visible: true },
    { id: 'group-base', type: '图片', visible: true, parentGroupId: 'group' },
    { id: 'group-clip', type: '图片', visible: true, parentGroupId: 'group' }
  ];

  assert.equal(findVisibleClippingBaseIndex(layers, 2), 1);
  assert.equal(findVisibleClippingBaseIndex(layers, 4), 3);
  assert.equal(findVisibleClippingBaseIndex([{ ...layers[0], visible: false }, layers[1]], 1), -1);
  assert.equal(resolveClippedSourceAlpha(255, 255, 1), 255);
  assert.equal(resolveClippedSourceAlpha(255, 128, 0.5), 64);
  assert.equal(resolveClippedSourceAlpha(200, 0, 1), 0);
});
});
