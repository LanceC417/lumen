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
  geometryRedScale: 1, geometryBlueScale: 1, geometryVignetteAmount: 0, geometryVignetteFalloff: 2,
  geometryHorizon: 0, geometryVerticalPerspective: 0, geometryHorizontalPerspective: 0,
  geometryScale: 100, geometryCrop: 0,
  layerCrop: 0, layerX: 0, layerY: 0, layerScale: 100, layerRotation: 0
};

@Component
export struct LumenEditorAdjustmentPanel {
  @Prop isDarkMode: boolean = true;
  @Prop section: string = 'tone';
  @Prop curveChannel: string = 'master';
  @Prop hslChannel: string = 'blue';
  @Prop gradingZone: string = 'midtones';
  @Prop locked: boolean = false;
  @Prop isAdjustmentLayer: boolean = false;
  @Prop previewUnadjusted: boolean = false;
  @Prop clipEnabled: boolean = false;
  @Prop clipBaseName: string = '无可用下方图层';
  @Prop canClip: boolean = false;
  @Prop blendModeLabel: string = '正常';
  @Prop values: LumenEditorAdjustmentValues = EMPTY_VALUES;
  onSelectSection: (section: string) => void = (_section: string): void => {};
  onSelectCurveChannel: (channel: string) => void = (_channel: string): void => {};
  onSelectHslChannel: (channel: string) => void = (_channel: string): void => {};
  onSelectGradingZone: (zone: string) => void = (_zone: string): void => {};
  onValueChange: (id: LumenAdjustmentControlId, value: number) => void =
    (_id: LumenAdjustmentControlId, _value: number): void => {};
  onCommit: (id: LumenAdjustmentControlId, rasterPreviewOnCommit: boolean) => void =
    (_id: LumenAdjustmentControlId, _rasterPreviewOnCommit: boolean): void => {};
  onInteractivePreview: () => void = (): void => {};
  onPreviewUnadjusted: (visible: boolean) => void = (_visible: boolean): void => {};
  onOpenLut: () => void = (): void => {};
  onClearLut: () => void = (): void => {};
  onToggleClip: () => void = (): void => {};
  onCycleBlendMode: () => void = (): void => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  @Builder
  private sectionTab(label: string, value: string) {
    Button(label)
      .layoutWeight(1)
      .height(34)
      .fontSize(LUMEN_METRICS.fontSm)
      .fontColor(this.section === value ? this.tokens().iconActive : this.tokens().textTertiary)
      .borderRadius(10)
      .backgroundColor(this.section === value ? this.tokens().layerRowActive : Color.Transparent)
      .onClick(() => this.onSelectSection(value))
  }

  @Builder
  private choiceButton(label: string, value: string, selected: string,
    action: (value: string) => void, weighted: boolean = true) {
    Button(label)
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
    Column({ space: 6 }) {
      Row() {
        Text(label).fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textSecondary)
        Blank()
        Text(`${value.toFixed(decimals)}${suffix}`)
          .fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.tokens().textPrimary)
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .borderRadius(4)
          .backgroundColor(this.tokens().control)
          .gesture(TapGesture({ fingers: 1, count: 2 }).onAction(() => {
            if (!this.locked) {
              this.onValueChange(id, resetValue);
              this.onCommit(id, rasterPreviewOnCommit);
            }
          }))
      }
      .width('100%')
      Slider({ value, min: minimum, max: maximum, step })
        .enabled(!this.locked)
        .selectedColor(this.tokens().accent)
        .trackColor(this.tokens().control)
        .blockColor(this.tokens().textPrimary)
        .onChange((nextValue: number, mode: SliderChangeMode) => {
          this.onValueChange(id, nextValue);
          if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
            this.onCommit(id, rasterPreviewOnCommit);
          } else if (interactiveRasterPreview) {
            this.onInteractivePreview();
          }
        })
    }
    .width('100%')
  }

  @Builder
  private toneControls() {
    Button('按住看未调色')
      .width('100%').height(38).fontSize(LUMEN_METRICS.fontSm)
      .fontColor(this.previewUnadjusted ? this.tokens().iconActive : this.tokens().textSecondary)
      .borderRadius(10)
      .backgroundColor(this.previewUnadjusted ? this.tokens().layerRowActive : this.tokens().control)
      .onTouch((event: TouchEvent) => this.onPreviewUnadjusted(event.type === TouchType.Down))
    this.precisionSlider('曝光', 'exposure', this.values.exposure, -3, 3, ' EV', 0.1, 1)
    this.precisionSlider('亮度', 'brightness', this.values.brightness, -100, 100)
    this.precisionSlider('对比度', 'contrast', this.values.contrast, -80, 100)
    this.precisionSlider('高光', 'highlights', this.values.highlights, -100, 100)
    this.precisionSlider('阴影', 'shadows', this.values.shadows, -100, 100)
    this.precisionSlider('白色色阶', 'whites', this.values.whites, -100, 100)
    this.precisionSlider('黑色色阶', 'blacks', this.values.blacks, -100, 100)
    Text('主曲线 / RGB 通道曲线').width('100%').fontSize(LUMEN_METRICS.fontSm)
      .fontColor(this.tokens().textSecondary)
    Row({ space: 6 }) {
      this.choiceButton('主', 'master', this.curveChannel, this.onSelectCurveChannel)
      this.choiceButton('R', 'red', this.curveChannel, this.onSelectCurveChannel)
      this.choiceButton('G', 'green', this.curveChannel, this.onSelectCurveChannel)
      this.choiceButton('B', 'blue', this.curveChannel, this.onSelectCurveChannel)
    }.width('100%')
    this.precisionSlider('暗部', 'curve-shadow', this.values.curveShadow, 0, 100, '%', 1, 0, 25, true, true)
    this.precisionSlider('中间调', 'curve-midpoint', this.values.curveMidpoint, 0, 100, '%', 1, 0, 50, true, true)
    this.precisionSlider('亮部', 'curve-highlight', this.values.curveHighlight, 0, 100, '%', 1, 0, 75, true, true)
  }

  @Builder
  private colorControls() {
    this.precisionSlider('色温', 'temperature', this.values.temperature, -100, 100)
    this.precisionSlider('色调', 'tint', this.values.tint, -100, 100)
    this.precisionSlider('自然饱和度', 'vibrance', this.values.vibrance, -100, 100)
    this.precisionSlider('饱和度', 'saturation', this.values.saturation, -100, 100)
    Row({ space: 8 }) {
      Column({ space: 2 }) {
        Text('3D LUT').fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textSecondary)
        Text(this.values.lutApplied ? this.values.lutName : '未应用')
          .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textPrimary)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Button(this.values.lutApplied ? '更换' : '选择')
        .height(32).fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textPrimary)
        .borderRadius(10).backgroundColor(this.tokens().control).onClick(() => this.onOpenLut())
      if (this.values.lutApplied) {
        Button('移除').height(32).fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().danger)
          .borderRadius(10).backgroundColor(this.tokens().dangerBg).onClick(() => this.onClearLut())
      }
    }.width('100%')
    if (this.values.lutApplied) {
      this.precisionSlider('LUT 强度', 'lut-strength', this.values.lutStrength, 0, 100, '%', 1, 0, 100, true, true)
    }
    Text('HSL 色段').width('100%').fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textSecondary)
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
    Text('三向色彩分级').width('100%').fontSize(LUMEN_METRICS.fontSm)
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

  @Builder
  private effectsControls() {
    this.precisionSlider('纹理', 'texture', this.values.texture, -100, 100)
    this.precisionSlider('清晰度', 'clarity', this.values.clarity, -100, 100)
    this.precisionSlider('去朦胧', 'dehaze', this.values.dehaze, -100, 100)
    this.precisionSlider('锐化', 'sharpening', this.values.sharpening, 0, 100)
    this.precisionSlider('降噪', 'noise-reduction', this.values.noiseReduction, 0, 100)
    this.precisionSlider('暗角', 'vignette', this.values.vignette, -100, 100, '', 1, 0, 0, true, true)
    Text('风光光效').width('100%').fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
      .fontColor(this.tokens().textPrimary).margin({ top: 6 })
    this.precisionSlider('Orton 柔光', 'glow', this.values.glow, 0, 100, '%')
    this.precisionSlider('高光扩散', 'highlight-bloom', this.values.highlightBloom, 0, 100, '%')
    this.precisionSlider('天空 / 雾气渐变平滑', 'gradient-smoothing', this.values.gradientSmoothing, 0, 100, '%')
    Button(this.clipEnabled ? `✓ 剪贴到下方 · ${this.clipBaseName}` : `剪贴到下方 · ${this.clipBaseName}`)
      .width('100%').height(42).fontSize(LUMEN_METRICS.fontSm)
      .fontColor(this.clipEnabled ? this.tokens().accentText : this.tokens().textPrimary)
      .backgroundColor(this.clipEnabled ? this.tokens().accent : this.tokens().control)
      .borderRadius(10).enabled(this.canClip || this.clipEnabled).onClick(() => this.onToggleClip())
    this.precisionSlider('图层不透明度', 'layer-opacity', this.values.layerOpacity, 0, 100, '%', 1, 0, 100, false)
    Button(`混合模式 · ${this.blendModeLabel}`)
      .width('100%').height(42).fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textPrimary)
      .backgroundColor(this.tokens().control).borderRadius(10).onClick(() => this.onCycleBlendMode())
  }

  @Builder
  private geometryControls() {
    Text('镜头校正').width('100%').fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
      .fontColor(this.tokens().textPrimary)
    this.precisionSlider('桶形 / 枕形 k1', 'geometry-k1', this.values.geometryK1, -1, 1, '', 0.01, 2)
    this.precisionSlider('高阶畸变 k2', 'geometry-k2', this.values.geometryK2, -1, 1, '', 0.01, 2)
    this.precisionSlider('高阶畸变 k3', 'geometry-k3', this.values.geometryK3, -0.5, 0.5, '', 0.01, 2)
    this.precisionSlider('切向畸变 p1', 'geometry-p1', this.values.geometryP1, -0.2, 0.2, '', 0.005, 3)
    this.precisionSlider('切向畸变 p2', 'geometry-p2', this.values.geometryP2, -0.2, 0.2, '', 0.005, 3)
    this.precisionSlider('红色差比例', 'geometry-red-scale', this.values.geometryRedScale, 0.95, 1.05, '', 0.001, 3, 1)
    this.precisionSlider('蓝色差比例', 'geometry-blue-scale', this.values.geometryBlueScale, 0.95, 1.05, '', 0.001, 3, 1)
    this.precisionSlider('镜头暗角补偿', 'geometry-vignette-amount', this.values.geometryVignetteAmount, 0, 3, '', 0.05, 2)
    this.precisionSlider('暗角衰减', 'geometry-vignette-falloff', this.values.geometryVignetteFalloff, 0.25, 8, '', 0.05, 2, 2)
    Text('透视与拉平').width('100%').fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
      .fontColor(this.tokens().textPrimary).padding({ top: 8 })
    this.precisionSlider('地平线', 'geometry-horizon', this.values.geometryHorizon, -45, 45, '°', 0.1, 1)
    this.precisionSlider('垂直透视', 'geometry-vertical-perspective', this.values.geometryVerticalPerspective, -75, 75, '%')
    this.precisionSlider('水平透视', 'geometry-horizontal-perspective', this.values.geometryHorizontalPerspective, -75, 75, '%')
    this.precisionSlider('校正缩放', 'geometry-scale', this.values.geometryScale, 50, 200, '%', 1, 0, 100)
    this.precisionSlider('对称裁切', 'geometry-crop', this.values.geometryCrop, 0, 40, '%')
    Text('图层变换').width('100%').fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
      .fontColor(this.tokens().textPrimary).padding({ top: 8 })
    this.precisionSlider('图层边缘裁剪', 'layer-crop', this.values.layerCrop, 0, 40, '%')
    this.precisionSlider('水平位置', 'layer-x', this.values.layerX, -900, 900)
    this.precisionSlider('垂直位置', 'layer-y', this.values.layerY, -600, 600)
    this.precisionSlider('缩放', 'layer-scale', this.values.layerScale, 20, 300, '%', 1, 0, 100)
    this.precisionSlider('旋转', 'layer-rotation', this.values.layerRotation, -180, 180, '°')
  }

  build() {
    Column({ space: LUMEN_METRICS.spaceMd }) {
      Row() {
        this.sectionTab('光线', 'tone')
        this.sectionTab('色彩', 'color')
        this.sectionTab('细节', 'effects')
        if (!this.isAdjustmentLayer) {
          this.sectionTab('几何', 'geometry')
        }
      }
      .width('100%').height(38).padding(2).borderRadius(12).backgroundColor(this.tokens().control)
      if (this.section === 'tone') {
        this.toneControls()
      } else if (this.section === 'color') {
        this.colorControls()
      } else if (this.section === 'effects') {
        this.effectsControls()
      } else {
        this.geometryControls()
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}
