import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test, { describe } from 'node:test';
import {
  OUTPUT_GAMUT_MAPPING_VERSION,
  OUTPUT_GAMUT_SOFTNESS,
  OUTPUT_TONE_KNEE,
  FiniteOutputMappingEvidence,
  displayToneShoulderKnee,
  encodeFiniteOutputComponent,
  linearSrgbToOklab,
  mapLinearRec2020RgbaToFiniteOutput,
  mapLinearRec2020ToFiniteOutput,
  oklabToLinearSrgb,
  toneMapFiniteOutputLuminance
} from '../entry/src/main/ets/services/render/OutputGamutMappingMath.ts';
import { compileF16OutputTonePolicy } from
  '../entry/src/main/ets/services/render/F16OutputTonePolicyMath.ts';
import {
  linearRec2020ToLinearDisplayP3,
  linearRec2020ToLinearSrgb,
  linearSrgbToLinearDisplayP3,
  linearSrgbToLinearRec2020,
  floatToHalf,
  halfToFloat
} from '../entry/src/main/ets/services/render/WorkingColorSpaceMath.ts';
import { F16AdjustmentGraphMath as Graph } from
  '../entry/src/main/ets/services/render/F16AdjustmentGraphMath.ts';

const REC2020_Y = [0.2627002120112671, 0.6779980715188708, 0.0593017164698620];

function close(actual, expected, tolerance = 1e-10, message = '') {
  assert.ok(Math.abs(actual - expected) <= tolerance,
    `${message} expected ${expected}, received ${actual}`);
}

function policy(reference = 'SCENE_REFERRED', recipePeakGain = 1) {
  return { reference, recipePeakGain };
}

function map(rgb, target = 'SRGB_D65', evidence, reference = 'SCENE_REFERRED', recipePeakGain = 1) {
  const output = [0, 0, 0];
  mapLinearRec2020ToFiniteOutput(...rgb, target, policy(reference, recipePeakGain), output, evidence);
  return output;
}

function encodedBytes(rgb) {
  return rgb.map(value => Math.round(encodeFiniteOutputComponent(value) * 255));
}

function rec2020Y(rgb) {
  return rgb[0] * REC2020_Y[0] + rgb[1] * REC2020_Y[1] + rgb[2] * REC2020_Y[2];
}

function hue(lab) {
  const angle = Math.atan2(lab[2], lab[1]) * 180 / Math.PI;
  return angle < 0 ? angle + 360 : angle;
}

function hueDistance(left, right) {
  const distance = Math.abs(left - right);
  return Math.min(distance, 360 - distance);
}

function oklabChroma(lab) {
  return Math.hypot(lab[1], lab[2]);
}

function decodeSrgbByte(byte) {
  const value = byte / 255;
  return value <= 0.04045 ? value / 12.92 : Math.pow((value + 0.055) / 1.055, 2.4);
}

describe('M3A finite output tone and gamut mapping', () => {
  test('versioned target matrices retain D65 neutral and P3 contains the sRGB primaries', () => {
    assert.equal(OUTPUT_GAMUT_MAPPING_VERSION, 'OKLAB_CHROMA_SHOULDER_V3');
    for (const value of [0, 0.18, 0.6, 1, 4]) {
      const p3 = linearRec2020ToLinearDisplayP3(value, value, value);
      p3.forEach(channel => close(channel, value, 3e-15, 'Rec.2020→P3 neutral'));
    }
    for (const primary of [[1, 0, 0], [0, 1, 0], [0, 0, 1]]) {
      const p3 = linearSrgbToLinearDisplayP3(...primary);
      assert.ok(p3.every(channel => channel >= -1e-15 && channel <= 1 + 1e-15));
    }
  });

  test('neutral axis is exact, monotone and rolls additive glow/bloom superwhite without clipping', () => {
    assert.equal(OUTPUT_TONE_KNEE, 0.6);
    let previous = 0;
    for (let index = 0; index <= 8192; index += 1) {
      const value = index * 32 / 8192;
      const output = map([value, value, value]);
      assert.equal(output[0], output[1]);
      assert.equal(output[1], output[2]);
      assert.ok(output[0] >= previous);
      assert.ok(output[0] >= 0 && output[0] < 1);
      if (value <= OUTPUT_TONE_KNEE) close(output[0], value, 1e-15);
      previous = output[0];
    }
    close(toneMapFiniteOutputLuminance(OUTPUT_TONE_KNEE - 1e-7, policy()),
      OUTPUT_TONE_KNEE - 1e-7, 1e-15);
    const leftSlope = (toneMapFiniteOutputLuminance(OUTPUT_TONE_KNEE, policy()) -
      toneMapFiniteOutputLuminance(OUTPUT_TONE_KNEE - 1e-7, policy())) / 1e-7;
    const rightSlope = (toneMapFiniteOutputLuminance(OUTPUT_TONE_KNEE + 1e-7, policy()) -
      toneMapFiniteOutputLuminance(OUTPUT_TONE_KNEE, policy())) / 1e-7;
    close(leftSlope, rightSlope, 1e-6, 'tone shoulder must be C1 at the knee');

    for (const value of [0.5, 1, 2, 4, 8, 32]) {
      const source = Uint16Array.from([value, value, value, 1], floatToHalf);
      const glowFrame = Graph.renderF16(source, 1, 1, [{ kind: 'SOFT_GLOW', strength: 100 }]);
      const bloomFrame = Graph.renderF16(source, 1, 1, [{ kind: 'HIGHLIGHT_BLOOM', strength: 100 }]);
      const quantizedBase = halfToFloat(source[0]);
      const glowLinear = halfToFloat(glowFrame[0]);
      const bloomLinear = halfToFloat(bloomFrame[0]);
      const base = map([quantizedBase, quantizedBase, quantizedBase])[0];
      const glow = map([glowLinear, glowLinear, glowLinear])[0];
      const bloom = map([bloomLinear, bloomLinear, bloomLinear])[0];
      assert.ok(glow > base, `actual additive glow rolloff collapsed at ${value}`);
      assert.ok(bloom >= base, `actual highlight bloom reversed at ${value}`);
      if (value >= 1) assert.ok(bloom > base, `actual highlight bloom clipped at ${value}`);
      assert.ok(base > 0 && glow < 1 && bloom < 1,
        `actual scene-linear light effect became black or clipped at ${value}`);
    }
  });

  test('display-referred white stays white and mapping never depends on image maxima or tile neighbors', () => {
    for (const value of [0, 0.18, 0.5, 1]) {
      const output = map([value, value, value], 'SRGB_D65', undefined, 'DISPLAY_REFERRED');
      output.forEach(channel => close(channel, value, 1e-15));
    }
    assert.deepEqual(encodedBytes(map(
      [1, 1, 1], 'SRGB_D65', undefined, 'DISPLAY_REFERRED'
    )), [255, 255, 255]);
    assert.deepEqual(encodedBytes(map([1, 1, 1])), [231, 231, 231]);

    const sharedPixel = [0.72, 0.31, 0.08, 1];
    const darkNeighbors = new Float32Array([0.01, 0.01, 0.01, 1, ...sharedPixel, 0.2, 0.2, 0.2, 1]);
    const brightNeighbors = new Float32Array([32, 32, 32, 1, ...sharedPixel, 8, 1, -1, 1]);
    const darkResult = mapLinearRec2020RgbaToFiniteOutput(
      darkNeighbors, 3, 1, 'SRGB_D65', policy('DISPLAY_REFERRED')
    );
    const brightResult = mapLinearRec2020RgbaToFiniteOutput(
      brightNeighbors, 3, 1, 'SRGB_D65', policy('DISPLAY_REFERRED')
    );
    assert.deepEqual(Array.from(darkResult.slice(4, 8)), Array.from(brightResult.slice(4, 8)),
      'the same pixel must not change with crop, tile, neighbors or image maximum');
  });

  test('display-referred superwhite uses a recipe-only shoulder and identity recipes keep exact white', () => {
    const identity = compileF16OutputTonePolicy('DISPLAY_REFERRED', []);
    assert.deepEqual(identity, policy('DISPLAY_REFERRED', 1));
    assert.equal(toneMapFiniteOutputLuminance(1, identity), 1);
    assert.equal(toneMapFiniteOutputLuminance(8, identity), 1);

    const exposure = compileF16OutputTonePolicy('DISPLAY_REFERRED', [
      { kind: 'EXPOSURE', exposureEv: 1 }
    ]);
    close(exposure.recipePeakGain, 2, 1e-12);
    close(displayToneShoulderKnee(exposure.recipePeakGain), 0.9, 1e-12);
    const mapped = [0.9, 1, 1.2, 2].map(value =>
      toneMapFiniteOutputLuminance(value, exposure));
    assert.equal(mapped[0], 0.9);
    assert.ok(mapped[1] > mapped[0] && mapped[2] > mapped[1] && mapped[3] > mapped[2]);
    assert.ok(mapped.every(value => value <= 1));
    assert.deepEqual(encodedBytes(map(
      [1, 1, 1], 'SRGB_D65', undefined, 'DISPLAY_REFERRED', exposure.recipePeakGain
    )), [251, 251, 251]);

    const glow = compileF16OutputTonePolicy('DISPLAY_REFERRED', [
      { kind: 'SOFT_GLOW', strength: 100 }
    ]);
    const combined = compileF16OutputTonePolicy('DISPLAY_REFERRED', [
      { kind: 'EXPOSURE', exposureEv: 1 },
      { kind: 'SOFT_GLOW', strength: 100 }
    ]);
    assert.ok(glow.recipePeakGain > 1.4 && glow.recipePeakGain < 1.43);
    assert.ok(combined.recipePeakGain > exposure.recipePeakGain);
  });

  test('OKLab single-axis compression preserves perceptual hue and produces a monotone saturation curve', () => {
    assert.equal(OUTPUT_GAMUT_SOFTNESS, 0.15);
    const directions = [25, 145, 265, 325];
    for (const degrees of directions) {
      const radians = degrees * Math.PI / 180;
      let previousChroma = 0;
      let maximumStep = 0;
      let maximumEncodedStep = 0;
      let previousOutput = map(linearSrgbToLinearRec2020(...oklabToLinearSrgb(0.58, 0, 0)));
      for (let index = 0; index <= 1024; index += 1) {
        const chroma = index * 0.5 / 1024;
        const sourceSrgb = oklabToLinearSrgb(
          0.58, Math.cos(radians) * chroma, Math.sin(radians) * chroma
        );
        const source = linearSrgbToLinearRec2020(...sourceSrgb);
        assert.ok(rec2020Y(source) < OUTPUT_TONE_KNEE,
          'saturation fixture must isolate gamut mapping below the tone knee');
        const evidence = new FiniteOutputMappingEvidence();
        const output = map(source, 'SRGB_D65', evidence);
        const outputLab = linearSrgbToOklab(...output);
        const outputChroma = oklabChroma(outputLab);
        assert.ok(outputChroma + 2e-8 >= previousChroma, `saturation reversed at ${degrees}°/${chroma}`);
        if (!evidence.gamutCompressed) close(outputChroma, chroma, 3e-7, 'in-gamut chroma changed');
        if (chroma > 0.01 && outputChroma > 0.01) {
          assert.ok(hueDistance(hue(outputLab), degrees) < 0.001,
            `perceptual hue shifted at ${degrees}°/${chroma}`);
        }
        maximumStep = Math.max(maximumStep,
          ...output.map((value, channel) => Math.abs(value - previousOutput[channel])));
        maximumEncodedStep = Math.max(maximumEncodedStep,
          ...output.map((value, channel) => Math.abs(
            encodeFiniteOutputComponent(value) - encodeFiniteOutputComponent(previousOutput[channel])
          )));
        previousOutput = output;
        previousChroma = outputChroma;
      }
      assert.ok(maximumStep < 0.004, `gamut entry is discontinuous at ${degrees}°: ${maximumStep}`);
      assert.ok(maximumEncodedStep < 0.01,
        `encoded gamut gradient has a visible step at ${degrees}°: ${maximumEncodedStep}`);
    }
  });

  test('sRGB and Display P3 outputs stay bounded; P3 retains colors unavailable to sRGB', () => {
    const samples = [
      [0.55, 0.20, 0.03], [0.03, 0.08, 0.55], [0.05, 0.70, 0.08], [0.60, 0.05, 0.55],
      [1.7, -0.2, 0.1], [-0.1, 0.8, 0.3], [8, 2, -0.4]
    ];
    for (const sample of samples) for (const target of ['SRGB_D65', 'DISPLAY_P3_D65']) {
      const output = map(sample, target);
      assert.ok(output.every(value => Number.isFinite(value) && value >= 0 && value <= 1));
    }
    const adversarial = [-4, -1, 0, 0.18, 0.6, 1, 4, 32, 65504];
    for (const red of adversarial) for (const green of adversarial) for (const blue of adversarial) {
      for (const target of ['SRGB_D65', 'DISPLAY_P3_D65']) {
        const output = map([red, green, blue], target);
        assert.ok(output.every(value => Number.isFinite(value) && value >= 0 && value <= 1),
          `${target} failed adversarial sample ${red}/${green}/${blue}`);
      }
    }
    const p3OnlyRec2020 = [0.60, 0.05, 0.55];
    const srgbEvidence = new FiniteOutputMappingEvidence();
    const p3Evidence = new FiniteOutputMappingEvidence();
    map(p3OnlyRec2020, 'SRGB_D65', srgbEvidence);
    map(p3OnlyRec2020, 'DISPLAY_P3_D65', p3Evidence);
    assert.equal(srgbEvidence.gamutCompressed, true);
    assert.ok(p3Evidence.mappedOklabChroma > srgbEvidence.mappedOklabChroma);
  });

  test('fixed ICC perceptual-intent comparison records clipping hue error instead of copying it', () => {
    const samples = [
      [0.55, 0.20, 0.03], [0.03, 0.08, 0.55], [0.05, 0.70, 0.08], [0.60, 0.05, 0.55]
    ];
    // macOS ColorSync 2026-09-02, fixed LibRaw-style matrix ICC → Apple sRGB Profile.icc,
    // requested perceptual intent. The source matrix profile has no perceptual LUT, so the
    // CMM reference falls back to boundary clipping; it is a comparison anchor, not our oracle.
    const iccPerceptualRgba8 = [
      [230, 111, 11], [0, 81, 204], [0, 229, 37], [247, 0, 203]
    ];
    let mappedMaximumHueError = 0;
    let iccMaximumHueError = 0;
    let maximumDistanceFromIcc = 0;
    for (let index = 0; index < samples.length; index += 1) {
      const sourceLab = linearSrgbToOklab(...linearRec2020ToLinearSrgb(...samples[index]));
      const output = map(samples[index]);
      const outputLab = linearSrgbToOklab(...output);
      const iccLab = linearSrgbToOklab(...iccPerceptualRgba8[index].map(decodeSrgbByte));
      mappedMaximumHueError = Math.max(mappedMaximumHueError,
        hueDistance(hue(sourceLab), hue(outputLab)));
      iccMaximumHueError = Math.max(iccMaximumHueError,
        hueDistance(hue(sourceLab), hue(iccLab)));
      maximumDistanceFromIcc = Math.max(maximumDistanceFromIcc,
        Math.hypot(outputLab[0] - iccLab[0], outputLab[1] - iccLab[1], outputLab[2] - iccLab[2]));
    }
    assert.ok(mappedMaximumHueError < 0.001);
    assert.ok(iccMaximumHueError > 10,
      'comparison fixture no longer exposes the matrix-ICC clipping behavior');
    assert.ok(maximumDistanceFromIcc < 0.11,
      'hue-preserving mapping diverged too far from the frozen CMM comparison');
    assert.ok(samples.some((sample, index) =>
      JSON.stringify(encodedBytes(map(sample))) !== JSON.stringify(iccPerceptualRgba8[index])),
    'M3A must not silently copy the matrix-ICC clipping result');
  });

  test('RGBA reference preserves alpha exactly, rejects bad buffers and remains production-isolated', () => {
    const source = new Float32Array([
      0.55, 0.20, 0.03, 0,
      4, 2, 1, 0.37109375
    ]);
    const output = mapLinearRec2020RgbaToFiniteOutput(
      source, 2, 1, 'SRGB_D65', policy()
    );
    assert.equal(output[3], source[3]);
    assert.equal(output[7], source[7]);
    assert.ok(Array.from(output.slice(0, 3)).every(Number.isFinite));
    assert.throws(() => mapLinearRec2020RgbaToFiniteOutput(
      source, 3, 1, 'SRGB_D65', policy()
    ), /尺寸无效/);
    const badAlpha = source.slice();
    badAlpha[3] = 1.1;
    assert.throws(() => mapLinearRec2020RgbaToFiniteOutput(
      badAlpha, 2, 1, 'SRGB_D65', policy()
    ), /alpha/);
    assert.throws(() => map([NaN, 0, 0]), /有限 RGB/);
    assert.throws(() => mapLinearRec2020ToFiniteOutput(0.1, 0.2, 0.3,
      'ADOBE_RGB_D65', policy(), [0, 0, 0]), /目标 profile/);
    assert.throws(() => mapLinearRec2020ToFiniteOutput(0.1, 0.2, 0.3,
      'SRGB_D65', policy('AUTO_FROM_IMAGE_MAXIMUM'), [0, 0, 0]), /来源语义/);
    assert.throws(() => mapLinearRec2020ToFiniteOutput(0.1, 0.2, 0.3,
      'SRGB_D65', policy('DISPLAY_REFERRED', 0.9), [0, 0, 0]), /峰值增益/);

    const working = readFileSync(new URL(
      '../entry/src/main/ets/services/render/WorkingColorSpaceMath.ts', import.meta.url
    ), 'utf8');
    const production = readFileSync(new URL(
      '../entry/src/main/ets/services/render/AdjustmentPreviewService.ets', import.meta.url
    ), 'utf8');
    const f16 = readFileSync(new URL(
      '../entry/src/main/ets/services/render/F16AdjustmentGraphMath.ts', import.meta.url
    ), 'utf8');
    const photographicTone = readFileSync(new URL(
      '../entry/src/main/ets/services/render/PhotographicToneMath.ts', import.meta.url
    ), 'utf8');
    const outputMapping = readFileSync(new URL(
      '../entry/src/main/ets/services/render/OutputGamutMappingMath.ts', import.meta.url
    ), 'utf8');
    assert.doesNotMatch(working, /OutputGamutMappingMath/);
    assert.doesNotMatch(production, /OutputGamutMappingMath/);
    assert.match(f16, /OklabD65Math/,
      'M1 and M3A must not maintain separate OKLab matrix constants');
    assert.match(photographicTone, /ToneShoulderMath/);
    assert.match(outputMapping, /ToneShoulderMath/,
      'current SDR and M3A output mapping must share the same recipe shoulder primitive');
    assert.doesNotMatch(photographicTone, /1\s*-\s*0\.2\s*\*/);
    assert.doesNotMatch(outputMapping, /1\s*-\s*0\.2\s*\*/,
      'recipe shoulder formula must remain single-source');
  });
});
