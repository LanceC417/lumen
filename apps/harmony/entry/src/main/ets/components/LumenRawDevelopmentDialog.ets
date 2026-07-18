import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { RawOutputFormat } from '../models/RawOutputContracts';

/**
 * RAW 显影参数与预览视图。
 *
 * 原图按压对比属于纯 UI 状态，保留在组件内部；全分辨率显影、取消令牌和预览调度
 * 仍由页面控制器负责。这样反复拖动滑块时不会把临时按压状态写进项目会话。
 */
@Component
export struct LumenRawDevelopmentDialog {
  @Prop isDarkMode: boolean = true;
  @Prop modalWidth: number = 940;
  @Prop sourceFileName: string = '';
  @Prop adjustedPreviewUri: string = '';
  @Prop neutralPreviewUri: string = '';
  @Prop busy: boolean = false;
  @Prop progress: number = 0;
  @Prop previewBusy: boolean = false;
  @Prop previewProgress: number = 0;
  @Prop highlightClip: number = 0;
  @Prop clippingText: string = '';
  @Prop exposure: number = 0;
  @Prop temperature: number = 6500;
  @Prop tint: number = 0;
  @Prop highlightProtection: number = 40;
  @Prop outputFormat: RawOutputFormat = 'PNG';
  @Prop supportsTiff: boolean = false;
  @Prop message: string = '';
  @State private showOriginal: boolean = false;
  onClose: () => void = () => {};
  onCancel: () => void = () => {};
  onConfirm: () => void = () => {};
  onExposureChange: (value: number) => void = (_value: number) => {};
  onTemperatureChange: (value: number) => void = (_value: number) => {};
  onTintChange: (value: number) => void = (_value: number) => {};
  onHighlightProtectionChange: (value: number) => void = (_value: number) => {};
  onFormatChange: (value: RawOutputFormat) => void = (_value: RawOutputFormat) => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  private visiblePreviewUri(): string {
    return this.showOriginal && this.neutralPreviewUri !== ''
      ? this.neutralPreviewUri : this.adjustedPreviewUri;
  }

  @Builder
  private parameterSlider(label: string, value: number, minimum: number, maximum: number,
    step: number, suffix: string, decimals: number, action: (value: number) => void) {
    Column({ space: 6 }) {
      Row() {
        Text(label).fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textSecondary)
        Blank()
        Text(`${value.toFixed(decimals)}${suffix}`)
          .fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.tokens().textPrimary)
      }
      .width('100%')
      Slider({ value, min: minimum, max: maximum, step })
        .width('100%')
        .enabled(!this.busy)
        .selectedColor(this.tokens().accent)
        .trackColor(this.tokens().control)
        .blockColor(this.tokens().textPrimary)
        .onChange((nextValue: number) => action(nextValue))
    }
    .width('100%')
  }

  @Builder
  private formatButton(format: RawOutputFormat) {
    Button(format)
      .height(34)
      .padding({ left: 12, right: 12 })
      .fontSize(LUMEN_METRICS.fontSm)
      .fontColor(this.outputFormat === format ? this.tokens().accentText : this.tokens().textPrimary)
      .backgroundColor(this.outputFormat === format ? this.tokens().accent : this.tokens().control)
      .borderRadius(LUMEN_METRICS.radiusSm)
      .enabled(!this.busy)
      .onClick(() => this.onFormatChange(format))
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.tokens().shadow)
        .onClick(() => {
          if (!this.busy) {
            this.onClose();
          }
        })
      Column() {
        Column({ space: 5 }) {
          Text('RAW 显影')
            .fontSize(LUMEN_METRICS.fontXl)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.tokens().textPrimary)
          Text(this.sourceFileName)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.tokens().textTertiary)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ left: 22, right: 22, top: 20, bottom: 16 })
        .border({ width: { bottom: 1 }, color: this.tokens().divider })

        Row({ space: 18 }) {
          Column({ space: 9 }) {
            Stack({ alignContent: Alignment.Center }) {
              if (this.visiblePreviewUri() !== '') {
                Image(this.visiblePreviewUri()).width('100%').height('100%').objectFit(ImageFit.Contain)
              } else {
                Column({ space: 8 }) {
                  LoadingProgress().width(26).height(26).color(this.tokens().accent)
                  Text('正在读取 RAW 预览').fontSize(LUMEN_METRICS.fontXs).fontColor('#FFFFFF')
                }
                .width('100%')
                .height('100%')
                .justifyContent(FlexAlign.Center)
              }
              if (this.busy) {
                Column({ space: 8 }) {
                  LoadingProgress().width(28).height(28).color('#FFFFFF')
                  Text('正在生成全分辨率显影').fontSize(LUMEN_METRICS.fontXs).fontColor('#FFFFFF')
                }
                .width('100%')
                .height('100%')
                .justifyContent(FlexAlign.Center)
                .backgroundColor('#66000000')
              } else if (this.previewBusy && this.visiblePreviewUri() !== '') {
                Row({ space: 8 }) {
                  LoadingProgress().width(18).height(18).color('#FFFFFF')
                  Text('更新预览').fontSize(LUMEN_METRICS.fontXs).fontColor('#FFFFFF')
                }
                .padding({ left: 10, right: 10, top: 7, bottom: 7 })
                .borderRadius(14)
                .backgroundColor('#66000000')
              }
            }
            .width(430)
            .height(286)
            .borderRadius(12)
            .backgroundColor('#111418')
            .border({ width: 1, color: this.tokens().borderStrong })
            .clip(true)
            .onTouch((event: TouchEvent) => {
              this.showOriginal = this.neutralPreviewUri !== '' &&
                event.type !== TouchType.Up && event.type !== TouchType.Cancel;
            })
            Row() {
              Text(this.showOriginal ? '未调整预览' : '当前显影预览')
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.showOriginal ? this.tokens().accent : this.tokens().textSecondary)
              Blank()
              Text('按住查看未调整').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
            }
            .width('100%')
            Text('已显影图层显示当前结果；最终保存会重新执行全分辨率设备解码与调整。')
              .width('100%')
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.tokens().textTertiary)
              .maxLines(2)
            if (this.neutralPreviewUri !== '') {
              Text(this.clippingText)
                .width('100%')
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.highlightClip > 0.02 ? this.tokens().warning : this.tokens().textTertiary)
                .maxLines(1)
            }
          }
          .width(430)
          .alignItems(HorizontalAlign.Start)

          Column({ space: 13 }) {
            this.parameterSlider('曝光', this.exposure, -5, 5, 0.1, ' EV', 1, this.onExposureChange)
            this.parameterSlider('色温', this.temperature, 2000, 15000, 50, ' K', 0,
              this.onTemperatureChange)
            this.parameterSlider('色调', this.tint, -150, 150, 1, '', 0, this.onTintChange)
            this.parameterSlider('高光保护', this.highlightProtection, 0, 100, 1, '%', 0,
              this.onHighlightProtectionChange)
            Row({ space: 8 }) {
              this.formatButton('PNG')
              if (this.supportsTiff) {
                this.formatButton('TIFF')
              }
            }
            .width('100%')
            if (this.busy || this.progress > 0) {
              Progress({ value: Math.round(this.progress * 100), total: 100, type: ProgressType.Linear })
                .width('100%').height(4).color(this.tokens().accent)
            } else if (this.previewBusy) {
              Progress({ value: Math.round(this.previewProgress * 100), total: 100, type: ProgressType.Linear })
                .width('100%').height(4).color(this.tokens().accent)
            }
            Text(this.message)
              .width('100%')
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.tokens().textTertiary)
              .maxLines(3)
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
        .padding(22)

        Row({ space: LUMEN_METRICS.spaceSm }) {
          Blank()
          Button(this.busy ? '停止' : '取消')
            .height(40)
            .fontSize(LUMEN_METRICS.fontMd)
            .fontColor(this.tokens().textPrimary)
            .backgroundColor(this.tokens().control)
            .borderRadius(LUMEN_METRICS.radiusMd)
            .onClick(() => this.onCancel())
          Button(this.busy ? '正在显影' : '开始显影')
            .height(40)
            .fontSize(LUMEN_METRICS.fontMd)
            .fontColor(this.tokens().accentText)
            .backgroundColor(this.tokens().accent)
            .borderRadius(LUMEN_METRICS.radiusMd)
            .enabled(!this.busy)
            .onClick(() => this.onConfirm())
        }
        .width('100%')
        .padding({ left: 22, right: 22, top: 14, bottom: 14 })
        .border({ width: { top: 1 }, color: this.tokens().divider })
      }
      .width(this.modalWidth)
      .borderRadius(14)
      .backgroundColor(this.tokens().panelElevated)
      .border({ width: 1, color: this.tokens().border })
      .clip(true)
    }
    .width('100%')
    .height('100%')
  }
}
