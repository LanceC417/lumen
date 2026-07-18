import assert from 'node:assert/strict';
import {
  normalizeLocalRepairStroke,
  repairRgba8888
} from '../entry/src/main/ets/services/editor/LocalRepairMath.ts';
import test, { describe } from 'node:test';

describe('local repair math', () => {
test('local repair math 模块行为保持稳定', () => {
  function solid(width, height, red, green = red, blue = red) {
    const pixels = new Uint8Array(width * height * 4);
    for (let index = 0; index < width * height; index += 1) {
      const offset = index * 4;
      pixels[offset] = red;
      pixels[offset + 1] = green;
      pixels[offset + 2] = blue;
      pixels[offset + 3] = 255;
    }
    return pixels;
  }

  function pixel(pixels, width, x, y) {
    const offset = (y * width + x) * 4;
    return Array.from(pixels.slice(offset, offset + 4));
  }

  const pattern = solid(9, 7, 0);
  for (let y = 0; y < 7; y += 1) {
    for (let x = 0; x < 9; x += 1) {
      const offset = (y * 9 + x) * 4;
      pattern[offset] = x * 20 + y;
      pattern[offset + 1] = x * 7 + y * 3;
      pattern[offset + 2] = x + y * 19;
    }
  }
  const originalPattern = new Uint8Array(pattern);
  const clone = repairRgba8888(pattern, 9, 7, {
    mode: 'clone',
    points: [{ x: 5, y: 3 }],
    radius: 1,
    hardness: 1,
    opacity: 1,
    sourceOffsetX: -3,
    sourceOffsetY: 0
  });
  assert.deepEqual(pixel(clone.pixels, 9, 5, 3), pixel(pattern, 9, 2, 3));
  assert.deepEqual(pattern, originalPattern, 'repair must never mutate the source buffer');
  assert.ok(clone.affectedPixelCount > 0);
  assert.deepEqual(clone.bounds, { left: 4, top: 2, right: 6, bottom: 4 });

  // 半透明克隆按真实覆盖率混合，而不是只在结束时记录一个操作标签。
  const opacitySource = solid(7, 5, 200);
  for (let y = 0; y < 5; y += 1) {
    const offset = (y * 7) * 4;
    opacitySource[offset] = 20;
    opacitySource[offset + 1] = 30;
    opacitySource[offset + 2] = 40;
  }
  const halfClone = repairRgba8888(opacitySource, 7, 5, {
    mode: 'clone',
    points: [{ x: 4, y: 2 }],
    radius: 1,
    hardness: 1,
    opacity: 0.5,
    sourceOffsetX: -4,
    sourceOffsetY: 0
  });
  assert.deepEqual(pixel(halfClone.pixels, 7, 4, 2), [110, 115, 120, 255]);

  // 硬度为 0 时圆心仍为实心，半径边缘平滑归零。
  const softSource = solid(9, 9, 180);
  for (let y = 0; y < 9; y += 1) {
    for (let x = 0; x < 3; x += 1) {
      softSource[(y * 9 + x) * 4] = 30;
    }
  }
  const softClone = repairRgba8888(softSource, 9, 9, {
    mode: 'clone',
    points: [{ x: 5, y: 4 }],
    radius: 2,
    hardness: 0,
    opacity: 1,
    sourceOffsetX: -4,
    sourceOffsetY: 0
  });
  assert.equal(pixel(softClone.pixels, 9, 5, 4)[0], 30);
  assert.equal(pixel(softClone.pixels, 9, 7, 4)[0], 180);

  // 修复不是简单克隆：保留源区高频纹理，同时让结果匹配目标周围的低频亮度。
  const healSource = solid(11, 7, 180);
  for (let y = 0; y < 7; y += 1) {
    for (let x = 0; x < 5; x += 1) {
      healSource[(y * 11 + x) * 4] = 40;
    }
  }
  healSource[(3 * 11 + 2) * 4] = 80;
  healSource[(3 * 11 + 8) * 4] = 10;
  const healed = repairRgba8888(healSource, 11, 7, {
    mode: 'heal',
    points: [{ x: 8, y: 3 }],
    radius: 1,
    hardness: 1,
    opacity: 1,
    sourceOffsetX: -6,
    sourceOffsetY: 0
  });
  const healedCenter = pixel(healed.pixels, 11, 8, 3)[0];
  assert.ok(healedCenter > 160, `healed tone should follow the target neighborhood, got ${healedCenter}`);
  assert.notEqual(healedCenter, 80, 'heal must not be identical to clone');

  // 源点完全越界时不会把笔刷覆盖范围误报为实际修改范围。
  const outside = repairRgba8888(solid(8, 8, 90), 8, 8, {
    mode: 'clone',
    points: [{ x: 4, y: 4 }],
    radius: 2,
    hardness: 1,
    opacity: 1,
    sourceOffsetX: 100,
    sourceOffsetY: 100
  });
  assert.equal(outside.affectedPixelCount, 0);
  assert.equal(outside.bounds, undefined);

  // 稀疏输入路径会被连续采样，不在两点之间留下断口。
  const pathSource = solid(14, 8, 200);
  for (let x = 0; x < 14; x += 1) {
    pathSource[(1 * 14 + x) * 4] = 25;
  }
  const continuous = repairRgba8888(pathSource, 14, 8, {
    mode: 'clone',
    points: [{ x: 2, y: 5 }, { x: 11, y: 5 }],
    radius: 1.5,
    hardness: 1,
    opacity: 1,
    sourceOffsetX: 0,
    sourceOffsetY: -4
  });
  assert.equal(pixel(continuous.pixels, 14, 7, 5)[0], 25);

  const normalized = normalizeLocalRepairStroke({
    mode: 'heal',
    points: [{ x: 1, y: 1, pressure: 0 }],
    radius: 999,
    hardness: -5,
    opacity: 9,
    sourceOffsetX: 999999,
    sourceOffsetY: -999999
  }, 16, 16);
  assert.equal(normalized.radius, 512);
  assert.equal(normalized.hardness, 0);
  assert.equal(normalized.opacity, 1);
  assert.equal(normalized.points[0].pressure, 0.05);
  assert.equal(normalized.sourceOffsetX, 65536);
  assert.equal(normalized.sourceOffsetY, -65536);

  assert.throws(
    () => repairRgba8888(new Uint8Array(4), 2, 2, {
      mode: 'clone', points: [{ x: 0, y: 0 }], radius: 1, hardness: 1, opacity: 1,
      sourceOffsetX: 0, sourceOffsetY: 0
    }),
    /byte length/
  );
  assert.throws(
    () => repairRgba8888(solid(4, 4, 0), 4, 4, {
      mode: 'invalid', points: [{ x: 0, y: 0 }], radius: 1, hardness: 1, opacity: 1,
      sourceOffsetX: 0, sourceOffsetY: 0
    }),
    /mode/
  );
  assert.throws(
    () => repairRgba8888(solid(48, 24, 0), 48, 24, {
      mode: 'clone', points: [{ x: 2, y: 10 }, { x: 37, y: 10 }], radius: 3, hardness: 1, opacity: 1,
      sourceOffsetX: 0, sourceOffsetY: 0
    }, (completed) => {
      if (completed > 0) {
        throw new Error('cancelled');
      }
    }),
    /cancelled/
  );
});
});
