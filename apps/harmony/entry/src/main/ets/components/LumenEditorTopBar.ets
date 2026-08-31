import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { LumenIconButton, LumenToolbarActionButton } from './LumenControls';

/** 编辑器顶栏只呈现项目状态并转发文件/视图动作，不持有保存或导出业务。 */
@Component
export struct LumenEditorTopBar {
  @Prop isDarkMode: boolean = true;
  @Prop projectName: string = '';
  @Prop dirty: boolean = false;
  @Prop savePhase: string = 'saved';
  @Prop canUndo: boolean = false;
  @Prop canRedo: boolean = false;
  @Prop historyLabel: string = '0/0';
  @Prop previewUnadjusted: boolean = false;
  @Prop zoomPercent: number = 100;
  onBack: () => void = () => {};
  onUndo: () => void = () => {};
  onRedo: () => void = () => {};
  onHistory: () => void = () => {};
  onZoomOut: () => void = () => {};
  onZoomIn: () => void = () => {};
  onFit: () => void = () => {};
  onSave: () => void = () => {};
  onExport: () => void = () => {};
  onPreviewUnadjusted: (visible: boolean) => void = () => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  build() {
    Row() {
      Row({ space: LUMEN_METRICS.spaceSm }) {
        LumenIconButton({ isDarkMode: this.isDarkMode, iconName: 'back', accessibleLabel: '返回首页', action: this.onBack })
        Column({ space: 2 }) {
          Text(this.projectName === '' ? '未命名项目' : this.projectName)
            .fontSize(LUMEN_METRICS.fontMd).fontWeight(FontWeight.Medium)
            .fontColor(this.tokens().textPrimary).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).constraintSize({ maxWidth: 240 })
          Row({ space: 5 }) {
            Circle({ width: 6, height: 6 }).fill(this.savePhase === 'failed' ? this.tokens().danger :
              (this.dirty || this.savePhase === 'dirty' ? this.tokens().warning : this.tokens().success))
            Text(this.savePhase === 'saving' ? '正在保存…' : this.savePhase === 'failed' ? '保存失败' :
              (this.dirty || this.savePhase === 'dirty' ? '有未保存更改' : '已保存'))
              .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
          }
        }
        .alignItems(HorizontalAlign.Start)
      }
      .alignItems(VerticalAlign.Center)

      Blank()
      Row({ space: LUMEN_METRICS.spaceXs }) {
        LumenIconButton({ isDarkMode: this.isDarkMode, iconName: 'undo', accessibleLabel: '撤销', isEnabled: this.canUndo,
          action: this.onUndo })
        LumenIconButton({ isDarkMode: this.isDarkMode, iconName: 'redo', accessibleLabel: '重做', isEnabled: this.canRedo,
          action: this.onRedo })
        Button(`历史 ${this.historyLabel}`, { type: ButtonType.Normal, stateEffect: true })
          .height(40).padding({ left: 10, right: 10 }).fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.tokens().textSecondary).borderRadius(9).backgroundColor(Color.Transparent)
          .onClick(this.onHistory)
        LumenIconButton({ isDarkMode: this.isDarkMode, iconName: 'minus', accessibleLabel: '缩小画布', action: this.onZoomOut })
        Text(`${this.zoomPercent}%`)
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.tokens().textTertiary)
          .width(42)
          .textAlign(TextAlign.Center)
        LumenIconButton({ isDarkMode: this.isDarkMode, iconName: 'plus', accessibleLabel: '放大画布', action: this.onZoomIn })
        LumenIconButton({ isDarkMode: this.isDarkMode, iconName: 'reset', accessibleLabel: '完整适配画布', action: this.onFit })
      }
      .height(48)
      .padding({ left: 4, right: 4 })
      .alignItems(VerticalAlign.Center)
      .borderRadius(LUMEN_METRICS.radiusSm)
      .backgroundColor(Color.Transparent)

      Blank()
      Row({ space: LUMEN_METRICS.spaceSm }) {
        Button('对比', { type: ButtonType.Normal, stateEffect: true })
          .height(48).padding({ left: 14, right: 14 }).fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.previewUnadjusted ? this.tokens().iconActive : this.tokens().textSecondary)
          .borderRadius(10)
          .backgroundColor(this.previewUnadjusted ? this.tokens().layerRowActive : this.tokens().control)
          .onTouch((event: TouchEvent) => {
            if (event.type === TouchType.Down) this.onPreviewUnadjusted(true);
            else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
              this.onPreviewUnadjusted(false);
            }
          })
        LumenToolbarActionButton({ isDarkMode: this.isDarkMode, iconName: 'save', label: '保存',
          action: this.onSave })
        LumenToolbarActionButton({ isDarkMode: this.isDarkMode, iconName: 'export', label: '导出', primary: true,
          action: this.onExport })
      }
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .height(LUMEN_METRICS.topBarHeight)
    .padding({ left: LUMEN_METRICS.spaceLg, right: LUMEN_METRICS.spaceLg })
    .alignItems(VerticalAlign.Center)
    .backgroundColor(this.tokens().topBar)
    .border({ width: { bottom: 1 }, color: this.tokens().divider })
  }
}
