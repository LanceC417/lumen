import assert from 'node:assert/strict';
import {
  buildPanoramaSeamPath,
  calculatePanoramaTransformBounds,
  composePanoramaTransforms,
  estimatePanoramaPair,
  findPanoramaMinimumEnergySeam,
  invertPanoramaTransform,
  panoramaIdentityTransform,
  panoramaPhotometricGains,
  preparePanoramaFeatures,
  estimatePanoramaPreparedPair,
  panoramaSeamCurrentWeight,
  panoramaTransformPoint,
  rotatePanoramaPoses,
  scalePanoramaPose,
  solvePanoramaGraph
} from '../entry/src/main/ets/services/workflow/PanoramaAlignmentMath.ts';
import test, { describe } from 'node:test';

describe('panorama alignment math', () => {
test('panorama alignment math 模块行为保持稳定', () => {
  function clamp(value, minimum, maximum) {
    return Math.max(minimum, Math.min(maximum, value));
  }

  function texture(width, height) {
    const pixels = new Float32Array(width * height);
    for (let y = 0; y < height; y += 1) {
      for (let x = 0; x < width; x += 1) {
        const mountain = y > 70 + Math.sin(x * 0.051) * 22 ? 0.19 : -0.08;
        const rock = Math.sin(x * 0.173 + y * 0.037) * 0.13 +
          Math.cos(y * 0.149 - x * 0.021) * 0.12;
        const detail = Math.sin(x * 0.49) * Math.cos(y * 0.37) * 0.045;
        const spotX = x - 104;
        const spotY = y - 63;
        const spot = Math.exp(-(spotX * spotX + spotY * spotY) / 170) * 0.32;
        pixels[y * width + x] = clamp(0.48 + mountain + rock + detail + spot, 0, 1);
      }
    }
    return { pixels, width, height };
  }

  function sample(image, x, y) {
    if (x < 0 || y < 0 || x > image.width - 1 || y > image.height - 1) {
      return 0;
    }
    const x0 = Math.floor(x);
    const y0 = Math.floor(y);
    const x1 = Math.min(image.width - 1, x0 + 1);
    const y1 = Math.min(image.height - 1, y0 + 1);
    const fx = x - x0;
    const fy = y - y0;
    return (image.pixels[y0 * image.width + x0] * (1 - fx) +
      image.pixels[y0 * image.width + x1] * fx) * (1 - fy) +
      (image.pixels[y1 * image.width + x0] * (1 - fx) +
        image.pixels[y1 * image.width + x1] * fx) * fy;
  }

  function transformedView(reference, transform, gain = 1, lift = 0) {
    const pixels = new Float32Array(reference.width * reference.height);
    for (let y = 0; y < reference.height; y += 1) {
      for (let x = 0; x < reference.width; x += 1) {
        const mapped = panoramaTransformPoint(transform, { x, y });
        pixels[y * reference.width + x] = clamp(sample(reference, mapped.x, mapped.y) * gain + lift, 0, 1);
      }
    }
    return { pixels, width: reference.width, height: reference.height };
  }

  const identity = panoramaIdentityTransform();
  const mapped = panoramaTransformPoint(identity, { x: 12, y: 9 });
  assert.deepEqual(mapped, { x: 12, y: 9 });
  const transform = {
    a: Math.cos(2.15 * Math.PI / 180) * 1.018,
    b: Math.sin(2.15 * Math.PI / 180) * 1.018,
    tx: 54.4,
    ty: -7.2
  };
  const inverse = invertPanoramaTransform(transform);
  const roundTrip = panoramaTransformPoint(inverse, panoramaTransformPoint(transform, { x: 77, y: 83 }));
  assert.ok(Math.abs(roundTrip.x - 77) < 0.000001);
  assert.ok(Math.abs(roundTrip.y - 83) < 0.000001);
  const composed = composePanoramaTransforms(transform, inverse);
  assert.ok(Math.abs(composed.a - 1) < 0.000001 && Math.abs(composed.b) < 0.000001);

  const reference = texture(240, 160);
  const current = transformedView(reference, transform, 0.78, 0.09);
  const estimated = estimatePanoramaPair(reference, current);
  assert.equal(estimated.rejectedReason, '', `pair rejected: ${estimated.rejectedReason}`);
  assert.ok(estimated.inlierCount >= 5, `inliers ${estimated.inlierCount}`);
  assert.ok(estimated.overlapRatio > 0.5, `overlap ${estimated.overlapRatio}`);
  assert.ok(Math.abs(estimated.transform.tx - transform.tx) < 3.0,
    `tx ${estimated.transform.tx} != ${transform.tx}`);
  assert.ok(Math.abs(estimated.transform.ty - transform.ty) < 3.0,
    `ty ${estimated.transform.ty} != ${transform.ty}`);
  assert.ok(Math.abs(Math.atan2(estimated.transform.b, estimated.transform.a) -
    Math.atan2(transform.b, transform.a)) < 1.2 * Math.PI / 180);
  assert.ok(Math.abs(Math.hypot(estimated.transform.a, estimated.transform.b) - 1.018) < 0.025);
  assert.ok(estimated.medianResidual < 1.5);
  const preparedEstimate = estimatePanoramaPreparedPair(
    preparePanoramaFeatures(reference), preparePanoramaFeatures(current)
  );
  assert.ok(Math.abs(preparedEstimate.transform.tx - estimated.transform.tx) < 0.000001);
  assert.equal(preparedEstimate.inlierCount, estimated.inlierCount);

  const flat = { pixels: new Float32Array(120 * 80).fill(0.4), width: 120, height: 80 };
  const rejected = estimatePanoramaPair(flat, flat);
  assert.equal(rejected.rejectedReason, 'LOW_TEXTURE');

  const repeatedPixels = new Float32Array(180 * 120);
  for (let y = 0; y < 120; y += 1) {
    for (let x = 0; x < 180; x += 1) {
      repeatedPixels[y * 180 + x] = 0.5 + Math.sin(x * Math.PI / 5) * 0.35;
    }
  }
  const repeated = { pixels: repeatedPixels, width: 180, height: 120 };
  const repeatedEstimate = estimatePanoramaPair(repeated, repeated);
  assert.ok(repeatedEstimate.rejectedReason !== '' || repeatedEstimate.confidence < 0.08,
    `repeated texture must not be accepted confidently: ${repeatedEstimate.confidence}`);

  // 手工控制点是实际几何约束，即使没有自动纹理也可求解。
  const manualTransform = { a: 1, b: 0, tx: 31, ty: 4 };
  const manualMatches = [
    { source: { x: 18, y: 20 }, target: { x: 49, y: 24 }, descriptorDistance: 0, manual: true },
    { source: { x: 78, y: 55 }, target: { x: 109, y: 59 }, descriptorDistance: 0, manual: true }
  ];
  const manual = estimatePanoramaPair(flat, flat, manualMatches);
  assert.equal(manual.rejectedReason, '');
  assert.ok(Math.abs(manual.transform.tx - manualTransform.tx) < 0.001);
  assert.ok(Math.abs(manual.transform.ty - manualTransform.ty) < 0.001);

  function edge(referenceIndex, currentIndex, edgeTransform, confidence = 0.9) {
    return {
      referenceIndex,
      currentIndex,
      transform: edgeTransform,
      score: 0.9,
      confidence,
      overlapRatio: 0.45,
      matchCount: 35,
      inlierCount: 28,
      medianResidual: 0.45,
      p95Residual: 0.9,
      textureScore: 0.8,
      rejectedReason: '',
      inliers: []
    };
  }

  const shiftRight = { a: 1, b: 0, tx: 130, ty: 2 };
  const shiftDown = { a: 1, b: 0, tx: -2, ty: 85 };
  const graph = solvePanoramaGraph(4, [
    edge(0, 1, shiftRight),
    edge(1, 2, shiftDown),
    edge(0, 3, shiftDown),
    edge(3, 2, shiftRight),
    // 与闭环严重冲突的边应被全局残差诊断剔除，而不是把误差逐帧累计。
    edge(0, 2, { a: 1, b: 0, tx: 310, ty: 170 }, 0.25)
  ], 0, [240, 240, 240, 240], [160, 160, 160, 160]);
  assert.equal(graph.poses.length, 4);
  assert.deepEqual(new Set(graph.renderOrder).size, 4);
  assert.ok(graph.excludedEdgeCount >= 1, `excluded ${graph.excludedEdgeCount}`);
  assert.ok(graph.medianResidual < 2);
  assert.ok(Math.abs(graph.poses[2].tx - 128) < 4, `global x ${graph.poses[2].tx}`);
  assert.ok(Math.abs(graph.poses[2].ty - 87) < 4, `global y ${graph.poses[2].ty}`);

  const scaled = graph.poses.map((pose) => scalePanoramaPose(pose, 25));
  const level = rotatePanoramaPoses(scaled, 1.5 * Math.PI / 180);
  const bounds = calculatePanoramaTransformBounds(level, [6000, 6000, 6000, 6000], [4000, 4000, 4000, 4000]);
  assert.ok(bounds.pixelCount > 50_000_000);
  assert.ok(Number.isSafeInteger(bounds.pixelCount));

  const energyWidth = 13;
  const energyHeight = 18;
  const energy = new Float32Array(energyWidth * energyHeight).fill(8);
  for (let y = 0; y < energyHeight; y += 1) {
    const x = 3 + Math.floor(y / 4);
    energy[y * energyWidth + x] = 0.01;
  }
  const seam = findPanoramaMinimumEnergySeam(energy, energyWidth, energyHeight, 'vertical');
  for (let y = 0; y < seam.length; y += 1) {
    assert.ok(Math.abs(seam[y] - (3 + Math.floor(y / 4))) <= 1);
  }

  const seamPath = buildPanoramaSeamPath(reference, current, identity, transform);
  assert.ok(seamPath !== undefined);
  assert.ok(seamPath.values.length > 20);
  const middleIndex = Math.floor(seamPath.values.length / 2);
  const across = seamPath.values[middleIndex];
  const along = seamPath.start + middleIndex;
  const exactWeight = seamPath.axis === 'vertical'
    ? panoramaSeamCurrentWeight(seamPath, across, along, 12)
    : panoramaSeamCurrentWeight(seamPath, along, across, 12);
  assert.ok(exactWeight > 0.45 && exactWeight < 0.55);

  const gains = panoramaPhotometricGains(
    { red: 120, green: 110, blue: 100 },
    { red: 80, green: 90, blue: 105 }
  );
  assert.ok(gains.red > gains.blue);
  assert.ok(gains.green > 1 && gains.green <= 1.5);
});
});
