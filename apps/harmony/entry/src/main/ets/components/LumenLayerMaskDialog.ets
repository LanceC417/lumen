import { lumenText } from '../constants/LumenI18n';
import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';

export type LumenLayerMaskAction = 'close' | 'cancel-semantic' | 'solid-show' | 'solid-hide' |
  'linear' | 'radial' | 'semantic-sky' | 'semantic-ground' | 'semantic-stars' |
  'luminance' | 'color' | 'copy' | 'paste' | 'toggle-enabled' | 'invert' | 'remove';
export type LumenLayerMaskParameterId = 'brush-radius' | 'brush-hardness' | 'brush-flow' |
  'gradient-hardness' |
  'sky-sensitivity' | 'sky-feather' | 'sky-edge-protection' | 'star-sensitivity' |
  'star-radius' | 'star-minimum-brightness' | 'luminance-minimum' | 'luminance-maximum' |
  'luminance-feather' | 'target-red' | 'target-green' | 'target-blue' | 'color-tolerance' |
  'color-feather';

/**
 * 图层蒙版右侧检查器的纯交互视图。
 *
 * 它不读取项目文件、不生成蒙版，也不直接修改 EditorSession；所有业务动作通过稳定
 * action ID 回到页面。识别设置展开只影响当前检查器；红色叠加需要同步主画布，
 * 因此由页面持有并通过显式回调更新。
 */
@Component
export struct LumenLayerMaskDialog {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop panelHeight: number = 660;
  @Prop busy: boolean = false;
  @Prop message: string = '';
  @Prop maskDensity: number = 100;
  @Prop maskEnabled: boolean = true;
  @Prop paintMode: string = 'erase';
  @Prop combineMode: string = 'replace';
  @Prop brushRadius: number = 42;
  @Prop brushHardness: number = 65;
  @Prop brushFlow: number = 65;
  @Prop gradientMode: string = '';
  @Prop gradientHardness: number = 25;
  @Prop supportsPixelRange: boolean = false;
  @Prop semanticRunning: boolean = false;
  @Prop semanticProgress: number = 0;
  @Prop skySensitivity: number = 55;
  @Prop skyFeather: number = 6;
  @Prop skyEdgeProtection: number = 68;
  @Prop starSensitivity: number = 58;
  @Prop starRadius: number = 2.5;
  @Prop starMinimumBrightness: number = 72;
  @Prop luminanceMinimum: number = 80;
  @Prop luminanceMaximum: number = 255;
  @Prop luminanceFeather: number = 24;
  @Prop targetRed: number = 80;
  @Prop targetGreen: number = 130;
  @Prop targetBlue: number = 210;
  @Prop colorTolerance: number = 70;
  @Prop colorFeather: number = 45;
  @Prop hasCopiedMask: boolean = false;
  @Prop overlayVisible: boolean = true;
  @State private semanticSettingsExpanded: boolean = false;
  onAction: (action: LumenLayerMaskAction) => void = (_action: LumenLayerMaskAction): void => {};
  onPaintModeChange: (mode: string) => void = (_mode: string): void => {};
  onCombineModeChange: (mode: string) => void = (_mode: string): void => {};
  onParameterChange: (id: LumenLayerMaskParameterId, value: number) => void =
    (_id: LumenLayerMaskParameterId, _value: number): void => {};
  onDensityChange: (value: number) => void = (_value: number): void => {};
  onDensityCommit: () => void = (): void => {};
  onGradientHardnessCommit: () => void = (): void => {};
  onOverlayVisibleChange: (visible: boolean) => void = (_visible: boolean): void => {};

  private tokens(): LumenThemeTokens { return resolveLumenTheme(this.isDarkMode); }

  @Builder
  private choice(label: string, selected: boolean, action: () => void) {
    Button(lumenText(label, this.language)).height(34).padding({ left: 12, right: 12 }).fontSize(LUMEN_METRICS.fontSm)
      .fontColor(selected ? this.tokens().accentText : this.tokens().textPrimary)
      .backgroundColor(selected ? this.tokens().accent : this.tokens().control)
      .borderRadius(LUMEN_METRICS.radiusSm).enabled(!this.busy).onClick(() => action())
  }

  @Builder
  private ghost(label: string, action: () => void) {
    Button(lumenText(label, this.language)).layoutWeight(1).height(36).fontSize(LUMEN_METRICS.fontXs)
      .fontColor(this.tokens().textPrimary).backgroundColor(this.tokens().control)
      .borderRadius(10).enabled(!this.busy).onClick(() => action())
  }

  @Builder
  private shapeChoice(label: string, selected: boolean, action: () => void) {
    Button(lumenText(label, this.language)).layoutWeight(1).height(36).fontSize(LUMEN_METRICS.fontXs)
      .fontColor(selected ? this.tokens().accentText : this.tokens().textPrimary)
      .backgroundColor(selected ? this.tokens().accent : this.tokens().control)
      .borderRadius(10).enabled(!this.busy).onClick(() => action())
  }

  @Builder
  private slider(label: string, id: LumenLayerMaskParameterId, value: number,
    minimum: number, maximum: number, step: number = 1) {
    Column({ space: 5 }) {
      Row() {
        Text(lumenText(label, this.language)).fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textSecondary)
        Blank()
        Text(lumenText(step < 1 ? value.toFixed(1) : `${Math.round(value)}`, this.language))
          .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textPrimary)
      }.width('100%')
      Slider({ value, min: minimum, max: maximum, step }).width('100%')
        .selectedColor(this.tokens().accent).enabled(!this.busy)
        .onChange((nextValue: number) => this.onParameterChange(id, nextValue))
    }.width('100%')
  }

  @Builder
  private sectionTitle(value: string) {
    Text(lumenText(value, this.language)).width('100%').fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
      .fontColor(this.tokens().textPrimary)
  }

  @Builder
  private controls() {
    Scroll() {
      Column({ space: 12 }) {
        this.sectionTitle('画笔')
        Row({ space: 8 }) {
          this.choice('添加', this.paintMode === 'add', () => this.onPaintModeChange('add'))
          this.choice('擦除', this.paintMode === 'erase', () => this.onPaintModeChange('erase'))
        }.width('100%')
        this.slider('直径', 'brush-radius', this.brushRadius * 2, 4, 320)
        this.slider('硬度', 'brush-hardness', this.brushHardness, 0, 100)
        this.slider('流量', 'brush-flow', this.brushFlow, 1, 100)
        Divider().color(this.tokens().divider)
        this.sectionTitle('新范围如何作用')
        Row({ space: 6 }) {
          this.choice('替换', this.combineMode === 'replace', () => this.onCombineModeChange('replace'))
          this.choice('并入', this.combineMode === 'union', () => this.onCombineModeChange('union'))
          this.choice('相交', this.combineMode === 'intersection', () => this.onCombineModeChange('intersection'))
          this.choice('减去', this.combineMode === 'subtract', () => this.onCombineModeChange('subtract'))
        }.width('100%')
        Text(lumenText('线性、径向、亮度、颜色和风光识别都按此方式与当前蒙版组合。', this.language))
          .width('100%').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary).maxLines(2)
        Divider().color(this.tokens().divider)
        this.sectionTitle('快速形状')
        Row({ space: 8 }) {
          this.ghost('全显', () => this.onAction('solid-show'))
          this.ghost('全隐', () => this.onAction('solid-hide'))
        }.width('100%')
        Row({ space: 8 }) {
          this.shapeChoice('线性', this.gradientMode === 'linear', () => this.onAction('linear'))
          this.shapeChoice('径向', this.gradientMode === 'radial', () => this.onAction('radial'))
        }.width('100%')
        if (this.gradientMode !== '') {
          Text(lumenText(this.gradientMode === 'linear'
            ? '在主画布上拖动两个手柄，调整渐变的角度、位置和过渡范围。'
            : '在主画布上拖动中心与范围手柄，调整径向渐变的位置和椭圆范围。', this.language))
            .width('100%').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().accent).maxLines(3)
          Column({ space: 5 }) {
            Row() {
              Text(lumenText('边缘硬度', this.language)).fontSize(LUMEN_METRICS.fontSm)
                .fontColor(this.tokens().textSecondary)
              Blank()
              Text(lumenText(`${Math.round(this.gradientHardness)}`, this.language))
                .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textPrimary)
            }.width('100%')
            Slider({ value: this.gradientHardness, min: 0, max: 100, step: 1 }).width('100%')
              .selectedColor(this.tokens().accent).enabled(!this.busy)
              .onChange((value: number, mode: SliderChangeMode) => {
                this.onParameterChange('gradient-hardness', value);
                if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
                  this.onGradientHardnessCommit();
                }
              })
          }.width('100%')
        }
        Divider().color(this.tokens().divider)
        if (this.supportsPixelRange) {
          this.sectionTitle('风光识别')
          Text(lumenText('在本机分析当前照片；复杂树枝、薄雾和灯光边界可继续用画笔修整。', this.language))
            .width('100%').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary).maxLines(3)
          Row({ space: 8 }) {
            this.ghost('天空', () => this.onAction('semantic-sky'))
            this.ghost('地景', () => this.onAction('semantic-ground'))
            this.ghost('星点', () => this.onAction('semantic-stars'))
          }.width('100%')
          if (this.semanticRunning) {
            Progress({ value: Math.round(this.semanticProgress * 100), total: 100, type: ProgressType.Linear })
              .width('100%').height(4).color(this.tokens().accent)
            Text(lumenText(`识别中 ${Math.round(this.semanticProgress * 100)}%`, this.language))
              .width('100%').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().accent)
          }
          Button(lumenText(this.semanticSettingsExpanded ? '收起识别设置' : '识别设置', this.language))
            .width('100%').height(34).fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textSecondary)
            .borderRadius(10).backgroundColor(this.tokens().control)
            .onClick(() => { this.semanticSettingsExpanded = !this.semanticSettingsExpanded; })
          if (this.semanticSettingsExpanded) {
            this.slider('天空灵敏度', 'sky-sensitivity', this.skySensitivity, 0, 100)
            this.slider('天空边缘羽化', 'sky-feather', this.skyFeather, 0, 64)
            this.slider('复杂边缘保护', 'sky-edge-protection', this.skyEdgeProtection, 0, 100)
            this.slider('星点灵敏度', 'star-sensitivity', this.starSensitivity, 0, 100)
            this.slider('星点半径', 'star-radius', this.starRadius, 0, 8, 0.1)
            this.slider('最低亮度', 'star-minimum-brightness', this.starMinimumBrightness, 0, 255)
          }
          Divider().color(this.tokens().divider)
          this.sectionTitle('亮度范围')
          this.slider('下限', 'luminance-minimum', this.luminanceMinimum, 0, 255)
          this.slider('上限', 'luminance-maximum', this.luminanceMaximum, 0, 255)
          this.slider('羽化', 'luminance-feather', this.luminanceFeather, 0, 255)
          Button(lumenText('按原图生成亮度蒙版', this.language)).width('100%').height(40).fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.tokens().accentText).backgroundColor(this.tokens().accent)
            .borderRadius(LUMEN_METRICS.radiusSm).enabled(!this.busy).onClick(() => this.onAction('luminance'))
          Divider().color(this.tokens().divider)
          this.sectionTitle('颜色范围 · RGB')
          this.slider('红', 'target-red', this.targetRed, 0, 255)
          this.slider('绿', 'target-green', this.targetGreen, 0, 255)
          this.slider('蓝', 'target-blue', this.targetBlue, 0, 255)
          this.slider('容差', 'color-tolerance', this.colorTolerance, 0, 220)
          this.slider('羽化', 'color-feather', this.colorFeather, 0, 220)
          Button(lumenText('按原图生成颜色蒙版', this.language)).width('100%').height(40).fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.tokens().accentText).backgroundColor(this.tokens().accent)
            .borderRadius(LUMEN_METRICS.radiusSm).enabled(!this.busy).onClick(() => this.onAction('color'))
        } else {
          Text(lumenText('亮度与颜色范围需要直接读取像素图层。当前层可使用画笔、全显/全隐、线性与径向蒙版。', this.language))
            .width('100%').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary).maxLines(4)
        }
        Divider().color(this.tokens().divider)
        Column({ space: 6 }) {
          Row() {
            Text(lumenText('蒙版密度', this.language)).fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textSecondary)
            Blank()
            Text(lumenText(`${Math.round(this.maskDensity)}%`, this.language)).fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.tokens().textPrimary)
          }.width('100%')
          Slider({ value: this.maskDensity, min: 0, max: 100, step: 1 }).width('100%')
            .selectedColor(this.tokens().accent)
            .onChange((value: number, mode: SliderChangeMode) => {
              this.onDensityChange(value);
              if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) this.onDensityCommit();
            })
        }.width('100%')
        Row({ space: 8 }) {
          this.ghost('复制蒙版', () => this.onAction('copy'))
          Button(lumenText(this.hasCopiedMask ? '粘贴蒙版' : '暂无复制蒙版', this.language)).layoutWeight(1).height(36)
            .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textPrimary).borderRadius(10)
            .backgroundColor(this.tokens().control).enabled(this.hasCopiedMask && !this.busy)
            .onClick(() => this.onAction('paste'))
        }.width('100%')
        Button(lumenText(this.overlayVisible ? '红色叠加 · 开' : '红色叠加 · 关', this.language)).width('100%').height(36)
          .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textPrimary).borderRadius(10)
          .backgroundColor(this.tokens().control).onClick(() => this.onOverlayVisibleChange(!this.overlayVisible))
        Row({ space: 8 }) {
          this.ghost(this.maskEnabled ? '停用' : '启用', () => this.onAction('toggle-enabled'))
          this.ghost('反相', () => this.onAction('invert'))
          Button(lumenText('移除', this.language)).layoutWeight(1).height(36).fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.tokens().danger).borderRadius(10).backgroundColor(this.tokens().dangerBg)
            .onClick(() => this.onAction('remove'))
        }.width('100%')
      }.width('100%').alignItems(HorizontalAlign.Start).padding({ right: 4, bottom: 18 })
    }.width('100%').height(Math.max(360, this.panelHeight - 120)).scrollBar(BarState.Off)
  }

  build() {
    Column({ space: 10 }) {
      Row() {
        Column({ space: 3 }) {
          Text(lumenText('蒙版编辑', this.language)).fontSize(LUMEN_METRICS.fontLg)
            .fontWeight(FontWeight.Medium).fontColor(this.tokens().textPrimary)
          Text(lumenText('直接在主画布上绘制或拖动渐变手柄', this.language))
            .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
        }.alignItems(HorizontalAlign.Start)
        Blank()
        Button(lumenText(this.semanticRunning ? '停止' : '完成', this.language)).height(38)
          .fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textPrimary)
          .backgroundColor(this.tokens().control).borderRadius(LUMEN_METRICS.radiusSm)
          .onClick(() => this.onAction(this.semanticRunning ? 'cancel-semantic' : 'close'))
      }.width('100%')
      if (this.message !== '') {
        Text(lumenText(this.message, this.language)).width('100%').fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.message.includes('失败') || this.message.includes('无法')
            ? this.tokens().danger : this.tokens().textSecondary).maxLines(3)
      }
      this.controls()
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
