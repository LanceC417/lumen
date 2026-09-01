import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import { controlFixture, Editor, Pipeline, Query, modes } from './helpers/adjustment-control-production.mjs';
import { loadRenderProduction as load } from './helpers/render-production-fixture.mjs';
import * as canvas from '../entry/src/main/ets/services/editor/EditorCanvasPresentationMath.ts';
import * as structure from '../entry/src/main/ets/services/editor/LayerStructureMath.ts';

// 实际 Panel → Page → Session → Document → Canvas 投影；只记录像素任务调度和平台副作用。
function fixture() {
  const f = controlFixture(), timers = new Map(), calls = { raster: [], composite: [], final: [], saves: [], continuation: [] };
  let timerId = 0;
  const timing = { setTimeout(callback, delay) { const id = ++timerId; timers.set(id, { callback, delay }); return id; },
    clearTimeout: id => timers.delete(id) };
  const Coordinator = load('services/render/EditorPreviewCoordinator.ets', 'EditorPreviewCoordinator', {
    ...structure, AdjustmentPipelineService: Pipeline, EditorSessionService: Editor,
    GeometryPipelineService: { isNeutral: () => true }
  });
  const History = load('services/editor/EditorHistoryController.ets', 'EditorHistoryController', { EditorSessionService: Editor });
  const Document = load('pages/EditorDocumentPageController.ets', 'EditorDocumentPageController', {
    ...canvas, ...timing, EditorSessionService: Editor, EditorPreviewCoordinator: Coordinator,
    EditorHistoryController: History, MAX_EDITOR_HISTORY_STEPS: 100, AdjustmentPipelineService: Pipeline,
    ContinuationService: { publishActiveSession: value => calls.continuation.push(value) },
    AdjustmentPreviewService: { invalidateLayer() {} }
  });
  const Canvas = load('pages/EditorCanvasPageViewModel.ets', 'EditorCanvasPageViewModel', {
    ...canvas, ...structure, EditorPageQuery: Query, EditorPreviewCoordinator: Coordinator, AdjustmentPipelineService: Pipeline
  });
  const document = new Document(), preview = f.host.previewState;
  Object.assign(preview, { adjustmentPreviews: [], previewUnadjustedColor: false,
    canvasInteractiveState: { active: false, layerId: '', ...canvas.identityLiveEffects() },
    histogramBins: [1], histogramRedBins: [1], histogramGreenBins: [1], histogramBlueBins: [1],
    histogramRedMean: .3, histogramGreenMean: .3, histogramBlueMean: .3,
    histogramShadowClipping: 0, histogramHighlightClipping: 0 });
  const originalUpdate = f.bridge.updateSession;
  const bridge = { chrome: f.chrome, preview, getSession: () => f.session,
    setSession: next => originalUpdate(next, false), getContext: () => undefined, getDeviceType: () => 'pad',
    autoSaveSuppressed: () => false, saveSilently: async () => calls.saves.push(f.session) };
  f.bridge.updateSession = (next, recordHistory) => document.update(bridge, next, recordHistory);
  f.bridge.requestInteractiveDraftPreview = (draft, id, base, value, begin) => {
    f.calls.drafts.push({ session: draft, id, base, value, begin });
    document.previewInteractiveAdjustment(bridge, id, base, value, begin, draft);
  };
  f.host.editorDocumentPageController = document;
  f.host.editorDocumentPageBridge = () => bridge;
  document.previewCoordinator.cancelAdjustment = () => {};
  document.previewCoordinator.cancelCanvas = () => {};
  document.previewCoordinator.requestInteractiveAdjustment = value => calls.raster.push(value.getSession());
  document.previewCoordinator.requestFastThenFinalAdjustment = value => calls.final.push(value.getSession());
  document.previewCoordinator.requestFinalAdjustment = value => calls.final.push(value.getSession());
  document.previewCoordinator.requestCanvas = value => calls.composite.push(value);
  document.requestHistogramForSession = () => {};
  document.resetHistory(bridge, f.session);
  const flush = delay => {
    for (const [id, timer] of [...timers]) if (timer.delay === delay) {
      timers.delete(id); timer.callback();
    }
  };
  return Object.assign(f, { document, documentBridge: bridge, preview, sideEffects: calls, timers, flush,
    presentations: () => Canvas.presentations(f.session, preview) });
}

const cases = [['curve-shadow', 34], ['curve-midpoint', 58], ['curve-highlight', 84],
  ['hsl-hue', 37], ['hsl-saturation', -28], ['hsl-luminance', 19], ['grading-hue', 217],
  ['grading-saturation', 26], ['grading-luminance', -12], ['grading-balance', -31], ['grading-blending', 68],
  ['lut-strength', 63], ['layer-opacity', 71], ['layer-crop', 12]];

describe('独立调整草稿的文档与画布运行契约', () => {
  test('14 个新增草稿控件均不发布活动会话/自动保存，End 的真实配方与最后草稿一致', () => {
    for (const [id, value] of cases) {
      const f = fixture(), original = f.session;
      f.change(id, value / 2, modes.Begin); f.change(id, value, modes.Moving);
      assert.equal(f.session, original, id); assert.equal(f.session.dirty, false, id);
      assert.equal(f.calls.history, 0, id); assert.deepEqual(f.sideEffects.continuation, [], id);
      assert.equal(f.document.autoSaveTimer, -1, `${id} 没有自动保存定时器`);
      const draft = f.calls.drafts.at(-1).session;
      if (f.page.requiresRasterDraft(id)) assert.equal(f.sideEffects.raster.at(-1), draft, `${id} 同一真实像素输入`);
      f.change(id, value, modes.End);
      assert.deepEqual(f.session.document.layers, draft.document.layers, `${id} 不存在另一套提交公式`);
      assert.equal(f.calls.history, 1, id); assert.equal(f.history.length(), 2, id);
      assert.notEqual(f.document.autoSaveTimer, -1, `${id} 仅完成后允许自动保存`);
      f.flush(0);
      if (f.page.requiresRasterDraft(id)) assert.equal(f.sideEffects.final.at(-1), f.session, `${id} 最终渲染用已提交会话`);
    }
  });

  test('透明度与图层裁切的可见图层属性在草稿和 End 完全一致，对比原图不显示草稿', () => {
    for (const [id, value] of [['layer-opacity', 37], ['layer-crop', 13]]) {
      const f = fixture(), original = structuredClone(f.selected());
      f.change(id, value, modes.Begin);
      const displayed = f.presentations().find(item => item.layer.id === f.session.selectedLayerId).layer;
      const draft = Query.layer(f.calls.drafts.at(-1).session, f.session.selectedLayerId);
      for (const key of ['opacity', 'x', 'y', 'width', 'height']) assert.equal(displayed[key], draft[key], `${id}:${key}`);
      assert.notDeepEqual(displayed, original); assert.deepEqual(f.selected(), original);
      f.preview.previewUnadjustedColor = true;
      assert.deepEqual(f.presentations().find(item => item.layer.id === original.id).layer, original);
      f.preview.previewUnadjustedColor = false;
      f.change(id, value, modes.End); f.flush(0);
      assert.deepEqual(f.presentations().find(item => item.layer.id === original.id).layer, displayed);
      assert.equal(f.preview.canvasInteractiveState.draftLayer, undefined);
    }
  });

  test('切层真实 Document.update 立即丢弃所有新增草稿；迟到 End 不会写新层或自动保存', () => {
    for (const [id, value] of cases) {
      const f = fixture(), original = structuredClone(f.session.document);
      f.change(id, value, modes.Begin);
      f.selectLayer(f.session.document.layers[1].id);
      assert.equal(f.preview.interactiveAdjustmentActive, false, id);
      assert.equal(f.document.interactiveDraftSession, undefined, id);
      f.change(id, value, modes.End); f.change(id, value, modes.End);
      assert.deepEqual(f.session.document, original, id);
      assert.equal(f.document.autoSaveTimer, -1, id); assert.equal(f.calls.history, 0, id);
    }
  });

  test('切曲线/HSL/分级/分组清除真实草稿，旧像素帧被撤下且恢复任务仅读取真实会话', () => {
    for (const [id, value, method, target] of [
      ['curve-shadow', 34, 'onSelectCurveChannel', 'red'], ['hsl-hue', 37, 'onSelectHslChannel', 'red'],
      ['grading-saturation', 26, 'onSelectGradingZone', 'highlights'], ['lut-strength', 63, 'onSelectSection', 'detail']
    ]) {
      const f = fixture(), original = f.session;
      f.change(id, value, modes.Begin);
      f.preview.adjustmentPreviews.push({ layerId: f.session.selectedLayerId, sourceUri: f.selected().assetUri, uri: '/draft.png' });
      f.panel[method](target); f.project();
      assert.equal(f.preview.interactiveAdjustmentActive, false);
      assert.equal(f.document.interactiveDraftSession, undefined);
      assert.equal(f.preview.adjustmentPreviews.length, 0);
      assert.equal(f.sideEffects.final.at(-1), original);
      f.change(id, value, modes.End);
      assert.equal(f.session, original); assert.equal(f.document.autoSaveTimer, -1);
      assert.equal(f.calls.history, 0);
    }
  });

  test('布局提交后的过期 End 定时器不能清除随后开始的 HSL 草稿', () => {
    const f = fixture();
    f.change('layer-opacity', 37, modes.Begin); f.change('layer-opacity', 37, modes.End);
    const committed = f.session;
    f.change('hsl-hue', 23, modes.Begin); f.flush(0);
    assert.equal(f.session, committed); assert.equal(f.calls.history, 1);
    assert.equal(f.preview.interactiveAdjustmentControlId, 'hsl-hue');
    assert.equal(f.document.interactiveDraftSession, f.calls.drafts.at(-1).session);
    assert.notEqual(f.document.autoSaveTimer, -1, '已提交透明度允许保存，但当前 HSL 草稿不落会话');
  });

  test('结构草稿拖回起点走取消路径：撤下已发布草稿，即使正式恢复失败也不显示取消效果', () => {
    for (const [id, value] of cases) {
      const f = fixture(); f.selected().clipToBelow = true;
      const original = f.session, base = f.panel.cachedControlValue(id, -987, 0);
      f.change(id, value, modes.Begin);
      f.preview.canvasCompositePreviewUri = '/already-published-draft.png';
      f.change(id, base, modes.End);
      assert.equal(f.session, original, id); assert.equal(f.calls.history, 0, id);
      assert.equal(f.document.autoSaveTimer, -1, id);
      assert.equal(f.preview.interactiveAdjustmentActive, false, id);
      assert.equal(f.document.interactiveDraftSession, undefined, id);
      assert.equal(f.preview.canvasCompositePreviewUri, '', id);
      assert.equal(f.sideEffects.composite.at(-1), original, `${id} 恢复任务只有正式配方`);
    }
  });

  test('结构图层的透明度/裁切与色彩草稿送入真实整画布路径，提交或取消后只请求正式会话', () => {
    for (const [id, value] of [['layer-opacity', 37], ['layer-crop', 13], ['curve-shadow', 34], ['hsl-hue', 37]]) {
      const f = fixture(); f.selected().clipToBelow = true;
      f.change(id, value, modes.Begin);
      assert.equal(f.sideEffects.composite.at(-1), f.calls.drafts.at(-1).session, id);
      f.change(id, value, modes.End); f.flush(0);
      assert.equal(f.sideEffects.composite.at(-1), f.session, id);
      f.change(id, value + 1, modes.Begin);
      f.preview.canvasCompositePreviewUri = '/already-published-draft.png';
      f.document.cancelInteractiveAdjustment(f.documentBridge);
      assert.equal(f.sideEffects.composite.at(-1), f.session, id);
      assert.equal(f.document.interactiveDraftSession, undefined, id);
      assert.equal(f.preview.canvasCompositePreviewUri, '', `${id} 恢复未完成/失败时不能展示已取消的草稿`);
    }
  });

  test('拒绝权益时，新增曲线/HSL/分级草稿没有预览、自动保存或配方变化', () => {
    for (const [id, value] of cases.filter(([id]) => /^(curve-|hsl-|grading-)/.test(id))) {
      const f = fixture(), original = f.session; f.allowAdvanced(false);
      f.change(id, value, modes.Begin); f.change(id, value, modes.End);
      assert.equal(f.session, original); assert.equal(f.history.length(), 1);
      assert.deepEqual(f.sideEffects.raster, []); assert.equal(f.document.autoSaveTimer, -1);
    }
  });
});
