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

  test('soft glow and highlight bloom spread through a dense 2D neighborhood without cardinal ghosts', async () => {
    for (const [name, halfSize, radius] of [['glow', 2, 7], ['highlightBloom', 4, 7]]) {
      const width = 41, height = 41;
      const pixels = opaqueGray(width, height, 0);
      for (let y = 20 - halfSize; y <= 20 + halfSize; y++) {
        for (let x = 20 - halfSize; x <= 20 + halfSize; x++) {
          const offset = (y * width + x) * 4;
          pixels[offset] = pixels[offset + 1] = pixels[offset + 2] = 255;
        }
      }
      await Pipeline.applyAfterGlobalStage(
        pixels, width, height, effectLayer(name, 100), undefined, false, { spatialScale: 1 }
      );
      const cardinal = pixels[(20 * width + 20 + radius) * 4];
      const diagonal = pixels[((20 + radius) * width + 20 + radius) * 4];
      assert.ok(diagonal > 0, `${name} must illuminate diagonal neighbors inside the same radius`);
      assert.ok(diagonal >= cardinal * 0.5,
        `${name} diagonal response must be a dense blur, not four isolated cardinal samples`);
    }
  });

  test('reference-scale work raster keeps preview and export landscape effects visually equivalent', async () => {
    const width = 31, height = 23, scale = 4;
    const preview = opaqueGray(width, height, 0);
    for (let y = 0; y < height; y++) for (let x = 0; x < width; x++) {
      const offset = (y * width + x) * 4;
      const value = (x * 17 + y * 23) % 256;
      preview[offset] = preview[offset + 1] = preview[offset + 2] = value;
    }
    const exported = new Uint8Array(width * scale * height * scale * 4);
    for (let y = 0; y < height * scale; y++) for (let x = 0; x < width * scale; x++) {
      const source = (Math.floor(y / scale) * width + Math.floor(x / scale)) * 4;
      exported.set(preview.subarray(source, source + 4), (y * width * scale + x) * 4);
    }
    const combined = effectLayer('glow', 80);
    combined.highlightBloom = 60;
    combined.gradientSmoothing = 50;
    await Pipeline.applyAfterGlobalStage(
      preview, width, height, combined, undefined, false, { spatialScale: 1 }
    );
    await Pipeline.applyAfterGlobalStage(
      exported, width * scale, height * scale, combined, undefined, false, { spatialScale: scale }
    );
    let maximumDifference = 0;
    for (let y = 0; y < height; y++) for (let x = 0; x < width; x++) for (let channel = 0; channel < 3; channel++) {
      const previewValue = preview[(y * width + x) * 4 + channel];
      const exportValue = exported[((y * scale + 2) * width * scale + x * scale + 2) * 4 + channel];
      maximumDifference = Math.max(maximumDifference, Math.abs(previewValue - exportValue));
    }
    assert.ok(maximumDifference <= 4, `normalized preview/export difference was ${maximumDifference}`);
  });
});
