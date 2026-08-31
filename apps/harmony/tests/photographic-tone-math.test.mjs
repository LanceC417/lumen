import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import {
  applyPhotographicTone,
  createPhotographicToneKernel,
  remapPhotographicLuminance
} from '../entry/src/main/ets/services/render/PhotographicToneMath.ts';
import { srgbToLinearChannel } from '../entry/src/main/ets/services/render/AdjustmentColorMath.ts';

const defaults = {
  exposure: 0, brightness: 0, contrast: 0, highlights: 0, shadows: 0,
  whites: 0, blacks: 0, temperature: 0, tint: 0, vibrance: 0,
  saturation: 0, dehaze: 0
};
const y = (rgb) => rgb[0] * 0.2126 + rgb[1] * 0.7152 + rgb[2] * 0.0722;
const kernel = (overrides = {}) => createPhotographicToneKernel({ ...defaults, ...overrides });
function tone(rgb, overrides = {}) {
  const output = [0, 0, 0];
  applyPhotographicTone(...rgb, kernel(overrides), output);
  return output;
}
const gray = (value) => [value, value, value];
function close(actual, expected, tolerance = 1e-7) {
  assert.ok(Math.abs(actual - expected) <= tolerance, `${actual} != ${expected} (±${tolerance})`);
}
function bounded(rgb) {
  for (const value of rgb) assert.ok(Number.isFinite(value) && value >= -1e-14 && value <= 1 + 1e-14, `${rgb}`);
}

describe('photographic tone numerical guarantees', () => {
test('v2 neutral is an exact no-op, not a default contrast/look transform', () => {
  const neutral = kernel();
  const result = [0, 0, 0];
  for (let i = 0; i <= 1024; i += 1) {
    const rgb = [i / 1024, ((i * 77) % 1025) / 1024, ((i * 193) % 1025) / 1024];
    applyPhotographicTone(...rgb, neutral, result);
    assert.deepEqual(result, rgb);
  }
});

test('contrast pivots at linear 18% gray and never subtracts dark RGB channels to zero', () => {
  for (const contrast of [-100, -50, 10, 50, 100]) {
    close(tone(gray(0.18), { contrast })[0], 0.18, 3e-8); // sub-quantization LUT interpolation error
    const dark = tone(gray(0.02), { contrast })[0];
    const light = tone(gray(0.6), { contrast })[0];
    assert.ok(contrast > 0 ? dark < 0.02 && light > 0.6 : dark > 0.02 && light < 0.6);
  }
  const sky = [20, 36, 64].map((v) => srgbToLinearChannel(v / 255));
  for (const contrast of [10, 50, 100]) {
    const result = tone(sky, { contrast });
    assert.ok(result.every((channel) => channel > 0), 'dark blue must not become clipped pure blue or black');
    close(result[0] / result[2], sky[0] / sky[2], 1e-12);
    close(result[1] / result[2], sky[1] / sky[2], 1e-12);
  }
});

test('all basic light controls leave neutral grays neutral and preserve black without crushing positives', () => {
  const fields = ['brightness', 'contrast', 'shadows', 'highlights', 'blacks', 'whites', 'dehaze'];
  const result = [0, 0, 0];
  for (const field of fields) {
    for (const amount of [-100, -50, 50, 100]) {
      const active = kernel({ [field]: amount });
      applyPhotographicTone(0, 0, 0, active, result);
      assert.deepEqual(result, [0, 0, 0]);
      for (const value of [1e-10, 1e-7, 0.001, 0.03, 0.18, 0.8, 0.999]) {
        applyPhotographicTone(value, value, value, active, result);
        bounded(result);
        assert.ok(result[0] > 0, `${field}=${amount} crushed ${value}`);
        close(result[0], result[1], 1e-14);
        close(result[1], result[2], 1e-14);
      }
    }
  }
});

test('positive/negative range controls follow their labels with smooth, localized overlap', () => {
  const logit = (v) => Math.log(v / (1 - v));
  for (const field of ['shadows', 'highlights', 'blacks', 'whites']) {
    for (const value of [0.001, 0.02, 0.18, 0.6, 0.95]) {
      assert.ok(tone(gray(value), { [field]: 100 })[0] > value);
      assert.ok(tone(gray(value), { [field]: -100 })[0] < value);
    }
    const low = logit(tone(gray(0.02), { [field]: 100 })[0]) - logit(0.02);
    const high = logit(tone(gray(0.9), { [field]: 100 })[0]) - logit(0.9);
    assert.ok(['shadows', 'blacks'].includes(field) ? low > high * 3 : high > low * 3);
  }
  const blackMid = tone(gray(0.25), { blacks: 100 })[0] - 0.25;
  const shadowMid = tone(gray(0.25), { shadows: 100 })[0] - 0.25;
  assert.ok(blackMid < shadowMid, 'black range must be narrower than shadows');
});

test('exposure is physical 2^EV below shoulder, including ±5 EV, with no neutral discontinuity', () => {
  for (const exposure of [-5, -2, -1, 0, 1, 2, 5]) {
    close(tone(gray(0.01), { exposure })[0], 0.01 * 2 ** exposure, 1e-12);
  }
  for (const value of [0.18, 0.8, 0.95, 1]) {
    close(tone(gray(value), { exposure: 1e-7 })[0], value, 1e-6);
    close(tone(gray(value), { exposure: -1e-7 })[0], value, 1e-6);
  }
  assert.ok(tone(gray(0.7), { exposure: 1 })[0] > tone(gray(0.5), { exposure: 1 })[0],
    'shoulder must retain highlight ordering instead of clipping both to white');
});

test('nonzero white balance cannot activate a hidden shoulder when a tone control leaves zero', () => {
  const fields = ['brightness', 'contrast', 'shadows', 'highlights', 'blacks', 'whites', 'dehaze'];
  const samples = [[1, 1, 1], [0.99, 0.99, 0.99], [0.9, 0.95, 1], [0.02, 0.045, 0.13]];
  for (const balance of [{ temperature: 100 }, { temperature: -100, tint: 100 },
    { temperature: 50, tint: -100 }]) {
    for (const sample of samples) {
      const baseline = tone(sample, balance);
      for (const field of fields) for (const epsilon of [-1e-9, 1e-9]) {
        const result = tone(sample, { ...balance, [field]: epsilon });
        result.forEach((value, index) => close(value, baseline[index], 1e-7));
      }
      for (const exposure of [-1e-9, 1e-9]) {
        const result = tone(sample, { ...balance, exposure });
        result.forEach((value, index) => close(value, baseline[index], 1e-7));
      }
    }
  }
});

test('every combined extreme tone setting has a nondecreasing gradient and finite gamut-bounded output', () => {
  const fields = ['brightness', 'contrast', 'shadows', 'highlights', 'blacks', 'whites', 'dehaze'];
  const result = [0, 0, 0];
  let checked = 0;
  for (const exposure of [-5, 0, 5]) {
    for (let flags = 0; flags < 1 << fields.length; flags += 1) {
      const settings = { exposure };
      fields.forEach((field, index) => { settings[field] = flags & (1 << index) ? 100 : -100; });
      const active = kernel(settings);
      let previous = -1;
      for (let index = 0; index <= 2048; index += 1) {
        const value = (index / 2048) ** 2;
        applyPhotographicTone(value, value, value, active, result);
        bounded(result);
        assert.ok(result[0] + 1e-14 >= previous, `${JSON.stringify(settings)} reversed at ${value}`);
        assert.ok(value === 0 || result[0] > 0, 'positive input must not be hard-clipped to black');
        previous = result[0];
        checked += 1;
      }
    }
  }
  assert.equal(checked, 786816);
});

test('in-gamut sky, skin, foliage and neutral samples retain chromaticity during tone edits', () => {
  const samples = [[0.02, 0.045, 0.13], [0.31, 0.15, 0.095], [0.055, 0.16, 0.03], [0.08, 0.08, 0.08]];
  for (const sample of samples) {
    for (const setting of [{ shadows: 40 }, { contrast: 50 }, { highlights: -60 }, { brightness: 35 }]) {
      const result = tone(sample, setting);
      bounded(result);
      for (let channel = 0; channel < 3; channel += 1) close(result[channel] / y(result), sample[channel] / y(sample), 1e-10);
    }
  }
});

test('bright saturated colors compress smoothly into gamut with unchanged Y and opponent direction', () => {
  const samples = [[0.8, 0.04, 0.02], [0.01, 0.08, 0.9], [0.05, 0.95, 0.1], [0.9, 0.6, 0.02]];
  for (const sample of samples) {
    const sourceY = y(sample);
    let previous = sample;
    for (let step = 0; step <= 1000; step += 1) {
      const targetY = sourceY + (0.995 - sourceY) * step / 1000;
      const result = [0, 0, 0];
      remapPhotographicLuminance(...sample, targetY, result);
      bounded(result);
      close(y(result), targetY, 1e-12);
      // Cross product zero: one nonnegative chroma scale, no channel/hue reversal.
      close((result[0] - result[1]) * (sample[1] - sample[2]),
        (result[1] - result[2]) * (sample[0] - sample[1]), 1e-12);
      assert.ok((result[0] - result[1]) * (sample[0] - sample[1]) >= 0);
      assert.ok(Math.max(...result.map((v, index) => Math.abs(v - previous[index]))) < 0.008,
        'gamut entry must not jump to a clipped color');
      previous = result;
    }
  }
});

test('saturation and vibrance cannot dye gray or cause per-channel clipping/hue-order reversal', () => {
  for (const settings of [{ saturation: -100 }, { saturation: 100 }, { vibrance: 100 },
    { saturation: 100, vibrance: 100 }, { saturation: -50, vibrance: -100 }]) {
    const neutral = tone(gray(0.4), settings);
    close(neutral[0], 0.4, 1e-14);
    close(neutral[1], 0.4, 1e-14);
    close(neutral[2], 0.4, 1e-14);
    const sample = [0.92, 0.04, 0.1];
    const result = tone(sample, settings);
    bounded(result);
    close(y(result), y(sample), 1e-12);
    assert.ok(result[0] >= result[2] && result[2] >= result[1]);
  }
  assert.deepEqual(tone([0.3, 0.15, 0.07], { saturation: -100 }), gray(y([0.3, 0.15, 0.07])));
});

test('master-luminance remap preserves identity and black; impossible chroma is not invented', () => {
  const result = [0, 0, 0];
  for (const sample of [[0, 0, 0], [1, 0, 0], [0.02, 0.05, 0.11], [1, 1, 1]]) {
    remapPhotographicLuminance(...sample, y(sample), result);
    sample.forEach((value, index) => close(result[index], value, 1e-14));
  }
  remapPhotographicLuminance(0, 0, 0, 0.2, result);
  assert.deepEqual(result, [0.2, 0.2, 0.2]);
});

test('mixed color/exposure extremes remain finite and bounded without negative gains', () => {
  const result = [0, 0, 0];
  for (const temperature of [-100, 100]) for (const tint of [-100, 100]) {
    for (const exposure of [-5, 5]) {
      const active = kernel({ temperature, tint, exposure, contrast: 100, shadows: -100,
        highlights: 100, whites: -100, blacks: 100, saturation: 100, vibrance: 100 });
      for (const red of [0, 0.001, 0.2, 1]) for (const green of [0, 0.03, 0.5, 1]) {
        for (const blue of [0, 0.05, 0.7, 1]) {
          applyPhotographicTone(red, green, blue, active, result);
          bounded(result);
        }
      }
    }
  }
});
});
