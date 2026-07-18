import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { LumenIcon } from './LumenIcon';

/**
 * 编辑器底部工具域。这里拥有“分组 -> 可见动作”的展示规则，页面只处理动作语义。
 * 新增工具时先把动作放进正确分组，再在页面的统一分发方法中接入业务，避免按钮散回 Index.ets。
 */
export type LumenEditorDockGroup = 'specialty' | 'color' | 'local' | 'geometry' | 'organize';

export type LumenEditorDockActionId =
  'hdr' | 'focus-stack' | 'stack' | 'panorama' | 'star-reduction' | 'timelapse' |
  'tone' | 'effects' | 'lut' | 'parameter-sync' | 'raw-development' |
  'selection-brush' | 'heal' | 'clone' | 'mask-brush' | 'linear-mask' | 'radial-mask' |
  'sky-mask' | 'ground-mask' | 'star-mask' | 'luminance-mask' | 'toggle-mask' |
  'invert-mask' | 'remove-mask' | 'geometry' | 'rotate-left' | 'rotate-right' | 'fit-canvas' |
  'blank-layer' | 'image-layer' | 'clipboard-layer' | 'text-layer' | 'shape-layer' |
  'align-left' | 'align-center-horizontal' | 'align-right' | 'align-top' |
  'align-center-vertical' | 'align-bottom' | 'distribute-horizontal' | 'distribute-vertical' |
  'undo' | 'redo' | 'batch-export';

@Component
export struct LumenEditorBottomDock {
  @Prop isDarkMode: boolean = true;
  @Prop group: LumenEditorDockGroup = 'specialty';
  @Prop expanded: boolean = false;
  @Prop dockWidth: number = 640;
  @Prop viewportWidth: number = 1280;
  @Prop viewportHeight: number = 800;
  @Prop hasRawSource: boolean = false;
  @Prop supportsPixelRangeMask: boolean = false;
  @Prop hasMask: boolean = false;
  @Prop maskEnabled: boolean = false;
  @Prop selectedLayerCount: number = 0;
  onGroupSelect: (group: LumenEditorDockGroup, repeated: boolean) => void = () => {};
  onAction: (id: LumenEditorDockActionId) => void = () => {};
  onToggleInspector: () => void = () => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  @Builder
  private action(iconName: string, label: string, id: LumenEditorDockActionId) {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Row({ space: 7 }) {
        LumenIcon({ name: iconName, iconSize: 18, color: this.tokens().icon })
        Text(label).fontSize(11).fontColor(this.tokens().textPrimary)
      }
    }
    .height(40)
    .padding({ left: 12, right: 12 })
    .borderRadius(12)
    .backgroundColor(this.tokens().control)
    .onClick(() => this.onAction(id))
  }

  @Builder
  private groupButton(iconName: string, label: string, value: LumenEditorDockGroup) {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Column({ space: 2 }) {
        LumenIcon({ name: iconName, iconSize: 21,
          color: this.group === value ? this.tokens().iconActive : this.tokens().icon })
        Text(label)
          .fontSize(10)
          .fontColor(this.group === value ? this.tokens().iconActive : this.tokens().textTertiary)
      }
    }
    .width(66)
    .height(52)
    .borderRadius(16)
    .backgroundColor(this.group === value ? this.tokens().layerRowActive : Color.Transparent)
    .onClick(() => this.onGroupSelect(value, this.group === value))
  }

  @Builder
  private expandedActions() {
    if (this.group === 'specialty') {
      this.action('slider', 'HDR', 'hdr')
      this.action('layers', '景深', 'focus-stack')
      this.action('copy', '堆栈', 'stack')
      this.action('move', '全景', 'panorama')
      this.action('magic', '缩星', 'star-reduction')
      this.action('redo', '延时', 'timelapse')
    } else if (this.group === 'color') {
      this.action('slider', '光线与色彩', 'tone')
      this.action('magic', '风光光效', 'effects')
      this.action('layers', '3D LUT', 'lut')
      this.action('copy', '同步本组', 'parameter-sync')
      if (this.hasRawSource) this.action('layers', 'RAW 显影', 'raw-development')
    } else if (this.group === 'local') {
      this.action('mask', '选区与画笔', 'selection-brush')
      this.action('heal', '修复', 'heal')
      this.action('stamp', '克隆', 'clone')
      this.action('pen', '蒙版画笔', 'mask-brush')
      this.action('mask', '线性渐变', 'linear-mask')
      this.action('spot', '径向渐变', 'radial-mask')
      if (this.supportsPixelRangeMask) {
        this.action('magic', '天空蒙版', 'sky-mask')
        this.action('layers', '地景蒙版', 'ground-mask')
        this.action('spot', '星点蒙版', 'star-mask')
      }
      this.action('slider', '亮度范围', 'luminance-mask')
      if (this.hasMask) {
        this.action('eye', this.maskEnabled ? '停用蒙版' : '启用蒙版', 'toggle-mask')
        this.action('reset', '反相', 'invert-mask')
        this.action('trash', '移除蒙版', 'remove-mask')
      }
    } else if (this.group === 'geometry') {
      this.action('crop', '裁剪与变换', 'geometry')
      this.action('rotateLeft', '左转 90°', 'rotate-left')
      this.action('rotateRight', '右转 90°', 'rotate-right')
      this.action('reset', '适合画布', 'fit-canvas')
    } else {
      this.action('plus', '空白层', 'blank-layer')
      this.action('folder', '图片层', 'image-layer')
      this.action('copy', '粘贴', 'clipboard-layer')
      this.action('text', '文字', 'text-layer')
      this.action('mask', '形状', 'shape-layer')
      if (this.selectedLayerCount > 1) {
        this.action('move', '左对齐', 'align-left')
        this.action('move', '水平居中', 'align-center-horizontal')
        this.action('move', '右对齐', 'align-right')
        this.action('move', '顶对齐', 'align-top')
        this.action('move', '垂直居中', 'align-center-vertical')
        this.action('move', '底对齐', 'align-bottom')
      }
      if (this.selectedLayerCount > 2) {
        this.action('move', '水平分布', 'distribute-horizontal')
        this.action('move', '垂直分布', 'distribute-vertical')
      }
      this.action('undo', '撤销', 'undo')
      this.action('redo', '重做', 'redo')
      this.action('export', '批量导出', 'batch-export')
    }
  }

  build() {
    Column({ space: 8 }) {
      if (this.expanded) {
        Scroll() {
          Row({ space: 8 }) { this.expandedActions() }
            .height(54).padding({ left: 8, right: 8 })
        }
        .width('100%').height(54)
        .scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
        .borderRadius(16).backgroundColor(this.tokens().panelElevated)
        .border({ width: 1, color: this.tokens().border })
      }

      Row({ space: 2 }) {
        this.groupButton('magic', '专项', 'specialty')
        this.groupButton('slider', '调色', 'color')
        this.groupButton('mask', '局部', 'local')
        this.groupButton('crop', '几何', 'geometry')
        this.groupButton('layers', '组织', 'organize')
        Divider().vertical(true).height(28).color(this.tokens().divider).margin({ left: 6, right: 6 })
        Button({ type: ButtonType.Circle, stateEffect: true }) {
          LumenIcon({ name: 'menu', iconSize: 22, color: this.tokens().icon })
        }
        .width(44).height(44).backgroundColor(Color.Transparent)
        .onClick(() => this.onToggleInspector())
      }
      .height(64).width('100%').padding({ left: 8, right: 8 })
      .borderRadius(22).backgroundColor(this.tokens().panelElevated)
      .border({ width: 1, color: this.tokens().border })
      .shadow({ radius: 8, color: this.tokens().shadow, offsetX: 0, offsetY: 4 })
    }
    .width(this.dockWidth)
    .alignItems(HorizontalAlign.Center)
    // 画布使用全屏组合手势；Dock 必须保持更高层级，确保 API 23 优先命中工具按钮。
    .zIndex(30)
    .position({
      x: Math.max(12, (this.viewportWidth - this.dockWidth) / 2),
      y: Math.max(12, this.viewportHeight - (this.expanded ? 144 : 80))
    })
  }
}
