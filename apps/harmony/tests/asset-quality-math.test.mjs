import assert from 'node:assert/strict';
import {
  analyzeRgbaQuality,
  qualityReasonCodes,
  recommendReferenceAsset
} from '../entry/src/main/ets/services/workflow/AssetQualityMath.ts';
import test, { describe } from 'node:test';

describe('asset quality math', () => {
test('asset quality math 模块行为保持稳定', () => {
  function image(width, height, pixel) {
    const pixels = new Uint8Array(width * height * 4);
    for (let y = 0; y < height; y += 1) {
      for (let x = 0; x < width; x += 1) {
        const index = (y * width + x) * 4;
        const value = pixel(x, y);
        pixels[index] = value;
        pixels[index + 1] = value;
        pixels[index + 2] = value;
        pixels[index + 3] = 255;
      }
    }
    return pixels;
  }

  const flat = analyzeRgbaQuality(image(32, 32, () => 115), 32, 32);
  const checker = analyzeRgbaQuality(image(32, 32, (x, y) => (x + y) % 2 === 0 ? 35 : 220), 32, 32);
  assert.ok(checker.sharpness > flat.sharpness);
  assert.ok(checker.contrast > flat.contrast);
  assert.ok(flat.meanLuminance > 0.4 && flat.meanLuminance < 0.5);
  assert.ok(flat.noiseLevel < 0.01);

  const noisy = analyzeRgbaQuality(
    image(64, 64, (x, y) => 115 + (((x * 17 + y * 29) % 13) - 6) * 2),
    64,
    64
  );
  assert.ok(noisy.noiseLevel > flat.noiseLevel);
  assert.ok(qualityReasonCodes({ ...noisy, noiseLevel: 0.8 }).includes('high-noise'));

  const clipped = analyzeRgbaQuality(image(32, 32, (x) => x < 16 ? 0 : 255), 32, 32);
  assert.ok(clipped.shadowClippingRatio > 0.45);
  assert.ok(clipped.highlightClippingRatio > 0.45);
  assert.ok(clipped.qualityScore < checker.qualityScore);

  const candidates = [
    { assetId: 'dark', meanLuminance: 0.08, contrast: 0.6, sharpness: 0.9, clippingRatio: 0.35, qualityScore: 62 },
    { assetId: 'middle', meanLuminance: 0.46, contrast: 0.7, sharpness: 0.82, clippingRatio: 0.01, qualityScore: 86 },
    { assetId: 'bright', meanLuminance: 0.93, contrast: 0.5, sharpness: 0.88, clippingRatio: 0.28, qualityScore: 65 }
  ];
  assert.equal(recommendReferenceAsset(candidates, 'hdr'), 'middle');
  assert.equal(recommendReferenceAsset(candidates, 'panorama'), 'middle');
  assert.equal(recommendReferenceAsset([], 'stack'), '');

  assert.throws(() => analyzeRgbaQuality(new Uint8Array(4), 4, 4), /不匹配/);
});
});
