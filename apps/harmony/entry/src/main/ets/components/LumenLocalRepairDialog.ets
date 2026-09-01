import { lumenText } from '../constants/LumenI18n';
import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';

export type LumenLocalRepairMode = 'heal' | 'clone';
export type LumenLocalRepairNumberId = 'radius' | 'hardness' | 'opacity';

/** 局部修复工作台视图；像素采样、笔触执行和撤销资产均由页面服务层处理。 */
@Component
export struct LumenLocalRepairDialog {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop modalWidth: number = 1000;
  @Prop previewWidth: number = 700;
  @Prop previewHeight: number = 500;
  @Prop imageUri: string = '';
  @Prop imageWidth: number = 900;
  @Prop imageHeight: number = 600;
  @Prop renderedWidth: number = 700;
  @Prop renderedHeight: number = 466;
  @Prop imageOffsetX: number = 0;
  @Prop imageOffsetY: number = 0;
  @Prop mode: LumenLocalRepairMode = 'heal';
  @Prop busy: boolean = false;
  @Prop cancellable: boolean = false;
  @Prop progress: number = 0;
  @Prop phase: string = '';
  @Prop message: string = '';
  @Prop pickingSource: boolean = false;
  @Prop sourceReady: boolean = false;
  @Prop sourceX: number = 0;
  @Prop sourceY: number = 0;
  @Prop sourcePreviewX: number = 0;
  @Prop sourcePreviewY: number = 0;
  @Prop cursorVisible: boolean = false;
  @Prop cursorX: number = 0;
  @Prop cursorY: number = 0;
  @Prop brushPreviewDiameter: number = 20;
  @Prop brushRadius: number = 36;
  @Prop brushHardness: number = 70;
  @Prop brushOpacity: number = 100;
  onClose: () => void = (): void => {};
  onCancelTask: () => void = (): void => {};
  onPreviewTouch: (event: TouchEvent) => void = (_event: TouchEvent): void => {};
  onModeChange: (mode: LumenLocalRepairMode) => void = (_mode: LumenLocalRepairMode): void => {};
  onBeginSourcePick: () => void = (): void => {};
  onNumberChange: (id: LumenLocalRepairNumberId, value: number) => void =
    (_id: LumenLocalRepairNumberId, _value: number): void => {};

  private tokens(): LumenThemeTokens { return resolveLumenTheme(this.isDarkMode); }

  @Builder
  private choice(label: string, selected: boolean, action: () => void) {
    Button(lumenText(label, this.language)).layoutWeight(1).height(34).fontSize(LUMEN_METRICS.fontSm)
      .fontColor(selected ? this.tokens().accentText : this.tokens().textPrimary)
      .backgroundColor(selected ? this.tokens().accent : this.tokens().control)
      .borderRadius(10).onClick(() => action())
  }

  @Builder
  private slider(label: string, id: LumenLocalRepairNumberId, value: number,
    minimum: number, maximum: number) {
    Column({ space: 5 }) {
      Row() {
        Text(lumenText(label, this.language)).fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textSecondary)
        Blank()
        Text(lumenText(`${Math.round(value)}`, this.language)).fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textPrimary)
      }.width('100%')
      Slider({ value, min: minimum, max: maximum, step: 1 }).width('100%')
        .selectedColor(this.tokens().accent).onChange((nextValue: number) => this.onNumberChange(id, nextValue))
    }.width('100%')
  }

  @Builder
  private ghost(label: string, action: () => void) {
    Button(lumenText(label, this.language)).height(36).padding({ left: 12, right: 12 }).fontSize(LUMEN_METRICS.fontXs)
      .fontColor(this.tokens().textPrimary).backgroundColor(this.tokens().control)
      .borderRadius(10).onClick(() => action())
  }

  @Builder
  private preview() {
    Column({ space: 10 }) {
      Stack({ alignContent: Alignment.TopStart }) {
        Image(this.imageUri).width(this.renderedWidth).height(this.renderedHeight).objectFit(ImageFit.Fill)
          .position({ x: this.imageOffsetX, y: this.imageOffsetY })
        if (this.sourceReady) {
          Circle().width(18).height(18).backgroundColor(Color.Transparent)
            .border({ width: 2, color: '#FFD166' })
            .position({ x: this.sourcePreviewX - 9, y: this.sourcePreviewY - 9 })
        }
        if (this.cursorVisible) {
          Circle().width(this.brushPreviewDiameter).height(this.brushPreviewDiameter)
            .backgroundColor(Color.Transparent).border({ width: 1, color: '#FFFFFF' })
            .position({
              x: this.cursorX - this.brushPreviewDiameter / 2,
              y: this.cursorY - this.brushPreviewDiameter / 2
            })
        }
        Column().width(this.previewWidth).height(this.previewHeight).backgroundColor(Color.Transparent)
          .onTouch((event: TouchEvent) => this.onPreviewTouch(event))
        if (this.busy) {
          Column({ space: 10 }) {
            Progress({ value: this.progress, total: 100, type: ProgressType.Linear })
              .width(240).height(4).color(this.tokens().accent)
            Text(lumenText(`${this.phase === '' ? '处理中' : this.phase} · ${this.progress}%`, this.language))
              .fontSize(LUMEN_METRICS.fontXs).fontColor('#FFFFFF')
          }.justifyContent(FlexAlign.Center).width(this.previewWidth).height(this.previewHeight)
            .backgroundColor('#66000000')
        }
      }.width(this.previewWidth).height(this.previewHeight).borderRadius(12).clip(true)
        .backgroundColor('#111418').border({ width: 1, color: this.tokens().borderStrong })
      Row() {
        Text(lumenText(this.pickingSource ? '轻点照片设置取样点' :
          (this.mode === 'clone' ? '固定取样偏移' : '邻近区域自动取样'), this.language))
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.pickingSource ? this.tokens().accent : this.tokens().textSecondary)
        Blank()
        Text(lumenText(`${this.imageWidth} × ${this.imageHeight}`, this.language)).fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.tokens().textTertiary)
      }.width('100%')
      if (this.message !== '') {
        Text(lumenText(this.message, this.language)).width('100%').fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.message.includes('失败') || this.message.includes('无法')
            ? this.tokens().danger : this.tokens().textSecondary).maxLines(2)
      }
    }.width(this.previewWidth).alignItems(HorizontalAlign.Start)
  }

  @Builder
  private controls() {
    Scroll() {
      Column({ space: 12 }) {
        Text(lumenText('工具', this.language)).width('100%').fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
          .fontColor(this.tokens().textPrimary)
        Row({ space: 8 }) {
          this.choice('修复', this.mode === 'heal', () => this.onModeChange('heal'))
          this.choice('克隆', this.mode === 'clone', () => this.onModeChange('clone'))
        }.width('100%')
        if (this.mode === 'clone') {
          Button(lumenText(this.pickingSource ? '请在照片上轻点' : '重新设置取样点', this.language)).width('100%').height(40)
            .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().accentText)
            .backgroundColor(this.tokens().accent).borderRadius(10)
            .enabled(!this.busy && !this.pickingSource).onClick(() => this.onBeginSourcePick())
          if (this.sourceReady) {
            Text(lumenText(`取样 · ${Math.round(this.sourceX)}, ${Math.round(this.sourceY)}`, this.language)).width('100%')
              .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
          }
        }
        Divider().color(this.tokens().divider)
        Text(lumenText('笔刷', this.language)).width('100%').fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
          .fontColor(this.tokens().textPrimary)
        this.slider('直径', 'radius', this.brushRadius * 2, 4, 400)
        this.slider('硬度', 'hardness', this.brushHardness, 0, 100)
        this.slider('不透明度', 'opacity', this.brushOpacity, 1, 100)
        Divider().color(this.tokens().divider)
        Text(lumenText(this.mode === 'clone'
          ? '克隆会保持取样点与笔触起点的相对距离，适合移除重复物体或复制纹理。'
          : '修复会自动选择邻近纹理并融合亮度与颜色，适合传感器灰尘、飞鸟和小型杂物。', this.language))
          .width('100%').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary).maxLines(5)
        Text(lumenText('处理发生在图层原始像素上，现有调色、蒙版、几何与混合参数会完整保留。', this.language))
          .width('100%').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary).maxLines(4)
      }.width('100%').alignItems(HorizontalAlign.Start).padding({ right: 4 })
    }.width(280).height(this.previewHeight).scrollable(ScrollDirection.Vertical).scrollBar(BarState.Auto)
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor(this.tokens().shadow).onClick(() => this.onClose())
      Column() {
        Row() {
          Column({ space: 3 }) {
            Text(lumenText(this.mode === 'clone' ? '克隆像素' : '局部修复', this.language)).fontSize(LUMEN_METRICS.fontXl)
              .fontWeight(FontWeight.Medium).fontColor(this.tokens().textPrimary)
            Text(lumenText('直接触摸照片完成取样与涂抹；每次笔触都会生成可撤销的新像素资产。', this.language))
              .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary).maxLines(2)
          }.alignItems(HorizontalAlign.Start)
          Blank()
          if (this.busy && this.cancellable) {
            this.ghost('取消处理', () => this.onCancelTask())
          } else {
            this.ghost('关闭', () => this.onClose())
          }
        }.width('100%').padding({ left: 20, right: 20, top: 16, bottom: 14 })
          .border({ width: { bottom: 1 }, color: this.tokens().divider })
        Row({ space: 16 }) {
          this.preview()
          this.controls()
        }.width('100%').alignItems(VerticalAlign.Top).padding(18)
      }.width(this.modalWidth).borderRadius(14).backgroundColor(this.tokens().panelElevated)
        .border({ width: 1, color: this.tokens().border }).clip(true)
    }.width('100%').height('100%')
  }
}
