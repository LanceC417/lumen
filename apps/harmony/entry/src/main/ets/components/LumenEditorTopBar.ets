import { lumenText } from '../constants/LumenI18n';
import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { LumenIconButton, LumenToolbarActionButton } from './LumenControls';

/** 编辑器顶栏只呈现项目状态并转发文件/视图动作，不持有保存或导出业务。 */
@Component
export struct LumenEditorTopBar {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop projectName: string = '';
  @Prop dirty: boolean = false;
  @Prop savePhase: string = 'saved';
  @Prop canUndo: boolean = false;
  @Prop canRedo: boolean = false;
  @Prop historyLabel: string = '0/0';
  @Prop previewUnadjusted: boolean = false;
  @Prop zoomPercent: number = 100;
  @State private barWidth: number = 1280;
  onBack: () => void = () => {};
  onUndo: () => void = () => {};
  onRedo: () => void = () => {};
  onHistory: () => void = () => {};
  onZoomOut: () => void = () => {};
  onZoomIn: () => void = () => {};
  onFit: () => void = () => {};
  onSave: () => void = () => {};
  onExport: () => void = () => {};
  onOpenSettings: () => void = () => {};
  onPreviewUnadjusted: (visible: boolean) => void = () => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  /** 本地项目落盘与图库原照片更新是两件事，状态不能暗示已写回图库。 */
  private saveStatusLabel(): string {
    if (this.savePhase === 'saving') return '正在保存项目…';
    if (this.savePhase === 'failed') return '项目保存失败';
    return this.dirty || this.savePhase === 'dirty' ? '项目有未保存更改' : '项目已保存';
  }

  build() {
    Row() {
      Row({ space: LUMEN_METRICS.spaceSm }) {
        LumenIconButton({ isDarkMode: this.isDarkMode, iconName: 'back', accessibleLabel: '返回首页', action: this.onBack })
        Column({ space: 2 }) {
          Text(this.projectName === '' ? lumenText('未命名项目', this.language) : this.projectName)
            .fontSize(LUMEN_METRICS.fontMd).fontWeight(FontWeight.Medium)
            .fontColor(this.tokens().textPrimary).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
          Row({ space: 5 }) {
            Circle({ width: 6, height: 6 }).fill(this.savePhase === 'failed' ? this.tokens().danger :
              (this.dirty || this.savePhase === 'dirty' ? this.tokens().warning : this.tokens().success))
            Text(lumenText(this.saveStatusLabel(), this.language))
              .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width(this.barWidth < 900 ? 210 : 300)
      .alignItems(VerticalAlign.Center)

      Row() {
        Row({ space: LUMEN_METRICS.spaceXs }) {
          LumenIconButton({ isDarkMode: this.isDarkMode, iconName: 'undo', accessibleLabel: '撤销', isEnabled: this.canUndo,
            action: this.onUndo })
          LumenIconButton({ isDarkMode: this.isDarkMode, iconName: 'redo', accessibleLabel: '重做', isEnabled: this.canRedo,
            action: this.onRedo })
          if (this.barWidth < 900) {
            LumenIconButton({ isDarkMode: this.isDarkMode, iconName: 'history', accessibleLabel: '历史记录',
              hitSize: 44, action: this.onHistory })
          } else {
            Button(lumenText(`历史 ${this.historyLabel}`, this.language), { type: ButtonType.Normal, stateEffect: true })
              .height(44).padding({ left: 8, right: 8 }).fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.tokens().textSecondary).borderRadius(9).backgroundColor(Color.Transparent)
              .onClick(this.onHistory)
          }
          if (this.barWidth >= 1100) {
            LumenIconButton({ isDarkMode: this.isDarkMode, iconName: 'minus', accessibleLabel: '缩小画布', action: this.onZoomOut })
            Text(`${this.zoomPercent}%`).fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textTertiary)
              .width(42).textAlign(TextAlign.Center)
            LumenIconButton({ isDarkMode: this.isDarkMode, iconName: 'plus', accessibleLabel: '放大画布', action: this.onZoomIn })
            LumenIconButton({ isDarkMode: this.isDarkMode, iconName: 'reset', accessibleLabel: '完整适配画布', action: this.onFit })
          } else {
            Button(`${this.zoomPercent}%`, { type: ButtonType.Normal }).width(54).height(44)
              .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textSecondary).backgroundColor(Color.Transparent)
              .accessibilityText(lumenText('完整适配画布', this.language)).onClick(this.onFit)
          }
        }
        .height(48)
        .padding({ left: 4, right: 4 })
        .alignItems(VerticalAlign.Center)
        .borderRadius(LUMEN_METRICS.radiusSm)
        .backgroundColor(Color.Transparent)
      }
      .layoutWeight(1).height(48).justifyContent(FlexAlign.Center)

      Row({ space: LUMEN_METRICS.spaceXs }) {
        Button(lumenText('对比', this.language), { type: ButtonType.Normal, stateEffect: true })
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
        if (this.barWidth < 900) {
          LumenIconButton({ isDarkMode: this.isDarkMode, iconName: 'save', accessibleLabel: '保存项目', hitSize: 44,
            action: this.onSave })
          LumenIconButton({ isDarkMode: this.isDarkMode, iconName: 'export', accessibleLabel: '导出', hitSize: 44,
            action: this.onExport })
        } else {
          LumenToolbarActionButton({ isDarkMode: this.isDarkMode, iconName: 'save', label: '保存项目', action: this.onSave })
          LumenToolbarActionButton({ isDarkMode: this.isDarkMode, iconName: 'export', label: '导出', primary: true,
            action: this.onExport })
        }
        LumenIconButton({ isDarkMode: this.isDarkMode, iconName: 'settings', accessibleLabel: '设置', hitSize: 44,
          action: this.onOpenSettings })
      }
      .justifyContent(FlexAlign.End)
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .height(LUMEN_METRICS.topBarHeight)
    .padding({ left: this.barWidth < 900 ? 12 : LUMEN_METRICS.spaceLg,
      right: this.barWidth < 900 ? 12 : LUMEN_METRICS.spaceLg })
    .onAreaChange((_oldArea: Area, newArea: Area) => {
      const width = Number(newArea.width);
      if (Number.isFinite(width) && width > 0 && width !== this.barWidth) this.barWidth = width;
    })
    .alignItems(VerticalAlign.Center)
    .backgroundColor(this.tokens().topBar)
    .border({ width: { bottom: 1 }, color: this.tokens().divider })
  }
}
