import { lumenText } from '../constants/LumenI18n';
import { HdrMergeMode, StackIntent } from '../models/LandscapeWorkflow';
import { OutputColorProfile } from '../models/ColorProfile';
import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';

export type LumenStandardRecipeNumberId = 'hdr-tone' | 'hdr-deghost' | 'focus-smoothing' |
  'star-radius' | 'star-strength' | 'transient-sensitivity' | 'stack-outlier' |
  'stack-motion-smoothing' | 'stack-frame-exposure' | 'stack-object-sensitivity' | 'stack-gap-repair';

/** HDR、景深合成、缩星和堆栈共用的轻量配方控件。 */
@Component
export struct LumenStandardWorkflowRecipeControls {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop kind: string = '';
  @Prop hdrMergeMode: HdrMergeMode = 'natural-fusion';
  @Prop hdrToneCompression: number = 50;
  @Prop hdrDeghostStrength: number = 50;
  @Prop focusSmoothing: number = 35;
  @Prop starRadius: number = 2;
  @Prop starStrength: number = 45;
  @Prop transientSensitivity: number = 65;
  @Prop stackIntent: StackIntent = 'denoise';
  @Prop stackOutlierRejection: number = 60;
  @Prop stackMotionSmoothing: number = 100;
  @Prop stackFrameExposureSeconds: number = 1;
  @Prop stackObjectSensitivity: number = 70;
  @Prop stackTrailGapRepairRadius: number = 1;
  @Prop includedFrameCount: number = 1;
  onHdrModeChange: (mode: HdrMergeMode) => void = (_mode: HdrMergeMode): void => {};
  onStackIntentChange: (intent: StackIntent) => void = (_intent: StackIntent): void => {};
  onNumberChange: (id: LumenStandardRecipeNumberId, value: number) => void =
    (_id: LumenStandardRecipeNumberId, _value: number): void => {};

  private tokens(): LumenThemeTokens { return resolveLumenTheme(this.isDarkMode); }

  private stackIntentLabel(): string {
    if (this.stackIntent === 'long-exposure') return '模拟长曝光';
    if (this.stackIntent === 'remove-people') return '移除运动对象';
    if (this.stackIntent === 'light-trails') return '星轨 / 光轨';
    return '多帧降噪';
  }

  @Builder
  private choice(label: string, selected: boolean, action: () => void) {
    Button(lumenText(label, this.language)).height(34).padding({ left: 12, right: 12 }).fontSize(LUMEN_METRICS.fontSm)
      .fontColor(selected ? this.tokens().accentText : this.tokens().textPrimary)
      .backgroundColor(selected ? this.tokens().accent : this.tokens().control)
      .borderRadius(LUMEN_METRICS.radiusSm).onClick(() => action())
  }

  @Builder
  private slider(label: string, id: LumenStandardRecipeNumberId, value: number,
    minimum: number, maximum: number, step: number = 1) {
    Column({ space: 5 }) {
      Row() {
        Text(lumenText(label, this.language)).fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textSecondary)
        Blank()
        Text(lumenText(step < 1 ? value.toFixed(1) : `${Math.round(value)}`, this.language))
          .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textPrimary)
      }.width('100%')
      Slider({ value, min: minimum, max: maximum, step }).width('100%')
        .selectedColor(this.tokens().accent).onChange((nextValue: number) => this.onNumberChange(id, nextValue))
    }.width('100%')
  }

  build() {
    Column({ space: 12 }) {
      if (this.kind === 'hdr') {
        Text(lumenText('合成模式', this.language)).fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
          .fontColor(this.tokens().textPrimary).width('100%')
        Row({ space: 8 }) {
          this.choice('加权曝光融合', this.hdrMergeMode === 'natural-fusion',
            () => this.onHdrModeChange('natural-fusion'))
          this.choice('32F HDR', this.hdrMergeMode === 'radiance-32f',
            () => this.onHdrModeChange('radiance-32f'))
        }.width('100%')
        this.slider('自然度', 'hdr-tone', this.hdrToneCompression, 0, 100)
        this.slider('运动去鬼影', 'hdr-deghost', this.hdrDeghostStrength, 0, 100)
        Text(lumenText(this.hdrMergeMode === 'natural-fusion'
          ? '直接融合适曝区域，交付自然观感 PNG。'
          : '同时交付显示预览 PNG 与 RGB Float32 PFM 合成缓存；当前输入精度取决于系统图像解码结果。', this.language))
          .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary).width('100%')
      } else if (this.kind === 'focus-stack') {
        this.slider('边缘过渡', 'focus-smoothing', this.focusSmoothing, 0, 100)
      } else if (this.kind === 'milky-way-star-reduction') {
        this.slider('缩星半径', 'star-radius', this.starRadius, 0.5, 8, 0.1)
        this.slider('缩星强度', 'star-strength', this.starStrength, 0, 100)
        this.slider('轨迹候选灵敏度', 'transient-sensitivity', this.transientSensitivity, 0, 100)
        Text(lumenText('3 张以上星空帧会按星空坐标配准后检测时序离群的细长轨迹；结果只称“轨迹候选”，不猜测飞机、卫星或流星。', this.language))
          .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary).width('100%').maxLines(3)
      } else if (this.kind === 'stack') {
        Text(lumenText(`目标 · ${this.stackIntentLabel()}`, this.language)).fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.tokens().textSecondary).width('100%')
        Row({ space: 7 }) {
          this.choice('降噪', this.stackIntent === 'denoise', () => this.onStackIntentChange('denoise'))
          this.choice('长曝光', this.stackIntent === 'long-exposure',
            () => this.onStackIntentChange('long-exposure'))
        }.width('100%')
        Row({ space: 7 }) {
          this.choice('移除运动对象', this.stackIntent === 'remove-people',
            () => this.onStackIntentChange('remove-people'))
          this.choice('星轨 / 光轨', this.stackIntent === 'light-trails',
            () => this.onStackIntentChange('light-trails'))
        }.width('100%')
        if (this.stackIntent === 'denoise') {
          this.slider('离群值剔除', 'stack-outlier', this.stackOutlierRejection, 0, 100)
          Text(lumenText('围绕中位数剔除热像素、飞鸟和偶发运动，再对保留样本平均。', this.language))
            .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary).width('100%')
        } else if (this.stackIntent === 'long-exposure') {
          this.slider('运动平滑', 'stack-motion-smoothing', this.stackMotionSmoothing, 0, 100)
          this.slider('单帧曝光（秒）', 'stack-frame-exposure', this.stackFrameExposureSeconds, 0.1, 60, 0.1)
          Text(lumenText(`当前选择约等效 ${(this.stackFrameExposureSeconds * Math.max(1, this.includedFrameCount)).toFixed(1)} 秒曝光`, this.language))
            .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary).width('100%')
        } else if (this.stackIntent === 'remove-people') {
          this.slider('移动对象灵敏度', 'stack-object-sensitivity', this.stackObjectSensitivity, 0, 100)
          Text(lumenText('先从已配准序列识别运动区域；默认用中位背景移除，完成后可逐项改为保留并重新计算。', this.language))
            .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary).width('100%')
        } else {
          this.slider('轨迹断点修补', 'stack-gap-repair', this.stackTrailGapRepairRadius, 0, 3)
          Text(lumenText('最大值轨迹合成后，仅在双侧轨迹端点成立时修补小断点。', this.language))
            .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary).width('100%')
        }
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}

/** 所有专项工作流共用的输出色彩空间选择。 */
@Component
export struct LumenWorkflowOutputColorControls {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop profile: OutputColorProfile = 'sRGB';
  @Prop forceSrgb: boolean = false;
  onSelect: (profile: OutputColorProfile) => void = (_profile: OutputColorProfile): void => {};

  private tokens(): LumenThemeTokens { return resolveLumenTheme(this.isDarkMode); }

  @Builder
  private choice(label: string, profile: OutputColorProfile) {
    Button(lumenText(label, this.language)).height(34).padding({ left: 12, right: 12 }).fontSize(LUMEN_METRICS.fontSm)
      .fontColor(this.profile === profile ? this.tokens().accentText : this.tokens().textPrimary)
      .backgroundColor(this.profile === profile ? this.tokens().accent : this.tokens().control)
      .borderRadius(LUMEN_METRICS.radiusSm).onClick(() => this.onSelect(profile))
  }

  build() {
    Column({ space: 8 }) {
      Text(lumenText('输出色彩空间', this.language)).fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
        .fontColor(this.tokens().textPrimary).width('100%')
      if (this.forceSrgb) {
        Row({ space: 7 }) {
          this.choice('sRGB', 'sRGB')
          Text(lumenText('H.264 MP4 当前只安全交付 sRGB', this.language))
            .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
        }.width('100%')
      } else {
        Row({ space: 7 }) {
          this.choice('sRGB', 'sRGB')
          this.choice('Display P3', 'Display P3')
          this.choice('Adobe RGB', 'Adobe RGB (1998)')
        }.width('100%')
        Text(lumenText(this.profile === 'sRGB' ? 'sRGB 支持超大成片的条带输出。'
          : 'Display P3 与 Adobe RGB 适用于不超过 1200 万像素的成片；更大的结果请改用 sRGB。', this.language))
          .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary).width('100%').maxLines(2)
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
