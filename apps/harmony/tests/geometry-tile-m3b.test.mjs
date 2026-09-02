import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import {
  GEOMETRY_TILE_MAPPING_VERSION,
  planGeometryMaskTileSource,
  planGeometryOutputTile,
  transformMaskCoverage,
  transformMaskCoverageTile,
  transformRgba8888,
  transformRgba8888Tile
} from '../entry/src/main/ets/services/render/GeometryMath.ts';

function rgbaPattern(width, height) {
  const pixels = new Uint8Array(width * height * 4);
  for (let y = 0; y < height; y += 1) {
    for (let x = 0; x < width; x += 1) {
      const offset = (y * width + x) * 4;
      pixels[offset] = (x * 17 + y * 3) % 256;
      pixels[offset + 1] = (x * 5 + y * 19) % 256;
      pixels[offset + 2] = (x * 11 + y * 13) % 256;
      pixels[offset + 3] = (x + y) % 13 === 0 ? 0 : ((x * 3 + y) % 9 === 0 ? 128 : 255);
    }
  }
  return pixels;
}

function maskPattern(width, height) {
  return Uint8Array.from({ length: width * height }, (_, index) => {
    const x = index % width;
    const y = Math.floor(index / width);
    return (x * 23 + y * 31) % 256;
  });
}

function extract(source, sourceWidth, rect, channels) {
  const result = new Uint8Array(rect.width * rect.height * channels);
  for (let y = 0; y < rect.height; y += 1) {
    const start = ((rect.y + y) * sourceWidth + rect.x) * channels;
    result.set(source.subarray(start, start + rect.width * channels), y * rect.width * channels);
  }
  return result;
}

function write(destination, destinationWidth, rect, source, channels) {
  for (let y = 0; y < rect.height; y += 1) {
    const target = ((rect.y + y) * destinationWidth + rect.x) * channels;
    const start = y * rect.width * channels;
    destination.set(source.subarray(start, start + rect.width * channels), target);
  }
}

const geometry = {
  lens: { k1: 0.19, k2: -0.08, k3: 0.025, p1: 0.018, p2: -0.013 },
  chromaticAberration: { redScale: 1.012, blueScale: 0.989 },
  vignette: { amount: 0.28, falloff: 2.4 },
  rotationDegrees: 13,
  horizonDegrees: -2.5,
  verticalPerspective: 0.16,
  horizontalPerspective: -0.11,
  scale: 1.07,
  crop: { left: 0.04, top: 0.03, right: 0.06, bottom: 0.05 }
};

describe('M3B exact inverse geometry tile bounds', () => {
  test('RGBA and mask tiles share the full-frame inverse map and stitch byte-for-byte', () => {
    const inputWidth = 61, inputHeight = 47;
    const outputWidth = 53, outputHeight = 37;
    const maskWidth = 31, maskHeight = 23;
    const pixels = rgbaPattern(inputWidth, inputHeight);
    const mask = maskPattern(maskWidth, maskHeight);
    const expectedPixels = transformRgba8888(
      pixels, inputWidth, inputHeight, geometry, { width: outputWidth, height: outputHeight }
    ).pixels;
    const expectedMask = transformMaskCoverage(
      mask, maskWidth, maskHeight, inputWidth, inputHeight, geometry,
      { width: outputWidth, height: outputHeight }
    ).coverage;
    const actualPixels = new Uint8Array(expectedPixels.length);
    const actualMask = new Uint8Array(expectedMask.length);
    const sourceWidths = [];
    for (let y = 0; y < outputHeight; y += 11) {
      for (let x = 0; x < outputWidth; x += 13) {
        const output = {
          x, y,
          width: Math.min(13, outputWidth - x),
          height: Math.min(11, outputHeight - y)
        };
        const plan = planGeometryOutputTile(
          inputWidth, inputHeight, outputWidth, outputHeight, output, geometry
        );
        assert.equal(plan.version, GEOMETRY_TILE_MAPPING_VERSION);
        sourceWidths.push(plan.source.width);
        const rgbaSource = extract(pixels, inputWidth, plan.source, 4);
        const rgbaTile = transformRgba8888Tile(rgbaSource, plan);
        write(actualPixels, outputWidth, output, rgbaTile.pixels, 4);

        const maskPlan = planGeometryMaskTileSource(plan, maskWidth, maskHeight);
        const maskSource = extract(mask, maskWidth, maskPlan.source, 1);
        const maskTile = transformMaskCoverageTile(maskSource, maskPlan);
        write(actualMask, outputWidth, output, maskTile.coverage, 1);
      }
    }
    assert.deepEqual(actualPixels, expectedPixels);
    assert.deepEqual(actualMask, expectedMask);
    assert.ok(new Set(sourceWidths).size > 1,
      'perspective/distortion source bounds must be derived per output tile, not a fixed halo');
  });

  test('source bounds include chromatic and bilinear support; malformed plans and buffers fail closed', () => {
    const plan = planGeometryOutputTile(61, 47, 53, 37,
      { x: 39, y: 22, width: 14, height: 15 }, geometry);
    assert.ok(plan.source.width > 0 && plan.source.height > 0);
    assert.ok(plan.source.x + plan.source.width <= plan.inputWidth);
    assert.ok(plan.source.y + plan.source.height <= plan.inputHeight);
    assert.throws(() => transformRgba8888Tile(new Uint8Array(4), plan), /source length/);
    assert.throws(() => planGeometryOutputTile(61, 47, 53, 37,
      { x: 52, y: 36, width: 2, height: 2 }, geometry), /outside/);
    assert.throws(() => planGeometryMaskTileSource({ ...plan, version: 'OLD' }, 31, 23),
      /version/);
  });
});
