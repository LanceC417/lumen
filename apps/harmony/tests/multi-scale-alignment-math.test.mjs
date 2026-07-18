import assert from 'node:assert/strict';
import {
  alignmentOverlapRatio,
  alignmentSimilarityOverlapRatio,
  estimateSubpixelSimilarity,
  estimateSubpixelTranslation,
  sampleAlignmentBilinear
} from '../entry/src/main/ets/services/workflow/MultiScaleAlignmentMath.ts';
import test, { describe } from 'node:test';

describe('multi scale alignment math', () => {
test('multi scale alignment math 模块行为保持稳定', () => {
  function clamp(value, minimum, maximum) {
    return Math.max(minimum, Math.min(maximum, value));
  }

  function similarityExposure(source, dx, dy, rotationRadians, scale, gain, lift) {
    const pixels = new Float32Array(source.width * source.height);
    const centerX = (source.width - 1) * 0.5;
    const centerY = (source.height - 1) * 0.5;
    const cosine = Math.cos(rotationRadians);
    const sine = Math.sin(rotationRadians);
    for (let y = 0; y < source.height; y += 1) {
      for (let x = 0; x < source.width; x += 1) {
        // current = scale * R * reference + translation，生成当前帧时执行其逆映射。
        const currentX = x - centerX - dx;
        const currentY = y - centerY - dy;
        const referenceX = centerX + (cosine * currentX + sine * currentY) / scale;
        const referenceY = centerY + (-sine * currentX + cosine * currentY) / scale;
        if (referenceX < 0 || referenceY < 0 || referenceX > source.width - 1 ||
          referenceY > source.height - 1) {
          pixels[y * source.width + x] = 0;
        } else {
          pixels[y * source.width + x] = clamp(
            sampleAlignmentBilinear(source, referenceX, referenceY) * gain + lift, 0, 1
          );
        }
      }
    }
    return { pixels, width: source.width, height: source.height };
  }

  function createTexture(width, height) {
    const pixels = new Float32Array(width * height);
    for (let y = 0; y < height; y += 1) {
      for (let x = 0; x < width; x += 1) {
        const ridges = Math.sin(x * 0.071 + y * 0.013) * 0.18 +
          Math.cos(y * 0.097 - x * 0.019) * 0.14;
        const rocks = Math.sin(x * 0.211) * Math.cos(y * 0.167) * 0.11;
        const mountain = y > height * 0.35 + Math.sin(x * 0.035) * 25 ? 0.21 : -0.08;
        const spotX = x - width * 0.68;
        const spotY = y - height * 0.42;
        const spot = Math.exp(-(spotX * spotX + spotY * spotY) / 420) * 0.28;
        pixels[y * width + x] = clamp(0.43 + ridges + rocks + mountain + spot, 0, 1);
      }
    }
    return { pixels, width, height };
  }

  function translatedExposure(source, dx, dy, gain, lift) {
    const pixels = new Float32Array(source.width * source.height);
    for (let y = 0; y < source.height; y += 1) {
      for (let x = 0; x < source.width; x += 1) {
        // current(x + dx, y + dy) = reference(x, y)
        const sampled = sampleAlignmentBilinear(
          source,
          clamp(x - dx, 0, source.width - 1),
          clamp(y - dy, 0, source.height - 1)
        );
        pixels[y * source.width + x] = clamp(sampled * gain + lift, 0, 1);
      }
    }
    return { pixels, width: source.width, height: source.height };
  }

  const reference = createTexture(360, 240);
  const expectedDx = 8.35;
  const expectedDy = -5.60;
  const shifted = translatedExposure(reference, expectedDx, expectedDy, 0.72, 0.11);
  let checkpointCount = 0;
  const estimate = estimateSubpixelTranslation(reference, shifted, 0.18, {
    checkpoint: () => {
      checkpointCount += 1;
    }
  });
  assert.ok(Math.abs(estimate.dx - expectedDx) < 0.65, `dx ${estimate.dx} != ${expectedDx}`);
  assert.ok(Math.abs(estimate.dy - expectedDy) < 0.65, `dy ${estimate.dy} != ${expectedDy}`);
  assert.ok(estimate.score > 0.65, `score too low: ${estimate.score}`);
  assert.ok(estimate.confidence > 0.22, `confidence too low: ${estimate.confidence}`);
  assert.ok(estimate.overlapRatio > 0.93 && estimate.overlapRatio < 0.98);
  assert.ok(checkpointCount > 5, 'long searches must expose cancellation checkpoints');
  assert.equal(estimate.rotationRadians, 0);
  assert.equal(estimate.scale, 1);

  let cancellationCheckpointCount = 0;
  assert.throws(() => estimateSubpixelSimilarity(
    reference, shifted, 0.18, Math.PI * 8 / 180, 0.08,
    {
      checkpoint: () => {
        cancellationCheckpointCount += 1;
        if (cancellationCheckpointCount >= 3) throw new Error('alignment-cancelled-by-test');
      }
    }
  ), /alignment-cancelled-by-test/);
  assert.equal(cancellationCheckpointCount, 3);

  const translatedSimilarity = estimateSubpixelSimilarity(reference, shifted);
  assert.ok(Math.abs(translatedSimilarity.dx - expectedDx) < 0.75);
  assert.ok(Math.abs(translatedSimilarity.dy - expectedDy) < 0.75);
  assert.ok(Math.abs(translatedSimilarity.rotationRadians) < Math.PI * 0.35 / 180,
    `pure translation rotation drift: ${translatedSimilarity.rotationRadians * 180 / Math.PI}°`);
  assert.ok(Math.abs(translatedSimilarity.scale - 1) < 0.006,
    `pure translation scale drift: ${translatedSimilarity.scale}`);

  const expectedSimilarity = {
    dx: 6.4,
    dy: -4.7,
    rotationRadians: 2.35 * Math.PI / 180,
    scale: 1.026
  };
  const transformed = similarityExposure(
    reference,
    expectedSimilarity.dx,
    expectedSimilarity.dy,
    expectedSimilarity.rotationRadians,
    expectedSimilarity.scale,
    0.78,
    0.08
  );
  const similarity = estimateSubpixelSimilarity(reference, transformed);
  assert.ok(Math.abs(similarity.dx - expectedSimilarity.dx) < 0.9,
    `similarity dx ${similarity.dx} != ${expectedSimilarity.dx}`);
  assert.ok(Math.abs(similarity.dy - expectedSimilarity.dy) < 0.9,
    `similarity dy ${similarity.dy} != ${expectedSimilarity.dy}`);
  assert.ok(Math.abs(similarity.rotationRadians - expectedSimilarity.rotationRadians) < Math.PI * 0.55 / 180,
    `rotation ${similarity.rotationRadians * 180 / Math.PI}°`);
  assert.ok(Math.abs(similarity.scale - expectedSimilarity.scale) < 0.009,
    `scale ${similarity.scale}`);
  assert.ok(similarity.score > 0.58, `similarity score too low: ${similarity.score}`);
  assert.ok(similarity.overlapRatio > 0.82 && similarity.overlapRatio < 0.99,
    `similarity overlap: ${similarity.overlapRatio}`);

  const flat = {
    pixels: new Float32Array(180 * 120).fill(0.5),
    width: 180,
    height: 120
  };
  const flatEstimate = estimateSubpixelTranslation(flat, flat);
  assert.ok(flatEstimate.score < 0 || flatEstimate.confidence < 0.05);
  const flatSimilarity = estimateSubpixelSimilarity(flat, flat);
  assert.ok(flatSimilarity.score < 0 || flatSimilarity.confidence < 0.05);

  const repeatedPixels = new Float32Array(240 * 160);
  for (let y = 0; y < 160; y += 1) {
    for (let x = 0; x < 240; x += 1) {
      repeatedPixels[y * 240 + x] = 0.5 + Math.sin(x * Math.PI / 6) * 0.35;
    }
  }
  const repeated = { pixels: repeatedPixels, width: 240, height: 160 };
  const repeatedEstimate = estimateSubpixelTranslation(repeated, repeated);
  assert.ok(repeatedEstimate.confidence < 0.18, `repeated pattern confidence: ${repeatedEstimate.confidence}`);
  const repeatedSimilarity = estimateSubpixelSimilarity(repeated, repeated);
  assert.ok(repeatedSimilarity.confidence < 0.18,
    `repeated similarity confidence: ${repeatedSimilarity.confidence}`);

  assert.ok(Math.abs(alignmentOverlapRatio(100, 80, 10, -8) - 0.81) < 0.000001);
  assert.equal(alignmentOverlapRatio(100, 80, 110, 0), 0);
  assert.ok(Math.abs(alignmentSimilarityOverlapRatio(100, 80, 10, -8, 0, 1) - 0.81) < 0.000001);
  assert.ok(Number.isNaN(sampleAlignmentBilinear(reference, -0.1, 0)));
  assert.throws(() => estimateSubpixelTranslation(reference, { ...shifted, width: 359 }), /identical|dimensions/);
  assert.throws(() => estimateSubpixelSimilarity(reference, shifted, 0.18, Math.PI / 2), /rotation/);
  assert.throws(() => estimateSubpixelSimilarity(reference, shifted, 0.18, 0, 0.5), /scale/);
});
});
