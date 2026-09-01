import { lumenText } from '../constants/LumenI18n';
import { LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';

/** 顶栏隐藏后的窄触控热区：点击或向下拉均可重新显示顶栏。 */
@Component
export struct LumenEditorChromeRevealGrip {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean;
  onReveal: () => void = () => {};

  private themeTokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  build() {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Column() {
        Row()
          .width(112)
          .height(4)
          .borderRadius(2)
          .backgroundColor(this.themeTokens().textSecondary)
          .opacity(0.55)
      }
      .width('100%')
      .height('100%')
      .alignItems(HorizontalAlign.Center)
      .justifyContent(FlexAlign.Start)
      .padding({ top: 7 })
    }
    .width('100%')
    .height(52)
    .backgroundColor(Color.Transparent)
    .position({ x: 0, y: 0 })
    .onClick(() => this.onReveal())
    .gesture(
      PanGesture({ fingers: 1, direction: PanDirection.Vertical })
        .onActionEnd((event: GestureEvent) => {
          if (event.offsetY > 12) this.onReveal();
        })
    )
  }
}

/** 画布左下角的短状态提示；使用中性深色玻璃胶囊，避免状态色干扰照片判断。 */
@Component
export struct LumenEditorFloatingStatus {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean;
  @Prop message: string;
  @Prop viewportHeight: number;

  private themeTokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  build() {
    Text(lumenText(this.message, this.language))
      .fontSize(11)
      .fontColor('#FFFFFF')
      .maxLines(2)
      .lineHeight(16)
      .constraintSize({ maxWidth: 560 })
      .textOverflow({ overflow: TextOverflow.Ellipsis })
      .padding({ left: 12, right: 12, top: 7, bottom: 7 })
      .borderRadius(15)
      .backgroundColor('#B32C2C2E')
      .border({ width: 1, color: '#33FFFFFF' })
      .shadow({ radius: 8, color: this.themeTokens().shadow, offsetX: 0, offsetY: 3 })
      .position({ x: 16, y: Math.max(16, this.viewportHeight - 48) })
  }
}

/** 检查器收起后保留在右缘的明确入口，避免用户只能靠重复点击底部工具猜测恢复方式。 */
@Component
export struct LumenEditorInspectorRevealButton {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean;
  @Prop label: string = '调整';
  @Prop viewportWidth: number;
  onReveal: () => void = () => {};

  private themeTokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  build() {
    Button(lumenText(`‹  展开${this.label}`, this.language), { type: ButtonType.Normal, stateEffect: true })
      .width(112).height(42).fontSize(12).fontWeight(FontWeight.Medium)
      .fontColor(this.themeTokens().textPrimary)
      .backgroundColor(this.themeTokens().panelElevated)
      .border({ width: 1, color: this.themeTokens().border })
      .borderRadius(12).shadow({ radius: 8, color: this.themeTokens().shadow, offsetX: 0, offsetY: 3 })
      .position({ x: Math.max(8, this.viewportWidth - 120), y: 74 }).zIndex(29)
      .onClick(() => this.onReveal())
  }
}
