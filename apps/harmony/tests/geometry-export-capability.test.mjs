import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import {
  GEOMETRY_MAXIMUM_INPUT_PIXELS,
  planGeometryInputRaster
} from '../entry/src/main/ets/services/render/GeometryMath.ts';

describe('geometry/export capability contract', () => {
  test('24MP remains lossless while 45MP receives a bounded actionable target', () => {
    const withinLimit = planGeometryInputRaster(6000, 4000);
    assert.equal(withinLimit.withinLimit, true);
    assert.equal(withinLimit.width, 6000);
    assert.equal(withinLimit.height, 4000);

    const oversized = planGeometryInputRaster(8256, 5504);
    assert.equal(oversized.withinLimit, false);
    assert.ok(oversized.width * oversized.height <= GEOMETRY_MAXIMUM_INPUT_PIXELS);
    assert.ok(oversized.width < 8256 && oversized.height < 5504);
    assert.ok(Math.abs(oversized.width / oversized.height - 8256 / 5504) < 0.001);
  });

  test('the fitted dimensions never cross the shared geometry edge or pixel limits', () => {
    for (const [width, height] of [[9504, 6336], [32768, 2000], [2000, 32768], [32768, 32768]]) {
      const plan = planGeometryInputRaster(width, height);
      assert.ok(plan.width >= 1 && plan.height >= 1);
      assert.ok(plan.width <= 32768 && plan.height <= 32768);
      assert.ok(plan.width * plan.height <= GEOMETRY_MAXIMUM_INPUT_PIXELS);
    }
  });
});
