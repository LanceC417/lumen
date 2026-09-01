import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import { describe, test } from 'node:test';
import {
  identityLiveEffects, requiresEditorRasterDraft, resolveEditorCanvasInteractiveTransition,
  resolveEditorCanvasLiveEffectDelta, resolveEditorCanvasLiveEffects, supportsEditorRealtimeGpuProxy
} from '../entry/src/main/ets/services/editor/EditorCanvasPresentationMath.ts';
import { ADJUSTMENT_LAYER_TYPE, GROUP_LAYER_TYPE, collectVisibleRenderableLayerIndexes } from '../entry/src/main/ets/services/editor/LayerStructureMath.ts';
import {
  landscapeEffectProxyStrength,
  landscapeEffectsFromRenderSignature
} from '../entry/src/main/ets/services/render/LandscapeEffectMath.ts';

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
  const calls = { sessions: [], history: [], drafts: [], final: [], fast: [], cancelled: [], histograms: [], histogramUris: [], setters: [] };
  const timers = new Map();
  let timerId = 0;
  const effects = { identityLiveEffects, requiresEditorRasterDraft, resolveEditorCanvasInteractiveTransition,
    resolveEditorCanvasLiveEffectDelta, resolveEditorCanvasLiveEffects, supportsEditorRealtimeGpuProxy };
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
    landscapeEffectProxyStrength, landscapeEffectsFromRenderSignature,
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
  document.previewCoordinator.requestFinalAdjustment = (value) => calls.final.push(value.getSession());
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
    }, Coordinator.adjustmentSignature(layer, value.document.documentVersion), layer);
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
  test('landscape proxy represents only the part not already baked into the exact frame', () => {
    const initial = session();
    initial.document.layers[0].glow = 40;
    initial.document.layers[0].highlightBloom = 25;
    const f = fixture(initial);
    f.preview.adjustmentPreviews = [{
      layerId: 'galaxy-primary', sourceUri: '/sandbox/galaxy.png', uri: '/preview/exact.png',
      signature: JSON.stringify({ glow: 40, highlightBloom: 25, gradientSmoothing: 0 })
    }];
    const increased = structuredClone(initial);
    increased.document.layers[0].glow = 60;
    f.document.previewInteractiveAdjustment(f.bridge, 'glow', 40, 60, true, increased);
    assert.equal(f.preview.canvasInteractiveState.glow, 20);
    assert.equal(f.preview.canvasInteractiveState.highlightBloom, 0,
      'an unrelated committed landscape effect must not be applied a second time');

    const reduced = structuredClone(initial);
    reduced.document.layers[0].glow = 20;
    f.document.previewInteractiveAdjustment(f.bridge, 'glow', 40, 20, false, reduced);
    assert.equal(f.preview.canvasInteractiveState.glow, 0,
      'a positive-only screen proxy waits for the truthful frame instead of adding the old strength');
  });

  test('contrast +50 keeps an immutable draft, updates GPU immediately and schedules a truthful frame', () => {
    const f = fixture();
    f.drag('contrast', 50);
    assert.equal(f.calls.drafts.length, 1,
      'common controls must retain a latest-only truthful draft behind immediate GPU feedback');
    assert.deepEqual(f.calls.setters.at(-1), { field: 'contrast', number: 50 });
    assert.equal(f.committed().document.layers[0].contrast, 0);
    assert.equal(f.committed().dirty, false);
    assert.deepEqual(f.calls.sessions, []);
    assert.deepEqual(f.calls.history, []);
    assert.equal(f.preview.canvasInteractiveState.active, true);
    assert.notDeepEqual(Array.from(f.preview.canvasInteractiveState.colorMatrix), identityLiveEffects().colorMatrix);
    assertNeutralEffects(f.canvas(), 'presentation fallback remains neutral because the observed Image state owns live feedback');
    assert.equal(f.timers.size, 0, 'histogram work must not compete with touch input');
  });

  test('locked layers cannot make a preview draft; advanced controls retain the entitlement gate', () => {
    const locked = session();
    locked.document.layers[0].locked = true;
    const f = fixture(locked);
    f.drag('contrast', 50);
    assert.deepEqual(f.calls.setters, []);
    const gated = fixture();
    gated.adjustmentBridge.gateAdvancedAdjustment = () => false;
    for (const id of ['texture', 'clarity', 'dehaze', 'sharpening', 'noise-reduction', 'vignette']) {
      gated.drag(id, 50);
    }
    assert.deepEqual(gated.calls.setters, []);
    gated.drag('contrast', 50);
    assert.deepEqual(gated.calls.setters.at(-1), { field: 'contrast', number: 50 },
      'basic contrast remains available without scheduling a low-resolution frame');
  });

  test('GPU drag and release retain the previous exact frame until the fast truthful frame and final frame are published', () => {
    const f = fixture(session({ contrast: 10 }));
    f.publish(f.committed(), 'previous');
    f.drag('contrast', 50, 10);
    assert.equal(f.canvas().exactPreviewFrameKey, 'previous');
    assert.equal(f.canvas().showExactPreview, true);
    assert.notDeepEqual(Array.from(f.preview.canvasInteractiveState.colorMatrix), identityLiveEffects().colorMatrix);
    f.setCommitted(session({ contrast: 50 }));
    f.document.settleInteractiveAdjustment(f.bridge);
    f.flushZeroTimers();
    assert.equal(f.calls.fast.length, 1, 'release first requests the visible-resolution truthful frame');
    assert.equal(f.calls.fast[0], f.committed(), 'fast request reads the committed session');
    assert.equal(f.calls.final.length, 0, 'final refinement starts only after the fast frame is accepted');
    assert.equal(f.canvas().exactPreviewFrameKey, 'previous');
    assert.equal(f.preview.canvasInteractiveState.active, true);
    f.publish(f.committed(), 'fast-50');
    assert.equal(f.canvas().exactPreviewFrameKey, 'fast-50');
    assert.equal(f.preview.interactiveAdjustmentActive, false);
    assertNeutralEffects(f.preview.canvasInteractiveState);
  });

  test('complex vignette keeps truthful bounded raster drafts and fast-to-final settlement', () => {
    const f = fixture(session({ vignette: 10 }));
    f.drag('vignette', 50, 10);
    assert.equal(f.calls.drafts.length, 1);
    assert.equal(f.calls.drafts[0].document.layers[0].adjustments.vignette, 50);
    assertNeutralEffects(f.preview.canvasInteractiveState);
    f.publish(f.calls.drafts[0], 'vignette-draft');
    f.setCommitted(session({ vignette: 50 }));
    f.document.settleInteractiveAdjustment(f.bridge);
    f.flushZeroTimers();
    assert.equal(f.calls.fast.length, 1);
    assert.equal(f.calls.final.length, 0);
    assert.equal(f.canvas().exactPreviewFrameKey, 'vignette-draft');
  });

  test('a completed neutral complex draft samples the displayed source and clears settlement', () => {
    const f = fixture(session({ vignette: 50 }));
    f.publish(f.committed(), 'previous-50');
    f.drag('vignette', 0, 50);
    const neutralDraft = f.calls.drafts[0];
    f.publish(neutralDraft, 'neutral', true);
    assert.equal(f.canvas().showExactPreview, false);
    assert.deepEqual(f.calls.histogramUris.at(-1), { uri: '/sandbox/galaxy-display.png', layer: undefined });
    f.setCommitted(session());
    f.document.settleInteractiveAdjustment(f.bridge);
    f.flushZeroTimers();
    assert.equal(f.preview.interactiveAdjustmentActive, false);
    assert.equal(f.preview.interactiveAdjustmentSettling, false);
    assert.equal(f.preview.adjustmentPreviews.length, 0);
  });

  test('successive GPU samples update immediately and truthful drafts retain the latest touch value', () => {
    const f = fixture();
    f.drag('contrast', 20);
    const first = Array.from(f.preview.canvasInteractiveState.colorMatrix);
    f.drag('contrast', 60, 0, false);
    const second = Array.from(f.preview.canvasInteractiveState.colorMatrix);
    assert.notDeepEqual(second, first);
    assert.equal(f.calls.drafts.length, 2);
    assert.equal(f.calls.drafts.at(-1).document.layers[0].contrast, 60,
      'the preview coordinator receives the newest immutable draft and coalesces its native work');
    assert.equal(f.preview.interactiveAdjustmentValue, 60);
  });

  test('a new gesture supersedes a settling GPU edit and prevents its obsolete final callback', () => {
    const f = fixture();
    f.publish(f.committed(), 'base');
    f.drag('contrast', 50);
    f.setCommitted(session({ contrast: 50 }));
    f.document.settleInteractiveAdjustment(f.bridge);
    f.drag('exposure', 1, 0, true);
    assert.equal(f.preview.interactiveAdjustmentSettling, false);
    assert.equal(f.preview.interactiveAdjustmentControlId, 'exposure');
    assert.equal(f.calls.setters.at(-1).field, 'exposure');
    assert.equal(f.canvas().exactPreviewFrameKey, 'base');
    f.flushZeroTimers();
    assert.equal(f.calls.final.length, 0, 'the old settle callback cannot promote the new draft');
    assert.deepEqual(f.calls.cancelled, ['galaxy-primary', 'galaxy-primary']);
  });
});
