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
  const canvasViewModel = source('../entry/src/main/ets/pages/EditorCanvasPageViewModel.ets');
  const canvasInteraction = source('../entry/src/main/ets/pages/EditorCanvasInteractionController.ets');
  const projectPageController = source('../entry/src/main/ets/pages/ProjectPageController.ets');
  const importPageController = source('../entry/src/main/ets/pages/ImportPageController.ets');
  const documentController = source('../entry/src/main/ets/pages/EditorDocumentPageController.ets');
  const adjustmentController = source('../entry/src/main/ets/pages/EditorAdjustmentPageController.ets');
  const adjustmentPipeline = source('../entry/src/main/ets/services/render/AdjustmentPipelineService.ets');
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
  const renderPolicy = source(
    '../entry/src/main/ets/services/render/AdjustmentRenderPolicy.ts'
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
  assert.match(previewRequest, /resolveAdjustmentRenderProfile\(bridge\.getDeviceType\(\), 'settled'\)/,
    'settled preview timing must come from the shared render policy');
  assert.match(renderPolicy, /device === 'pad' \? 1440 : 2560/,
    'Pad final frames must match the visible canvas while keeping TaskPool latency bounded');

  const previewRenderer = methodBody(
    previewCoordinator,
    'private async renderAdjustment',
    'private static selectedLayer'
  );
  assert.match(previewRenderer, /resolveAdjustmentRenderProfile\([\s\S]*?'interactive' : 'settled'/,
    'interactive and settled renders must use one explicit policy surface');

  const geometryPreviewRequest = methodBody(
    previewCoordinator,
    'requestInteractiveAdjustment',
    'cancelAdjustment'
  );
  assert.match(geometryPreviewRequest, /renderAdjustment\(bridge, profile\.longestEdge\)/,
    'dragging must use a bounded but visibly sharp interactive frame');
  assert.match(geometryPreviewRequest, /}, profile\.debounceMs\);/,
    'geometry work must be coalesced instead of starting for every slider sample');
  assert.match(renderPolicy, /device === 'pad' \? 480 : 720/,
    'the real optical draft must stay within the Pad interactive latency budget');
  assert.match(geometryPreviewRequest, /pendingInteractive = true/,
    'geometry input arriving during an active preview must retain only the latest frame');
  assert.match(geometryPreviewRequest, /AdjustmentPreviewService\.cancel\(runningToken\)/,
    'a geometry gesture must preempt an obsolete 2048px final task instead of waiting behind it');
  assert.match(geometryPreviewRequest, /adjustmentLongestEdges/,
    'preemption must distinguish a final task from an already bounded interactive task');
  assert.doesNotMatch(documentController, /resolveEditorCanvasOpticalProxy|opticalScaleX/,
    'lens distortion must never be represented by an affine scale/translation proxy');
  assert.match(adjustmentController, /id\.indexOf\('geometry-'\) === 0/,
    'optical controls must publish real bounded raster drafts while dragging');
  assert.match(documentController,
    /needsFastRasterFrame[\s\S]{0,900}requestFastThenFinalAdjustment/,
    'releasing an optical slider must publish one fast committed frame before settled refinement');
  assert.match(previewCoordinator, /requestFastThenFinalAdjustment/,
    'group reset must publish a fast truthful frame before the settled frame when other edits remain');
  const cancelAdjustment = methodBody(previewCoordinator, 'cancelAdjustment', 'private async renderCanvas');
  assert.match(cancelAdjustment, /clearTimeout\(this\.adjustmentTimer\)/,
    'starting a new live gesture must cancel a not-yet-started final frame');
  assert.match(cancelAdjustment, /AdjustmentPreviewService\.cancel\(token\)/,
    'starting a new live gesture must cancel an obsolete running worker');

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
  assert.match(adjustmentPreviewService,
    /applyAfterGlobalStage\([\s\S]{0,160}checkpoint, false/,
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
  assert.match(previewRenderer,
    /if \(token\.cancelled \|\| this\.adjustmentTokens\.get\(layerId\) !== token\) \{[\s\S]{0,160}releaseResult\(result\)/,
    'actively cancelled or replaced preview work must release its native frame without publishing an error');
  assert.match(adjustmentPreviewService,
    /normalizedMessage\.indexOf\('task has been canceled'\)[\s\S]*?new AdjustmentPreviewError\('CANCELLED'/,
    'TaskPool platform cancellation messages must normalize to expected cancellation');
  assert.match(adjustmentPreviewService, /decodedPreviewCache/,
    'repeated adjustments must reuse the already oriented and resized base frame');
  assert.match(adjustmentPreviewService, /decodeCachedOrientedRgba/,
    'every committed adjustment must go through the bounded base-frame cache');
  assert.match(adjustmentPreviewService, /globalStageCache/,
    'detail-only changes must reuse the unchanged geometry and global-tone stage');
  assert.match(adjustmentPreviewService, /createPreviewPixelMap\(/,
    'the completed exact frame must be published as an already-decoded in-memory PixelMap');
  assert.doesNotMatch(previewRenderBody, /packToFile|writePng|renameSync|moveFileSync/,
    'the exact preview path must not encode, rename or reload a temporary PNG');
  assert.match(adjustmentPreviewService, /createLuminanceHistogram\(pixels, histogramBinCount\)/,
    'the exact RGB histogram must be calculated from the same completed worker frame');
  assert.match(adjustmentPipeline, /NativeAdjustmentRenderService\.applyBasic\(/,
    'the public basic controls must use the compiled pixel kernel instead of a multi-second JS loop');

  assert.match(canvasLayer, /Image\(this\.basePreviewUri\)/,
    'the base image must stay mounted while an in-memory precise frame changes');
  assert.match(canvasLayer, /Image\(this\.exactPreviewSource\(\)\)/,
    'the precise adjustment PixelMap must stay mounted as a separate overlay');
  assert.match(canvasLayer, /ForEach\(this\.state\.presentations/,
    'canvas layers must use a stable keyed collection that can replace a newly published exact source');
  assert.doesNotMatch(canvasLayer, /Repeat<LumenEditorCanvasPresentation>/,
    'async exact-image publication must not retain a stale decoded Repeat node on device');
  assert.match(canvasLayer, /@ObjectLink interactiveState: EditorCanvasInteractiveState/,
    'the retained image node must observe high-frequency GPU scalars without relying on a keyed rebuild');
  assert.match(canvasLayer, /item\.exactPreviewFrameKey/,
    'a newly published precise source must refresh the image node once after input settles');
  assert.doesNotMatch(canvasLayer,
    /\.key\([\s\S]{0,420}liveBrightness|\.key\([\s\S]{0,420}liveColorMatrix/,
    'GPU parameters must update child props instead of unmounting the image node every frame');
  assert.match(canvasLayer, /\.brightness\(this\.displayedBrightness\(\)\)/,
    'continuous tone input must have an immediate GPU-backed brightness response');
  assert.match(canvasLayer, /\.contrast\(this\.displayedContrast\(\)\)/,
    'continuous detail and contrast input must have an immediate GPU-backed response');
  assert.match(canvasLayer, /\.saturate\(this\.displayedSaturation\(\)\)/,
    'saturation and vibrance must respond while the slider is moving');
  assert.match(canvasLayer, /\.colorFilter\(this\.liveFilter\(\)\)/,
    'temperature and tint must respond while the slider is moving');
  assert.match(canvasLayer, /Image\(this\.basePreviewUri\)[\s\S]{0,260}\.syncLoad\(true\)/,
    'the immutable display proxy may be synchronously prepared once when the project opens');
  assert.match(canvasLayer, /Image\(this\.exactPreviewSource\(\)\)[\s\S]{0,260}\.syncLoad\(false\)/,
    'the already-decoded exact PixelMap must replace live feedback without synchronous file I/O');
  assert.doesNotMatch(canvasLayer, /\.animation\(\{ duration: 100/,
    'an exact-frame swap must not introduce an opacity flash');
  assert.doesNotMatch(canvasLayer, /border\(\{ width: this\.isEditorLayerSelected/,
    'canvas images must not draw a mismatched 900x600 blue selection rectangle');

  const precisionSlider = methodBody(adjustmentPanel, 'private precisionSlider(', 'private toneControls()');
  const sliderChange = methodBody(adjustmentPanel, 'private handleSliderChange(', 'private commitExactEdit(');
  assert.match(precisionSlider, /interactiveRasterPreview: boolean = false/,
    'basic tone and color sliders must not enqueue an intermediate raster frame while moving');
  assert.match(sliderChange, /else if \(!completed && interactiveRasterPreview && rasterPreviewOnCommit\)/,
    'pixel-changing controls must opt into coalesced raster work while moving');
  assert.match(sliderChange, /this\.onInteractivePreview\(\)/,
    'interactive raster controls must forward their latest-only preview request to the page coordinator');
  assert.match(sliderChange, /SliderChangeMode\.End \|\| mode === SliderChangeMode\.Click/,
    'an exact frame must be committed when a slider gesture ends');
  assert.match(sliderChange, /this\.supportsDeferredLive\(id\)[\s\S]*?this\.onLiveValueChange/,
    'tone, detail and optics Moving samples must publish lightweight live state instead of a project session');
  assert.match(adjustmentPanel,
    /supportsDeferredLive[\s\S]{0,900}id === 'texture'[\s\S]{0,300}id\.indexOf\('geometry-'\) === 0/,
    'detail and lens controls must share the deferred commit path used by responsive basic controls');
  assert.match(documentController, /private interactiveDraftSession: EditorSession \| undefined/,
    'optics Moving samples must keep one latest-only draft outside the published project session');
  assert.match(documentController,
    /if \(draftSession !== undefined\) this\.interactiveDraftSession = draftSession;/,
    'each optics sample must replace the previous transient draft');
  assert.match(documentController,
    /if \(draftSession !== undefined\) this\.requestInteractivePreview\(bridge\);/,
    'the latest optics draft must drive one bounded raster-preview request');
  assert.match(documentController,
    /interactiveAdjustmentBaseValue = bridge\.preview\.interactiveAdjustmentValue/,
    'publishing an exact moving draft must rebase the GPU proxy instead of applying distortion twice');
  assert.match(adjustmentController,
    /requiresRasterDraft[\s\S]{0,180}id === 'vignette'[\s\S]{0,100}id\.indexOf\('geometry-'\) === 0/,
    'spatial detail and optics controls must request a draft frame without publishing every sample');
  assert.match(precisionSlider,
    /sliderInteractionMode\(SliderInteraction\.SLIDE_AND_CLICK_UP\)[\s\S]{0,120}minResponsiveDistance\(8\)/,
    'a vertical gesture beginning over a slider must remain available to the inspector scroll');
  assert.match(canvasViewModel, /entry\.signature === signature/,
    'an obsolete precise frame must never replace the current live parameter response');
  assert.match(canvasViewModel, /latestAdjustmentPreview[\s\S]*?resolveEditorCanvasLiveEffectDelta/,
    'dragging must retain the previous exact frame and apply only a relative GPU delta');
  assert.match(documentController, /const live = bridge\.preview\.canvasInteractiveState;/,
    'moving samples must target the observed canvas state owned outside the retained image node');
  assert.match(documentController, /live\.active = true;/,
    'moving samples must activate the retained canvas image state');
  assert.match(canvasViewModel, /const awaitingAdjustmentPreview = false/,
    'background precision work must not cover continuous GPU feedback with a permanent loading badge');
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
  assert.equal((canvasLayer.match(/PanGesture\(\{ fingers: 1, direction: PanDirection\.All \}\)/g) ?? []).length, 1,
    'single-finger browsing must pan only the canvas viewport, never an image layer');
  assert.doesNotMatch(canvasLayer, /priorityGesture\([\s\S]{0,180}PanGesture/,
    'image nodes must not steal the browsing gesture to persist accidental layer transforms');
  assert.match(canvasInteraction, /viewportPublishTimer/,
    'high-frequency viewport samples must be coalesced before publishing ArkUI session state');
  assert.match(canvasInteraction, /setTimeout\(\(\): void => \{[\s\S]{0,180}commitTransientViewport/,
    'viewport updates must publish on a bounded frame cadence');
  assert.doesNotMatch(page, /startLayerPinch|updateLayerPinch|finishLayerPinch/,
    'layer and canvas pinch handlers must not mutate different state during one gesture');

  const sessionUpdate = methodBody(
    documentController,
    'update(bridge: EditorDocumentPageBridge, nextSession: EditorSession',
    'private scheduleAutoSave'
  );
  assert.doesNotMatch(sessionUpdate, /uncommittedPixelChange[\s\S]{0,360}cancelAdjustment/,
    'autosave and equivalent session publications must not cancel a running committed precision task');
  assert.match(documentController,
    /previewInteractiveAdjustment[\s\S]{0,900}this\.previewCoordinator\.cancelAdjustment\(selectedLayerId\)/,
    'only a genuine new slider gesture may preempt the previous committed precision task');
  assert.match(documentController,
    /调整已实时显示，正在精确化预览/,
    'a slow precise frame must retain the live image instead of flashing back to the old frame');
  assert.doesNotMatch(documentController,
    /调整已实时显示，正在精确化预览[\s\S]{0,180}requestAdjustmentPreview/,
    'the slow-frame notice must not enqueue a duplicate final render while one is already running');
  assert.match(documentController,
    /interactiveAdjustmentLayerId === result\.layerId[\s\S]{0,180}editorStatusMessage = ''/,
    'the precise publication must clear the temporary precision notice');
  assert.match(documentController, /releaseAllAdjustmentPreviews/,
    'project switches and page teardown must release retained native PixelMaps');
  assert.match(adjustmentController,
    /commit\([\s\S]{0,420}setTimeout\(\(\) => bridge\.requestFinalPreview\(\), 0\)/,
    'a committed slider value must be visible in @State before the final renderer snapshots the session');
  assert.match(adjustmentController,
    /resetSection[\s\S]{0,560}setTimeout\(\(\) => bridge\.requestFinalPreview\(0\), 0\)/,
    'section reset must render the reset session rather than the previous values');
  assert.match(adjustmentController,
    /resetAll[\s\S]{0,520}bridge\.resetNeutralPreview\(layerId, resetSession\)/,
    'reset all must synchronously remove the old precision frame from the explicit neutral session');
  assert.match(adjustmentController,
    /resetAll[\s\S]{0,420}editorAdjustmentNeutralResetRevision = bridge\.chrome\.editorAdjustmentUiNonce/,
    'reset all must publish a matching explicit revision for the control-value cache');
  assert.match(adjustmentPanel,
    /neutralResetRevision === this\.externalValueRevision[\s\S]{0,80}return resetValue/,
    'a neutral reset must display each control reset value without waiting for nested props to republish');
  assert.match(documentController,
    /resetNeutralAdjustmentPreview[\s\S]{0,520}clearInteractiveAdjustment[\s\S]{0,180}cancelAdjustment\(layerId\)[\s\S]{0,180}publishAdjustmentPreviewRemoval/,
    'neutral reset must cancel both the GPU transition and obsolete exact frame without relying on @State timing');
  assert.match(documentController,
    /resetNeutralAdjustmentPreview[\s\S]{0,900}clearWarningOverlays\(bridge\)[\s\S]{0,520}neutralHistogramCache\.get[\s\S]{0,180}publishHistogramSnapshot/,
    'neutral reset must synchronously remove stale warnings and restore the cached neutral histogram');
  assert.match(documentController,
    /AdjustmentPipelineService\.isNeutral\(layer\)[\s\S]{0,500}rememberNeutralHistogram/,
    'only neutral source/geometry histogram results may populate the reset cache');
  assert.match(previewRequest,
    /!EditorPreviewCoordinator\.needsRasterPreview\(selectedLayer\)[\s\S]{0,420}cancelAdjustment\(selectedLayer\.id\)[\s\S]{0,120}onAdjustmentRemoved/,
    'a neutral reset must cancel obsolete precision work and reveal the immutable display proxy immediately');
  const viewportReturn = sessionUpdate.indexOf('if (viewportOnly)');
  const continuationPublish = sessionUpdate.indexOf('ContinuationService.publishActiveSession');
  assert.ok(viewportReturn >= 0 && continuationPublish > viewportReturn,
    'viewport-only input must return before serializing the project into continuation storage');
  assert.match(sessionUpdate, /!bridge\.preview\.interactiveAdjustmentActive/,
    'a settling GPU gesture must not start a competing per-pixel histogram task');
  assert.match(documentController,
    /previewInteractiveAdjustment[\s\S]*?scheduleInteractiveHistogram[\s\S]*?}, 100\);/,
    'the RGB histogram must follow live values through a bounded 10Hz lightweight path');
  assert.match(documentController,
    /EditorHistogramService\.create\(uri, context, layer\)/,
    'live histogram analysis must receive the same current adjustment layer as the canvas');
  assert.match(documentController,
    /if \(result\.usedOriginalSource\)[\s\S]*?requestHistogramForSession/,
    'neutral reset must analyze the displayed proxy instead of silently switching to a different source');
  const histogramService = source('../entry/src/main/ets/services/render/EditorHistogramService.ets');
  assert.match(histogramService,
    /GeometryPipelineService\.transformRgba[\s\S]*?AdjustmentPipelineService\.applyToPixels\([\s\S]*?pixels, width, height, layer/,
    'the live histogram sample must apply crop geometry before the shared non-destructive pixel pipeline');
  assert.match(histogramService, /decodedSource/,
    'histogram updates must reuse a bounded decoded base sample instead of decoding on every touch event');
  const interactiveHistogram = source(
    '../entry/src/main/ets/services/render/InteractiveHistogramMath.ts'
  );
  assert.match(interactiveHistogram, /remapBins/,
    'moving sliders must remap the last 64-bin result instead of touching image pixels');
  assert.doesNotMatch(interactiveHistogram, /Uint8Array|applyToPixels|createPixelMap/,
    'the touch-time histogram path must not decode or run the pixel pipeline');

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
  assert.match(importService, /Math\.min\(1, 3072 \/ longest\)/,
    'the stable Pad display proxy must remain sharp at full-screen and moderate zoom');
  assert.match(importService, /upgradeDisplayProxyIfNeeded/,
    'legacy 2048px projects must be upgraded to the current Pad preview contract');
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
  assert.match(appProfile, /"versionCode"\s*:\s*6/,
    'the V1 foundation build must ship under a new install version');
  assert.match(appProfile, /"versionName"\s*:\s*"0\.2\.0"/,
    'the V1 foundation build must be distinguishable from the accepted S0 package');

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
