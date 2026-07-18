import { LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';

/** 顶栏隐藏后的窄触控热区：点击或向下拉均可重新显示顶栏。 */
@Component
export struct LumenEditorChromeRevealGrip {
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

/** 画布左下角的短状态提示，保持单行且不侵占可编辑区域。 */
@Component
export struct LumenEditorFloatingStatus {
  @Prop isDarkMode: boolean;
  @Prop message: string;
  @Prop viewportHeight: number;

  private themeTokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  build() {
    Text(this.message)
      .fontSize(11)
      .fontColor(this.themeTokens().textSecondary)
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
      .padding({ left: 12, right: 12, top: 7, bottom: 7 })
      .borderRadius(15)
      .backgroundColor(this.themeTokens().overlayBg)
      .position({ x: 16, y: Math.max(16, this.viewportHeight - 48) })
  }
}
