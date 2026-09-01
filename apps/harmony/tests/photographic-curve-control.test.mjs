import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import { describe, test } from 'node:test';
import {
  constrainPhotographicCurveOutput,
  normalizePhotographicMasterCurve,
  samplePhotographicCurve
} from '../entry/src/main/ets/services/render/PhotographicCurveMath.ts';
import { requiresEditorRasterDraft } from '../entry/src/main/ets/services/editor/EditorCanvasPresentationMath.ts';

const source = (path) => readFileSync(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');
const controllerSource = source('services/editor/EditorAdjustmentController.ets');
const pageSource = source('pages/EditorAdjustmentPageController.ets');
const panelSource = source('components/LumenEditorAdjustmentPanel.ets');
const identity = () => [{ input: 0, output: 0 }, { input: 1, output: 1 }];
const recipe = (version = 2) => ({ toneModelVersion: version, toneCurve: identity(),
  rgbCurves: { red: identity(), green: identity(), blue: identity() } });
function runtimeClass(text, name, context) {
  const body = text.slice(text.indexOf(`export class ${name}`)).replace('export class', 'class');
  return runInNewContext(stripTypeScriptTypes(`${body}\n${name};`), context);
}
function fixture(adjustments = recipe()) {
  let current = { selectedLayerId: 'result', document: { layers: [
    { id: 'result', locked: false, adjustments: structuredClone(adjustments) }
  ] } };
  const original = structuredClone(current);
  const calls = { histories: 0, updates: [], previews: 0, timers: [], drafts: [] };
  const service = {
    getLayerAdjustments: (session) => structuredClone(session.document.layers[0].adjustments),
    setLayerAdjustments: (session, id, next) => {
      assert.equal(id, 'result');
      const copy = structuredClone(session);
      copy.document.layers[0].adjustments = structuredClone(next);
      return copy;
    },
    setLayerToneCurve: (session, id, points) => service.setLayerAdjustments(session, id,
      { ...service.getLayerAdjustments(session), toneCurve: structuredClone(points) }),
    setLayerRgbCurves: (session, id, curves) => service.setLayerAdjustments(session, id,
      { ...service.getLayerAdjustments(session), rgbCurves: structuredClone(curves) })
  };
  const Controller = runtimeClass(controllerSource, 'EditorAdjustmentController', {
    EditorSessionService: service, constrainPhotographicCurveOutput, normalizePhotographicMasterCurve,
    samplePhotographicCurve
  });
  const Page = runtimeClass(pageSource, 'EditorAdjustmentPageController', {
    EditorSessionService: service, EditorAdjustmentController: Controller, normalizePhotographicMasterCurve,
    samplePhotographicCurve, requiresEditorRasterDraft,
    EditorPageQuery: { layerLocked: (session) => session.document.layers[0].locked },
    setTimeout: (callback) => { calls.timers.push(callback); }
  });
  const bridge = {
    chrome: { editorCurveChannel: 'master', editorAdjustmentUiNonce: 0 },
    getSession: () => current,
    updateSession: (next, history) => { calls.updates.push(history); current = next; },
    pushHistory: () => { calls.histories += 1; },
    gateAdvancedAdjustment: () => true,
    requestFinalPreview: () => { calls.previews += 1; },
    requestInteractiveDraftPreview: draft => calls.drafts.push(draft)
  };
  return { Controller, page: new Page(), bridge, calls, original, service,
    get current() { return current; } };
}

function panelMethods(names) {
  return names.map((name) => {
    const start = panelSource.indexOf(`  private ${name}(`);
    assert.ok(start >= 0, name);
    const nextMethod = panelSource.indexOf('\n  private ', start + 1);
    const nextBuilder = panelSource.indexOf('\n  @Builder', start + 1);
    return panelSource.slice(start, Math.min(...[nextMethod, nextBuilder].filter((offset) => offset >= 0)));
  }).join('\n');
}
function panelFixture(f) {
  const modes = { Begin: 0, Moving: 1, End: 2, Click: 3 };
  const methods = panelMethods(['handleSliderChange', 'commitExactEdit', 'resetControl',
    'publishLiveValue', 'rememberControlValue', 'acceptControlCommit', 'supportsDeferredLive']);
  const Panel = runInNewContext(stripTypeScriptTypes(`class Panel { ${methods} }\nPanel;`),
    { SliderChangeMode: modes });
  const panel = Object.assign(new Panel(), {
    locked: false, liveControlId: '', liveControlValue: 0, liveExternalRevision: 0,
    externalValueRevision: 0, localValuesRevision: 0, localControlIds: [], localControlValues: [],
    lastCommittedControlId: '', lastCommittedControlValue: 0, activeGestureControlId: '',
    exactControlId: '', exactControlText: '', exactValueHint: '',
    onConstrainValue: (id, value) => f.page.constrainValue(f.bridge, id, value),
    onValueChange: (id, value) => f.page.apply(f.bridge, id, value),
    onLiveValueChange: (id, value, base, begin) => f.page.previewInteractive(f.bridge, id, value, base, begin),
    onCommit: () => { f.calls.histories += 1; }, onInteractivePreview() {}, onFinishLivePreview() {}
  });
  return { panel, modes };
}

describe('photographic master control and explicit migration', () => {
  test('v2 master never folds and constrains from the latest actual neighboring values', () => {
    const f = fixture();
    const untouched = f.current;
    f.page.apply(f.bridge, 'curve-shadow', 72);
    assert.equal(f.page.curveOutput(f.bridge, 0.25), 0.5);
    assert.deepEqual(untouched, f.original, 'writing a curve must not mutate the old session');
    f.page.apply(f.bridge, 'curve-highlight', 90);
    f.page.apply(f.bridge, 'curve-midpoint', 80);
    assert.equal(f.page.constrainValue(f.bridge, 'curve-shadow', 72), 72,
      'the old midpoint=50 snapshot must not restrict a newly edited midpoint=80');
    f.page.apply(f.bridge, 'curve-shadow', 72);
    assert.equal(f.page.curveOutput(f.bridge, 0.25), 0.72);
  });

  test('legacy recipes retain their previous creative fold until explicit upgrade', () => {
    for (const version of [1, undefined]) {
      const f = fixture(recipe(version));
      if (version === undefined) delete f.current.document.layers[0].adjustments.toneModelVersion;
      f.page.apply(f.bridge, 'curve-shadow', 72);
      assert.equal(f.page.curveOutput(f.bridge, 0.25), 0.72);
      assert.notEqual(f.current.document.layers[0].adjustments.toneModelVersion, 2);
    }
  });

  test('RGB channel edits remain independent and may deliberately reverse tonal order', () => {
    for (const channel of ['red', 'green', 'blue']) {
      const f = fixture();
      f.bridge.chrome.editorCurveChannel = channel;
      f.page.apply(f.bridge, 'curve-shadow', 72);
      assert.equal(f.page.curveOutput(f.bridge, 0.25), 0.72);
      assert.deepEqual(f.current.document.layers[0].adjustments.toneCurve, identity());
    }
  });

  test('v2 imported non-quarter nodes survive editing and constrain their actual nearest neighbor', () => {
    const custom = recipe();
    custom.toneCurve = [{ input: 0, output: 0 }, { input: 0.3, output: 0.4 },
      { input: 0.5, output: 0.6 }, { input: 1, output: 1 }];
    const f = fixture(custom);
    assert.equal(f.page.curveOutput(f.bridge, 0.25), samplePhotographicCurve(custom.toneCurve, 0.25));
    f.page.apply(f.bridge, 'curve-shadow', 90);
    assert.equal(f.page.curveOutput(f.bridge, 0.25), 0.4);
    assert.equal(f.current.document.layers[0].adjustments.toneCurve.find((point) => point.input === 0.3).output, 0.4);
  });

  test('upgrade repairs the curve, changes only the chosen recipe and creates exactly one undoable node', () => {
    const old = recipe(1);
    old.toneCurve = [{ input: 0, output: 0 }, { input: 0.25, output: 0.72 },
      { input: 0.5, output: 0.5 }, { input: 0.75, output: 0.75 }, { input: 1, output: 1 }];
    const f = fixture(old);
    const undoSnapshot = f.current;
    f.page.upgradeToneModel(f.bridge);
    assert.deepEqual(undoSnapshot, f.original);
    assert.equal(f.current.document.layers[0].adjustments.toneModelVersion, 2);
    assert.equal(f.page.curveOutput(f.bridge, 0.25), 0.61);
    assert.deepEqual(f.current.document.layers[0].adjustments.rgbCurves, old.rgbCurves);
    assert.equal(f.calls.histories, 1);
    assert.deepEqual(f.calls.updates, [false]);
    assert.equal(f.bridge.chrome.editorAdjustmentUiNonce, 1);
    assert.match(f.bridge.chrome.editorStatusMessage, /可撤销/);
    f.calls.timers.forEach((callback) => callback());
    assert.equal(f.calls.previews, 1);
    f.page.upgradeToneModel(f.bridge);
    assert.equal(f.calls.histories, 1, 'already-v2 upgrade is a no-op');
  });

  test('locked layers cannot be upgraded or acquire a history entry', () => {
    const f = fixture(recipe(1));
    f.current.document.layers[0].locked = true;
    f.page.upgradeToneModel(f.bridge);
    assert.equal(f.calls.histories, 0);
    assert.equal(f.current.document.layers[0].adjustments.toneModelVersion, 1);
  });

  test('a drag requesting 72 caches and displays the actual permitted 50, not the raw pointer value', () => {
    const f = fixture();
    const { panel, modes } = panelFixture(f);
    panel.handleSliderChange('curve-shadow', 25, 25, modes.Begin, true, true);
    panel.handleSliderChange('curve-shadow', 72, 25, modes.Moving, true, true);
    assert.equal(panel.liveControlValue, 50);
    panel.handleSliderChange('curve-shadow', 72, 25, modes.End, true, true);
    assert.equal(f.page.curveOutput(f.bridge, 0.25), 0.5);
    assert.equal(panel.localControlValues[0], 50);
    assert.equal(panel.lastCommittedControlValue, 50);
    assert.equal(f.calls.histories, 1);
  });

  test('exact entry and double-tap reset obey the same bound before caching', () => {
    const f = fixture();
    const { panel } = panelFixture(f);
    panel.exactControlId = 'curve-shadow';
    panel.exactControlText = '99';
    panel.commitExactEdit('暗部', 'curve-shadow', 0, 100, 1, 0, 25, true);
    assert.equal(panel.liveControlValue, 50);
    assert.equal(panel.localControlValues[0], 50);
    assert.match(panel.exactValueHint, /限制到 50/);
    f.page.apply(f.bridge, 'curve-shadow', 15);
    f.page.apply(f.bridge, 'curve-midpoint', 20);
    panel.resetControl('curve-shadow', 15, 25, true);
    assert.equal(panel.liveControlValue, 20);
    assert.equal(f.page.curveOutput(f.bridge, 0.25), 0.2);
    assert.match(panel.exactValueHint, /相邻/);
  });

  test('UI discloses version upgrade, color semantics and input/output rather than ambiguous dark slider', () => {
    assert.match(panelSource, /使用新版光线、色彩与细节处理可能改变外观；仅作用于当前图层，可撤销。/);
    assert.match(panelSource, /使用新版调整/);
    assert.match(panelSource, /暗部输入 25% → 输出/);
    assert.match(panelSource, /保色亮度曲线/);
    assert.match(panelSource, /独立颜色通道 · 用于主动调色，允许反转/);
  });
});
