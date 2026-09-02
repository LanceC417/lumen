import {
  ColorGradingAdjustments,
  EditorLayer,
  EditorSession,
  HslAdjustments,
  LayerAdjustments,
  RgbCurveAdjustments,
  ToneCurvePoint
} from '../../models/EditorSession';
import { GeometryTransformParameters, LensProfileProvenance } from '../../models/GeometryContracts';
import { LayerLutSettings } from '../../models/CubeLut';
import {
  LayerParameterSyncOptions,
  LayerParameterSyncSelection
} from '../../models/LayerParameterSyncContracts';
import { AdjustmentPipelineService } from '../render/AdjustmentPipelineService';
import { CubeLutRepositoryService } from './CubeLutRepositoryService';
import { EditorSessionService } from './EditorSessionService';
import { GROUP_LAYER_TYPE } from './LayerStructureMath';

export interface LayerParameterSyncSkippedTarget {
  layerId: string;
  reason: string;
}

export interface LayerParameterSyncResult {
  session: EditorSession;
  selection: LayerParameterSyncSelection;
  appliedLayerIds: string[];
  skippedTargets: LayerParameterSyncSkippedTarget[];
}

/**
 * 同组参数同步。
 *
 * 默认同步全局显影、LUT、镜头与透视；裁剪、蒙版和任何像素资产均不复制。
 * assetUri/rawSourceUri 永远不在可复制字段中，因此接缝、逐帧修复和局部修补不会被误带到其他帧。
 */
export class LayerParameterSyncService {
  static defaultSelection(): LayerParameterSyncSelection {
    return {
      exposure: true,
      whiteBalance: true,
      tone: true,
      color: true,
      toneCurve: true,
      hsl: true,
      landscapeDetail: true,
      lut: true,
      lens: true,
      perspective: true,
      crop: false,
      localAdjustments: false
    };
  }

  static normalizeSelection(options?: LayerParameterSyncOptions): LayerParameterSyncSelection {
    const defaults = LayerParameterSyncService.defaultSelection();
    if (options === undefined) {
      return defaults;
    }
    return {
      exposure: options.exposure === undefined ? defaults.exposure : options.exposure,
      whiteBalance: options.whiteBalance === undefined ? defaults.whiteBalance : options.whiteBalance,
      tone: options.tone === undefined ? defaults.tone : options.tone,
      color: options.color === undefined ? defaults.color : options.color,
      toneCurve: options.toneCurve === undefined ? defaults.toneCurve : options.toneCurve,
      hsl: options.hsl === undefined ? defaults.hsl : options.hsl,
      landscapeDetail: options.landscapeDetail === undefined ? defaults.landscapeDetail : options.landscapeDetail,
      lut: options.lut === undefined ? defaults.lut : options.lut,
      lens: options.lens === undefined ? defaults.lens : options.lens,
      perspective: options.perspective === undefined ? defaults.perspective : options.perspective,
      crop: options.crop === true,
      localAdjustments: options.localAdjustments === true
    };
  }

  static selectionForSession(session: EditorSession): LayerParameterSyncSelection {
    return session.document.lastParameterSyncSelection === undefined
      ? LayerParameterSyncService.defaultSelection()
      : LayerParameterSyncService.copySelection(session.document.lastParameterSyncSelection);
  }

  /** 只返回源图层同级的照片/调整图层；最终是否锁定由调用方显式展示。 */
  static siblingTargetIds(session: EditorSession, sourceLayerId: string): string[] {
    const sourceIndex = LayerParameterSyncService.findLayerIndex(session.document.layers, sourceLayerId);
    return sourceIndex < 0 ? [] : LayerParameterSyncService.collectSiblingTargetIds(
      session.document.layers,
      session.document.layers[sourceIndex]
    );
  }

  static synchronizeSameGroup(
    session: EditorSession,
    sourceLayerId: string,
    targetLayerIds?: string[],
    options?: LayerParameterSyncOptions
  ): LayerParameterSyncResult {
    const selection = options === undefined
      ? LayerParameterSyncService.selectionForSession(session)
      : LayerParameterSyncService.normalizeSelection(options);
    const sourceIndex = LayerParameterSyncService.findLayerIndex(session.document.layers, sourceLayerId);
    if (sourceIndex < 0) {
      throw new Error('没有找到同步参数的源图层');
    }
    const source = session.document.layers[sourceIndex];
    if (source.type === GROUP_LAYER_TYPE) {
      throw new Error('图层组不能作为参数同步源，请选择组内照片或调整图层');
    }

    const requestedTargets = targetLayerIds === undefined
      ? LayerParameterSyncService.collectSiblingTargetIds(session.document.layers, source)
      : targetLayerIds.slice();
    // 会话可能逐步加入 undefined、日期或其他非 JSON 值；这里统一使用编辑器的显式复制入口，
    // 避免 JSON 往返在没有报错的情况下丢字段，也让参数同步与撤销、保存共用同一份复制语义。
    const nextSession = EditorSessionService.cloneSession(session);
    const selectionChanged = !LayerParameterSyncService.isSameSelection(
      session.document.lastParameterSyncSelection,
      selection
    );
    nextSession.document.lastParameterSyncSelection = LayerParameterSyncService.copySelection(selection);
    const applied: string[] = [];
    const skipped: LayerParameterSyncSkippedTarget[] = [];
    const visited: string[] = [];

    for (let requestedIndex = 0; requestedIndex < requestedTargets.length; requestedIndex += 1) {
      const targetId = requestedTargets[requestedIndex];
      if (targetId === sourceLayerId) {
        skipped.push({ layerId: targetId, reason: '源图层无需同步到自身' });
        continue;
      }
      if (visited.indexOf(targetId) >= 0) {
        skipped.push({ layerId: targetId, reason: '已忽略重复目标' });
        continue;
      }
      visited.push(targetId);
      const targetIndex = LayerParameterSyncService.findLayerIndex(nextSession.document.layers, targetId);
      if (targetIndex < 0) {
        skipped.push({ layerId: targetId, reason: '目标图层不存在' });
        continue;
      }
      const target = nextSession.document.layers[targetIndex];
      if (!LayerParameterSyncService.hasSameParent(source, target)) {
        skipped.push({ layerId: targetId, reason: '目标图层不在源图层的同一组内' });
        continue;
      }
      if (target.type === GROUP_LAYER_TYPE) {
        skipped.push({ layerId: targetId, reason: '图层组不是可同步的照片目标' });
        continue;
      }
      if (target.locked) {
        skipped.push({ layerId: targetId, reason: '目标图层已锁定' });
        continue;
      }
      const versionMismatch = LayerParameterSyncService.toneVersionMismatchReason(source, target, selection);
      if (versionMismatch !== '') {
        skipped.push({ layerId: targetId, reason: versionMismatch });
        continue;
      }
      const before = JSON.stringify(target);
      LayerParameterSyncService.copySelectedParameters(source, target, selection);
      if (JSON.stringify(target) === before) {
        skipped.push({ layerId: targetId, reason: '所选参数已一致' });
        continue;
      }
      applied.push(targetId);
    }

    if (applied.length === 0 && !selectionChanged) {
      return { session, selection, appliedLayerIds: applied, skippedTargets: skipped };
    }
    nextSession.dirty = true;
    return { session: nextSession, selection, appliedLayerIds: applied, skippedTargets: skipped };
  }

  private static hasCompleteToneRecipe(selection: LayerParameterSyncSelection): boolean {
    return selection.exposure && selection.whiteBalance && selection.tone && selection.color &&
      selection.toneCurve && selection.landscapeDetail;
  }

  private static toneVersionMismatchReason(source: EditorLayer, target: EditorLayer,
    selection: LayerParameterSyncSelection): string {
    if (!(selection.exposure || selection.whiteBalance || selection.tone || selection.color ||
      selection.toneCurve || selection.landscapeDetail) || LayerParameterSyncService.hasCompleteToneRecipe(selection)) {
      return '';
    }
    const sourceVersion = AdjustmentPipelineService.fromLayer(source).toneModelVersion === 2 ? 2 : 1;
    const targetVersion = AdjustmentPipelineService.fromLayer(target).toneModelVersion === 2 ? 2 : 1;
    if (sourceVersion === targetVersion) return '';
    // Copying just the version would silently reinterpret target categories the user did NOT select.
    return '光线引擎版本不同，请先统一版本，或同时勾选曝光、白平衡、明暗、色彩、曲线、风光细节';
  }

  private static copySelectedParameters(
    source: EditorLayer,
    target: EditorLayer,
    selection: LayerParameterSyncSelection
  ): void {
    if (selection.exposure || selection.whiteBalance || selection.tone || selection.color ||
      selection.toneCurve || selection.hsl || selection.landscapeDetail) {
      const sourceAdjustments = AdjustmentPipelineService.fromLayer(source);
      const targetAdjustments = AdjustmentPipelineService.fromLayer(target);
      if (LayerParameterSyncService.hasCompleteToneRecipe(selection)) {
        targetAdjustments.toneModelVersion = sourceAdjustments.toneModelVersion === 2 ? 2 : 1;
      }

      if (selection.exposure) {
        targetAdjustments.exposure = sourceAdjustments.exposure;
        target.brightness = source.brightness;
      }
      if (selection.whiteBalance) {
        targetAdjustments.temperature = sourceAdjustments.temperature;
        targetAdjustments.tint = sourceAdjustments.tint;
      }
      if (selection.tone) {
        targetAdjustments.contrast = sourceAdjustments.contrast;
        targetAdjustments.highlights = sourceAdjustments.highlights;
        targetAdjustments.shadows = sourceAdjustments.shadows;
        targetAdjustments.whites = sourceAdjustments.whites;
        targetAdjustments.blacks = sourceAdjustments.blacks;
      }
      if (selection.color) {
        targetAdjustments.vibrance = sourceAdjustments.vibrance;
        targetAdjustments.saturation = sourceAdjustments.saturation;
        targetAdjustments.colorGrading = LayerParameterSyncService.copyColorGrading(
          sourceAdjustments.colorGrading
        );
      }
      if (selection.toneCurve) {
        targetAdjustments.toneCurve = LayerParameterSyncService.copyCurve(sourceAdjustments.toneCurve);
        targetAdjustments.rgbCurves = LayerParameterSyncService.copyRgbCurves(sourceAdjustments.rgbCurves);
      }
      if (selection.hsl) {
        // HSL 数值与低色度处理版本作为完整组同步；不影响未选择的明暗和空间引擎。
        targetAdjustments.hslModelVersion = sourceAdjustments.hslModelVersion === 2 ? 2 : 1;
        targetAdjustments.hsl = LayerParameterSyncService.copyHsl(sourceAdjustments.hsl);
      }
      if (selection.landscapeDetail) {
        // 此分组包含全部空间参数，版本必须随配方一起复制，不能用目标引擎解释源数值。
        targetAdjustments.spatialModelVersion = sourceAdjustments.spatialModelVersion === 2 ? 2 : 1;
        targetAdjustments.texture = sourceAdjustments.texture;
        targetAdjustments.clarity = sourceAdjustments.clarity;
        targetAdjustments.dehaze = sourceAdjustments.dehaze;
        targetAdjustments.sharpening = sourceAdjustments.sharpening;
        targetAdjustments.noiseReduction = sourceAdjustments.noiseReduction;
        targetAdjustments.vignette = sourceAdjustments.vignette;
      }
      LayerParameterSyncService.applyAdjustments(target, targetAdjustments);
    }

    if (selection.lut) {
      target.lut = source.lut === undefined
        ? undefined
        : CubeLutRepositoryService.copyLayerSettings(source.lut as LayerLutSettings);
    }
    LayerParameterSyncService.copyGeometryCategories(source, target, selection);
    if (selection.crop) {
      LayerParameterSyncService.copyLegacyCrop(source, target);
    }
    if (selection.localAdjustments) {
      target.maskUri = source.maskUri;
      target.maskEnabled = source.maskEnabled;
      target.maskInverted = source.maskInverted;
      target.maskDensity = source.maskDensity;
      target.maskWidth = source.maskWidth;
      target.maskHeight = source.maskHeight;
      target.maskKind = source.maskKind;
      target.maskGradientEdit = source.maskGradientEdit === undefined ? undefined : {
        mode: source.maskGradientEdit.mode,
        startX: source.maskGradientEdit.startX,
        startY: source.maskGradientEdit.startY,
        endX: source.maskGradientEdit.endX,
        endY: source.maskGradientEdit.endY,
        hardness: source.maskGradientEdit.hardness,
        combineMode: source.maskGradientEdit.combineMode,
        baseMaskUri: source.maskGradientEdit.baseMaskUri
      };
    }
  }

  private static applyAdjustments(layer: EditorLayer, adjustments: LayerAdjustments): void {
    const normalized = AdjustmentPipelineService.normalizeAdjustments(adjustments);
    layer.adjustments = normalized;
    layer.exposure = normalized.exposure;
    layer.temperature = normalized.temperature;
    layer.tint = normalized.tint;
    layer.contrast = normalized.contrast;
    layer.saturation = normalized.saturation;
  }

  private static copyGeometryCategories(
    source: EditorLayer,
    target: EditorLayer,
    selection: LayerParameterSyncSelection
  ): void {
    if (!selection.lens && !selection.perspective && !selection.crop) {
      return;
    }
    const sourceGeometry = source.geometry;
    const nextGeometry: GeometryTransformParameters = target.geometry === undefined
      ? {}
      : LayerParameterSyncService.copyGeometry(target.geometry as GeometryTransformParameters);
    if (selection.lens) {
      nextGeometry.lens = sourceGeometry?.lens === undefined ? undefined : {
        k1: sourceGeometry.lens.k1,
        k2: sourceGeometry.lens.k2,
        k3: sourceGeometry.lens.k3,
        p1: sourceGeometry.lens.p1,
        p2: sourceGeometry.lens.p2
      };
      nextGeometry.chromaticAberration = sourceGeometry?.chromaticAberration === undefined ? undefined : {
        redScale: sourceGeometry.chromaticAberration.redScale,
        blueScale: sourceGeometry.chromaticAberration.blueScale
      };
      nextGeometry.vignette = sourceGeometry?.vignette === undefined ? undefined : {
        amount: sourceGeometry.vignette.amount,
        falloff: sourceGeometry.vignette.falloff
      };
      nextGeometry.lensProfile = sourceGeometry?.lensProfile === undefined ? undefined :
        JSON.parse(JSON.stringify(sourceGeometry.lensProfile)) as LensProfileProvenance;
    }
    if (selection.perspective) {
      nextGeometry.rotationDegrees = sourceGeometry?.rotationDegrees;
      nextGeometry.horizonDegrees = sourceGeometry?.horizonDegrees;
      nextGeometry.verticalPerspective = sourceGeometry?.verticalPerspective;
      nextGeometry.horizontalPerspective = sourceGeometry?.horizontalPerspective;
      nextGeometry.scale = sourceGeometry?.scale;
    }
    if (selection.crop) {
      nextGeometry.crop = sourceGeometry?.crop === undefined ? undefined : {
        left: sourceGeometry.crop.left,
        top: sourceGeometry.crop.top,
        right: sourceGeometry.crop.right,
        bottom: sourceGeometry.crop.bottom
      };
    }
    target.geometry = LayerParameterSyncService.isGeometryEmpty(nextGeometry) ? undefined : nextGeometry;
  }

  private static copyLegacyCrop(source: EditorLayer, target: EditorLayer): void {
    const cropPercent = Math.max(0, Math.min(40, source.cropPercent === undefined ? 0 : source.cropPercent));
    const centerX = target.x + target.width / 2;
    const centerY = target.y + target.height / 2;
    const intrinsicWidth = target.rasterWidth === undefined ? target.width : target.rasterWidth;
    const intrinsicHeight = target.rasterHeight === undefined ? target.height : target.rasterHeight;
    const ratio = 1 - cropPercent / 100;
    target.cropPercent = cropPercent;
    target.width = Math.max(1, Math.round(intrinsicWidth * ratio));
    target.height = Math.max(1, Math.round(intrinsicHeight * ratio));
    target.x = Math.round(centerX - target.width / 2);
    target.y = Math.round(centerY - target.height / 2);
  }

  private static copyCurve(curve: ToneCurvePoint[]): ToneCurvePoint[] {
    const result: ToneCurvePoint[] = [];
    for (let index = 0; index < curve.length; index += 1) {
      result.push({ input: curve[index].input, output: curve[index].output });
    }
    return result;
  }

  private static copyRgbCurves(curves: RgbCurveAdjustments): RgbCurveAdjustments {
    return {
      red: LayerParameterSyncService.copyCurve(curves.red),
      green: LayerParameterSyncService.copyCurve(curves.green),
      blue: LayerParameterSyncService.copyCurve(curves.blue)
    };
  }

  private static copyColorGrading(grading: ColorGradingAdjustments): ColorGradingAdjustments {
    return {
      shadows: {
        hue: grading.shadows.hue,
        saturation: grading.shadows.saturation,
        luminance: grading.shadows.luminance
      },
      midtones: {
        hue: grading.midtones.hue,
        saturation: grading.midtones.saturation,
        luminance: grading.midtones.luminance
      },
      highlights: {
        hue: grading.highlights.hue,
        saturation: grading.highlights.saturation,
        luminance: grading.highlights.luminance
      },
      balance: grading.balance,
      blending: grading.blending
    };
  }

  private static copySelection(selection: LayerParameterSyncSelection): LayerParameterSyncSelection {
    return {
      exposure: selection.exposure,
      whiteBalance: selection.whiteBalance,
      tone: selection.tone,
      color: selection.color,
      toneCurve: selection.toneCurve,
      hsl: selection.hsl,
      landscapeDetail: selection.landscapeDetail,
      lut: selection.lut,
      lens: selection.lens,
      perspective: selection.perspective,
      crop: selection.crop,
      localAdjustments: selection.localAdjustments
    };
  }

  private static isSameSelection(
    left: LayerParameterSyncSelection | undefined,
    right: LayerParameterSyncSelection
  ): boolean {
    return left !== undefined && left.exposure === right.exposure && left.whiteBalance === right.whiteBalance &&
      left.tone === right.tone && left.color === right.color && left.toneCurve === right.toneCurve &&
      left.hsl === right.hsl && left.landscapeDetail === right.landscapeDetail && left.lut === right.lut &&
      left.lens === right.lens && left.perspective === right.perspective && left.crop === right.crop &&
      left.localAdjustments === right.localAdjustments;
  }

  private static copyHsl(hsl: HslAdjustments): HslAdjustments {
    return {
      red: { hue: hsl.red.hue, saturation: hsl.red.saturation, luminance: hsl.red.luminance },
      orange: { hue: hsl.orange.hue, saturation: hsl.orange.saturation, luminance: hsl.orange.luminance },
      yellow: { hue: hsl.yellow.hue, saturation: hsl.yellow.saturation, luminance: hsl.yellow.luminance },
      green: { hue: hsl.green.hue, saturation: hsl.green.saturation, luminance: hsl.green.luminance },
      aqua: { hue: hsl.aqua.hue, saturation: hsl.aqua.saturation, luminance: hsl.aqua.luminance },
      blue: { hue: hsl.blue.hue, saturation: hsl.blue.saturation, luminance: hsl.blue.luminance },
      purple: { hue: hsl.purple.hue, saturation: hsl.purple.saturation, luminance: hsl.purple.luminance },
      magenta: { hue: hsl.magenta.hue, saturation: hsl.magenta.saturation, luminance: hsl.magenta.luminance }
    };
  }

  private static copyGeometry(geometry: GeometryTransformParameters): GeometryTransformParameters {
    return JSON.parse(JSON.stringify(geometry)) as GeometryTransformParameters;
  }

  private static isGeometryEmpty(geometry: GeometryTransformParameters): boolean {
    return geometry.lens === undefined && geometry.chromaticAberration === undefined &&
      geometry.vignette === undefined && geometry.rotationDegrees === undefined &&
      geometry.horizonDegrees === undefined && geometry.verticalPerspective === undefined &&
      geometry.horizontalPerspective === undefined && geometry.scale === undefined && geometry.crop === undefined;
  }

  private static hasSameParent(left: EditorLayer, right: EditorLayer): boolean {
    return (left.parentGroupId === undefined ? '' : left.parentGroupId) ===
      (right.parentGroupId === undefined ? '' : right.parentGroupId);
  }

  private static collectSiblingTargetIds(layers: EditorLayer[], source: EditorLayer): string[] {
    const result: string[] = [];
    for (let index = 0; index < layers.length; index += 1) {
      if (layers[index].id !== source.id && LayerParameterSyncService.hasSameParent(source, layers[index]) &&
        layers[index].type !== GROUP_LAYER_TYPE) {
        result.push(layers[index].id);
      }
    }
    return result;
  }

  private static findLayerIndex(layers: EditorLayer[], layerId: string): number {
    return layers.findIndex((layer: EditorLayer): boolean => layer.id === layerId);
  }
}
