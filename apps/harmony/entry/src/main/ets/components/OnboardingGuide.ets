import { lumenText } from '../constants/LumenI18n';
import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { LumenIcon } from './LumenIcon';

@Component
export struct OnboardingGuide {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  onFinish: () => void = () => {};
  @State private page: number = 0;

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  private pageTitle(): string {
    if (this.page === 0) return '照片居中，工具随手可及';
    if (this.page === 1) return '用触控完成浏览与精修';
    return '按拍摄题材进入专项模式';
  }

  private pageSubtitle(): string {
    if (this.page === 0) return '从图库或文件打开照片，项目自动保存在本机，原片不会被覆盖。';
    if (this.page === 1) return '拖动滑块调整画面，轻点参数数值可以精确输入。';
    return '风光专项集中多张照片的检查、合成与精调；仅可用功能能够开始处理。';
  }

  @Builder
  private guideItem(icon: string, title: string, detail: string) {
    Row({ space: 14 }) {
      Stack({ alignContent: Alignment.Center }) {
        LumenIcon({ name: icon, iconSize: 22, color: this.tokens().iconActive })
      }
      .width(42)
      .height(42)
      .borderRadius(13)
      .backgroundColor(this.tokens().layerRowActive)

      Column({ space: 3 }) {
        Text(lumenText(title, this.language))
          .fontSize(LUMEN_METRICS.fontMd)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.tokens().textPrimary)
        Text(lumenText(detail, this.language))
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.tokens().textSecondary)
          .maxLines(2)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
    .borderRadius(12)
    .backgroundColor(this.tokens().panelStrong)
  }

  @Builder
  private pageContent() {
    Column({ space: 10 }) {
      if (this.page === 0) {
        this.guideItem('menu', '常用操作保持可见', '顶部提供返回、撤销、重做、保存和导出，随时可以继续操作。')
        this.guideItem('slider', '四个编辑模式', '底部切换“调整、局部、图层、裁切”，右侧显示当前模式的工具。')
        this.guideItem('reset', '快速回到全图', '双指缩放、单指平移画面；点击顶部复位按钮回到完整画面。')
      } else if (this.page === 1) {
        this.guideItem('slider', '拖动与精确输入', '滑块拖动时预览效果，松开后保留调整；点击数值输入准确参数。')
        this.guideItem('pen', '局部工具直接涂抹', '在局部面板打开蒙版、修复或选区，然后直接在照片上涂抹。')
        this.guideItem('layers', '先选图层再调整', '在图层面板选择要编辑的照片；锁定图层需解锁后才能修改。')
      } else {
        this.guideItem('magic', '先选择题材', '缩星、HDR、景深、降噪堆栈、全景和延时各自提供一条精简流程。')
        this.guideItem('folder', '先检查素材再执行', '数量、格式、尺寸或源文件可读性不满足时会提示修正，并暂停开始处理。')
        this.guideItem('layers', '结果继续可编辑', '成功产物作为新的可编辑图层进入项目；需要时可查看诊断、重新打开配方或手动接管。')
      }
    }
    .width('100%')
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.tokens().shadow)

      Column() {
        Row() {
          Column({ space: 4 }) {
            Text(lumenText('欢迎使用 Lumen', this.language))
              .fontSize(LUMEN_METRICS.fontXs)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.tokens().iconActive)
            Text(lumenText(this.pageTitle(), this.language))
              .fontSize(24)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.tokens().textPrimary)
          }
          .alignItems(HorizontalAlign.Start)
          Blank()
          Text(lumenText(`${this.page + 1} / 3`, this.language))
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.tokens().textTertiary)
        }
        .width('100%')
        .padding({ left: 24, right: 24, top: 22, bottom: 12 })

        Text(lumenText(this.pageSubtitle(), this.language))
          .width('100%')
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.tokens().textSecondary)
          .padding({ left: 24, right: 24, bottom: 18 })
          .maxLines(2)

        Column() {
          this.pageContent()
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 24, right: 24 })

        Row({ space: 10 }) {
          Button(lumenText('跳过', this.language))
            .height(40)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.tokens().textTertiary)
            .borderRadius(12)
            .backgroundColor(Color.Transparent)
            .onClick(() => this.onFinish())
          Blank()
          if (this.page > 0) {
            Button(lumenText('上一步', this.language))
              .height(40)
              .fontSize(LUMEN_METRICS.fontSm)
              .fontColor(this.tokens().textSecondary)
              .borderRadius(12)
              .backgroundColor(this.tokens().control)
              .onClick(() => {
                this.page -= 1;
              })
          }
          Button(lumenText(this.page === 2 ? '开始使用' : '下一步', this.language))
            .height(40)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.tokens().accentText)
            .borderRadius(12)
            .backgroundColor(this.tokens().accent)
            .onClick(() => {
              if (this.page < 2) {
                this.page += 1;
              } else {
                this.onFinish();
              }
            })
        }
        .width('100%')
        .padding({ left: 24, right: 24, top: 16, bottom: 20 })
        .border({ width: { top: 1 }, color: this.tokens().divider })
      }
      .width('66%')
      .height(510)
      .constraintSize({ minWidth: 600, maxWidth: 760 })
      .borderRadius(18)
      .backgroundColor(this.tokens().panelElevated)
      .border({ width: 1, color: this.tokens().border })
      .shadow({ radius: 18, color: this.tokens().shadow, offsetX: 0, offsetY: 8 })
      .clip(true)
    }
    .width('100%')
    .height('100%')
  }
}
