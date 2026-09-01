import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import { loadRenderProduction as production } from './helpers/render-production-fixture.mjs';

const normalize = production('services/editor/LayerMaskPlacementMath.ts', 'normalizeLayerMaskPlacement');
const linear = production('services/editor/LayerMaskPlacementMath.ts', 'linearGradientSpecFromPlacement', {
  normalizeLayerMaskPlacement: normalize
});
const radial = production('services/editor/LayerMaskPlacementMath.ts', 'radialGradientSpecFromPlacement', {
  normalizeLayerMaskPlacement: normalize
});
const hasExtent = production('services/editor/LayerMaskPlacementMath.ts', 'layerMaskPlacementHasExtent');

describe('主画布渐变蒙版手柄坐标', () => {
  test('线性渐变把归一化手柄稳定映射到蒙版像素，不受预览尺寸影响', () => {
    const placement = { startX: 0.2, startY: 0.15, endX: 0.8, endY: 0.75 };
    assert.deepEqual(linear(placement, { width: 4000, height: 2000 }, 0.35), {
      startX: 800, startY: 300, endX: 3200, endY: 1500, hardness: 0.35, invert: false
    });
  });

  test('径向渐变用中心和第二手柄分别确定横纵半径', () => {
    assert.deepEqual(radial(
      { startX: 0.5, startY: 0.4, endX: 0.8, endY: 0.9 },
      { width: 1000, height: 600 }, 0.2
    ), {
      centerX: 500, centerY: 240, radiusX: 300.00000000000006, radiusY: 300,
      hardness: 0.2, invert: false
    });
  });

  test('越界坐标与硬度会夹取，短误触不会生成退化渐变', () => {
    const placement = normalize(-1, 0.5, 2, Number.NaN);
    assert.deepEqual(placement, { startX: 0, startY: 0.5, endX: 1, endY: 0 });
    assert.equal(linear(placement, { width: 10, height: 10 }, 8).hardness, 1);
    assert.equal(hasExtent({ startX: 0.5, startY: 0.5, endX: 0.501, endY: 0.501 }, 900, 600), false);
    assert.equal(hasExtent({ startX: 0.2, startY: 0.2, endX: 0.8, endY: 0.8 }, 900, 600), true);
  });
});
