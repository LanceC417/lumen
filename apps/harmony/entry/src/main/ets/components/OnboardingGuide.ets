import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { LumenIcon } from './LumenIcon';

@Component
export struct OnboardingGuide {
  @Prop isDarkMode: boolean = true;
  onFinish: () => void = () => {};
  @State private page: number = 0;

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  private pageTitle(): string {
    if (this.page === 0) return '画布优先，控件按需出现';
    if (this.page === 1) return '手指负责导航，笔负责精修';
    return '按拍摄题材进入专项模式';
  }

  private pageSubtitle(): string {
    if (this.page === 0) return '横屏 3:2 工作区会尽量把像素留给照片，而不是留给工具栏。';
    if (this.page === 1) return '常用动作直接发生在画布上，桌面端同时保留键鼠精确操作。';
    return '缩星、堆栈、全景和延时把所需步骤放在一起，自动完成可以安全省略的环节。';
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
        Text(title)
          .fontSize(LUMEN_METRICS.fontMd)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.tokens().textPrimary)
        Text(detail)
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
        this.guideItem('menu', '顶部默认隐藏', '单击画布空白处或下滑可唤出；需要专注照片时再次收起。')
        this.guideItem('slider', '工具按组展开', '底部只常驻“专项、调色、局部、几何、组织”，点按后出现对应二级工具。')
        this.guideItem('reset', '快速回到全图', '两指缩放和平移画布；双击空白处恢复适合屏幕。')
      } else if (this.page === 1) {
        this.guideItem('move', '直接拖动画面元素', '单指拖动选中图层，两指缩放；靠近画布中心、边缘或其他图层会自动吸附。')
        this.guideItem('pen', '手写笔留给局部工具', '修复、蒙版和选区使用手写笔；另一只手仍可用手指移动与缩放画布。')
        this.guideItem('layers', '桌面端支持多选', '按住 Shift 连续选择，Cmd/Ctrl 点按增减选择；在“组织”中对齐或均匀分布。')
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
            Text('欢迎使用 Lumen')
              .fontSize(LUMEN_METRICS.fontXs)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.tokens().iconActive)
            Text(this.pageTitle())
              .fontSize(24)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.tokens().textPrimary)
          }
          .alignItems(HorizontalAlign.Start)
          Blank()
          Text(`${this.page + 1} / 3`)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.tokens().textTertiary)
        }
        .width('100%')
        .padding({ left: 24, right: 24, top: 22, bottom: 12 })

        Text(this.pageSubtitle())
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
          Button('跳过')
            .height(40)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.tokens().textTertiary)
            .borderRadius(12)
            .backgroundColor(Color.Transparent)
            .onClick(() => this.onFinish())
          Blank()
          if (this.page > 0) {
            Button('上一步')
              .height(40)
              .fontSize(LUMEN_METRICS.fontSm)
              .fontColor(this.tokens().textSecondary)
              .borderRadius(12)
              .backgroundColor(this.tokens().control)
              .onClick(() => {
                this.page -= 1;
              })
          }
          Button(this.page === 2 ? '开始使用' : '下一步')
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
