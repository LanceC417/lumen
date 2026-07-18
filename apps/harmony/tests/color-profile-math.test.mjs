import assert from 'node:assert/strict';
import {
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
});
