import assert from 'node:assert/strict';
import {
  assessSkyScene,
  createGroundMaskCoverage,
  createSkyMaskCoverage,
  createStarMaskCoverage,
  resolveSemanticAnalysisSize
} from '../entry/src/main/ets/services/editor/SemanticMaskMath.ts';
import test, { describe } from 'node:test';

describe('semantic mask math', () => {
test('semantic mask math 模块行为保持稳定', () => {
  function createRgba(width, height, pixel) {
    const rgba = new Uint8Array(width * height * 4);
    for (let y = 0; y < height; y += 1) {
      for (let x = 0; x < width; x += 1) {
        const value = pixel(x, y);
        const offset = (y * width + x) * 4;
        rgba[offset] = value[0];
        rgba[offset + 1] = value[1];
        rgba[offset + 2] = value[2];
        rgba[offset + 3] = value[3] ?? 255;
      }
    }
    return rgba;
  }

  const landscapeWidth = 16;
  const landscapeHeight = 10;
  const landscape = createRgba(landscapeWidth, landscapeHeight, (x, y) => {
    if (y < 5) {
      return [48 + y * 3, 112 + y * 2, 190 + x, 255];
    }
    if (y === 7 && x >= 6 && x <= 9) {
      // 与顶部天空相似、但被地平线隔开的蓝色水面/玻璃块。
      return [55, 120, 196, 255];
    }
    return [32 + x, 54 + y * 2, 28, 255];
  });
  const skyOptions = { sensitivity: 0.58, featherRadius: 0, edgeProtection: 0.76 };
  const sky = createSkyMaskCoverage(landscape, landscapeWidth, landscapeHeight, skyOptions);
  assert.equal(sky.length, landscapeWidth * landscapeHeight);
  assert.ok(sky[1 * landscapeWidth + 8] > 180, 'top-connected blue sky should be selected');
  assert.ok(sky[8 * landscapeWidth + 2] < 32, 'ground below the horizon should be rejected');
  assert.ok(sky[7 * landscapeWidth + 7] < 64, 'disconnected sky-colored region must not leak into sky');

  const ground = createGroundMaskCoverage(landscape, landscapeWidth, landscapeHeight, skyOptions);
  for (let index = 0; index < sky.length; index += 1) {
    assert.equal(sky[index] + ground[index], 255, 'opaque sky and ground must be exact complements');
  }
  assert.ok(ground[8 * landscapeWidth + 2] > 220, 'lower landscape should be selected as ground');

  const indoorWidth = 32;
  const indoorHeight = 24;
  const indoor = createRgba(indoorWidth, indoorHeight, (x, y) => {
    // 明亮暖白天花板、深色拱梁和室内墙面；顶部颜色不等于天空证据。
    if (y < 9) {
      const beam = x % 8 <= 1 || (x + y) % 13 === 0;
      return beam ? [58, 50, 44, 255] : [232, 222, 208, 255];
    }
    return [128 + x % 18, 98 + y % 14, 72, 255];
  });
  const indoorAssessment = assessSkyScene(indoor, indoorWidth, indoorHeight, 0.55);
  assert.equal(indoorAssessment.plausible, false, 'obvious indoor ceiling must fail sky preflight');
  const indoorSky = createSkyMaskCoverage(indoor, indoorWidth, indoorHeight, {
    sensitivity: 0.55, featherRadius: 4, edgeProtection: 0.68
  });
  assert.equal(Math.max(...indoorSky), 0, 'rejected indoor scene must return an empty sky mask');

  const overcast = createRgba(24, 18, (x, y) => y < 10
    ? [132 + y, 145 + x % 3, 164 + x % 4, 255]
    : [54, 68 + x % 4, 42, 255]);
  assert.equal(
    assessSkyScene(overcast, 24, 18, 0.55).plausible,
    true,
    'cool neutral overcast sky should remain eligible'
  );

  assert.deepEqual(resolveSemanticAnalysisSize(8064, 6048, 1280), { width: 1280, height: 960 });
  assert.deepEqual(resolveSemanticAnalysisSize(900, 600, 1280), { width: 900, height: 600 });

  const transparentLandscape = new Uint8Array(landscape);
  transparentLandscape[(8 * landscapeWidth + 2) * 4 + 3] = 96;
  const transparentSky = createSkyMaskCoverage(
    transparentLandscape, landscapeWidth, landscapeHeight, skyOptions
  );
  const transparentGround = createGroundMaskCoverage(
    transparentLandscape, landscapeWidth, landscapeHeight, skyOptions
  );
  assert.equal(
    transparentSky[8 * landscapeWidth + 2] + transparentGround[8 * landscapeWidth + 2],
    96,
    'semantic complements must stay inside source alpha'
  );

  const starWidth = 21;
  const starHeight = 15;
  const starsSource = createRgba(starWidth, starHeight, () => [12, 15, 24, 255]);
  function setPixel(x, y, red, green, blue) {
    const offset = (y * starWidth + x) * 4;
    starsSource[offset] = red;
    starsSource[offset + 1] = green;
    starsSource[offset + 2] = blue;
  }
  setPixel(6, 5, 248, 246, 241); // 白色星点
  setPixel(14, 8, 225, 116, 76); // 有颜色的暖星
  setPixel(3, 11, 255, 0, 0); // 单通道热像素
  for (let y = 2; y <= 6; y += 1) {
    for (let x = 16; x <= 20; x += 1) {
      setPixel(x, y, 150, 150, 150); // 大块平坦高光，不应视为紧凑星点
    }
  }
  const starMask = createStarMaskCoverage(starsSource, starWidth, starHeight, {
    sensitivity: 0.62,
    radius: 2,
    minimumBrightness: 60,
    colorProtection: 0.16
  });
  assert.ok(starMask[5 * starWidth + 6] > 80, 'white local peak should be detected');
  assert.ok(starMask[8 * starWidth + 14] > 30, 'multi-channel colored star should be retained');
  assert.equal(starMask[11 * starWidth + 3], 0, 'single-channel hot pixel should be rejected');
  assert.equal(starMask[4 * starWidth + 18], 0, 'flat highlight center should be rejected');
  let diffuseHighlightMaximum = 0;
  for (let y = 2; y <= 6; y += 1) {
    for (let x = 16; x <= 20; x += 1) {
      diffuseHighlightMaximum = Math.max(diffuseHighlightMaximum, starMask[y * starWidth + x]);
    }
  }
  assert.equal(diffuseHighlightMaximum, 0, 'flat highlight boundary should not turn into a star chain');

  let cancellationChecks = 0;
  assert.throws(() => createSkyMaskCoverage(
    landscape,
    landscapeWidth,
    landscapeHeight,
    { sensitivity: 0.5, featherRadius: 2, edgeProtection: 0.5 },
    undefined,
    () => {
      cancellationChecks += 1;
      throw new Error('cancelled by test');
    }
  ), /cancelled by test/);
  assert.ok(cancellationChecks > 0, 'long-running math should expose cancellation checkpoints');

  assert.throws(() => createSkyMaskCoverage(
    new Uint8Array(4), 2, 2, skyOptions
  ), /dimensions/);
  assert.throws(() => createStarMaskCoverage(
    starsSource, starWidth, starHeight,
    { sensitivity: 2, radius: 2, minimumBrightness: 60, colorProtection: 0.2 }
  ), /between 0 and 1/);
});
});
