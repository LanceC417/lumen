import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import { describe, test } from 'node:test';
import * as colorMath from '../entry/src/main/ets/services/render/AdjustmentColorMath.ts';
import * as toneMath from '../entry/src/main/ets/services/render/PhotographicToneMath.ts';
import * as curveMath from '../entry/src/main/ets/services/render/PhotographicCurveMath.ts';
import * as tileMath from '../entry/src/main/ets/services/render/AdjustmentTileMath.ts';
import * as spatialMath from '../entry/src/main/ets/services/render/AdjustmentSpatialMath.ts';
import * as landscapeMath from '../entry/src/main/ets/services/render/LandscapeEffectMath.ts';
import * as layoutMath from '../entry/src/main/ets/services/editor/LayerLayoutMath.ts';
import * as structureMath from '../entry/src/main/ets/services/editor/LayerStructureMath.ts';
import { copyDocumentColorPipeline } from '../entry/src/main/ets/models/DocumentColorPipeline.ts';
import { copyLayerMaskGradientEdit } from '../entry/src/main/ets/models/LayerMaskGradientEditMath.ts';

const source = readFileSync(new URL('../entry/src/main/ets/services/render/AdjustmentPipelineService.ets', import.meta.url), 'utf8');
function runtime() {
  const native = [];
  const body = source.slice(source.indexOf('export class AdjustmentPipelineService')).replace('export class', 'class');
  const Pipeline = runInNewContext(stripTypeScriptTypes(`${body}\nAdjustmentPipelineService;`), {
    ...colorMath, ...toneMath, ...curveMath, ...tileMath, ...spatialMath, ...landscapeMath,
    EPSILON: 0.0001, ROWS_PER_YIELD: 8, setTimeout,
    CubeLutRenderService: { isEnabled: () => false },
    NativeAdjustmentRenderService: { applyBasic: (_pixels, _width, _height, layer, recipe) => {
      native.push({ layer, recipe });
      return undefined;
    } }
  });
  return { Pipeline, native };
}
function sessionRuntime(Pipeline) {
  const editorSource = readFileSync(new URL(
    '../entry/src/main/ets/services/editor/EditorSessionService.ets', import.meta.url), 'utf8');
  const body = editorSource.slice(editorSource.indexOf('const EMPTY_EDITOR_ASSET'))
    .replace('export class EditorSessionService', 'class EditorSessionService');
  // Run actual layer construction, copying, resets and RAW upsert. Only the optional
  // LUT repository boundary is replaced by a value clone; no recipe logic is mocked.
  return runInNewContext(stripTypeScriptTypes(`${body}\nEditorSessionService;`), {
    AdjustmentPipelineService: Pipeline, ...layoutMath, ...structureMath,
    copyDocumentColorPipeline, copyLayerMaskGradientEdit,
    CubeLutRepositoryService: { copyLayerSettings: structuredClone }
  });
}
function fixtureAsset(raw = false) {
  return { source: '文件', uri: raw ? 'original.dng' : 'source.png', fileName: raw ? 'original.dng' : 'source.png',
    extension: raw ? 'dng' : 'png', isRawCandidate: raw, sizeText: '1 KB', sizeBytes: 1024,
    modifiedTimeText: '', isOriginalPhoto: true, pixelWidth: 256, pixelHeight: 128 };
}
function versionedSession(Editor, Pipeline, kind, raw = false) {
  const session = Editor.createSessionFromAsset(fixtureAsset(raw));
  const selected = session.document.layers[0];
  selected.brightness = 25;
  selected.glow = 12;
  selected.contrast = 35;
  const recipe = Pipeline.defaultAdjustments(kind === 'v2' ? 2 : 1);
  recipe.contrast = 35;
  recipe.highlights = -25;
  recipe.shadows = 16;
  recipe.dehaze = 9;
  if (kind === 'missing-version') delete recipe.toneModelVersion;
  selected.adjustments = kind === 'flat' ? undefined : recipe;
  return session;
}
const plain = (value) => JSON.parse(JSON.stringify(value));
const identity = () => [{ input: 0, output: 0 }, { input: 1, output: 1 }];
const layer = (adjustments) => ({ id: 'photo', assetUri: 'source.png', brightness: 0, adjustments });
async function fallback(Pipeline, recipe, colors, brightness = 0) {
  const bytes = new Uint8Array(colors.flat());
  await Pipeline.applyGlobalAdjustments(bytes, colors.length, 1, recipe, brightness, undefined, false);
  return Array.from(bytes);
}

describe('production photographic pipeline versioning and composed pixels', () => {
  test('HSL每帧只预计算一组通道，v1/v2数学与逐次解析完全一致', async () => {
    const { Pipeline } = runtime();
    const recipe = Pipeline.defaultAdjustments();
    recipe.hsl.red.hue = 25;
    recipe.hsl.orange.saturation = -30;
    recipe.hsl.blue.luminance = 18;
    const channels = Pipeline.hslChannels(recipe.hsl);
    for (const version of [1, 2]) {
      for (let index = 0; index < 513; index += 1) {
        const red = index / 512;
        const green = index % 3 === 0 ? red : ((index * 17) % 513) / 512;
        const blue = index % 3 === 0 ? red : ((index * 31) % 513) / 512;
        const reference = [], actual = [];
        Pipeline.applyHsl(red, green, blue, recipe.hsl, reference, [], version);
        Pipeline.applyHsl(red, green, blue, recipe.hsl, actual, [], version, channels);
        assert.deepEqual(actual, reference);
      }
    }
    const buildChannels = Pipeline.hslChannels;
    let calls = 0;
    Pipeline.hslChannels = (hsl) => { calls += 1; return buildChannels(hsl); };
    const pixels = new Uint8Array(64 * 64 * 4).fill(100);
    await Pipeline.applyGlobalAdjustments(pixels, 64, 64, recipe, 0, undefined, false);
    assert.equal(calls, 1, '4096像素不能重建4096次通道数组');
  });

  test('new recipes are v2; unversioned objects and flat legacy layers remain v1', () => {
    const { Pipeline } = runtime();
    assert.equal(Pipeline.defaultAdjustments().toneModelVersion, 2);
    assert.equal(Pipeline.normalizeAdjustments().toneModelVersion, 2);
    const legacy = Pipeline.defaultAdjustments();
    delete legacy.toneModelVersion;
    assert.equal(Pipeline.normalizeAdjustments(legacy).toneModelVersion, 1);
    const flat = Pipeline.fromLayer({ contrast: 10, temperature: 4 });
    assert.equal(flat.toneModelVersion, 1);
    assert.equal(flat.contrast, 10);
    assert.equal(flat.temperature, 4);
  });

  test('serialization, normalization and global cache keys retain engine semantics', () => {
    const { Pipeline } = runtime();
    const recipe = Pipeline.defaultAdjustments();
    recipe.shadows = 24;
    const restored = Pipeline.normalizeAdjustments(plain(recipe));
    assert.deepEqual(plain(restored), plain(recipe));
    const modern = Pipeline.globalStageSignature(layer(restored));
    restored.toneModelVersion = 1;
    assert.notEqual(Pipeline.globalStageSignature(layer(restored)), modern);
  });

  test('production tone and complete resets preserve the existing engine, including legacy missing fields', () => {
    const { Pipeline } = runtime();
    const Editor = sessionRuntime(Pipeline);
    for (const kind of ['v1', 'v2', 'missing-version', 'flat']) {
      for (const method of ['resetLayerTone', 'resetAllLayerAdjustments']) {
        const session = versionedSession(Editor, Pipeline, kind);
        const before = plain(session);
        const result = Editor[method](session, session.selectedLayerId);
        const target = result.document.layers[0];
        assert.equal(target.adjustments.toneModelVersion, kind === 'v2' ? 2 : 1, `${kind}:${method}`);
        assert.deepEqual(plain(target.adjustments), plain(Pipeline.defaultAdjustments(
          kind === 'v2' ? 2 : 1, kind === 'flat' ? 1 : 2, kind === 'flat' ? 1 : 2)));
        assert.equal(target.brightness, 0);
        assert.equal(target.contrast, 0, 'legacy scalar mirrors must reset alongside the recipe');
        if (method === 'resetAllLayerAdjustments') assert.equal(target.glow, 0);
        assert.deepEqual(plain(session), before, 'reset must not mutate the old session / undo snapshot');
      }
    }
  });

  test('actual RAW redevelopment resets refinement values but preserves the pre-existing layer engine', () => {
    const { Pipeline } = runtime();
    const Editor = sessionRuntime(Pipeline);
    for (const kind of ['v1', 'v2', 'missing-version', 'flat']) {
      const session = versionedSession(Editor, Pipeline, kind, true);
      const before = plain(session);
      const result = Editor.upsertRawDevelopmentLayer(session, {
        rawSourceUri: 'original.dng', asset: fixtureAsset(), exposureEv: 0.6,
        temperatureKelvin: 5800, tint: 7, highlightProtection: 40,
        workingPrecision: 'RGBA_F16', workingPrimaries: 'REC2020_D65',
        workingTransfer: 'SCENE_LINEAR', workingProfileId: 'LIBRAW_REC2020_D65_GAMMA1_V1',
        workingProfileVerified: true, outputBitsPerChannel: 16
      });
      const target = result.document.layers[0];
      assert.equal(result.document.layers.length, 1, 'redevelopment must replace, not append');
      assert.equal(target.id, session.selectedLayerId);
      assert.equal(target.adjustments.toneModelVersion, kind === 'v2' ? 2 : 1, kind);
      assert.deepEqual(plain(target.adjustments), plain(Pipeline.defaultAdjustments(
        kind === 'v2' ? 2 : 1, kind === 'flat' ? 1 : 2, kind === 'flat' ? 1 : 2)));
      assert.equal(target.brightness, 0);
      assert.equal(target.glow, 0);
      assert.equal(target.rawExposureEv, 0.6);
      assert.equal(target.rawTemperatureKelvin, 5800);
      assert.equal(target.rawWorkingPrecision, 'RGBA_F16');
      assert.equal(target.rawWorkingPrimaries, 'REC2020_D65');
      assert.equal(target.rawWorkingTransfer, 'SCENE_LINEAR');
      assert.equal(target.rawWorkingProfileId, 'LIBRAW_REC2020_D65_GAMMA1_V1');
      assert.equal(target.rawWorkingProfileVerified, true);
      assert.equal(target.rawOutputBitsPerChannel, 16);
      const copiedTarget = Editor.cloneSession(result).document.layers[0];
      assert.equal(copiedTarget.rawWorkingProfileId, 'LIBRAW_REC2020_D65_GAMMA1_V1');
      assert.equal(copiedTarget.rawWorkingProfileVerified, true);
      assert.deepEqual(plain(session), before, 'RAW upsert must preserve previous history appearance');
    }
  });

  test('new asset, RAW and adjustment layers still start at v2, including RAW appended to a legacy project', () => {
    const { Pipeline } = runtime();
    const Editor = sessionRuntime(Pipeline);
    for (const raw of [false, true]) {
      assert.equal(Editor.createSessionFromAsset(fixtureAsset(raw)).document.layers[0].adjustments.toneModelVersion, 2);
    }
    const legacy = versionedSession(Editor, Pipeline, 'v1');
    const withAdjustment = Editor.addAdjustmentLayer(legacy);
    assert.equal(withAdjustment.document.layers.at(-1).adjustments.toneModelVersion, 2);
    const appended = Editor.upsertRawDevelopmentLayer(legacy, {
      rawSourceUri: 'new-original.dng', asset: fixtureAsset(), exposureEv: 0,
      temperatureKelvin: 5500, tint: 0, highlightProtection: 0,
      workingPrecision: '16-bit-linear', outputBitsPerChannel: 16
    });
    assert.equal(appended.document.layers.length, 2);
    assert.equal(appended.document.layers[0].adjustments.toneModelVersion, 1);
    assert.equal(appended.document.layers[1].adjustments.toneModelVersion, 2,
      'new RAW gets v2 before applyRawRecipe reads its version; it must not inherit v1 from the project');
  });

  test('v2 normalization repairs descending master curve without rewriting v1 or RGB creative curves', () => {
    const { Pipeline } = runtime();
    const recipe = Pipeline.defaultAdjustments();
    const descending = [{ input: 0, output: 0 }, { input: 0.25, output: 0.72 },
      { input: 0.5, output: 0.5 }, { input: 0.75, output: 0.75 }, { input: 1, output: 1 }];
    recipe.toneCurve = descending;
    recipe.rgbCurves.red = descending;
    const modern = Pipeline.normalizeAdjustments(recipe);
    assert.equal(modern.toneCurve[1].output, modern.toneCurve[2].output);
    assert.equal(modern.rgbCurves.red[1].output, 0.72);
    const legacy = Pipeline.normalizeAdjustments({ ...recipe, toneModelVersion: 1 });
    assert.deepEqual(plain(legacy.toneCurve), descending);
    assert.equal(recipe.toneCurve[1].output, 0.72, 'normalization must be immutable');
  });

  test('zero recipe is byte exact, with no native invocation or hidden change to alpha', async () => {
    const { Pipeline, native } = runtime();
    const input = [0, 1, 2, 0, 20, 36, 64, 127, 254, 255, 0, 255];
    for (const version of [1, 2]) {
      const bytes = new Uint8Array(input);
      const recipe = Pipeline.defaultAdjustments(); recipe.toneModelVersion = version;
      await Pipeline.applyToPixels(bytes, 3, 1, layer(recipe), undefined, false);
      assert.deepEqual(Array.from(bytes), input);
    }
    assert.equal(native.length, 0);
  });

  test('native dispatch sends version and limits v2 dehaze to supported basic stage', async () => {
    const { Pipeline, native } = runtime();
    const recipe = Pipeline.defaultAdjustments(); recipe.contrast = 10;
    await Pipeline.applyGlobalStage(new Uint8Array([20, 36, 64, 255]), 1, 1, layer(recipe), undefined, false);
    assert.equal(native.at(-1).recipe.toneModelVersion, 2);
    recipe.toneModelVersion = 1;
    await Pipeline.applyGlobalStage(new Uint8Array([20, 36, 64, 255]), 1, 1, layer(recipe), undefined, false);
    assert.equal(native.at(-1).recipe.toneModelVersion, 1);
    recipe.dehaze = 5;
    assert.equal(Pipeline.supportsNativeBasicGlobalStage(recipe), false);
    recipe.toneModelVersion = 2;
    assert.equal(Pipeline.supportsNativeBasicGlobalStage(recipe), true);
    recipe.toneCurve = [{ input: 0, output: 0 }, { input: 0.5, output: 0.7 }, { input: 1, output: 1 }];
    assert.equal(Pipeline.supportsNativeBasicGlobalStage(recipe), true, 'v2 shares its exact master LUT with native');
    recipe.toneModelVersion = 1;
    assert.equal(Pipeline.supportsNativeBasicGlobalStage(recipe), false, 'legacy master remains unchanged on fallback');
    recipe.toneModelVersion = 2;
    recipe.hsl.red.hue = 3;
    assert.equal(Pipeline.supportsNativeBasicGlobalStage(recipe), false);
  });

  test('legacy sky contrast is stable; v2 does not independently clip red/green to zero', async () => {
    const { Pipeline } = runtime();
    const recipe = Pipeline.defaultAdjustments(); recipe.contrast = 10;
    const modern = await fallback(Pipeline, recipe, [[20, 36, 64, 173]]);
    recipe.toneModelVersion = 1;
    assert.deepEqual(await fallback(Pipeline, recipe, [[20, 36, 64, 173]]), [0, 0, 38, 173]);
    assert.ok(modern[0] > 0 && modern[0] < modern[1] && modern[1] < modern[2], String(modern));
    assert.equal(modern[3], 173);
  });

  test('master lifting preserves blue order and gray neutrality in the real fallback; channels intentionally change colors', async () => {
    const { Pipeline } = runtime();
    const recipe = Pipeline.defaultAdjustments();
    recipe.toneCurve = [{ input: 0, output: 0 }, { input: 0.25, output: 0.48 },
      { input: 0.5, output: 0.5 }, { input: 0.75, output: 0.75 }, { input: 1, output: 1 }];
    const colors = [[20, 36, 64, 255], [200, 215, 235, 130], [80, 80, 80, 254]];
    const result = await fallback(Pipeline, recipe, colors);
    assert.ok(result[0] < result[1] && result[1] < result[2]);
    assert.ok(result[4] < result[5] && result[5] < result[6], 'bluish star must not turn yellow');
    assert.equal(result[8], result[9]); assert.equal(result[9], result[10]);
    assert.equal(result[3], 255); assert.equal(result[7], 130); assert.equal(result[11], 254);
    recipe.toneCurve = identity();
    recipe.rgbCurves.red = [{ input: 0, output: 0 }, { input: 0.5, output: 0.9 }, { input: 1, output: 1 }];
    const creative = await fallback(Pipeline, recipe, [[80, 80, 80, 255]]);
    assert.ok(creative[0] > creative[1]);
  });

  test('master curve composite is monotone across a full gray ramp and both output extremes', async () => {
    const { Pipeline } = runtime();
    const ramp = Array.from({ length: 256 }, (_, index) => [index, index, index, 255]);
    for (const output of [0.04, 0.5]) {
      const recipe = Pipeline.defaultAdjustments(); recipe.shadows = 40; recipe.contrast = 15;
      recipe.toneCurve = [{ input: 0, output: 0 }, { input: 0.25, output },
        { input: 0.5, output: 0.5 }, { input: 0.75, output: 0.75 }, { input: 1, output: 1 }];
      const result = await fallback(Pipeline, recipe, ramp);
      for (let index = 4; index < result.length; index += 4) {
        assert.ok(result[index] >= result[index - 4]);
        assert.equal(result[index], result[index + 1]);
        assert.equal(result[index + 1], result[index + 2]);
      }
    }
  });
});
