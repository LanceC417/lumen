import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { loadRenderProduction as production } from './render-production-fixture.mjs';
import * as curves from '../../entry/src/main/ets/services/render/PhotographicCurveMath.ts';
import * as color from '../../entry/src/main/ets/services/render/AdjustmentColorMath.ts';
import * as landscape from '../../entry/src/main/ets/services/render/LandscapeEffectMath.ts';
import * as geometry from '../../entry/src/main/ets/services/render/GeometryMath.ts';
import * as layout from '../../entry/src/main/ets/services/editor/LayerLayoutMath.ts';
import * as structure from '../../entry/src/main/ets/services/editor/LayerStructureMath.ts';
import * as clipping from '../../entry/src/main/ets/services/editor/LayerClippingMath.ts';
import * as canvas from '../../entry/src/main/ets/services/editor/EditorCanvasPresentationMath.ts';

const read = path => readFileSync(new URL(`../../entry/src/main/ets/${path}`, import.meta.url), 'utf8');
export const panelSource = read('components/LumenEditorAdjustmentPanel.ets');
const indexSource = read('pages/Index.ets');
const CubeLut = production('services/render/CubeLutRenderService.ets', 'CubeLutRenderService');
export const Pipeline = production('services/render/AdjustmentPipelineService.ets', 'AdjustmentPipelineService', {
  ...curves, ...color, ...landscape, CubeLutRenderService: CubeLut
});
const LutRepository = production('services/editor/CubeLutRepositoryService.ets', 'CubeLutRepositoryService');
export const Editor = production('services/editor/EditorSessionService.ets', 'EditorSessionService', {
  ...layout, ...structure, AdjustmentPipelineService: Pipeline, CubeLutRepositoryService: LutRepository
});
const Geometry = production('services/render/GeometryPipelineService.ets', 'GeometryPipelineService', geometry);
export const Query = production('pages/EditorPageQuery.ets', 'EditorPageQuery', {
  ...structure, ...clipping, EditorSessionService: Editor, GeometryPipelineService: Geometry
});
const History = production('services/editor/EditorHistoryController.ets', 'EditorHistoryController', { EditorSessionService: Editor });
const Adjustment = production('services/editor/EditorAdjustmentController.ets', 'EditorAdjustmentController', {
  ...curves, EditorSessionService: Editor
});
const Library = production('pages/EditorLibraryPageController.ets', 'EditorLibraryPageController', {
  EditorPageQuery: Query, EditorSessionService: Editor
});
const Layers = production('pages/EditorLayerPageController.ets', 'EditorLayerPageController', {
  ...structure, EditorPageQuery: Query, EditorSessionService: Editor
});
const LayerView = production('pages/EditorLayerPageViewModel.ets', 'EditorLayerPageViewModel', {
  ...structure, ...canvas
});

const methods = ['beginExactEdit', 'displayedSliderValue', 'cachedControlValue', 'externalControlValue', 'supportsDeferredLive',
  'acceptControlCommit', 'handleSliderChange', 'commitExactEdit', 'resetControl', 'publishLiveValue', 'rememberControlValue'];
const methodSource = methods.map(name => {
  const start = panelSource.indexOf(`  private ${name}(`);
  assert.ok(start >= 0, name);
  const next = [panelSource.indexOf('\n  private ', start + 1), panelSource.indexOf('\n  @Builder', start + 1)]
    .filter(offset => offset >= 0);
  return panelSource.slice(start, Math.min(...next));
}).join('\n');
const declarations = panelSource.slice(panelSource.indexOf('export struct LumenEditorAdjustmentPanel {'),
  panelSource.indexOf('  onSelectSection:')).split('\n').filter(line => /^  @(Prop|State) /.test(line))
  .map(line => line.replace(/@(Prop|State) /, '')).join('\n');
const defaults = panelSource.slice(panelSource.indexOf('const EMPTY_VALUES:'), panelSource.indexOf('\n@Component'));
export const modes = { Begin: 0, Moving: 1, End: 2, Click: 3 };
const Panel = new Function('SliderChangeMode', `${stripTypeScriptTypes(`${defaults}\nclass Panel {${declarations}\n${methodSource}}`)}
  return Panel;`)(modes);

const panelStart = indexSource.indexOf('    LumenEditorAdjustmentPanel({') + '    LumenEditorAdjustmentPanel({'.length;
const callbacksStart = indexSource.indexOf('      onSelectSection:', panelStart);
const callbacksEnd = indexSource.indexOf('      onPreviewUnadjusted:', callbacksStart);
assert.ok(panelStart > 0 && callbacksEnd > callbacksStart);
const bindings = new Function('EditorSessionService', 'EditorPageQuery', 'editorBlendModeLabel',
  `return ${stripTypeScriptTypes(`({${indexSource.slice(panelStart, callbacksStart)}});`)}`);
const callbacks = new Function(`return ${stripTypeScriptTypes(`({${indexSource.slice(callbacksStart, callbacksEnd)}});`)}`);
const selectionSource = ['selectEditorLayer', 'editorLayerPageBridge', 'syncSelectedLayerDraft',
  'editorLayerDisplayItems', 'updateEditorSession', 'selectEditorPanel'].map(name => {
  const start = indexSource.indexOf(`  private ${name}(`);
  const end = indexSource.indexOf('\n  }', start);
  assert.ok(start >= 0 && end > start, name);
  return indexSource.slice(start, end + '\n  }'.length);
}).join('\n');
const IndexSelection = new Function('EditorPageQuery', 'EditorLayerPageViewModel', 'EditorSessionService',
  `${stripTypeScriptTypes(`class IndexSelection {${selectionSource}}`)}; return IndexSelection;`)(Query, LayerView, Editor);

/** 实际 Index 绑定、Panel 方法、Query、Page、Session、规范化管线及 History；仅预览任务调度为记录器。 */
export function controlFixture() {
  const asset = { source: '文件', uri: '/fixture/first.jpg', fileName: 'first.jpg', extension: 'jpg',
    isRawCandidate: false, sizeText: '1 KB', sizeBytes: 1024, modifiedTimeText: '', isOriginalPhoto: true,
    pixelWidth: 640, pixelHeight: 480 };
  let current = Editor.createSessionFromAsset(asset);
  current = Editor.appendAssetAsLayer(current, { ...asset, uri: '/fixture/second.jpg', fileName: 'second.jpg' });
  current.selectedLayerId = current.document.layers[0].id;
  current.selectedLayerIds = [current.selectedLayerId];
  current.document.projectId = 'control-fixture';
  for (const layer of current.document.layers) layer.adjustments = Pipeline.defaultAdjustments();
  current = Editor.setLayerLut(current, current.selectedLayerId, { lutId: 'fixture-lut', lutUri: '/fixture/lut.json',
    name: 'Fixture', size: 2, inputColorSpace: 'sRGB', fingerprint: 'fnv1a32-fixture', strength: 1 });
  current.dirty = false;
  const history = new History(100); history.reset(current);
  const calls = { updates: [], drafts: [], final: [], live: [], interactive: 0, finished: 0, cancelled: 0, history: 0, timers: [] };
  const chrome = { editorCurveChannel: 'master', editorHslChannel: 'blue', editorColorGradingZone: 'midtones',
    editorAdjustSection: 'tone', editorAdjustmentUiNonce: 0, editorAdjustmentNeutralResetRevision: -1,
    editorDockGroup: 'adjust', editorStatusMessage: '', editorCropLeftPercent: 0, editorCropTopPercent: 0,
    editorCropRightPercent: 0, editorCropBottomPercent: 0, editorCropRotationDegrees: 0 };
  const preview = { interactiveAdjustmentActive: false };
  let advancedAllowed = true;
  const Page = production('pages/EditorAdjustmentPageController.ets', 'EditorAdjustmentPageController', {
    ...canvas, ...curves, EditorSessionService: Editor, EditorPageQuery: Query, EditorAdjustmentController: Adjustment,
    setTimeout: callback => { calls.timers.push(callback); }
  });
  const page = new Page(), library = new Library();
  const bridge = { chrome, getSession: () => current,
    updateSession(next, recordHistory) { calls.updates.push(recordHistory); current = next; },
    pushHistory() { calls.history++; history.push(current); },
    gateAdvancedAdjustment: () => advancedAllowed,
    setLutStrength: value => library.setLutStrength({ ...bridge, state: chrome }, value),
    requestFinalPreview: delay => calls.final.push(delay), requestInteractivePreview() { calls.interactive++; },
    requestInteractiveGeometryPreview() {}, selectedNeedsRasterPreview: () => true,
    requestInteractiveDraftPreview(session, id, base, value, begin) {
      calls.drafts.push({ session, id, base, value, begin }); preview.interactiveAdjustmentActive = true;
    }
  };
  const host = { chromeState: chrome, previewState: preview, isDarkMode: true, projectState: {},
    get editorSession() { return current; }, editorAdjustmentPageController: page,
    editorLayerPageController: new Layers(),
    editorCanvasInteractionController: { shiftPressed: () => false, commandPressed: () => false },
    // 文档发布/像素调度仍为记录边界；切层命令、图层次序和草稿同步执行实际生产源码。
    removeAdjustmentPreview() {},
    editorAdjustmentPageBridge: () => bridge, editorDocumentPageBridge: () => bridge,
    editorAdjustmentPanelValues: () => page.values(bridge, Query.layer(current, current.selectedLayerId)?.lut),
    editorDocumentPageController: {
      update(_bridge, next, recordHistory) { bridge.updateSession(next, recordHistory); },
      previewInteractiveAdjustment(_bridge, id, base, value, begin) { calls.live.push({ id, base, value, begin }); preview.interactiveAdjustmentActive = true; },
      settleInteractiveAdjustment() { calls.finished++; preview.interactiveAdjustmentActive = false; },
      cancelInteractiveAdjustment() { calls.cancelled++; preview.interactiveAdjustmentActive = false; }
    }
  };
  Object.setPrototypeOf(host, IndexSelection.prototype);
  const panel = Object.assign(new Panel(), callbacks.call(host));
  const project = () => Object.assign(panel, bindings.call(host, Editor, Query, value => value));
  project();
  return { page, panel, bridge, chrome, history, calls, project, host,
    get session() { return current; }, set session(value) { current = value; },
    allowAdvanced(value) { advancedAllowed = value; },
    selected() { return Query.layer(current, current.selectedLayerId); },
    change(id, value, mode = modes.Click, fallback = -987, resetValue = 0) {
      const base = panel.cachedControlValue(id, fallback, resetValue);
      panel.handleSliderChange(id, value, base, mode, true, true);
    },
    armTouch(id) { panel.touchArmedControlId = id; },
    releaseTouch(id) { if (panel.touchArmedControlId === id) panel.touchArmedControlId = ''; },
    undo() { const restored = history.undo(); assert.ok(restored); current = restored.session;
      chrome.editorAdjustmentUiNonce++; project(); },
    selectLayer(id) { host.selectEditorLayer(id); project(); },
    duplicateLayer(id) { host.editorLayerPageController.duplicate(host.editorLayerPageBridge(), id); project(); },
    createAdjustmentLayer() { host.editorLayerPageController.createAdjustmentLayer(host.editorLayerPageBridge()); project(); },
    deleteLayer(id) { host.editorLayerPageController.delete(host.editorLayerPageBridge(), id); project(); }
  };
}
