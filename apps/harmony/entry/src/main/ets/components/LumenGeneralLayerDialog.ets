import { lumenText } from '../constants/LumenI18n';
import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { FontChoice, FontChoiceSource } from '../models/FontContracts';

export type LumenGeneralLayerMode = 'text' | 'shape';

/** 文字与形状编辑共用的草稿。只描述用户输入，不包含会话或本地文件句柄。 */
export interface LumenGeneralLayerDraft {
  textContent: string;
  textFontSize: number;
  textColor: string;
  textFontFamily: string;
  textFontUri: string;
  textFontSource: FontChoiceSource;
  textFontWeight: string;
  textAlignment: string;
  textLetterSpacing: number;
  textLineHeight: number;
  textShadowEnabled: boolean;
  textShadowColor: string;
  textShadowBlur: number;
  textShadowOffsetX: number;
  textShadowOffsetY: number;
  shapeType: string;
  shapeFillColor: string;
  shapeStrokeColor: string;
  shapeStrokeWidth: number;
  shapeWidth: number;
  shapeHeight: number;
}

export interface LumenFontImportResult {
  choice?: FontChoice;
  message: string;
}

export function createDefaultLumenGeneralLayerDraft(): LumenGeneralLayerDraft {
  return {
    textContent: '文字', textFontSize: 64, textColor: '#FFFFFF', textFontFamily: 'HarmonyOS Sans',
    textFontUri: '', textFontSource: 'default', textFontWeight: 'regular', textAlignment: 'left',
    textLetterSpacing: 0, textLineHeight: 1.35, textShadowEnabled: false,
    textShadowColor: '#80000000', textShadowBlur: 8, textShadowOffsetX: 4, textShadowOffsetY: 4,
    shapeType: 'rectangle', shapeFillColor: '#2C8CFF', shapeStrokeColor: '#FFFFFF',
    shapeStrokeWidth: 0, shapeWidth: 640, shapeHeight: 360
  };
}

/**
 * 文字/形状图层的编辑表单。
 *
 * 二十余个输入值全部属于“弹窗尚未确认的草稿”，因此由组件本地持有；Index 只保留
 * 一个初始草稿并在确认时接收完整结果。这样输入字符或拖动滑块不会让编辑器根组件
 * 的数百个状态一起参与依赖更新，也避免业务页面继续膨胀。
 */
@Component
export struct LumenGeneralLayerDialog {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop modalWidth: number = 640;
  @Prop mode: LumenGeneralLayerMode = 'text';
  @Prop editing: boolean = false;
  @Prop busy: boolean = false;
  @Prop message: string = '';
  @Prop initialDraft: LumenGeneralLayerDraft = createDefaultLumenGeneralLayerDraft();
  @Prop initialFontChoices: FontChoice[] = [];
  @State private draft: LumenGeneralLayerDraft = createDefaultLumenGeneralLayerDraft();
  @State private fontChoices: FontChoice[] = [];
  @State private fontImportBusy: boolean = false;
  @State private localMessage: string = '';
  onClose: () => void = (): void => {};
  onConfirm: (draft: LumenGeneralLayerDraft) => void = (_draft: LumenGeneralLayerDraft): void => {};
  onImportFont: () => Promise<LumenFontImportResult> = async (): Promise<LumenFontImportResult> => {
    return { message: '暂时无法导入字体' };
  };

  aboutToAppear(): void {
    this.draft = this.copyDraft(this.initialDraft);
    this.fontChoices = this.initialFontChoices.slice();
    this.localMessage = '';
  }

  private tokens(): LumenThemeTokens { return resolveLumenTheme(this.isDarkMode); }

  private copyDraft(source: LumenGeneralLayerDraft): LumenGeneralLayerDraft {
    return {
      textContent: source.textContent, textFontSize: source.textFontSize, textColor: source.textColor,
      textFontFamily: source.textFontFamily, textFontUri: source.textFontUri,
      textFontSource: source.textFontSource, textFontWeight: source.textFontWeight,
      textAlignment: source.textAlignment, textLetterSpacing: source.textLetterSpacing,
      textLineHeight: source.textLineHeight, textShadowEnabled: source.textShadowEnabled,
      textShadowColor: source.textShadowColor, textShadowBlur: source.textShadowBlur,
      textShadowOffsetX: source.textShadowOffsetX, textShadowOffsetY: source.textShadowOffsetY,
      shapeType: source.shapeType, shapeFillColor: source.shapeFillColor,
      shapeStrokeColor: source.shapeStrokeColor, shapeStrokeWidth: source.shapeStrokeWidth,
      shapeWidth: source.shapeWidth, shapeHeight: source.shapeHeight
    };
  }

  private updateDraft(next: LumenGeneralLayerDraft): void { this.draft = next; }

  private appendFontChoice(choice: FontChoice): void {
    for (let index = 0; index < this.fontChoices.length; index += 1) {
      if (this.fontChoices[index].id === choice.id ||
        (this.fontChoices[index].family === choice.family && this.fontChoices[index].uri === choice.uri)) return;
    }
    const choices = this.fontChoices.slice();
    choices.push(choice);
    this.fontChoices = choices;
  }

  private selectFont(choice: FontChoice): void {
    const next = this.copyDraft(this.draft);
    next.textFontFamily = choice.family;
    next.textFontUri = choice.uri;
    next.textFontSource = choice.source;
    this.updateDraft(next);
    this.localMessage = choice.source === 'default' ? '使用系统默认字体' : `已选择字体：${choice.family}`;
  }

  private fontSelected(choice: FontChoice): boolean {
    return choice.source === this.draft.textFontSource && choice.uri === this.draft.textFontUri &&
      choice.family === this.draft.textFontFamily;
  }

  private async importFont(): Promise<void> {
    if (this.fontImportBusy || this.busy) return;
    this.fontImportBusy = true;
    this.localMessage = '请选择 TTF 或 OTF 字体文件';
    try {
      const result = await this.onImportFont();
      this.localMessage = result.message;
      if (result.choice !== undefined) {
        this.appendFontChoice(result.choice);
        this.selectFont(result.choice);
        this.localMessage = result.message;
      }
    } finally {
      this.fontImportBusy = false;
    }
  }

  @Builder
  private choice(label: string, selected: boolean, action: () => void) {
    Button(lumenText(label, this.language)).layoutWeight(1).height(34).fontSize(LUMEN_METRICS.fontSm)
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

  @Builder
  private textControls() {
    TextArea({ placeholder: lumenText('输入文字，最多 16 行', this.language), text: this.draft.textContent })
      .width('100%').height(110).fontSize(LUMEN_METRICS.fontMd).fontColor(this.tokens().textPrimary)
      .backgroundColor(this.tokens().control).borderRadius(LUMEN_METRICS.radiusSm)
      .onChange((value: string) => { const next = this.copyDraft(this.draft); next.textContent = value; this.updateDraft(next); })
    this.slider('字号', this.draft.textFontSize, 8, 240, (value: number) => {
      const next = this.copyDraft(this.draft); next.textFontSize = Math.round(value); this.updateDraft(next);
    })
    Row() {
      Text(lumenText('字体', this.language)).fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
      Blank()
      Text(this.draft.textFontFamily).fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textSecondary)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
    }.width('100%')
    Scroll() {
      Row({ space: 8 }) {
        ForEach(this.fontChoices, (font: FontChoice) => {
          Button(lumenText(font.label, this.language)).height(34).padding({ left: 12, right: 12 }).fontSize(LUMEN_METRICS.fontSm)
            .fontFamily(font.family)
            .fontColor(this.fontSelected(font) ? this.tokens().accentText : this.tokens().textPrimary)
            .backgroundColor(this.fontSelected(font) ? this.tokens().accent : this.tokens().control)
            .borderRadius(LUMEN_METRICS.radiusPill).onClick(() => this.selectFont(font))
        }, (font: FontChoice) => font.id)
      }.height(40)
    }.width('100%').height(40).scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
    Row({ space: 10 }) {
      Button(lumenText(this.fontImportBusy ? '正在导入字体' : '导入 TTF / OTF', this.language)).height(36)
        .padding({ left: 12, right: 12 }).fontSize(LUMEN_METRICS.fontSm)
        .fontColor(this.tokens().textPrimary).backgroundColor(this.tokens().control)
        .borderRadius(LUMEN_METRICS.radiusSm).enabled(!this.fontImportBusy && !this.busy)
        .onClick(() => { void this.importFont(); })
      Text(this.draft.textContent.trim() === '' ? '山河日月 Lumen' : this.draft.textContent)
        .layoutWeight(1).height(36).fontSize(18).fontFamily(this.draft.textFontFamily)
        .fontColor(this.draft.textColor).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        .padding({ left: 10, right: 10 }).borderRadius(LUMEN_METRICS.radiusSm)
        .backgroundColor(this.tokens().canvas)
    }.width('100%')
    Row({ space: 8 }) {
      this.choice('常规', this.draft.textFontWeight === 'regular', () => { const next = this.copyDraft(this.draft); next.textFontWeight = 'regular'; this.updateDraft(next); })
      this.choice('中等', this.draft.textFontWeight === 'medium', () => { const next = this.copyDraft(this.draft); next.textFontWeight = 'medium'; this.updateDraft(next); })
      this.choice('粗体', this.draft.textFontWeight === 'bold', () => { const next = this.copyDraft(this.draft); next.textFontWeight = 'bold'; this.updateDraft(next); })
    }.width('100%')
    Row({ space: 8 }) {
      this.choice('左对齐', this.draft.textAlignment === 'left', () => { const next = this.copyDraft(this.draft); next.textAlignment = 'left'; this.updateDraft(next); })
      this.choice('居中', this.draft.textAlignment === 'center', () => { const next = this.copyDraft(this.draft); next.textAlignment = 'center'; this.updateDraft(next); })
      this.choice('右对齐', this.draft.textAlignment === 'right', () => { const next = this.copyDraft(this.draft); next.textAlignment = 'right'; this.updateDraft(next); })
    }.width('100%')
    this.slider('字距', this.draft.textLetterSpacing, -10, 40, (value: number) => {
      const next = this.copyDraft(this.draft); next.textLetterSpacing = Math.round(value * 10) / 10; this.updateDraft(next);
    }, 0.1)
    this.slider('行距', this.draft.textLineHeight * 100, 80, 250, (value: number) => {
      const next = this.copyDraft(this.draft); next.textLineHeight = Math.round(value) / 100; this.updateDraft(next);
    })
    Text(lumenText('文字颜色', this.language)).fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
    TextInput({ placeholder: lumenText('#RRGGBB 或 #AARRGGBB', this.language), text: this.draft.textColor }).width('100%').height(42)
      .fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textPrimary).backgroundColor(this.tokens().control)
      .borderRadius(LUMEN_METRICS.radiusSm)
      .onChange((value: string) => { const next = this.copyDraft(this.draft); next.textColor = value; this.updateDraft(next); })
    Row({ space: 8 }) {
      this.choice('无阴影', !this.draft.textShadowEnabled, () => { const next = this.copyDraft(this.draft); next.textShadowEnabled = false; this.updateDraft(next); })
      this.choice('开启阴影', this.draft.textShadowEnabled, () => { const next = this.copyDraft(this.draft); next.textShadowEnabled = true; this.updateDraft(next); })
    }.width('100%')
    if (this.draft.textShadowEnabled) {
      Text(lumenText('阴影颜色', this.language)).fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
      TextInput({ placeholder: lumenText('#RRGGBB 或 #AARRGGBB', this.language), text: this.draft.textShadowColor }).width('100%').height(42)
        .fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textPrimary).backgroundColor(this.tokens().control)
        .borderRadius(LUMEN_METRICS.radiusSm)
        .onChange((value: string) => { const next = this.copyDraft(this.draft); next.textShadowColor = value; this.updateDraft(next); })
      this.slider('阴影模糊', this.draft.textShadowBlur, 0, 40, (value: number) => { const next = this.copyDraft(this.draft); next.textShadowBlur = Math.round(value); this.updateDraft(next); })
      this.slider('阴影横向', this.draft.textShadowOffsetX, -50, 50, (value: number) => { const next = this.copyDraft(this.draft); next.textShadowOffsetX = Math.round(value); this.updateDraft(next); })
      this.slider('阴影纵向', this.draft.textShadowOffsetY, -50, 50, (value: number) => { const next = this.copyDraft(this.draft); next.textShadowOffsetY = Math.round(value); this.updateDraft(next); })
    }
  }

  @Builder
  private shapeControls() {
    Row({ space: 8 }) {
      this.choice('矩形', this.draft.shapeType === 'rectangle', () => { const next = this.copyDraft(this.draft); next.shapeType = 'rectangle'; this.updateDraft(next); })
      this.choice('圆形 / 椭圆', this.draft.shapeType === 'circle', () => { const next = this.copyDraft(this.draft); next.shapeType = 'circle'; this.updateDraft(next); })
    }.width('100%')
    Row({ space: 8 }) {
      this.choice('直线', this.draft.shapeType === 'line', () => { const next = this.copyDraft(this.draft); next.shapeType = 'line'; if (next.shapeStrokeWidth <= 0) next.shapeStrokeWidth = 8; this.updateDraft(next); })
      this.choice('箭头', this.draft.shapeType === 'arrow', () => { const next = this.copyDraft(this.draft); next.shapeType = 'arrow'; if (next.shapeStrokeWidth <= 0) next.shapeStrokeWidth = 8; this.updateDraft(next); })
    }.width('100%')
    this.slider('宽度', this.draft.shapeWidth, 16, 1600, (value: number) => { const next = this.copyDraft(this.draft); next.shapeWidth = Math.round(value); this.updateDraft(next); })
    this.slider('高度', this.draft.shapeHeight, 16, 1200, (value: number) => { const next = this.copyDraft(this.draft); next.shapeHeight = Math.round(value); this.updateDraft(next); })
    if (this.draft.shapeType === 'rectangle' || this.draft.shapeType === 'circle') {
      Text(lumenText('填充颜色', this.language)).fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
      TextInput({ placeholder: lumenText('#RRGGBB 或 #AARRGGBB', this.language), text: this.draft.shapeFillColor }).width('100%').height(42)
        .fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textPrimary).backgroundColor(this.tokens().control)
        .borderRadius(LUMEN_METRICS.radiusSm)
        .onChange((value: string) => { const next = this.copyDraft(this.draft); next.shapeFillColor = value; this.updateDraft(next); })
    }
    Text(lumenText('描边颜色', this.language)).fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
    TextInput({ placeholder: lumenText('#RRGGBB 或 #AARRGGBB', this.language), text: this.draft.shapeStrokeColor }).width('100%').height(42)
      .fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textPrimary).backgroundColor(this.tokens().control)
      .borderRadius(LUMEN_METRICS.radiusSm)
      .onChange((value: string) => { const next = this.copyDraft(this.draft); next.shapeStrokeColor = value; this.updateDraft(next); })
    this.slider('描边宽度', this.draft.shapeStrokeWidth, 0, 128, (value: number) => { const next = this.copyDraft(this.draft); next.shapeStrokeWidth = Math.round(value); this.updateDraft(next); })
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor(this.tokens().shadow)
        .onClick(() => { if (!this.busy) this.onClose(); })
      Column() {
        Column({ space: 5 }) {
          Text(lumenText(this.editing ? (this.mode === 'text' ? '编辑文字图层' : '编辑形状图层')
            : (this.mode === 'text' ? '添加文字图层' : '添加形状图层'), this.language))
            .fontSize(LUMEN_METRICS.fontXl).fontWeight(FontWeight.Medium).fontColor(this.tokens().textPrimary)
          Text(lumenText('确认后会创建透明图层，可继续移动、缩放、混合并参与导出。', this.language))
            .fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textTertiary).maxLines(2)
        }.width('100%').alignItems(HorizontalAlign.Start).padding({ left: 22, right: 22, top: 20, bottom: 16 })
          .border({ width: { bottom: 1 }, color: this.tokens().divider })
        Scroll() {
          Column({ space: 14 }) {
            if (this.mode === 'text') { this.textControls() } else { this.shapeControls() }
            Text(lumenText(this.message !== '' ? this.message : (this.localMessage !== '' ? this.localMessage
              : '颜色支持透明度，例如 #80FFFFFF。每次确认都会生成新的 PNG，撤销可恢复旧版本。'), this.language))
              .width('100%').fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.message !== '' ? this.tokens().danger : this.tokens().textTertiary).maxLines(2)
          }.width('100%').alignItems(HorizontalAlign.Start).padding(22)
        }.width('100%').height(500).scrollBar(BarState.Auto)
        Row({ space: LUMEN_METRICS.spaceSm }) {
          Blank()
          Button(lumenText('取消', this.language)).height(38).padding({ left: 16, right: 16 }).fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.tokens().textPrimary).backgroundColor(this.tokens().control)
            .borderRadius(LUMEN_METRICS.radiusSm).enabled(!this.busy).onClick(() => this.onClose())
          Button(lumenText(this.busy ? '正在生成' : '确认', this.language)).height(40).padding({ left: 18, right: 18 })
            .fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium).fontColor(this.tokens().accentText)
            .backgroundColor(this.tokens().accent).borderRadius(LUMEN_METRICS.radiusSm).enabled(!this.busy)
            .onClick(() => this.onConfirm(this.copyDraft(this.draft)))
        }.width('100%').padding({ left: 22, right: 22, top: 14, bottom: 14 })
          .border({ width: { top: 1 }, color: this.tokens().divider })
      }.width(this.modalWidth).borderRadius(14).backgroundColor(this.tokens().panelElevated)
        .border({ width: 1, color: this.tokens().border }).clip(true)
    }.width('100%').height('100%')
  }
}
