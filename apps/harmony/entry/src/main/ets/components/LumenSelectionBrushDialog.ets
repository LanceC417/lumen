import { lumenText } from '../constants/LumenI18n';
import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { SelectionCombineMode, SelectionPoint } from '../models/SelectionContracts';

export type LumenSelectionBrushNumberId = 'feather' | 'radius' | 'hardness' | 'flow';

/**
 * 选区与像素画笔工作台的视图层。
 *
 * 触摸坐标换算、选区写入和逐像素笔刷仍由页面/服务完成；组件只绘制当前手势反馈并
 * 发出语义动作。这样以后调整 Pad 工具布局，不会碰到选区栅格化和撤销历史代码。
 */
@Component
export struct LumenSelectionBrushDialog {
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
  @Prop tool: string = 'brush';
  @Prop combineMode: SelectionCombineMode = 'replace';
  @Prop feather: number = 0;
  @Prop brushRadius: number = 36;
  @Prop brushHardness: number = 70;
  @Prop brushFlow: number = 80;
  @Prop useSelection: boolean = true;
  @Prop brushRed: number = 255;
  @Prop brushGreen: number = 255;
  @Prop brushBlue: number = 255;
  @Prop busy: boolean = false;
  @Prop cancellable: boolean = false;
  @Prop progress: number = 0;
  @Prop phase: string = '';
  @Prop message: string = '';
  @Prop selectionOperationCount: number = -1;
  @Prop shapeActive: boolean = false;
  @Prop shapeLeft: number = 0;
  @Prop shapeTop: number = 0;
  @Prop shapeWidth: number = 0;
  @Prop shapeHeight: number = 0;
  @Prop polygonPoints: SelectionPoint[] = [];
  @Prop cursorVisible: boolean = false;
  @Prop cursorX: number = 0;
  @Prop cursorY: number = 0;
  onClose: () => void = (): void => {};
  onCancelTask: () => void = (): void => {};
  onPreviewTouch: (event: TouchEvent) => void = (_event: TouchEvent): void => {};
  onToolChange: (tool: string) => void = (_tool: string): void => {};
  onCombineModeChange: (mode: SelectionCombineMode) => void = (_mode: SelectionCombineMode): void => {};
  onNumberChange: (id: LumenSelectionBrushNumberId, value: number) => void =
    (_id: LumenSelectionBrushNumberId, _value: number): void => {};
  onFinishPolygon: () => void = (): void => {};
  onUndoPolygonPoint: () => void = (): void => {};
  onInvertSelection: () => void = (): void => {};
  onClearSelection: () => void = (): void => {};
  onColorChange: (red: number, green: number, blue: number) => void =
    (_red: number, _green: number, _blue: number): void => {};
  onUseSelectionChange: (enabled: boolean) => void = (_enabled: boolean): void => {};

  private tokens(): LumenThemeTokens { return resolveLumenTheme(this.isDarkMode); }
  private editorScale(): number { return Math.min(this.renderedWidth / this.imageWidth, this.renderedHeight / this.imageHeight); }
  private polygonX(point: SelectionPoint): number { return this.imageOffsetX + point.x * this.editorScale(); }
  private polygonY(point: SelectionPoint): number { return this.imageOffsetY + point.y * this.editorScale(); }
  private featherMaximum(): number {
    return Math.max(10, Math.min(500, Math.round(Math.min(this.imageWidth, this.imageHeight) / 10)));
  }

  @Builder
  private ghost(label: string, action: () => void) {
    Button(lumenText(label, this.language)).height(36).padding({ left: 12, right: 12 }).fontSize(LUMEN_METRICS.fontXs)
      .fontColor(this.tokens().textPrimary).backgroundColor(this.tokens().control)
      .borderRadius(10).onClick(() => action())
  }

  @Builder
  private primary(label: string, enabled: boolean, action: () => void) {
    Button(lumenText(label, this.language)).height(40).padding({ left: 14, right: 14 }).fontSize(LUMEN_METRICS.fontXs)
      .fontColor(this.tokens().accentText).backgroundColor(this.tokens().accent)
      .borderRadius(10).enabled(enabled).onClick(() => action())
  }

  @Builder
  private toolButton(label: string, value: string) {
    Button(lumenText(label, this.language)).layoutWeight(1).height(34).fontSize(LUMEN_METRICS.fontXs)
      .fontColor(this.tool === value ? this.tokens().accentText : this.tokens().textSecondary)
      .backgroundColor(this.tool === value ? this.tokens().accent : this.tokens().control)
      .borderRadius(10).onClick(() => this.onToolChange(value))
  }

  @Builder
  private combineButton(label: string, value: SelectionCombineMode) {
    Button(lumenText(label, this.language)).layoutWeight(1).height(32).fontSize(LUMEN_METRICS.fontXs)
      .fontColor(this.combineMode === value ? this.tokens().accentText : this.tokens().textSecondary)
      .backgroundColor(this.combineMode === value ? this.tokens().accent : this.tokens().control)
      .borderRadius(9).onClick(() => this.onCombineModeChange(value))
  }

  @Builder
  private slider(label: string, id: LumenSelectionBrushNumberId, value: number,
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
  private colorSwatch(color: string, red: number, green: number, blue: number) {
    Button({ type: ButtonType.Circle }).width(30).height(30).backgroundColor(color)
      .border({
        width: this.brushRed === red && this.brushGreen === green && this.brushBlue === blue ? 3 : 1,
        color: this.brushRed === red && this.brushGreen === green && this.brushBlue === blue
          ? this.tokens().accent : this.tokens().borderStrong
      }).onClick(() => this.onColorChange(red, green, blue))
  }

  @Builder
  private preview() {
    Column({ space: 8 }) {
      Stack({ alignContent: Alignment.TopStart }) {
        Image(this.imageUri).width(this.renderedWidth).height(this.renderedHeight).objectFit(ImageFit.Fill)
          .position({ x: this.imageOffsetX, y: this.imageOffsetY })
        if (this.shapeActive && (this.tool === 'rectangle' || this.tool === 'ellipse')) {
          Column().width(Math.max(1, this.shapeWidth)).height(Math.max(1, this.shapeHeight))
            .border({ width: 2, color: this.tokens().accent }).borderRadius(this.tool === 'ellipse' ? 999 : 2)
            .backgroundColor('#142C8CFF').position({ x: this.shapeLeft, y: this.shapeTop })
        }
        ForEach(this.polygonPoints, (point: SelectionPoint) => {
          Circle().width(10).height(10).backgroundColor(this.tokens().accent)
            .border({ width: 2, color: '#FFFFFF' })
            .position({ x: this.polygonX(point) - 5, y: this.polygonY(point) - 5 })
        }, (point: SelectionPoint) => `${point.x}-${point.y}`)
        if (this.cursorVisible) {
          Circle().width(Math.max(8, this.brushRadius * 2 * this.editorScale()))
            .height(Math.max(8, this.brushRadius * 2 * this.editorScale())).backgroundColor(Color.Transparent)
            .border({ width: 1, color: '#FFFFFF' })
            .position({
              x: this.cursorX - Math.max(8, this.brushRadius * 2 * this.editorScale()) / 2,
              y: this.cursorY - Math.max(8, this.brushRadius * 2 * this.editorScale()) / 2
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
        Text(lumenText(this.selectionOperationCount < 0 ? '无活动选区' : `活动选区 · ${this.selectionOperationCount} 步`, this.language))
          .fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.selectionOperationCount < 0 ? this.tokens().textTertiary : this.tokens().accent)
        Blank()
        Text(lumenText(`${this.imageWidth} × ${this.imageHeight}`, this.language)).fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.tokens().textTertiary)
      }.width('100%')
    }.width(this.previewWidth).alignItems(HorizontalAlign.Start)
  }

  @Builder
  private controls() {
    Scroll() {
      Column({ space: 12 }) {
        Text(lumenText('工具', this.language)).width('100%').fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
          .fontColor(this.tokens().textPrimary)
        Row({ space: 6 }) {
          this.toolButton('矩形', 'rectangle')
          this.toolButton('椭圆', 'ellipse')
          this.toolButton('多边形', 'polygon')
        }.width('100%')
        Row({ space: 6 }) {
          this.toolButton('画笔', 'brush')
          this.toolButton('橡皮', 'eraser')
        }.width('100%')
        if (this.tool === 'rectangle' || this.tool === 'ellipse' || this.tool === 'polygon') {
          Text(lumenText('组合方式', this.language)).width('100%').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textSecondary)
          Row({ space: 5 }) {
            this.combineButton('新建', 'replace')
            this.combineButton('添加', 'add')
            this.combineButton('减去', 'subtract')
            this.combineButton('相交', 'intersect')
          }.width('100%')
          this.slider('羽化', 'feather', this.feather, 0, this.featherMaximum())
          if (this.tool === 'polygon') {
            Row({ space: 8 }) {
              this.primary('完成多边形', this.polygonPoints.length >= 3, () => this.onFinishPolygon())
              this.ghost('撤销顶点', () => this.onUndoPolygonPoint())
            }.width('100%')
          }
          Row({ space: 8 }) {
            this.ghost('反选', () => this.onInvertSelection())
            this.ghost('清除选区', () => this.onClearSelection())
          }.width('100%')
        } else {
          this.slider('直径', 'radius', this.brushRadius * 2, 4, 500)
          this.slider('硬度', 'hardness', this.brushHardness, 0, 100)
          this.slider('流量', 'flow', this.brushFlow, 1, 100)
          if (this.tool === 'brush') {
            Text(lumenText('颜色', this.language)).width('100%').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textSecondary)
            Row({ space: 8 }) {
              this.colorSwatch('#FFFFFF', 255, 255, 255)
              this.colorSwatch('#111111', 17, 17, 17)
              this.colorSwatch('#E85D5D', 232, 93, 93)
              this.colorSwatch('#F2B35D', 242, 179, 93)
              this.colorSwatch('#4F8FEA', 79, 143, 234)
              this.colorSwatch('#5EBB83', 94, 187, 131)
            }
          }
          Button(lumenText(this.useSelection ? '活动选区限制：开' : '活动选区限制：关', this.language)).width('100%').height(36)
            .fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.useSelection ? this.tokens().accentText : this.tokens().textSecondary)
            .backgroundColor(this.useSelection ? this.tokens().accent : this.tokens().control)
            .borderRadius(10).onClick(() => this.onUseSelectionChange(!this.useSelection))
        }
        if (this.message !== '') {
          Text(lumenText(this.message, this.language)).width('100%').fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.message.includes('失败') || this.message.includes('无效')
              ? this.tokens().danger : this.tokens().textSecondary).maxLines(4)
        }
      }.width('100%').alignItems(HorizontalAlign.Start).padding({ right: 4 })
    }.width(310).height(this.previewHeight).scrollable(ScrollDirection.Vertical).scrollBar(BarState.Auto)
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor(this.tokens().shadow).onClick(() => this.onClose())
      Column() {
        Row() {
          Column({ space: 3 }) {
            Text(lumenText('选区与像素画笔', this.language)).fontSize(LUMEN_METRICS.fontXl).fontWeight(FontWeight.Medium)
              .fontColor(this.tokens().textPrimary)
            Text(lumenText('拖动或轻触建立选区；用手指涂抹即可使用画笔与橡皮。', this.language))
              .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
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
        }
          .width('100%').alignItems(VerticalAlign.Top).padding(18)
      }.width(this.modalWidth).borderRadius(14).backgroundColor(this.tokens().panelElevated)
        .border({ width: 1, color: this.tokens().borderStrong }).clip(true)
    }.width('100%').height('100%')
  }
}
