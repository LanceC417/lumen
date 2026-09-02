import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import {
  planGeometryOutputTile,
  transformRgbaF16,
  transformRgbaF16Tile
} from '../entry/src/main/ets/services/render/GeometryMath.ts';
import {
  floatToHalf,
  halfToFloat
} from '../entry/src/main/ets/services/render/WorkingColorSpaceMath.ts';

const geometry = {
  lens: { k1: 0.18, k2: -0.07, k3: 0.02, p1: 0.015, p2: -0.012 },
  chromaticAberration: { redScale: 1.004, blueScale: 0.996 },
  vignette: { amount: 0.22, falloff: 2.2 },
  rotationDegrees: 11,
  horizonDegrees: -2,
  verticalPerspective: 0.14,
  horizontalPerspective: -0.09,
  scale: 1.05
};

function pattern(width, height) {
  const pixels = new Uint16Array(width * height * 4);
  for (let y = 0; y < height; y += 1) {
    for (let x = 0; x < width; x += 1) {
      const offset = (y * width + x) * 4;
      const alpha = (x + y) % 17 === 0 ? 0 : ((x * 3 + y) % 11 === 0 ? 0.42 : 1);
      pixels[offset] = floatToHalf(alpha === 0 ? 31 : -0.25 + x / 7);
      pixels[offset + 1] = floatToHalf(alpha === 0 ? -12 : 0.03 + y / 8);
      pixels[offset + 2] = floatToHalf(alpha === 0 ? 8 : 4.2 - (x + y) / 19);
      pixels[offset + 3] = floatToHalf(alpha);
    }
  }
  return pixels;
}

function extract(source, sourceWidth, rect) {
  const result = new Uint16Array(rect.width * rect.height * 4);
  for (let y = 0; y < rect.height; y += 1) {
    const start = ((rect.y + y) * sourceWidth + rect.x) * 4;
    result.set(source.subarray(start, start + rect.width * 4), y * rect.width * 4);
  }
  return result;
}

function write(destination, destinationWidth, rect, source) {
  for (let y = 0; y < rect.height; y += 1) {
    const target = ((rect.y + y) * destinationWidth + rect.x) * 4;
    const start = y * rect.width * 4;
    destination.set(source.subarray(start, start + rect.width * 4), target);
  }
}

describe('M3B F16 dynamic inverse geometry tiles', () => {
  test('regional F16 geometry stitches bit-for-bit with the full-frame reference', () => {
    const inputWidth = 73, inputHeight = 51;
    const outputWidth = 67, outputHeight = 45;
    const source = pattern(inputWidth, inputHeight);
    const expected = transformRgbaF16(
      source, inputWidth, inputHeight, geometry, { width: outputWidth, height: outputHeight }
    ).pixels;
    const actual = new Uint16Array(expected.length);
    const sourceRects = [];
    for (let y = 0; y < outputHeight; y += 9) {
      for (let x = 0; x < outputWidth; x += 13) {
        const output = { x, y, width: Math.min(13, outputWidth - x), height: Math.min(9, outputHeight - y) };
        const plan = planGeometryOutputTile(
          inputWidth, inputHeight, outputWidth, outputHeight, output, geometry
        );
        sourceRects.push(`${plan.source.x},${plan.source.y},${plan.source.width},${plan.source.height}`);
        const tile = transformRgbaF16Tile(extract(source, inputWidth, plan.source), plan);
        write(actual, outputWidth, output, tile.pixels);
      }
    }
    assert.deepEqual(actual, expected);
    assert.ok(new Set(sourceRects).size > 4, 'source rect must be derived from each inverse-mapped tile');
  });

  test('transparent hidden RGB cannot leak and malformed alpha fails closed', () => {
    const transparent = new Uint16Array([
      floatToHalf(100), floatToHalf(-50), floatToHalf(20), floatToHalf(0)
    ]);
    const result = transformRgbaF16(transparent, 1, 1);
    assert.deepEqual(Array.from(result.pixels, halfToFloat), [0, 0, 0, 0]);

    const malformed = new Uint16Array(transparent);
    malformed[3] = floatToHalf(1.5);
    assert.throws(() => transformRgbaF16(malformed, 1, 1), /alpha/);
    malformed[3] = 0x7e00;
    assert.throws(() => transformRgbaF16(malformed, 1, 1), /Inf or NaN/);
  });
});
