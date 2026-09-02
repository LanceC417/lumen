import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import {
  F16_EXIF_ORIENTATION_VERSION,
  mapOrientedExifPixelToStored,
  orientRgbaF16Region,
  orientedExifSize,
  planExifOrientedRegion
} from '../entry/src/main/ets/services/render/ExifOrientationMath.ts';

function storedPixels(width, height) {
  const pixels = new Uint16Array(width * height * 4);
  for (let index = 0; index < width * height; index += 1) {
    pixels[index * 4] = index;
    pixels[index * 4 + 1] = index + 100;
    pixels[index * 4 + 2] = index + 200;
    pixels[index * 4 + 3] = 0x3c00;
  }
  return pixels;
}

function ids(pixels) {
  const values = [];
  for (let offset = 0; offset < pixels.length; offset += 4) values.push(pixels[offset]);
  return values;
}

function cropStored(full, width, rect) {
  const result = new Uint16Array(rect.width * rect.height * 4);
  for (let y = 0; y < rect.height; y += 1) {
    const from = ((rect.y + y) * width + rect.x) * 4;
    result.set(full.subarray(from, from + rect.width * 4), y * rect.width * 4);
  }
  return result;
}

describe('M4 EXIF-oriented F16 regional decode', () => {
  test('orientations 1/3/6/8 produce the independently expected visual grid', () => {
    const source = storedPixels(4, 3);
    const expected = new Map([
      [1, [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]],
      [3, [11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0]],
      [6, [8, 4, 0, 9, 5, 1, 10, 6, 2, 11, 7, 3]],
      [8, [3, 7, 11, 2, 6, 10, 1, 5, 9, 0, 4, 8]]
    ]);
    for (const orientation of [1, 3, 6, 8]) {
      const size = orientedExifSize(4, 3, orientation);
      const plan = planExifOrientedRegion(4, 3, orientation,
        { x: 0, y: 0, width: size.width, height: size.height });
      assert.equal(plan.version, F16_EXIF_ORIENTATION_VERSION);
      assert.deepEqual(ids(orientRgbaF16Region(source, plan)), expected.get(orientation));
    }
  });

  test('arbitrary non-square oriented tiles decode only their exact stored rectangle', () => {
    const full = storedPixels(7, 5);
    for (const orientation of [1, 3, 6, 8]) {
      const size = orientedExifSize(7, 5, orientation);
      const wholePlan = planExifOrientedRegion(7, 5, orientation,
        { x: 0, y: 0, width: size.width, height: size.height });
      const whole = orientRgbaF16Region(full, wholePlan);
      const tile = { x: 1, y: 1, width: size.width - 2, height: Math.min(3, size.height - 1) };
      const tilePlan = planExifOrientedRegion(7, 5, orientation, tile);
      const decoded = cropStored(full, 7, tilePlan.stored);
      const actual = orientRgbaF16Region(decoded, tilePlan);
      const expected = new Uint16Array(tile.width * tile.height * 4);
      for (let y = 0; y < tile.height; y += 1) {
        const from = ((tile.y + y) * size.width + tile.x) * 4;
        expected.set(whole.subarray(from, from + tile.width * 4), y * tile.width * 4);
      }
      assert.deepEqual(actual, expected, `orientation ${orientation}`);
    }
  });

  test('mapped corners stay in storage bounds and mirrored EXIF values fail closed', () => {
    for (const orientation of [1, 3, 6, 8]) {
      const size = orientedExifSize(17, 11, orientation);
      for (const [x, y] of [[0, 0], [size.width - 1, 0],
        [0, size.height - 1], [size.width - 1, size.height - 1]]) {
        const mapped = mapOrientedExifPixelToStored(x, y, 17, 11, orientation);
        assert.ok(mapped.x >= 0 && mapped.x < 17 && mapped.y >= 0 && mapped.y < 11);
      }
    }
    for (const orientation of [2, 4, 5, 7]) {
      assert.throws(() => orientedExifSize(17, 11, orientation), /镜像方向继续失败关闭/);
    }
  });
});
