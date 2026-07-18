import assert from 'node:assert/strict';
import test, { describe } from 'node:test';
import {
  composeProjectiveTransforms,
  estimateProjectiveTransform,
  invertProjectiveTransform,
  mapProjectivePoint,
  projectiveFromSimilarity,
  scaleProjectiveTransform,
  solveProjectivePoseGraph
} from '../entry/src/main/ets/services/workflow/ProjectiveAlignmentMath.ts';
import {
  estimateDenseProjectiveFlow,
  mapDenseFlowPoint
} from '../entry/src/main/ets/services/workflow/DenseFlowAlignmentMath.ts';
import {
  shrinkAdvancedAlignmentCropBounds
} from '../entry/src/main/ets/services/workflow/AdvancedAlignmentCropMath.ts';

describe('projective and dense alignment math', () => {
test('完整单应、异常点剔除与局部位移场保持稳定', () => {
  const expected = { h: [1.018, 0.027, 12.4, -0.019, 1.011, -7.3, 0.00031, -0.00019, 1] };
  const matches = [];
  for (let y = 20; y <= 180; y += 40) {
    for (let x = 20; x <= 260; x += 40) {
      const target = mapProjectivePoint(expected, { x, y });
      matches.push({ source: { x, y }, target, weight: 1 });
    }
  }
  for (let index = 0; index < 8; index += 1) {
    matches.push({
      source: { x: 17 + index * 29, y: 13 + index * 17 },
      target: { x: 290 - index * 11, y: 15 + index * 9 },
      weight: 1
    });
  }
  const estimated = estimateProjectiveTransform(matches, 0.8, 520);
  assert.ok(estimated);
  assert.ok(estimated.inliers.length >= 35, `inliers: ${estimated.inliers.length}`);
  assert.ok(estimated.medianResidual < 0.001);
  for (const point of [{ x: 0, y: 0 }, { x: 300, y: 0 }, { x: 300, y: 210 }, { x: 80, y: 120 }]) {
    const a = mapProjectivePoint(expected, point);
    const b = mapProjectivePoint(estimated.transform, point);
    assert.ok(Math.hypot(a.x - b.x, a.y - b.y) < 0.02);
  }
  const identity = composeProjectiveTransforms(invertProjectiveTransform(expected), expected);
  const roundTrip = mapProjectivePoint(identity, { x: 87, y: 66 });
  assert.ok(Math.hypot(roundTrip.x - 87, roundTrip.y - 66) < 0.000001);

  const thumbnail = projectiveFromSimilarity(160, 120, 4, -3, 0.02, 1.01);
  const full = scaleProjectiveTransform(thumbnail, 4, 4, 4, 4);
  const thumbPoint = mapProjectivePoint(thumbnail, { x: 40, y: 30 });
  const fullPoint = mapProjectivePoint(full, { x: 160, y: 120 });
  assert.ok(Math.hypot(fullPoint.x - thumbPoint.x * 4, fullPoint.y - thumbPoint.y * 4) < 0.000001);

  const reference = createTexture(168, 120);
  const actual = { h: [1, 0.004, 4.2, -0.003, 1, -3.1, 0.00008, -0.00006, 1] };
  const current = warpFromReference(reference, actual);
  const initial = projectiveFromSimilarity(reference.width, reference.height, 4, -3, 0, 1);
  const field = estimateDenseProjectiveFlow(reference, current, initial, 28, 7, 5);
  assert.ok(field, '纹理图应产生可用稠密配准场');
  assert.ok(field.validNodeCount >= 8, `valid dense nodes: ${field.validNodeCount}`);
  assert.ok(field.confidence > 0.18);
  const probe = { x: 92, y: 73 };
  const desired = mapProjectivePoint(actual, probe);
  const mapped = mapDenseFlowPoint(field, probe);
  assert.ok(Math.hypot(desired.x - mapped.x, desired.y - mapped.y) < 1.4,
    `dense error: ${Math.hypot(desired.x - mapped.x, desired.y - mapped.y)}`);
});

test('全局单应姿态图固定参考帧并联合消费闭环约束', () => {
  const edge01 = { h: [1, 0.01, 40, -0.005, 1, 2, 0.00002, 0, 1] };
  const edge12 = { h: [1, -0.008, 38, 0.004, 1, -1, -0.00001, 0.00001, 1] };
  const expected02 = composeProjectiveTransforms(edge01, edge12);
  const solution = solveProjectivePoseGraph(3, [
    { referenceIndex: 0, currentIndex: 1, transform: edge01, confidence: 0.9, inlierCount: 30 },
    { referenceIndex: 1, currentIndex: 2, transform: edge12, confidence: 0.88, inlierCount: 28 },
    { referenceIndex: 0, currentIndex: 2, transform: expected02, confidence: 0.82, inlierCount: 25 }
  ], 0, [0, 1, 2], [-1, 0, 1], 12);
  assert.deepEqual(solution.poses[0].h, [1, 0, 0, 0, 1, 0, 0, 0, 1]);
  const expectedPoint = mapProjectivePoint(expected02, { x: 120, y: 80 });
  const actualPoint = mapProjectivePoint(solution.poses[2], { x: 120, y: 80 });
  assert.ok(Math.hypot(expectedPoint.x - actualPoint.x, expectedPoint.y - actualPoint.y) < 0.001);
});

test('高级配准公共裁切框只保留全部像素都可逆向采样的区域', () => {
  const nodes = [];
  for (const y of [0, 99]) {
    for (const x of [0, 99]) {
      nodes.push({ referenceX: x, referenceY: y, residualX: 0, residualY: 0, confidence: 1 });
    }
  }
  const field = {
    width: 100,
    height: 100,
    columns: 2,
    rows: 2,
    spacingX: 99,
    spacingY: 99,
    projective: { h: [1, 0, 20, 0, 1, 10, 0, 0, 1] },
    nodes,
    validNodeCount: 4,
    confidence: 1
  };
  const bounds = { left: 0, top: 0, right: 99, bottom: 99 };
  shrinkAdvancedAlignmentCropBounds(bounds, 100, 100, field);
  assert.ok(bounds.left >= 0 && bounds.left < 1);
  assert.ok(bounds.top >= 0 && bounds.top < 1);
  assert.ok(bounds.right <= 79.5 && bounds.right >= 77);
  assert.ok(bounds.bottom <= 89.5 && bounds.bottom >= 87);
});
});

function createTexture(width, height) {
  const pixels = new Float32Array(width * height);
  for (let y = 0; y < height; y += 1) {
    for (let x = 0; x < width; x += 1) {
      pixels[y * width + x] = Math.max(0, Math.min(1,
        0.45 + Math.sin(x * 0.19 + y * 0.03) * 0.16 +
        Math.cos(y * 0.17 - x * 0.04) * 0.13 +
        Math.sin(x * 0.51) * Math.cos(y * 0.37) * 0.08));
    }
  }
  return { pixels, width, height };
}

function sample(image, x, y) {
  if (x < 0 || y < 0 || x > image.width - 1 || y > image.height - 1) return 0;
  const x0 = Math.floor(x);
  const y0 = Math.floor(y);
  const x1 = Math.min(image.width - 1, x0 + 1);
  const y1 = Math.min(image.height - 1, y0 + 1);
  const fx = x - x0;
  const fy = y - y0;
  return (image.pixels[y0 * image.width + x0] * (1 - fx) + image.pixels[y0 * image.width + x1] * fx) * (1 - fy) +
    (image.pixels[y1 * image.width + x0] * (1 - fx) + image.pixels[y1 * image.width + x1] * fx) * fy;
}

function warpFromReference(reference, transform) {
  const inverse = invertProjectiveTransform(transform);
  const pixels = new Float32Array(reference.pixels.length);
  for (let y = 0; y < reference.height; y += 1) {
    for (let x = 0; x < reference.width; x += 1) {
      const point = mapProjectivePoint(inverse, { x, y });
      pixels[y * reference.width + x] = sample(reference, point.x, point.y);
    }
  }
  return { pixels, width: reference.width, height: reference.height };
}
