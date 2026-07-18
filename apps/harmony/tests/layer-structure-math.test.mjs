import assert from 'node:assert/strict';
import {
  ADJUSTMENT_LAYER_TYPE,
  buildLayerDisplayEntries,
  buildLayerHierarchy,
  collectEffectivelyVisibleLayerIndexes,
  collectVisibleRenderableLayerIndexes,
  countDirectLayerChildren,
  findLayerSiblingSwap,
  GROUP_LAYER_TYPE,
  layerDisplayDepth,
  mixAdjustedChannel,
  resolveAdjustmentCoverage,
  wouldCreateLayerGroupCycle
} from '../entry/src/main/ets/services/editor/LayerStructureMath.ts';
import test, { describe } from 'node:test';

describe('layer structure math', () => {
test('layer structure math 模块行为保持稳定', () => {
  const legacyFlat = [
    { id: 'background', type: '背景', visible: true },
    { id: 'photo', type: '图片', visible: true },
    { id: 'hidden', type: '图片', visible: false }
  ];
  const legacyHierarchy = buildLayerHierarchy(legacyFlat);
  assert.equal(legacyHierarchy.valid, true);
  assert.deepEqual(legacyHierarchy.roots.map((node) => node.layerIndex), [0, 1, 2]);
  assert.deepEqual(collectEffectivelyVisibleLayerIndexes(legacyFlat, legacyHierarchy), [0, 1]);

  // 扁平数组底到顶不变，parentGroupId 只改变合成层级。
  const grouped = [
    { id: 'base', type: '图片', visible: true },
    { id: 'group', type: GROUP_LAYER_TYPE, visible: true },
    { id: 'inside-a', type: '图片', visible: true, parentGroupId: 'group' },
    { id: 'inside-adjust', type: ADJUSTMENT_LAYER_TYPE, visible: true, parentGroupId: 'group' },
    { id: 'inside-hidden', type: '图片', visible: false, parentGroupId: 'group' },
    { id: 'top', type: '图片', visible: true }
  ];
  const groupedHierarchy = buildLayerHierarchy(grouped);
  assert.equal(groupedHierarchy.valid, true);
  assert.deepEqual(groupedHierarchy.roots.map((node) => node.layerIndex), [0, 1, 5]);
  assert.deepEqual(groupedHierarchy.nodesById.get('group').children.map((node) => node.layerIndex), [2, 3, 4]);
  assert.deepEqual(collectEffectivelyVisibleLayerIndexes(grouped, groupedHierarchy), [0, 1, 2, 3, 5]);
  assert.deepEqual(buildLayerDisplayEntries(grouped), [
    { layerIndex: 5, depth: 0 },
    { layerIndex: 1, depth: 0 },
    { layerIndex: 4, depth: 1 },
    { layerIndex: 3, depth: 1 },
    { layerIndex: 2, depth: 1 },
    { layerIndex: 0, depth: 0 }
  ]);
  assert.equal(layerDisplayDepth(grouped, 'inside-a'), 1);
  assert.equal(countDirectLayerChildren(grouped, 'group'), 3);
  assert.deepEqual(collectVisibleRenderableLayerIndexes(grouped), [0, 2, 5]);

  const collapsedGroup = grouped.map((layer) => ({ ...layer }));
  collapsedGroup[1].groupCollapsed = true;
  assert.deepEqual(buildLayerDisplayEntries(collapsedGroup), [
    { layerIndex: 5, depth: 0 }, { layerIndex: 1, depth: 0 }, { layerIndex: 0, depth: 0 }
  ]);

  const hiddenGroup = grouped.map((layer) => ({ ...layer }));
  hiddenGroup[1].visible = false;
  // 组隐藏必须连带子树失效，子图层自身 visible=true 也不能泄漏到导出。
  assert.deepEqual(collectEffectivelyVisibleLayerIndexes(hiddenGroup), [0, 5]);

  assert.equal(buildLayerHierarchy([
    { id: 'child', type: '图片', visible: true, parentGroupId: 'missing' }
  ]).valid, false);
  assert.equal(buildLayerHierarchy([
    { id: 'photo', type: '图片', visible: true },
    { id: 'child', type: '图片', visible: true, parentGroupId: 'photo' }
  ]).valid, false);
  const cyclic = [
    { id: 'a', type: GROUP_LAYER_TYPE, visible: true, parentGroupId: 'b' },
    { id: 'b', type: GROUP_LAYER_TYPE, visible: true, parentGroupId: 'a' }
  ];
  assert.equal(buildLayerHierarchy(cyclic).valid, false);
  assert.equal(wouldCreateLayerGroupCycle(grouped, 'group', 'group'), true);

  // 排序只交换同父兄弟：组内 inside-a 上移到 inside-adjust，不会和根层 top 交换。
  assert.deepEqual(findLayerSiblingSwap(grouped, 'inside-a', 'up'), { sourceIndex: 2, targetIndex: 3 });
  assert.deepEqual(findLayerSiblingSwap(grouped, 'inside-adjust', 'up'), { sourceIndex: 3, targetIndex: 4 });
  assert.deepEqual(findLayerSiblingSwap(grouped, 'inside-hidden', 'up'), { sourceIndex: -1, targetIndex: -1 });
  assert.deepEqual(findLayerSiblingSwap(grouped, 'group', 'up'), { sourceIndex: 1, targetIndex: 5 });
  assert.deepEqual(findLayerSiblingSwap(grouped, 'group', 'down'), { sourceIndex: 1, targetIndex: 0 });

  // 调整图层的蒙版和不透明度相乘，对颜色做可预期的线性插值。
  assert.equal(resolveAdjustmentCoverage(1, 255), 1);
  assert.equal(resolveAdjustmentCoverage(0.5, 128), 0.5 * 128 / 255);
  assert.equal(resolveAdjustmentCoverage(2, 512), 1);
  assert.equal(resolveAdjustmentCoverage(-1, 255), 0);
  assert.equal(mixAdjustedChannel(20, 220, 0), 20);
  assert.equal(mixAdjustedChannel(20, 220, 0.5), 120);
  assert.equal(mixAdjustedChannel(20, 220, 1), 220);
});
});
