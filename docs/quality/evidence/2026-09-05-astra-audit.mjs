import assert from 'node:assert/strict';
import test from 'node:test';

// 独立审计反例：断言目标行为，基线 ce32920 应有 5 项失败。
// 不加入 pnpm test；后续修复时可把对应反例转入正常回归组。
// 复用现有加载器执行完整生产类，只替换 Harmony 平台解码、文件系统等边界。
const base = new URL('../../../apps/harmony/', import.meta.url);
const { production, Pipeline, memoryTextDisk } = await import(
  new URL('tests/helpers/data-safety-production.mjs', base));
const { loadRenderProduction } = await import(new URL('tests/helpers/render-production-fixture.mjs', base));
const renderModules = [
  'F16BlendMath', 'F16CanvasProductionMath', 'F16CanvasLayoutMath', 'F16CanvasMaskMath',
  'F16CanvasStructureMath', 'F16CanvasTileExecutorMath', 'F16LayerCompositeMath',
  'F16LayerRecipeMath', 'F16OutputTonePolicyMath', 'F16TilePipelineMath', 'GeometryMath',
  'OutputGamutMappingMath', 'WorkingColorSpaceMath', 'ExifOrientationMath', 'ColorProfileMath'
];
const math = {};
for (const name of renderModules) Object.assign(math,
  await import(new URL(`entry/src/main/ets/services/render/${name}.ts`, base)));
const editorMath = {};
for (const name of ['LayerStructureMath', 'EditorSessionAssetMath', 'LayerLayoutMath',
  'MaskRasterMath', 'MaskCoverageMath', 'LayerClippingMath']) Object.assign(editorMath,
  await import(new URL(`entry/src/main/ets/services/editor/${name}.ts`, base)));
const contracts = {};
for (const name of ['EditorLayerTypes', 'DocumentColorPipeline', 'DocumentColorMigrationMath',
  'LayerMaskGradientEditMath']) Object.assign(contracts,
  await import(new URL(`entry/src/main/ets/models/${name}.ts`, base)));
const Editor = production('services/editor/EditorSessionService.ets', 'EditorSessionService', {
  ...editorMath, ...contracts, AdjustmentPipelineService: Pipeline
});
const Migration = production('services/editor/F16ProjectMigrationService.ets', 'F16ProjectMigrationService', {
  ...editorMath, ...contracts,
  ...await import(new URL('entry/src/main/ets/services/render/PhotographicCurveMath.ts', base)),
  EditorSessionService: Editor, AdjustmentPipelineService: Pipeline
});

function layer(id, overrides = {}) {
  return { id, name: id, type: '图片', visible: true, locked: false, assetUri: `/fixture/${id}.tiff`,
    color: '#00000000', x: 0, y: 0, width: 900, height: 600, rotation: 0,
    scaleX: 1, scaleY: 1, blendMode: 'normal', opacity: 1,
    adjustments: Pipeline.defaultAdjustments(), ...overrides };
}

function asset(uri, width = 4000, height = 4000) {
  return { source: '文件', uri, fileName: uri.split('/').at(-1), extension: 'tiff',
    isRawCandidate: false, sizeText: '64 B', sizeBytes: 64, modifiedTimeText: '',
    isOriginalPhoto: true, pixelWidth: width, pixelHeight: height };
}

function f16Fixture(extra = {}) {
  const rasters = new Map();
  const fileIo = {
    OpenMode: { READ_ONLY: 1 }, openSync: uri => ({ fd: uri }), closeSync() {},
    statSync: () => ({ size: 64, mtime: 1 })
  };
  const image = {
    AlphaType: { PREMUL: 'PREMUL', UNPREMUL: 'UNPREMUL' },
    PropertyKey: { ORIENTATION: 'Orientation' },
    createImageSource(uri) {
      const data = rasters.get(uri);
      if (!data) throw new Error(`Unknown fixture ${uri}`);
      return { data, async getImageInfo() { return { size: { width: data.width, height: data.height } }; },
        async getImageProperty() { return '1'; }, async release() {} };
    }
  };
  // 输入已是线性 Rec.2020 F16；仅裁出请求区域，不另写调整、几何或合成算法。
  const WorkingRasterImageService = { async decodeLinearRec2020F16(source, options) {
    const rect = options.desiredRegion, { width, height } = rect.size;
    const pixels = new Uint16Array(width * height * 4);
    for (let y = 0; y < height; y++) {
      const offset = ((rect.y + y) * source.data.width + rect.x) * 4;
      pixels.set(source.data.pixels.subarray(offset, offset + width * 4), y * width * 4);
    }
    return { width, height, pixelMap: {
      async getImageInfo() { return { alphaType: image.AlphaType.UNPREMUL }; },
      async readPixelsToBuffer(buffer) { new Uint16Array(buffer).set(pixels); }, async release() {}
    } };
  } };
  const F16 = production('services/render/F16CanvasPlatformExecutor.ets', 'F16CanvasPlatformExecutor', {
    ...math, ...contracts, fileIo, image, WorkingRasterImageService,
    AdjustmentPipelineService: Pipeline, F16MaskPlatformService: { async close() {} }, ...extra
  });
  return {
    raster(uri, rgba, width = 4, height = 2) {
      const pixels = new Uint16Array(width * height * 4);
      for (let i = 0; i < pixels.length; i += 4) pixels.set(rgba.map(math.floatToHalf), i);
      rasters.set(uri, { pixels, width, height });
    },
    render(layers, cacheContext) {
      return F16.render({ visibleLayers: layers, documentWidth: 4, documentHeight: 2,
        outputWidth: 4, outputHeight: 2, inputReference: 'DISPLAY_REFERRED',
        outputProfileId: 'sRGB', isCancelled: () => false, cacheContext });
    }
  };
}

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

test('A02 合成预览：方形照片切换到组/调整图层后不能被拉伸成 3:2', async t => {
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
  const pixels = new Uint8Array(normalized.width * normalized.height * 4);
  const rect = Canvas.fitRect(900, 600, 1);
  await Canvas.compositeLayer(pixels, normalized.width, normalized.height, rect,
    { pixels: new Uint8Array(4 * 4 * 4).fill(255), width: 4, height: 4, sourceRect: rect },
    square.document.layers[0]);
  const leftCenter = (Math.floor(normalized.height / 2) * normalized.width) * 4;
  t.diagnostic(JSON.stringify({ document: [4000, 4000], preview: [normalized.width, normalized.height],
    leftMarginAlpha: pixels[leftCenter + 3], uiFrame: '900x600 ImageFit.Fill' }));
  // 保持 3:2 展示帧时，方图两侧必须留空；或者改为真实比例预览并同时修正 UI 放置。
  assert.equal(pixels[leftCenter + 3], 0, '方形照片在 3:2 逻辑画布左侧应有透明留白');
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
