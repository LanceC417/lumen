import { lumenText } from '../constants/LumenI18n';
import {
  TimelapseBadFramePolicy,
  TimelapseKeyframe
} from '../models/LandscapeWorkflow';
import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';

export type LumenTimelapseRecipeNumberId = 'fps' | 'deflicker' | 'stabilization' | 'roi' | 'new-position';
export type LumenTimelapseGradeField = 'exposure' | 'temperature' | 'tint' | 'contrast' |
  'saturation' | 'highlights' | 'shadows' | 'blueSaturation' | 'skyExposure';

const EMPTY_KEYFRAME: TimelapseKeyframe = {
  position: 0,
  exposureEv: 0,
  temperature: 0,
  tint: 0,
  contrast: 0,
  saturation: 0,
  highlights: 0,
  shadows: 0,
  blueSaturation: 0,
  skyExposureEv: 0
};

/**
 * 延时配方的可视化编辑器。高级分组展开状态属于纯 UI 状态，由组件内部持有；
 * 关键帧数组仍由页面持有并写入工作流任务，保证关闭弹窗后不会丢失配方。
 */
@Component
export struct LumenTimelapseRecipeControls {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop fps: number = 25;
  @Prop deflickerStrength: number = 80;
  @Prop stabilizationStrength: number = 100;
  @Prop luminanceRoiPercent: number = 60;
  @Prop badFramePolicy: TimelapseBadFramePolicy = 'exclude';
  @Prop keyframes: TimelapseKeyframe[] = [];
  @Prop selectedKeyframeIndex: number = 0;
  @Prop newKeyframePosition: number = 50;
  @Prop outputFormat: string = 'mp4';
  @State private advancedExpanded: boolean = false;
  onNumberChange: (id: LumenTimelapseRecipeNumberId, value: number) => void =
    (_id: LumenTimelapseRecipeNumberId, _value: number): void => {};
  onBadFramePolicyChange: (policy: TimelapseBadFramePolicy) => void =
    (_policy: TimelapseBadFramePolicy): void => {};
  onSelectKeyframe: (index: number) => void = (_index: number): void => {};
  onGradeChange: (field: LumenTimelapseGradeField, value: number) => void =
    (_field: LumenTimelapseGradeField, _value: number): void => {};
  onAddKeyframe: () => void = (): void => {};
  onRemoveKeyframe: () => void = (): void => {};
  onOutputFormatChange: (format: string) => void = (_format: string): void => {};

  private tokens(): LumenThemeTokens { return resolveLumenTheme(this.isDarkMode); }

  private selectedKeyframe(): TimelapseKeyframe {
    if (this.keyframes.length === 0) return EMPTY_KEYFRAME;
    const index = Math.max(0, Math.min(this.keyframes.length - 1, this.selectedKeyframeIndex));
    return this.keyframes[index];
  }

  private keyframeLabel(keyframe: TimelapseKeyframe): string {
    if (keyframe.position <= 0.0001) return '起点';
    if (keyframe.position >= 0.9999) return '终点';
    return `${Math.round(keyframe.position * 100)}%`;
  }

  private safeCropEstimate(): string {
    const retained = Math.round(100 - Math.max(0, Math.min(100, this.stabilizationStrength)) * 0.1);
    return `安全裁切预计保留约 ${retained}–100% 画面；实际尺寸与宽高比会写入结果清单`;
  }

  @Builder
  private choice(label: string, selected: boolean, action: () => void) {
    Button(lumenText(label, this.language)).height(34).padding({ left: 12, right: 12 }).fontSize(LUMEN_METRICS.fontSm)
      .fontColor(selected ? this.tokens().accentText : this.tokens().textPrimary)
      .backgroundColor(selected ? this.tokens().accent : this.tokens().control)
      .borderRadius(LUMEN_METRICS.radiusSm).onClick(() => action())
  }

  @Builder
  private slider(label: string, value: number, minimum: number, maximum: number,
    action: (value: number) => void, step: number = 1) {
    Column({ space: 5 }) {
      Row() {
        Text(lumenText(label, this.language)).fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textSecondary)
        Blank()
        Text(lumenText(step < 1 ? value.toFixed(1) : `${Math.round(value)}`, this.language))
          .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textPrimary)
      }.width('100%')
      Slider({ value, min: minimum, max: maximum, step }).width('100%')
        .selectedColor(this.tokens().accent).onChange((nextValue: number) => action(nextValue))
    }.width('100%')
  }

  build() {
    Column({ space: 12 }) {
      this.slider('帧率', this.fps, 12, 60,
        (value: number) => this.onNumberChange('fps', Math.round(value)))
      this.slider('去闪强度', this.deflickerStrength, 0, 100,
        (value: number) => this.onNumberChange('deflicker', Math.round(value)))
      this.slider('稳定强度', this.stabilizationStrength, 0, 100,
        (value: number) => this.onNumberChange('stabilization', Math.round(value)))
      Text(lumenText('序列分析', this.language)).fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
        .fontColor(this.tokens().textPrimary).width('100%')
      this.slider('中央测光范围 · %', this.luminanceRoiPercent, 10, 100,
        (value: number) => this.onNumberChange('roi', Math.round(value)))
      Row({ space: 8 }) {
        this.choice('自动剔除坏帧', this.badFramePolicy === 'exclude',
          () => this.onBadFramePolicyChange('exclude'))
        this.choice('保留并记录', this.badFramePolicy === 'keep',
          () => this.onBadFramePolicyChange('keep'))
      }.width('100%')
      Text(lumenText(this.safeCropEstimate(), this.language)).fontSize(LUMEN_METRICS.fontXs)
        .fontColor(this.tokens().textTertiary).width('100%')
      Text(lumenText('调色关键帧', this.language)).fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
        .fontColor(this.tokens().textPrimary).width('100%')
      Scroll() {
        Row({ space: 8 }) {
          ForEach(this.keyframes, (keyframe: TimelapseKeyframe, index: number) => {
            this.choice(this.keyframeLabel(keyframe), this.selectedKeyframeIndex === index,
              () => this.onSelectKeyframe(index))
          }, (keyframe: TimelapseKeyframe, index: number) => `${keyframe.position}-${index}`)
        }
      }.width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
      this.slider('曝光 · EV', this.selectedKeyframe().exposureEv, -5, 5,
        (value: number) => this.onGradeChange('exposure', Math.round(value * 10) / 10), 0.1)
      this.slider('色温', this.selectedKeyframe().temperature, -100, 100,
        (value: number) => this.onGradeChange('temperature', Math.round(value)))
      this.slider('色调', this.selectedKeyframe().tint, -100, 100,
        (value: number) => this.onGradeChange('tint', Math.round(value)))
      Button(lumenText(this.advancedExpanded ? '收起局部与明暗' : '局部与明暗 · 6 项', this.language))
        .width('100%').height(42).fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textPrimary)
        .borderRadius(LUMEN_METRICS.radiusSm).backgroundColor(this.tokens().control)
        .onClick(() => { this.advancedExpanded = !this.advancedExpanded; })
      if (this.advancedExpanded) {
        this.slider('对比度', this.selectedKeyframe().contrast, -100, 100,
          (value: number) => this.onGradeChange('contrast', Math.round(value)))
        this.slider('整体饱和度', this.selectedKeyframe().saturation, -100, 100,
          (value: number) => this.onGradeChange('saturation', Math.round(value)))
        this.slider('高光', this.selectedKeyframe().highlights, -100, 100,
          (value: number) => this.onGradeChange('highlights', Math.round(value)))
        this.slider('阴影', this.selectedKeyframe().shadows, -100, 100,
          (value: number) => this.onGradeChange('shadows', Math.round(value)))
        this.slider('蓝色 HSL 饱和度', this.selectedKeyframe().blueSaturation, -100, 100,
          (value: number) => this.onGradeChange('blueSaturation', Math.round(value)))
        this.slider('天空局部曝光 · EV', this.selectedKeyframe().skyExposureEv, -3, 3,
          (value: number) => this.onGradeChange('skyExposure', Math.round(value * 10) / 10), 0.1)
      }
      this.slider('新增位置 · %', this.newKeyframePosition, 1, 99,
        (value: number) => this.onNumberChange('new-position', Math.round(value)))
      Row({ space: 8 }) {
        Button(lumenText('添加关键帧', this.language)).height(38).fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.tokens().accentText).backgroundColor(this.tokens().accent)
          .borderRadius(LUMEN_METRICS.radiusSm).enabled(this.keyframes.length < 24)
          .onClick(() => this.onAddKeyframe())
        if (this.selectedKeyframe().position > 0.0001 && this.selectedKeyframe().position < 0.9999) {
          Button(lumenText('删除当前', this.language)).height(38).fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.tokens().textPrimary).backgroundColor(this.tokens().control)
            .borderRadius(LUMEN_METRICS.radiusSm).onClick(() => this.onRemoveKeyframe())
        }
      }.width('100%')
      Text(lumenText('输出', this.language)).fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
        .fontColor(this.tokens().textPrimary).width('100%')
      Row({ space: 8 }) {
        this.choice('H.264 MP4', this.outputFormat === 'mp4', () => this.onOutputFormatChange('mp4'))
        this.choice('PNG 序列', this.outputFormat === 'image-sequence',
          () => this.onOutputFormatChange('image-sequence'))
      }.width('100%')
      Text(lumenText(this.outputFormat === 'mp4' ? '完成去闪与稳定后，在本机编码为标准 H.264 MP4。'
        : '保留每一帧无损 PNG 与帧清单，便于继续精细处理。', this.language))
        .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary).width('100%')
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
