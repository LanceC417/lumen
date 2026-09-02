import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { describe, test } from 'node:test';
import { geometryExportWarningVisible } from '../entry/src/main/ets/models/ExportGeometryPolicy.ts';
import { resolveCanvasRendererPlan } from
  '../entry/src/main/ets/services/render/F16CanvasRoutingMath.ts';
import { planGeometryInputRaster } from '../entry/src/main/ets/services/render/GeometryMath.ts';

function loadCanvas(dependencies) {
  const source = readFileSync(
    new URL('../entry/src/main/ets/services/render/CanvasExportService.ets', import.meta.url), 'utf8'
  ).replace(/^import[\s\S]*?;\n/gm, '').replace(/^export \{[\s\S]*?\} from .*;\n/gm, '')
    .replace(/export /g, '');
  return new Function(...Object.keys(dependencies), `${stripTypeScriptTypes(source)};return CanvasExportService;`)(
    ...Object.values(dependencies)
  );
}

class CanvasExportError extends Error {
  constructor(code, message) {
    super(message);
    this.code = code;
    this.name = 'CanvasExportError';
  }
}

describe('canvas export geometry preflight', () => {
  test('the real renderCanvas path rejects an oversized geometry raster before masks or output allocation', async () => {
    let maskPreloadCount = 0;
    let sourceCloseCount = 0;
    const propertyKeys = new Proxy({}, { get: (_target, key) => String(key) });
    const Canvas = loadCanvas({
      DEFAULT_OUTPUT_COLOR_PROFILE: 'sRGB',
      image: { PropertyKey: propertyKeys },
      buildLayerHierarchy: () => ({ valid: true }),
      collectEffectivelyVisibleLayerIndexes: () => [0],
      GeometryPipelineService: { isNeutral: (geometry) => geometry === undefined },
      resolveCanvasRendererPlan,
      planGeometryInputRaster,
      CanvasExportError
    });
    Canvas.resolveDocumentDimensions = async () => ({ width: 8000, height: 5000 });
    Canvas.normalizeSettings = () => ({
      format: 'PNG', quality: 100, width: 8000, height: 5000,
      transparentBackground: true, backgroundColor: '#00000000',
      metadataPolicy: '移除全部信息', colorProfile: 'sRGB', outputSharpening: 0
    });
    Canvas.canUseDirectSourcePath = async () => false;
    Canvas.openSource = () => ({ source: {} });
    Canvas.closeSource = async () => { sourceCloseCount += 1; };
    Canvas.readSourceDescriptor = async () => ({
      rawWidth: 8000, rawHeight: 5000, orientedWidth: 8000, orientedHeight: 5000, orientation: 1
    });
    Canvas.preloadEnabledMasks = async () => { maskPreloadCount += 1; return new Map(); };

    const layer = {
      id: 'layer-1', name: '超大校正图层', type: '图片', assetUri: '/source.png', visible: true,
      geometry: { lens: { k1: 0.1 } }
    };
    const session = { document: { width: 8000, height: 5000, layers: [layer] } };
    await assert.rejects(
      Canvas.renderCanvas(session, '/output.png'),
      (error) => error.code === 'IMAGE_TOO_LARGE' && /8000 × 5000/.test(error.message)
    );
    assert.equal(maskPreloadCount, 0, 'mask pixels must not be loaded for an export rejected by geometry preflight');
    assert.equal(sourceCloseCount, 1, 'preflight descriptor handles must still be released');
  });

  test('the dialog warning follows original and custom dimensions without blocking supported sizes', () => {
    assert.equal(geometryExportWarningVisible({ widthText: '0', heightText: '0' }, 8000, 5000, true), true);
    assert.equal(geometryExportWarningVisible({ widthText: '4000', heightText: '0' }, 8000, 5000, true), false);
    assert.equal(geometryExportWarningVisible({ widthText: '0', heightText: '0' }, 8000, 5000, false), false);
  });
});
