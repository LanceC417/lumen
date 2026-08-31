import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { after, before, describe, test } from 'node:test';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import { applyPhotographicTone, createPhotographicToneKernel, remapPhotographicLuminance } from '../entry/src/main/ets/services/render/PhotographicToneMath.ts';
import { createSrgbToLinearByteLut, createLinearToSrgbLut, sampleAdjustmentCurveLut, srgbToLinearChannel, isAdjustmentCurveIdentity } from '../entry/src/main/ets/services/render/AdjustmentColorMath.ts';
import { createPhotographicCurveLut } from '../entry/src/main/ets/services/render/PhotographicCurveMath.ts';

const directory = fileURLToPath(new URL('../entry/src/main/cpp/', import.meta.url));
const fields = ['exposure', 'brightness', 'contrast', 'highlights', 'shadows', 'whites', 'blacks',
  'temperature', 'tint', 'vibrance', 'saturation', 'dehaze'];
const neutral = Object.fromEntries(fields.map((field) => [field, 0]));
const decode = createSrgbToLinearByteLut();
const encode = createLinearToSrgbLut();
const codeValue = (linear) => Math.round(sampleAdjustmentCurveLut(encode, linear) * 255);
let binary;
let temporary;

before(() => {
  temporary = mkdtempSync(join(tmpdir(), 'lumen-native-tone-'));
  binary = join(temporary, 'tone-parity');
  // Compile the exact production header. No copy of its math and no NAPI mocks.
  const harness = `#include "photographic_tone_math.h"
#include <iostream>
#include <iomanip>
#include <vector>
int main() {
  float identity[] = {0, 1};
  float folded[] = {0, 0.7f, 0.2f, 1};
  float nonfinite[] = {0, std::numeric_limits<float>::quiet_NaN(), 1};
  float infinite[] = {0, std::numeric_limits<float>::infinity(), 1};
  float outside[] = {0, -0.1f, 1};
  float above[] = {0, 1.1f, 1};
  float endpoint[] = {0.1f, 1};
  float last[] = {0, 0.9f};
  if (!lumen::photographic::ValidateMasterCurve(identity, 2) ||
      lumen::photographic::ValidateMasterCurve(nullptr, 2) ||
      lumen::photographic::ValidateMasterCurve(identity, 1) ||
      lumen::photographic::ValidateMasterCurve(identity, 65537) ||
      lumen::photographic::ValidateMasterCurve(folded, 4) ||
      lumen::photographic::ValidateMasterCurve(nonfinite, 3) ||
      lumen::photographic::ValidateMasterCurve(infinite, 3) ||
      lumen::photographic::ValidateMasterCurve(outside, 3) ||
      lumen::photographic::ValidateMasterCurve(above, 3) ||
      lumen::photographic::ValidateMasterCurve(endpoint, 2) ||
      lumen::photographic::ValidateMasterCurve(last, 2)) return 10;
  std::cout << std::setprecision(17);
  std::size_t cases;
  if (!(std::cin >> cases)) return 1;
  std::array<float, 4096> encode;
  for (auto &value : encode) std::cin >> value;
  for (std::size_t c = 0; c < cases; ++c) {
    lumen::photographic::Input input;
    std::cin ${fields.map((field) => `>> input.${field}`).join(' ')};
    const auto kernel = lumen::photographic::CreateKernel(input);
    std::size_t curveSize; std::cin >> curveSize;
    std::vector<float> curve(curveSize);
    for (auto &value : curve) std::cin >> value;
    if (curveSize && !lumen::photographic::ValidateMasterCurve(curve.data(), curve.size())) return 3;
    std::size_t samples; std::cin >> samples;
    for (std::size_t p = 0; p < samples; ++p) {
      double red, green, blue; std::cin >> red >> green >> blue;
      std::array<double, 3> output;
      lumen::photographic::Apply(red, green, blue, kernel, output);
      if (curveSize) lumen::photographic::ApplyMasterCurve(output, encode.data(), encode.size(), curve.data(), curve.size());
      std::cout << output[0] << ' ' << output[1] << ' ' << output[2] << '\\n';
    }
  }
  return std::cin.fail() ? 2 : 0;
}`;
  execFileSync('clang++', ['-std=c++17', '-O2', '-Wall', '-Wextra', '-Werror', '-x', 'c++', '-',
    '-I', directory, '-o', binary], { input: harness, encoding: 'utf8' });
});

after(() => {
  if (temporary) rmSync(temporary, { recursive: true, force: true });
});

function runCases(cases) {
  const input = [String(cases.length), Array.from(encode).join(' ')];
  for (const item of cases) {
    const curve = item.curve ?? [];
    input.push(fields.map((field) => item.options[field]).join(' '), String(curve.length), Array.from(curve).join(' '), String(item.samples.length));
    for (const sample of item.samples) input.push(sample.join(' '));
  }
  const numbers = execFileSync(binary, { input: input.join('\n'), encoding: 'utf8', maxBuffer: 16 * 1024 * 1024 })
    .trim().split(/\s+/).map(Number);
  let index = 0;
  let sampleCount = 0;
  let maximumCodeDelta = 0;
  const output = [];
  for (const item of cases) {
    const kernel = createPhotographicToneKernel(item.options);
    const caseOutput = [];
    const expected = [0, 0, 0];
    for (const sample of item.samples) {
      applyPhotographicTone(...sample, kernel, expected);
      if (item.curve) {
        const luminance = expected[0] * 0.2126 + expected[1] * 0.7152 + expected[2] * 0.0722;
        const encoded = sampleAdjustmentCurveLut(encode, luminance);
        const target = srgbToLinearChannel(sampleAdjustmentCurveLut(item.curve, encoded));
        remapPhotographicLuminance(...expected, target, expected);
      }
      const actual = numbers.slice(index, index + 3);
      index += 3;
      sampleCount++;
      for (let channel = 0; channel < 3; channel++) {
        assert.ok(Number.isFinite(actual[channel]));
        // libm and V8 differ near an asymptotic shoulder; also enforce the actual
        // output-code tolerance below rather than claiming bit-identical doubles.
        assert.ok(Math.abs(actual[channel] - expected[channel]) <= 1e-7,
          `${JSON.stringify(item.options)} sample ${sample} channel ${channel}: ${actual[channel]} vs ${expected[channel]}`);
        const delta = Math.abs(codeValue(actual[channel]) - codeValue(expected[channel]));
        maximumCodeDelta = Math.max(maximumCodeDelta, delta);
        assert.ok(delta <= 1);
      }
      caseOutput.push(actual);
    }
    output.push(caseOutput);
  }
  assert.equal(index, numbers.length, 'every native output must be consumed');
  return { output, sampleCount, maximumCodeDelta };
}

function samples() {
  const colors = [[0, 0, 0], [255, 255, 255], [20, 36, 64], [251, 247, 233],
    [180, 120, 88], [8, 12, 18], [255, 0, 0], [0, 255, 0], [0, 0, 255],
    [255, 255, 0], [0, 255, 255], [255, 0, 255], [1, 2, 3]];
  for (let gray = 0; gray <= 255; gray++) colors.push([gray, gray, gray]);
  let state = 0x405822;
  const random = () => { state = (Math.imul(state, 1664525) + 1013904223) >>> 0; return state >>> 24; };
  for (let index = 0; index < 400; index++) colors.push([random(), random(), random()]);
  return colors.map((color) => color.map((channel) => decode[channel]));
}

describe('native photographic v2 compiled-header parity', () => {
  test('all global controls, random colors, saturated boundaries and combination extremes match production TS', () => {
    const settings = [{ ...neutral }];
    for (const field of fields) {
      for (const sign of [-1, 1]) settings.push({ ...neutral, [field]: sign * (field === 'exposure' ? 5 : 100) });
    }
    for (let bits = 0; bits < 16; bits++) settings.push(Object.fromEntries(fields.map((field, index) =>
      [field, ((bits >> (index % 4)) & 1 ? 1 : -1) * (field === 'exposure' ? 2 : 75)])));
    const colors = samples();
    const result = runCases(settings.map((options) => ({ options, samples: colors })));
    assert.equal(result.sampleCount, 41 * 669);
    assert.ok(result.maximumCodeDelta <= 1);
  });

  test('gray ramp remains neutral and monotone with combined tone extremes; modest contrast retains dark sky color', () => {
    const gray = Array.from({ length: 256 }, (_, index) => [decode[index], decode[index], decode[index]]);
    const settings = [];
    for (let bits = 0; bits < 64; bits++) {
      const options = { ...neutral };
      ['contrast', 'shadows', 'highlights', 'blacks', 'whites', 'brightness'].forEach((field, index) => {
        options[field] = (bits >> index) & 1 ? 100 : -100;
      });
      settings.push({ options, samples: gray });
    }
    const result = runCases(settings);
    for (const ramp of result.output) {
      let previous = -1;
      for (const color of ramp) {
        assert.ok(color[0] >= previous - 1e-12);
        assert.ok(Math.abs(color[0] - color[1]) < 1e-12 && Math.abs(color[1] - color[2]) < 1e-12);
        previous = color[0];
      }
    }
    const sky = runCases([{ options: { ...neutral, contrast: 10 }, samples: [[decode[20], decode[36], decode[64]]] }]);
    const actual = sky.output[0][0].map(codeValue);
    assert.ok(actual[0] > 0 && actual[0] < actual[1] && actual[1] < actual[2], String(actual));
  });

  test('NAPI selects v2 explicitly and leaves legacy processing equation on version 1/missing version', () => {
    const source = readFileSync(join(directory, 'lumen_adjustment.cpp'), 'utf8');
    assert.match(source, /double toneModelVersion = 1\.0/);
    assert.match(source, /options\.toneModelVersion != 1\.0 && options\.toneModelVersion != 2\.0/);
    assert.match(source, /const bool photographicTone = options\.toneModelVersion == 2\.0/);
    assert.match(source, /photographicKernel = lumen::photographic::CreateKernel\(input\)/);
    assert.match(source, /if \(photographicTone\) \{\s+std::array<double, 3> result;\s+lumen::photographic::Apply/);
    assert.match(source, /red = \(red \+ toneShift - 0\.5\) \* contrastGain \+ 0\.5/);
    assert.match(source, /green = \(green \+ toneShift - 0\.5\) \* contrastGain \+ 0\.5/);
    assert.match(source, /blue = \(blue \+ toneShift - 0\.5\) \* contrastGain \+ 0\.5/);
    assert.doesNotMatch(source.slice(source.indexOf('for (std::size_t pixel =')), /new |malloc|push_back/);
  });

  test('nonneutral white balance does not activate a luminance shoulder at the zero crossing of tone controls', () => {
    const colors = [[1, 1, 1], [decode[240], decode[240], decode[240]], [1, 0.72, 0.55],
      [decode[20], decode[36], decode[64]]];
    for (const balance of [{ temperature: 100 }, { temperature: -100, tint: 50 }, { temperature: 40, tint: -70 }]) {
      const baseline = { ...neutral, ...balance };
      const cases = [{ options: baseline, samples: colors }];
      for (const control of ['exposure', 'brightness', 'contrast', 'shadows', 'highlights', 'blacks', 'whites', 'dehaze']) {
        for (const sign of [-1, 1]) cases.push({ options: { ...baseline, [control]: sign * 1e-9 }, samples: colors });
      }
      const { output } = runCases(cases);
      for (const frame of output.slice(1)) {
        for (let sample = 0; sample < colors.length; sample++) {
          for (let channel = 0; channel < 3; channel++) {
            assert.ok(Math.abs(frame[sample][channel] - output[0][sample][channel]) <= 1e-7,
              `${JSON.stringify(balance)} zero-crossing changed ${output[0][sample]} into ${frame[sample]}`);
          }
        }
      }
    }
  });

  test('shared PCHIP LUT native curve matches TS order and validation rejects unsafe tables', () => {
    const colors = samples();
    const curves = [0.04, 0.48].map((output) => createPhotographicCurveLut([
      { input: 0, output: 0 }, { input: 0.25, output }, { input: 0.5, output: 0.5 },
      { input: 0.75, output: 0.75 }, { input: 1, output: 1 }
    ]));
    curves.push(createPhotographicCurveLut([{ input: 0, output: 0 }, { input: 0.1, output: 0.4 },
      { input: 0.8, output: 0.4 }, { input: 1, output: 1 }], 257));
    const options = [{ ...neutral }, { ...neutral, contrast: 40, shadows: 60, highlights: -70 },
      { ...neutral, temperature: 65, tint: -30, saturation: 35, vibrance: 75 },
      { ...neutral, exposure: 2, blacks: -50, whites: 35 }];
    const result = runCases(options.flatMap((input) => curves.map((curve) => ({ options: input, curve, samples: colors }))));
    assert.equal(result.sampleCount, 8028);
    assert.ok(result.maximumCodeDelta <= 1);
    const source = readFileSync(join(directory, 'lumen_adjustment.cpp'), 'utf8');
    assert.match(source, /options\.toneModelVersion != 2\.0 \|\|/);
    assert.match(source, /bytes % sizeof\(float\) != 0/);
    assert.match(source, /ValidateMasterCurve\(options\.masterCurveLut, options\.masterCurveSize\)/);
    assert.ok(source.indexOf('lumen::photographic::ApplyMasterCurve(result,') > source.indexOf('lumen::photographic::Apply(decodeLut'));
  });

  test('native bridge forwards shared Float32 PCHIP table only for nonidentity v2 master curves', () => {
    const source = readFileSync(new URL('../entry/src/main/ets/services/render/NativeAdjustmentRenderService.ets', import.meta.url), 'utf8');
    const body = source.slice(source.indexOf('export class ')).replace('export class ', 'class ');
    const options = [];
    const service = runInNewContext(stripTypeScriptTypes(`${body}\nNativeAdjustmentRenderService;`), {
      Float64Array, isAdjustmentCurveIdentity, createPhotographicCurveLut,
      nativeAdjustment: { applyBasicRgba(_pixels, _width, _height, config) { options.push(config); return true; } }
    });
    const curve = [{ input: 0, output: 0 }, { input: 0.25, output: 0.48 }, { input: 0.5, output: 0.5 }, { input: 1, output: 1 }];
    const adjusted = { ...neutral, toneModelVersion: 2, toneCurve: curve };
    service.applyBasic(new Uint8Array(4), 1, 1, {}, adjusted);
    assert.deepEqual(new Float32Array(options[0].masterCurveLut), createPhotographicCurveLut(curve));
    service.applyBasic(new Uint8Array(4), 1, 1, {}, { ...adjusted, toneModelVersion: 1 });
    service.applyBasic(new Uint8Array(4), 1, 1, {}, { ...adjusted, toneCurve: [{ input: 0, output: 0 }, { input: 1, output: 1 }] });
    assert.equal(options[1].masterCurveLut, undefined);
    assert.equal(options[2].masterCurveLut, undefined);
  });
});
