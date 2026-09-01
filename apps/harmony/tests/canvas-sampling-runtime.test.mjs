import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { describe, test } from 'node:test';

function load(path, name, dependencies = {}) {
  const body = readFileSync(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8')
    .replace(/^import[\s\S]*?;\n/gm, '').replace(/^export \{[\s\S]*?\} from .*;\n/gm, '')
    .replace(/export /g, '');
  return new Function(...Object.keys(dependencies), `${stripTypeScriptTypes(body)};return ${name};`)
    (...Object.values(dependencies));
}
const Canvas = load('services/render/CanvasExportService.ets', 'CanvasExportService', {
  DEFAULT_OUTPUT_COLOR_PROFILE: 'sRGB', image: { PropertyKey: {} },
  sampleMaskBilinear: load('services/editor/MaskRasterMath.ts', 'sampleMaskBilinear'),
  resolveMaskCoverage: load('services/editor/MaskCoverageMath.ts', 'resolveMaskCoverage'),
  resolveClippedSourceAlpha: load('services/editor/LayerClippingMath.ts', 'resolveClippedSourceAlpha')
});
// 测试执行生产逆变换、采样和覆盖函数；只取消 UI 定时等待，不重写合成数学。
Canvas.yieldToUi = async () => {};
const baseLayer = { x: 0, y: 0, width: 900, height: 600, rotation: 0,
  scaleX: 1, scaleY: 1, opacity: 1, blendMode: 'normal' };
function pattern(width, height) {
  const pixels = new Uint8Array(width * height * 4);
  for (let y = 0; y < height; y++) for (let x = 0; x < width; x++) {
    const offset = (y * width + x) * 4;
    pixels.set([(x * 73 + y * 31) % 256, (x * 19 + y * 101) % 256,
      (x * 173 + y * 13) % 256, 255], offset);
  }
  return pixels;
}
async function composite(pixels, width, height, options = {}) {
  const outputWidth = options.outputWidth ?? width, outputHeight = options.outputHeight ?? height;
  const sourceRect = Canvas.fitRect(900, 600, width / height);
  const documentRect = options.documentRect ?? sourceRect;
  const output = new Uint8Array(outputWidth * outputHeight * 4);
  const alpha = await Canvas.compositeLayer(output, outputWidth, outputHeight, documentRect,
    { pixels, width, height, sourceRect, mask: options.mask,
      maskInverted: options.maskInverted ?? false, maskDensity: options.maskDensity ?? 1 },
    { ...baseLayer, ...options.layer }, options.clippingBaseAlpha);
  return { output, alpha };
}

describe('实际画布合成器的像素中心与透明覆盖', () => {
  test('同尺寸无变换的 320×240 高频图逐字节保留，不出现半像素内缩模糊', async () => {
    const source = pattern(320, 240);
    const result = await composite(source, 320, 240);
    assert.equal(Buffer.compare(result.output, source), 0, '无变换时任何像素都不应改变');
    assert.ok(result.alpha.every(value => value === 255));
  });

  test('单像素轴、半透明像素和平场边缘不产生越界或额外淡化', async () => {
    for (const [width, height] of [[1, 1], [1, 9], [11, 1], [7, 5]]) {
      const source = pattern(width, height);
      for (let i = 3; i < source.length; i += 4) source[i] = 1 + (i * 17) % 254;
      const result = await composite(source, width, height);
      assert.deepEqual(result.output, source, `${width}×${height}`);
    }
  });

  test('整数平移和 90° 旋转只重定位原样本，不额外插值或改变透明区域', async () => {
    const source = pattern(4, 3), expected = new Uint8Array(source.length);
    const sourceRect = Canvas.fitRect(900, 600, 4 / 3);
    for (let y = 0; y < 3; y++) expected.set(source.subarray(y * 16, y * 16 + 12), y * 16 + 4);
    assert.deepEqual((await composite(source, 4, 3,
      { layer: { x: sourceRect.width / 4 } })).output, expected);
    const square = pattern(3, 3), rotated = new Uint8Array(square.length);
    for (let y = 0; y < 3; y++) for (let x = 0; x < 3; x++) {
      const offset = ((2 - x) * 3 + y) * 4;
      rotated.set(square.subarray(offset, offset + 4), (y * 3 + x) * 4);
    }
    assert.deepEqual((await composite(square, 3, 3, { layer: { rotation: 90 } })).output, rotated);
  });

  test('双线性放大使用中心映射，透明像素隐藏蓝色不渗入红色边缘', async () => {
    const source = Uint8Array.from([255, 0, 0, 255, 0, 0, 255, 0]);
    const result = await composite(source, 2, 1, { outputWidth: 4, outputHeight: 2 });
    const row = [255, 0, 0, 255, 255, 0, 0, 191, 255, 0, 0, 64, 0, 0, 0, 0];
    assert.deepEqual(Array.from(result.output), [...row, ...row]);
    assert.deepEqual(Array.from(result.alpha), [255, 191, 64, 0, 255, 191, 64, 0]);
  });

  test('逻辑裁切与非等比图层缩放仍按逆变换采到正确像素', async () => {
    const source = pattern(4, 4), rect = Canvas.fitRect(900, 600, 1);
    const expected = new Uint8Array(16);
    for (let y = 0; y < 2; y++) for (let x = 0; x < 2; x++) {
      const offset = ((y + 1) * 4 + x + 1) * 4;
      expected.set(source.subarray(offset, offset + 4), (y * 2 + x) * 4);
    }
    const crop = { x: rect.x + rect.width / 4, y: rect.y + rect.height / 4,
      width: rect.width / 2, height: rect.height / 2 };
    assert.deepEqual((await composite(source, 4, 4, {
      outputWidth: 2, outputHeight: 2, documentRect: crop })).output, expected);
    const narrow = pattern(2, 4);
    const enlarged = await composite(narrow, 2, 4, {
      outputWidth: 4, outputHeight: 4, documentRect: rect, layer: { scaleX: 2 } });
    const firstRow = [0, 0, 0, 255, 18, 5, 43, 255, 55, 14, 130, 255, 73, 19, 173, 255];
    assert.deepEqual(Array.from(enlarged.output.subarray(0, 16)), firstRow);
  });

  test('图层蒙版与预览的端点合同一致，并在正确覆盖率上应用裁切和不透明度', async () => {
    const source = new Uint8Array(16);
    for (let i = 0; i < 16; i += 4) source.set([80, 120, 160, 255], i);
    const mask = { width: 4, height: 1, coverage: Uint8Array.from([0, 255, 255, 0]) };
    const result = await composite(source, 4, 1, { mask,
      layer: { clipToBelow: true, opacity: 0.5 }, clippingBaseAlpha: Uint8Array.from([255, 128, 64, 255]) });
    assert.deepEqual(Array.from(result.alpha), [0, 64, 32, 0]);
    assert.deepEqual(Array.from(result.output), [0, 0, 0, 0, 80, 120, 160, 64,
      80, 120, 160, 32, 0, 0, 0, 0]);
    const inverted = await composite(source, 4, 1, { mask, maskInverted: true, maskDensity: 0.5 });
    assert.deepEqual(Array.from(inverted.alpha), [255, 128, 128, 255]);
  });

  test('纯色背景的实际蒙版覆盖与传给上层裁切的 alpha 完全一致', async () => {
    const mask = { width: 4, height: 1, coverage: Uint8Array.from([0, 128, 255, 64]) };
    const output = new Uint8Array(16);
    await Canvas.fillColor(output, 4, 1, '#FF5078A0', 1, mask);
    const alpha = Canvas.backgroundLayerAlpha(4, 1, '#FF5078A0', 1, mask);
    assert.deepEqual(Array.from(output.filter((_value, index) => index % 4 === 3)), Array.from(alpha));
    assert.deepEqual(Array.from(alpha), [0, 128, 255, 64]);
  });

  test('非正交旋转、偏移和非等比缩放与独立仿射矩阵反解一致', async () => {
    const width = 17, height = 11, outputWidth = 29, outputHeight = 19;
    const pixels = pattern(width, height);
    for (let i = 3; i < pixels.length; i += 4) pixels[i] = [0, 1, 64, 128, 255][i % 5];
    const documentRect = Canvas.fitRect(900, 600, outputWidth / outputHeight);
    for (const rotation of [-37, 23, 149]) {
      const layer = { ...baseLayer, rotation, scaleX: 0.81, scaleY: 1.13, x: 23, y: -17 };
      const actual = (await composite(pixels, width, height,
        { outputWidth, outputHeight, documentRect, layer })).output;
      const expected = affineReference(pixels, width, height, outputWidth, outputHeight, documentRect, layer);
      let maximumError = 0;
      for (let index = 0; index < actual.length; index++) {
        maximumError = Math.max(maximumError, Math.abs(actual[index] - expected[index]));
      }
      assert.ok(maximumError <= 1, `${rotation}° 最大码值差 ${maximumError}`);
    }
  });
});

function affineReference(pixels, width, height, outputWidth, outputHeight, documentRect, layer) {
  // 独立构造“源像素中心→逻辑画布”矩阵再求逆，不照抄生产逆旋转的逐步表达式。
  const aspect = width / height;
  const rectWidth = aspect >= 1.5 ? 900 : 600 * aspect;
  const rectHeight = aspect >= 1.5 ? 900 / aspect : 600;
  const x0 = -rectWidth / 2 + rectWidth / (2 * width);
  const y0 = -rectHeight / 2 + rectHeight / (2 * height);
  const cosine = Math.cos(layer.rotation * Math.PI / 180), sine = Math.sin(layer.rotation * Math.PI / 180);
  const a = cosine * layer.scaleX * rectWidth / width;
  const b = -sine * layer.scaleY * rectHeight / height;
  const c = sine * layer.scaleX * rectWidth / width;
  const d = cosine * layer.scaleY * rectHeight / height;
  const e = layer.x + layer.width / 2 + cosine * layer.scaleX * x0 - sine * layer.scaleY * y0;
  const f = layer.y + layer.height / 2 + sine * layer.scaleX * x0 + cosine * layer.scaleY * y0;
  const determinant = a * d - b * c;
  const expected = new Uint8Array(outputWidth * outputHeight * 4);
  for (let y = 0; y < outputHeight; y++) for (let x = 0; x < outputWidth; x++) {
    const dx = documentRect.x + (x + 0.5) * documentRect.width / outputWidth - e;
    const dy = documentRect.y + (y + 0.5) * documentRect.height / outputHeight - f;
    let sx = (d * dx - b * dy) / determinant, sy = (a * dy - c * dx) / determinant;
    if (sx < -0.5 || sx > width - 0.5 || sy < -0.5 || sy > height - 0.5) continue;
    sx = Math.max(0, Math.min(width - 1, sx)); sy = Math.max(0, Math.min(height - 1, sy));
    const left = Math.floor(sx), top = Math.floor(sy), fx = sx - left, fy = sy - top;
    const channels = [0, 0, 0], weights = [0, 0, 0, 0];
    const positions = [[left, top], [Math.min(width - 1, left + 1), top],
      [left, Math.min(height - 1, top + 1)], [Math.min(width - 1, left + 1), Math.min(height - 1, top + 1)]];
    weights[0] = (1 - fx) * (1 - fy); weights[1] = fx * (1 - fy);
    weights[2] = (1 - fx) * fy; weights[3] = fx * fy;
    let alpha = 0;
    for (let sample = 0; sample < 4; sample++) {
      const offset = (positions[sample][1] * width + positions[sample][0]) * 4;
      const coverage = pixels[offset + 3] * weights[sample];
      alpha += coverage;
      for (let channel = 0; channel < 3; channel++) channels[channel] += pixels[offset + channel] * coverage;
    }
    if (alpha === 0) continue;
    const offset = (y * outputWidth + x) * 4;
    for (let channel = 0; channel < 3; channel++) expected[offset + channel] = Math.round(channels[channel] / alpha);
    expected[offset + 3] = Math.round(alpha);
  }
  return expected;
}
