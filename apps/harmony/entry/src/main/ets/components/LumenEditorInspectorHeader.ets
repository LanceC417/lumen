import { lumenText } from '../constants/LumenI18n';
import { LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';

/** 检查器标题自主管理语言刷新，主页面不再为纯展示增加响应式字段。 */
@Component
export struct LumenEditorInspectorHeader {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop group: string = 'adjustments';
  onCollapse: () => void = () => {};
  private tokens(): LumenThemeTokens { return resolveLumenTheme(this.isDarkMode); }
  build() {
    Row() {
      Text(lumenText(this.group === 'crop' ? '裁切' : this.group === 'local' ? '局部' :
        this.group === 'layers' ? '图层' : '调整', this.language))
        .fontSize(15).fontWeight(FontWeight.Medium).fontColor(this.tokens().textPrimary)
      Blank()
      Button(lumenText('收起', this.language)).height(48).padding({ left: 12, right: 12 }).fontSize(13)
        .fontColor(this.tokens().textSecondary).backgroundColor(this.tokens().control).borderRadius(10)
        .onClick(this.onCollapse)
    }.width('100%').height(58).padding({ left: 16, right: 10 })
      .border({ width: { bottom: 1 }, color: this.tokens().divider })
  }
}
