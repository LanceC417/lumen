import assert from 'node:assert/strict';
import {
  colorProfileFingerprintsMatch,
  colorProfileDisplayLabel,
  normalizeOutputColorProfile,
  outputColorProfileFailure,
  supportsOutputColorProfile,
  systemColorSpaceKey
} from '../entry/src/main/ets/services/render/ColorProfileMath.ts';
import { createSrgbIccProfile } from '../entry/src/main/ets/services/render/SrgbIccProfile.ts';
import test, { describe } from 'node:test';

describe('color profile math', () => {
test('color profile math 模块行为保持稳定', () => {
  assert.equal(normalizeOutputColorProfile('sRGB'), 'sRGB');
  assert.equal(normalizeOutputColorProfile('Display P3'), 'Display P3');
  assert.equal(normalizeOutputColorProfile('Adobe RGB (1998)'), 'Adobe RGB (1998)');
  assert.equal(normalizeOutputColorProfile('Adobe RGB'), undefined);
  assert.equal(normalizeOutputColorProfile(''), undefined);

  assert.equal(systemColorSpaceKey('sRGB'), 'SRGB');
  assert.equal(systemColorSpaceKey('Display P3'), 'DISPLAY_P3');
  assert.equal(systemColorSpaceKey('Adobe RGB (1998)'), 'ADOBE_RGB_1998');
  assert.equal(colorProfileDisplayLabel('Adobe RGB (1998)'), 'Adobe RGB');

  for (const profile of ['sRGB', 'Display P3', 'Adobe RGB (1998)']) {
    assert.equal(supportsOutputColorProfile('JPEG', profile), true);
    assert.equal(supportsOutputColorProfile('PNG', profile), true);
  }
  assert.equal(supportsOutputColorProfile('TIFF', 'sRGB'), true);
  assert.equal(supportsOutputColorProfile('TIFF', 'Display P3'), false);
  assert.equal(supportsOutputColorProfile('MP4', 'Adobe RGB (1998)'), false);
  assert.match(outputColorProfileFailure('TIFF', 'Display P3'), /只支持内嵌 sRGB ICC/);
  assert.match(outputColorProfileFailure('MP4', 'Adobe RGB (1998)'), /只交付 sRGB/);

  const icc = createSrgbIccProfile();
  assert.equal(new DataView(icc.buffer).getUint32(0, false), icc.length);
  assert.equal(String.fromCharCode(...icc.slice(36, 40)), 'acsp');
  assert.equal(String.fromCharCode(...icc.slice(16, 20)), 'RGB ');
  assert.equal(new DataView(icc.buffer).getUint32(128, false), 8);
});

test('仅接受与系统基准一致或设备已知兼容表示的自定义 sRGB 指纹', () => {
  const srgb = { whitePoint: [0.3127, 0.329], gamma: 2.4 };
  assert.equal(colorProfileFingerprintsMatch(
    { whitePoint: [0.31271, 0.32901], gamma: 2.399 }, srgb
  ), true);
  assert.equal(colorProfileFingerprintsMatch(
    { whitePoint: [0.6484536528587341, 0.3308524787425995], gamma: 2.4000000953674316 }, srgb
  ), true);
  assert.equal(colorProfileFingerprintsMatch(
    { whitePoint: [0.68, 0.32], gamma: 2.4 }, srgb
  ), false);
  assert.equal(colorProfileFingerprintsMatch(
    { whitePoint: [0.64, 0.33], gamma: 2.2 }, srgb
  ), false);
  assert.equal(colorProfileFingerprintsMatch(
    { whitePoint: [Number.NaN, 0.329], gamma: 2.4 }, srgb
  ), false);
});
});
