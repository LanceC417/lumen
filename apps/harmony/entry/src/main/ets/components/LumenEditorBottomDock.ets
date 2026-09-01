import { lumenText } from '../constants/LumenI18n';
import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { LumenIcon } from './LumenIcon';

/**
 * 编辑器底部工具域。这里拥有“分组 -> 可见动作”的展示规则，页面只处理动作语义。
 * 新增工具时先把动作放进正确分组，再在页面的统一分发方法中接入业务，避免按钮散回 Index.ets。
 */
export type LumenEditorDockGroup = 'adjust' | 'local' | 'layers' | 'crop';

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
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop group: LumenEditorDockGroup = 'adjust';
  @Prop expanded: boolean = false;
  @Prop dockWidth: number = 640;
  @Prop viewportWidth: number = 1280;
  @Prop viewportHeight: number = 800;
  @Prop inspectorVisible: boolean = true;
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
  private groupButton(iconName: string, label: string, value: LumenEditorDockGroup) {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Column({ space: 2 }) {
        LumenIcon({ name: iconName, iconSize: 21,
          color: this.group === value ? this.tokens().iconActive : this.tokens().icon })
        Text(lumenText(this.group === value && !this.inspectorVisible ? `展开${label}` : label, this.language))
          .fontSize(10)
          .fontColor(this.group === value ? this.tokens().iconActive : this.tokens().textTertiary)
      }
    }
    .width(this.group === value && !this.inspectorVisible ? 88 : 66)
    .height(52)
    .borderRadius(16)
    .backgroundColor(this.group === value ? this.tokens().layerRowActive : Color.Transparent)
    .onClick(() => this.onGroupSelect(value, this.group === value))
  }

  build() {
    Column() {
      Row({ space: 2 }) {
        this.groupButton('slider', '调整', 'adjust')
        this.groupButton('mask', '局部', 'local')
        this.groupButton('layers', '图层', 'layers')
        this.groupButton('crop', '裁切', 'crop')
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
      y: Math.max(12, this.viewportHeight - 80)
    })
  }
}
