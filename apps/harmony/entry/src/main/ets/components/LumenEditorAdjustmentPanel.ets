import { lumenText } from '../constants/LumenI18n';
import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';

/** 调色检查器向页面提交的稳定动作标识；页面仍是项目文档的唯一写入者。 */
export type LumenAdjustmentControlId =
  'exposure' | 'brightness' | 'contrast' | 'highlights' | 'shadows' | 'whites' | 'blacks' |
  'curve-shadow' | 'curve-midpoint' | 'curve-highlight' |
  'temperature' | 'tint' | 'vibrance' | 'saturation' | 'lut-strength' |
  'hsl-hue' | 'hsl-saturation' | 'hsl-luminance' |
  'grading-hue' | 'grading-saturation' | 'grading-luminance' | 'grading-balance' | 'grading-blending' |
  'texture' | 'clarity' | 'dehaze' | 'sharpening' | 'noise-reduction' | 'vignette' |
  'glow' | 'highlight-bloom' | 'gradient-smoothing' | 'layer-opacity' |
  'geometry-k1' | 'geometry-k2' | 'geometry-k3' | 'geometry-p1' | 'geometry-p2' |
  'geometry-red-scale' | 'geometry-blue-scale' | 'geometry-vignette-amount' |
  'geometry-vignette-falloff' | 'geometry-horizon' | 'geometry-vertical-perspective' |
  'geometry-horizontal-perspective' | 'geometry-scale' | 'geometry-crop' |
  'geometry-crop-left' | 'geometry-crop-top' | 'geometry-crop-right' | 'geometry-crop-bottom' |
  'layer-crop' | 'layer-x' | 'layer-y' | 'layer-scale' | 'layer-rotation';

/**
 * 检查器只消费已经归一化的显示值，不持有 EditorSession，也不直接调用任何渲染服务。
 * 新人增加滑轨时应同时补充上方动作 ID、这里的值以及 Index 中的动作分发，三处由类型检查约束。
 */
export interface LumenEditorAdjustmentValues {
  exposure: number;
  brightness: number;
  contrast: number;
  highlights: number;
  shadows: number;
  whites: number;
  blacks: number;
  curveShadow: number;
  curveMidpoint: number;
  curveHighlight: number;
  temperature: number;
  tint: number;
  vibrance: number;
  saturation: number;
  lutApplied: boolean;
  lutName: string;
  lutStrength: number;
  hslHue: number;
  hslSaturation: number;
  hslLuminance: number;
  gradingHue: number;
  gradingSaturation: number;
  gradingLuminance: number;
  gradingBalance: number;
  gradingBlending: number;
  texture: number;
  clarity: number;
  dehaze: number;
  sharpening: number;
  noiseReduction: number;
  vignette: number;
  glow: number;
  highlightBloom: number;
  gradientSmoothing: number;
  layerOpacity: number;
  geometryK1: number;
  geometryK2: number;
  geometryK3: number;
  geometryP1: number;
  geometryP2: number;
  geometryRedScale: number;
  geometryBlueScale: number;
  geometryVignetteAmount: number;
  geometryVignetteFalloff: number;
  geometryHorizon: number;
  geometryVerticalPerspective: number;
  geometryHorizontalPerspective: number;
  geometryScale: number;
  geometryCrop: number;
  geometryCropLeft: number;
  geometryCropTop: number;
  geometryCropRight: number;
  geometryCropBottom: number;
  layerCrop: number;
  layerX: number;
  layerY: number;
  layerScale: number;
  layerRotation: number;
}

const EMPTY_VALUES: LumenEditorAdjustmentValues = {
  exposure: 0, brightness: 0, contrast: 0, highlights: 0, shadows: 0, whites: 0, blacks: 0,
  curveShadow: 25, curveMidpoint: 50, curveHighlight: 75,
  temperature: 0, tint: 0, vibrance: 0, saturation: 0,
  lutApplied: false, lutName: '', lutStrength: 100,
  hslHue: 0, hslSaturation: 0, hslLuminance: 0,
  gradingHue: 0, gradingSaturation: 0, gradingLuminance: 0, gradingBalance: 0, gradingBlending: 50,
  texture: 0, clarity: 0, dehaze: 0, sharpening: 0, noiseReduction: 0, vignette: 0,
  glow: 0, highlightBloom: 0, gradientSmoothing: 0, layerOpacity: 100,
  geometryK1: 0, geometryK2: 0, geometryK3: 0, geometryP1: 0, geometryP2: 0,
  // 色边滑轨显示的是相对绿色通道的千分比偏移，中性值为 0；存储层仍使用 1.0 比例。
  geometryRedScale: 0, geometryBlueScale: 0, geometryVignetteAmount: 0, geometryVignetteFalloff: 2,
  geometryHorizon: 0, geometryVerticalPerspective: 0, geometryHorizontalPerspective: 0,
  geometryScale: 100, geometryCrop: 0,
  geometryCropLeft: 0, geometryCropTop: 0, geometryCropRight: 0, geometryCropBottom: 0,
  layerCrop: 0, layerX: 0, layerY: 0, layerScale: 100, layerRotation: 0
};

@Component
export struct LumenEditorAdjustmentPanel {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop section: string = 'tone';
  @Prop curveChannel: string = 'master';
  @Prop toneModelVersion: number = 2;
  @Prop hasLegacyAdjustments: boolean = false;
  @Prop showProjectColorMigration: boolean = false;
  @Prop hslChannel: string = 'blue';
  @Prop gradingZone: string = 'midtones';
  @Prop locked: boolean = false;
  @Prop isAdjustmentLayer: boolean = false;
  @Prop available: boolean = true;
  @Prop basicOnly: boolean = false;
  @Prop valueRevision: number = 0;
  @Prop externalValueRevision: number = 0;
  @Prop neutralResetRevision: number = -1;
  // 裁切面板使用独立标量，避免部分 ArkUI 设备不观察 values 嵌套对象字段变化。
  @Prop cropLeftValue: number = 0;
  @Prop cropTopValue: number = 0;
  @Prop cropRightValue: number = 0;
  @Prop cropBottomValue: number = 0;
  @Prop cropRotationValue: number = 0;
  @Prop cropAspectRatioValue: number = 0;
  @Prop histogramBins: number[] = [];
  @Prop histogramRedBins: number[] = [];
  @Prop histogramGreenBins: number[] = [];
  @Prop histogramBlueBins: number[] = [];
  @Prop histogramRedMean: number = 0;
  @Prop histogramGreenMean: number = 0;
  @Prop histogramBlueMean: number = 0;
  @Prop histogramBusy: boolean = false;
  @Prop shadowClippingRatio: number = 0;
  @Prop highlightClippingRatio: number = 0;
  @Prop showShadowClippingWarning: boolean = false;
  @Prop showHighlightClippingWarning: boolean = false;
  @Prop previewUnadjusted: boolean = false;
  @Prop clipEnabled: boolean = false;
  @Prop clipBaseName: string = '无可用下方图层';
  @Prop canClip: boolean = false;
  @Prop blendModeLabel: string = '正常';
  // ArkUI 不会稳定观察普通 values 对象的内部字段。基础滑轨改用独立标量
  // @Prop，否则从色温切到色调时，上一个滑轨会回显初次构建时的旧值。
  @Prop exposureValue: number = 0;
  @Prop brightnessValue: number = 0;
  @Prop contrastValue: number = 0;
  @Prop highlightsValue: number = 0;
  @Prop shadowsValue: number = 0;
  @Prop whitesValue: number = 0;
  @Prop blacksValue: number = 0;
  @Prop temperatureValue: number = 0;
  @Prop tintValue: number = 0;
  @Prop vibranceValue: number = 0;
  @Prop saturationValue: number = 0;
  // 细节与光学同样使用独立标量。MatePad API 23 不保证观察 @Prop 对象内部字段，
  // 若继续从 values 取值，Builder 会把滑轨冻结在首次构建值。
  @Prop textureValue: number = 0;
  @Prop clarityValue: number = 0;
  @Prop dehazeValue: number = 0;
  @Prop sharpeningValue: number = 0;
  @Prop noiseReductionValue: number = 0;
  @Prop vignetteValue: number = 0;
  @Prop glowValue: number = 0;
  @Prop highlightBloomValue: number = 0;
  @Prop gradientSmoothingValue: number = 0;
  @Prop geometryK1Value: number = 0;
  @Prop geometryK2Value: number = 0;
  @Prop geometryK3Value: number = 0;
  @Prop geometryP1Value: number = 0;
  @Prop geometryP2Value: number = 0;
  @Prop geometryRedScaleValue: number = 0;
  @Prop geometryBlueScaleValue: number = 0;
  @Prop geometryVignetteAmountValue: number = 0;
  @Prop geometryVignetteFalloffValue: number = 2;
  @Prop geometryHorizonValue: number = 0;
  @Prop geometryVerticalPerspectiveValue: number = 0;
  @Prop geometryHorizontalPerspectiveValue: number = 0;
  @Prop geometryScaleValue: number = 100;
  @Prop layerXValue: number = 0;
  @Prop layerYValue: number = 0;
  @Prop layerScaleValue: number = 100;
  @Prop layerRotationValue: number = 0;
  @Prop values: LumenEditorAdjustmentValues = EMPTY_VALUES;
  @State private liveControlId: string = '';
  @State private liveControlValue: number = 0;
  @State private liveExternalRevision: number = 0;
  // @Builder 的 number 形参是构建时快照。保留本轮已提交的每个控件值，
  // 使用户从色温切到色调时不会回退到面板初次构建的 0。
  @State private localControlIds: string[] = [];
  @State private localControlValues: number[] = [];
  @State private localValuesRevision: number = 0;
  @State private exactControlId: string = '';
  @State private exactControlText: string = '';
  @State private exactExternalRevision: number = -1;
  @State private exactValueHint: string = '';
  // 部分 API 23 设备点按 Slider 会连续发送 Click 与 End；同值只允许提交一个历史节点。
  @State private lastCommittedControlId: string = '';
  @State private lastCommittedControlValue: number = 0;
  @State private lastCommittedExternalRevision: number = -1;
  @State private activeGestureControlId: string = '';
  @State private activeGestureBaseValue: number = 0;
  @State private activeGestureExternalRevision: number = -1;
  @State private advancedOpticsExpanded: boolean = false;
  // 不参与布局；只证明无 Begin 的 Moving 确实来自当前按下的 Slider，而不是切层后的迟到事件。
  private touchArmedControlId: string = '';
  onSelectSection: (section: string) => void = (_section: string): void => {};
  onSelectCurveChannel: (channel: string) => void = (_channel: string): void => {};
  onSelectHslChannel: (channel: string) => void = (_channel: string): void => {};
  onSelectGradingZone: (zone: string) => void = (_zone: string): void => {};
  onValueChange: (id: LumenAdjustmentControlId, value: number) => void =
    (_id: LumenAdjustmentControlId, _value: number): void => {};
  onConstrainValue: (id: LumenAdjustmentControlId, value: number) => number =
    (_id: LumenAdjustmentControlId, value: number): number => value;
  onUpgradeToneModel: () => void = (): void => {};
  onOpenProjectColorMigration: () => void = (): void => {};
  onLiveValueChange: (id: LumenAdjustmentControlId, value: number,
    baseValue: number, begin: boolean) => void =
    (_id: LumenAdjustmentControlId, _value: number, _baseValue: number, _begin: boolean): void => {};
  onCommit: (id: LumenAdjustmentControlId, rasterPreviewOnCommit: boolean) => void =
    (_id: LumenAdjustmentControlId, _rasterPreviewOnCommit: boolean): void => {};
  onInteractivePreview: () => void = (): void => {};
  onFinishLivePreview: () => void = (): void => {};
  onPreviewUnadjusted: (visible: boolean) => void = (_visible: boolean): void => {};
  onToggleShadowClippingWarning: () => void = (): void => {};
  onToggleHighlightClippingWarning: () => void = (): void => {};
  onOpenLut: () => void = (): void => {};
  onClearLut: () => void = (): void => {};
  onToggleClip: () => void = (): void => {};
  onCycleBlendMode: () => void = (): void => {};
  onResetSection: () => void = (): void => {};
  onResetAll: () => void = (): void => {};
  onApplyCropRatio: (width: number, height: number) => void =
    (_width: number, _height: number): void => {};
  onSetCropFree: () => void = (): void => {};
  onApplyCrop: () => void = (): void => {};
  onCancelCrop: () => void = (): void => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  private formattedValue(id: LumenAdjustmentControlId, value: number,
    decimals: number, suffix: string, resetValue: number): string {
    // valueRevision 是独立标量，用于让 ArkUI 在嵌套 values 对象更新时重新投影数值标签。
    // 部分设备会让 Slider 自身先移动，但不会仅因 @Prop 对象内部字段改变而刷新旁边 Text。
    if (this.valueRevision < 0) return '';
    const displayed = this.cachedControlValue(id, value, resetValue);
    return `${displayed.toFixed(decimals)}${suffix}`;
  }

  private beginExactEdit(id: LumenAdjustmentControlId, value: number, decimals: number,
    resetValue: number): void {
    if (this.locked) return;
    const displayed = this.cachedControlValue(id, value, resetValue);
    this.exactControlId = id;
    this.exactControlText = displayed.toFixed(decimals);
    this.exactExternalRevision = this.externalValueRevision;
    this.exactValueHint = '';
  }

  private displayedSliderValue(id: LumenAdjustmentControlId, value: number, resetValue: number): number {
    return this.cachedControlValue(id, value, resetValue);
  }

  private cachedControlValue(id: LumenAdjustmentControlId, fallback: number, resetValue: number): number {
    if (this.liveControlId === id && this.liveExternalRevision === this.externalValueRevision) {
      return this.liveControlValue;
    }
    if (this.localValuesRevision === this.externalValueRevision) {
      const index = this.localControlIds.indexOf(id);
      if (index >= 0 && index < this.localControlValues.length) return this.localControlValues[index];
    }
    // 重置事务不能依赖父级 @Prop 对象在同一帧完成重投影。版本匹配时直接显示该控件
    // 声明的中性值；用户随后编辑的本地值仍优先于这里。
    if (this.neutralResetRevision === this.externalValueRevision) return resetValue;
    // API 23 会把 @Builder 的 number 形参保留为首次构建快照。历史跳转、撤销和重做时，
    // 必须从组件当前 @Prop 重新取值，不能再返回已经冻结的 fallback。
    return this.externalControlValue(id, fallback);
  }

  private externalControlValue(id: LumenAdjustmentControlId, fallback: number): number {
    if (id === 'exposure') return this.exposureValue;
    if (id === 'brightness') return this.brightnessValue;
    if (id === 'contrast') return this.contrastValue;
    if (id === 'highlights') return this.highlightsValue;
    if (id === 'shadows') return this.shadowsValue;
    if (id === 'whites') return this.whitesValue;
    if (id === 'blacks') return this.blacksValue;
    if (id === 'temperature') return this.temperatureValue;
    if (id === 'tint') return this.tintValue;
    if (id === 'vibrance') return this.vibranceValue;
    if (id === 'saturation') return this.saturationValue;
    if (id === 'curve-shadow') return this.values.curveShadow;
    if (id === 'curve-midpoint') return this.values.curveMidpoint;
    if (id === 'curve-highlight') return this.values.curveHighlight;
    if (id === 'lut-strength') return this.values.lutStrength;
    if (id === 'hsl-hue') return this.values.hslHue;
    if (id === 'hsl-saturation') return this.values.hslSaturation;
    if (id === 'hsl-luminance') return this.values.hslLuminance;
    if (id === 'grading-hue') return this.values.gradingHue;
    if (id === 'grading-saturation') return this.values.gradingSaturation;
    if (id === 'grading-luminance') return this.values.gradingLuminance;
    if (id === 'grading-balance') return this.values.gradingBalance;
    if (id === 'grading-blending') return this.values.gradingBlending;
    if (id === 'texture') return this.textureValue;
    if (id === 'clarity') return this.clarityValue;
    if (id === 'dehaze') return this.dehazeValue;
    if (id === 'sharpening') return this.sharpeningValue;
    if (id === 'noise-reduction') return this.noiseReductionValue;
    if (id === 'vignette') return this.vignetteValue;
    if (id === 'glow') return this.glowValue;
    if (id === 'highlight-bloom') return this.highlightBloomValue;
    if (id === 'gradient-smoothing') return this.gradientSmoothingValue;
    if (id === 'layer-opacity') return this.values.layerOpacity;
    if (id === 'geometry-k1') return this.geometryK1Value;
    if (id === 'geometry-k2') return this.geometryK2Value;
    if (id === 'geometry-k3') return this.geometryK3Value;
    if (id === 'geometry-p1') return this.geometryP1Value;
    if (id === 'geometry-p2') return this.geometryP2Value;
    if (id === 'geometry-red-scale') return this.geometryRedScaleValue;
    if (id === 'geometry-blue-scale') return this.geometryBlueScaleValue;
    if (id === 'geometry-vignette-amount') return this.geometryVignetteAmountValue;
    if (id === 'geometry-vignette-falloff') return this.geometryVignetteFalloffValue;
    if (id === 'geometry-horizon') return this.geometryHorizonValue;
    if (id === 'geometry-vertical-perspective') return this.geometryVerticalPerspectiveValue;
    if (id === 'geometry-horizontal-perspective') return this.geometryHorizontalPerspectiveValue;
    if (id === 'geometry-scale') return this.geometryScaleValue;
    if (id === 'geometry-crop') return this.values.geometryCrop;
    if (id === 'geometry-crop-left') return this.cropLeftValue;
    if (id === 'geometry-crop-top') return this.cropTopValue;
    if (id === 'geometry-crop-right') return this.cropRightValue;
    if (id === 'geometry-crop-bottom') return this.cropBottomValue;
    if (id === 'layer-crop') return this.values.layerCrop;
    if (id === 'layer-x') return this.layerXValue;
    if (id === 'layer-y') return this.layerYValue;
    if (id === 'layer-scale') return this.layerScaleValue;
    if (id === 'layer-rotation') return this.basicOnly ? this.cropRotationValue : this.layerRotationValue;
    return fallback;
  }

  private supportsDeferredLive(id: LumenAdjustmentControlId): boolean {
    return id === 'exposure' || id === 'brightness' || id === 'contrast' ||
      id === 'highlights' || id === 'shadows' || id === 'whites' || id === 'blacks' ||
      id === 'temperature' || id === 'tint' || id === 'vibrance' || id === 'saturation' ||
      id === 'texture' || id === 'clarity' || id === 'dehaze' || id === 'sharpening' ||
      id === 'noise-reduction' || id === 'vignette' || id === 'glow' ||
      id === 'highlight-bloom' || id === 'gradient-smoothing' || id.indexOf('geometry-') === 0 ||
      id.indexOf('curve-') === 0 || id.indexOf('hsl-') === 0 || id.indexOf('grading-') === 0 ||
      id === 'lut-strength' || id === 'layer-opacity' || id === 'layer-crop' ||
      id === 'layer-x' || id === 'layer-y' || id === 'layer-scale' || id === 'layer-rotation';
  }

  private acceptControlCommit(id: LumenAdjustmentControlId, value: number): boolean {
    if (this.lastCommittedExternalRevision === this.externalValueRevision &&
      this.lastCommittedControlId === id && Math.abs(this.lastCommittedControlValue - value) < 0.000001) {
      return false;
    }
    this.lastCommittedControlId = id;
    this.lastCommittedControlValue = value;
    this.lastCommittedExternalRevision = this.externalValueRevision;
    return true;
  }

  private handleSliderChange(id: LumenAdjustmentControlId, requestedValue: number, baseValue: number,
    mode: SliderChangeMode, rasterPreviewOnCommit: boolean, interactiveRasterPreview: boolean): void {
    if (this.locked) {
      if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
        this.activeGestureControlId = '';
        this.liveControlId = '';
        this.onFinishLivePreview();
      }
      return;
    }
    // API 24 在 SLIDE_AND_CLICK_UP 下可能直接从 Moving 开始、直到松手才补发 Click。
    // 首个无主 Moving 必须被视为隐式 Begin，否则滑块虽然跟手，画面却会等到松手后才变化。
    const implicitBegin = mode === SliderChangeMode.Moving && this.activeGestureControlId === '' &&
      this.touchArmedControlId === id;
    // 已被其它控件接管、上下文已经切换或重复到达的 End 仍需丢弃，避免迟到事件写错图层。
    if (mode !== SliderChangeMode.Begin && mode !== SliderChangeMode.Click && !implicitBegin &&
      (this.activeGestureControlId !== id || this.activeGestureExternalRevision !== this.externalValueRevision)) {
      if (mode === SliderChangeMode.End && this.activeGestureControlId === id) {
        this.activeGestureControlId = '';
        this.liveControlId = '';
        this.onFinishLivePreview();
      }
      return;
    }
    const nextValue = this.onConstrainValue(id, requestedValue);
    if (mode === SliderChangeMode.Begin || implicitBegin) {
      // 去重只保留本次手势的完成回调，不得永久禁用曾经提交过的目标值。
      this.lastCommittedControlId = '';
    }
    if (mode === SliderChangeMode.Begin || mode === SliderChangeMode.Click || implicitBegin) {
      this.activeGestureControlId = id;
      this.activeGestureBaseValue = baseValue;
      this.activeGestureExternalRevision = this.externalValueRevision;
    }
    const gestureBase = mode !== SliderChangeMode.Click && this.activeGestureControlId === id ?
      this.activeGestureBaseValue : baseValue;
    this.publishLiveValue(id, nextValue);
    const completed = mode === SliderChangeMode.End || mode === SliderChangeMode.Click;
    const changed = Math.abs(nextValue - gestureBase) >= 0.000001;
    const accepted = completed && changed && this.acceptControlCommit(id, nextValue);
    if (accepted) {
      this.rememberControlValue(id, nextValue);
    }
    if (!this.supportsDeferredLive(id)) {
      // 这些控件的 Moving 已写入会话；拖回起点也要恢复真实参数，不能仅让滑块回零。
      const restoreStart = mode === SliderChangeMode.End && !changed;
      if (!completed || accepted || restoreStart) this.onValueChange(id, nextValue);
      if (accepted) {
        this.onCommit(id, rasterPreviewOnCommit);
      } else if ((!completed || restoreStart) && interactiveRasterPreview && rasterPreviewOnCommit) {
        this.onInteractivePreview();
      }
    } else if (accepted) {
      // Click 没有独立 Begin 回调，先建立一次轻量交互现场；End 则沿用拖动开始时的基线。
      if (mode === SliderChangeMode.Click) this.onLiveValueChange(id, nextValue, gestureBase, true);
      this.onValueChange(id, nextValue);
      this.onCommit(id, rasterPreviewOnCommit);
    } else if (!completed) {
      this.onLiveValueChange(id, nextValue, gestureBase, mode === SliderChangeMode.Begin || implicitBegin);
    } else {
      // 拖回起点也要结束草稿，但不能生成一条未改变参数的历史记录。
      this.onFinishLivePreview();
    }
    if (completed && this.activeGestureControlId === id) {
      this.activeGestureControlId = '';
      this.activeGestureBaseValue = nextValue;
    }
  }

  private commitExactEdit(label: string, id: LumenAdjustmentControlId, minimum: number,
    maximum: number, step: number, decimals: number, baseValue: number,
    rasterPreviewOnCommit: boolean): void {
    if (this.exactControlId !== id || this.locked) return;
    // 失焦可能晚于图层或色段切换；输入框属于打开时的上下文，不能提交给新的目标。
    if (this.exactExternalRevision >= 0 && this.exactExternalRevision !== this.externalValueRevision) {
      this.exactControlId = '';
      this.exactControlText = '';
      return;
    }
    const parsed = Number(this.exactControlText.trim());
    if (!Number.isFinite(parsed) || this.exactControlText.trim() === '') {
      this.exactValueHint = `${label}：请输入有效数值`;
      this.exactControlId = '';
      return;
    }
    const bounded = Math.max(minimum, Math.min(maximum, parsed));
    const snapped = step > 0 ? minimum + Math.round((bounded - minimum) / step) * step : bounded;
    const nextValue = this.onConstrainValue(id, Number(snapped.toFixed(decimals)));
    // 数值输入是独立命令，不能继承上一次 Slider 的 Click/End 去重记录。
    this.activeGestureControlId = '';
    this.lastCommittedControlId = '';
    this.publishLiveValue(id, nextValue);
    this.rememberControlValue(id, nextValue);
    if (this.supportsDeferredLive(id)) this.onLiveValueChange(id, nextValue, baseValue, true);
    this.onValueChange(id, nextValue);
    this.onCommit(id, rasterPreviewOnCommit);
    this.exactValueHint = Math.abs(parsed - nextValue) > 0.000001
      ? `${label}已限制到 ${nextValue.toFixed(decimals)}` : '';
    this.exactControlId = '';
    this.exactControlText = '';
  }

  private resetControl(id: LumenAdjustmentControlId, currentValue: number, resetValue: number,
    rasterPreviewOnCommit: boolean): void {
    if (this.locked) return;
    const nextValue = this.onConstrainValue(id, resetValue);
    this.activeGestureControlId = '';
    this.lastCommittedControlId = '';
    this.publishLiveValue(id, nextValue);
    this.rememberControlValue(id, nextValue);
    if (this.supportsDeferredLive(id)) this.onLiveValueChange(id, nextValue, currentValue, true);
    this.onValueChange(id, nextValue);
    this.onCommit(id, rasterPreviewOnCommit);
    this.exactValueHint = Math.abs(nextValue - resetValue) > 0.000001
      ? '已恢复至相邻曲线节点允许的范围；重置本组可恢复完整直线' : '已重置当前参数';
  }

  private resetAllControls(): void {
    this.exactControlId = '';
    this.exactControlText = '';
    this.exactValueHint = '';
    this.onResetAll();
  }

  private publishLiveValue(id: LumenAdjustmentControlId, value: number): void {
    this.liveControlId = id;
    this.liveControlValue = value;
    this.liveExternalRevision = this.externalValueRevision;
  }

  /** 只在 End / Click 记忆已提交值；Moving 期间改数组会重建同级 Slider 并导致触点串轨。 */
  private rememberControlValue(id: LumenAdjustmentControlId, value: number): void {
    let ids: string[] = this.localValuesRevision === this.externalValueRevision ? this.localControlIds.slice() : [];
    let values: number[] = this.localValuesRevision === this.externalValueRevision ?
      this.localControlValues.slice() : [];
    const index = ids.indexOf(id);
    if (index < 0) {
      ids.push(id);
      values.push(value);
    } else {
      values[index] = value;
    }
    this.localControlIds = ids;
    this.localControlValues = values;
    this.localValuesRevision = this.externalValueRevision;
  }

  /** 相邻区间做轻量平滑，视觉上形成连续的亮度山形，而不是相互割裂的柱子。 */
  private smoothedHistogramBins(sourceBins: number[]): number[] {
    const result: number[] = [];
    for (let index = 0; index < sourceBins.length; index += 1) {
      const previous = index > 0 ? sourceBins[index - 1] : sourceBins[index];
      const current = sourceBins[index];
      const next = index + 1 < sourceBins.length ? sourceBins[index + 1] : current;
      result.push(Math.max(0, Math.min(1, previous * 0.22 + current * 0.56 + next * 0.22)));
    }
    return result;
  }

  private histogramSilhouettePath(sourceBins: number[]): string {
    const bins = this.smoothedHistogramBins(sourceBins);
    if (bins.length === 0) return '';
    const width = this.getUIContext().vp2px(280);
    const height = this.getUIContext().vp2px(94);
    const topInset = this.getUIContext().vp2px(3);
    const usableHeight = height - this.getUIContext().vp2px(8);
    let path = `M 0 ${height}`;
    for (let index = 0; index < bins.length; index += 1) {
      const x = bins.length === 1 ? width / 2 : index * width / (bins.length - 1);
      const y = height - topInset - bins[index] * usableHeight;
      path += ` L ${x.toFixed(2)} ${y.toFixed(2)}`;
    }
    return `${path} L ${width} ${height} Z`;
  }

  private histogramGridPath(): string {
    const width = this.getUIContext().vp2px(280);
    const height = this.getUIContext().vp2px(94);
    return `M ${width * 0.25} 0 L ${width * 0.25} ${height} ` +
      `M ${width * 0.5} 0 L ${width * 0.5} ${height} ` +
      `M ${width * 0.75} 0 L ${width * 0.75} ${height}`;
  }

  @Builder
  private sectionTab(label: string, value: string) {
    Button(lumenText(label, this.language))
      .layoutWeight(1)
      .height(48)
      .fontSize(LUMEN_METRICS.fontSm)
      .fontColor(this.section === value ? this.tokens().iconActive : this.tokens().textTertiary)
      .borderRadius(10)
      .backgroundColor(this.section === value ? this.tokens().layerRowActive : Color.Transparent)
      .onClick(() => {
        this.liveControlId = '';
        this.onSelectSection(value);
      })
  }

  @Builder
  private choiceButton(label: string, value: string, selected: string,
    action: (value: string) => void, weighted: boolean = true) {
    Button(lumenText(label, this.language))
      .layoutWeight(weighted ? 1 : 0)
      .height(30)
      .padding({ left: weighted ? 0 : 10, right: weighted ? 0 : 10 })
      .fontSize(LUMEN_METRICS.fontXs)
      .fontColor(selected === value ? this.tokens().accentText : this.tokens().textSecondary)
      .borderRadius(9)
      .backgroundColor(selected === value ? this.tokens().accent : this.tokens().control)
      .onClick(() => action(value))
  }

  /**
   * Slider 的 Change 阶段只更新会话；End/Click 才建立历史快照并启动高质量预览。
   * 对曲线、HSL、LUT 等系统滤镜无法表达的参数，拖动阶段额外请求 latest-only 低清预览。
   */
  @Builder
  private precisionSlider(label: string, id: LumenAdjustmentControlId, value: number,
    minimum: number, maximum: number, suffix: string = '', step: number = 1,
    decimals: number = 0, resetValue: number = 0, rasterPreviewOnCommit: boolean = true,
    interactiveRasterPreview: boolean = false) {
    Column({ space: 3 }) {
      Row() {
        Text(lumenText(label, this.language)).fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textSecondary)
          .gesture(TapGesture({ fingers: 1, count: 2 }).onAction(() => {
            this.resetControl(id, value, resetValue, rasterPreviewOnCommit);
          }))
        Blank()
        if (this.exactControlId === id) {
          TextInput({ text: this.exactControlText })
            .width(68).height(34).fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.tokens().textPrimary).textAlign(TextAlign.End)
            .padding({ left: 6, right: 6 }).borderRadius(9)
            .backgroundColor(this.tokens().panelStrong)
            .border({ width: 1, color: this.tokens().accent })
            .onChange((text: string) => { this.exactControlText = text; })
            .onSubmit(() => this.commitExactEdit(
              label, id, minimum, maximum, step, decimals, value, rasterPreviewOnCommit
            ))
            .onBlur(() => this.commitExactEdit(
              label, id, minimum, maximum, step, decimals, value, rasterPreviewOnCommit
            ))
        } else {
          Button(this.formattedValue(id, value, decimals, suffix, resetValue), {
            type: ButtonType.Normal, stateEffect: true
          })
            .width(68).height(32).fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.tokens().textSecondary).fontWeight(FontWeight.Medium)
            .padding({ left: 6, right: 6 })
            .borderRadius(9).backgroundColor(Color.Transparent)
            .enabled(!this.locked)
            .onClick(() => this.beginExactEdit(id, value, decimals, resetValue))
        }
      }
      .width('100%')
      Slider({ value: this.displayedSliderValue(id, value, resetValue), min: minimum, max: maximum, step })
        .height(28)
        .enabled(!this.locked)
        .selectedColor(this.tokens().accent)
        .trackColor(this.tokens().control)
        .blockColor(this.tokens().textPrimary)
        // SLIDE_AND_CLICK_UP 不会在按下轨道的一刻跳值。只有原地轻点或明确拖动才调整，
        // 从轨道起手的竖向移动会交给外层 Scroll，避免滚面板时误改参数。
        .sliderInteractionMode(SliderInteraction.SLIDE_AND_CLICK_UP)
        .minResponsiveDistance(8)
        .onTouch((event: TouchEvent) => {
          if (event.type === TouchType.Down) this.touchArmedControlId = id;
          else if ((event.type === TouchType.Up || event.type === TouchType.Cancel) &&
            this.touchArmedControlId === id) this.touchArmedControlId = '';
        })
        .onChange((nextValue: number, mode: SliderChangeMode) => {
          this.handleSliderChange(id, nextValue, this.cachedControlValue(id, value, resetValue), mode,
            rasterPreviewOnCommit, interactiveRasterPreview);
        })
    }
    .width('100%')
  }

  @Builder
  private adjustmentUpgrade() {
    Text(lumenText('当前照片保留原有调整效果。使用新版光线、色彩与细节处理可能改变外观；仅作用于当前图层，可撤销。', this.language))
      .width('100%').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textSecondary)
    Button(lumenText('使用新版调整', this.language)).height(44).width('100%')
      .fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().accentText)
      .backgroundColor(this.tokens().accent).borderRadius(10).enabled(!this.locked)
      .onClick(() => this.onUpgradeToneModel())
  }

  @Builder
  private projectColorMigration() {
    Column({ space: 7 }) {
      Text(lumenText('项目仍使用兼容色彩管线', this.language)).width('100%')
        .fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
        .fontColor(this.tokens().textPrimary)
      Text(lumenText('可显式迁移整份项目到 Rec.2020 / F16；迁移前会展示外观变化和来源选择。', this.language))
        .width('100%').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textSecondary)
      Button(lumenText('查看项目迁移', this.language)).height(44).width('100%')
        .fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textPrimary)
        .backgroundColor(this.tokens().control).borderRadius(10)
        .onClick(() => this.onOpenProjectColorMigration())
    }.width('100%').padding(10).borderRadius(12).backgroundColor(this.tokens().panelMuted)
      .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private toneControls() {
    if (this.toneModelVersion === 2) {
      Text(lumenText('光线调整 · 保持色彩关系', this.language)).width('100%').fontSize(LUMEN_METRICS.fontXs)
        .fontColor(this.tokens().textSecondary)
    }
    this.precisionSlider('曝光', 'exposure', this.exposureValue, -3, 3, ' EV', 0.1, 1)
    this.precisionSlider('亮度', 'brightness', this.brightnessValue, -100, 100)
    this.precisionSlider('对比度', 'contrast', this.contrastValue, -100, 100)
    this.precisionSlider('高光', 'highlights', this.highlightsValue, -100, 100)
    this.precisionSlider('阴影', 'shadows', this.shadowsValue, -100, 100)
    this.precisionSlider('白色色阶', 'whites', this.whitesValue, -100, 100)
    this.precisionSlider('黑色色阶', 'blacks', this.blacksValue, -100, 100)
    if (!this.basicOnly) {
      Text(lumenText('主曲线 / RGB 通道曲线', this.language)).width('100%').fontSize(LUMEN_METRICS.fontSm)
        .fontColor(this.tokens().textSecondary)
      Row({ space: 6 }) {
        this.choiceButton('主', 'master', this.curveChannel, this.onSelectCurveChannel)
        this.choiceButton('R', 'red', this.curveChannel, this.onSelectCurveChannel)
        this.choiceButton('G', 'green', this.curveChannel, this.onSelectCurveChannel)
        this.choiceButton('B', 'blue', this.curveChannel, this.onSelectCurveChannel)
      }.width('100%')
      Text(lumenText(this.curveChannel === 'master' && this.toneModelVersion === 2
        ? '保色亮度曲线 · 输出受相邻节点约束，避免明暗反转'
        : this.curveChannel === 'master' ? '旧版 RGB 主曲线 · 可改变饱和度与色相'
        : '独立颜色通道 · 用于主动调色，允许反转', this.language))
        .width('100%').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textSecondary)
      this.precisionSlider('暗部输入 25% → 输出', 'curve-shadow', this.values.curveShadow,
        0, 100, '%', 1, 0, 25, true, true)
      this.precisionSlider('中间调输入 50% → 输出', 'curve-midpoint', this.values.curveMidpoint,
        0, 100, '%', 1, 0, 50, true, true)
      this.precisionSlider('亮部输入 75% → 输出', 'curve-highlight', this.values.curveHighlight,
        0, 100, '%', 1, 0, 75, true, true)
    }
  }

  @Builder
  private colorControls() {
    this.precisionSlider('色温', 'temperature', this.temperatureValue, -100, 100)
    this.precisionSlider('色调', 'tint', this.tintValue, -100, 100)
    this.precisionSlider('自然饱和度', 'vibrance', this.vibranceValue, -100, 100)
    this.precisionSlider('饱和度', 'saturation', this.saturationValue, -100, 100)
    if (!this.basicOnly) {
      Row({ space: 8 }) {
      Column({ space: 2 }) {
        Text(lumenText('3D LUT', this.language)).fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textSecondary)
        Text(this.values.lutApplied ? this.values.lutName : lumenText('未应用', this.language))
          .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textPrimary)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Button(lumenText(this.values.lutApplied ? '更换' : '选择', this.language))
        .height(32).fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textPrimary)
        .borderRadius(10).backgroundColor(this.tokens().control).onClick(() => this.onOpenLut())
      if (this.values.lutApplied) {
        Button(lumenText('移除', this.language)).height(32).fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().danger)
          .borderRadius(10).backgroundColor(this.tokens().dangerBg).onClick(() => this.onClearLut())
      }
    }.width('100%')
    if (this.values.lutApplied) {
      this.precisionSlider('LUT 强度', 'lut-strength', this.values.lutStrength, 0, 100, '%', 1, 0, 100, true, true)
    }
    Text(lumenText('HSL 色段', this.language)).width('100%').fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textSecondary)
    Scroll() {
      Row({ space: 6 }) {
        this.choiceButton('红', 'red', this.hslChannel, this.onSelectHslChannel, false)
        this.choiceButton('橙', 'orange', this.hslChannel, this.onSelectHslChannel, false)
        this.choiceButton('黄', 'yellow', this.hslChannel, this.onSelectHslChannel, false)
        this.choiceButton('绿', 'green', this.hslChannel, this.onSelectHslChannel, false)
        this.choiceButton('青', 'aqua', this.hslChannel, this.onSelectHslChannel, false)
        this.choiceButton('蓝', 'blue', this.hslChannel, this.onSelectHslChannel, false)
        this.choiceButton('紫', 'purple', this.hslChannel, this.onSelectHslChannel, false)
        this.choiceButton('洋红', 'magenta', this.hslChannel, this.onSelectHslChannel, false)
      }
    }.width('100%').height(34).scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
    this.precisionSlider('色相', 'hsl-hue', this.values.hslHue, -180, 180, '°', 1, 0, 0, true, true)
    this.precisionSlider('色段饱和度', 'hsl-saturation', this.values.hslSaturation, -100, 100, '', 1, 0, 0, true, true)
    this.precisionSlider('色段明度', 'hsl-luminance', this.values.hslLuminance, -100, 100, '', 1, 0, 0, true, true)
    Text(lumenText('三向色彩分级', this.language)).width('100%').fontSize(LUMEN_METRICS.fontSm)
      .fontColor(this.tokens().textSecondary).margin({ top: 6 })
    Row({ space: 6 }) {
      this.choiceButton('阴影', 'shadows', this.gradingZone, this.onSelectGradingZone)
      this.choiceButton('中间调', 'midtones', this.gradingZone, this.onSelectGradingZone)
      this.choiceButton('高光', 'highlights', this.gradingZone, this.onSelectGradingZone)
    }.width('100%')
    this.precisionSlider('分级色相', 'grading-hue', this.values.gradingHue, 0, 360, '°', 1, 0, 0, true, true)
    this.precisionSlider('分级饱和度', 'grading-saturation', this.values.gradingSaturation, 0, 100, '', 1, 0, 0, true, true)
    this.precisionSlider('分级明度', 'grading-luminance', this.values.gradingLuminance, -100, 100, '', 1, 0, 0, true, true)
    this.precisionSlider('区域平衡', 'grading-balance', this.values.gradingBalance, -100, 100, '', 1, 0, 0, true, true)
      this.precisionSlider('区域混合', 'grading-blending', this.values.gradingBlending, 0, 100, '%', 1, 0, 50, true, true)
    }
  }

  @Builder
  private effectsControls() {
    this.precisionSlider('纹理', 'texture', this.textureValue, -100, 100, '', 1, 0, 0, true, true)
    this.precisionSlider('清晰度', 'clarity', this.clarityValue, -100, 100, '', 1, 0, 0, true, true)
    this.precisionSlider('去朦胧', 'dehaze', this.dehazeValue, -100, 100, '', 1, 0, 0, true, true)
    this.precisionSlider('锐化', 'sharpening', this.sharpeningValue, 0, 100, '', 1, 0, 0, true, true)
    this.precisionSlider('降噪', 'noise-reduction', this.noiseReductionValue, 0, 100, '', 1, 0, 0, true, true)
    this.precisionSlider('暗角', 'vignette', this.vignetteValue, -100, 100, '', 1, 0, 0, true, true)
    Text(lumenText('风光光效', this.language)).width('100%').fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
      .fontColor(this.tokens().textPrimary).margin({ top: 6 })
    this.precisionSlider('Orton 柔光', 'glow', this.glowValue, 0, 100, '%')
    this.precisionSlider('高光扩散', 'highlight-bloom', this.highlightBloomValue, 0, 100, '%')
    this.precisionSlider('天空 / 雾气渐变平滑', 'gradient-smoothing', this.gradientSmoothingValue, 0, 100, '%')
    Button(lumenText(this.clipEnabled ? `✓ 剪贴到下方 · ${this.clipBaseName}` : `剪贴到下方 · ${this.clipBaseName}`, this.language))
      .width('100%').height(42).fontSize(LUMEN_METRICS.fontSm)
      .fontColor(this.clipEnabled ? this.tokens().accentText : this.tokens().textPrimary)
      .backgroundColor(this.clipEnabled ? this.tokens().accent : this.tokens().control)
      .borderRadius(10).enabled(this.canClip || this.clipEnabled).onClick(() => this.onToggleClip())
    this.precisionSlider('图层不透明度', 'layer-opacity', this.values.layerOpacity, 0, 100, '%', 1, 0, 100, false, false)
    Button(lumenText(`混合模式 · ${this.blendModeLabel}`, this.language))
      .width('100%').height(42).fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textPrimary)
      .backgroundColor(this.tokens().control).borderRadius(10).onClick(() => this.onCycleBlendMode())
  }

  private cropRatioSelected(width: number, height: number): boolean {
    if (width <= 0 || height <= 0) return this.cropAspectRatioValue <= 0;
    return Math.abs(this.cropAspectRatioValue - width / height) < 0.002;
  }

  @Builder
  private cropRatioButton(label: string, width: number, height: number) {
    Button(lumenText(label, this.language))
      .height(48)
      .padding({ left: 12, right: 12 })
      .fontSize(LUMEN_METRICS.fontSm)
      .fontColor(this.cropRatioSelected(width, height) ? this.tokens().accentText : this.tokens().textPrimary)
      .backgroundColor(this.cropRatioSelected(width, height) ? this.tokens().accent : this.tokens().control)
      .borderRadius(10)
      .onClick(() => {
        if (width <= 0 || height <= 0) this.onSetCropFree();
        else this.onApplyCropRatio(width, height);
      })
  }

  @Builder
  private geometryControls() {
    if (this.basicOnly) {
      Text(lumenText('在画布上拖动四边或四角裁切；拖动框内可移动取景范围。', this.language))
        .width('100%').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textSecondary)
      Scroll() {
        Row({ space: 6 }) {
          this.cropRatioButton('自由', 0, 0)
          this.cropRatioButton('1:1', 1, 1)
          this.cropRatioButton('4:3', 4, 3)
          this.cropRatioButton('3:2', 3, 2)
          this.cropRatioButton('16:9', 16, 9)
        }
      }.width('100%').height(48).scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
      Row() {
        Column({ space: 3 }) {
          Text(lumenText('当前取景范围', this.language)).fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
          Text(lumenText(`${Math.max(4, 100 - this.cropLeftValue - this.cropRightValue).toFixed(0)}% × ` +
            `${Math.max(4, 100 - this.cropTopValue - this.cropBottomValue).toFixed(0)}%`, this.language))
            .fontSize(LUMEN_METRICS.fontMd).fontWeight(FontWeight.Medium)
            .fontColor(this.tokens().textPrimary)
        }.alignItems(HorizontalAlign.Start)
        Blank()
        Button(lumenText('恢复完整画面', this.language), { type: ButtonType.Normal })
          .height(48).padding({ left: 12, right: 12 }).fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.tokens().textPrimary).backgroundColor(this.tokens().control)
          .borderRadius(10).onClick(() => this.onApplyCropRatio(0, 0))
      }
      .width('100%').padding({ left: 12, right: 8, top: 8, bottom: 8 })
      .borderRadius(12).backgroundColor(this.tokens().panelMuted)
      this.precisionSlider('旋转', 'layer-rotation', this.cropRotationValue, -180, 180, '°')
      Row({ space: 8 }) {
        Button(lumenText('左转 90°', this.language)).layoutWeight(1).height(48).fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.tokens().textPrimary).borderRadius(10).backgroundColor(this.tokens().control)
          .onClick(() => {
            this.onValueChange('layer-rotation', this.cropRotationValue - 90);
            this.onCommit('layer-rotation', true);
          })
        Button(lumenText('右转 90°', this.language)).layoutWeight(1).height(48).fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.tokens().textPrimary).borderRadius(10).backgroundColor(this.tokens().control)
          .onClick(() => {
            this.onValueChange('layer-rotation', this.cropRotationValue + 90);
            this.onCommit('layer-rotation', true);
          })
      }.width('100%')
      Row({ space: 8 }) {
        Button(lumenText('取消裁切', this.language)).layoutWeight(1).height(48).fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.tokens().textPrimary).backgroundColor(this.tokens().control)
          .borderRadius(10).onClick(() => this.onCancelCrop())
        Button(lumenText('应用裁切', this.language)).layoutWeight(1).height(48).fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.tokens().accentText).backgroundColor(this.tokens().accent)
          .borderRadius(10).onClick(() => this.onApplyCrop())
      }.width('100%')
    } else {
      Text(lumenText('镜头校正', this.language)).width('100%').fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
        .fontColor(this.tokens().textPrimary)
      Text(lumenText('取景范围请使用底部“裁切”；这里校正镜头畸变、边缘色散与透视。', this.language))
        .width('100%').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
      Text(lumenText('镜头畸变：左右微调，观察靠近画面边缘的直线是否恢复笔直。', this.language))
        .width('100%').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
      this.precisionSlider('镜头畸变', 'geometry-k1', this.geometryK1Value, -1, 1, '', 0.01, 2)
      Text(lumenText('色边校正：放大高反差边缘后微调，只对齐色彩通道，不改变整体色温。', this.language))
        .width('100%').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
      this.precisionSlider('红—青色边偏移', 'geometry-red-scale', this.geometryRedScaleValue,
        -5, 5, '‰', 0.1, 1, 0)
      this.precisionSlider('蓝—黄色边偏移', 'geometry-blue-scale', this.geometryBlueScaleValue,
        -5, 5, '‰', 0.1, 1, 0)
      Text(lumenText('镜头暗角补偿：只提亮镜头造成的暗边；风格化暗角请到“细节”。', this.language))
        .width('100%').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
      this.precisionSlider('镜头暗角补偿', 'geometry-vignette-amount',
        this.geometryVignetteAmountValue, 0, 100, '%', 1, 0)
      Button(lumenText(this.advancedOpticsExpanded ? '收起高级镜头模型' : '高级镜头模型', this.language))
        .width('100%').height(44).fontSize(LUMEN_METRICS.fontXs)
        .fontColor(this.tokens().textSecondary).backgroundColor(this.tokens().panelMuted)
        .borderRadius(10).onClick(() => {
          this.advancedOpticsExpanded = !this.advancedOpticsExpanded;
        })
      if (this.advancedOpticsExpanded) {
        Column({ space: 8 }) {
          Text(lumenText('仅用于镜头标定或复杂边角畸变；普通修图使用“镜头畸变”即可。', this.language))
            .width('100%').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
          this.precisionSlider('边缘畸变微调', 'geometry-k2', this.geometryK2Value, -1, 1, '', 0.01, 2)
          this.precisionSlider('边角畸变微调', 'geometry-k3', this.geometryK3Value, -0.5, 0.5, '', 0.01, 2)
          this.precisionSlider('垂直偏心校正', 'geometry-p1', this.geometryP1Value, -0.2, 0.2, '', 0.005, 3)
          this.precisionSlider('水平偏心校正', 'geometry-p2', this.geometryP2Value, -0.2, 0.2, '', 0.005, 3)
          this.precisionSlider('亮度补偿过渡', 'geometry-vignette-falloff',
            this.geometryVignetteFalloffValue, 0.25, 8, '', 0.05, 2, 2)
        }.width('100%').alignItems(HorizontalAlign.Start)
      }
      Text(lumenText('透视与拉平', this.language)).width('100%').fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
        .fontColor(this.tokens().textPrimary).padding({ top: 8 })
      this.precisionSlider('地平线', 'geometry-horizon', this.geometryHorizonValue, -45, 45, '°', 0.1, 1)
      this.precisionSlider('垂直透视', 'geometry-vertical-perspective',
        this.geometryVerticalPerspectiveValue, -75, 75, '%')
      this.precisionSlider('水平透视', 'geometry-horizontal-perspective',
        this.geometryHorizontalPerspectiveValue, -75, 75, '%')
      this.precisionSlider('校正缩放', 'geometry-scale', this.geometryScaleValue, 50, 200, '%', 1, 0, 100)
      Text(lumenText('图层变换', this.language)).width('100%').fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
        .fontColor(this.tokens().textPrimary).padding({ top: 8 })
      this.precisionSlider('水平位置', 'layer-x', this.layerXValue, -900, 900)
      this.precisionSlider('垂直位置', 'layer-y', this.layerYValue, -600, 600)
      this.precisionSlider('缩放', 'layer-scale', this.layerScaleValue, 20, 300, '%', 1, 0, 100)
      this.precisionSlider('旋转', 'layer-rotation', this.layerRotationValue, -180, 180, '°')
    }
  }

  @Builder
  private histogram() {
    Column({ space: 7 }) {
      Row() {
        Text(lumenText('RGB 直方图', this.language)).fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
          .fontColor(this.tokens().textPrimary)
        Blank()
        if (this.histogramBusy) {
          Text(lumenText('更新中', this.language)).fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
        }
      }.width('100%')
      if (this.histogramBins.length > 0) {
        Stack({ alignContent: Alignment.Bottom }) {
          Shape() {
            Path().commands(this.histogramGridPath())
              .fill(Color.Transparent).stroke('#28FFFFFF').strokeWidth(0.8)
            Path()
              .commands(this.histogramSilhouettePath(this.histogramRedBins))
              .fill('#55FF5D6C').stroke('#E6FF5D6C').strokeWidth(1)
            Path()
              .commands(this.histogramSilhouettePath(this.histogramGreenBins))
              .fill('#554EDB78').stroke('#E64EDB78').strokeWidth(1)
            Path()
              .commands(this.histogramSilhouettePath(this.histogramBlueBins))
              .fill('#5557A5FF').stroke('#E657A5FF').strokeWidth(1)
            Path()
              .commands(this.histogramSilhouettePath(this.histogramBins))
              .fill('#12FFFFFF').stroke('#D9FFFFFF').strokeWidth(1.2)
          }.width(280).height(94).viewPort({ x: 0, y: 0, width: 280, height: 94 })
        }
        .width('100%').height(94).clip(true)
        .borderRadius(10).backgroundColor('#FF252529')
        Row({ space: 12 }) {
          Text(lumenText(`R ${(this.histogramRedMean * 100).toFixed(1)}%`, this.language)).fontSize(10).fontColor('#FFFF6573')
          Text(lumenText(`G ${(this.histogramGreenMean * 100).toFixed(1)}%`, this.language)).fontSize(10).fontColor('#FF57D77B')
          Text(lumenText(`B ${(this.histogramBlueMean * 100).toFixed(1)}%`, this.language)).fontSize(10).fontColor('#FF67ADFF')
        }.width('100%').justifyContent(FlexAlign.Center)
      } else {
        if (this.exactValueHint !== '') {
          Text(lumenText(this.exactValueHint, this.language)).width('100%').fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.tokens().textSecondary).padding(8).borderRadius(8)
            .backgroundColor(this.tokens().panelMuted)
        }
        Row() {
          Text(lumenText(this.histogramBusy ? '正在读取当前预览…' : '当前预览暂无直方图', this.language))
            .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
        }.width('100%').height(94).justifyContent(FlexAlign.Center)
          .backgroundColor(this.tokens().workspace).borderRadius(10)
      }
      Row({ space: 8 }) {
        Text(lumenText(`阴影裁切 ${(this.shadowClippingRatio * 100).toFixed(1)}%`, this.language))
          .fontSize(10).fontColor(this.shadowClippingRatio > 0.001 ? this.tokens().warning : this.tokens().textTertiary)
        Text(lumenText(`高光裁切 ${(this.highlightClippingRatio * 100).toFixed(1)}%`, this.language))
          .fontSize(10).fontColor(this.highlightClippingRatio > 0.001 ? this.tokens().warning : this.tokens().textTertiary)
      }.width('100%')
      Row({ space: 8 }) {
        Button(lumenText(this.showShadowClippingWarning ? '阴影警告：开' : '阴影警告：关', this.language))
          .layoutWeight(1).height(48).fontSize(11)
          .fontColor(this.showShadowClippingWarning ? '#FFFFFF' : this.tokens().textSecondary)
          .borderRadius(9).backgroundColor(this.showShadowClippingWarning ? '#315E9B' : this.tokens().control)
          .onClick(() => this.onToggleShadowClippingWarning())
        Button(lumenText(this.showHighlightClippingWarning ? '高光警告：开' : '高光警告：关', this.language))
          .layoutWeight(1).height(48).fontSize(11)
          .fontColor(this.showHighlightClippingWarning ? '#FFFFFF' : this.tokens().textSecondary)
          .borderRadius(9).backgroundColor(this.showHighlightClippingWarning ? '#9B3B45' : this.tokens().control)
          .onClick(() => this.onToggleHighlightClippingWarning())
      }.width('100%')
    }.width('100%').padding(10).borderRadius(12).backgroundColor(this.tokens().panelMuted)
  }

  build() {
    Column({ space: 9 }) {
      if (!this.available) {
        Column({ space: 8 }) {
          Text(lumenText('当前对象不可调整', this.language))
            .fontSize(LUMEN_METRICS.fontMd).fontWeight(FontWeight.Medium)
            .fontColor(this.tokens().textPrimary)
          Text(lumenText('请选择一张照片或调整图层后再继续。', this.language))
            .fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textSecondary)
        }
        .width('100%').padding(14).borderRadius(12).backgroundColor(this.tokens().panelMuted)
        .alignItems(HorizontalAlign.Start)
      } else {
        if (this.locked) {
          Text(lumenText('当前图层已锁定，请在「图层」中选择可编辑图层或解锁。', this.language))
            .width('100%').fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().warning)
            .padding(12).borderRadius(10).backgroundColor(this.tokens().panelMuted)
        }
        if (!this.basicOnly || this.section !== 'geometry') {
          this.histogram()
          Row() {
            this.sectionTab('光线', 'tone')
            this.sectionTab('色彩', 'color')
            if (!this.basicOnly) this.sectionTab('细节', 'effects')
            if (!this.basicOnly && !this.isAdjustmentLayer) this.sectionTab('光学', 'geometry')
          }
          .width('100%').height(52).padding(2).borderRadius(12).backgroundColor(this.tokens().control)
        }
        if (this.showProjectColorMigration && !this.basicOnly) this.projectColorMigration()
        if (this.hasLegacyAdjustments && !this.basicOnly) this.adjustmentUpgrade()
        if (this.section === 'tone') {
          this.toneControls()
        } else if (this.section === 'color') {
          this.colorControls()
        } else if (this.section === 'effects') {
          this.effectsControls()
        } else {
          this.geometryControls()
        }
        if (this.section === 'geometry') {
          Button(lumenText(this.basicOnly ? '重置裁切与旋转' : '重置光学与几何', this.language))
            .width('100%').height(48).fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.tokens().textSecondary).backgroundColor(this.tokens().control)
            .borderRadius(10).onClick(() => this.onResetSection())
        } else {
          Row({ space: 8 }) {
            Button(lumenText('重置本组', this.language)).layoutWeight(1).height(48).fontSize(LUMEN_METRICS.fontSm)
              .fontColor(this.tokens().textSecondary).backgroundColor(this.tokens().control)
              .borderRadius(10).onClick(() => this.onResetSection())
            Button(lumenText('重置所有', this.language)).layoutWeight(1).height(48).fontSize(LUMEN_METRICS.fontSm)
              .fontColor(this.tokens().textPrimary).backgroundColor(this.tokens().panelStrong)
              .borderRadius(10).onClick(() => this.resetAllControls())
          }.width('100%')
        }
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}
