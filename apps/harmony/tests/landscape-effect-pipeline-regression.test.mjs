import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import { Pipeline } from './helpers/adjustment-control-production.mjs';

function effectLayer(name, value) {
  return {
    id: 'photo', assetUri: '/photo.png', brightness: 0,
    adjustments: Pipeline.defaultAdjustments(),
    glow: name === 'glow' ? value : 0,
    highlightBloom: name === 'highlightBloom' ? value : 0,
    gradientSmoothing: name === 'gradientSmoothing' ? value : 0
  };
}

function opaqueGray(width, height, value) {
  const pixels = new Uint8Array(width * height * 4);
  for (let offset = 0; offset < pixels.length; offset += 4) {
    pixels[offset] = value;
    pixels[offset + 1] = value;
    pixels[offset + 2] = value;
    pixels[offset + 3] = 255;
  }
  return pixels;
}

describe('landscape effect shared pixel pipeline regressions', () => {
  test('soft glow ignores transparent hidden RGB and preserves fully transparent pixels byte-exact', async () => {
    const width = 31, height = 31;
    const pixels = opaqueGray(width, height, 96);
    const hiddenOffset = (15 * width + 15) * 4;
    pixels.set([255, 0, 0, 0], hiddenOffset);
    const beforeHidden = Array.from(pixels.subarray(hiddenOffset, hiddenOffset + 4));

    await Pipeline.applyAfterGlobalStage(
      pixels, width, height, effectLayer('glow', 100), undefined, false, { spatialScale: 1 }
    );

    const visibleOffset = (15 * width + 22) * 4;
    assert.equal(pixels[visibleOffset], 121, '全不透明邻域继续保持既有柔光强度');
    assert.equal(pixels[visibleOffset], pixels[visibleOffset + 1]);
    assert.equal(pixels[visibleOffset + 1], pixels[visibleOffset + 2]);
    assert.deepEqual(Array.from(pixels.subarray(hiddenOffset, hiddenOffset + 4)), beforeHidden);
  });

  test('clamped sampling applies an enabled effect to image borders and tiny rasters', async () => {
    const pixels = opaqueGray(3, 3, 96);
    const before = Array.from(pixels);
    await Pipeline.applyAfterGlobalStage(
      pixels, 3, 3, effectLayer('glow', 100), undefined, false, { spatialScale: 1 }
    );
    assert.notDeepEqual(Array.from(pixels), before);
    for (let offset = 3; offset < pixels.length; offset += 4) assert.equal(pixels[offset], 255);
  });
});
