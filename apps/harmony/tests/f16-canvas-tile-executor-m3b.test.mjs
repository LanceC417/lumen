import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { describe, test } from 'node:test';
import {
  F16_CANVAS_TILE_EXECUTOR_VERSION,
  renderF16CanvasOutputTileReference
} from '../entry/src/main/ets/services/render/F16CanvasTileExecutorMath.ts';
import { F16_BLEND_MODES } from
  '../entry/src/main/ets/services/render/F16BlendMath.ts';
import { floatToHalf } from
  '../entry/src/main/ets/services/render/WorkingColorSpaceMath.ts';

function layerPattern(width, height, seed) {
  const pixels = new Uint16Array(width * height * 4);
  for (let y = 0; y < height; y += 1) for (let x = 0; x < width; x += 1) {
    const offset = (y * width + x) * 4;
    pixels[offset] = floatToHalf(-0.04 + ((x * 7 + y * 3 + seed) % 23) / 11);
    pixels[offset + 1] = floatToHalf(((x * 5 + y * 11 + seed) % 29) / 17);
    pixels[offset + 2] = floatToHalf(((x * 13 + y * 2 + seed) % 31) / 9);
    pixels[offset + 3] = floatToHalf((x * 3 + y + seed) % 13 === 0 ? 0.25 : 1);
  }
  return pixels;
}

function extract(source, sourceWidth, rect, channels, Constructor) {
  const result = new Constructor(rect.width * rect.height * channels);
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

describe('M3B shared F16 canvas output-tile execution core', () => {
  test('all eight blend modes map full-frame and non-divisible tiles to identical output bytes', () => {
    assert.equal(F16_CANVAS_TILE_EXECUTOR_VERSION, 'F16_CANVAS_TILE_OUTPUT_V1');
    const width = 47, height = 35;
    const mask = Uint8Array.from({ length: width * height }, (_, index) => (index * 37) % 256);
    const layers = F16_BLEND_MODES.map((blendMode, index) => ({
      pixels: layerPattern(width, height, index * 5 + 1),
      opacity: 0.35 + index * 0.08,
      blendMode,
      maskCoverage: index % 3 === 0 ? mask : undefined,
      maskDensity: index % 3 === 0 ? 0.72 : undefined,
      maskInverted: index % 2 === 0
    }));
    const policy = { reference: 'DISPLAY_REFERRED', recipePeakGain: 3.25 };
    for (const target of ['SRGB_D65', 'DISPLAY_P3_D65']) {
      const expected = renderF16CanvasOutputTileReference(
        layers, width, height, target, policy
      );
      assert.equal(expected.target, target);
      assert.equal(expected.executorVersion, F16_CANVAS_TILE_EXECUTOR_VERSION);
      assert.match(expected.compositeVersion, /SOURCE_OVER_V2/);
      assert.match(expected.blendAdapterVersion, /FINITE_GAIN_V1/);
      assert.match(expected.outputMappingVersion, /OKLAB_CHROMA_SHOULDER_V3/);
      const actual = new Uint8Array(expected.pixels.length);
      for (let y = 0; y < height; y += 11) for (let x = 0; x < width; x += 13) {
        const rect = { x, y, width: Math.min(13, width - x), height: Math.min(11, height - y) };
        const tileLayers = layers.map(layer => ({
          ...layer,
          pixels: extract(layer.pixels, width, rect, 4, Uint16Array),
          maskCoverage: layer.maskCoverage === undefined ? undefined :
            extract(layer.maskCoverage, width, rect, 1, Uint8Array)
        }));
        const tile = renderF16CanvasOutputTileReference(
          tileLayers, rect.width, rect.height, target, policy
        );
        write(actual, width, rect, tile.pixels, 4);
      }
      assert.deepEqual(actual, expected.pixels, target);
    }
  });

  test('cancellation is checked before work, between stages and before publication', () => {
    const layers = [{
      pixels: Uint16Array.from([0.2, 0.3, 0.4, 1], floatToHalf),
      opacity: 1,
      blendMode: 'normal'
    }];
    for (const cancelAt of [1, 2, 3]) {
      let checks = 0;
      assert.throws(() => renderF16CanvasOutputTileReference(
        layers, 1, 1, 'SRGB_D65', { reference: 'SCENE_REFERRED', recipePeakGain: 1 },
        () => ++checks >= cancelAt
      ), /已取消/);
      assert.equal(checks, cancelAt);
    }
  });

  test('output mapping consumes Float32 composition without an internal F16 round-trip', () => {
    const source = readFileSync(new URL(
      '../entry/src/main/ets/services/render/F16CanvasTileExecutorMath.ts', import.meta.url
    ), 'utf8');
    assert.match(source, /compositeF16LayerTilesFloat32Reference/);
    assert.doesNotMatch(source, /compositeF16LayerTilesReference\(/);
    assert.ok(source.indexOf('compositeF16LayerTilesFloat32Reference') <
      source.indexOf('mapLinearRec2020RgbaToFiniteOutput'));
  });
});
