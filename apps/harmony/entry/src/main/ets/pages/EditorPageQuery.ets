import { EditorLayer, EditorSession } from '../models/EditorSession';
import { NormalizedGeometryTransformParameters } from '../models/GeometryContracts';
import { findVisibleClippingBaseIndex } from '../services/editor/LayerClippingMath';
import {
  ADJUSTMENT_LAYER_TYPE,
  buildLayerHierarchy,
  collectEffectivelyVisibleLayerIndexes,
  GROUP_LAYER_TYPE
} from '../services/editor/LayerStructureMath';
import { EditorSessionService } from '../services/editor/EditorSessionService';
import { GeometryPipelineService } from '../services/render/GeometryPipelineService';

/**
 * 编辑页只读查询集合。
 *
 * 这里不保存状态、不访问磁盘，也不修改 EditorSession。页面和控制器统一使用这些查询，
 * 避免“选中图层”“蒙版是否有效”等规则在 Builder、手势和业务动作中出现多个版本。
 */
export class EditorPageQuery {
  static layer(session: EditorSession, layerId: string): EditorLayer | undefined {
    for (let index = 0; index < session.document.layers.length; index += 1) {
      if (session.document.layers[index].id === layerId) return session.document.layers[index];
    }
    return undefined;
  }

  static layerName(session: EditorSession, layerId: string): string {
    const layer = EditorPageQuery.layer(session, layerId);
    return layer === undefined ? '未选中图层' : layer.name;
  }

  static selectedCount(session: EditorSession): number {
    return EditorSessionService.getSelectedLayerIds(session).length;
  }

  static hasSelectedLayer(session: EditorSession): boolean {
    return EditorPageQuery.layer(session, session.selectedLayerId) !== undefined;
  }

  static selectedIsType(session: EditorSession, type: string): boolean {
    const layer = EditorPageQuery.layer(session, session.selectedLayerId);
    return layer !== undefined && layer.type === type;
  }

  static selectedIsGroup(session: EditorSession): boolean {
    return EditorPageQuery.selectedIsType(session, GROUP_LAYER_TYPE);
  }

  static selectedIsAdjustment(session: EditorSession): boolean {
    return EditorPageQuery.selectedIsType(session, ADJUSTMENT_LAYER_TYPE);
  }

  static inspectorTitle(session: EditorSession): string {
    if (EditorPageQuery.selectedIsGroup(session)) return '图层组';
    if (EditorPageQuery.selectedIsAdjustment(session)) return '调整图层';
    return '图像与变换';
  }

  static hasRawSource(session: EditorSession, hasImportedAsset: boolean,
    importedAssetIsRaw: boolean): boolean {
    const selected = EditorPageQuery.layer(session, session.selectedLayerId);
    return (selected !== undefined && (selected.type === 'RAW' || selected.rawSourceUri !== undefined)) ||
      (hasImportedAsset && importedAssetIsRaw);
  }

  static hasRenderableImage(session: EditorSession): boolean {
    const hierarchy = buildLayerHierarchy(session.document.layers);
    if (!hierarchy.valid) return false;
    const indexes = collectEffectivelyVisibleLayerIndexes(session.document.layers, hierarchy);
    for (let index = 0; index < indexes.length; index += 1) {
      const layer = session.document.layers[indexes[index]];
      if (layer.assetUri.trim() !== '' && layer.type !== 'RAW') return true;
    }
    return false;
  }

  static hasVisibleGeometryAdjustment(session: EditorSession): boolean {
    const hierarchy = buildLayerHierarchy(session.document.layers);
    if (!hierarchy.valid) return false;
    const indexes = collectEffectivelyVisibleLayerIndexes(session.document.layers, hierarchy);
    for (let index = 0; index < indexes.length; index += 1) {
      const layer = session.document.layers[indexes[index]];
      if (layer.assetUri.trim() !== '' && !GeometryPipelineService.isNeutral(layer.geometry)) return true;
    }
    return false;
  }

  static selectedOpacityPercent(session: EditorSession): number {
    const layer = EditorPageQuery.layer(session, session.selectedLayerId);
    return layer === undefined ? 100 : Math.round(layer.opacity * 100);
  }

  static normalizePanel(panelName: string): string {
    return panelName === '' || panelName === '属性' ? '检查器' : panelName;
  }

  static selectedMaskLayer(session: EditorSession): EditorLayer | undefined {
    return EditorPageQuery.layer(session, session.selectedLayerId);
  }

  static selectedHasMask(session: EditorSession): boolean {
    const layer = EditorPageQuery.selectedMaskLayer(session);
    return layer !== undefined && layer.maskUri !== undefined && layer.maskUri.trim() !== '';
  }

  static selectedMaskUri(session: EditorSession): string {
    const layer = EditorPageQuery.selectedMaskLayer(session);
    return layer === undefined || layer.maskUri === undefined ? '' : layer.maskUri;
  }

  static selectedAssetUri(session: EditorSession): string {
    const layer = EditorPageQuery.selectedMaskLayer(session);
    return layer === undefined ? '' : layer.assetUri;
  }

  static selectedMaskUsesCanvasPreview(session: EditorSession): boolean {
    const layer = EditorPageQuery.selectedMaskLayer(session);
    return layer !== undefined && (layer.type === GROUP_LAYER_TYPE || layer.type === ADJUSTMENT_LAYER_TYPE);
  }

  static selectedMaskPreviewUri(session: EditorSession, canvasPreviewUri: string,
    canvasPreviewStale: boolean): string {
    const sourceUri = EditorPageQuery.selectedAssetUri(session).trim();
    if (sourceUri !== '') return sourceUri;
    if (EditorPageQuery.selectedMaskUsesCanvasPreview(session) && canvasPreviewStale) return '';
    return canvasPreviewUri.trim();
  }

  static selectedSupportsPixelRangeMask(session: EditorSession): boolean {
    return EditorPageQuery.selectedAssetUri(session).trim() !== '';
  }

  static selectedMaskEnabled(session: EditorSession): boolean {
    const layer = EditorPageQuery.selectedMaskLayer(session);
    if (layer === undefined || layer.maskUri === undefined || layer.maskUri.trim() === '') return false;
    return layer.maskEnabled !== false;
  }

  static selectedMaskDensity(session: EditorSession): number {
    const layer = EditorPageQuery.selectedMaskLayer(session);
    if (layer === undefined || layer.maskUri === undefined || layer.maskUri.trim() === '') return 100;
    return Math.max(0, Math.min(100, (layer.maskDensity === undefined ? 1 : layer.maskDensity) * 100));
  }

  static maskKindLabel(session: EditorSession): string {
    const layer = EditorPageQuery.selectedMaskLayer(session);
    if (layer === undefined || layer.maskKind === undefined) return '无';
    if (layer.maskKind === 'brush') return '画笔';
    if (layer.maskKind === 'linear-gradient') return '线性渐变';
    if (layer.maskKind === 'radial-gradient') return '径向渐变';
    if (layer.maskKind === 'luminance-range') return '亮度范围';
    if (layer.maskKind === 'color-range') return '颜色范围';
    if (layer.maskKind === 'sky') return '天空';
    if (layer.maskKind === 'ground') return '地景';
    if (layer.maskKind === 'stars') return '星点';
    if (layer.maskKind === 'selection') return '选区';
    if (layer.maskKind === 'inverted') return '反相像素';
    if (layer.maskKind === 'hdr-deghost') return '去鬼影范围';
    if (layer.maskKind === 'focus-source') return '焦点来源范围';
    if (layer.maskKind === 'panorama-seam') return '接缝修补范围';
    if (layer.maskKind === 'milky-way-boundary') return '天空边界';
    return layer.maskKind === 'blank' ? '基础蒙版' : '组合蒙版';
  }

  static clippingBaseIndex(session: EditorSession): number {
    const selectedIndex = session.document.layers.findIndex(
      (layer: EditorLayer): boolean => layer.id === session.selectedLayerId
    );
    return findVisibleClippingBaseIndex(session.document.layers, selectedIndex);
  }

  static canClipSelectedToBelow(session: EditorSession): boolean {
    const layer = EditorPageQuery.layer(session, session.selectedLayerId);
    return layer !== undefined && !layer.locked && layer.type !== GROUP_LAYER_TYPE &&
      layer.type !== ADJUSTMENT_LAYER_TYPE && layer.type !== '背景' &&
      EditorPageQuery.clippingBaseIndex(session) >= 0;
  }

  static clippingBaseName(session: EditorSession): string {
    const index = EditorPageQuery.clippingBaseIndex(session);
    return index < 0 ? '没有可用的下方图层' : session.document.layers[index].name;
  }

  static selectedClipEnabled(session: EditorSession): boolean {
    const layer = EditorPageQuery.layer(session, session.selectedLayerId);
    return layer !== undefined && layer.clipToBelow === true;
  }

  static selectedGeometry(session: EditorSession): NormalizedGeometryTransformParameters {
    const geometry = EditorSessionService.getLayerGeometry(session, session.selectedLayerId);
    return GeometryPipelineService.normalizeParameters(geometry);
  }

  static selectedNumber(session: EditorSession, field: string): number {
    const layer = EditorPageQuery.layer(session, session.selectedLayerId);
    if (layer === undefined) return field === 'scalePercent' ? 100 : 0;
    if (field === 'x') return layer.x;
    if (field === 'y') return layer.y;
    if (field === 'scalePercent') return Math.round(layer.scaleX * 100);
    if (field === 'rotation') return layer.rotation;
    if (field === 'brightness') return layer.brightness === undefined ? 0 : layer.brightness;
    if (field === 'exposure') return layer.exposure === undefined ? 0 : layer.exposure;
    if (field === 'temperature') return layer.temperature === undefined ? 0 : layer.temperature;
    if (field === 'tint') return layer.tint === undefined ? 0 : layer.tint;
    if (field === 'contrast') return layer.contrast === undefined ? 0 : layer.contrast;
    if (field === 'saturation') return layer.saturation === undefined ? 0 : layer.saturation;
    if (field === 'glow') return layer.glow === undefined ? 0 : layer.glow;
    if (field === 'highlightBloom') return layer.highlightBloom === undefined ? 0 : layer.highlightBloom;
    if (field === 'gradientSmoothing') return layer.gradientSmoothing === undefined ? 0 : layer.gradientSmoothing;
    if (field === 'cropPercent') return layer.cropPercent === undefined ? 0 : layer.cropPercent;
    return 0;
  }

  static layerLocked(session: EditorSession, layerId: string): boolean {
    let currentId = layerId;
    const visited: string[] = [];
    while (currentId !== '') {
      if (visited.indexOf(currentId) >= 0) return true;
      visited.push(currentId);
      const layer = EditorPageQuery.layer(session, currentId);
      if (layer === undefined) return false;
      if (layer.locked) return true;
      currentId = layer.parentGroupId === undefined ? '' : layer.parentGroupId;
    }
    return false;
  }

  static blendMode(session: EditorSession, layerId: string): string {
    const layer = EditorPageQuery.layer(session, layerId);
    return layer === undefined ? 'normal' : layer.blendMode;
  }

  static documentSizeText(session: EditorSession): string {
    if (session.document.width <= 0 || session.document.height <= 0) return '尺寸尚未读取';
    return `${session.document.width} × ${session.document.height}`;
  }

  static displayImageUri(uri: string): string {
    const normalized = uri.trim();
    return normalized.startsWith('/') ? `file://${normalized}` : normalized;
  }
}
