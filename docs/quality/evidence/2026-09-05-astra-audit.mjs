import assert from 'node:assert/strict';
import test from 'node:test';
import { readFileSync } from 'node:fs';

// 独立审计反例：A01—A05 的目标行为断言。基线 ce32920 时有 5 项失败，现已全部修复。
// 不加入 pnpm test；对应的常规回归见 apps/harmony/tests/audit-2026-09-05-fixes.test.mjs。
// 夹具与常规回归共用同一份 helper，不再维护第二份 F16 执行器夹具（见报告 C03）。
const {
  base, production, loadRenderProduction, Pipeline, memoryTextDisk, math, editorMath, contracts,
  Editor, Migration, layer, asset, f16Fixture
} = await import(new URL('../../../apps/harmony/tests/helpers/f16-canvas-fixture.mjs', import.meta.url));

test('A01 内置 LUT：接入可选持久缓存不能把可渲染配方变成失败', async t => {
  const disk = memoryTextDisk();
  const cubeMath = await import(new URL('entry/src/main/ets/services/render/CubeLutMath.ts', base));
  const cubeContracts = production('models/CubeLut.ets',
    '({ LUMEN_CUBE_LUT_KIND, LUMEN_CUBE_LUT_SCHEMA_VERSION })');
  const Lut = production('services/editor/CubeLutRepositoryService.ets', 'CubeLutRepositoryService', {
    ...disk, ...cubeMath, ...cubeContracts
  });
  // 使用真实仓库生成、序列化、校验和读取内置 LUT，避免用手写 2³ LUT 绕过生产规模。
  const descriptor = Lut.list({ filesDir: '/fixture/files' })[0];
  const settings = Lut.toLayerSettings(descriptor, 1);
  const format = await import(new URL('entry/src/main/ets/services/render/F16TileCacheFormatMath.ts', base));
  const Cache = production('services/render/F16TileCacheService.ets', 'F16TileCacheService', {
    ...disk, ...format
  });
  const fixture = f16Fixture({ CubeLutRepositoryService: Lut, F16TileCacheService: Cache });
  const photo = layer('photo', { lut: settings });
  fixture.raster(photo.assetUri, [1, 1, 1, 1]);
  const control = await fixture.render([photo]);
  assert.equal(control.pixels.length, 32, '无缓存的完整生产执行器必须先成功');
  const document = Lut.loadForRender(settings);
  const nodes = math.compileF16LayerRecipe(photo, Pipeline.fromLayer(photo), {
    ...document, colorSpaceHint: document.inputColorSpace
  });
  t.diagnostic(JSON.stringify({ lut: settings.name, size: settings.size,
    recipeIdentityChars: math.f16LayerRecipeIdentity(nodes).length,
    maximumIdentityChars: format.F16_TILE_CACHE_MAXIMUM_IDENTITY_CHARS }));
  await assert.doesNotReject(() => fixture.render([photo], { cacheDir: '/fixture/cache' }),
    '同一配方加入实际预览使用的 cacheContext 后应继续成功');
});

test('A02 合成预览：方图栅格保持文档比例，展示层按文档矩形放置', async t => {
  const Canvas = production('services/render/CanvasExportService.ets', 'CanvasExportService', {
    ...math, ...editorMath, image: { PropertyKey: {} }
  });
  const Coordinator = production('services/render/EditorPreviewCoordinator.ets', 'EditorPreviewCoordinator', {
    ...editorMath, ...contracts
  });
  const original = Editor.createSessionFromAsset(asset('/fixture/square.tiff'));
  assert.equal(Coordinator.requiresCompositeCanvas(original), false);
  const square = Editor.addAdjustmentLayer(original);
  assert.equal(Coordinator.requiresCompositeCanvas(square), true);
  const disk = memoryTextDisk();
  let previewSettings;
  // 捕获真实预览编排传入导出器的尺寸；此处暂停，不假造 PNG 编码或 UI 运行。
  const Preview = production('services/render/CanvasCompositePreviewService.ets', 'CanvasCompositePreviewService', {
    fileIo: disk.fileIo, CanvasExportService: { async renderCanvas(_session, _path, settings) {
      previewSettings = settings;
      throw new Error('AUDIT_STOP_AT_EXPORT_BOUNDARY');
    } }
  });
  await assert.rejects(Preview.render({ cacheDir: '/fixture/cache' }, square, 320, Preview.createToken(1)),
    /AUDIT_STOP_AT_EXPORT_BOUNDARY/);
  const normalized = Canvas.normalizeSettings(previewSettings, { width: 4000, height: 4000 });
  // 采用的是本节处置方向里的第二种：栅格保持文档真实比例，信箱留白由展示层放置。
  // 它不浪费竖幅/方图的预览分辨率；原始失败结果保留在同目录 .txt 中供追溯。
  const previewAspect = normalized.width / normalized.height;
  const canvasSource = readFileSync(new URL(
    'entry/src/main/ets/components/LumenEditorCanvasLayer.ets', base), 'utf8');
  const viewModelSource = readFileSync(new URL(
    'entry/src/main/ets/pages/EditorCanvasPageViewModel.ets', base), 'utf8');
  t.diagnostic(JSON.stringify({ document: [4000, 4000],
    preview: [normalized.width, normalized.height], previewAspect }));
  assert.ok(Math.abs(previewAspect - 1) < 0.02,
    `方图预览栅格比例应为 1，实际 ${previewAspect}`);
  // 展示层必须按同一份文档矩形放置，而不是铺满 3:2 逻辑工作区。
  assert.match(canvasSource, /showCompositePreview[\s\S]{0,200}documentFrameWidth/);
  assert.match(canvasSource, /hasTransparentContent[\s\S]{0,260}documentFrameWidth/);
  assert.doesNotMatch(canvasSource,
    /Image\(this\.state\.compositePreviewUri\)[\s\S]{0,120}\.width\(900\)\.height\(600\)/);
  // 文档矩形本身由真实文档比例推导，信箱留白因此与栅格比例一致。
  assert.match(viewModelSource, /documentFrameWidth = documentAspect >= 1\.5 \? 900 : 600 \* documentAspect/);
});

test('A03 剪贴：隐藏基底后上层剪贴内容必须不可见', async t => {
  const fixture = f16Fixture();
  const baseLayer = layer('hidden-base', { visible: false });
  const clip = layer('clip', { clipToBelow: true });
  fixture.raster(baseLayer.assetUri, [1, 1, 1, 1]);
  fixture.raster(clip.assetUri, [1, 0, 0, 1]);
  // 和 CanvasExportService.renderCanvas 一样，从完整树取得有效可见节点。
  const layers = [baseLayer, clip];
  const visible = editorMath.collectEffectivelyVisibleLayerIndexes(layers).map(i => layers[i]);
  assert.deepEqual(visible.map(item => item.id), ['clip']);
  const control = await fixture.render([{ ...baseLayer, visible: true, opacity: 0 }, clip]);
  assert.equal(control.pixels[3], 0, '保留零 alpha 基底时剪贴行为正常');
  const result = await fixture.render(visible);
  t.diagnostic(JSON.stringify({ expectedAlpha: 0, actualPixel: Array.from(result.pixels.slice(0, 4)) }));
  assert.equal(result.pixels[3], 0, '不能把缺失剪贴基底解释成不需要剪贴');
});

test('A04 零不透明度：调整图层及其父组不能改变输出高光', async t => {
  const fixture = f16Fixture();
  const photo = layer('white');
  fixture.raster(photo.assetUri, [1, 1, 1, 1]);
  const neutral = await fixture.render([photo]);
  assert.deepEqual(Array.from(neutral.pixels.slice(0, 4)), [255, 255, 255, 255]);
  const adjustment = layer('adjust', { type: '调整图层', assetUri: '', opacity: 0,
    adjustments: { ...Pipeline.defaultAdjustments(), exposure: 2 } });
  const adjusted = await fixture.render([photo, adjustment]);
  const group = layer('group', { type: '图层组', assetUri: '', opacity: 0 });
  const grouped = await fixture.render([photo, group,
    { ...adjustment, parentGroupId: group.id, opacity: 1 }]);
  t.diagnostic(JSON.stringify({ baseline: Array.from(neutral.pixels.slice(0, 4)),
    zeroOpacityAdjustment: Array.from(adjusted.pixels.slice(0, 4)),
    zeroOpacityParentGroup: Array.from(grouped.pixels.slice(0, 4)) }));
  assert.ok([adjusted.pixels, grouped.pixels].every(pixels =>
    Buffer.from(pixels).equals(Buffer.from(neutral.pixels))), '不参与合成的配方不能修改全帧收白策略');
});

test('A05 RAW 修复：替换为 8 位 PNG 后不能沿用旧素材的线性认证', async t => {
  // 只注入实际数学模块，读取能力合同也不维护本地数字副本。
  const repairMath = {
    ...await import(new URL('entry/src/main/ets/services/editor/LocalRepairDocumentMath.ts', base)),
    ...await import(new URL('entry/src/main/ets/services/editor/LocalRepairMath.ts', base))
  };
  const Repair = loadRenderProduction('services/editor/LocalRepairDocumentService.ets',
    'LocalRepairDocumentService', repairMath);
  assert.equal(Repair.getCapability().output, 'PNG_RGBA_8888');
  const original = Editor.createSessionFromAsset(asset('/fixture/linear-rec2020.tiff'));
  Object.assign(original.document.layers[0], { type: 'RAW 显影', rawSourceUri: '/fixture/source.dng',
    rawWorkingPrecision: 'RGBA_F16', rawWorkingPrimaries: 'REC2020_D65',
    rawWorkingTransfer: 'SCENE_LINEAR', rawWorkingProfileVerified: true });
  const migrated = Migration.migrate(original, 'SCENE_REFERRED', true).session;
  const originalLayer = migrated.document.layers[0];
  let replacement;
  try {
    replacement = Editor.replaceLayerRasterAsset(migrated, originalLayer.id, '/fixture/repair-srgb8.png');
  } catch (error) {
    assert.match(error.message, /scene|线性|精度|色彩|修复/i);
    return; // 能力未实现时在写入前拒绝，也是合格的修复方式。
  }
  const result = replacement.document.layers[0];
  t.diagnostic(JSON.stringify({ repairOutput: Repair.getCapability().output, assetUri: result.assetUri,
    precision: result.rawWorkingPrecision, primaries: result.rawWorkingPrimaries,
    transfer: result.rawWorkingTransfer, verified: result.rawWorkingProfileVerified,
    sceneAssessmentStillAvailable: Migration.assess(replacement, 'SCENE_REFERRED').available }));
  assert.ok(result.assetUri === originalLayer.assetUri || result.rawWorkingProfileVerified !== true,
    '旧 TIFF 的 profile 验证结论不能自动认证新生成的 RGBA8888 PNG');
});
