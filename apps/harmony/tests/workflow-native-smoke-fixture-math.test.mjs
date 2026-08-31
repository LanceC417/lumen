import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import { createWorkflowSmokePixels } from '../entry/src/main/ets/services/dev/WorkflowSmokeFixtureMath.ts';
import { estimatePanoramaPair } from '../entry/src/main/ets/services/workflow/PanoramaAlignmentMath.ts';
import { estimateSubpixelSimilarity } from '../entry/src/main/ets/services/workflow/MultiScaleAlignmentMath.ts';
import { assessSkyScene, createSkyMaskCoverage, createStarMaskCoverage } from '../entry/src/main/ets/services/editor/SemanticMaskMath.ts';

const kinds = ['hdr', 'focus-stack', 'panorama', 'stack', 'milky-way-star-reduction', 'timelapse'];

function mean(pixels) {
  let total = 0;
  for (let offset = 0; offset < pixels.length; offset += 4) {
    total += pixels[offset] * 0.2126 + pixels[offset + 1] * 0.7152 + pixels[offset + 2] * 0.0722;
  }
  return total / (pixels.length / 4);
}

function luma(pixels, width = 320, height = 240) {
  const values = new Float32Array(width * height);
  for (let index = 0; index < values.length; index += 1) {
    values[index] = (pixels[index * 4] * 0.2126 + pixels[index * 4 + 1] * 0.7152 +
      pixels[index * 4 + 2] * 0.0722) / 255;
  }
  return { pixels: values, width, height };
}

function bandEnergy(pixels, band) {
  let energy = 0;
  for (let y = band * 80 + 8; y < (band + 1) * 80 - 8; y += 1) {
    for (let x = 40; x < 280; x += 1) {
      const offset = (y * 320 + x) * 4;
      energy += Math.abs(pixels[offset] - pixels[offset - 4]);
      energy += Math.abs(pixels[offset] - pixels[offset - 320 * 4]);
    }
  }
  return energy;
}

// WorkflowRasterService.fitLongEdge produces 768x576 proxies for this 3-frame
// 320x240 source set. Model ImageKit's ordinary bilinear resize and byte rounding;
// the actual device smoke still checks the platform decoder itself.
function registrationPixels(pixels, width, height) {
  const resized = new Uint8Array(width * height * 4);
  for (let y = 0; y < height; y += 1) {
    for (let x = 0; x < width; x += 1) {
      const sourceX = Math.max(0, Math.min(319, (x + 0.5) * 320 / width - 0.5));
      const sourceY = Math.max(0, Math.min(239, (y + 0.5) * 240 / height - 0.5));
      const x0 = Math.floor(sourceX);
      const y0 = Math.floor(sourceY);
      const x1 = Math.min(319, x0 + 1);
      const y1 = Math.min(239, y0 + 1);
      const fractionX = sourceX - x0;
      const fractionY = sourceY - y0;
      for (let channel = 0; channel < 3; channel += 1) {
        const top = pixels[(y0 * 320 + x0) * 4 + channel] * (1 - fractionX) +
          pixels[(y0 * 320 + x1) * 4 + channel] * fractionX;
        const bottom = pixels[(y1 * 320 + x0) * 4 + channel] * (1 - fractionX) +
          pixels[(y1 * 320 + x1) * 4 + channel] * fractionX;
        resized[(y * width + x) * 4 + channel] = Math.round(top * (1 - fractionY) + bottom * fractionY);
      }
      resized[(y * width + x) * 4 + 3] = 255;
    }
  }
  return resized;
}

function registrationProxy(pixels, width, height) {
  return luma(registrationPixels(pixels, width, height), width, height);
}

function maskedGalaxyProxy(pixels, width, height) {
  const rgba = registrationPixels(pixels, width, height);
  // Same masks, options, and byte-rounded combination as prepareGalaxyRaster.
  const sky = createSkyMaskCoverage(rgba, width, height,
    { sensitivity: 0.58, featherRadius: 3, edgeProtection: 0.72 });
  const stars = createStarMaskCoverage(rgba, width, height,
    { sensitivity: 0.66, radius: 1.4, minimumBrightness: 36, colorProtection: 0.14 });
  const values = luma(rgba, width, height).pixels;
  const skyPixels = new Float32Array(values.length);
  const groundPixels = new Float32Array(values.length);
  for (let index = 0; index < values.length; index += 1) {
    skyPixels[index] = values[index] * Math.round(stars[index] * sky[index] / 255) / 255;
    groundPixels[index] = values[index] * (255 - sky[index]) / 255;
  }
  return {
    sky: { pixels: skyPixels, width, height },
    ground: { pixels: groundPixels, width, height }
  };
}

describe('native workflow smoke fixture pixels', () => {
  test('all six kinds are deterministic, opaque, and honor custom dimensions', () => {
    for (const kind of kinds) {
      const first = createWorkflowSmokePixels(kind, 0, 96, 64);
      assert.equal(first.length, 96 * 64 * 4);
      assert.deepEqual(first, createWorkflowSmokePixels(kind, 0, 96, 64));
      for (let offset = 3; offset < first.length; offset += 4) assert.equal(first[offset], 255);
      first[0] = 0;
      assert.notEqual(createWorkflowSmokePixels(kind, 0, 96, 64)[0], 0, 'calls must not share mutable buffers');
    }
  });

  test('HDR has three ordered exposures with linear-light -1/0/+1 EV ratios', () => {
    const frames = [0, 1, 2].map((index) => createWorkflowSmokePixels('hdr', index));
    assert.ok(mean(frames[0]) < mean(frames[1]));
    assert.ok(mean(frames[1]) < mean(frames[2]));
    const decode = (value) => value / 255 <= 0.04045
      ? value / 255 / 12.92 : ((value / 255 + 0.055) / 1.055) ** 2.4;
    const middleValue = frames[1][0];
    assert.ok(middleValue > 30 && middleValue < 160);
    assert.ok(Math.abs(decode(frames[0][0]) / decode(middleValue) - 0.5) < 0.025);
    assert.ok(Math.abs(decode(frames[2][0]) / decode(middleValue) - 2) < 0.04);
  });

  test('focus frames expose different sharp thirds and retain shared corner anchors', () => {
    const frames = [0, 1, 2].map((index) => createWorkflowSmokePixels('focus-stack', index));
    for (let band = 0; band < 3; band += 1) {
      const sharp = bandEnergy(frames[band], band);
      for (let index = 0; index < 3; index += 1) {
        // Moderate defocus still gives >35% gradient-energy separation while
        // retaining enough common structure for the real tripod registration.
        if (index !== band) assert.ok(sharp > bandEnergy(frames[index], band) * 1.35);
      }
      assert.deepEqual(frames[band].subarray(0, 28 * 4), frames[0].subarray(0, 28 * 4));
    }
  });

  test('focus frames pass production similarity registration at native and 768px proxy sizes', () => {
    const frames = [0, 1, 2].map((index) => createWorkflowSmokePixels('focus-stack', index));
    for (const [width, height] of [[320, 240], [768, 576]]) {
      const images = frames.map((frame) => registrationProxy(frame, width, height));
      // Same second-frame reference and search bounds as the native smoke and TaskPool.
      for (const index of [0, 2]) {
        const result = estimateSubpixelSimilarity(images[1], images[index], 0.18, Math.PI * 8 / 180, 0.08);
        const evidence = JSON.stringify({ width, height, index, ...result });
        // Keep a margin above the unchanged production gates: score>=0.08,
        // confidence>=0.18 and overlap>=0.68.
        assert.ok(result.score > 0.65, evidence);
        assert.ok(result.confidence > 0.4, evidence);
        assert.ok(result.overlapRatio > 0.99, evidence);
        assert.ok(Math.abs(result.dx) < 0.5 && Math.abs(result.dy) < 0.5, evidence);
        assert.ok(Math.abs(result.rotationRadians) < 0.001 && Math.abs(result.scale - 1) < 0.001, evidence);
      }
    }
  });

  test('panorama overlap is pixel-exact and recovered by the production matcher', () => {
    const frames = [0, 1, 2].map((index) => createWorkflowSmokePixels('panorama', index));
    for (let index = 1; index < frames.length; index += 1) {
      for (let y = 0; y < 240; y += 1) {
        assert.deepEqual(frames[index - 1].subarray((y * 320 + 128) * 4, (y + 1) * 320 * 4),
          frames[index].subarray(y * 320 * 4, (y * 320 + 192) * 4));
      }
      const result = estimatePanoramaPair(luma(frames[index - 1]), luma(frames[index]));
      assert.equal(result.rejectedReason, '');
      assert.ok(Math.abs(result.transform.tx - 128) < 1);
      assert.ok(Math.abs(result.transform.ty) < 1);
      assert.ok(result.inlierCount >= 6);
    }
  });

  test('stack frames differ only by bounded deterministic sensor-like noise', () => {
    const first = createWorkflowSmokePixels('stack', 0);
    const second = createWorkflowSmokePixels('stack', 1);
    let changed = 0;
    for (let offset = 0; offset < first.length; offset += 4) {
      for (let channel = 0; channel < 3; channel += 1) {
        const delta = Math.abs(first[offset + channel] - second[offset + channel]);
        assert.ok(delta <= 8);
        if (delta > 0) changed += 1;
      }
    }
    assert.ok(changed > first.length / 2);
    assert.ok(Math.abs(mean(first) - mean(second)) < 0.1);
  });

  test('galaxy has stable ground and fixed star positions with tiny brightness variation', () => {
    const first = createWorkflowSmokePixels('milky-way-star-reduction', 0);
    const second = createWorkflowSmokePixels('milky-way-star-reduction', 1);
    assert.deepEqual(first.subarray(160 * 320 * 4), second.subarray(160 * 320 * 4));
    assert.notDeepEqual(first.subarray(0, 160 * 320 * 4), second.subarray(0, 160 * 320 * 4));
    let peaks = 0;
    for (let offset = 0; offset < 160 * 320 * 4; offset += 4) {
      if (first[offset] >= 180) peaks += 1;
      for (let channel = 0; channel < 3; channel += 1) {
        assert.ok(Math.abs(first[offset + channel] - second[offset + channel]) <= 1);
      }
    }
    assert.ok(peaks >= 300);
    assert.equal(assessSkyScene(first, 320, 240, 0.65).plausible, true);
  });

  test('galaxy passes real sky/star and ground masked registration at the 768px proxy size', () => {
    const frames = [0, 1, 2].map((index) =>
      maskedGalaxyProxy(createWorkflowSmokePixels('milky-way-star-reduction', index), 768, 576));
    for (const coordinate of ['sky', 'ground']) {
      for (const index of [0, 2]) {
        const result = estimateSubpixelSimilarity(frames[1][coordinate], frames[index][coordinate],
          0.18, Math.PI * 8 / 180, 0.08);
        const evidence = JSON.stringify({ coordinate, index, ...result });
        assert.ok(result.score > 0.9, evidence);
        assert.ok(result.confidence > 0.18, evidence);
        assert.ok(result.overlapRatio > 0.99, evidence);
        // This fixture checks zero-motion geometry, not moving-star accuracy.
        assert.ok(Math.abs(result.dx) < 0.5 && Math.abs(result.dy) < 0.5, evidence);
        assert.ok(Math.abs(result.rotationRadians) < 0.001 && Math.abs(result.scale - 1) < 0.001, evidence);
      }
    }
  });

  test('timelapse supplies twelve unique frames with mild exposure changes', () => {
    const means = [];
    for (let index = 0; index < 12; index += 1) {
      means.push(mean(createWorkflowSmokePixels('timelapse', index)));
    }
    assert.equal(new Set(means).size, 12);
    assert.ok(Math.max(...means) - Math.min(...means) > 5);
    assert.ok(Math.max(...means) - Math.min(...means) < 20);
  });

  test('invalid dimensions, unsupported kinds, and out-of-range indices fail before allocation', () => {
    assert.throws(() => createWorkflowSmokePixels('unknown', 0), /Unsupported/);
    for (const index of [-1, 0.5, NaN, 3]) assert.throws(() => createWorkflowSmokePixels('hdr', index), /index/);
    assert.throws(() => createWorkflowSmokePixels('timelapse', 12), /index/);
    for (const [width, height] of [[0, 240], [31, 240], [320.5, 240], [NaN, 240], [2049, 32], [2048, 1024]]) {
      assert.throws(() => createWorkflowSmokePixels('hdr', 0, width, height), /dimensions/);
    }
  });
});
