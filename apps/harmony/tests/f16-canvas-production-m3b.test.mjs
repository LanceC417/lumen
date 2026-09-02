import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { describe, test } from 'node:test';
import {
  F16_CANVAS_PRODUCTION_ORCHESTRATOR_VERSION,
  planF16CanvasProduction
} from '../entry/src/main/ets/services/render/F16CanvasProductionMath.ts';
import {
  compileF16LayerRecipe,
  F16_LAYER_RECIPE_COMPILER_VERSION,
  f16LayerRecipeIdentity
} from '../entry/src/main/ets/services/render/F16LayerRecipeMath.ts';

function layer(overrides = {}) {
  return {
    id: 'layer-1', name: 'photo', type: '图片', visible: true, locked: false,
    opacity: 1, assetUri: '/tmp/photo.tif', color: '#fff', x: 0, y: 0,
    width: 900, height: 600, rotation: 0, scaleX: 1, scaleY: 1,
    blendMode: 'normal', ...overrides
  };
}

function recipe(overrides = {}) {
  const identity = [{ input: 0, output: 0 }, { input: 1, output: 1 }];
  const channel = { hue: 0, saturation: 0, luminance: 0 };
  const zone = { hue: 0, saturation: 0, luminance: 0 };
  return {
    toneModelVersion: 2, spatialModelVersion: 2, hslModelVersion: 2,
    exposure: 0, contrast: 0, highlights: 0, shadows: 0, whites: 0, blacks: 0,
    temperature: 0, tint: 0, vibrance: 0, saturation: 0, texture: 0, clarity: 0,
    dehaze: 0, sharpening: 0, noiseReduction: 0, vignette: 0,
    toneCurve: identity,
    rgbCurves: { red: identity, green: identity, blue: identity },
    colorGrading: { shadows: zone, midtones: zone, highlights: zone, balance: 0, blending: 50 },
    hsl: {
      red: channel, orange: channel, yellow: channel, green: channel,
      aqua: channel, blue: channel, purple: channel, magenta: channel
    },
    ...overrides
  };
}

describe('M3B-B6 production recipe and platform capability', () => {
  test('the v2 layer recipe compiles every connected node once in deterministic order', () => {
    const adjusted = recipe({
      exposure: 1, contrast: 12, temperature: 8, vibrance: 9, saturation: 7,
      texture: 4, clarity: 5, sharpening: 6, noiseReduction: 3, vignette: -8,
      toneCurve: [{ input: 0, output: 0.02 }, { input: 1, output: 0.96 }],
      rgbCurves: {
        red: [{ input: 0, output: 0.01 }, { input: 1, output: 1 }],
        green: [{ input: 0, output: 0 }, { input: 1, output: 1 }],
        blue: [{ input: 0, output: 0 }, { input: 1, output: 1 }]
      },
      hsl: { ...recipe().hsl, blue: { hue: 4, saturation: 6, luminance: -2 } },
      colorGrading: {
        ...recipe().colorGrading,
        highlights: { hue: 42, saturation: 8, luminance: 2 }
      }
    });
    const nodes = compileF16LayerRecipe(layer({
      brightness: 3, gradientSmoothing: 11, glow: 12, highlightBloom: 13
    }), adjusted);
    assert.deepEqual(nodes.map(node => node.kind), [
      'EXPOSURE', 'WHITE_BALANCE', 'BASIC_TONE', 'MASTER_CURVE', 'HSL',
      'COLOR_GRADING', 'RGB_CURVES', 'SATURATION', 'VIGNETTE', 'SPATIAL_DETAIL',
      'GRADIENT_SMOOTHING', 'SOFT_GLOW', 'HIGHLIGHT_BLOOM'
    ]);
    assert.equal(nodes.find(node => node.kind === 'HSL').channels[5].lightness, -2);
    assert.match(f16LayerRecipeIdentity(nodes), new RegExp(`^${F16_LAYER_RECIPE_COMPILER_VERSION}\\|`));
  });

  test('legacy recipes and missing LUT data fail before platform pixel work', () => {
    assert.throws(() => compileF16LayerRecipe(layer(), recipe({ toneModelVersion: 1 })), /显式迁移/);
    assert.throws(() => compileF16LayerRecipe(layer({ lut: { strength: 0.5 } }), recipe()), /LUT/);
    const cube = { title: 'identity', size: 2, domainMinimum: [0, 0, 0],
      domainMaximum: [1, 1, 1], data: [], colorSpaceHint: 'sRGB' };
    for (let blue = 0; blue < 2; blue += 1) for (let green = 0; green < 2; green += 1) {
      for (let red = 0; red < 2; red += 1) cube.data.push(red, green, blue);
    }
    assert.equal(compileF16LayerRecipe(layer({ lut: { strength: 0.5 } }), recipe(), cube)
      .at(-1).kind, 'CUBE_LUT');
    assert.deepEqual(compileF16LayerRecipe(layer({ lut: { strength: 0 } }), recipe()), []);
  });

  test('full layer trees, transforms, crop, masks and 50MP geometry use dynamic tiled reads', () => {
    const base = {
      visibleLayers: [layer()], documentWidth: 6000, documentHeight: 4000,
      outputWidth: 6000, outputHeight: 4000,
      source: { width: 6000, height: 4000, orientation: 1 }
    };
    const exact = planF16CanvasProduction(base);
    assert.equal(exact.pixelLayers[0].readMode, 'DYNAMIC_LAYER_REGION_DECODE');
    assert.equal(exact.orchestratorVersion, F16_CANVAS_PRODUCTION_ORCHESTRATOR_VERSION);
    const geometric = planF16CanvasProduction({
      ...base,
      visibleLayers: [layer({ geometry: {
        lens: { k1: 0.12 }, rotationDegrees: 8, verticalPerspective: 0.1,
        crop: { left: 0.1, right: 0.05 }
      } })]
    });
    assert.equal(geometric.pixelLayers[0].rasterWidth, 5100);
    const masked = planF16CanvasProduction({
      ...base,
      visibleLayers: [layer({
        maskUri: '/tmp/mask.png', maskEnabled: true, maskWidth: 1000, maskHeight: 667,
        maskDensity: 0.7, maskInverted: true
      })]
    });
    assert.equal(masked.pixelLayers[0].maskEnabled, true);
    const fiftyMp = {
      visibleLayers: [layer()], documentWidth: 10000, documentHeight: 5000,
      outputWidth: 10000, outputHeight: 5000,
      source: { width: 10000, height: 5000, orientation: 1 }
    };
    const tiled50 = planF16CanvasProduction({ ...fiftyMp,
      visibleLayers: [layer({ geometry: { rotationDegrees: 1, crop: { left: 0.02 } } })] });
    assert.equal(tiled50.pixelLayers[0].sourceWidth * tiled50.pixelLayers[0].sourceHeight, 50_000_000);
    const group = layer({ id: 'group', type: '图层组', assetUri: '' });
    const child = layer({ id: 'child', parentGroupId: 'group', x: 33, rotation: 12 });
    const adjustment = layer({ id: 'adjust', type: '调整图层', assetUri: '' });
    const tree = planF16CanvasProduction({ ...base, visibleLayers: [group, child, adjustment],
      sources: [{ layerId: 'child', width: 6000, height: 4000, orientation: 1 }], source: undefined });
    assert.equal(tree.hierarchy.roots.length, 2);
    assert.equal(tree.pixelLayers[0].layer.id, 'child');
    assert.throws(() => planF16CanvasProduction({ ...base,
      visibleLayers: [layer({ maskEnabled: true })] }), /像素引用/);
    for (const orientation of [3, 6, 8]) {
      const swapsAxes = orientation === 6 || orientation === 8;
      const oriented = planF16CanvasProduction({ ...base, source: {
        width: swapsAxes ? 4000 : 6000, height: swapsAxes ? 6000 : 4000,
        storageWidth: 6000, storageHeight: 4000, orientation
      } });
      assert.equal(oriented.pixelLayers[0].orientation, orientation);
      assert.equal(oriented.pixelLayers[0].storageWidth, 6000);
    }
    assert.throws(() => planF16CanvasProduction({ ...base,
      source: { ...base.source, orientation: 2 } }), /EXIF/);
    assert.throws(() => planF16CanvasProduction({ ...base, source: {
      width: 6000, height: 4000, storageWidth: 6000, storageHeight: 4000, orientation: 6
    } }), /尺寸与存储尺寸不一致/);
  });

  test('platform source proves region decode, cache orchestration, unpremultiply and shared sink wiring', () => {
    const source = readFileSync(new URL(
      '../entry/src/main/ets/services/render/F16CanvasPlatformExecutor.ets', import.meta.url
    ), 'utf8');
    const working = readFileSync(new URL(
      '../entry/src/main/ets/services/render/WorkingRasterImageService.ets', import.meta.url
    ), 'utf8');
    const maskSource = readFileSync(new URL(
      '../entry/src/main/ets/services/render/F16MaskPlatformService.ets', import.meta.url
    ), 'utf8');
    assert.match(working, /desiredRegion: options\.desiredRegion/);
    assert.match(source, /decodeLinearRec2020F16/);
    assert.match(source, /desiredRegion:/);
    assert.match(source, /F16TileCacheService\.read/);
    assert.match(source, /F16TileCacheService\.write/);
    assert.match(source, /planGeometryOutputTile/);
    assert.match(source, /transformRgbaF16Tile/);
    assert.match(source, /planGeometryMaskTileSource/);
    assert.match(source, /F16MaskPlatformService\.readCoverage/);
    assert.match(source, /maskCoverage/);
    assert.match(maskSource, /desiredRegion:/);
    assert.match(maskSource, /inspectFrame/);
    assert.match(maskSource, /coverageChannel/);
    assert.match(source, /renderF16TileReference/);
    assert.match(source, /renderF16CanvasFloat32OutputTileReference/);
    assert.match(source, /renderF16LayerTreeTileReference/);
    assert.match(source, /planF16LayerCanvasTile/);
    assert.match(source, /CubeLutRepositoryService\.loadForRender/);
    assert.match(source, /image\.AlphaType\.PREMUL/);
    assert.match(source, /writeOutputTile/);
  });
});
