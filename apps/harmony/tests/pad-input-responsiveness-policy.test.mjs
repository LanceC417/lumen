import assert from 'node:assert/strict';
import { readFileSync, statSync } from 'node:fs';
import test, { describe } from 'node:test';

describe('pad input responsiveness policy', () => {
test('pad input responsiveness policy 模块行为保持稳定', async () => {
  function source(relativePath) {
    return readFileSync(new URL(relativePath, import.meta.url), 'utf8');
  }

  function methodBody(code, startMarker, endMarker) {
    const start = code.indexOf(startMarker);
    const end = code.indexOf(endMarker, start + startMarker.length);
    assert.notEqual(start, -1, `missing method marker: ${startMarker}`);
    assert.notEqual(end, -1, `missing method end marker: ${endMarker}`);
    return code.substring(start, end);
  }

  function pngSize(relativePath) {
    const url = new URL(relativePath, import.meta.url);
    const bytes = readFileSync(url);
    assert.equal(bytes.toString('ascii', 1, 4), 'PNG');
    return {
      width: bytes.readUInt32BE(16),
      height: bytes.readUInt32BE(20),
      bytes: statSync(url).size
    };
  }

  const page = source('../entry/src/main/ets/pages/Index.ets');
  const homePageController = source('../entry/src/main/ets/pages/HomePageController.ets');
  const adjustmentPanel = source('../entry/src/main/ets/components/LumenEditorAdjustmentPanel.ets');
  const bottomDock = source('../entry/src/main/ets/components/LumenEditorBottomDock.ets');
  const canvasLayer = source('../entry/src/main/ets/components/LumenEditorCanvasLayer.ets');
  const projectPageController = source('../entry/src/main/ets/pages/ProjectPageController.ets');
  const importPageController = source('../entry/src/main/ets/pages/ImportPageController.ets');
  const documentController = source('../entry/src/main/ets/pages/EditorDocumentPageController.ets');
  const startup = methodBody(page, 'private onFirstAppear(): void', 'private openOnboardingGuide(): void');
  assert.match(startup, /this\.projectPageController\.refresh\(this\.projectPageBridge\(\), true\);/,
    'cold start must publish the lightweight project library before a project is opened');
  assert.match(projectPageController, /bridge\.state\.projectSummaries\.length} 个本地项目/,
    'a non-empty home library must not claim that no file has been imported');
  assert.doesNotMatch(startup, /this\.restoreSessionFromLocal\(\);/,
    'cold start must not restore history or launch pixel previews while the home page is appearing');
  assert.match(startup,
    /void this\.projectPageController\.repairMissingRawCovers\(this\.projectPageBridge\(\)\);/,
    'the visible home page must asynchronously migrate legacy RAW projects that have no cover proxy');

  const previewCoordinator = source(
    '../entry/src/main/ets/services/render/EditorPreviewCoordinator.ets'
  );
  const previewRequest = methodBody(
    previewCoordinator,
    'requestFinalAdjustment',
    'requestInteractiveAdjustment'
  );
  assert.match(previewRequest, /!EditorPreviewCoordinator\.needsRasterPreview\(selectedLayer\)/,
    'neutral layers must not start a redundant raster preview');
  assert.match(previewRequest, /pendingFinal = true/,
    'a commit arriving during an active render must collapse into one latest final request');
  assert.doesNotMatch(previewRequest, /AdjustmentPreviewService\.cancel\(runningToken\)/,
    'slider commits must not create a cancel-and-restart TaskPool backlog');
  assert.match(previewRequest, /bridge\.getDeviceType\(\) === 'pad' \? Math\.max\(80, delay\)/,
    'Pad final frames must start promptly after input settles');

  const previewRenderer = methodBody(
    previewCoordinator,
    'private async renderAdjustment',
    'private static selectedLayer'
  );
  assert.match(previewRenderer, /bridge\.getDeviceType\(\) === 'pad' \? 2048 : 2560/,
    'committed Pad previews must not replace the canvas with a visibly upscaled 540px frame');

  const geometryPreviewRequest = methodBody(
    previewCoordinator,
    'requestInteractiveAdjustment',
    'cancelAdjustment'
  );
  assert.match(geometryPreviewRequest, /renderAdjustment\(bridge, 720\)/,
    'geometry dragging must use a bounded interactive frame');
  assert.match(geometryPreviewRequest, /}, 140\);/,
    'geometry work must be coalesced instead of starting for every slider sample');
  assert.match(geometryPreviewRequest, /pendingInteractive = true/,
    'geometry input arriving during an active preview must retain only the latest frame');
  assert.match(geometryPreviewRequest, /AdjustmentPreviewService\.cancel\(runningToken\)/,
    'a geometry gesture must preempt an obsolete 2048px final task instead of waiting behind it');
  assert.match(geometryPreviewRequest, /adjustmentLongestEdges/,
    'preemption must distinguish a final task from an already bounded interactive task');

  const compositeRequest = methodBody(
    previewCoordinator,
    'requestCanvas',
    'requestFinalAdjustment'
  );
  assert.match(compositeRequest, /!EditorPreviewCoordinator\.hasStructuredLayers\(session\)/,
    'undo and restore must not render an unused full-canvas preview for ordinary image layers');
  assert.match(compositeRequest, /bridge\.getDeviceType\(\) === 'pad' \? Math\.max\(520, delay\)/,
    'Pad structured-layer commits must be coalesced before composite work starts');

  const compositeRenderer = methodBody(
    previewCoordinator,
    'private async renderCanvas',
    'private async renderAdjustment'
  );
  assert.match(compositeRenderer, /bridge\.getDeviceType\(\) === 'pad' \? 540 : 900/,
    'Pad composite previews must use the reduced interactive resolution');

  const adjustmentPreviewService = source(
    '../entry/src/main/ets/services/render/AdjustmentPreviewService.ets'
  );
  assert.match(adjustmentPreviewService, /@Concurrent\s+async function adjustmentPreviewWorker/,
    'per-pixel adjustment work must run in a concurrent worker');
  assert.match(adjustmentPreviewService, /task\.setTransferList\(\[transferable\]\)/,
    'preview pixels must be transferred instead of copied into the worker queue');
  assert.match(adjustmentPreviewService, /taskpool\.execute\(task, taskpool\.Priority\.HIGH\)/,
    'the adjustment worker must be submitted through TaskPool');
  assert.match(adjustmentPreviewService, /GeometryPipelineService\.transformRgba\(/,
    'geometry resampling must run inside the concurrent preview worker');
  assert.match(adjustmentPreviewService, /},\s*false\s*\);/,
    'the worker must not post per-eight-row timer yields back into its event loop');
  const previewRenderBody = methodBody(
    adjustmentPreviewService,
    'static async render(',
    '// 使图层当前任务失效'
  );
  assert.doesNotMatch(previewRenderBody, /GeometryPipelineService\.transformRgba\(/,
    'the UI-side render coordinator must not run geometry resampling synchronously');
  assert.match(adjustmentPreviewService, /taskpool\.cancel\(token\.activeTask\)/,
    'superseded preview work must be cancellable while it is running');
  assert.match(adjustmentPreviewService, /decodedPreviewCache/,
    'repeated adjustments must reuse the already oriented and resized base frame');
  assert.match(adjustmentPreviewService, /decodeCachedOrientedRgba/,
    'every committed adjustment must go through the bounded base-frame cache');

  assert.match(canvasLayer, /Image\(this\.basePreviewUri\)/,
    'the base image must stay mounted while a precise PNG preview changes');
  assert.match(canvasLayer, /Image\(this\.exactPreviewUri\)/,
    'the precise adjustment PNG must stay mounted as a separate overlay');
  assert.match(canvasLayer, /\.brightness\(this\.liveBrightness\)/,
    'continuous tone input must have an immediate GPU-backed brightness response');
  assert.match(canvasLayer, /\.contrast\(this\.liveContrast\)/,
    'continuous detail and contrast input must have an immediate GPU-backed response');
  assert.match(canvasLayer, /\.saturate\(this\.liveSaturation\)/,
    'saturation and vibrance must respond while the slider is moving');
  assert.match(canvasLayer, /\.colorFilter\(this\.liveFilter\(\)\)/,
    'temperature and tint must respond while the slider is moving');
  assert.match(canvasLayer, /\.syncLoad\(true\)/,
    'the retained base and exact image nodes must avoid asynchronous blank replacement frames');
  assert.doesNotMatch(canvasLayer, /border\(\{ width: this\.isEditorLayerSelected/,
    'canvas images must not draw a mismatched 900x600 blue selection rectangle');

  const precisionSlider = methodBody(adjustmentPanel, 'private precisionSlider(', 'private toneControls()');
  assert.match(precisionSlider, /else if \(interactiveRasterPreview\)/,
    'only controls without a GPU approximation may opt into coalesced raster work while moving');
  assert.match(precisionSlider, /this\.onInteractivePreview\(\)/,
    'interactive raster controls must forward their latest-only preview request to the page coordinator');
  assert.match(precisionSlider, /SliderChangeMode\.End \|\| mode === SliderChangeMode\.Click/,
    'an exact frame must be committed when a slider gesture ends');
  for (const label of ['暗部', '中间调', '亮部', 'LUT 强度', '色相', '色段饱和度',
    '色段明度', '分级色相', '分级饱和度', '分级明度', '区域平衡', '区域混合', '暗角']) {
    const escaped = label.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    assert.match(adjustmentPanel, new RegExp(`precisionSlider\\('${escaped}'[\\s\\S]{0,420}true, true\\)`),
      `${label} must provide a bounded drag preview instead of waiting for release`);
  }

  assert.equal((page.match(/PinchGesture\(/g) ?? []).length, 0,
    'the page coordinator must not own raw pinch gesture nodes after canvas extraction');
  assert.equal((canvasLayer.match(/PinchGesture\(/g) ?? []).length, 1,
    'only the extracted canvas surface may own the two-finger pinch gesture');
  assert.doesNotMatch(page, /startLayerPinch|updateLayerPinch|finishLayerPinch/,
    'layer and canvas pinch handlers must not mutate different state during one gesture');

  const sessionUpdate = methodBody(
    documentController,
    'update(bridge: EditorDocumentPageBridge, nextSession: EditorSession',
    'private scheduleAutoSave'
  );
  const viewportReturn = sessionUpdate.indexOf('if (viewportOnly)');
  const continuationPublish = sessionUpdate.indexOf('ContinuationService.publishActiveSession');
  assert.ok(viewportReturn >= 0 && continuationPublish > viewportReturn,
    'viewport-only input must return before serializing the project into continuation storage');

  const adjustmentPipeline = source('../entry/src/main/ets/services/render/AdjustmentPipelineService.ets');
  const rasterPolicy = methodBody(
    adjustmentPipeline,
    'static requiresRasterPreview(layer: EditorLayer): boolean',
    'private static isBaseAdjustmentsNeutral'
  );
  assert.match(rasterPolicy, /!AdjustmentPipelineService\.isBaseAdjustmentsNeutral\(layer\)/,
    'exposure, white balance, vibrance, tonal and detail adjustments must share one pixel pipeline');

  const backHandler = methodBody(page, 'onBackPress(): boolean', 'build()');
  assert.match(backHandler, /this\.currentView === 'editor'/,
    'system back must be intercepted inside the editor');
  assert.match(backHandler, /editorProjectLifecycleController\.openHome/,
    'system back must navigate to the project home instead of the desktop');

  const importHandler = methodBody(importPageController, 'async publishResult(', '\n  }\n}');
  assert.doesNotMatch(importHandler, /openRawDevelopmentDialog\(asset\)/,
    'RAW import must not open a blocking development dialog');
  assert.match(importHandler, /await bridge\.prepareRawAsset\(asset\)/,
    'RAW import must finish a neutral, oriented display proxy before entering the editor');
  assert.doesNotMatch(page, /private async handleImportResult\(/,
    'the page shell must not regain the unified import workflow');
  assert.doesNotMatch(importHandler, /currentView = 'editor'.*prepareRawAsset/s,
    'RAW import must not enter the editor and then replace an empty frame asynchronously');

  const importService = source('../entry/src/main/ets/services/import/ImportService.ets');
  assert.match(importService, /createOrientedDisplayProxy/,
    'portrait imports must create an EXIF-normalized display proxy');
  assert.match(importService, /applyImageOrientation\(pixelMap, descriptor\.orientation\)/,
    'the display proxy must apply all EXIF orientation transforms to pixels');
  assert.doesNotMatch(importService, /descriptor\.orientation === 1 \|\|/,
    'all normal images must use a stable Pad display proxy instead of decoding the original on first paint');

  const projectRepository = source('../entry/src/main/ets/services/project/ProjectRepositoryService.ets');
  const coverResolver = methodBody(
    projectRepository,
    'private static resolveCoverAssetUri',
    '\n  }\n\n'
  );
  assert.match(coverResolver, /displayAssetUri/,
    'home project covers must prefer persisted display proxies');
  assert.match(coverResolver, /importedAsset\.displayUri/,
    'projects without a visible layer proxy must still recover the imported display cover');

  const rawCoverRepairService = source(
    '../entry/src/main/ets/services/project/RawProjectCoverRepairService.ets'
  );
  assert.match(rawCoverRepairService, /summaries\[index\]\.isRaw && summaries\[index\]\.coverAssetUri\.trim\(\) === ''/,
    'legacy cover migration must be limited to RAW projects that are actually missing a cover');
  assert.match(rawCoverRepairService, /maximumLongEdge: 2048/,
    'a migrated RAW proxy must remain sharp enough for the editor, not only the home thumbnail');
  assert.match(rawCoverRepairService, /ProjectRepositoryService\.saveProject/,
    'generated legacy covers must be persisted instead of disappearing on the next launch');
  assert.match(projectPageController,
    /RawProjectCoverRepairService\.repair\(context, bridge\.state\.projectSummaries\)/,
    'the project page controller must delegate legacy RAW cover repair instead of embedding decoder logic');
  assert.doesNotMatch(page, /RawProjectCoverRepairService\.repair\(/,
    'the page shell must not own RAW cover migration');
  assert.match(homePageController, /project\.projectId}:\$\{project\.updatedAt}:\$\{project\.coverAssetUri}/,
    'an asynchronously repaired cover must replace the already mounted placeholder card');

  assert.match(bottomDock, /\.zIndex\(30\)/,
    'the Pad Dock must remain above the full-canvas gesture surface');

  const moduleProfile = source('../entry/src/main/module.json5');
  assert.match(moduleProfile, /"deviceTypes"\s*:\s*\["tablet",\s*"2in1"\]/,
    'the native package must explicitly target both V1 device classes');

  const appProfile = source('../AppScope/app.json5');
  assert.match(appProfile, /"versionCode"\s*:\s*5/,
    'the tablet-only manifest and launcher icon must ship under a new install version');
  assert.match(appProfile, /"versionName"\s*:\s*"0\.1\.4"/,
    'the live-preview repair build must be distinguishable from the rejected 0.1.3 package');

  for (const iconPath of [
    '../AppScope/resources/base/media/app_icon.png',
    '../entry/src/main/resources/base/media/app_icon.png'
  ]) {
    const icon = pngSize(iconPath);
    assert.deepEqual({ width: icon.width, height: icon.height }, { width: 1024, height: 1024 });
    assert.ok(icon.bytes < 2 * 1024 * 1024,
      'launcher icons must not decode a 4096px source during Pad startup');
  }
});
});
