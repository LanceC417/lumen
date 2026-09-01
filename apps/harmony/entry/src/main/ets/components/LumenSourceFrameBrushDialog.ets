import { lumenText } from '../constants/LumenI18n';
import { LumenIcon } from './LumenIcon';
import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { SourceFrameBrushSource } from '../models/SourceFrameBrushContracts';

export type LumenSourceFrameBrushNumberId = 'radius' | 'hardness' | 'flow';

/** HDR/景深来源帧逐像素刷的纯视图；配准数据和像素提交不进入组件。 */
@Component
export struct LumenSourceFrameBrushDialog {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop modalWidth: number = 1040;
  @Prop previewWidth: number = 700;
  @Prop previewHeight: number = 500;
  @Prop imageUri: string = '';
  @Prop imageWidth: number = 900;
  @Prop imageHeight: number = 600;
  @Prop renderedWidth: number = 700;
  @Prop renderedHeight: number = 466;
  @Prop imageOffsetX: number = 0;
  @Prop imageOffsetY: number = 0;
  @Prop imageScale: number = 1;
  @Prop busy: boolean = false;
  @Prop cancellable: boolean = false;
  @Prop progress: number = 0;
  @Prop phase: string = '';
  @Prop message: string = '';
  @Prop sources: SourceFrameBrushSource[] = [];
  @Prop selectedAssetId: string = '';
  @Prop strokeCount: number = 0;
  @Prop cursorVisible: boolean = false;
  @Prop cursorX: number = 0;
  @Prop cursorY: number = 0;
  @Prop brushRadius: number = 36;
  @Prop brushHardness: number = 70;
  @Prop brushFlow: number = 80;
  @Prop useSelection: boolean = true;
  onClose: () => void = (): void => {};
  onCancelTask: () => void = (): void => {};
  onPreviewTouch: (event: TouchEvent) => void = (_event: TouchEvent): void => {};
  onSelectSource: (source: SourceFrameBrushSource) => void = (_source: SourceFrameBrushSource): void => {};
  onNumberChange: (id: LumenSourceFrameBrushNumberId, value: number) => void =
    (_id: LumenSourceFrameBrushNumberId, _value: number): void => {};
  onUseSelectionChange: (enabled: boolean) => void = (_enabled: boolean): void => {};
  onUndo: () => void = (): void => {};
  onCommit: () => void = (): void => {};

  private tokens(): LumenThemeTokens { return resolveLumenTheme(this.isDarkMode); }

  @Builder
  private ghost(label: string, action: () => void) {
    Button(lumenText(label, this.language)).height(36).padding({ left: 12, right: 12 }).fontSize(LUMEN_METRICS.fontXs)
      .fontColor(this.tokens().textPrimary).backgroundColor(this.tokens().control)
      .borderRadius(10).onClick(() => action())
  }

  @Builder
  private slider(label: string, id: LumenSourceFrameBrushNumberId, value: number,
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
  private preview() {
    Column({ space: 9 }) {
      Stack({ alignContent: Alignment.TopStart }) {
        Image(this.imageUri).width(this.renderedWidth).height(this.renderedHeight).objectFit(ImageFit.Fill)
          .position({ x: this.imageOffsetX, y: this.imageOffsetY })
        if (this.cursorVisible) {
          Circle().width(Math.max(8, this.brushRadius * 2 * this.imageScale))
            .height(Math.max(8, this.brushRadius * 2 * this.imageScale)).backgroundColor(Color.Transparent)
            .border({ width: 1, color: '#FFFFFF' })
            .position({
              x: this.cursorX - Math.max(8, this.brushRadius * 2 * this.imageScale) / 2,
              y: this.cursorY - Math.max(8, this.brushRadius * 2 * this.imageScale) / 2
            })
        }
        Column().width(this.previewWidth).height(this.previewHeight).backgroundColor(Color.Transparent)
          .onTouch((event: TouchEvent) => this.onPreviewTouch(event))
        if (this.busy) {
          Column({ space: 10 }) {
            Progress({ value: this.progress, total: 100, type: ProgressType.Linear })
              .width(260).height(4).color(this.tokens().accent)
            Text(lumenText(`${this.phase === '' ? '处理中' : this.phase} · ${this.progress}%`, this.language))
              .fontSize(LUMEN_METRICS.fontXs).fontColor('#FFFFFF')
          }.justifyContent(FlexAlign.Center).width(this.previewWidth).height(this.previewHeight)
            .backgroundColor('#66000000')
        }
      }.width(this.previewWidth).height(this.previewHeight).borderRadius(12).clip(true)
        .backgroundColor('#111418').border({ width: 1, color: this.tokens().borderStrong })
      Row() {
        Text(lumenText(`暂存 ${this.strokeCount} 笔 · 尚未写入项目`, this.language)).fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.strokeCount > 0 ? this.tokens().accent : this.tokens().textTertiary)
        Blank()
        Text(lumenText(`${this.imageWidth} × ${this.imageHeight}`, this.language)).fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.tokens().textTertiary)
      }.width('100%')
      if (this.message !== '') {
        Text(lumenText(this.message, this.language)).width('100%').fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.message.includes('失败') || this.message.includes('无法') ||
            this.message.includes('阻止') || this.message.includes('变化')
            ? this.tokens().danger : this.tokens().textSecondary).maxLines(2)
      }
    }.width(this.previewWidth).alignItems(HorizontalAlign.Start)
  }

  @Builder
  private controls() {
    Scroll() {
      Column({ space: 12 }) {
        Text(lumenText('指定来源帧', this.language)).width('100%').fontSize(LUMEN_METRICS.fontSm)
          .fontWeight(FontWeight.Medium).fontColor(this.tokens().textPrimary)
        Column({ space: 6 }) {
          ForEach(this.sources, (source: SourceFrameBrushSource) => {
            Row({ space: 8 }) {
              LumenIcon({
                name: source.assetId === this.selectedAssetId ? 'mask' : 'image', iconSize: 16,
                color: source.assetId === this.selectedAssetId ? this.tokens().iconActive : this.tokens().icon
              })
              Column({ space: 2 }) {
                Text(source.displayName).width('100%').fontSize(LUMEN_METRICS.fontXs)
                  .fontColor(this.tokens().textPrimary).maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                if (source.isReference) {
                  Text(lumenText('合成参考帧', this.language)).fontSize(10).fontColor(this.tokens().accent)
                }
              }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            }.width('100%').height(source.isReference ? 48 : 42).padding({ left: 10, right: 10 })
              .borderRadius(9).backgroundColor(source.assetId === this.selectedAssetId
                ? this.tokens().layerRowActive : this.tokens().panelStrong)
              .border({ width: source.assetId === this.selectedAssetId ? 1 : 0, color: this.tokens().accent })
              .onClick(() => { if (!this.busy) this.onSelectSource(source); })
          }, (source: SourceFrameBrushSource) => `${source.assetId}-${this.selectedAssetId}`)
        }.width('100%')
        Divider().color(this.tokens().divider)
        Text(lumenText('画笔', this.language)).width('100%').fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
          .fontColor(this.tokens().textPrimary)
        this.slider('直径', 'radius', this.brushRadius * 2, 4, 500)
        this.slider('硬度', 'hardness', this.brushHardness, 0, 100)
        this.slider('流量', 'flow', this.brushFlow, 1, 100)
        Button(lumenText(this.useSelection ? '活动选区限制 · 开' : '活动选区限制 · 关', this.language)).width('100%').height(36)
          .fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.useSelection ? this.tokens().accentText : this.tokens().textSecondary)
          .backgroundColor(this.useSelection ? this.tokens().accent : this.tokens().control)
          .borderRadius(10).onClick(() => this.onUseSelectionChange(!this.useSelection))
        Text(lumenText('每次落笔都会保存可撤销的暂存结果；取消不会改动原图，提交后才更新结果图层。', this.language))
          .width('100%').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary).maxLines(5)
        Divider().color(this.tokens().divider)
        Row({ space: 8 }) {
          this.ghost('撤销一笔', () => this.onUndo())
          this.ghost('取消全部', () => this.onClose())
        }.width('100%')
        Button(lumenText(this.strokeCount === 0 ? '先在照片上涂抹' : `提交 ${this.strokeCount} 笔到项目`, this.language))
          .width('100%').height(40).fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().accentText)
          .backgroundColor(this.tokens().accent).borderRadius(10).enabled(!this.busy && this.strokeCount > 0)
          .onClick(() => this.onCommit())
      }.width('100%').alignItems(HorizontalAlign.Start).padding({ right: 4, bottom: 10 })
    }.width(300).height(this.previewHeight).scrollBar(BarState.Auto)
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor(this.tokens().shadow).onClick(() => this.onClose())
      Column() {
        Row() {
          Column({ space: 3 }) {
            Text(lumenText('来源帧逐像素刷', this.language)).fontSize(LUMEN_METRICS.fontXl).fontWeight(FontWeight.Medium)
              .fontColor(this.tokens().textPrimary)
            Text(lumenText('在 HDR / 景深成片上涂抹，选择该区域采用的来源照片；已有调色、几何与蒙版保持不变。', this.language))
              .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary).maxLines(2)
          }.alignItems(HorizontalAlign.Start)
          Blank()
          if (this.busy && this.cancellable) {
            this.ghost('停止当前笔触', () => this.onCancelTask())
          } else {
            this.ghost('取消并关闭', () => this.onClose())
          }
        }.width('100%').padding({ left: 20, right: 20, top: 16, bottom: 14 })
          .border({ width: { bottom: 1 }, color: this.tokens().divider })
        Row({ space: 16 }) {
          this.preview()
          this.controls()
        }.width('100%').alignItems(VerticalAlign.Top).padding(18)
      }.width(this.modalWidth).borderRadius(14).backgroundColor(this.tokens().panelElevated)
        .border({ width: 1, color: this.tokens().borderStrong }).clip(true)
    }.width('100%').height('100%')
  }
}
