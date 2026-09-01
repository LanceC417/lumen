import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { describe, test } from 'node:test';
import * as colors from '../entry/src/main/ets/services/render/AdjustmentColorMath.ts';
import * as tone from '../entry/src/main/ets/services/render/PhotographicToneMath.ts';
import * as curves from '../entry/src/main/ets/services/render/PhotographicCurveMath.ts';
import * as legacy from '../entry/src/main/ets/services/render/AdjustmentSpatialMath.ts';
import * as landscape from '../entry/src/main/ets/services/render/LandscapeEffectMath.ts';
import * as tile from '../entry/src/main/ets/services/render/AdjustmentTileMath.ts';

const devSource = readFileSync(new URL('../entry/src/main/ets/services/dev/AdjustmentPreviewNativeSmokeService.ets', import.meta.url), 'utf8');
function production(path, name, context = {}) {
  const source = readFileSync(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');
  const body = source.replace(/^import[\s\S]*?;\n/gm, '').replace(/export /g, '');
  const dependencies = { ...colors, ...tone, ...curves, ...legacy, ...landscape, ...tile, setTimeout, ...context };
  return new Function(...Object.keys(dependencies), `${stripTypeScriptTypes(body)}\nreturn ${name};`)(...Object.values(dependencies));
}
const Processor = production('services/render/PhotographicSpatialMath.ts', 'PhotographicSpatialProcessor');
const scale = production('services/render/PhotographicSpatialMath.ts', 'photographicSpatialScale');
function runtime(failure = '') {
  const handles = [];
  // 这里只验证自检服务的拒绝/清理控制流；设备上的真实 Native 由单独已编译 parity 和设备执行验证。
  const native = {
    createSpatial(pixels, width, height, a, pixelScale) {
      if (failure === 'native-missing') throw new Error('native unavailable');
      const handle = { pixels, processor: new Processor(pixels, width, height, a, pixelScale), disposed: false };
      handles.push(handle);
      return handle;
    },
    renderSpatialRows(handle, rows) {
      if (failure === 'native-render') throw new Error('native render failure');
      if (failure === 'native-noop') return true;
      if (failure === 'native-alpha') handle.pixels[3] = 0;
      return handle.processor.renderNextRows(rows);
    },
    disposeSpatial(handle) { handle.disposed = true; }
  };
  const Pipeline = production('services/render/AdjustmentPipelineService.ets', 'AdjustmentPipelineService', {
    NativeAdjustmentRenderService: native, photographicSpatialScale: scale, CubeLutRenderService: { isEnabled: () => false }
  });
  const exports = [];
  const frames = new Map();
  const initial = { document: { layers: [{ id: 'fixture', assetUri: '/fixture/detail-patches.png',
    adjustments: Pipeline.defaultAdjustments() }] }, selectedLayerId: 'fixture' };
  let subject;
  const raster = (pixels, usedOriginalSource = false) => ({ width: 320, height: 240, samples: [], pixels, usedOriginalSource });
  const render = async (layer) => {
    const pixels = subject.detailFixture();
    await Pipeline.applyToPixels(pixels, 320, 240, layer, undefined, false);
    return raster(pixels);
  };
  subject = production('services/dev/AdjustmentPreviewNativeSmokeService.ets', 'AdjustmentPreviewNativeSmokeService', {
    AdjustmentPipelineService: Pipeline, PhotographicSpatialProcessor: Processor, photographicSpatialScale: scale,
    NativeAdjustmentRenderService: native,
    WorkflowPngService: { async writePng(path, pixels, width, height, profile) {
      assert.equal(width, 320); assert.equal(height, 240); assert.equal(profile, 'sRGB');
      frames.set(path, raster(pixels, true));
    } },
    WorkflowExecutionRuntimeService: { readExactBytes() { return new Uint8Array([1, 2, 3]); } },
    fileIo: { statSync() { return { size: 3 }; } },
    ImportService: { async createManagedAsset(path, name) { assert.match(name, /^示例 ·/); return { path }; } },
    EditorSessionService: { createSessionFromAsset() { return initial; }, cloneSession: structuredClone },
    CanvasExportService: { async renderCanvas(session, path, settings) {
      exports.push({ path, settings, session });
      assert.equal(settings.format, 'PNG'); assert.equal(settings.outputSharpening, 0);
      assert.equal(settings.metadataPolicy, '移除全部信息'); assert.equal(settings.colorProfile, 'sRGB');
      const frame = failure === 'export-noop' ? raster(subject.detailFixture()) : await render(session.document.layers[0]);
      if (failure === 'export-parity') frame.pixels[0] += 5;
      frames.set(path, frame);
      return { bytesWritten: 1234, usedDirectSourcePath: failure === 'direct-source' };
    } },
    hilog: { info() {} }
  });
  subject.readFrame = async (path, original, fullPixels) => {
    assert.equal(fullPixels, true);
    return frames.get(path);
  };
  subject.renderFrame = async (_context, layer, interactive, _version, sourceWidth, fullPixels) => {
    assert.equal(sourceWidth, 320); assert.equal(fullPixels, true);
    if (failure === 'preview-noop') return raster(subject.detailFixture(), true);
    const frame = await render(layer);
    if (failure === 'preview-parity' && interactive) frame.pixels[0] += 5;
    return frame;
  };
  return { subject, Pipeline, initial, handles, exports };
}

describe('细节/HSL显式设备自检的真实运行契约（主机替换平台，不冒充设备）', () => {
  test('九项小图配方执行真实数学均有非中性效果，并分开记录预览、导出和Native验证', async () => {
    const { subject, initial, handles, exports } = runtime();
    const before = JSON.stringify(initial);
    const results = await subject.verifyDetailFrames({}, '/fixture');
    assert.equal(results.length, 9);
    assert.deepEqual(results.map((r) => r.name), ['spatial-texture', 'spatial-clarity', 'spatial-sharpening',
      'spatial-noise-reduction', 'spatial-combined', 'hsl-hue', 'hsl-saturation', 'hsl-luminance', 'spatial-hsl-combined']);
    assert.ok(results.every((r) => r.spatialModelVersion === 2 && r.hslModelVersion === 2));
    assert.ok(results.every((r) => r.previewChangedPixels > 0 && r.exportChangedPixels > 0 &&
      r.maximumPreviewSourceDelta >= 1 && r.maximumExportSourceDelta >= 1 && r.maximumInteractiveSettledDelta === 0));
    assert.ok(results.filter((r) => r.nativeSpatialVerified).every((r) => r.maximumNativeTsDelta === 0));
    assert.ok(results.filter((r) => !r.nativeSpatialVerified).every((r) => r.maximumNativeTsDelta === -1 && r.hslExecution === 'typescript-v2'));
    assert.ok(handles.length > 0 && handles.every((h) => h.disposed));
    assert.equal(exports.length, 9);
    assert.equal(JSON.stringify(initial), before);
  });

  test('Native不可用、不生效、alpha损坏或渲染抛错不能生成通过证据；已创建句柄始终释放', () => {
    for (const failure of ['native-missing', 'native-noop', 'native-alpha', 'native-render']) {
      const { subject, handles } = runtime(failure);
      const recipe = subject.detailCases()[0].adjustments;
      assert.throws(() => subject.verifySpatialMath(recipe), /native|Native|alpha/);
      assert.ok(handles.every((h) => h.disposed));
    }
  });

  test('预览原图替代、导出未生效、绕过调整、松手跳变均被自检拒绝', async () => {
    for (const failure of ['preview-noop', 'export-noop', 'direct-source', 'preview-parity', 'export-parity']) {
      const { subject, handles } = runtime(failure);
      await assert.rejects(subject.verifyDetailFrames({}, '/fixture'), /非中性|像素不一致/);
      assert.ok(handles.every((h) => h.disposed));
    }
  });

  test('全像素检查严格拒绝尺寸/缺失缓冲/透明度，而不是只检查均匀中心', () => {
    const { subject } = runtime();
    const pixels = subject.detailFixture();
    const frame = { width: 320, height: 240, pixels };
    assert.deepEqual(subject.pixelDifference(frame, frame), { maximumRgbDelta: 0, changedPixels: 0 });
    const changed = { ...frame, pixels: new Uint8Array(pixels) }; changed.pixels[0]++;
    assert.deepEqual(subject.pixelDifference(frame, changed), { maximumRgbDelta: 1, changedPixels: 1 });
    changed.pixels[3] = 0;
    assert.throws(() => subject.pixelDifference(frame, changed), /alpha/);
    assert.throws(() => subject.pixelDifference(frame, { ...frame, width: 319 }), /同尺寸/);
    assert.throws(() => subject.pixelDifference(frame, { ...frame, pixels: undefined }), /同尺寸/);
    assert.match(devSource, /summary\.detailResults = await AdjustmentPreviewNativeSmokeService\.verifyDetailFrames/);
    assert.match(devSource, /CanvasExportService\.renderCanvas/);
    assert.match(devSource, /not camera quality/);
    assert.doesNotMatch(devSource, /saveProject|loadProject|deleteProject|clearCache/);
  });

  test('只更改新建示例命名，十种工作流均有中文业务名且不扫描旧项目', () => {
    const source = readFileSync(new URL('../entry/src/main/ets/services/dev/WorkflowNativeSmokeService.ets', import.meta.url), 'utf8');
    const start = source.indexOf('  private static sampleProjectName(');
    const method = source.slice(start, source.indexOf('  private static async run(', start));
    const Subject = new Function(`${stripTypeScriptTypes(`class Subject { ${method} };`)} return Subject;`)();
    const ids = ['hdr', 'focus', 'denoise', 'long-exposure', 'remove-people', 'light-trails', 'panorama', 'galaxy', 'timelapse-png', 'timelapse-mp4'];
    const names = ids.map((id) => Subject.sampleProjectName(id, '/new-run/12345678'));
    assert.equal(new Set(names).size, 10);
    assert.ok(names.every((name) => /^示例 · [\u4e00-\u9fff]+ · 12345678$/.test(name)));
    assert.doesNotMatch(source, /renameProject|listProjects|\[开发验证\]/);
    assert.match(source, /const projectName = WorkflowNativeSmokeService\.sampleProjectName/);
  });
});
