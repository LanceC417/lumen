import assert from 'node:assert/strict';
import {
  GeometryMathError,
  isGeometryMathIdentity,
  mapOutputPixelToSource,
  normalizeGeometryMathParameters,
  resolveGeometryOutputSize,
  transformRgba8888
} from '../entry/src/main/ets/services/render/GeometryMath.ts';
import test, { describe } from 'node:test';

describe('geometry math', () => {
test('geometry math 模块行为保持稳定', () => {
  function opaquePattern(width, height) {
    const pixels = new Uint8Array(width * height * 4);
    for (let y = 0; y < height; y += 1) {
      for (let x = 0; x < width; x += 1) {
        const offset = (y * width + x) * 4;
        pixels[offset] = x * 31 + y * 7;
        pixels[offset + 1] = x * 13 + y * 29;
        pixels[offset + 2] = x * 5 + y * 17;
        pixels[offset + 3] = 255;
      }
    }
    return pixels;
  }

  // 缺省参数必须是字节级恒等，且不能把输入缓冲区原地交还给调用方。
  const source = opaquePattern(5, 3);
  const identity = transformRgba8888(source, 5, 3);
  assert.equal(isGeometryMathIdentity(identity.parameters), true);
  assert.deepEqual(identity.pixels, source);
  assert.notEqual(identity.pixels.buffer, source.buffer);
  assert.equal(identity.width, 5);
  assert.equal(identity.height, 3);
  assert.deepEqual(transformRgba8888(identity.pixels, 5, 3).pixels, identity.pixels);

  // Brown-Conrady 的正 k1 将校正画面右侧映射到更外侧的源像素，负 k1 方向相反。
  const positive = normalizeGeometryMathParameters({ lens: { k1: 0.25 } });
  const positiveCoordinate = mapOutputPixelToSource(4, 2, 5, 5, 5, 5, positive);
  assert.ok(positiveCoordinate.greenX > 4);
  const negative = normalizeGeometryMathParameters({ lens: { k1: -0.25 } });
  const negativeCoordinate = mapOutputPixelToSource(4, 2, 5, 5, 5, 5, negative);
  assert.ok(negativeCoordinate.greenX < 4);

  const optical = normalizeGeometryMathParameters({
    chromaticAberration: { redScale: 1.02, blueScale: 0.98 },
    vignette: { amount: 0.5, falloff: 2 }
  });
  const opticalEdge = mapOutputPixelToSource(4, 2, 5, 5, 5, 5, optical);
  assert.ok(opticalEdge.redX > opticalEdge.greenX);
  assert.ok(opticalEdge.blueX < opticalEdge.greenX);
  assert.ok(opticalEdge.vignetteGain > 1);
  const opticalCenter = mapOutputPixelToSource(2, 2, 5, 5, 5, 5, optical);
  assert.equal(opticalCenter.vignetteGain, 1);

  // 旋转后超出源图的角落保持透明，不复制或拉伸边缘像素。
  const rotated = transformRgba8888(opaquePattern(7, 7), 7, 7, { rotationDegrees: 45 });
  assert.equal(rotated.pixels[3], 0);
  assert.ok(rotated.fullyTransparentPixelCount > 0);

  // 所有外部参数都会收敛到可计算范围；相对两边裁切始终保留至少 2% 画面。
  const clamped = normalizeGeometryMathParameters({
    lens: { k1: 99, k2: -99, k3: 8, p1: -9, p2: 9 },
    chromaticAberration: { redScale: 0.1, blueScale: 5 },
    vignette: { amount: 99, falloff: 0 },
    rotationDegrees: 900,
    horizonDegrees: -900,
    verticalPerspective: 9,
    horizontalPerspective: -9,
    scale: 0,
    crop: { left: 0.9, right: 0.9, top: -2, bottom: 4 }
  });
  assert.equal(clamped.k1, 2);
  assert.equal(clamped.k2, -2);
  assert.equal(clamped.k3, 1);
  assert.equal(clamped.p1, -0.5);
  assert.equal(clamped.p2, 0.5);
  assert.equal(clamped.redScale, 0.9);
  assert.equal(clamped.blueScale, 1.1);
  assert.equal(clamped.vignetteAmount, 3);
  assert.equal(clamped.vignetteFalloff, 0.25);
  assert.equal(clamped.rotationDegrees, 180);
  assert.equal(clamped.horizonDegrees, -45);
  assert.equal(clamped.verticalPerspective, 0.75);
  assert.equal(clamped.horizontalPerspective, -0.75);
  assert.equal(clamped.scale, 0.25);
  assert.ok(clamped.cropLeft + clamped.cropRight <= 0.9800001);
  assert.equal(clamped.cropTop, 0);
  assert.equal(clamped.cropBottom, 0.95);

  const croppedParameters = normalizeGeometryMathParameters({
    crop: { left: 0.1, right: 0.2, top: 0.25, bottom: 0.25 }
  });
  assert.deepEqual(resolveGeometryOutputSize(100, 80, croppedParameters), { width: 70, height: 40 });

  const neutralRight = mapOutputPixelToSource(8, 4, 9, 9, 9, 9, normalizeGeometryMathParameters());
  const zoomedRight = mapOutputPixelToSource(8, 4, 9, 9, 9, 9,
    normalizeGeometryMathParameters({ scale: 2 }));
  assert.ok(zoomedRight.greenX < neutralRight.greenX,
    'geometry scale above one must zoom in by sampling closer to the source center');

  const leveledRight = mapOutputPixelToSource(8, 4, 9, 9, 9, 9,
    normalizeGeometryMathParameters({ horizonDegrees: 12 }));
  assert.ok(leveledRight.greenY < neutralRight.greenY,
    'positive horizon correction must rotate the right edge toward the upper source area');

  const verticalPerspective = normalizeGeometryMathParameters({ verticalPerspective: 0.25 });
  const perspectiveTop = mapOutputPixelToSource(4, 0, 9, 9, 9, 9, verticalPerspective);
  const perspectiveBottom = mapOutputPixelToSource(4, 8, 9, 9, 9, 9, verticalPerspective);
  assert.ok(Math.abs(perspectiveTop.greenY - 4) < Math.abs(perspectiveBottom.greenY - 4),
    'vertical perspective must change top and bottom sampling by different amounts');

  const croppedLeft = mapOutputPixelToSource(0, 4, 101, 51, 70, 40, croppedParameters);
  assert.ok(croppedLeft.greenX > 9 && croppedLeft.greenX < 11,
    'the first output column must map to the configured ten-percent left crop');

  const vignetteOnly = transformRgba8888(opaquePattern(9, 9), 9, 9, {
    vignette: { amount: 1, falloff: 2 }
  });
  assert.equal(vignetteOnly.fullyTransparentPixelCount, 0,
    'vignette compensation alone must not create transparent geometry holes');
  assert.ok(vignetteOnly.pixels[(4 * 9 + 8) * 4] >= opaquePattern(9, 9)[(4 * 9 + 8) * 4],
    'vignette compensation must brighten or preserve edge pixels');
  assert.throws(() => transformRgba8888(new Uint8Array(4), 2, 2), /byte length/);
  assert.throws(
    () => resolveGeometryOutputSize(100, 100, croppedParameters, { width: 0, height: 10 }),
    /positive integers/
  );
  assert.throws(
    () => resolveGeometryOutputSize(32_769, 1, croppedParameters),
    /dimension limit/
  );
  assert.throws(
    () => transformRgba8888(new Uint8Array(4), 2, 2),
    (error) => error instanceof GeometryMathError && error.code === 'BUFFER_SIZE_MISMATCH',
    '上层必须依赖稳定错误码而不是英文错误文案'
  );
  assert.throws(
    () => resolveGeometryOutputSize(32_769, 1, croppedParameters),
    (error) => error instanceof GeometryMathError && error.code === 'EDGE_LIMIT_EXCEEDED'
  );
});
});
