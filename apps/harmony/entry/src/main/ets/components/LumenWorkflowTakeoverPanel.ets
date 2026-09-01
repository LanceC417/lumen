import { lumenText } from '../constants/LumenI18n';
import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { LumenIcon } from './LumenIcon';

/** Compact stage-five actions in the existing inspector, not another editor navigation level. */
@Component
export struct LumenWorkflowTakeoverPanel {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop title: string = '风光结果';
  @Prop guidance: string = '';
  @Prop diagnosticsVisible: boolean = false;
  @Prop supportsSourceBrush: boolean = false;
  @Prop busy: boolean = false;
  @Prop maskLabel: string = '编辑结果遮罩';
  @State private expanded: boolean = false;
  onPrepare: () => void = () => {};
  onToggleDiagnostics: () => void = () => {};
  onSourceBrush: () => void = () => {};
  onEditMask: () => void = () => {};
  onHeal: () => void = () => {};
  onClone: () => void = () => {};
  onReopenRecipe: () => void = () => {};
  onOpenWorkbench: () => void = () => {};

  private tokens(): LumenThemeTokens { return resolveLumenTheme(this.isDarkMode); }

  @Builder
  private action(label: string, callback: () => void, emphasized: boolean = false) {
    Button(lumenText(label, this.language)).layoutWeight(1).height(38).padding({ left: 9, right: 9 })
      .fontSize(LUMEN_METRICS.fontXs)
      .fontColor(emphasized ? this.tokens().accent : this.tokens().textSecondary)
      .backgroundColor(emphasized ? this.tokens().warningBg : this.tokens().control)
      .borderRadius(8).enabled(!this.busy).onClick(() => callback())
  }

  build() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        LumenIcon({ name: 'layers', iconSize: 17, color: this.tokens().accent })
        Text(lumenText('风光结果 · 精调', this.language)).layoutWeight(1).fontSize(LUMEN_METRICS.fontSm)
          .fontWeight(FontWeight.Medium).fontColor(this.tokens().textPrimary)
        Text(lumenText(this.expanded ? '收起' : '展开', this.language)).fontSize(10).fontColor(this.tokens().textTertiary)
        LumenIcon({ name: this.expanded ? 'up' : 'down', iconSize: 14, color: this.tokens().icon })
      }.width('100%').constraintSize({ minHeight: 28 })
        .accessibilityText(lumenText(`风光结果精调，${this.expanded ? '收起操作' : '展开操作'}`, this.language))
        .onClick(() => { this.expanded = !this.expanded; })
      if (this.expanded) {
        Column({ space: 5 }) {
          Text(lumenText('第 5 步 · 精调与导出', this.language)).fontSize(10).fontColor(this.tokens().accent)
          Text(lumenText(this.title, this.language)).fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
            .fontColor(this.tokens().textPrimary)
          if (this.guidance !== '') {
            Text(lumenText(this.guidance, this.language)).width('100%').fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.tokens().textTertiary).lineHeight(18)
          }
        }.width('100%').alignItems(HorizontalAlign.Start)
        Row({ space: 7 }) {
          this.action('进入手动精修', this.onPrepare, true)
          this.action(this.diagnosticsVisible ? '隐藏诊断图' : '显示诊断图', this.onToggleDiagnostics)
        }.width('100%')
        if (this.supportsSourceBrush) {
          Row({ space: 7 }) {
            this.action('来源帧画笔', this.onSourceBrush, true)
            this.action(this.maskLabel, this.onEditMask)
          }.width('100%')
        } else {
          Row() { this.action(this.maskLabel, this.onEditMask) }.width('100%')
        }
        Row({ space: 7 }) {
          this.action('局部修复', this.onHeal)
          this.action('仿制修补', this.onClone)
        }.width('100%')
        Row({ space: 7 }) {
          this.action('重新打开配方', this.onReopenRecipe)
          this.action('查看工作台', this.onOpenWorkbench)
        }.width('100%')
        Text(lumenText(this.busy ? '当前像素操作尚未结束，请稍候。' : '编辑与撤销沿用当前项目；完成后使用顶部导出。', this.language))
          .width('100%').fontSize(10).fontColor(this.tokens().textTertiary).lineHeight(17)
      }
    }.width('100%').padding(13).alignItems(HorizontalAlign.Start).borderRadius(12)
      .backgroundColor(this.tokens().panelMuted).border({ width: 1, color: this.tokens().divider })
  }
}
