import assert from 'node:assert/strict';
import {
  composeMotionObjectStripe,
  composeTransientAwareGalaxyStripe,
  detectMotionObjectCandidates,
  detectTransientTrailCandidates,
  resolveMotionObjectDecision,
  resolveTransientDecision
} from '../entry/src/main/ets/services/workflow/TemporalCandidateMath.ts';
import test, { describe } from 'node:test';

describe('temporal candidate math', () => {
test('temporal candidate math 模块行为保持稳定', () => {
  function lumaFrames(count, width, height, value = 24) {
    return Array.from({ length: count }, () => new Uint8Array(width * height).fill(value));
  }

  function rgbaFrames(count, width, height, value = 24) {
    const frames = [];
    for (let frameIndex = 0; frameIndex < count; frameIndex += 1) {
      const frame = new Uint8Array(width * height * 4);
      for (let pixel = 0; pixel < width * height; pixel += 1) {
        frame[pixel * 4] = value;
        frame[pixel * 4 + 1] = value;
        frame[pixel * 4 + 2] = value;
        frame[pixel * 4 + 3] = 255;
      }
      frames.push(frame);
    }
    return frames;
  }

  const trailWidth = 64;
  const trailHeight = 48;
  const trailLuma = lumaFrames(5, trailWidth, trailHeight, 22);
  // 所有帧都有相同星点，不应被当作瞬态候选。
  for (let frameIndex = 0; frameIndex < trailLuma.length; frameIndex += 1) {
    trailLuma[frameIndex][8 * trailWidth + 8] = 230;
    trailLuma[frameIndex][31 * trailWidth + 50] = 210;
  }
  // 第 3 帧出现一条真实的细长时序亮度离群轨迹。
  for (let step = 0; step < 28; step += 1) {
    const x = 14 + step;
    const y = 10 + Math.floor(step / 2);
    trailLuma[2][y * trailWidth + x] = 245;
  }
  const sourceIds = ['sky-a', 'sky-b', 'sky-c', 'sky-d', 'sky-e'];
  const trailDetection = detectTransientTrailCandidates(
    trailLuma, trailWidth, trailHeight, sourceIds, 65
  );
  assert.equal(trailDetection.candidates.length, 1);
  assert.equal(trailDetection.candidates[0].sourceAssetId, 'sky-c');
  assert.ok(trailDetection.candidates[0].elongation > 2.15);
  assert.equal(resolveTransientDecision(trailDetection.candidates[0].candidateId, undefined), 'delete');
  assert.equal(resolveTransientDecision(trailDetection.candidates[0].candidateId, [{
    candidateId: trailDetection.candidates[0].candidateId,
    action: 'separate-output'
  }]), 'separate-output');
  assert.equal(
    detectTransientTrailCandidates(trailLuma, trailWidth, trailHeight, sourceIds, 65).candidates[0].candidateId,
    trailDetection.candidates[0].candidateId
  );

  const trailRgba = rgbaFrames(5, trailWidth, trailHeight, 22);
  for (let step = 0; step < 28; step += 1) {
    const x = 14 + step;
    const y = 10 + Math.floor(step / 2);
    const offset = (y * trailWidth + x) * 4;
    trailRgba[2][offset] = 245;
    trailRgba[2][offset + 1] = 245;
    trailRgba[2][offset + 2] = 245;
  }
  const separatedMain = new Uint8Array(trailWidth * trailHeight * 4);
  const separatedLayer = new Uint8Array(separatedMain.length);
  composeTransientAwareGalaxyStripe(
    trailRgba,
    separatedMain,
    separatedLayer,
    trailWidth,
    0,
    trailWidth,
    trailHeight,
    trailDetection,
    [{ candidateId: trailDetection.candidates[0].candidateId, action: 'separate-output' }]
  );
  const trailPixel = (16 * trailWidth + 26) * 4;
  assert.equal(separatedMain[trailPixel], 22);
  assert.ok(separatedLayer[trailPixel + 3] > 0);

  const keptMain = new Uint8Array(trailWidth * trailHeight * 4);
  const unusedLayer = new Uint8Array(keptMain.length);
  composeTransientAwareGalaxyStripe(
    trailRgba,
    keptMain,
    unusedLayer,
    trailWidth,
    0,
    trailWidth,
    trailHeight,
    trailDetection,
    [{ candidateId: trailDetection.candidates[0].candidateId, action: 'keep' }]
  );
  assert.equal(keptMain[trailPixel], 245);
  assert.equal(unusedLayer[trailPixel + 3], 0);

  const motionWidth = 48;
  const motionHeight = 32;
  const motionLuma = lumaFrames(4, motionWidth, motionHeight, 30);
  for (let y = 9; y < 18; y += 1) {
    for (let x = 17; x < 23; x += 1) {
      motionLuma[1][y * motionWidth + x] = 210;
    }
  }
  const motionDetection = detectMotionObjectCandidates(
    motionLuma, motionWidth, motionHeight, ['a', 'b', 'c', 'd'], 70
  );
  assert.equal(motionDetection.candidates.length, 1);
  assert.equal(motionDetection.candidates[0].sourceAssetId, 'b');
  assert.equal(resolveMotionObjectDecision(motionDetection.candidates[0].candidateId, undefined), 'delete');
  assert.equal(resolveMotionObjectDecision(motionDetection.candidates[0].candidateId, [{
    candidateId: motionDetection.candidates[0].candidateId,
    action: 'keep'
  }]), 'keep');

  const motionRgba = rgbaFrames(4, motionWidth, motionHeight, 30);
  for (let y = 9; y < 18; y += 1) {
    for (let x = 17; x < 23; x += 1) {
      const offset = (y * motionWidth + x) * 4;
      motionRgba[1][offset] = 210;
      motionRgba[1][offset + 1] = 210;
      motionRgba[1][offset + 2] = 210;
    }
  }
  const removedMotion = new Uint8Array(motionWidth * motionHeight * 4);
  composeMotionObjectStripe(
    motionRgba,
    removedMotion,
    motionWidth,
    0,
    motionWidth,
    motionHeight,
    motionDetection,
    undefined,
    70
  );
  const motionPixel = (12 * motionWidth + 19) * 4;
  assert.equal(removedMotion[motionPixel], 30);

  const keptMotion = new Uint8Array(motionWidth * motionHeight * 4);
  composeMotionObjectStripe(
    motionRgba,
    keptMotion,
    motionWidth,
    0,
    motionWidth,
    motionHeight,
    motionDetection,
    [{ candidateId: motionDetection.candidates[0].candidateId, action: 'keep' }],
    70
  );
  assert.equal(keptMotion[motionPixel], 210);
});
});
