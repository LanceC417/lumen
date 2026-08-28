import assert from 'node:assert/strict';
import test, { describe } from 'node:test';
import {
  createAdjustmentTilePlan,
  normalizedPriorityRegion
} from '../entry/src/main/ets/services/render/AdjustmentTileMath.ts';

describe('adjustment tile scheduling', () => {
  test('完整覆盖一次并优先处理当前视口', () => {
    const width = 513;
    const height = 287;
    const region = normalizedPriorityRegion(width, height, 0.82, 0.22, 0.4);
    const tiles = createAdjustmentTilePlan(width, height, 96, region);
    assert.ok(tiles.length > 1);

    const visits = new Uint8Array(width * height);
    for (const tile of tiles) {
      assert.ok(tile.width > 0 && tile.height > 0);
      for (let y = tile.y; y < tile.y + tile.height; y += 1) {
        for (let x = tile.x; x < tile.x + tile.width; x += 1) {
          visits[y * width + x] += 1;
        }
      }
    }
    for (const count of visits) assert.equal(count, 1, 'each pixel must belong to exactly one tile');

    const first = tiles[0];
    const intersects = first.x < region.x + region.width && first.x + first.width > region.x &&
      first.y < region.y + region.height && first.y + first.height > region.y;
    assert.equal(intersects, true, 'the first tile must intersect the current viewport ROI');
    for (let index = 1; index < tiles.length; index += 1) {
      assert.ok(tiles[index].priority >= tiles[index - 1].priority,
        'tile priority must be deterministic and monotonic');
    }
  });

  test('非法尺寸安全返回空计划', () => {
    assert.deepEqual(createAdjustmentTilePlan(0, 20), []);
    assert.deepEqual(createAdjustmentTilePlan(20.5, 20), []);
  });
});
