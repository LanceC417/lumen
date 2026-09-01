import { lumenText } from '../constants/LumenI18n';
import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';

/**
 * 新建画布表单。宽高草稿只在弹窗生命周期内存在，确认后一次性交给页面创建项目，
 * 避免把尚未提交的输入长期堆在根页面的响应式状态中。
 */
@Component
export struct LumenNewCanvasDialog {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop modalWidth: number = 520;
  @Prop errorMessage: string = '';
  @State private canvasWidth: number = 6000;
  @State private canvasHeight: number = 4000;
  onClose: () => void = () => {};
  onCreate: (width: number, height: number, profile: string) => void =
    (_width: number, _height: number, _profile: string) => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  @Builder
  private presetButton(label: string, width: number, height: number) {
    Button(lumenText(label, this.language))
      .height(34)
      .padding({ left: 12, right: 12 })
      .fontSize(LUMEN_METRICS.fontSm)
      .fontColor(this.canvasWidth === width && this.canvasHeight === height
        ? this.tokens().accentText : this.tokens().textPrimary)
      .backgroundColor(this.canvasWidth === width && this.canvasHeight === height
        ? this.tokens().accent : this.tokens().control)
      .borderRadius(LUMEN_METRICS.radiusSm)
      .onClick(() => {
        this.canvasWidth = width;
        this.canvasHeight = height;
      })
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.tokens().shadow)
        .onClick(() => this.onClose())
      Column() {
        Column({ space: 5 }) {
          Text(lumenText('新建画布', this.language))
            .fontSize(LUMEN_METRICS.fontXl)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.tokens().textPrimary)
          Text(lumenText('横屏工作区会自动适合画布显示，导出保留这里设置的像素尺寸。', this.language))
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.tokens().textTertiary)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ left: 22, right: 22, top: 20, bottom: 16 })
        .border({ width: { bottom: 1 }, color: this.tokens().divider })

        Column({ space: 14 }) {
          Row({ space: 8 }) {
            this.presetButton('3:2 照片', 6000, 4000)
            this.presetButton('4K 横屏', 4096, 2304)
            this.presetButton('正方形', 3000, 3000)
          }
          .width('100%')
          Row({ space: 12 }) {
            Column({ space: 5 }) {
              Text(lumenText('宽度（像素）', this.language)).width('100%').fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.tokens().textTertiary)
              TextInput({ text: `${Math.round(this.canvasWidth)}` })
                .width('100%')
                .height(42)
                .type(InputType.Number)
                .fontSize(LUMEN_METRICS.fontSm)
                .fontColor(this.tokens().textPrimary)
                .backgroundColor(this.tokens().control)
                .borderRadius(LUMEN_METRICS.radiusSm)
                .onChange((value: string) => {
                  this.canvasWidth = Number(value);
                })
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
            Column({ space: 5 }) {
              Text(lumenText('高度（像素）', this.language)).width('100%').fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.tokens().textTertiary)
              TextInput({ text: `${Math.round(this.canvasHeight)}` })
                .width('100%')
                .height(42)
                .type(InputType.Number)
                .fontSize(LUMEN_METRICS.fontSm)
                .fontColor(this.tokens().textPrimary)
                .backgroundColor(this.tokens().control)
                .borderRadius(LUMEN_METRICS.radiusSm)
                .onChange((value: string) => {
                  this.canvasHeight = Number(value);
                })
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')
          Row({ space: LUMEN_METRICS.spaceSm }) {
            Text(lumenText('色彩空间', this.language)).width(72).fontSize(LUMEN_METRICS.fontSm)
              .fontColor(this.tokens().textTertiary)
            Text(lumenText('sRGB', this.language)).fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textSecondary)
          }
          .width('100%')
          Text(lumenText(this.errorMessage === ''
            ? '支持 64–30000 像素；默认采用风光常用 3:2 比例。' : this.errorMessage, this.language))
            .width('100%')
            .fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.errorMessage === '' ? this.tokens().textTertiary : this.tokens().danger)
            .maxLines(2)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding(22)

        Row({ space: LUMEN_METRICS.spaceSm }) {
          Blank()
          Button(lumenText('取消', this.language))
            .height(40)
            .fontSize(LUMEN_METRICS.fontMd)
            .fontColor(this.tokens().textPrimary)
            .backgroundColor(this.tokens().control)
            .borderRadius(LUMEN_METRICS.radiusMd)
            .onClick(() => this.onClose())
          Button(lumenText('创建', this.language))
            .height(40)
            .fontSize(LUMEN_METRICS.fontMd)
            .fontColor(this.tokens().accentText)
            .backgroundColor(this.tokens().accent)
            .borderRadius(LUMEN_METRICS.radiusMd)
            .onClick(() => this.onCreate(this.canvasWidth, this.canvasHeight, 'sRGB'))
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
