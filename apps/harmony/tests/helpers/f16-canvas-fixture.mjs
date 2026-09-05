// A03/A04 等 F16 执行器用例的共享夹具。审核反例脚本与常规回归组共用同一份，
// 避免出现第二份夹具实现（见审核报告 C03 的重复内核教训）。

// 独立审计反例：断言目标行为，基线 ce32920 应有 5 项失败。
// 不加入 pnpm test；后续修复时可把对应反例转入正常回归组。
// 复用现有加载器执行完整生产类，只替换 Harmony 平台解码、文件系统等边界。
const base = new URL('../../', import.meta.url);
const { production, Pipeline, memoryTextDisk } = await import('./data-safety-production.mjs');
const { loadRenderProduction } = await import('./render-production-fixture.mjs');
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


export { base, production, loadRenderProduction, Pipeline, memoryTextDisk, math, editorMath,
  contracts, Editor, Migration, layer, asset, f16Fixture };
