import {
  LumenEditorCanvasPresentation,
  LumenEditorCanvasSurfaceState
} from '../components/LumenEditorCanvasLayer';
import { EditorLayer, EditorSession, LayerAdjustments } from '../models/EditorSession';
import { GeometryCrop } from '../models/GeometryContracts';
import {
  EditorCanvasLiveEffects,
  identityLiveEffects,
  requiresEditorRasterDraft,
  resolveEditorCanvasLiveEffectDelta,
  resolveEditorCanvasLiveEffects
} from '../services/editor/EditorCanvasPresentationMath';
import {
  buildLayerHierarchy,
  collectEffectivelyVisibleLayerIndexes,
  collectVisibleRenderableLayerIndexes
} from '../services/editor/LayerStructureMath';
import { AdjustmentPipelineService } from '../services/render/AdjustmentPipelineService';
import { EditorPreviewCoordinator } from '../services/render/EditorPreviewCoordinator';
import { AdjustmentPreviewEntry } from './IndexPageContracts';
import {
  EditorChromePageState,
  EditorPreviewPageState,
  LayerMaskPageState,
  ProjectPageState
} from './IndexPageState';
import { EditorPageQuery } from './EditorPageQuery';

/** 编辑画布的只读展示投影，不执行文件、历史或渲染副作用。 */
export class EditorCanvasPageViewModel {
  private static layerSourceAspect(session: EditorSession, layer: EditorLayer): number {
    let width = layer.rasterWidth === undefined ? layer.width : layer.rasterWidth;
    let height = layer.rasterHeight === undefined ? layer.height : layer.rasterHeight;
    const imported = session.document.importedAsset;
    if (layer.assetUri === imported.uri && imported.pixelWidth !== undefined && imported.pixelHeight !== undefined) {
      width = imported.pixelWidth;
      height = imported.pixelHeight;
    }
    let aspect = Math.max(1, width) / Math.max(1, height);
    if (Math.abs(Math.round(layer.rotation / 90)) % 2 === 1) aspect = 1 / aspect;
    return aspect;
  }

  private static cropSourceAspect(session: EditorSession): number {
    const selected = EditorPageQuery.layer(session, session.selectedLayerId);
    return selected === undefined ? 1.5 : EditorCanvasPageViewModel.layerSourceAspect(session, selected);
  }

  private static hasTransparentContent(session: EditorSession): boolean {
    for (let index = 0; index < session.document.layers.length; index += 1) {
      const layer = session.document.layers[index];
      if (layer.visible && layer.hasTransparency === true) return true;
    }
    return false;
  }

  static adjustmentPreview(session: EditorSession, preview: EditorPreviewPageState,
    layer: EditorLayer): AdjustmentPreviewEntry | undefined {
    const current = EditorPageQuery.layer(session, layer.id);
    const source = current === undefined ? layer : current;
    const signature = EditorPreviewCoordinator.adjustmentSignature(
      source, session.document.documentVersion
    );
    for (let index = 0; index < preview.adjustmentPreviews.length; index += 1) {
      const entry = preview.adjustmentPreviews[index];
      if (entry.layerId === layer.id && entry.sourceUri === source.assetUri && entry.signature === signature) {
        return entry;
      }
    }
    return undefined;
  }

  private static latestAdjustmentPreview(preview: EditorPreviewPageState,
    layer: EditorLayer): AdjustmentPreviewEntry | undefined {
    for (let index = preview.adjustmentPreviews.length - 1; index >= 0; index -= 1) {
      const entry = preview.adjustmentPreviews[index];
      if (entry.layerId !== layer.id || entry.sourceUri !== layer.assetUri) continue;
      try {
        // RAW redevelop can replace displayAssetUri while keeping its original assetUri.
        // The coordinator's signature includes both; an old display source is not a draft.
        const source = JSON.parse(entry.signature) as EditorLayer;
        if (source.assetUri === layer.assetUri &&
          (source.displayAssetUri ?? '') === (layer.displayAssetUri ?? '')) return entry;
      } catch (_error) {
        // A source we cannot identify must never be displayed as the current photograph.
      }
    }
    return undefined;
  }

  private static applyInteractiveValue(adjustments: LayerAdjustments, brightness: number,
    controlId: string, value: number): number {
    if (controlId === 'exposure') adjustments.exposure = value;
    else if (controlId === 'brightness') return value;
    else if (controlId === 'contrast') adjustments.contrast = value;
    else if (controlId === 'highlights') adjustments.highlights = value;
    else if (controlId === 'shadows') adjustments.shadows = value;
    else if (controlId === 'whites') adjustments.whites = value;
    else if (controlId === 'blacks') adjustments.blacks = value;
    else if (controlId === 'temperature') adjustments.temperature = value;
    else if (controlId === 'tint') adjustments.tint = value;
    else if (controlId === 'vibrance') adjustments.vibrance = value;
    else if (controlId === 'saturation') adjustments.saturation = value;
    else if (controlId === 'texture') adjustments.texture = value;
    else if (controlId === 'clarity') adjustments.clarity = value;
    else if (controlId === 'dehaze') adjustments.dehaze = value;
    else if (controlId === 'sharpening') adjustments.sharpening = value;
    else if (controlId === 'noise-reduction') adjustments.noiseReduction = value;
    return brightness;
  }

  static selectedNeedsRasterPreview(session: EditorSession): boolean {
    const layer = EditorPageQuery.layer(session, session.selectedLayerId);
    return layer !== undefined && EditorPreviewCoordinator.needsRasterPreview(layer);
  }

  static basePreviewUri(session: EditorSession, layer: EditorLayer): string {
    const current = EditorPageQuery.layer(session, layer.id);
    const source = current === undefined ? layer : current;
    const displayUri = source.displayAssetUri === undefined ? '' : source.displayAssetUri.trim();
    return EditorPageQuery.displayImageUri(displayUri === '' ? source.assetUri : displayUri);
  }

  static visibleLayers(session: EditorSession): EditorLayer[] {
    const visibleIndexes = collectVisibleRenderableLayerIndexes(session.document.layers);
    const result: EditorLayer[] = [];
    for (let index = 0; index < visibleIndexes.length; index += 1) {
      result.push(session.document.layers[visibleIndexes[index]]);
    }
    return result;
  }

  static presentations(session: EditorSession,
    preview: EditorPreviewPageState): LumenEditorCanvasPresentation[] {
    const layers = EditorCanvasPageViewModel.visibleLayers(session);
    const result: LumenEditorCanvasPresentation[] = [];
    for (let index = 0; index < layers.length; index += 1) {
      const layer = layers[index];
      const current = EditorPageQuery.layer(session, layer.id);
      const committed = current === undefined ? layer : current;
      const layoutDraft = preview.canvasInteractiveState.draftLayer;
      const source = preview.interactiveAdjustmentActive && !preview.previewUnadjustedColor &&
        layoutDraft !== undefined && layoutDraft.id === committed.id &&
        (preview.interactiveAdjustmentControlId === 'layer-opacity' ||
          preview.interactiveAdjustmentControlId === 'layer-crop') ? layoutDraft : committed;
      const exactPreview = EditorCanvasPageViewModel.adjustmentPreview(session, preview, source);
      const nextAdjustments = AdjustmentPipelineService.fromLayer(source);
      const photographic = nextAdjustments.toneModelVersion === 2;
      const interactive = preview.interactiveAdjustmentActive &&
        preview.interactiveAdjustmentLayerId === source.id && !preview.previewUnadjustedColor;
      // 打开/升级 v2 后也需等待精确帧；只能保留同源的已完成帧，重置和对比必须显示原片。
      const retainPhotographicPreview = photographic && !preview.previewUnadjustedColor &&
        !AdjustmentPipelineService.isNeutral(source);
      const transitionPreview = interactive || retainPhotographicPreview
        ? EditorCanvasPageViewModel.latestAdjustmentPreview(preview, source) : undefined;
      const displayedExactPreview = exactPreview === undefined ? transitionPreview : exactPreview;
      let nextBrightness = source.brightness === undefined ? 0 : source.brightness;
      let liveEffects: EditorCanvasLiveEffects;
      if (photographic || (interactive && requiresEditorRasterDraft(preview.interactiveAdjustmentControlId))) {
        // v2 never uses legacy encoded-space approximations, including before its
        // first exact frame. A pending frame may be old, but its colors are not guessed.
        liveEffects = identityLiveEffects();
      } else if (interactive) {
        nextBrightness = EditorCanvasPageViewModel.applyInteractiveValue(
          nextAdjustments, nextBrightness,
          preview.interactiveAdjustmentControlId, preview.interactiveAdjustmentValue
        );
        if (displayedExactPreview !== undefined) {
          const baseAdjustments = AdjustmentPipelineService.fromLayer(source);
          let baseBrightness = source.brightness === undefined ? 0 : source.brightness;
          baseBrightness = EditorCanvasPageViewModel.applyInteractiveValue(
            baseAdjustments, baseBrightness,
            preview.interactiveAdjustmentControlId, preview.interactiveAdjustmentBaseValue
          );
          liveEffects = resolveEditorCanvasLiveEffectDelta(
            baseAdjustments, baseBrightness, nextAdjustments, nextBrightness
          );
        } else {
          liveEffects = resolveEditorCanvasLiveEffects(nextAdjustments, nextBrightness, false);
        }
      } else {
        liveEffects = resolveEditorCanvasLiveEffects(
          nextAdjustments,
          nextBrightness,
          preview.previewUnadjustedColor || exactPreview !== undefined
        );
      }
      const basePreviewUri = EditorCanvasPageViewModel.basePreviewUri(session, source);
      const crop: GeometryCrop = source.geometry === undefined || source.geometry.crop === undefined
        ? {} : source.geometry.crop;
      const cropLeft = crop.left === undefined ? 0 : crop.left;
      const cropTop = crop.top === undefined ? 0 : crop.top;
      const cropRight = crop.right === undefined ? 0 : crop.right;
      const cropBottom = crop.bottom === undefined ? 0 : crop.bottom;
      result.push({
        layer: source,
        basePreviewUri,
        exactPreviewUri: displayedExactPreview === undefined
          ? basePreviewUri : EditorPageQuery.displayImageUri(displayedExactPreview.uri),
        exactPreviewPixelMap: displayedExactPreview === undefined
          ? undefined : displayedExactPreview.pixelMap,
        exactPreviewFrameKey: displayedExactPreview === undefined
          ? `base-${source.id}` : displayedExactPreview.frameKey,
        exactPreviewWidth: displayedExactPreview === undefined ? 0 : displayedExactPreview.width,
        exactPreviewHeight: displayedExactPreview === undefined ? 0 : displayedExactPreview.height,
        showExactPreview: !preview.previewUnadjustedColor && displayedExactPreview !== undefined,
        showCropProxy: !preview.previewUnadjustedColor && displayedExactPreview === undefined &&
          source.id === session.selectedLayerId && cropLeft + cropTop + cropRight + cropBottom > 0.000001,
        // 显示代理始终保留完整、已校正方向的画面，裁切参数只存在于 geometry。
        // 复用这个已解码资源，提交裁切时只改变 GPU 裁剪与位移，不能再读取数千万像素原片。
        cropProxyUri: basePreviewUri,
        cropSourceAspect: EditorCanvasPageViewModel.layerSourceAspect(session, source),
        cropLeft,
        cropTop,
        cropRight,
        cropBottom,
        liveBrightness: liveEffects.brightness,
        liveContrast: liveEffects.contrast,
        liveSaturation: liveEffects.saturation,
        liveBlur: liveEffects.blur,
        liveColorMatrix: liveEffects.colorMatrix,
        glow: preview.previewUnadjustedColor || source.glow === undefined ? 0 : source.glow,
        highlightBloom: preview.previewUnadjustedColor || source.highlightBloom === undefined
          ? 0 : source.highlightBloom,
        gradientSmoothing: preview.previewUnadjustedColor || source.gradientSmoothing === undefined
          ? 0 : source.gradientSmoothing,
        layerBlendMode: source.blendMode
      });
    }
    return result;
  }

  static surfaceState(isDarkMode: boolean, session: EditorSession, project: ProjectPageState,
    chrome: EditorChromePageState,
    preview: EditorPreviewPageState, fitScale: number, centerOffsetX: number, centerOffsetY: number,
    hasWorkflowRecipe: boolean, canManualTakeover: boolean = false,
    mask?: LayerMaskPageState): LumenEditorCanvasSurfaceState {
    const compositeRequired = EditorPreviewCoordinator.requiresCompositeCanvas(session);
    const maskEditing = mask !== undefined && mask.showLayerMaskDialog;
    const maskLayer = maskEditing ? EditorPageQuery.selectedMaskLayer(session) : undefined;
    const presentations = EditorCanvasPageViewModel.presentations(session, preview);
    if (maskEditing && maskLayer !== undefined && maskLayer.assetUri.trim() !== '') {
      for (let index = 0; index < presentations.length; index += 1) {
        if (presentations[index].layer.id === maskLayer.id) {
          // 像素蒙版存储在源图坐标。编辑时沿用旧工作台的原图坐标语义，只把交互面移到主画布。
          presentations[index].showExactPreview = false;
          presentations[index].showCropProxy = false;
        }
      }
    }
    // 基础调节始终有原始显示代理和 GPU 实时反馈；精确化在后台完成，不阻塞画布。
    const awaitingAdjustmentPreview = false;
    const cropSourceAspect = EditorCanvasPageViewModel.cropSourceAspect(session);
    const cropImageWidth = cropSourceAspect >= 1.5 ? 900 : 600 * cropSourceAspect;
    const cropImageHeight = cropSourceAspect >= 1.5 ? 900 / cropSourceAspect : 600;
    const documentAspect = Math.max(1, session.document.width) / Math.max(1, session.document.height);
    const documentFrameWidth = documentAspect >= 1.5 ? 900 : 600 * documentAspect;
    const documentFrameHeight = documentAspect >= 1.5 ? 900 / documentAspect : 600;
    return {
      isDarkMode,
      presentations,
      compositePreviewUri: EditorPageQuery.displayImageUri(preview.canvasCompositePreviewUri),
      showCompositePreview: chrome.editorDockGroup !== 'crop' &&
        !(maskEditing && maskLayer !== undefined && maskLayer.assetUri.trim() !== '') &&
        preview.canvasCompositePreviewUri !== '' &&
        !preview.previewUnadjustedColor &&
        (!preview.canvasCompositePreviewStale || compositeRequired),
      compositePreviewStale: preview.canvasCompositePreviewStale,
      requiresCompositePreview: compositeRequired,
      previewPhase: preview.canvasPreviewPhase,
      previewMessage: preview.canvasPreviewMessage,
      awaitingCompositePreview: chrome.editorDockGroup !== 'crop' && compositeRequired &&
        !preview.previewUnadjustedColor &&
        (preview.canvasPreviewPhase === 'resolvingSource' || preview.canvasPreviewPhase === 'renderingPreview'),
      awaitingAdjustmentPreview,
      hasImportedAsset: session.document.hasImportedAsset,
      documentWidth: session.document.width,
      documentHeight: session.document.height,
      documentFrameX: (900 - documentFrameWidth) / 2,
      documentFrameY: (600 - documentFrameHeight) / 2,
      documentFrameWidth,
      documentFrameHeight,
      colorProfile: session.document.colorProfile,
      fitScale,
      centerOffsetX,
      centerOffsetY,
      viewportZoom: session.viewport.zoom,
      viewportOffsetX: session.viewport.offsetX,
      viewportOffsetY: session.viewport.offsetY,
      inspectorVisible: chrome.editorInspectorVisible,
      chromeVisible: chrome.editorChromeVisible,
      hasSelectedLayer: EditorPageQuery.hasSelectedLayer(session),
      hasWorkflowRecipe,
      canManualTakeover,
      canDeleteLayer: EditorPageQuery.hasSelectedLayer(session) &&
        !EditorPageQuery.layerLocked(session, session.selectedLayerId) && session.document.layers.length > 1,
      showShadowClippingWarning: chrome.showShadowClippingWarning,
      showHighlightClippingWarning: chrome.showHighlightClippingWarning,
      shadowClippingRatio: preview.histogramShadowClipping,
      highlightClippingRatio: preview.histogramHighlightClipping,
      shadowClippingWarningUri: EditorPageQuery.displayImageUri(preview.histogramShadowWarningUri),
      highlightClippingWarningUri: EditorPageQuery.displayImageUri(preview.histogramHighlightWarningUri),
      importBusy: project.activeImportAction === 'file',
      importStage: project.importStage,
      importMessage: project.importMessage,
      importCanCancel: project.importCanCancel,
      importCanChooseWait: project.importCanChooseWait,
      importCancelRequested: project.importCancelRequested,
      hasTransparentContent: EditorCanvasPageViewModel.hasTransparentContent(session),
      cropEditing: chrome.editorDockGroup === 'crop',
      cropLeft: chrome.editorCropLeftPercent / 100,
      cropTop: chrome.editorCropTopPercent / 100,
      cropRight: chrome.editorCropRightPercent / 100,
      cropBottom: chrome.editorCropBottomPercent / 100,
      cropSourceAspect,
      cropTargetAspect: chrome.editorCropAspectRatio,
      cropImageX: (900 - cropImageWidth) / 2,
      cropImageY: (600 - cropImageHeight) / 2,
      cropImageWidth,
      cropImageHeight,
      maskEditing,
      maskLayer,
      maskUri: maskEditing ? EditorPageQuery.displayImageUri(EditorPageQuery.selectedMaskUri(session)) : '',
      maskDensity: maskEditing ? EditorPageQuery.selectedMaskDensity(session) : 100,
      maskOverlayVisible: mask === undefined ? true : mask.layerMaskOverlayVisible,
      maskBusy: mask === undefined ? false : mask.layerMaskBusy,
      maskGradientMode: mask === undefined ? '' : mask.layerMaskGradientMode,
      maskGradientActive: mask === undefined ? false : mask.layerMaskGradientActive,
      maskGradientStartX: mask === undefined ? 0.5 : mask.layerMaskGradientStartX,
      maskGradientStartY: mask === undefined ? 0 : mask.layerMaskGradientStartY,
      maskGradientEndX: mask === undefined ? 0.5 : mask.layerMaskGradientEndX,
      maskGradientEndY: mask === undefined ? 1 : mask.layerMaskGradientEndY
    };
  }

  static exportPreviewUri(session: EditorSession, preview: EditorPreviewPageState): string {
    if (!preview.canvasCompositePreviewStale && preview.canvasCompositePreviewUri.trim() !== '') {
      return preview.canvasCompositePreviewUri;
    }
    if (EditorPreviewCoordinator.requiresCompositeCanvas(session)) return '';
    const selected = EditorPageQuery.layer(session, session.selectedLayerId);
    if (selected !== undefined && selected.visible && selected.assetUri !== '' && selected.type !== 'RAW') {
      return selected.assetUri;
    }
    const hierarchy = buildLayerHierarchy(session.document.layers);
    const visibleIndexes = collectEffectivelyVisibleLayerIndexes(session.document.layers, hierarchy);
    for (let index = visibleIndexes.length - 1; index >= 0; index -= 1) {
      const layer = session.document.layers[visibleIndexes[index]];
      if (layer.assetUri.trim() !== '' && layer.type !== 'RAW') return layer.assetUri;
    }
    return '';
  }
}
