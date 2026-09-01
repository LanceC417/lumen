import {
  LumenAdjustmentControlId,
  LumenEditorAdjustmentValues
} from '../components/LumenEditorAdjustmentPanel';
import { LayerLutSettings } from '../models/CubeLut';
import { EditorLayer, EditorSession } from '../models/EditorSession';
import {
  BrownConradyCorrection,
  GeometryCrop,
  GeometryTransformParameters,
  LateralChromaticAberrationCorrection,
  VignetteCorrection
} from '../models/GeometryContracts';
import { EditorAdjustmentController } from '../services/editor/EditorAdjustmentController';
import { EditorSessionService } from '../services/editor/EditorSessionService';
import { requiresEditorRasterDraft } from '../services/editor/EditorCanvasPresentationMath';
import { normalizePhotographicMasterCurve, samplePhotographicCurve } from '../services/render/PhotographicCurveMath';
import { cropFrameFromMargins, cropMarginsFromFrame, cropOutputSize } from '../models/CropFrameMath';
import { EditorPageQuery } from './EditorPageQuery';
import { EditorChromePageState } from './IndexPageState';

export interface EditorAdjustmentPageBridge {
  chrome: EditorChromePageState;
  getSession: () => EditorSession;
  updateSession: (session: EditorSession, recordHistory?: boolean) => void;
  pushHistory: () => void;
  gateAdvancedAdjustment: () => boolean;
  setLutStrength: (value: number) => void;
  requestFinalPreview: (delay?: number) => void;
  requestInteractivePreview: () => void;
  requestInteractiveGeometryPreview: () => void;
  requestInteractiveDraftPreview: (session: EditorSession, controlId: string,
    baseValue: number, value: number, begin: boolean) => void;
  resetNeutralPreview: (layerId: string, session: EditorSession) => void;
  resetSectionPreview: (layerId: string, session: EditorSession) => boolean;
  selectedNeedsRasterPreview: () => boolean;
}

interface CropSourceSize {
  width: number;
  height: number;
}

/**
 * 调整检查器的命令控制器。
 * 页面只提交稳定控件 ID；锁定检查、权益判断、不可变会话写入和预览调度统一在这里完成。
 */
export class EditorAdjustmentPageController {
  private cachedSession: EditorSession | undefined = undefined;
  private cachedCurveChannel: string = '';
  private cachedHslChannel: string = '';
  private cachedGradingZone: string = '';
  private cachedLutKey: string = '';
  private cachedValues: LumenEditorAdjustmentValues | undefined = undefined;

  requiresRasterDraft(id: LumenAdjustmentControlId): boolean {
    return requiresEditorRasterDraft(id);
  }

  requiresSessionDraft(id: LumenAdjustmentControlId): boolean {
    return this.requiresRasterDraft(id) || id === 'layer-opacity' || id === 'layer-crop';
  }

  previewInteractive(bridge: EditorAdjustmentPageBridge, id: LumenAdjustmentControlId,
    value: number, baseValue: number, begin: boolean): void {
    if (!this.requiresSessionDraft(id)) return;
    const session = bridge.getSession();
    const layerId = session.selectedLayerId;
    if (!this.canEdit(bridge, layerId)) return;
    let draft = session;
    if (id.indexOf('geometry-') === 0) {
      const name = this.geometryName(id);
      if (name === '') return;
      draft = this.setGeometrySession(session, layerId, name, this.geometryStoredValue(id, value));
    } else if (id.indexOf('curve-') === 0 || id.indexOf('hsl-') === 0 || id.indexOf('grading-') === 0) {
      if (!bridge.gateAdvancedAdjustment()) return;
      // 与正式提交共用纯命令；草稿不发布到会话，因此取消、切层和自动保存均看不到中间值。
      if (id.indexOf('curve-') === 0) {
        const input = id === 'curve-shadow' ? 0.25 : id === 'curve-midpoint' ? 0.5 : 0.75;
        draft = EditorAdjustmentController.setCurveControl(session, layerId,
          bridge.chrome.editorCurveChannel, input, value);
      } else if (id.indexOf('hsl-') === 0) {
        draft = EditorAdjustmentController.setHsl(session, layerId,
          bridge.chrome.editorHslChannel, id.substring(4), value);
      } else {
        draft = EditorAdjustmentController.setColorGrading(session, layerId,
          bridge.chrome.editorColorGradingZone, id.substring(8), value);
      }
    } else if (id === 'lut-strength') {
      draft = EditorSessionService.setLayerLutStrength(session, layerId, value / 100);
    } else if (id === 'layer-opacity') {
      draft = EditorSessionService.setLayerOpacity(session, layerId, value / 100);
    } else if (id === 'layer-crop') {
      draft = EditorSessionService.setLayerCropPercent(session, layerId, value);
    } else {
      if ((id === 'texture' || id === 'clarity' || id === 'dehaze' || id === 'sharpening' ||
        id === 'noise-reduction' || id === 'vignette') && !bridge.gateAdvancedAdjustment()) return;
      if (id === 'exposure') draft = EditorSessionService.setLayerExposure(session, layerId, value);
      else if (id === 'brightness') draft = EditorSessionService.setLayerBrightness(session, layerId, value);
      else if (id === 'contrast') draft = EditorSessionService.setLayerContrast(session, layerId, value);
      else if (id === 'highlights') draft = EditorSessionService.setLayerHighlights(session, layerId, value);
      else if (id === 'shadows') draft = EditorSessionService.setLayerShadows(session, layerId, value);
      else if (id === 'whites') draft = EditorSessionService.setLayerWhites(session, layerId, value);
      else if (id === 'blacks') draft = EditorSessionService.setLayerBlacks(session, layerId, value);
      else if (id === 'temperature') draft = EditorSessionService.setLayerTemperature(session, layerId, value);
      else if (id === 'tint') draft = EditorSessionService.setLayerTint(session, layerId, value);
      else if (id === 'saturation') draft = EditorSessionService.setLayerSaturation(session, layerId, value);
      else if (id === 'vibrance') draft = EditorSessionService.setLayerVibrance(session, layerId, value);
      else if (id === 'texture') draft = EditorSessionService.setLayerTexture(session, layerId, value);
      else if (id === 'clarity') draft = EditorSessionService.setLayerClarity(session, layerId, value);
      else if (id === 'dehaze') draft = EditorSessionService.setLayerDehaze(session, layerId, value);
      else if (id === 'sharpening') draft = EditorSessionService.setLayerSharpening(session, layerId, value);
      else if (id === 'noise-reduction') draft = EditorSessionService.setLayerNoiseReduction(session, layerId, value);
      else if (id === 'vignette') draft = EditorSessionService.setLayerVignette(session, layerId, value);
    }
    bridge.requestInteractiveDraftPreview(draft, id, baseValue, value, begin);
  }

  values(bridge: EditorAdjustmentPageBridge, lut?: LayerLutSettings): LumenEditorAdjustmentValues {
    const session = bridge.getSession();
    const lutKey = lut === undefined ? '' : `${lut.lutId}|${lut.fingerprint}|${lut.strength}`;
    if (this.cachedSession === session && this.cachedCurveChannel === bridge.chrome.editorCurveChannel &&
      this.cachedHslChannel === bridge.chrome.editorHslChannel &&
      this.cachedGradingZone === bridge.chrome.editorColorGradingZone && this.cachedLutKey === lutKey &&
      this.cachedValues !== undefined) return this.cachedValues;
    const adjustments = EditorSessionService.getLayerAdjustments(session, session.selectedLayerId);
    const hsl = EditorAdjustmentController.hslChannel(adjustments, bridge.chrome.editorHslChannel);
    const grading = EditorAdjustmentController.gradingZone(
      adjustments, bridge.chrome.editorColorGradingZone
    );
    const geometry = EditorPageQuery.selectedGeometry(session);
    const values: LumenEditorAdjustmentValues = {
      exposure: EditorPageQuery.selectedNumber(session, 'exposure'),
      brightness: EditorPageQuery.selectedNumber(session, 'brightness'),
      contrast: EditorPageQuery.selectedNumber(session, 'contrast'),
      highlights: adjustments.highlights,
      shadows: adjustments.shadows,
      whites: adjustments.whites,
      blacks: adjustments.blacks,
      curveShadow: this.curveOutput(bridge, 0.25) * 100,
      curveMidpoint: this.curveOutput(bridge, 0.5) * 100,
      curveHighlight: this.curveOutput(bridge, 0.75) * 100,
      temperature: EditorPageQuery.selectedNumber(session, 'temperature'),
      tint: EditorPageQuery.selectedNumber(session, 'tint'),
      vibrance: adjustments.vibrance,
      saturation: EditorPageQuery.selectedNumber(session, 'saturation'),
      lutApplied: lut !== undefined,
      lutName: lut === undefined ? '' : lut.name,
      lutStrength: lut === undefined ? 100 : lut.strength * 100,
      hslHue: hsl.hue,
      hslSaturation: hsl.saturation,
      hslLuminance: hsl.luminance,
      gradingHue: grading.hue,
      gradingSaturation: grading.saturation,
      gradingLuminance: grading.luminance,
      gradingBalance: adjustments.colorGrading.balance,
      gradingBlending: adjustments.colorGrading.blending,
      texture: adjustments.texture,
      clarity: adjustments.clarity,
      dehaze: adjustments.dehaze,
      sharpening: adjustments.sharpening,
      noiseReduction: adjustments.noiseReduction,
      vignette: adjustments.vignette,
      glow: EditorPageQuery.selectedNumber(session, 'glow'),
      highlightBloom: EditorPageQuery.selectedNumber(session, 'highlightBloom'),
      gradientSmoothing: EditorPageQuery.selectedNumber(session, 'gradientSmoothing'),
      layerOpacity: EditorPageQuery.selectedOpacityPercent(session),
      geometryK1: geometry.k1,
      geometryK2: geometry.k2,
      geometryK3: geometry.k3,
      geometryP1: geometry.p1,
      geometryP2: geometry.p2,
      // 产品层使用直观单位：色边以相对绿色通道的千分比显示，镜头暗角补偿以百分比显示。
      // 渲染与项目文件仍保留稳定的比例/增益契约。
      geometryRedScale: (geometry.redScale - 1) * 1000,
      geometryBlueScale: (geometry.blueScale - 1) * 1000,
      geometryVignetteAmount: geometry.vignetteAmount * 100,
      geometryVignetteFalloff: geometry.vignetteFalloff,
      geometryHorizon: geometry.horizonDegrees,
      geometryVerticalPerspective: geometry.verticalPerspective * 100,
      geometryHorizontalPerspective: geometry.horizontalPerspective * 100,
      geometryScale: geometry.scale * 100,
      geometryCrop: geometry.cropLeft * 100,
      geometryCropLeft: geometry.cropLeft * 100,
      geometryCropTop: geometry.cropTop * 100,
      geometryCropRight: geometry.cropRight * 100,
      geometryCropBottom: geometry.cropBottom * 100,
      layerCrop: EditorPageQuery.selectedNumber(session, 'cropPercent'),
      layerX: EditorPageQuery.selectedNumber(session, 'x'),
      layerY: EditorPageQuery.selectedNumber(session, 'y'),
      layerScale: EditorPageQuery.selectedNumber(session, 'scalePercent'),
      layerRotation: EditorPageQuery.selectedNumber(session, 'rotation')
    };
    this.cachedSession = session;
    this.cachedCurveChannel = bridge.chrome.editorCurveChannel;
    this.cachedHslChannel = bridge.chrome.editorHslChannel;
    this.cachedGradingZone = bridge.chrome.editorColorGradingZone;
    this.cachedLutKey = lutKey;
    this.cachedValues = values;
    return values;
  }

  curveOutput(bridge: EditorAdjustmentPageBridge, input: number): number {
    const session = bridge.getSession();
    const adjustments = EditorSessionService.getLayerAdjustments(session, session.selectedLayerId);
    if (bridge.chrome.editorCurveChannel === 'master' && adjustments.toneModelVersion === 2) {
      return samplePhotographicCurve(adjustments.toneCurve, input);
    }
    return EditorAdjustmentController.curveOutput(
      EditorAdjustmentController.curvePoints(adjustments, bridge.chrome.editorCurveChannel),
      input
    );
  }

  /** 以当前会话计算约束，不读取过期的 Builder 快照或滑块缓存。 */
  constrainValue(bridge: EditorAdjustmentPageBridge, id: LumenAdjustmentControlId, value: number): number {
    const input = id === 'curve-shadow' ? 0.25 : id === 'curve-midpoint' ? 0.5 :
      id === 'curve-highlight' ? 0.75 : -1;
    if (input < 0) return value;
    const session = bridge.getSession();
    const adjustments = EditorSessionService.getLayerAdjustments(session, session.selectedLayerId);
    return EditorAdjustmentController.constrainCurveControl(
      adjustments, bridge.chrome.editorCurveChannel, input, value
    );
  }

  hasLegacyAdjustments(bridge: EditorAdjustmentPageBridge): boolean {
    const session = bridge.getSession();
    const adjustments = EditorSessionService.getLayerAdjustments(session, session.selectedLayerId);
    return adjustments.toneModelVersion !== 2 || adjustments.spatialModelVersion !== 2 ||
      adjustments.hslModelVersion !== 2;
  }

  /** 仅在用户点按已说明外观变化的入口后迁移；三类处理共用一个可撤销历史节点。 */
  upgradeToneModel(bridge: EditorAdjustmentPageBridge): void {
    const session = bridge.getSession();
    const layerId = session.selectedLayerId;
    if (!this.canEdit(bridge, layerId)) return;
    const adjustments = EditorSessionService.getLayerAdjustments(session, layerId);
    if (adjustments.toneModelVersion === 2 && adjustments.spatialModelVersion === 2 &&
      adjustments.hslModelVersion === 2) return;
    if (adjustments.toneModelVersion !== 2) {
      adjustments.toneCurve = normalizePhotographicMasterCurve(adjustments.toneCurve);
    }
    adjustments.toneModelVersion = 2;
    adjustments.spatialModelVersion = 2;
    adjustments.hslModelVersion = 2;
    bridge.updateSession(EditorSessionService.setLayerAdjustments(session, layerId, adjustments), false);
    bridge.pushHistory();
    bridge.chrome.editorAdjustmentUiNonce += 1;
    bridge.chrome.editorStatusMessage = '当前图层已使用新版光线、色彩与细节调整；可撤销恢复原有外观';
    setTimeout(() => bridge.requestFinalPreview(0), 0);
  }

  apply(bridge: EditorAdjustmentPageBridge, id: LumenAdjustmentControlId, value: number): void {
    const layerId = bridge.getSession().selectedLayerId;
    if (id === 'exposure') this.setBasic(bridge, layerId, 'exposure', value);
    else if (id === 'brightness') this.setBasic(bridge, layerId, 'brightness', value);
    else if (id === 'contrast') this.setBasic(bridge, layerId, 'contrast', value);
    else if (id === 'highlights') this.setAdvanced(bridge, 'highlights', value, '高光');
    else if (id === 'shadows') this.setAdvanced(bridge, 'shadows', value, '阴影');
    else if (id === 'whites') this.setAdvanced(bridge, 'whites', value, '白色色阶');
    else if (id === 'blacks') this.setAdvanced(bridge, 'blacks', value, '黑色色阶');
    else if (id === 'curve-shadow') this.setToneCurve(bridge, 0.25, value);
    else if (id === 'curve-midpoint') this.setToneCurve(bridge, 0.5, value);
    else if (id === 'curve-highlight') this.setToneCurve(bridge, 0.75, value);
    else if (id === 'temperature') this.setBasic(bridge, layerId, 'temperature', value);
    else if (id === 'tint') this.setBasic(bridge, layerId, 'tint', value);
    else if (id === 'vibrance') this.setAdvanced(bridge, 'vibrance', value, '自然饱和度');
    else if (id === 'saturation') this.setBasic(bridge, layerId, 'saturation', value);
    else if (id === 'lut-strength') bridge.setLutStrength(value);
    else if (id === 'hsl-hue') this.setHsl(bridge, 'hue', value);
    else if (id === 'hsl-saturation') this.setHsl(bridge, 'saturation', value);
    else if (id === 'hsl-luminance') this.setHsl(bridge, 'luminance', value);
    else if (id === 'grading-hue') this.setColorGrading(bridge, 'hue', value);
    else if (id === 'grading-saturation') this.setColorGrading(bridge, 'saturation', value);
    else if (id === 'grading-luminance') this.setColorGrading(bridge, 'luminance', value);
    else if (id === 'grading-balance') this.setColorGrading(bridge, 'balance', value);
    else if (id === 'grading-blending') this.setColorGrading(bridge, 'blending', value);
    else if (id === 'texture') this.setAdvanced(bridge, 'texture', value, '纹理');
    else if (id === 'clarity') this.setAdvanced(bridge, 'clarity', value, '清晰度');
    else if (id === 'dehaze') this.setAdvanced(bridge, 'dehaze', value, '去朦胧');
    else if (id === 'sharpening') this.setAdvanced(bridge, 'sharpening', value, '锐化');
    else if (id === 'noise-reduction') this.setAdvanced(bridge, 'noiseReduction', value, '降噪');
    else if (id === 'vignette') this.setAdvanced(bridge, 'vignette', value, '暗角');
    else if (id === 'glow') this.setLayerEffect(bridge, layerId, 'glow', value);
    else if (id === 'highlight-bloom') this.setLayerEffect(bridge, layerId, 'highlightBloom', value);
    else if (id === 'gradient-smoothing') this.setLayerEffect(bridge, layerId, 'gradientSmoothing', value);
    else if (id === 'layer-opacity') this.setBasic(bridge, layerId, 'opacity', value);
    else if (id === 'geometry-k1') this.setGeometry(bridge, 'k1', value, '镜头畸变');
    else if (id === 'geometry-k2') this.setGeometry(bridge, 'k2', value, '边缘畸变微调');
    else if (id === 'geometry-k3') this.setGeometry(bridge, 'k3', value, '边角畸变微调');
    else if (id === 'geometry-p1') this.setGeometry(bridge, 'p1', value, '垂直偏心校正');
    else if (id === 'geometry-p2') this.setGeometry(bridge, 'p2', value, '水平偏心校正');
    else if (id === 'geometry-red-scale')
      this.setGeometry(bridge, 'redScale', this.geometryStoredValue(id, value), '红—青色边偏移');
    else if (id === 'geometry-blue-scale')
      this.setGeometry(bridge, 'blueScale', this.geometryStoredValue(id, value), '蓝—黄色边偏移');
    else if (id === 'geometry-vignette-amount')
      this.setGeometry(bridge, 'vignetteAmount', this.geometryStoredValue(id, value), '镜头暗角补偿');
    else if (id === 'geometry-vignette-falloff') this.setGeometry(bridge, 'vignetteFalloff', value, '亮度补偿过渡');
    else if (id === 'geometry-horizon') this.setGeometry(bridge, 'horizonDegrees', value, '地平线');
    else if (id === 'geometry-vertical-perspective')
      this.setGeometry(bridge, 'verticalPerspective', value / 100, '垂直透视');
    else if (id === 'geometry-horizontal-perspective')
      this.setGeometry(bridge, 'horizontalPerspective', value / 100, '水平透视');
    else if (id === 'geometry-scale') this.setGeometry(bridge, 'scale', value / 100, '校正缩放');
    else if (id === 'geometry-crop') this.setGeometry(bridge, 'crop', value / 100, '对称裁切');
    else if (id === 'geometry-crop-left') this.setGeometry(bridge, 'cropLeft', value / 100, '左边裁切');
    else if (id === 'geometry-crop-top') this.setGeometry(bridge, 'cropTop', value / 100, '上边裁切');
    else if (id === 'geometry-crop-right') this.setGeometry(bridge, 'cropRight', value / 100, '右边裁切');
    else if (id === 'geometry-crop-bottom') this.setGeometry(bridge, 'cropBottom', value / 100, '下边裁切');
    else if (id === 'layer-crop') this.setLayerEffect(bridge, layerId, 'cropPercent', value);
    else if (id === 'layer-x') this.setPosition(bridge, layerId, value,
      EditorPageQuery.selectedNumber(bridge.getSession(), 'y'));
    else if (id === 'layer-y') this.setPosition(bridge, layerId,
      EditorPageQuery.selectedNumber(bridge.getSession(), 'x'), value);
    else if (id === 'layer-scale') this.setBasic(bridge, layerId, 'scale', value);
    else if (id === 'layer-rotation') this.setBasic(bridge, layerId, 'rotation', value);
    if (id === 'geometry-crop-left') bridge.chrome.editorCropLeftPercent = value;
    else if (id === 'geometry-crop-top') bridge.chrome.editorCropTopPercent = value;
    else if (id === 'geometry-crop-right') bridge.chrome.editorCropRightPercent = value;
    else if (id === 'geometry-crop-bottom') bridge.chrome.editorCropBottomPercent = value;
    else if (id === 'layer-rotation') bridge.chrome.editorCropRotationDegrees = value;
  }

  commit(bridge: EditorAdjustmentPageBridge, id: LumenAdjustmentControlId,
    rasterPreviewOnCommit: boolean, previewManagedByGesture: boolean = false): void {
    if (!this.canEdit(bridge, bridge.getSession().selectedLayerId)) return;
    if ((id.indexOf('curve-') === 0 || id.indexOf('hsl-') === 0 || id.indexOf('grading-') === 0 ||
      id === 'texture' || id === 'clarity' || id === 'dehaze' || id === 'sharpening' ||
      id === 'noise-reduction' || id === 'vignette') && !bridge.gateAdvancedAdjustment()) return;
    bridge.pushHistory();
    if (previewManagedByGesture) return;
    if (id !== 'layer-opacity' && (rasterPreviewOnCommit || bridge.selectedNeedsRasterPreview())) {
      // @State 会话在当前输入回调结束后才对 bridge.getSession() 可见；同步请求可能再次渲染旧值。
      setTimeout(() => bridge.requestFinalPreview(), 0);
    }
  }

  requestInteractive(bridge: EditorAdjustmentPageBridge): void {
    if (bridge.selectedNeedsRasterPreview()) bridge.requestInteractivePreview();
  }

  toggleClipToBelow(bridge: EditorAdjustmentPageBridge): void {
    const session = bridge.getSession();
    const layer = EditorPageQuery.layer(session, session.selectedLayerId);
    if (layer === undefined || (!EditorPageQuery.canClipSelectedToBelow(session) && layer.clipToBelow !== true)) {
      bridge.chrome.editorStatusMessage = '剪贴需要同一组内紧邻的可见下方图层';
      return;
    }
    const enabled = layer.clipToBelow !== true;
    bridge.updateSession(EditorSessionService.setLayerClipToBelow(session, layer.id, enabled), false);
    bridge.pushHistory();
    bridge.chrome.editorStatusMessage = enabled
      ? `已剪贴到“${EditorPageQuery.clippingBaseName(bridge.getSession())}”的透明范围`
      : '已取消剪贴关系';
  }

  resetSection(bridge: EditorAdjustmentPageBridge, recordHistory: boolean = true): void {
    const session = bridge.getSession();
    const layerId = session.selectedLayerId;
    if (layerId === '' || EditorPageQuery.layerLocked(session, layerId)) return;
    const section = bridge.chrome.editorAdjustSection;
    const resetSession = EditorAdjustmentController.resetSection(session, layerId, section);
    bridge.updateSession(resetSession, recordHistory);
    if (bridge.chrome.editorAdjustSection === 'geometry') this.syncCropValues(bridge);
    if (section === 'geometry') {
      // 光学重置要么同步撤下旧畸变帧，要么先发布保留其他调整的快速帧；
      // 不再直接排队 2048px 最终渲染。
      const awaitingPreview = bridge.resetSectionPreview(layerId, resetSession);
      bridge.chrome.editorStatusMessage = awaitingPreview
        ? '正在还原光学校正' : '光学与几何已重置';
    } else {
      setTimeout(() => bridge.requestFinalPreview(0), 0);
      bridge.chrome.editorStatusMessage = '当前分组已重置';
    }
  }

  resetAll(bridge: EditorAdjustmentPageBridge): void {
    const session = bridge.getSession();
    const layerId = session.selectedLayerId;
    if (layerId === '' || EditorPageQuery.layerLocked(session, layerId)) return;
    const resetSession = EditorAdjustmentController.resetAll(session, layerId);
    bridge.updateSession(resetSession, true);
    bridge.chrome.editorAdjustmentUiNonce += 1;
    bridge.chrome.editorAdjustmentNeutralResetRevision = bridge.chrome.editorAdjustmentUiNonce;
    // 重置是中性事务，不需要再生成一张“零参数精确帧”。直接以显式的新会话抢占
    // 在途任务并撤下旧帧；同时用独立版本使滑轨缓存显示各参数自己的中性默认值。
    bridge.resetNeutralPreview(layerId, resetSession);
    bridge.chrome.editorStatusMessage = '所有图像调整已恢复为原始值';
  }

  applyCropRatio(bridge: EditorAdjustmentPageBridge, width: number, height: number): void {
    const session = bridge.getSession();
    const layer = EditorPageQuery.layer(session, session.selectedLayerId);
    if (layer === undefined || !this.canEdit(bridge, layer.id)) return;
    const source = this.cropSourceSize(session, layer);
    const sourceWidth = source.width;
    const sourceHeight = source.height;
    const normalizedRotation = Math.abs(Math.round(layer.rotation / 90)) % 2;
    const rotatedWidth = normalizedRotation === 1 ? sourceHeight : sourceWidth;
    const rotatedHeight = normalizedRotation === 1 ? sourceWidth : sourceHeight;
    let left = 0;
    let top = 0;
    let right = 0;
    let bottom = 0;
    if (width > 0 && height > 0) {
      const sourceAspect = rotatedWidth / rotatedHeight;
      const targetAspect = width / height;
      if (sourceAspect > targetAspect) {
        const horizontal = Math.min(0.9, 1 - targetAspect / sourceAspect);
        left = horizontal / 2;
        right = horizontal / 2;
      } else if (sourceAspect < targetAspect) {
        const vertical = Math.min(0.9, 1 - sourceAspect / targetAspect);
        top = vertical / 2;
        bottom = vertical / 2;
      }
    }
    const geometry = EditorSessionService.getLayerGeometry(session, layer.id);
    geometry.crop = { left, top, right, bottom };
    bridge.updateSession(EditorSessionService.setLayerGeometry(session, layer.id, geometry), false);
    bridge.chrome.editorCropLeftPercent = left * 100;
    bridge.chrome.editorCropTopPercent = top * 100;
    bridge.chrome.editorCropRightPercent = right * 100;
    bridge.chrome.editorCropBottomPercent = bottom * 100;
    bridge.chrome.editorCropRotationDegrees = layer.rotation;
    bridge.chrome.editorStatusMessage = width > 0 && height > 0
      ? `已设为 ${width}:${height} 比例` : '已恢复原图比例';
  }

  /** 裁切框松手时一次性写入四边，拖动帧本身只更新 Chrome 轻量状态。 */
  setCropMargins(bridge: EditorAdjustmentPageBridge, left: number, top: number,
    right: number, bottom: number, requestPreview: boolean = false): void {
    const session = bridge.getSession();
    const layer = EditorPageQuery.layer(session, session.selectedLayerId);
    if (layer === undefined || !this.canEdit(bridge, layer.id)) return;
    const margins = cropMarginsFromFrame(cropFrameFromMargins({ left, top, right, bottom }));
    const geometry = EditorSessionService.getLayerGeometry(session, layer.id);
    geometry.crop = {
      left: margins.left,
      top: margins.top,
      right: margins.right,
      bottom: margins.bottom
    };
    bridge.updateSession(EditorSessionService.setLayerGeometry(session, layer.id, geometry), false);
    bridge.chrome.editorCropLeftPercent = margins.left * 100;
    bridge.chrome.editorCropTopPercent = margins.top * 100;
    bridge.chrome.editorCropRightPercent = margins.right * 100;
    bridge.chrome.editorCropBottomPercent = margins.bottom * 100;
    if (requestPreview) bridge.requestInteractiveGeometryPreview();
    bridge.chrome.editorStatusMessage = '已更新裁切范围';
  }

  previewCropMargins(chrome: EditorChromePageState, left: number, top: number,
    right: number, bottom: number): void {
    chrome.editorCropLeftPercent = left * 100;
    chrome.editorCropTopPercent = top * 100;
    chrome.editorCropRightPercent = right * 100;
    chrome.editorCropBottomPercent = bottom * 100;
  }

  commitCropMargins(bridge: EditorAdjustmentPageBridge): void {
    this.setCropMargins(bridge, bridge.chrome.editorCropLeftPercent / 100,
      bridge.chrome.editorCropTopPercent / 100, bridge.chrome.editorCropRightPercent / 100,
      bridge.chrome.editorCropBottomPercent / 100, false);
  }

  /**
   * S0 单照片裁切同时改变文档像素边界。多图层工程仍只裁当前图层，避免一个图层
   * 未经确认就破坏其他图层的画布坐标；后续图层阶段再提供独立“裁切画布”命令。
   */
  syncSinglePhotoDocumentToCrop(bridge: EditorAdjustmentPageBridge): void {
    const session = bridge.getSession();
    const layer = EditorPageQuery.layer(session, session.selectedLayerId);
    if (layer === undefined || layer.assetUri.trim() === '') return;
    let rasterLayerCount = 0;
    for (let index = 0; index < session.document.layers.length; index += 1) {
      if (session.document.layers[index].assetUri.trim() !== '') rasterLayerCount += 1;
    }
    if (rasterLayerCount !== 1) return;
    const geometry = EditorSessionService.getLayerGeometry(session, layer.id);
    const margins = cropMarginsFromFrame(cropFrameFromMargins({
      left: geometry.crop === undefined || geometry.crop.left === undefined ? 0 : geometry.crop.left,
      top: geometry.crop === undefined || geometry.crop.top === undefined ? 0 : geometry.crop.top,
      right: geometry.crop === undefined || geometry.crop.right === undefined ? 0 : geometry.crop.right,
      bottom: geometry.crop === undefined || geometry.crop.bottom === undefined ? 0 : geometry.crop.bottom
    }));
    const source = this.cropSourceSize(session, layer);
    const output = cropOutputSize(source.width, source.height, margins, layer.rotation);
    bridge.updateSession(EditorSessionService.setDocumentDimensions(session, output.width, output.height), false);
  }

  /** 应用或取消都结束模态裁切会话并回到基础调整，不让遮罩继续覆盖已提交结果。 */
  exitCropEditing(bridge: EditorAdjustmentPageBridge): void {
    bridge.chrome.editorDockGroup = 'adjust';
    bridge.chrome.editorAdjustSection = 'tone';
    bridge.chrome.editorDockExpanded = false;
    bridge.chrome.editorInspectorVisible = true;
    bridge.chrome.editorCropAspectRatio = 0;
    bridge.chrome.editorAdjustmentUiNonce += 1;
  }

  syncCropValues(bridge: EditorAdjustmentPageBridge): void {
    const session = bridge.getSession();
    const geometry = EditorSessionService.getLayerGeometry(session, session.selectedLayerId);
    const crop: GeometryCrop = geometry.crop === undefined ? {} : geometry.crop;
    bridge.chrome.editorCropLeftPercent = (crop.left === undefined ? 0 : crop.left) * 100;
    bridge.chrome.editorCropTopPercent = (crop.top === undefined ? 0 : crop.top) * 100;
    bridge.chrome.editorCropRightPercent = (crop.right === undefined ? 0 : crop.right) * 100;
    bridge.chrome.editorCropBottomPercent = (crop.bottom === undefined ? 0 : crop.bottom) * 100;
    bridge.chrome.editorCropRotationDegrees = EditorPageQuery.selectedNumber(session, 'rotation');
  }

  private cropSourceSize(session: EditorSession, layer: EditorLayer): CropSourceSize {
    const imported = session.document.importedAsset;
    if (layer.assetUri === imported.uri && imported.pixelWidth !== undefined && imported.pixelHeight !== undefined &&
      imported.pixelWidth > 0 && imported.pixelHeight > 0) {
      return { width: imported.pixelWidth, height: imported.pixelHeight };
    }
    return {
      width: Math.max(1, layer.rasterWidth === undefined ?
        (session.document.width > 0 ? session.document.width : layer.width) : layer.rasterWidth),
      height: Math.max(1, layer.rasterHeight === undefined ?
        (session.document.height > 0 ? session.document.height : layer.height) : layer.rasterHeight)
    };
  }

  private canEdit(bridge: EditorAdjustmentPageBridge, layerId: string): boolean {
    return layerId !== '' && !EditorPageQuery.layerLocked(bridge.getSession(), layerId);
  }

  private setBasic(bridge: EditorAdjustmentPageBridge, layerId: string,
    name: string, value: number): void {
    const session = bridge.getSession();
    if (!this.canEdit(bridge, layerId)) return;
    if (name === 'exposure') {
      bridge.updateSession(EditorSessionService.setLayerExposure(session, layerId, value), false);
      bridge.chrome.editorStatusMessage = `曝光：${value.toFixed(1)} EV`;
    } else if (name === 'brightness') {
      bridge.updateSession(EditorSessionService.setLayerBrightness(session, layerId, value), false);
      bridge.chrome.editorStatusMessage = `亮度：${Math.round(value)}`;
    } else if (name === 'contrast') {
      bridge.updateSession(EditorSessionService.setLayerContrast(session, layerId, value), false);
      bridge.chrome.editorStatusMessage = `对比度：${Math.round(value)}`;
    } else if (name === 'temperature') {
      bridge.updateSession(EditorSessionService.setLayerTemperature(session, layerId, value), false);
      bridge.chrome.editorStatusMessage = `色温：${Math.round(value)}`;
    } else if (name === 'tint') {
      bridge.updateSession(EditorSessionService.setLayerTint(session, layerId, value), false);
      bridge.chrome.editorStatusMessage = `色调：${Math.round(value)}`;
    } else if (name === 'saturation') {
      bridge.updateSession(EditorSessionService.setLayerSaturation(session, layerId, value), false);
      bridge.chrome.editorStatusMessage = `饱和度：${Math.round(value)}`;
    } else if (name === 'opacity') {
      bridge.updateSession(EditorSessionService.setLayerOpacity(session, layerId, value / 100), false);
      bridge.chrome.editorStatusMessage = `图层透明度：${Math.round(value)}%`;
    } else if (name === 'scale') {
      bridge.updateSession(EditorSessionService.setLayerScale(session, layerId, value / 100), false);
      bridge.chrome.editorStatusMessage = `缩放：${Math.round(value)}%`;
    } else if (name === 'rotation') {
      bridge.updateSession(EditorSessionService.setLayerRotation(session, layerId, value), false);
      bridge.chrome.editorStatusMessage = `旋转：${Math.round(value)}°`;
    }
  }

  private setPosition(bridge: EditorAdjustmentPageBridge, layerId: string, x: number, y: number): void {
    if (!this.canEdit(bridge, layerId)) return;
    bridge.updateSession(EditorSessionService.setLayerPosition(bridge.getSession(), layerId, x, y), false);
    bridge.chrome.editorStatusMessage = `位置：${Math.round(x)}, ${Math.round(y)}`;
  }

  private setAdvanced(bridge: EditorAdjustmentPageBridge, name: string,
    value: number, label: string): void {
    const session = bridge.getSession();
    const layerId = session.selectedLayerId;
    if (!this.canEdit(bridge, layerId)) return;
    if ((name === 'texture' || name === 'clarity' || name === 'dehaze' || name === 'sharpening' ||
      name === 'noiseReduction' || name === 'vignette') && !bridge.gateAdvancedAdjustment()) return;
    let next = session;
    if (name === 'highlights') next = EditorSessionService.setLayerHighlights(session, layerId, value);
    else if (name === 'shadows') next = EditorSessionService.setLayerShadows(session, layerId, value);
    else if (name === 'whites') next = EditorSessionService.setLayerWhites(session, layerId, value);
    else if (name === 'blacks') next = EditorSessionService.setLayerBlacks(session, layerId, value);
    else if (name === 'vibrance') next = EditorSessionService.setLayerVibrance(session, layerId, value);
    else if (name === 'texture') next = EditorSessionService.setLayerTexture(session, layerId, value);
    else if (name === 'clarity') next = EditorSessionService.setLayerClarity(session, layerId, value);
    else if (name === 'dehaze') next = EditorSessionService.setLayerDehaze(session, layerId, value);
    else if (name === 'sharpening') next = EditorSessionService.setLayerSharpening(session, layerId, value);
    else if (name === 'noiseReduction') next = EditorSessionService.setLayerNoiseReduction(session, layerId, value);
    else if (name === 'vignette') next = EditorSessionService.setLayerVignette(session, layerId, value);
    bridge.updateSession(next, false);
    bridge.chrome.editorStatusMessage = `${label}：${Math.round(value)}`;
  }

  private setToneCurve(bridge: EditorAdjustmentPageBridge, input: number, value: number): void {
    const session = bridge.getSession();
    const layerId = session.selectedLayerId;
    if (!this.canEdit(bridge, layerId) || !bridge.gateAdvancedAdjustment()) return;
    bridge.updateSession(EditorAdjustmentController.setCurveControl(
      session, layerId, bridge.chrome.editorCurveChannel, input, value
    ), false);
    bridge.chrome.editorStatusMessage = bridge.chrome.editorCurveChannel === 'master'
      ? '主曲线已更新' : 'RGB 通道曲线已更新';
  }

  private setHsl(bridge: EditorAdjustmentPageBridge, name: string, value: number): void {
    const session = bridge.getSession();
    const layerId = session.selectedLayerId;
    if (!this.canEdit(bridge, layerId) || !bridge.gateAdvancedAdjustment()) return;
    bridge.updateSession(EditorAdjustmentController.setHsl(
      session, layerId, bridge.chrome.editorHslChannel, name, value
    ), false);
    bridge.chrome.editorStatusMessage = 'HSL 已更新';
  }

  private setColorGrading(bridge: EditorAdjustmentPageBridge, name: string, value: number): void {
    const session = bridge.getSession();
    const layerId = session.selectedLayerId;
    if (!this.canEdit(bridge, layerId) || !bridge.gateAdvancedAdjustment()) return;
    bridge.updateSession(EditorAdjustmentController.setColorGrading(
      session, layerId, bridge.chrome.editorColorGradingZone, name, value
    ), false);
    bridge.chrome.editorStatusMessage = '三向色彩分级已更新';
  }

  private setLayerEffect(bridge: EditorAdjustmentPageBridge, layerId: string,
    name: string, value: number): void {
    const session = bridge.getSession();
    if (!this.canEdit(bridge, layerId)) return;
    if (name === 'glow') {
      bridge.updateSession(EditorSessionService.setLayerGlow(session, layerId, value), false);
      bridge.chrome.editorStatusMessage = `Orton 柔光：${Math.round(value)}%`;
    } else if (name === 'highlightBloom') {
      bridge.updateSession(EditorSessionService.setLayerHighlightBloom(session, layerId, value), false);
      bridge.chrome.editorStatusMessage = `高光扩散：${Math.round(value)}%`;
    } else if (name === 'gradientSmoothing') {
      bridge.updateSession(EditorSessionService.setLayerGradientSmoothing(session, layerId, value), false);
      bridge.chrome.editorStatusMessage = `渐变平滑：${Math.round(value)}%`;
    } else if (name === 'cropPercent') {
      bridge.updateSession(EditorSessionService.setLayerCropPercent(session, layerId, value), false);
      bridge.chrome.editorStatusMessage = `边缘裁剪：${Math.round(value)}%`;
    }
  }

  private setGeometry(bridge: EditorAdjustmentPageBridge, name: string,
    value: number, label: string): void {
    const session = bridge.getSession();
    const layerId = session.selectedLayerId;
    if (!this.canEdit(bridge, layerId)) return;
    bridge.updateSession(this.setGeometrySession(session, layerId, name, value), false);
    bridge.chrome.editorStatusMessage = `${label}：${value.toFixed(2)}`;
  }

  private setGeometrySession(session: EditorSession, layerId: string,
    name: string, value: number): EditorSession {
    const geometry: GeometryTransformParameters = EditorSessionService.getLayerGeometry(session, layerId);
    if (name === 'k1' || name === 'k2' || name === 'k3' || name === 'p1' || name === 'p2') {
      const lens: BrownConradyCorrection = geometry.lens === undefined ? {} : geometry.lens;
      if (name === 'k1') lens.k1 = value;
      else if (name === 'k2') lens.k2 = value;
      else if (name === 'k3') lens.k3 = value;
      else if (name === 'p1') lens.p1 = value;
      else lens.p2 = value;
      geometry.lens = lens;
    } else if (name === 'redScale' || name === 'blueScale') {
      const chromatic: LateralChromaticAberrationCorrection = geometry.chromaticAberration === undefined
        ? {} : geometry.chromaticAberration;
      if (name === 'redScale') chromatic.redScale = value;
      else chromatic.blueScale = value;
      geometry.chromaticAberration = chromatic;
    } else if (name === 'vignetteAmount' || name === 'vignetteFalloff') {
      const vignette: VignetteCorrection = geometry.vignette === undefined ? {} : geometry.vignette;
      if (name === 'vignetteAmount') vignette.amount = value;
      else vignette.falloff = value;
      geometry.vignette = vignette;
    } else if (name === 'horizonDegrees') geometry.horizonDegrees = value;
    else if (name === 'verticalPerspective') geometry.verticalPerspective = value;
    else if (name === 'horizontalPerspective') geometry.horizontalPerspective = value;
    else if (name === 'scale') geometry.scale = value;
    else if (name === 'crop') geometry.crop = { left: value, top: value, right: value, bottom: value };
    else if (name === 'cropLeft' || name === 'cropTop' || name === 'cropRight' || name === 'cropBottom') {
      const crop: GeometryCrop = geometry.crop === undefined ? {} : geometry.crop;
      if (name === 'cropLeft') crop.left = value;
      else if (name === 'cropTop') crop.top = value;
      else if (name === 'cropRight') crop.right = value;
      else crop.bottom = value;
      geometry.crop = crop;
    }
    return EditorSessionService.setLayerGeometry(session, layerId, geometry);
  }

  private geometryName(id: LumenAdjustmentControlId): string {
    if (id === 'geometry-k1') return 'k1';
    if (id === 'geometry-k2') return 'k2';
    if (id === 'geometry-k3') return 'k3';
    if (id === 'geometry-p1') return 'p1';
    if (id === 'geometry-p2') return 'p2';
    if (id === 'geometry-red-scale') return 'redScale';
    if (id === 'geometry-blue-scale') return 'blueScale';
    if (id === 'geometry-vignette-amount') return 'vignetteAmount';
    if (id === 'geometry-vignette-falloff') return 'vignetteFalloff';
    if (id === 'geometry-horizon') return 'horizonDegrees';
    if (id === 'geometry-vertical-perspective') return 'verticalPerspective';
    if (id === 'geometry-horizontal-perspective') return 'horizontalPerspective';
    if (id === 'geometry-scale') return 'scale';
    return '';
  }

  private geometryStoredValue(id: LumenAdjustmentControlId, value: number): number {
    if (id === 'geometry-red-scale' || id === 'geometry-blue-scale') return 1 + value / 1000;
    if (id === 'geometry-vignette-amount') return value / 100;
    if (id === 'geometry-vertical-perspective' || id === 'geometry-horizontal-perspective' ||
      id === 'geometry-scale') return value / 100;
    return value;
  }
}
