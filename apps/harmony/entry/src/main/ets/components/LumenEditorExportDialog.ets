import { LumenIcon } from './LumenIcon';
import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { CanvasExportFormat } from '../models/CanvasExportContracts';
import { OutputColorProfile } from '../models/ColorProfile';

export interface LumenEditorExportDraft {
  format: CanvasExportFormat;
  quality: number;
  widthText: string;
  heightText: string;
  transparentBackground: boolean;
  keepMetadata: boolean;
  colorProfile: OutputColorProfile;
  outputSharpening: number;
}

export function createLumenEditorExportDraft(format: CanvasExportFormat, quality: number,
  transparentBackground: boolean, keepMetadata: boolean, colorProfile: OutputColorProfile,
  outputSharpening: number): LumenEditorExportDraft {
  return {
    format, quality, widthText: '0', heightText: '0', transparentBackground, keepMetadata,
    colorProfile, outputSharpening
  };
}

/**
 * 单张成片导出的设置表单。草稿只在弹窗内变更，点击确认后一次性交给页面执行。
 * 组件不选择文件、不渲染画布，也不持有导出结果，从而保持系统能力与界面层解耦。
 */
@Component
export struct LumenEditorExportDialog {
  @Prop isDarkMode: boolean = true;
  @Prop modalWidth: number = 620;
  @Prop documentSizeText: string = '';
  @Prop previewUri: string = '';
  @Prop hasRenderableImage: boolean = false;
  @Prop exporting: boolean = false;
  @Prop initialDraft: LumenEditorExportDraft = createLumenEditorExportDraft(
    'JPEG', 95, false, true, 'sRGB', 0
  );
  @State private draft: LumenEditorExportDraft = createLumenEditorExportDraft(
    'JPEG', 95, false, true, 'sRGB', 0
  );
  onClose: () => void = (): void => {};
  onConfirm: (draft: LumenEditorExportDraft) => void = (_draft: LumenEditorExportDraft): void => {};

  aboutToAppear(): void { this.draft = this.copyDraft(this.initialDraft); }

  private tokens(): LumenThemeTokens { return resolveLumenTheme(this.isDarkMode); }

  private copyDraft(source: LumenEditorExportDraft): LumenEditorExportDraft {
    return {
      format: source.format, quality: source.quality, widthText: source.widthText,
      heightText: source.heightText, transparentBackground: source.transparentBackground,
      keepMetadata: source.keepMetadata, colorProfile: source.colorProfile,
      outputSharpening: source.outputSharpening
    };
  }

  private setFormat(format: CanvasExportFormat): void {
    const next = this.copyDraft(this.draft);
    next.format = format;
    if (format === 'TIFF') next.colorProfile = 'sRGB';
    this.draft = next;
  }

  @Builder
  private choice(label: string, selected: boolean, action: () => void) {
    Button(label).layoutWeight(1).height(36).fontSize(LUMEN_METRICS.fontSm)
      .fontColor(selected ? this.tokens().accentText : this.tokens().textPrimary)
      .backgroundColor(selected ? this.tokens().accent : this.tokens().control)
      .borderRadius(LUMEN_METRICS.radiusSm).onClick(() => action())
  }

  @Builder
  private info(label: string, value: string) {
    Row({ space: LUMEN_METRICS.spaceSm }) {
      Text(label).width(72).fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textTertiary)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(value).fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textSecondary)
        .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
    }.width('100%').constraintSize({ minHeight: 30 }).alignItems(VerticalAlign.Center)
  }

  @Builder
  private preview() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.hasRenderableImage && this.previewUri !== '') {
        Image(this.previewUri).width('100%').height('100%').objectFit(ImageFit.Cover)
      } else if (this.hasRenderableImage) {
        Column({ space: 6 }) {
          LoadingProgress().width(22).height(22).color(this.tokens().accent)
          Text('正在生成预览').fontSize(10).fontColor(this.tokens().textTertiary)
        }
      } else {
        LumenIcon({ name: 'layers', iconSize: 30, color: this.tokens().icon })
      }
    }.width(160).height(112).borderRadius(LUMEN_METRICS.radiusSm)
      .backgroundColor(this.tokens().workspace).clip(true)
  }

  @Builder
  private settings() {
    Column({ space: 12 }) {
      Text('文件格式').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary).width('100%')
      Row({ space: 8 }) {
        this.choice('JPEG', this.draft.format === 'JPEG', () => this.setFormat('JPEG'))
        this.choice('PNG', this.draft.format === 'PNG', () => this.setFormat('PNG'))
        this.choice('TIFF', this.draft.format === 'TIFF', () => this.setFormat('TIFF'))
      }.width('100%')
      Text('输出尺寸 · 0 表示原尺寸 / 保持比例').fontSize(LUMEN_METRICS.fontXs)
        .fontColor(this.tokens().textTertiary).width('100%')
      Row({ space: 8 }) {
        Column({ space: 3 }) {
          Text('宽').fontSize(10).fontColor(this.tokens().textTertiary).width('100%')
          TextInput({ text: this.draft.widthText, placeholder: '0' }).height(34).type(InputType.Number)
            .fontSize(LUMEN_METRICS.fontXs).backgroundColor(this.tokens().control)
            .borderRadius(LUMEN_METRICS.radiusSm).onChange((value: string) => {
              const next = this.copyDraft(this.draft); next.widthText = value; this.draft = next;
            })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Column({ space: 3 }) {
          Text('高').fontSize(10).fontColor(this.tokens().textTertiary).width('100%')
          TextInput({ text: this.draft.heightText, placeholder: '0' }).height(34).type(InputType.Number)
            .fontSize(LUMEN_METRICS.fontXs).backgroundColor(this.tokens().control)
            .borderRadius(LUMEN_METRICS.radiusSm).onChange((value: string) => {
              const next = this.copyDraft(this.draft); next.heightText = value; this.draft = next;
            })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.width('100%')
      if (this.draft.format === 'JPEG') {
        Column({ space: 5 }) {
          this.info('质量', `${Math.round(this.draft.quality)}%`)
          Slider({ value: this.draft.quality, min: 50, max: 100, step: 1 }).width('100%')
            .selectedColor(this.tokens().accent).onChange((value: number) => {
              const next = this.copyDraft(this.draft); next.quality = value; this.draft = next;
            })
        }.width('100%')
      } else {
        Button(this.draft.transparentBackground ? '透明背景 · 开' : '透明背景 · 关').width('100%').height(36)
          .fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textPrimary)
          .borderRadius(LUMEN_METRICS.radiusSm)
          .backgroundColor(this.draft.transparentBackground ? this.tokens().controlActive : this.tokens().control)
          .onClick(() => { const next = this.copyDraft(this.draft); next.transparentBackground = !next.transparentBackground; this.draft = next; })
      }
      this.info('位深', this.draft.format === 'TIFF'
        ? '16 位容器 · 当前画布有效精度 8 位/通道' : '8 位/通道')
      if (this.draft.format === 'TIFF') {
        Text('TIFF 以 16 位整数容器写入，便于继续后期；文件容器位深不会提升原始素材的有效精度。')
          .width('100%').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary).maxLines(3)
      }
      Text('输出色彩空间').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary).width('100%')
      if (this.draft.format === 'TIFF') {
        this.info('Profile', 'sRGB ICC（已内嵌）')
      } else {
        Row({ space: 6 }) {
          this.choice('sRGB', this.draft.colorProfile === 'sRGB', () => { const next = this.copyDraft(this.draft); next.colorProfile = 'sRGB'; this.draft = next; })
          this.choice('Display P3', this.draft.colorProfile === 'Display P3', () => { const next = this.copyDraft(this.draft); next.colorProfile = 'Display P3'; this.draft = next; })
          this.choice('Adobe RGB', this.draft.colorProfile === 'Adobe RGB (1998)', () => { const next = this.copyDraft(this.draft); next.colorProfile = 'Adobe RGB (1998)'; this.draft = next; })
        }.width('100%')
      }
      Column({ space: 5 }) {
        this.info('输出锐化', `${Math.round(this.draft.outputSharpening)}`)
        Slider({ value: this.draft.outputSharpening, min: 0, max: 100, step: 1 }).width('100%')
          .selectedColor(this.tokens().accent).onChange((value: number) => {
            const next = this.copyDraft(this.draft); next.outputSharpening = Math.round(value); this.draft = next;
          })
      }.width('100%')
      Button(this.draft.keepMetadata ? '拍摄信息 · 保留' : '拍摄信息 · 移除').width('100%').height(36)
        .fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textPrimary)
        .borderRadius(LUMEN_METRICS.radiusSm).backgroundColor(this.tokens().control)
        .onClick(() => { const next = this.copyDraft(this.draft); next.keepMetadata = !next.keepMetadata; this.draft = next; })
    }.layoutWeight(1).alignItems(HorizontalAlign.Start)
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor(this.tokens().shadow)
      Column() {
        Row() {
          Column({ space: 3 }) {
            Text('导出设置').fontSize(LUMEN_METRICS.fontXl).fontWeight(FontWeight.Medium)
              .fontColor(this.tokens().textPrimary)
            Text(`全部可见图层 · ${this.documentSizeText}`).fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.tokens().textTertiary)
          }.alignItems(HorizontalAlign.Start)
          Blank()
        }.width('100%').padding({ left: 20, right: 20, top: 18, bottom: 16 })
          .border({ width: { bottom: 1 }, color: this.tokens().divider })
        Row({ space: 18 }) {
          this.preview()
          this.settings()
        }.width('100%').padding(20)
        Row({ space: LUMEN_METRICS.spaceSm }) {
          Blank()
          Button('取消').height(38).padding({ left: 16, right: 16 }).fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.tokens().textPrimary).backgroundColor(this.tokens().control)
            .borderRadius(LUMEN_METRICS.radiusSm).onClick(() => this.onClose())
          Button('选择位置并导出').height(40).padding({ left: 18, right: 18 })
            .fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium).fontColor(this.tokens().accentText)
            .backgroundColor(this.tokens().accent).borderRadius(LUMEN_METRICS.radiusSm)
            .enabled(this.hasRenderableImage && !this.exporting)
            .onClick(() => this.onConfirm(this.copyDraft(this.draft)))
        }.width('100%').padding({ left: 20, right: 20, top: 14, bottom: 14 })
          .border({ width: { top: 1 }, color: this.tokens().divider })
      }.width(this.modalWidth).borderRadius(LUMEN_METRICS.radiusMd)
        .backgroundColor(this.tokens().panelElevated).border({ width: 1, color: this.tokens().borderStrong })
        .clip(true)
    }.width('100%').height('100%')
  }
}
