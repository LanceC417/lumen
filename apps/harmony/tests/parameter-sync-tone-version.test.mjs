import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import { describe, test } from 'node:test';

const root = '../entry/src/main/ets/';
function runtimeClass(path, name, context) {
  const source = readFileSync(new URL(`${root}${path}`, import.meta.url), 'utf8');
  const body = source.slice(source.indexOf(`export class ${name}`)).replace('export class', 'class');
  return runInNewContext(stripTypeScriptTypes(`${body}\n${name};`), context);
}
const identity = () => [{ input: 0, output: 0 }, { input: 1, output: 1 }];
const zone = () => ({ hue: 0, saturation: 0, luminance: 0 });
function adjustments(version, marker = 0) {
  return { toneModelVersion: version, exposure: marker / 100, temperature: marker, tint: marker,
    contrast: marker, highlights: marker, shadows: marker, whites: marker, blacks: marker,
    saturation: marker, vibrance: marker, texture: marker, clarity: marker, dehaze: marker,
    sharpening: marker, noiseReduction: marker, vignette: marker,
    toneCurve: identity(), rgbCurves: { red: identity(), green: identity(), blue: identity() },
    hsl: Object.fromEntries(['red', 'orange', 'yellow', 'green', 'aqua', 'blue', 'purple', 'magenta']
      .map((name) => [name, zone()])),
    colorGrading: { shadows: zone(), midtones: zone(), highlights: zone(), balance: 0, blending: 50 }
  };
}
const normalize = (input) => ({ ...structuredClone(input), toneModelVersion: input?.toneModelVersion === 2 ? 2 : 1,
  spatialModelVersion: input?.spatialModelVersion === 2 ? 2 : 1,
  hslModelVersion: input?.hslModelVersion === 2 ? 2 : 1 });
const pipeline = { fromLayer: (layer) => normalize(layer.adjustments), normalizeAdjustments: normalize };
const sessionService = {
  cloneSession: structuredClone,
  setLayerAdjustments: (session, id, input) => {
    const result = structuredClone(session);
    result.document.layers.find((layer) => layer.id === id).adjustments = normalize(input);
    return result;
  }
};
const Sync = runtimeClass('services/editor/LayerParameterSyncService.ets', 'LayerParameterSyncService', {
  GROUP_LAYER_TYPE: 'group', AdjustmentPipelineService: pipeline, EditorSessionService: sessionService,
  CubeLutRepositoryService: { copyLayerSettings: structuredClone }
});
const categories = ['exposure', 'whiteBalance', 'tone', 'color', 'toneCurve', 'landscapeDetail'];
const selection = (...enabled) => Object.fromEntries(
  Object.keys(Sync.defaultSelection()).map((name) => [name, enabled.includes(name)])
);
function session(...versions) {
  const sourceVersion = versions.length > 0 ? versions[0] : 2;
  const targetVersion = versions.length > 1 ? versions[1] : 1;
  return { selectedLayerId: 'source', document: { layers: [
    { id: 'source', type: 'image', locked: false, visible: true, brightness: 20,
      geometry: { lens: { k1: 0.1 } }, adjustments: adjustments(sourceVersion, 20) },
    { id: 'target', type: 'image', locked: false, visible: true, brightness: 7,
      geometry: { lens: { k1: 0.04 } }, adjustments: adjustments(targetVersion, 7) }
  ] } };
}

describe('parameter synchronization across photographic tone versions', () => {
  test('HSL 版本仅随完整 HSL 分组同步，缺失版本仍按旧色段解释', () => {
    for (const [sourceVersion, targetVersion] of [[2, 1], [1, 2], [undefined, 2]]) {
      const fixture = session(2, 2);
      fixture.document.layers[0].adjustments.hslModelVersion = sourceVersion;
      fixture.document.layers[0].adjustments.hsl.red.luminance = 65;
      fixture.document.layers[1].adjustments.hslModelVersion = targetVersion;
      const copied = Sync.synchronizeSameGroup(fixture, 'source', ['target'], selection('hsl'));
      assert.equal(copied.session.document.layers[1].adjustments.hslModelVersion, sourceVersion === 2 ? 2 : 1);
      assert.equal(copied.session.document.layers[1].adjustments.hsl.red.luminance, 65);
      const untouched = Sync.synchronizeSameGroup(fixture, 'source', ['target'], selection('tone'));
      assert.equal(untouched.session.document.layers[1].adjustments.hslModelVersion, targetVersion);
    }
  });
  test('独立空间版本随完整风光细节组复制，未选择该组时目标版本与参数不变', () => {
    for (const [sourceVersion, targetVersion] of [[2, 1], [1, 2], [undefined, 2]]) {
      const fixture = session(2, 2);
      fixture.document.layers[0].adjustments.spatialModelVersion = sourceVersion;
      fixture.document.layers[1].adjustments.spatialModelVersion = targetVersion;
      const copied = Sync.synchronizeSameGroup(fixture, 'source', ['target'], selection('landscapeDetail'));
      assert.equal(copied.session.document.layers[1].adjustments.spatialModelVersion, sourceVersion === 2 ? 2 : 1);
      assert.equal(copied.session.document.layers[1].adjustments.texture, 20);
      const untouched = Sync.synchronizeSameGroup(fixture, 'source', ['target'], selection('tone'));
      assert.equal(untouched.session.document.layers[1].adjustments.spatialModelVersion, targetVersion);
      assert.equal(untouched.session.document.layers[1].adjustments.texture, 7);
    }
  });
  test('every partial dependent category rejects cross-version targets atomically with a useful reason', () => {
    for (const [sourceVersion, targetVersion] of [[2, 1], [1, 2], [2, undefined]]) {
      for (const category of categories) {
        const source = session(sourceVersion, targetVersion);
        const original = structuredClone(source);
        const result = Sync.synchronizeSameGroup(source, 'source', ['target'], selection(category, 'lens'));
        assert.equal(result.appliedLayerIds.length, 0, `${sourceVersion}→${targetVersion}:${category}`);
        assert.equal(result.skippedTargets.length, 1);
        assert.match(result.skippedTargets[0].reason, /引擎版本不同/);
        assert.match(result.skippedTargets[0].reason, /同时勾选曝光、白平衡、明暗、色彩、曲线、风光细节/);
        assert.deepEqual(result.session.document.layers[1], original.document.layers[1],
          'rejected target must not partially receive lens or unselected values');
        assert.deepEqual(source, original, 'sync must not mutate the original or undo snapshot');
      }
    }
  });

  test('all dependent categories propagate the version both ways while preserving unselected HSL/geometry', () => {
    for (const [sourceVersion, targetVersion] of [[2, 1], [1, 2]]) {
      const source = session(sourceVersion, targetVersion);
      source.document.layers[0].adjustments.hsl.red.hue = 55;
      const result = Sync.synchronizeSameGroup(source, 'source', ['target'], selection(...categories));
      const target = result.session.document.layers[1];
      assert.deepEqual([...result.appliedLayerIds], ['target']);
      assert.equal(target.adjustments.toneModelVersion, sourceVersion);
      assert.equal(target.adjustments.contrast, 20);
      assert.equal(target.adjustments.temperature, 20);
      assert.equal(target.adjustments.dehaze, 20);
      assert.equal(target.brightness, 20);
      assert.equal(target.adjustments.hsl.red.hue, 0);
      assert.equal(target.geometry.lens.k1, 0.04);
      assert.equal(source.document.layers[1].adjustments.contrast, 7);
    }
  });

  test('omitting any one dependent category blocks version change even if all other categories are selected', () => {
    for (const omitted of categories) {
      const options = Sync.defaultSelection();
      options[omitted] = false;
      const result = Sync.synchronizeSameGroup(session(), 'source', ['target'], options);
      assert.equal(result.appliedLayerIds.length, 0, omitted);
      assert.match(result.skippedTargets[0].reason, /引擎版本不同/);
    }
  });

  test('same-version partial copies and legacy missing-version copies stay supported', () => {
    for (const version of [1, 2, undefined]) {
      const result = Sync.synchronizeSameGroup(session(version, version), 'source', ['target'], selection('tone'));
      const target = result.session.document.layers[1];
      assert.deepEqual([...result.appliedLayerIds], ['target']);
      assert.equal(target.adjustments.contrast, 20);
      assert.equal(target.adjustments.toneModelVersion, version === 2 ? 2 : 1);
      assert.equal(target.adjustments.temperature, 7, 'unselected white balance remains unchanged');
      assert.equal(target.brightness, 7);
    }
  });

  test('HSL, LUT and geometry-only sync does not replace the target tone model', () => {
    const source = session();
    source.document.layers[0].adjustments.hsl.red.hue = 33;
    source.document.layers[0].lut = { lutId: 'look', strength: 0.2 };
    const result = Sync.synchronizeSameGroup(source, 'source', ['target'], selection('hsl', 'lut', 'lens'));
    const target = result.session.document.layers[1];
    assert.deepEqual([...result.appliedLayerIds], ['target']);
    assert.equal(target.adjustments.toneModelVersion, 1);
    assert.equal(target.adjustments.contrast, 7);
    assert.equal(target.adjustments.hsl.red.hue, 33);
    assert.equal(target.lut.lutId, 'look');
    assert.equal(target.geometry.lens.k1, 0.1);
  });

  test('mixed siblings apply only compatible targets and keep locked-target protection', () => {
    const source = session();
    source.document.layers.push({ ...structuredClone(source.document.layers[1]), id: 'compatible',
      adjustments: adjustments(2, 0) });
    source.document.layers.push({ ...structuredClone(source.document.layers[1]), id: 'locked', locked: true });
    const result = Sync.synchronizeSameGroup(source, 'source', undefined, selection('tone'));
    assert.deepEqual([...result.appliedLayerIds], ['compatible']);
    assert.equal(result.skippedTargets.length, 2);
    assert.match(result.skippedTargets[0].reason, /引擎版本不同/);
    assert.match(result.skippedTargets[1].reason, /锁定/);
  });
});

function libraryFixture() {
  let current = session();
  const calls = { updates: 0, previews: 0, removals: [] };
  const Page = runtimeClass('pages/EditorLibraryPageController.ets', 'EditorLibraryPageController', {
    EditorSessionService: sessionService, LayerParameterSyncService: Sync,
    EditorPageQuery: { layerLocked: (value, id) => value.document.layers.find((layer) => layer.id === id).locked },
    AdjustmentPresetRepositoryService: { find: (_context, id) => ({ name: id, adjustments: adjustments(Number(id)) }) }
  });
  const bridge = { state: { editorAdjustmentUiNonce: 9, parameterSyncSelection: selection('tone') },
    getContext: () => ({}), getSession: () => current,
    updateSession: (next) => { current = next; calls.updates += 1; },
    requestPreview: () => { calls.previews += 1; },
    removePreview: (id) => calls.removals.push(id)
  };
  return { page: new Page(), bridge, calls, get current() { return current; } };
}

describe('version-aware library feedback', () => {
  test('applying either preset version invalidates cached inspector values', () => {
    const f = libraryFixture();
    f.page.applyPreset(f.bridge, '1');
    assert.equal(f.bridge.state.editorAdjustmentUiNonce, 10);
    assert.equal(f.current.document.layers[0].adjustments.toneModelVersion, 1);
    f.page.applyPreset(f.bridge, '2');
    assert.equal(f.bridge.state.editorAdjustmentUiNonce, 11);
    assert.equal(f.current.document.layers[0].adjustments.toneModelVersion, 2);
    assert.equal(f.calls.previews, 2);
  });

  test('cross-version skip reason is visible rather than only a skipped count', () => {
    const f = libraryFixture();
    f.page.applyParameterSync(f.bridge);
    assert.match(f.bridge.state.parameterSyncMessage, /跳过 1 个/);
    assert.match(f.bridge.state.parameterSyncMessage, /引擎版本不同/);
    assert.match(f.bridge.state.parameterSyncMessage, /同时勾选/);
    assert.equal(f.bridge.state.editorStatusMessage, f.bridge.state.parameterSyncMessage);
    assert.equal(f.calls.removals.length, 0, 'no rejected target preview is removed');
  });
});
