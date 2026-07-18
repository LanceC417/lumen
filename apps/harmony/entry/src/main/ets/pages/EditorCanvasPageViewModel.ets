import {
  LumenEditorCanvasPresentation,
  LumenEditorCanvasSurfaceState
} from '../components/LumenEditorCanvasLayer';
import { EditorLayer, EditorSession } from '../models/EditorSession';
import { resolveEditorCanvasLiveEffects } from '../services/editor/EditorCanvasPresentationMath';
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
  EditorPreviewPageState
} from './IndexPageState';
import { EditorPageQuery } from './EditorPageQuery';

/** 编辑画布的只读展示投影，不执行文件、历史或渲染副作用。 */
export class EditorCanvasPageViewModel {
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
      const source = current === undefined ? layer : current;
      const exactPreview = EditorCanvasPageViewModel.adjustmentPreview(session, preview, source);
      const liveEffects = resolveEditorCanvasLiveEffects(
        AdjustmentPipelineService.fromLayer(source),
        source.brightness === undefined ? 0 : source.brightness,
        preview.previewUnadjustedColor || exactPreview !== undefined
      );
      const basePreviewUri = EditorCanvasPageViewModel.basePreviewUri(session, source);
      result.push({
        layer: source,
        basePreviewUri,
        exactPreviewUri: exactPreview === undefined
          ? basePreviewUri : EditorPageQuery.displayImageUri(exactPreview.uri),
        showExactPreview: !preview.previewUnadjustedColor && exactPreview !== undefined,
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

  static surfaceState(isDarkMode: boolean, session: EditorSession, chrome: EditorChromePageState,
    preview: EditorPreviewPageState, fitScale: number,
    hasWorkflowRecipe: boolean): LumenEditorCanvasSurfaceState {
    const structured = EditorPreviewCoordinator.hasStructuredLayers(session);
    return {
      isDarkMode,
      presentations: EditorCanvasPageViewModel.presentations(session, preview),
      compositePreviewUri: EditorPageQuery.displayImageUri(preview.canvasCompositePreviewUri),
      showCompositePreview: preview.canvasCompositePreviewUri !== '' && !preview.previewUnadjustedColor &&
        (!preview.canvasCompositePreviewStale || structured),
      compositePreviewStale: preview.canvasCompositePreviewStale,
      awaitingCompositePreview: structured && !preview.previewUnadjustedColor &&
        preview.canvasCompositePreviewUri === '',
      hasImportedAsset: session.document.hasImportedAsset,
      documentWidth: session.document.width,
      documentHeight: session.document.height,
      colorProfile: session.document.colorProfile,
      fitScale,
      viewportZoom: session.viewport.zoom,
      viewportOffsetX: session.viewport.offsetX,
      viewportOffsetY: session.viewport.offsetY,
      inspectorVisible: chrome.editorInspectorVisible,
      chromeVisible: chrome.editorChromeVisible,
      hasSelectedLayer: EditorPageQuery.hasSelectedLayer(session),
      hasWorkflowRecipe,
      canDeleteLayer: EditorPageQuery.hasSelectedLayer(session) &&
        !EditorPageQuery.layerLocked(session, session.selectedLayerId) && session.document.layers.length > 1
    };
  }

  static exportPreviewUri(session: EditorSession, preview: EditorPreviewPageState): string {
    if (!preview.canvasCompositePreviewStale && preview.canvasCompositePreviewUri.trim() !== '') {
      return preview.canvasCompositePreviewUri;
    }
    if (EditorPreviewCoordinator.hasStructuredLayers(session)) return '';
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
