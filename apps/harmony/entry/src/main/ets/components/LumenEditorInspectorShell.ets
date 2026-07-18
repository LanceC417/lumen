import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';

/**
 * 编辑器右侧检查器外壳。
 *
 * 组件只管理浮层位置、页签视觉和右滑收起手势；三个页签的业务内容通过
 * @BuilderParam 由页面注入。新增检查器页签时，应先扩展这里的布局，不要再把
 * 浮层边框、滚动容器或页签按钮复制回 Index.ets。
 */
@Component
export struct LumenEditorInspectorShell {
  @Prop isDarkMode: boolean;
  @Prop activePanel: string;
  @Prop panelWidth: number;
  @Prop panelHeight: number;
  @Prop positionX: number;
  @Prop positionY: number;
  @BuilderParam adjustmentContent: () => void;
  @BuilderParam layersContent: () => void;
  @BuilderParam infoContent: () => void;
  onSelectPanel: (panel: string) => void = () => {};
  onDismiss: () => void = () => {};

  private themeTokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  @Builder
  private panelTab(label: string, panelName: string) {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Text(label)
        .fontSize(LUMEN_METRICS.fontMd)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.activePanel === panelName
          ? this.themeTokens().iconActive : this.themeTokens().textTertiary)
        .maxLines(1)
    }
    .layoutWeight(1)
    .height(36)
    .margin({ left: 3, right: 3 })
    .borderRadius(12)
    .backgroundColor(this.activePanel === panelName ? this.themeTokens().layerRowActive : Color.Transparent)
    .onClick(() => this.onSelectPanel(panelName))
  }

  build() {
    Column() {
      Row() {
        this.panelTab('精调', '检查器')
        this.panelTab('图层', '图层')
        this.panelTab('信息', '帮助')
      }
      .width('100%')
      .height(50)
      .padding({ left: 7, right: 7, top: 7, bottom: 7 })
      .border({ width: { bottom: 1 }, color: this.themeTokens().divider })

      Scroll() {
        Column() {
          if (this.activePanel === '检查器') {
            this.adjustmentContent()
          } else if (this.activePanel === '帮助') {
            this.infoContent()
          } else {
            this.layersContent()
          }
        }
        .width('100%')
        .constraintSize({ minHeight: '100%' })
        .alignItems(HorizontalAlign.Start)
        .justifyContent(FlexAlign.Start)
      }
      .width('100%')
      .layoutWeight(1)
      .align(Alignment.TopStart)
      .scrollBar(BarState.Off)
    }
    .width(this.panelWidth)
    .height(this.panelHeight)
    .borderRadius(14)
    .backgroundColor(this.themeTokens().panelElevated)
    .border({ width: 1, color: this.themeTokens().border })
    .shadow({ radius: 10, color: this.themeTokens().shadow, offsetX: 0, offsetY: 4 })
    .clip(true)
    .position({ x: this.positionX, y: this.positionY })
    .gesture(
      PanGesture({ fingers: 1, direction: PanDirection.Horizontal })
        .onActionEnd((event: GestureEvent) => {
          if (event.offsetX > 54) this.onDismiss();
        })
    )
  }
}
