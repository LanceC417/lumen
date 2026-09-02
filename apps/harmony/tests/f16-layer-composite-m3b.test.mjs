import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import {
  F16_LAYER_COMPOSITE_VERSION,
  compositeF16LayerTilesReference
} from '../entry/src/main/ets/services/render/F16LayerCompositeMath.ts';
import { floatToHalf, halfToFloat } from
  '../entry/src/main/ets/services/render/WorkingColorSpaceMath.ts';

function layerPattern(width, height, seed) {
  const pixels = new Uint16Array(width * height * 4);
  for (let y = 0; y < height; y += 1) for (let x = 0; x < width; x += 1) {
    const offset = (y * width + x) * 4;
    pixels[offset] = floatToHalf(-0.08 + ((x * 7 + y * 3 + seed) % 29) / 9);
    pixels[offset + 1] = floatToHalf(((x * 5 + y * 11 + seed) % 31) / 13);
    pixels[offset + 2] = floatToHalf(((x * 13 + y * 2 + seed) % 37) / 7);
    pixels[offset + 3] = floatToHalf((x + y + seed) % 17 === 0 ? 0 :
      ((x * 3 + y + seed) % 7 === 0 ? 0.375 : 1));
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

describe('M3B Float32 layer tile composition', () => {
  test('normal source-over, mask and clipping are tile-independent bit for bit', () => {
    assert.equal(F16_LAYER_COMPOSITE_VERSION, 'F16_NORMAL_SOURCE_OVER_V1');
    const width = 61, height = 47;
    const first = layerPattern(width, height, 3);
    const second = layerPattern(width, height, 9);
    const third = layerPattern(width, height, 15);
    const mask = Uint8Array.from({ length: width * height }, (_, index) =>
      (index * 29 + Math.floor(index / width) * 17) % 256);
    const clipping = new Uint16Array(width * height);
    for (let index = 0; index < clipping.length; index += 1) {
      clipping[index] = floatToHalf(halfToFloat(first[index * 4 + 3]));
    }
    const layers = [
      { pixels: first, opacity: 0.73, blendMode: 'normal' },
      { pixels: second, opacity: 0.62, blendMode: 'normal', maskCoverage: mask,
        maskInverted: true, maskDensity: 0.81, clippingBaseAlpha: clipping },
      { pixels: third, opacity: 0.44, blendMode: 'normal' }
    ];
    const expected = compositeF16LayerTilesReference(layers, width, height);
    const actual = new Uint16Array(expected.length);
    for (let y = 0; y < height; y += 11) for (let x = 0; x < width; x += 13) {
      const rect = { x, y, width: Math.min(13, width - x), height: Math.min(11, height - y) };
      const tileLayers = layers.map(layer => ({
        ...layer,
        pixels: extract(layer.pixels, width, rect, 4, Uint16Array),
        maskCoverage: layer.maskCoverage === undefined ? undefined :
          extract(layer.maskCoverage, width, rect, 1, Uint8Array),
        clippingBaseAlpha: layer.clippingBaseAlpha === undefined ? undefined :
          extract(layer.clippingBaseAlpha, width, rect, 1, Uint16Array)
      }));
      const tile = compositeF16LayerTilesReference(tileLayers, rect.width, rect.height);
      write(actual, width, rect, tile, 4);
    }
    assert.deepEqual(actual, expected);
  });

  test('straight-alpha source-over preserves finite negative/superwhite and ignores hidden RGB', () => {
    const bottom = Uint16Array.from([-2, 4, 8, 0.5], floatToHalf);
    const top = Uint16Array.from([6, -1, 2, 0.25], floatToHalf);
    const output = compositeF16LayerTilesReference([
      { pixels: bottom, opacity: 1, blendMode: 'normal' },
      { pixels: top, opacity: 1, blendMode: 'normal' }
    ], 1, 1);
    const alpha = 0.25 + 0.5 * 0.75;
    assert.equal(halfToFloat(output[3]), halfToFloat(floatToHalf(alpha)));
    for (let channel = 0; channel < 3; channel += 1) {
      const expected = ([6, -1, 2][channel] * 0.25 + [-2, 4, 8][channel] * 0.5 * 0.75) / alpha;
      assert.equal(halfToFloat(output[channel]), halfToFloat(floatToHalf(expected)));
    }
    const hidden = Uint16Array.from([65504, -65504, 12, 0], floatToHalf);
    const visible = Uint16Array.from([0.2, 0.3, 0.4, 1], floatToHalf);
    assert.deepEqual(compositeF16LayerTilesReference([
      { pixels: hidden, opacity: 1, blendMode: 'normal' },
      { pixels: visible, opacity: 1, blendMode: 'normal' }
    ], 1, 1), visible);

    const tinyAlpha = halfToFloat(floatToHalf(0.0000005));
    const tinyBottom = Uint16Array.from([1, 0, 0, tinyAlpha], floatToHalf);
    const tinyTop = Uint16Array.from([0, 0, 1, tinyAlpha], floatToHalf);
    const tinyOutput = compositeF16LayerTilesReference([
      { pixels: tinyBottom, opacity: 1, blendMode: 'normal' },
      { pixels: tinyTop, opacity: 1, blendMode: 'normal' }
    ], 1, 1);
    const tinyOutputAlpha = tinyAlpha + tinyAlpha * (1 - tinyAlpha);
    assert.equal(halfToFloat(tinyOutput[3]), halfToFloat(floatToHalf(tinyOutputAlpha)));
    assert.equal(halfToFloat(tinyOutput[0]), halfToFloat(floatToHalf(
      tinyAlpha * (1 - tinyAlpha) / tinyOutputAlpha)));
    assert.equal(halfToFloat(tinyOutput[2]), halfToFloat(floatToHalf(tinyAlpha / tinyOutputAlpha)));
  });

  test('creative bounded-domain modes and malformed coverage fail closed', () => {
    const pixel = Uint16Array.from([0.2, 0.3, 0.4, 1], floatToHalf);
    for (const mode of ['screen', 'multiply', 'overlay', 'hard-light', 'soft-light', 'color', 'luminosity']) {
      assert.throws(() => compositeF16LayerTilesReference([
        { pixels: pixel, opacity: 1, blendMode: mode }
      ], 1, 1), /显式工作域适配器/);
    }
    assert.throws(() => compositeF16LayerTilesReference([
      { pixels: pixel, opacity: 1.1, blendMode: 'normal' }
    ], 1, 1), /合同无效/);
    assert.throws(() => compositeF16LayerTilesReference([
      { pixels: pixel, opacity: 1, blendMode: 'normal', maskCoverage: new Uint8Array(2) }
    ], 1, 1), /合同无效/);
  });
});
