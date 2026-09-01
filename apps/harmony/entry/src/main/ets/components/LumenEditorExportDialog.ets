import { lumenText } from '../constants/LumenI18n';
import { LumenIcon } from './LumenIcon';
import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { CanvasExportFormat } from '../models/CanvasExportContracts';
import { OutputColorProfile } from '../models/ColorProfile';
import { geometryExportWarningVisible } from '../models/ExportGeometryPolicy';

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
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop modalWidth: number = 620;
  @Prop projectName: string = '';
  @Prop documentSizeText: string = '';
  @Prop documentWidth: number = 0;
  @Prop documentHeight: number = 0;
  @Prop previewUri: string = '';
  @Prop hasRenderableImage: boolean = false;
  @Prop hasGeometryAdjustment: boolean = false;
  @Prop exporting: boolean = false;
  @Prop progress: number = 0;
  @Prop progressMessage: string = '';
  @Prop cancelRequested: boolean = false;
  @Prop initialDraft: LumenEditorExportDraft = createLumenEditorExportDraft(
    'JPEG', 95, false, true, 'sRGB', 0
  );
  @State private draft: LumenEditorExportDraft = createLumenEditorExportDraft(
    'JPEG', 95, false, true, 'sRGB', 0
  );
  @State private sizeMode: string = 'original';
  onClose: () => void = (): void => {};
  onCancelExport: () => void = (): void => {};
  onConfirm: (draft: LumenEditorExportDraft) => void = (_draft: LumenEditorExportDraft): void => {};

  aboutToAppear(): void {
    this.draft = this.copyDraft(this.initialDraft);
    this.sizeMode = 'original';
  }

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
    next.colorProfile = 'sRGB';
    this.draft = next;
  }

  private setSizeMode(mode: string): void {
    this.sizeMode = mode;
    const next = this.copyDraft(this.draft);
    next.widthText = '0';
    next.heightText = '0';
    if (mode === 'long-edge') {
      if (this.documentWidth >= this.documentHeight) next.widthText = '2048';
      else next.heightText = '2048';
    }
    this.draft = next;
  }

  private normalizeDimensionText(value: string): string {
    const digits = value.replace(/[^0-9]/g, '').slice(0, 5);
    if (digits === '') return '';
    const normalized = digits.replace(/^0+(?=\d)/, '');
    return normalized === '' ? '0' : normalized;
  }

  private outputBaseName(): string {
    const name = this.projectName.trim() === '' ? 'Lumen-照片' : this.projectName.trim();
    const dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(0, dot) : name;
  }

  @Builder
  private info(label: string, value: string) {
    Row({ space: LUMEN_METRICS.spaceSm }) {
      Text(lumenText(label, this.language)).width(72).fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textTertiary)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(label === '文件名' ? value : lumenText(value, this.language)).fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textSecondary)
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
          Text(lumenText('正在生成预览', this.language)).fontSize(10).fontColor(this.tokens().textTertiary)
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
      Text(lumenText('文件格式', this.language)).fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary).width('100%')
      Row({ space: 8 }) {
        Button(lumenText('JPEG', this.language)).layoutWeight(1).height(48).fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.draft.format === 'JPEG' ? this.tokens().accentText : this.tokens().textPrimary)
          .backgroundColor(this.draft.format === 'JPEG' ? this.tokens().accent : this.tokens().control)
          .borderRadius(LUMEN_METRICS.radiusSm).onClick(() => this.setFormat('JPEG'))
        Button(lumenText('PNG', this.language)).layoutWeight(1).height(48).fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.draft.format === 'PNG' ? this.tokens().accentText : this.tokens().textPrimary)
          .backgroundColor(this.draft.format === 'PNG' ? this.tokens().accent : this.tokens().control)
          .borderRadius(LUMEN_METRICS.radiusSm).onClick(() => this.setFormat('PNG'))
        Button(lumenText('TIFF · 16 位容器', this.language)).layoutWeight(1).height(48).fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.draft.format === 'TIFF' ? this.tokens().accentText : this.tokens().textPrimary)
          .backgroundColor(this.draft.format === 'TIFF' ? this.tokens().accent : this.tokens().control)
          .borderRadius(LUMEN_METRICS.radiusSm).onClick(() => this.setFormat('TIFF'))
      }.width('100%')
      Text(lumenText('输出尺寸', this.language)).fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary).width('100%')
      Row({ space: 8 }) {
        Button(lumenText('原始', this.language)).layoutWeight(1).height(48).fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.sizeMode === 'original' ? this.tokens().accentText : this.tokens().textPrimary)
          .backgroundColor(this.sizeMode === 'original' ? this.tokens().accent : this.tokens().control)
          .borderRadius(LUMEN_METRICS.radiusSm).onClick(() => this.setSizeMode('original'))
        Button(lumenText('长边 2048', this.language)).layoutWeight(1).height(48).fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.sizeMode === 'long-edge' ? this.tokens().accentText : this.tokens().textPrimary)
          .backgroundColor(this.sizeMode === 'long-edge' ? this.tokens().accent : this.tokens().control)
          .borderRadius(LUMEN_METRICS.radiusSm).onClick(() => this.setSizeMode('long-edge'))
        Button(lumenText('自定义', this.language)).layoutWeight(1).height(48).fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.sizeMode === 'custom' ? this.tokens().accentText : this.tokens().textPrimary)
          .backgroundColor(this.sizeMode === 'custom' ? this.tokens().accent : this.tokens().control)
          .borderRadius(LUMEN_METRICS.radiusSm).onClick(() => this.setSizeMode('custom'))
      }.width('100%')
      if (this.sizeMode === 'custom') {
        Row({ space: 8 }) {
        Column({ space: 3 }) {
          Text(lumenText('宽', this.language)).fontSize(10).fontColor(this.tokens().textTertiary).width('100%')
          TextInput({ text: this.draft.widthText, placeholder: '0' }).height(48).type(InputType.Number)
            .maxLength(5)
            .fontSize(LUMEN_METRICS.fontXs).backgroundColor(this.tokens().control)
            .borderRadius(LUMEN_METRICS.radiusSm).onChange((value: string) => {
              const next = this.copyDraft(this.draft);
              next.widthText = this.normalizeDimensionText(value);
              if (next.widthText !== '' && next.widthText !== '0') next.heightText = '0';
              this.draft = next;
            })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Column({ space: 3 }) {
          Text(lumenText('高', this.language)).fontSize(10).fontColor(this.tokens().textTertiary).width('100%')
          TextInput({ text: this.draft.heightText, placeholder: '0' }).height(48).type(InputType.Number)
            .maxLength(5)
            .fontSize(LUMEN_METRICS.fontXs).backgroundColor(this.tokens().control)
            .borderRadius(LUMEN_METRICS.radiusSm).onChange((value: string) => {
              const next = this.copyDraft(this.draft);
              next.heightText = this.normalizeDimensionText(value);
              if (next.heightText !== '' && next.heightText !== '0') next.widthText = '0';
              this.draft = next;
            })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        }.width('100%')
      }
      if (geometryExportWarningVisible(
        this.draft, this.documentWidth, this.documentHeight, this.hasGeometryAdjustment
      )) {
        Text(lumenText(
          '当前尺寸含几何校正，单图层处理可能超过 32MP；导出前会精确检查并给出可用尺寸。',
          this.language
        ))
          .width('100%').padding({ left: 10, right: 10, top: 8, bottom: 8 })
          .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().warning)
          .backgroundColor(this.tokens().warningBg).borderRadius(LUMEN_METRICS.radiusSm)
      }
      if (this.draft.format === 'JPEG') {
        Column({ space: 5 }) {
          this.info('质量', `${Math.round(this.draft.quality)}%`)
          Slider({ value: this.draft.quality, min: 50, max: 100, step: 1 }).width('100%')
            .selectedColor(this.tokens().accent).onChange((value: number) => {
              const next = this.copyDraft(this.draft); next.quality = value; this.draft = next;
            })
        }.width('100%')
      } else if (this.draft.format === 'PNG') {
        Button(lumenText(this.draft.transparentBackground ? '透明背景 · 开' : '透明背景 · 关', this.language)).width('100%').height(48)
          .fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textPrimary)
          .borderRadius(LUMEN_METRICS.radiusSm)
          .backgroundColor(this.draft.transparentBackground ? this.tokens().controlActive : this.tokens().control)
          .onClick(() => { const next = this.copyDraft(this.draft); next.transparentBackground = !next.transparentBackground; this.draft = next; })
      }
      Column({ space: 5 }) {
        this.info('输出锐化', `${Math.round(this.draft.outputSharpening)}%`)
        Slider({ value: this.draft.outputSharpening, min: 0, max: 100, step: 1 }).width('100%')
          .selectedColor(this.tokens().accent).onChange((value: number) => {
            const next = this.copyDraft(this.draft); next.outputSharpening = value; this.draft = next;
          })
      }.width('100%')
      this.info('位深', this.draft.format === 'TIFF' ? '16 位容器 · 当前有效精度 8 位' : '8 位/通道')
      Text(lumenText('输出色彩空间', this.language)).fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary).width('100%')
      this.info('Profile', 'sRGB（导出后复检）')
      this.info('文件名', `${this.outputBaseName()}.${this.draft.format === 'PNG' ? 'png' :
        (this.draft.format === 'TIFF' ? 'tif' : 'jpg')} ${lumenText('（可在系统窗口修改）', this.language)}`)
      this.info('保存位置', '点击导出后由系统文件窗口选择')
      Button(lumenText(this.draft.keepMetadata ? '拍摄信息 · 保留' : '拍摄信息 · 移除', this.language)).width('100%').height(48)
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
            Text(lumenText('导出设置', this.language)).fontSize(LUMEN_METRICS.fontXl).fontWeight(FontWeight.Medium)
              .fontColor(this.tokens().textPrimary)
            Text(lumenText(`全部可见图层 · ${this.documentSizeText}`, this.language)).fontSize(LUMEN_METRICS.fontXs)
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
          if (this.exporting) {
            Column({ space: 5 }) {
              Progress({ value: this.progress, total: 100, type: ProgressType.Linear })
                .width(190).color(this.tokens().accent)
              Text(lumenText(this.cancelRequested ? '正在安全取消…' :
                (this.progressMessage === '' ? '正在准备导出…' : this.progressMessage), this.language))
                .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary).maxLines(1)
            }.alignItems(HorizontalAlign.Start)
          }
          Blank()
          Button(lumenText(this.exporting ? (this.cancelRequested ? '正在取消' : '取消导出') : '取消', this.language))
            .height(48).padding({ left: 16, right: 16 }).fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.tokens().textPrimary).backgroundColor(this.tokens().control)
            .borderRadius(LUMEN_METRICS.radiusSm).enabled(!this.cancelRequested)
            .onClick(() => { if (this.exporting) this.onCancelExport(); else this.onClose(); })
          if (!this.exporting) {
            Button(lumenText('选择位置并导出', this.language)).height(48).padding({ left: 18, right: 18 })
              .fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium).fontColor(this.tokens().accentText)
              .backgroundColor(this.tokens().accent).borderRadius(LUMEN_METRICS.radiusSm)
              .enabled(this.hasRenderableImage)
              .onClick(() => this.onConfirm(this.copyDraft(this.draft)))
          }
        }.width('100%').padding({ left: 20, right: 20, top: 14, bottom: 14 })
          .border({ width: { top: 1 }, color: this.tokens().divider })
      }.width(this.modalWidth).borderRadius(LUMEN_METRICS.radiusMd)
        .backgroundColor(this.tokens().panelElevated).border({ width: 1, color: this.tokens().borderStrong })
        .clip(true)
    }.width('100%').height('100%').zIndex(100)
  }
}
