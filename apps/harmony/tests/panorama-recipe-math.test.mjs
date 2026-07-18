import test, { describe } from 'node:test';
import assert from 'node:assert/strict';
import {
  addPanoramaRecipeControlPoint,
  movePanoramaRecipePairCursor,
  panoramaRecipeMarkerPosition,
  panoramaRecipePairIds,
  panoramaRecipePairLabel,
  removePanoramaRecipeControlPoint,
  selectPanoramaRecipeControlPoint,
  updatePanoramaRecipeControlPoint
} from '../entry/src/main/ets/services/workflow/PanoramaRecipeMath.ts';

describe('panorama recipe math', () => {
test('全景图对游标只在相邻素材范围内移动', () => {
  assert.deepEqual(panoramaRecipePairIds(['a', 'b', 'c'], 8), ['b', 'c']);
  assert.equal(movePanoramaRecipePairCursor(3, 0, 9), 1);
  assert.equal(movePanoramaRecipePairCursor(1, 4, -1), 0);
  assert.equal(panoramaRecipePairLabel([
    { assetId: 'a', displayName: '左图' },
    { assetId: 'b', displayName: '右图' }
  ], ['a', 'b'], 0), '左图 ↔ 右图');
});

test('新增控制点交错放置且选中新点', () => {
  const first = addPanoramaRecipeControlPoint([], ['a', 'b'], 'point-1');
  assert.ok(first);
  assert.equal(first.selectedIndex, 0);
  assert.equal(first.points[0].referenceY, 0.32);
  const second = addPanoramaRecipeControlPoint(first.points, ['a', 'b'], 'point-2');
  assert.ok(second);
  assert.equal(second.points[1].referenceY, 0.68);
});

test('控制点更新返回新数组并钳制归一化坐标', () => {
  const state = addPanoramaRecipeControlPoint([], ['a', 'b'], 'point-1');
  assert.ok(state);
  const updated = updatePanoramaRecipeControlPoint(state.points, 0, 'currentX', 1.8);
  assert.notEqual(updated, state.points);
  assert.equal(updated[0].currentX, 1);
  assert.equal(state.points[0].currentX, 0.28);
  assert.equal(panoramaRecipeMarkerPosition(0.5, 220, 12), 104);
});

test('控制点选择和删除始终保持有效索引', () => {
  const first = addPanoramaRecipeControlPoint([], ['a', 'b'], 'point-1');
  assert.ok(first);
  const second = addPanoramaRecipeControlPoint(first.points, ['a', 'b'], 'point-2');
  assert.ok(second);
  assert.equal(selectPanoramaRecipeControlPoint(2, 0, -1), 0);
  const removed = removePanoramaRecipeControlPoint(second.points, 1);
  assert.equal(removed.points.length, 1);
  assert.equal(removed.selectedIndex, 0);
  const empty = removePanoramaRecipeControlPoint(removed.points, 0);
  assert.equal(empty.selectedIndex, -1);
});
});
