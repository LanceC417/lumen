import { lumenText } from '../constants/LumenI18n';
import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { EditorHistoryPresentationItem } from '../models/EditorHistoryPresentation';

/** 可直接跳转任意保留节点的历史面板；未来节点保留到下一次编辑发生。 */
@Component
export struct LumenEditorHistoryPanel {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop items: EditorHistoryPresentationItem[] = [];
  @Prop currentIndex: number = -1;
  @Prop maximumSteps: number = 50;
  @Prop viewportWidth: number = 1280;
  @Prop viewportHeight: number = 900;
  @State private pendingBranchIndex: number = -1;
  onSelect: (index: number) => void = (_index: number): void => {};
  onConfirmBranch: () => void = (): void => {};
  onClose: () => void = (): void => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  private historyScrollMaxHeight(): number {
    // 分支确认区出现后必须从列表高度中预留空间。此前 Scroll 仍按无底栏状态
    // 占满面板，导致“继续编辑”按钮在横屏 Pad 上被 maxHeight 裁掉。
    const reservedHeight = this.pendingBranchIndex >= 0 ? 310 : 170;
    return Math.max(180, this.viewportHeight - reservedHeight);
  }

  build() {
    Column() {
      Row() {
        Column({ space: 2 }) {
          Text(lumenText('历史记录', this.language)).fontSize(LUMEN_METRICS.fontMd).fontWeight(FontWeight.Medium)
            .fontColor(this.tokens().textPrimary)
          Text(lumenText(`${this.currentIndex + 1}/${this.items.length} · 最多保留 ${this.maximumSteps} 步`, this.language))
            .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
        }.alignItems(HorizontalAlign.Start)
        Blank()
        Button(lumenText('关闭', this.language), { type: ButtonType.Normal, stateEffect: true })
          .height(40).padding({ left: 12, right: 12 }).fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.tokens().textSecondary).borderRadius(9).backgroundColor(this.tokens().control)
          .onClick(this.onClose)
      }.width('100%').height(58).padding({ left: 14, right: 8 }).alignItems(VerticalAlign.Center)

      Divider().color(this.tokens().divider)
      Scroll() {
        Column({ space: 4 }) {
          ForEach(this.items, (item: EditorHistoryPresentationItem) => {
            Row({ space: 10 }) {
              Text(lumenText(`${item.index + 1}`, this.language)).fontSize(11)
                .fontColor(item.selected ? this.tokens().iconActive : this.tokens().textTertiary)
                .width(28).textAlign(TextAlign.Center)
              Column({ space: 2 }) {
                Text(lumenText(item.title, this.language)).fontSize(LUMEN_METRICS.fontSm)
                  .fontWeight(item.selected ? FontWeight.Medium : FontWeight.Regular)
                  .fontColor(item.future ? this.tokens().textTertiary : this.tokens().textPrimary)
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(item.title.startsWith('编辑步骤 ') ? item.detail : lumenText(item.detail, this.language))
                  .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              }.alignItems(HorizontalAlign.Start).layoutWeight(1)
              if (item.selected) {
                Text(lumenText('当前', this.language)).fontSize(10).fontColor(this.tokens().iconActive)
              }
            }
            .width('100%').height(54).padding({ left: 8, right: 12 })
            .borderRadius(10).backgroundColor(item.selected ? this.tokens().layerRowActive : Color.Transparent)
            .opacity(item.future ? 0.62 : 1)
            .onClick(() => {
              if (item.index < this.items.length - 1) this.pendingBranchIndex = item.index;
              else this.onSelect(item.index);
            })
          // selected/future 会随任意节点恢复而改变；键必须包含状态，否则 API 23 的
          // ForEach 会复用旧行，出现顶部已是 5/7、列表“当前”仍留在第 7 步。
          }, (item: EditorHistoryPresentationItem): string =>
            `history-${item.index}-${item.selected ? 'current' : (item.future ? 'future' : 'past')}`)
        }.width('100%').padding(8)
      }.width('100%').constraintSize({ maxHeight: this.historyScrollMaxHeight() })

      if (this.pendingBranchIndex >= 0) {
        Column({ space: 10 }) {
          Text(lumenText('从这个节点继续？', this.language)).fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
            .fontColor(this.tokens().textPrimary)
          Text(lumenText(`继续后将移除后面的 ${this.items.length - this.pendingBranchIndex - 1} 个步骤。`, this.language))
            .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textSecondary)
          Row({ space: 8 }) {
            Button(lumenText('取消', this.language)).height(48).layoutWeight(1).fontSize(LUMEN_METRICS.fontSm)
              .fontColor(this.tokens().textSecondary).backgroundColor(this.tokens().control)
              .borderRadius(10).onClick(() => { this.pendingBranchIndex = -1; })
            Button(lumenText('继续编辑', this.language)).height(48).layoutWeight(1).fontSize(LUMEN_METRICS.fontSm)
              .fontColor(this.tokens().accentText).backgroundColor(this.tokens().accent).borderRadius(10)
              .onClick(() => {
                const index = this.pendingBranchIndex;
                this.pendingBranchIndex = -1;
                this.onSelect(index);
                this.onConfirmBranch();
              })
          }.width('100%')
        }.width('100%').padding(12).backgroundColor(this.tokens().panelMuted)
          .border({ width: 1, color: this.tokens().warning }).borderRadius(12)
      }
    }
    .width(330).constraintSize({ maxHeight: Math.max(300, this.viewportHeight - 92) })
    .borderRadius(16).backgroundColor(this.tokens().panelElevated)
    .border({ width: 1, color: this.tokens().border }).shadow({ radius: 18, color: '#33000000', offsetY: 8 })
    .position({ x: Math.max(12, this.viewportWidth - 342), y: LUMEN_METRICS.topBarHeight + 12 }).zIndex(40)
  }
}
