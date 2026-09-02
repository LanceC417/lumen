import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import {
  F16_LAYER_COMPOSITE_VERSION,
  compositeF16LayerTilesReference
} from '../entry/src/main/ets/services/render/F16LayerCompositeMath.ts';
import {
  extendedSrgbToLinear,
  floatToHalf,
  halfToFloat,
  linearRec2020ToLinearSrgb,
  linearSrgbToLinearRec2020,
  linearToExtendedSrgb
} from
  '../entry/src/main/ets/services/render/WorkingColorSpaceMath.ts';
import {
  blendLinearRec2020Into,
  F16_BLEND_ADAPTER_VERSION,
  F16_BLEND_MAXIMUM_LINEAR_GAIN,
  F16_BLEND_MODES,
  F16BlendWorkspace
} from '../entry/src/main/ets/services/render/F16BlendMath.ts';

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
  test('all eight modes, mask and clipping are tile-independent bit for bit', () => {
    assert.equal(F16_LAYER_COMPOSITE_VERSION, 'F16_EXTENDED_SRGB_SOURCE_OVER_V2');
    assert.equal(F16_BLEND_ADAPTER_VERSION, 'EXTENDED_SRGB_FINITE_GAIN_V1');
    const width = 61, height = 47;
    const mask = Uint8Array.from({ length: width * height }, (_, index) =>
      (index * 29 + Math.floor(index / width) * 17) % 256);
    const clipping = new Uint16Array(width * height);
    for (let index = 0; index < clipping.length; index += 1) {
      clipping[index] = floatToHalf((index * 13) % 5 === 0 ? 0.375 : 1);
    }
    const layers = F16_BLEND_MODES.map((blendMode, index) => ({
      pixels: layerPattern(width, height, 3 + index * 6),
      opacity: 0.37 + index * 0.07,
      blendMode,
      maskCoverage: index % 3 === 1 ? mask : undefined,
      maskInverted: index % 2 === 1,
      maskDensity: index % 3 === 1 ? 0.81 : undefined,
      clippingBaseAlpha: index === 6 ? clipping : undefined
    }));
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

  test('bounded encoded-sRGB semantics stay identical to the legacy eight-mode equations', () => {
    const destinationEncoded = [0.23, 0.61, 0.82];
    const sourceEncoded = [0.76, 0.34, 0.15];
    const destination = linearSrgbToLinearRec2020(...destinationEncoded.map(extendedSrgbToLinear));
    const source = linearSrgbToLinearRec2020(...sourceEncoded.map(extendedSrgbToLinear));
    const workspace = new F16BlendWorkspace();
    const result = [0, 0, 0];
    for (const mode of F16_BLEND_MODES) {
      blendLinearRec2020Into(...destination, ...source, mode, result, workspace);
      const linearSrgb = linearRec2020ToLinearSrgb(...result);
      const actual = linearSrgb.map(linearToExtendedSrgb);
      const expected = legacyBlend(destinationEncoded, sourceEncoded, mode);
      for (let channel = 0; channel < 3; channel += 1) {
        assert.ok(Math.abs(actual[channel] - expected[channel]) <= 2e-14,
          `${mode} channel ${channel}: ${actual[channel]} vs ${expected[channel]}`);
      }
    }
    for (const probe of [
      { mode: 'overlay', destination: [127 / 255, 128 / 255, 0.5], source: [0.17, 0.83, 0.41] },
      { mode: 'hard-light', destination: [0.17, 0.83, 0.41], source: [127 / 255, 128 / 255, 0.5] }
    ]) {
      const probeDestination = linearSrgbToLinearRec2020(
        ...probe.destination.map(extendedSrgbToLinear)
      );
      const probeSource = linearSrgbToLinearRec2020(...probe.source.map(extendedSrgbToLinear));
      blendLinearRec2020Into(
        ...probeDestination, ...probeSource, probe.mode, result, workspace
      );
      const actual = linearRec2020ToLinearSrgb(...result).map(linearToExtendedSrgb);
      const expected = legacyBlend(probe.destination, probe.source, probe.mode);
      for (let channel = 0; channel < 3; channel += 1) {
        assert.ok(Math.abs(actual[channel] - expected[channel]) <= 2e-14,
          `${probe.mode} byte branch ${channel}`);
      }
    }
  });

  test('negative and superwhite creative blends remain finite with bounded gain', () => {
    const workspace = new F16BlendWorkspace();
    const result = [0, 0, 0];
    const values = [-4, -1, 0, 0.5, 1, 2, 4, 8, 32, 200];
    for (const mode of F16_BLEND_MODES) for (const destination of values) for (const source of values) {
      blendLinearRec2020Into(destination, destination, destination, source, source, source,
        mode, result, workspace);
      const bound = F16_BLEND_MAXIMUM_LINEAR_GAIN *
        Math.max(1, Math.abs(destination), Math.abs(source));
      for (const value of result) {
        assert.equal(Number.isFinite(value), true, `${mode} ${destination}/${source}`);
        assert.ok(Math.abs(value) <= bound, `${mode} unbounded: ${value} > ${bound}`);
      }
    }
    blendLinearRec2020Into(8, 8, 8, 1, 1, 1, 'multiply', result, workspace);
    assert.ok(result.every(value => Math.abs(value - 8) <= 2e-12), 'multiply unit neutral');
    const encodedMidpoint = extendedSrgbToLinear(0.5);
    for (const mode of ['overlay', 'hard-light']) {
      blendLinearRec2020Into(8, 8, 8, encodedMidpoint, encodedMidpoint, encodedMidpoint,
        mode, result, workspace);
      assert.ok(result.every(value => Math.abs(value - 8) <= 2e-12), `${mode} midpoint neutral`);
    }
    blendLinearRec2020Into(8, 8, 8, 0, 0, 0, 'screen', result, workspace);
    assert.ok(result.every(value => Math.abs(value - 8) <= 2e-12), 'screen zero neutral');
  });

  test('unknown modes and malformed coverage fail closed', () => {
    const pixel = Uint16Array.from([0.2, 0.3, 0.4, 1], floatToHalf);
    assert.throws(() => compositeF16LayerTilesReference([
      { pixels: pixel, opacity: 1, blendMode: 'difference' }
    ], 1, 1), /不支持的图层混合模式/);
    assert.throws(() => compositeF16LayerTilesReference([
      { pixels: pixel, opacity: 1.1, blendMode: 'normal' }
    ], 1, 1), /合同无效/);
    assert.throws(() => compositeF16LayerTilesReference([
      { pixels: pixel, opacity: 1, blendMode: 'normal', maskCoverage: new Uint8Array(2) }
    ], 1, 1), /合同无效/);
  });
});

function legacyBlend(destination, source, mode) {
  if (mode === 'normal') return source.slice();
  if (mode === 'color') return setLum(source, lum(destination));
  if (mode === 'luminosity') return setLum(destination, lum(source));
  return destination.map((value, channel) => legacyBlendChannel(value, source[channel], mode));
}

function legacyBlendChannel(destination, source, mode) {
  if (mode === 'multiply') return destination * source;
  if (mode === 'screen') return 1 - (1 - destination) * (1 - source);
  if (mode === 'overlay') return destination < 0.5
    ? 2 * destination * source : 1 - 2 * (1 - destination) * (1 - source);
  if (mode === 'hard-light') return source < 0.5
    ? 2 * destination * source : 1 - 2 * (1 - destination) * (1 - source);
  if (source <= 0.5) return destination - (1 - 2 * source) * destination * (1 - destination);
  const curve = destination <= 0.25
    ? ((16 * destination - 12) * destination + 4) * destination : Math.sqrt(destination);
  return destination + (2 * source - 1) * (curve - destination);
}

function lum(color) {
  return color[0] * 0.3 + color[1] * 0.59 + color[2] * 0.11;
}

function setLum(color, target) {
  const difference = target - lum(color);
  return clipColor(color.map(value => value + difference));
}

function clipColor(color) {
  const lightness = lum(color);
  const minimum = Math.min(...color);
  const maximum = Math.max(...color);
  const result = color.slice();
  if (minimum < 0 && lightness !== minimum) {
    for (let channel = 0; channel < 3; channel += 1) {
      result[channel] = lightness + (result[channel] - lightness) * lightness /
        (lightness - minimum);
    }
  }
  if (maximum > 1 && maximum !== lightness) {
    for (let channel = 0; channel < 3; channel += 1) {
      result[channel] = lightness + (result[channel] - lightness) * (1 - lightness) /
        (maximum - lightness);
    }
  }
  return result.map(value => Math.max(0, Math.min(1, value)));
}
