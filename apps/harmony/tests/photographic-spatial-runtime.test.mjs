import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { describe, test } from 'node:test';
import * as colors from '../entry/src/main/ets/services/render/AdjustmentColorMath.ts';
import * as tone from '../entry/src/main/ets/services/render/PhotographicToneMath.ts';
import * as curves from '../entry/src/main/ets/services/render/PhotographicCurveMath.ts';
import * as legacy from '../entry/src/main/ets/services/render/AdjustmentSpatialMath.ts';
import * as landscape from '../entry/src/main/ets/services/render/LandscapeEffectMath.ts';
import * as layout from '../entry/src/main/ets/services/editor/LayerLayoutMath.ts';
import * as structure from '../entry/src/main/ets/services/editor/LayerStructureMath.ts';
import * as geometry from '../entry/src/main/ets/services/render/GeometryMath.ts';
import * as histogram from '../entry/src/main/ets/services/render/HistogramMath.ts';
import * as tile from '../entry/src/main/ets/services/render/AdjustmentTileMath.ts';
import { copyDocumentColorPipeline } from '../entry/src/main/ets/models/DocumentColorPipeline.ts';
import { copyLayerMaskGradientEdit } from '../entry/src/main/ets/models/LayerMaskGradientEditMath.ts';

function production(path, name, context = {}) {
  const source = readFileSync(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');
  const body = source.replace(/^import[\s\S]*?;\n/gm, '')
    .replace(/^export\s*\{[\s\S]*?\}\s*from[^;]*;\n/gm, '')
    .replace(/^@Concurrent\n/gm, '').replace(/export /g, '');
  const dependencies = { ...colors, ...tone, ...curves, ...legacy, ...landscape, ...tile, setTimeout, ...context };
  return new Function(...Object.keys(dependencies), `${stripTypeScriptTypes(body)}\nreturn ${name};`)(
    ...Object.values(dependencies));
}
const Processor = production('services/render/PhotographicSpatialMath.ts', 'PhotographicSpatialProcessor');
const spatialScale = production('services/render/PhotographicSpatialMath.ts', 'photographicSpatialScale');
const gaussianWeights = production('services/render/PhotographicSpatialMath.ts', 'photographicSpatialGaussianWeights');
const nativeHandles = [];
const nativeSpatial = {
  createSpatial(pixels, width, height, adjustments, scale) {
    const handle = { processor: new Processor(pixels, width, height, adjustments, scale), disposed: false };
    nativeHandles.push(handle);
    return handle;
  },
  renderSpatialRows(handle, rows) { return handle.processor.renderNextRows(rows); },
  disposeSpatial(handle) { handle.disposed = true; }
};
const Pipeline = production('services/render/AdjustmentPipelineService.ets', 'AdjustmentPipelineService', {
  NativeAdjustmentRenderService: nativeSpatial,
  photographicSpatialScale: spatialScale,
  CubeLutRenderService: { isEnabled: () => false }
});
const Coordinator = production('services/render/EditorPreviewCoordinator.ets', 'EditorPreviewCoordinator');
const Editor = production('services/editor/EditorSessionService.ets', 'EditorSessionService', {
  ...layout, ...structure, AdjustmentPipelineService: Pipeline,
  CubeLutRepositoryService: { copyLayerSettings: structuredClone }, copyDocumentColorPipeline,
  copyLayerMaskGradientEdit
});
const settings = (values = {}) => ({ texture: 0, clarity: 0, sharpening: 0, noiseReduction: 0, ...values });
const image = (width, height, pixel) => Uint8Array.from(Array.from({ length: width * height }, (_, i) =>
  pixel(i % width, Math.floor(i / width))).flat());
function render(input, width, height, values = {}, rows = 8, pixelScale = 1) {
  const result = new Uint8Array(input);
  const processor = new Processor(result, width, height, settings(values), pixelScale);
  while (!processor.renderNextRows(rows)) {}
  return result;
}
function variance(values) {
  const mean = values.reduce((sum, v) => sum + v, 0) / values.length;
  return values.reduce((sum, v) => sum + (v - mean) ** 2, 0) / values.length;
}
const grayChannel = (pixels) => Array.from(pixels).filter((_, i) => i % 4 === 0);
const plain = (value) => JSON.parse(JSON.stringify(value));

function downsample(input, width, height, factor) {
  return image(width / factor, height / factor, (x, y) => {
    const value = [0, 0, 0, 0];
    for (let dy = 0; dy < factor; dy += 1) for (let dx = 0; dx < factor; dx += 1) {
      const offset = ((y * factor + dy) * width + x * factor + dx) * 4;
      for (let channel = 0; channel < 4; channel += 1) value[channel] += input[offset + channel];
    }
    return value.map(channel => Math.round(channel / (factor * factor)));
  });
}

describe('分尺度空间滤镜生产实现与旧配方边界', () => {
  test('零值逐字节恒等，非法尺寸拒绝，非有限控制量归零', () => {
    const input = image(17, 11, (x, y) => [x * 13, y * 19, (x * y * 7) % 256, (x * 29 + y * 13) % 256]);
    assert.deepEqual(render(input, 17, 11), input);
    assert.deepEqual(render(input, 17, 11, { texture: NaN, sharpening: Infinity }), input);
    assert.throws(() => new Processor(input, 17.1, 11, settings()));
    assert.throws(() => new Processor(input, 17, 10, settings()));
    for (const scale of [0, -1, Infinity, NaN, 32.1]) {
      assert.throws(() => new Processor(input, 17, 11, settings(), scale));
    }
    assert.throws(() => spatialScale(0, 2));
    assert.equal(spatialScale(480, 320), 480 / 1024);
    assert.equal(spatialScale(320, 1920), 1920 / 1024);
  });

  test('缩略图的离散高斯核维持参考二阶矩，不因小于一像素而塌缩', () => {
    for (const sigma of [0.00065, 1 / 64, 0.2, 0.325, 0.65, 1.2, 2.4, 9.6, 76.8]) {
      const weights = gaussianWeights(sigma);
      assert.ok(weights.every(value => Number.isFinite(value) && value >= 0));
      let weight = weights[0], moment = 0;
      for (let index = 1; index < weights.length; index += 1) {
        weight += 2 * weights[index]; moment += 2 * weights[index] * index * index;
      }
      assert.ok(Math.abs(moment / weight - sigma * sigma) < Math.max(1e-9, sigma * sigma * 1e-7), `${sigma}`);
      assert.equal(weights.at(-1), 0);
    }
    for (const sigma of [0, -1, Infinity, NaN, 81]) assert.throws(() => gaussianWeights(sigma));
  });

  test('平场与灰阶保持：各合法极值不引入色偏，透明度不变', () => {
    for (const color of [[0, 0, 0], [7, 7, 7], [128, 128, 128], [255, 255, 255],
      [23, 74, 177], [194, 130, 94], [255, 5, 28]]) {
      for (const alpha of [1, 128, 255]) {
        const input = image(19, 13, () => [...color, alpha]);
        const out = render(input, 19, 13, { texture: 100, clarity: -100, sharpening: 100, noiseReduction: 100 });
        assert.deepEqual(out, input, `${color}:${alpha}`);
      }
    }
  });

  test('透明隐藏 RGB 不能污染可见边缘，完全透明像素原样保留', () => {
    const one = image(21, 15, (x, y) => x < 10 ? [24, 91, 163, y % 2 ? 128 : 255] : [255, 0, 0, 0]);
    const two = image(21, 15, (x, y) => x < 10 ? [24, 91, 163, y % 2 ? 128 : 255] : [0, 255, 255, 0]);
    const options = { texture: 100, clarity: 100, sharpening: 100, noiseReduction: 100 };
    const a = render(one, 21, 15, options);
    const b = render(two, 21, 15, options);
    for (let i = 0; i < one.length; i += 4) {
      if (one[i + 3] !== 0) assert.deepEqual(a.slice(i, i + 4), b.slice(i, i + 4));
      else assert.deepEqual(a.slice(i, i + 4), one.slice(i, i + 4));
    }
  });

  test('降噪减少平场方差但保留强阶跃和等亮异色边缘', () => {
    const input = image(65, 33, (x, y) => {
      const noise = ((x * 17 + y * 31) % 23) - 11;
      const level = (x < 32 ? 65 : 185) + noise;
      return [level, level, level, 255];
    });
    const out = render(input, 65, 33, { noiseReduction: 100 });
    const before = [], after = [];
    for (let y = 2; y < 31; y += 1) for (let x = 2; x < 29; x += 1) {
      before.push(input[(y * 65 + x) * 4]); after.push(out[(y * 65 + x) * 4]);
    }
    assert.ok(variance(after) < variance(before) * 0.4, `${variance(before)} -> ${variance(after)}`);
    for (let y = 1; y < 32; y += 1) {
      assert.ok(out[(y * 65 + 31) * 4] < 85);
      assert.ok(out[(y * 65 + 32) * 4] > 165);
    }
    const edge = image(21, 7, (x) => x < 10 ? [220, 20, 20, 255] : [20, 123, 20, 255]);
    assert.deepEqual(render(edge, 21, 7, { noiseReduction: 100 }), edge,
      '颜色距离保护不能仅依赖亮度差');
  });

  test('独立高频/中频响应：三个滑块不是同一残差的倍数', () => {
    const input = image(97, 9, (x) => {
      const value = Math.round(125 + 18 * Math.sin(x * Math.PI / 2) +
        24 * Math.sin(x * Math.PI / 4) + 32 * Math.sin(x * Math.PI / 12));
      return [value, value, value, 255];
    });
    const outputs = ['sharpening', 'texture', 'clarity'].map(key =>
      grayChannel(render(input, 97, 9, { [key]: 40 })));
    assert.notDeepEqual(outputs[0], outputs[1]);
    assert.notDeepEqual(outputs[1], outputs[2]);
    const original = grayChannel(input);
    const residues = outputs.map(values => values.map((value, i) => value - original[i]));
    for (let pair = 0; pair < 2; pair += 1) {
      const a = residues[pair], b = residues[pair + 1];
      const cross = a.reduce((s, v, i) => s + v * b[i], 0);
      const aa = a.reduce((s, v) => s + v * v, 0), bb = b.reduce((s, v) => s + v * v, 0);
      assert.ok(cross * cross / (aa * bb) < 0.98, '独立频带不能线性别名');
    }
  });

  test('强度经过 55 没有半径跳变，正负纹理方向相反', () => {
    const input = image(71, 9, (x) => {
      const v = Math.round(120 + 35 * Math.sin(x * Math.PI / 5)); return [v, v, v, 255];
    });
    for (const key of ['clarity', 'noiseReduction']) {
      const a = render(input, 71, 9, { [key]: 55 });
      const b = render(input, 71, 9, { [key]: 55.000001 });
      assert.ok(a.every((v, i) => Math.abs(v - b[i]) <= 1));
    }
    const original = grayChannel(input);
    const positive = grayChannel(render(input, 71, 9, { texture: 100 }));
    const negative = grayChannel(render(input, 71, 9, { texture: -100 }));
    assert.ok(positive.some((v, i) => v !== original[i]));
    assert.ok(negative.some((v, i) => v !== original[i]));
    assert.ok(positive.every((v, i) => (v - original[i]) * (negative[i] - original[i]) <= 0));
  });

  test('480px 预览与1920px提交采用同一参考尺度，缩放后效果没有整档突变', (context) => {
    const width = 1920, height = 128, factor = 4;
    const input = image(width, height, (x, y) => {
      const u = x / (width / 1024), v = y / (width / 1024);
      const detail = 19 * Math.sin(u * Math.PI / 4) + 26 * Math.sin(u * Math.PI / 12) +
        12 * Math.sin(v * Math.PI / 9) + 12 * Math.sin((u + v) * Math.PI / 40);
      const noise = ((x * 17 + y * 31) % 17) - 8;
      return [Math.round(112 + detail + noise), Math.round(126 + detail + noise),
        Math.round(152 + detail + noise), 255];
    });
    const small = downsample(input, width, height, factor);
    for (const options of [{ clarity: 70 }, { texture: 70 }, { sharpening: 70 },
      { noiseReduction: 80 }, { clarity: 40, texture: 40, sharpening: 40, noiseReduction: 50 }]) {
      const largeResult = render(input, width, height, options, 32, spatialScale(width, height));
      const reference = downsample(largeResult, width, height, factor);
      const preview = render(small, width / factor, height / factor, options, 32,
        spatialScale(width / factor, height / factor));
      const differences = [], effects = [];
      for (let i = 0; i < reference.length; i += 1) if (i % 4 !== 3) {
        differences.push(Math.abs(reference[i] - preview[i]));
        effects.push(Math.abs(reference[i] - small[i]));
      }
      differences.sort((a, b) => a - b);
      const mean = differences.reduce((sum, value) => sum + value, 0) / differences.length;
      const p99 = differences[Math.floor(differences.length * 0.99)];
      const effect = effects.reduce((sum, value) => sum + value, 0) / effects.length;
      context.diagnostic(JSON.stringify({ options, mean, p99, effect }));
      assert.ok(effect > 0.08, `对照必须有真实滤镜效果：${JSON.stringify(options)}`);
      assert.ok(mean < 2 && p99 <= 6, `缩略/全尺寸偏差过大：${mean} / ${p99}`);
    }
  });

  test('高反差边缘和全部组合极值不会产生亮暗光晕或破坏 alpha', () => {
    const input = image(35, 17, (x, y) => {
      const v = x < 17 ? 36 : 219; return [v, v, v, y % 2 ? 180 : 255];
    });
    for (const texture of [-100, 100]) for (const clarity of [-100, 100]) {
      const out = render(input, 35, 17, { texture, clarity, sharpening: 100, noiseReduction: 100 });
      for (let i = 0; i < out.length; i += 4) {
        assert.ok(out[i] >= 36 && out[i] <= 219);
        assert.equal(out[i], out[i + 1]); assert.equal(out[i], out[i + 2]);
        assert.equal(out[i + 3], input[i + 3]);
      }
    }
  });

  test('批处理边界、窄图、小于窗口图、不可变输入副本的行为一致', () => {
    for (const [width, height] of [[1, 1], [1, 27], [27, 1], [3, 2], [17, 33]]) {
      const input = image(width, height, (x, y) => [(x * 29 + y * 11) % 256, 80, 121, (x + y) % 3 ? 255 : 128]);
      const saved = new Uint8Array(input);
      const options = { texture: 42, clarity: -63, sharpening: 61, noiseReduction: 34 };
      assert.deepEqual(render(input, width, height, options, 1), render(input, width, height, options, 8));
      assert.deepEqual(render(input, width, height, options, 8), render(input, width, height, options, height));
      assert.deepEqual(input, saved);
    }
  });

  test('空间版本独立迁移：旧 tone v2 不得升级，新配方明确版本2', () => {
    assert.equal(Pipeline.defaultAdjustments().spatialModelVersion, 2);
    assert.equal(Pipeline.fromLayer({ contrast: 10 }).spatialModelVersion, 1);
    const old = Pipeline.defaultAdjustments(); delete old.spatialModelVersion;
    assert.equal(Pipeline.normalizeAdjustments(old).toneModelVersion, 2);
    assert.equal(Pipeline.normalizeAdjustments(old).spatialModelVersion, 1);
    const modern = Pipeline.defaultAdjustments(2, 2);
    assert.deepEqual(plain(Pipeline.normalizeAdjustments(plain(modern))), plain(modern));
    const layer = { id: 'photo', assetUri: '/same.png', adjustments: modern };
    const global = Pipeline.globalStageSignature(layer);
    const key = Coordinator.adjustmentSignature(layer, 1);
    modern.spatialModelVersion = 1;
    assert.equal(Pipeline.globalStageSignature(layer), global, '空间版本不污染上游全局缓存');
    assert.notEqual(Coordinator.adjustmentSignature(layer, 1), key, '最终帧缓存必须区分空间引擎');
  });

  test('HSL 新版本保护无色和低色度，旧红色段配方逐值保留且缓存版本独立', async () => {
    const recipe = Pipeline.defaultAdjustments(); recipe.hsl.red.luminance = 100;
    assert.equal(recipe.hslModelVersion, 2);
    const evaluate = (rgb, version) => {
      const result = [0, 0, 0]; Pipeline.applyHsl(...rgb, recipe.hsl, result, [0, 0, 0], version); return result;
    };
    for (const gray of [0, 1 / 255, 0.18, 0.5, 0.99, 1]) {
      assert.deepEqual(evaluate([gray, gray, gray], 2), [gray, gray, gray]);
    }
    assert.ok(evaluate([0.5, 0.5, 0.5], 1)[0] > 0.76, '旧配方不能因修复被悄悄重解释');
    for (const color of [[0.8, 0.2, 0.1], [0.6, 0.5, 0.1], [0.01, 0.15, 0.3]]) {
      assert.deepEqual(evaluate(color, 2), evaluate(color, 1), '高色度区域强度保持原定义');
    }
    const nearRed = evaluate([0.500001, 0.5, 0.5], 2);
    const nearGreen = evaluate([0.5, 0.500001, 0.5], 2);
    assert.ok(nearRed.every((value, index) => Math.abs(value - nearGreen[index]) < 0.000004),
      '无色附近色相分支不同不得造成可见明度跳变');
    const old = { ...recipe }; delete old.hslModelVersion;
    assert.equal(Pipeline.normalizeAdjustments(old).hslModelVersion, 1);
    assert.equal(Pipeline.fromLayer({}).hslModelVersion, 1);
    assert.notEqual(Pipeline.globalStageSignature({ adjustments: recipe }),
      Pipeline.globalStageSignature({ adjustments: old }));
    const layer = { adjustments: old };
    assert.equal(Pipeline.neutralAdjustmentsForLayer(layer).hslModelVersion, 1);
    const source = image(17, 1, (x) => [x * 15, x * 15, x * 15, 255]);
    const actual = new Uint8Array(source);
    await Pipeline.applyGlobalStage(actual, 17, 1, { adjustments: recipe }, undefined, false);
    assert.deepEqual(actual, source, '实际全局管线也必须选择新 HSL，不只私有方法通过');
  });

  test('实际预览服务穿过裁切和全局缓存后仍传入裁切前尺度，不二次裁切或污染底图', async () => {
    const Geometry = production('services/render/GeometryPipelineService.ets', 'GeometryPipelineService', geometry);
    const calls = [];
    class Task {
      constructor(_name, work, ...args) { this.work = work; this.args = args; calls.push(args); }
      setTransferList() {}
      static isCanceled() { return false; }
    }
    const Preview = production('services/render/AdjustmentPreviewService.ets', 'AdjustmentPreviewService', {
      ...histogram, ...tile, photographicSpatialScale: spatialScale,
      AdjustmentPipelineService: Pipeline, GeometryPipelineService: Geometry,
      taskpool: { Task, Priority: { HIGH: 1 }, execute: async task => task.work(...task.args) }
    });
    const width = 384, height = 64;
    const input = image(width, height, (x, y) => {
      const value = Math.round(115 + 38 * Math.sin(x * Math.PI / 5) + 21 * Math.sin(y * Math.PI / 9));
      return [value, value + 8, value + 30, 255];
    });
    const saved = new Uint8Array(input), published = [];
    let decodes = 0;
    Preview.inspectSource = async () => ({ rawWidth: width, rawHeight: height,
      orientedWidth: width, orientedHeight: height, orientation: 1 });
    Preview.decodeCachedOrientedRgba = async (_uri, _descriptor, target) => {
      decodes++;
      return target.width === width ? new Uint8Array(input) : downsample(input, width, height, 2);
    };
    Preview.createPreviewPixelMap = async (pixels, outputWidth, outputHeight) => {
      published.push({ pixels: new Uint8Array(pixels), width: outputWidth, height: outputHeight });
      return { release: async () => {} };
    };
    Preview.writePreviewPng = async (_context, _map, _layer, request) => `/preview-${request}.png`;
    const layer = { id: 'scale-crop', assetUri: '/source.png', geometry: { crop: { left: 0.25, right: 0.25 } },
      adjustments: Pipeline.defaultAdjustments() };
    layer.adjustments.clarity = 40;
    await Preview.render({}, layer, width, Preview.createToken(1));
    layer.adjustments.clarity = 75;
    await Preview.render({}, layer, width, Preview.createToken(2));
    await Preview.render({}, layer, width / 2, Preview.createToken(3));
    assert.equal(decodes, 2, '同分辨率参数变化应复用真实全局帧缓存');
    assert.equal(calls[0][4], true);
    assert.equal(calls[1][4], false, '全局帧已裁切，不能重复应用几何');
    assert.equal(calls[1][5], true);
    assert.equal(calls[0].at(-1), width / 1024);
    assert.equal(calls[1].at(-1), width / 1024, '缓存宽度已缩小一半，但滤镜参考尺度必须不变');
    assert.equal(calls[2].at(-1), width / 2048);
    for (let index = 0; index < published.length; index += 1) {
      const small = index === 2;
      const source = small ? downsample(input, width, height, 2) : input;
      const cropped = Geometry.transformRgba({ pixels: source, width: width / (small ? 2 : 1),
        height: height / (small ? 2 : 1), parameters: layer.geometry });
      const options = { clarity: index === 0 ? 40 : 75 };
      assert.deepEqual(published[index].pixels, render(cropped.pixels, cropped.width, cropped.height,
        options, 8, width / (small ? 2048 : 1024)));
      assert.notDeepEqual(published[index].pixels, render(cropped.pixels, cropped.width, cropped.height,
        options, 8, spatialScale(cropped.width, cropped.height)), '用裁切后尺寸计算会改变效果，该对照不能空转');
    }
    assert.deepEqual(input, saved);
  });

  test('复制、重置和 RAW 重显影均保留旧空间版本，包括 tone2 无空间字段的已存项目', () => {
    const asset = (raw = false) => ({ source: '文件', uri: raw ? 'photo.dng' : 'photo.png',
      fileName: raw ? 'photo.dng' : 'photo.png', extension: raw ? 'dng' : 'png', isRawCandidate: raw,
      sizeText: '1 KB', sizeBytes: 1024, modifiedTimeText: '', isOriginalPhoto: true, pixelWidth: 60, pixelHeight: 40 });
    for (const version of [undefined, 1, 2]) {
      const session = Editor.createSessionFromAsset(asset(true));
      const selected = session.document.layers[0];
      selected.adjustments.toneModelVersion = 2;
      selected.adjustments.texture = 50;
      selected.adjustments.spatialModelVersion = version;
      const before = plain(session);
      const expected = version === 2 ? 2 : 1;
      assert.equal(Editor.copyLayer(selected).adjustments.spatialModelVersion, expected);
      for (const method of ['resetLayerTone', 'resetAllLayerAdjustments']) {
        const reset = Editor[method](session, selected.id).document.layers[0].adjustments;
        assert.equal(reset.spatialModelVersion, expected);
        assert.equal(reset.toneModelVersion, 2);
        assert.equal(reset.texture, 0);
      }
      const raw = Editor.upsertRawDevelopmentLayer(session, { rawSourceUri: 'photo.dng', asset: asset(),
        exposureEv: 0, temperatureKelvin: 5400, tint: 0, highlightProtection: 0,
        workingPrecision: '16-bit-linear', outputBitsPerChannel: 16 }).document.layers[0].adjustments;
      assert.equal(raw.spatialModelVersion, expected);
      assert.equal(raw.toneModelVersion, 2);
      assert.deepEqual(plain(session), before, '版本补齐不能改写旧历史对象');
    }
  });

  test('真实导出和直方图也携带裁切前尺度，不能各自改变空间效果', async () => {
    const Geometry = production('services/render/GeometryPipelineService.ets', 'GeometryPipelineService', geometry);
    const context = { ...histogram, photographicSpatialScale: spatialScale,
      AdjustmentPipelineService: Pipeline, GeometryPipelineService: Geometry,
      DEFAULT_OUTPUT_COLOR_PROFILE: 'sRGB', image: { PropertyKey: {} } };
    const Canvas = production('services/render/CanvasExportService.ets', 'CanvasExportService', context);
    const Histogram = production('services/render/EditorHistogramService.ets', 'EditorHistogramService', context);
    const width = 256, height = 48;
    const input = image(width, height, (x, y) => {
      const value = Math.round(95 + 25 * Math.sin(x * Math.PI / 3) + 13 * Math.sin(y * Math.PI / 5));
      return [value, value + 15, value + 35, 255];
    });
    const layer = { geometry: { crop: { left: 0.25, right: 0.25 } }, adjustments: Pipeline.defaultAdjustments() };
    layer.adjustments.texture = 65; layer.adjustments.clarity = 65;
    const decoded = { pixels: new Uint8Array(input), width, height, spatialScale: spatialScale(width, height),
      sourceRect: { x: 0, y: 0, width: 900, height: 600 }, maskInverted: false, maskDensity: 1 };
    const cropped = Canvas.applyGeometry(decoded, layer);
    const expected = render(cropped.pixels, cropped.width, cropped.height, layer.adjustments, 8, decoded.spatialScale);
    assert.equal(cropped.width, width / 2);
    assert.equal(cropped.spatialScale, decoded.spatialScale);
    await Canvas.applyToneAdjustments(cropped.pixels, cropped.width, cropped.height, layer, undefined, cropped.spatialScale);
    assert.deepEqual(cropped.pixels, expected);
    Histogram.decode = async uri => ({ uri, pixels: new Uint8Array(input), width, height });
    const result = await Histogram.create('/source.png', undefined, layer);
    const expectedHistogram = histogram.createLuminanceHistogram(expected);
    for (const [key, value] of Object.entries(expectedHistogram)) assert.deepEqual(result[key], value, key);
    assert.deepEqual(input, decoded.pixels, '导出裁切和直方图不可覆盖原始解码副本');
  });

  test('实际管线调用新核心，旧无字段配方保持旧结果，取消检查在批间执行', async () => {
    const input = image(17, 19, (x, y) => [(x * y * 17) % 256, 72, 198, x % 4 ? 255 : 0]);
    const recipe = Pipeline.defaultAdjustments(); recipe.texture = 50; recipe.noiseReduction = 80;
    const actual = new Uint8Array(input);
    let checkpoints = 0;
    await Pipeline.applyAfterGlobalStage(actual, 17, 19, { adjustments: recipe }, () => checkpoints++, false);
    assert.deepEqual(actual, render(input, 17, 19, recipe, 8, spatialScale(17, 19)));
    assert.ok(checkpoints >= 3);
    const explicit = new Uint8Array(input), missing = new Uint8Array(input);
    const old = { ...recipe, spatialModelVersion: 1 };
    const unversioned = { ...old }; delete unversioned.spatialModelVersion;
    await Pipeline.applyAfterGlobalStage(explicit, 17, 19, { adjustments: old }, undefined, false);
    await Pipeline.applyAfterGlobalStage(missing, 17, 19, { adjustments: unversioned }, undefined, false);
    assert.deepEqual(explicit, missing);
    assert.notDeepEqual(actual, explicit);
    const cancelled = new Uint8Array(input);
    await assert.rejects(Pipeline.applyAfterGlobalStage(cancelled, 17, 19, { adjustments: recipe },
      () => { throw new Error('cancel'); }, false), /cancel/);
    assert.deepEqual(cancelled, input, '批开始前取消不得写入像素');
    assert.ok(nativeHandles.every(handle => handle.disposed), '正常完成的原生句柄必须释放');
    let checks = 0;
    await assert.rejects(Pipeline.applyAfterGlobalStage(new Uint8Array(input), 17, 19, { adjustments: recipe },
      () => { if (++checks === 3) throw new Error('cancel after rows'); }, false), /cancel after rows/);
    assert.ok(nativeHandles.at(-1).disposed, '批间取消必须走 finally 释放');
    const realRender = nativeSpatial.renderSpatialRows;
    try {
      nativeSpatial.renderSpatialRows = () => { throw new Error('native failure'); };
      await assert.rejects(Pipeline.applyAfterGlobalStage(new Uint8Array(input), 17, 19,
        { adjustments: recipe }, undefined, false), /native failure/);
      assert.ok(nativeHandles.at(-1).disposed, '原生执行失败也不能泄漏持有源缓冲的句柄');
    } finally { nativeSpatial.renderSpatialRows = realRender; }
  });
});
