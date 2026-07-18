import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { LumenIconButton, LumenToolbarActionButton } from './LumenControls';

/** 编辑器顶栏只呈现项目状态并转发文件/视图动作，不持有保存或导出业务。 */
@Component
export struct LumenEditorTopBar {
  @Prop isDarkMode: boolean = true;
  @Prop projectName: string = '';
  @Prop dirty: boolean = false;
  @Prop canUndo: boolean = false;
  @Prop canRedo: boolean = false;
  @Prop zoomPercent: number = 100;
  onBack: () => void = () => {};
  onUndo: () => void = () => {};
  onRedo: () => void = () => {};
  onZoomOut: () => void = () => {};
  onZoomIn: () => void = () => {};
  onFit: () => void = () => {};
  onImport: () => void = () => {};
  onSave: () => void = () => {};
  onExport: () => void = () => {};
  onHide: () => void = () => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  build() {
    Row() {
      Row({ space: LUMEN_METRICS.spaceSm }) {
        LumenIconButton({ isDarkMode: this.isDarkMode, iconName: 'back', action: this.onBack })
        Column({ space: 2 }) {
          Text(this.projectName === '' ? '未命名项目' : this.projectName)
            .fontSize(LUMEN_METRICS.fontMd)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.tokens().textPrimary)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .constraintSize({ maxWidth: 240 })
          Text(this.dirty ? '有未保存修改' : '已保存到本地')
            .fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.dirty ? this.tokens().warning : this.tokens().textTertiary)
        }
        .alignItems(HorizontalAlign.Start)
      }
      .alignItems(VerticalAlign.Center)

      Blank()
      Row({ space: LUMEN_METRICS.spaceXs }) {
        LumenIconButton({ isDarkMode: this.isDarkMode, iconName: 'undo', isEnabled: this.canUndo,
          action: this.onUndo })
        LumenIconButton({ isDarkMode: this.isDarkMode, iconName: 'redo', isEnabled: this.canRedo,
          action: this.onRedo })
        LumenIconButton({ isDarkMode: this.isDarkMode, iconName: 'minus', action: this.onZoomOut })
        Text(`${this.zoomPercent}%`)
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.tokens().textTertiary)
          .width(42)
          .textAlign(TextAlign.Center)
        LumenIconButton({ isDarkMode: this.isDarkMode, iconName: 'plus', action: this.onZoomIn })
        LumenIconButton({ isDarkMode: this.isDarkMode, iconName: 'reset', action: this.onFit })
      }
      .height(48)
      .padding({ left: 4, right: 4 })
      .alignItems(VerticalAlign.Center)
      .borderRadius(LUMEN_METRICS.radiusSm)
      .backgroundColor(this.tokens().panelMuted)

      Blank()
      Row({ space: LUMEN_METRICS.spaceSm }) {
        LumenToolbarActionButton({ isDarkMode: this.isDarkMode, iconName: 'folder', label: '导入',
          action: this.onImport })
        LumenToolbarActionButton({ isDarkMode: this.isDarkMode, iconName: 'save', label: '保存',
          action: this.onSave })
        LumenToolbarActionButton({ isDarkMode: this.isDarkMode, iconName: 'export', label: '导出', primary: true,
          action: this.onExport })
        LumenIconButton({ isDarkMode: this.isDarkMode, iconName: 'up', action: this.onHide })
      }
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .height(LUMEN_METRICS.topBarHeight)
    .padding({ left: LUMEN_METRICS.spaceLg, right: LUMEN_METRICS.spaceLg })
    .alignItems(VerticalAlign.Center)
    .backgroundColor(this.tokens().topBar)
    .border({ width: { bottom: 1 }, color: this.tokens().divider })
    .gesture(
      PanGesture({ fingers: 1, direction: PanDirection.Vertical })
        .onActionEnd((event: GestureEvent) => {
          if (event.offsetY < -18) this.onHide();
        })
    )
  }
}
