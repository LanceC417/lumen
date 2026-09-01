import { LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';

/**
 * 选中状态必须直接作为 @Prop 传递，不能经 @Builder 的布尔值形参中转。
 * 后者只保留初次构建的值，导致设置已生效而视觉高亮仍停在旧选项。
 */
@Component
export struct LumenSettingsChoice {
  @Prop label: string = '';
  @Prop selected: boolean = false;
  @Prop isDarkMode: boolean = true;
  @Prop busy: boolean = false;
  onSelect: () => void = () => {};

  private tokens(): LumenThemeTokens { return resolveLumenTheme(this.isDarkMode); }

  build() {
    Button(this.label, { type: ButtonType.Normal })
      .width('100%').height(48).borderRadius(12).fontSize(15)
      .fontWeight(this.selected ? FontWeight.Medium : FontWeight.Regular)
      .fontColor(this.selected ? this.tokens().accentText : this.tokens().textPrimary)
      .backgroundColor(this.selected ? this.tokens().accent : this.tokens().control)
      .accessibilitySelected(this.selected).enabled(!this.busy).onClick(this.onSelect)
  }
}
