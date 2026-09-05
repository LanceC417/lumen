import assert from 'node:assert/strict';
import {
  applyLongExposureSmoothing,
  removeMovingObjectsStripe,
  repairTrailGapsStripe,
  robustDenoiseStripe
} from '../entry/src/main/ets/services/workflow/StackModeMath.ts';
import test, { describe } from 'node:test';

describe('stack mode math', () => {
test('stack mode math 模块行为保持稳定', () => {
  const noisySamples = [
    new Uint8Array([100, 100, 100, 255]),
    new Uint8Array([102, 99, 101, 255]),
    new Uint8Array([250, 0, 250, 255])
  ];
  const denoised = new Uint8Array(4);
  robustDenoiseStripe(noisySamples, denoised, 1, 100);
  assert.deepEqual(Array.from(denoised), [101, 100, 101, 255]);
  const neutralRejection = new Uint8Array(4);
  robustDenoiseStripe([
    new Uint8Array([10, 10, 10, 255]),
    new Uint8Array([10, 10, 10, 255]),
    new Uint8Array([250, 250, 250, 255])
  ], neutralRejection, 1, 0);
  assert.deepEqual(Array.from(neutralRejection), [90, 90, 90, 255],
    'zero rejection strength must be a pure arithmetic mean');

  const movingSamples = [
    new Uint8Array([20, 20, 20, 255]),
    new Uint8Array([220, 220, 220, 255]),
    new Uint8Array([22, 22, 22, 255])
  ];
  const removed = new Uint8Array(4);
  removeMovingObjectsStripe(movingSamples, removed, 1, 80);
  assert.deepEqual(Array.from(removed), [22, 22, 22, 255]);

  const transparentEdge = [
    new Uint8Array([120, 120, 120, 255]),
    new Uint8Array([0, 0, 0, 0]),
    new Uint8Array([124, 124, 124, 255])
  ];
  const alphaAwareDenoise = new Uint8Array(4);
  robustDenoiseStripe(transparentEdge, alphaAwareDenoise, 1, 0);
  assert.deepEqual(Array.from(alphaAwareDenoise), [122, 122, 122, 255],
    '透明对齐边不能作为黑色样本压暗堆栈');
  const alphaAwareRemoval = new Uint8Array(4);
  removeMovingObjectsStripe(transparentEdge, alphaAwareRemoval, 1, 80);
  assert.deepEqual(Array.from(alphaAwareRemoval), [122, 122, 122, 255]);

  const partialMoving = new Uint8Array(4);
  removeMovingObjectsStripe([
    new Uint8Array([20, 20, 20, 32]),
    new Uint8Array([210, 210, 210, 255])
  ], partialMoving, 1, 100);
  // 堆栈结果的 alpha 表示“是否被观测到”，不是覆盖率均值。此前写 144 会让下游
  // normalizeAlphaStripe 按 255/144 反预乘，把已经非预乘的 210 二次放大到 255。
  assert.deepEqual(Array.from(partialMoving), [210, 210, 210, 255],
    '部分透明的运动样本不能压过完整覆盖样本，且不得留下会被二次反预乘的部分 alpha');

  const empty = new Uint8Array(4);
  robustDenoiseStripe([new Uint8Array(4), new Uint8Array(4)], empty, 1, 50);
  assert.deepEqual(Array.from(empty), [0, 0, 0, 0]);

  const average = new Uint8Array([100, 100, 100, 255]);
  applyLongExposureSmoothing(average, new Uint8Array([20, 20, 20, 255]), 50);
  assert.deepEqual(Array.from(average), [60, 60, 60, 255]);

  const trail = new Uint8Array(5 * 3 * 4);
  for (let index = 0; index < 5 * 3; index += 1) trail[index * 4 + 3] = 255;
  trail[(1 * 5 + 1) * 4] = 200;
  trail[(1 * 5 + 3) * 4] = 200;
  repairTrailGapsStripe(trail, 5, 3, 1);
  assert.equal(trail[(1 * 5 + 2) * 4], 200);
});
});
