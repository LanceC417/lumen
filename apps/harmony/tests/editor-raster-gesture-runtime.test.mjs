import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import { describe, test } from 'node:test';
import {
  identityLiveEffects, requiresEditorRasterDraft, resolveEditorCanvasInteractiveTransition,
  resolveEditorCanvasLiveEffectDelta, resolveEditorCanvasLiveEffects
} from '../entry/src/main/ets/services/editor/EditorCanvasPresentationMath.ts';
import { ADJUSTMENT_LAYER_TYPE, GROUP_LAYER_TYPE, collectVisibleRenderableLayerIndexes } from '../entry/src/main/ets/services/editor/LayerStructureMath.ts';

function loadClass(path, name, dependencies) {
  const source = readFileSync(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');
  const body = source.slice(source.indexOf(`export class ${name}`)).replace('export class', 'class');
  return runInNewContext(stripTypeScriptTypes(`${body}\n${name};`), dependencies);
}

const neutral = () => ({
  exposure: 0, contrast: 0, highlights: 0, shadows: 0, whites: 0, blacks: 0,
  temperature: 0, tint: 0, vibrance: 0, saturation: 0, texture: 0, clarity: 0,
  dehaze: 0, sharpening: 0, noiseReduction: 0, vignette: 0
});

function session(overrides = {}) {
  const adjustments = { ...neutral(), ...overrides };
  return {
    dirty: false, selectedLayerId: 'galaxy-primary',
    document: {
      projectId: 'galaxy-job-project', documentVersion: 1,
      importedAsset: { uri: '/sandbox/galaxy.png', pixelWidth: 320, pixelHeight: 240 },
      layers: [{
        id: 'galaxy-primary', type: 'image', visible: true, locked: false,
        assetUri: '/sandbox/galaxy.png', displayAssetUri: '/sandbox/galaxy-display.png',
        width: 320, height: 240, x: 0, y: 0, scaleX: 1, scaleY: 1, rotation: 0,
        brightness: 0, ...adjustments, adjustments
      }]
    },
    viewport: { zoom: 1, offsetX: 0, offsetY: 0 }
  };
}

function histogram(mean = 0.3) {
  return {
    bins: [0.2, 1, 0.1], redBins: [0.3, 1, 0.1], greenBins: [0.1, 1, 0.2], blueBins: [0.2, 0.5, 1],
    redMean: mean, greenMean: mean, blueMean: mean, shadowClippingRatio: 0, highlightClippingRatio: 0
  };
}

function fixture(initial = session()) {
  let committed = initial;
  const calls = { sessions: [], history: [], drafts: [], fast: [], cancelled: [], histograms: [], histogramUris: [], setters: [] };
  const timers = new Map();
  let timerId = 0;
  const effects = { identityLiveEffects, requiresEditorRasterDraft, resolveEditorCanvasInteractiveTransition,
    resolveEditorCanvasLiveEffectDelta, resolveEditorCanvasLiveEffects };
  const EditorPageQuery = {
    layer: (value, id) => value.document.layers.find((layer) => layer.id === id),
    layerLocked: (value, id) => value.document.layers.find((layer) => layer.id === id)?.locked === true,
    displayImageUri: (value) => value
  };
  const AdjustmentPipelineService = {
    fromLayer: (layer) => ({ ...neutral(), ...layer.adjustments }),
    requiresRasterPreview: (layer) => Object.values(layer.adjustments).some((value) => value !== 0),
    isNeutral: (layer) => Object.values(layer.adjustments).every((value) => value === 0)
  };
  // Platform and immutable session setters are fakes; controller methods and canvas projection are production code.
  const EditorSessionService = {};
  for (const [method, field] of Object.entries({
    Exposure: 'exposure', Brightness: 'brightness', Contrast: 'contrast', Highlights: 'highlights',
    Shadows: 'shadows', Whites: 'whites', Blacks: 'blacks', Temperature: 'temperature', Tint: 'tint',
    Saturation: 'saturation', Vibrance: 'vibrance', Texture: 'texture', Clarity: 'clarity', Dehaze: 'dehaze',
    Sharpening: 'sharpening', NoiseReduction: 'noiseReduction', Vignette: 'vignette'
  })) {
    EditorSessionService[`setLayer${method}`] = (value, layerId, number) => {
      calls.setters.push({ field, number });
      const draft = structuredClone(value);
      const layer = draft.document.layers.find((item) => item.id === layerId);
      layer[field] = number;
      if (field !== 'brightness') layer.adjustments[field] = number;
      draft.dirty = true;
      return draft;
    };
  }
  const Coordinator = loadClass('services/render/EditorPreviewCoordinator.ets', 'EditorPreviewCoordinator', {
    AdjustmentPipelineService, GeometryPipelineService: { isNeutral: () => true },
    ADJUSTMENT_LAYER_TYPE, GROUP_LAYER_TYPE
  });
  const Document = loadClass('pages/EditorDocumentPageController.ets', 'EditorDocumentPageController', {
    ...effects, EditorPreviewCoordinator: Coordinator, AdjustmentPipelineService, EditorSessionService,
    MAX_EDITOR_HISTORY_STEPS: 50,
    EditorHistoryController: class { push(value) { calls.history.push(value); } },
    setTimeout: (callback, delay) => {
      const id = ++timerId;
      timers.set(id, { callback, delay });
      return id;
    },
    clearTimeout: (id) => timers.delete(id),
    AdjustmentPreviewService: { retainPublishedPreview() {}, invalidateLayer() {} }
  });
  const Adjustment = loadClass('pages/EditorAdjustmentPageController.ets', 'EditorAdjustmentPageController', {
    ...effects, EditorSessionService, EditorPageQuery
  });
  const Canvas = loadClass('pages/EditorCanvasPageViewModel.ets', 'EditorCanvasPageViewModel', {
    ...effects, EditorPageQuery, AdjustmentPipelineService, EditorPreviewCoordinator: Coordinator,
    collectVisibleRenderableLayerIndexes
  });
  const document = new Document();
  const adjustment = new Adjustment();
  const baseHistogram = histogram();
  const preview = {
    adjustmentPreviews: [], previewUnadjustedColor: false,
    interactiveAdjustmentActive: false, interactiveAdjustmentSettling: false,
    interactiveAdjustmentLayerId: '', interactiveAdjustmentControlId: '',
    interactiveAdjustmentBaseValue: 0, interactiveAdjustmentValue: 0,
    canvasInteractiveState: { active: false, layerId: '', ...identityLiveEffects() },
    histogramBins: baseHistogram.bins, histogramRedBins: baseHistogram.redBins,
    histogramGreenBins: baseHistogram.greenBins, histogramBlueBins: baseHistogram.blueBins,
    histogramRedMean: 0.3, histogramGreenMean: 0.3, histogramBlueMean: 0.3,
    histogramShadowClipping: 0, histogramHighlightClipping: 0
  };
  const bridge = {
    preview, chrome: { editorStatusMessage: '' }, getSession: () => committed,
    setSession: (value) => calls.sessions.push(value), getContext: () => undefined,
    getDeviceType: () => 'pad', autoSaveSuppressed: () => false, saveSilently: async () => {}
  };
  document.previewCoordinator.cancelAdjustment = (id) => calls.cancelled.push(id);
  document.previewCoordinator.requestInteractiveAdjustment = (value) => calls.drafts.push(value.getSession());
  document.previewCoordinator.requestFastThenFinalAdjustment = (value) => {
    calls.fast.push(value.getSession());
    if (!Coordinator.needsRasterPreview(value.getSession().document.layers[0])) {
      value.onAdjustmentRemoved(value.getSession().selectedLayerId, false);
    }
  };
  document.requestHistogramForSession = (_bridge, value) => calls.histograms.push(value);
  document.requestHistogram = (_bridge, uri, layer) => calls.histogramUris.push({ uri, layer });
  const adjustmentBridge = {
    chrome: bridge.chrome, getSession: () => committed,
    updateSession: (value) => calls.sessions.push(value), pushHistory: () => calls.history.push(committed),
    gateAdvancedAdjustment: () => true,
    requestInteractiveDraftPreview: (value, id, base, next, begin) =>
      document.previewInteractiveAdjustment(bridge, id, base, next, begin, value)
  };
  const publish = (value, key, usedOriginalSource = false) => {
    const layer = value.document.layers[0];
    document.publishAdjustmentPreview(bridge, {
      layerId: layer.id, sourceUri: layer.assetUri,
      uri: usedOriginalSource ? layer.assetUri : `/preview/${key}.png`, frameKey: key,
      width: 320, height: 240, version: 1, usedOriginalSource, histogram: histogram(0.45)
    }, Coordinator.adjustmentSignature(layer, value.document.documentVersion));
  };
  const flushZeroTimers = () => {
    for (const [id, timer] of [...timers]) {
      if (timer.delay !== 0) continue;
      timers.delete(id);
      timer.callback();
    }
  };
  const drag = (id, value, baseValue = 0, begin = true) =>
    adjustment.previewInteractive(adjustmentBridge, id, value, baseValue, begin);
  return { adjustment, adjustmentBridge, document, bridge, preview, calls, timers,
    publish, drag, flushZeroTimers, setCommitted: (value) => { committed = value; },
    committed: () => committed, canvas: () => Canvas.presentations(committed, preview)[0] };
}

function assertNeutralEffects(actual) {
  const expected = identityLiveEffects();
  assert.equal(actual.liveBrightness ?? actual.brightness, expected.brightness);
  assert.equal(actual.liveContrast ?? actual.contrast, expected.contrast);
  assert.equal(actual.liveSaturation ?? actual.saturation, expected.saturation);
  assert.equal(actual.liveBlur ?? actual.blur, expected.blur);
  assert.deepEqual(Array.from(actual.liveColorMatrix ?? actual.colorMatrix), expected.colorMatrix);
}

describe('raster gesture page and canvas runtime', () => {
  test('contrast +50 creates a true immutable draft with no project/history publication or approximate color filter', () => {
    const f = fixture();
    f.drag('contrast', 50);
    assert.equal(f.calls.drafts.length, 1);
    assert.equal(f.calls.drafts[0].document.layers[0].contrast, 50);
    assert.equal(f.calls.drafts[0].document.layers[0].adjustments.contrast, 50);
    assert.equal(f.committed().document.layers[0].contrast, 0);
    assert.equal(f.committed().dirty, false);
    assert.deepEqual(f.calls.sessions, []);
    assert.deepEqual(f.calls.history, []);
    assertNeutralEffects(f.preview.canvasInteractiveState);
    assertNeutralEffects(f.canvas());
    assert.equal(f.timers.size, 0, 'raster gestures do not schedule an approximate histogram');
    assert.equal(f.preview.histogramRedMean, 0.3);
  });

  test('locked layers cannot make a preview draft; advanced controls retain the entitlement gate', () => {
    const locked = session();
    locked.document.layers[0].locked = true;
    const f = fixture(locked);
    f.drag('contrast', 50);
    assert.deepEqual(f.calls.setters, []);
    assert.deepEqual(f.calls.drafts, []);
    const gated = fixture();
    gated.adjustmentBridge.gateAdvancedAdjustment = () => false;
    for (const id of ['texture', 'clarity', 'dehaze', 'sharpening', 'noise-reduction', 'vignette']) {
      gated.drag(id, 50);
    }
    assert.deepEqual(gated.calls.drafts, []);
    gated.drag('contrast', 50);
    assert.equal(gated.calls.drafts.length, 1, 'basic contrast remains available');
  });

  test('drag and release retain the last exact frame without GPU reapplication until the final is published', () => {
    const f = fixture(session({ contrast: 10 }));
    f.publish(f.committed(), 'previous');
    f.drag('contrast', 50, 10);
    assert.equal(f.canvas().exactPreviewFrameKey, 'previous');
    assert.equal(f.canvas().showExactPreview, true);
    assertNeutralEffects(f.canvas());
    f.publish(f.calls.drafts[0], 'draft-50');
    assert.equal(f.canvas().exactPreviewFrameKey, 'draft-50');
    assertNeutralEffects(f.canvas());
    assert.equal(f.preview.histogramRedMean, 0.45, 'histogram follows rendered pixels');
    f.setCommitted(session({ contrast: 50 }));
    f.document.settleInteractiveAdjustment(f.bridge);
    assert.equal(f.canvas().exactPreviewFrameKey, 'draft-50');
    assertNeutralEffects(f.canvas());
    f.flushZeroTimers();
    assert.equal(f.calls.fast.length, 1);
    assert.equal(f.calls.fast[0], f.committed(), 'final request reads the committed session');
    assert.equal(f.canvas().exactPreviewFrameKey, 'draft-50');
    f.publish(f.committed(), 'final-50');
    assert.equal(f.canvas().exactPreviewFrameKey, 'final-50');
    assert.equal(f.preview.interactiveAdjustmentActive, false);
    assertNeutralEffects(f.preview.canvasInteractiveState);
    assertNeutralEffects(f.canvas());
    assert.deepEqual(f.calls.sessions, []);
    assert.deepEqual(f.calls.history, []);
  });

  test('returning to neutral publishes the source without reapplying committed contrast; removal clears settling', () => {
    const f = fixture(session({ contrast: 50 }));
    f.publish(f.committed(), 'previous-50');
    f.drag('contrast', 0, 50);
    assert.equal(f.canvas().exactPreviewFrameKey, 'previous-50');
    const neutralDraft = f.calls.drafts[0];
    f.publish(neutralDraft, 'neutral', true);
    assert.equal(f.canvas().showExactPreview, false);
    assert.equal(f.canvas().exactPreviewUri, '/sandbox/galaxy-display.png');
    assertNeutralEffects(f.canvas());
    assert.deepEqual(f.calls.histogramUris.at(-1), { uri: '/sandbox/galaxy-display.png', layer: undefined },
      'neutral histogram must sample the displayed source, not reapply committed +50');
    f.setCommitted(session());
    f.document.settleInteractiveAdjustment(f.bridge);
    f.flushZeroTimers();
    assert.equal(f.preview.interactiveAdjustmentActive, false);
    assert.equal(f.preview.interactiveAdjustmentSettling, false);
    assert.equal(f.preview.adjustmentPreviews.length, 0);
    assertNeutralEffects(f.canvas());
  });

  test('a completed neutral draft samples the displayed source even if the finger already moved away from zero', () => {
    const f = fixture(session({ contrast: 50 }));
    f.drag('contrast', 0, 50);
    const completedNeutral = f.calls.drafts[0];
    f.drag('contrast', 60, 50, false);
    f.publish(completedNeutral, 'neutral-in-flight', true);
    assert.equal(f.canvas().showExactPreview, false);
    assertNeutralEffects(f.canvas());
    assert.deepEqual(f.calls.histogramUris.at(-1), { uri: '/sandbox/galaxy-display.png', layer: undefined });
  });

  test('clipping warnings sample the displayed completed draft rather than newer touch parameters', () => {
    const f = fixture();
    f.bridge.chrome.showHighlightClippingWarning = true;
    f.drag('contrast', 20);
    const completedDraft = f.calls.drafts[0];
    f.drag('contrast', 60, 0, false);
    f.publish(completedDraft, 'completed-20');
    assert.deepEqual(f.calls.histogramUris.at(-1), { uri: '/preview/completed-20.png', layer: undefined });
  });

  test('a new gesture supersedes a settling draft, retaining its complete frame and not running its old final callback', () => {
    const f = fixture();
    f.drag('contrast', 50);
    f.publish(f.calls.drafts[0], 'contrast-50');
    f.setCommitted(session({ contrast: 50 }));
    f.document.settleInteractiveAdjustment(f.bridge);
    f.drag('exposure', 1, 0, true);
    assert.equal(f.preview.interactiveAdjustmentSettling, false);
    assert.equal(f.preview.interactiveAdjustmentControlId, 'exposure');
    assert.equal(f.calls.drafts.at(-1).document.layers[0].adjustments.exposure, 1);
    assert.equal(f.calls.drafts.at(-1).document.layers[0].adjustments.contrast, 50);
    assert.equal(f.canvas().exactPreviewFrameKey, 'contrast-50');
    assertNeutralEffects(f.canvas());
    f.flushZeroTimers();
    assert.equal(f.calls.fast.length, 0, 'the old settle callback cannot promote the new draft');
    assert.deepEqual(f.calls.cancelled, ['galaxy-primary', 'galaxy-primary']);
  });
});
