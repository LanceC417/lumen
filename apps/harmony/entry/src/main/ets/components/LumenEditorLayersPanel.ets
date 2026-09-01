import { lumenText } from '../constants/LumenI18n';
import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { EditorLayer } from '../models/EditorSession';
import { ADJUSTMENT_LAYER_TYPE, GROUP_LAYER_TYPE } from '../models/EditorLayerTypes';
import { LumenIconButton } from './LumenControls';
import { LumenIcon } from './LumenIcon';

/**
 * 图层面板的纯展示与触控组件。
 *
 * 页面负责项目权限和会话变更；组件只维护“添加菜单是否展开”和“左滑删除是否露出”
 * 两个短生命周期 UI 状态。这样图层行的手势不会继续挤在 Index.ets，也不会把临时状态
 * 写进项目文档。onRowPan 返回 true 时，组件才露出该行的删除动作。
 */
@Component
export struct LumenEditorLayersPanel {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop layers: EditorLayer[] = [];
  @Prop selectedLayerIds: string[] = [];
  @Prop selectedOpacity: number = 100;
  @Prop selectedBlendModeLabel: string = '正常';
  @Prop selectedLocked: boolean = false;
  @State private addMenuExpanded: boolean = false;
  @State private swipedLayerId: string = '';

  layerDepth: (layerId: string) => number = () => 0;
  layerSummary: (layer: EditorLayer) => string = () => '';
  layerPreviewUri: (layer: EditorLayer) => string = () => '';
  layerLocked: (layerId: string) => boolean = () => false;
  onAddPixel: () => void = () => {};
  onAddImage: () => void = () => {};
  onAddText: () => void = () => {};
  onAddShape: () => void = () => {};
  onAddAdjustment: () => void = () => {};
  onAddGroup: () => void = () => {};
  onDelete: (layerId: string) => void = () => {};
  onDuplicate: (layerId: string) => void = () => {};
  onSelect: (layerId: string) => void = () => {};
  onToggleVisible: (layerId: string) => void = () => {};
  onToggleLock: (layerId: string) => void = () => {};
  onToggleGroup: (layerId: string) => void = () => {};
  onEdit: (layer: EditorLayer) => void = (_layer: EditorLayer) => {};
  onSelectedOpacityChange: (value: number) => void = (_value: number) => {};
  onSelectedOpacityCommit: () => void = () => {};
  onCycleSelectedBlendMode: () => void = () => {};
  onRowPan: (layer: EditorLayer, offsetX: number, offsetY: number) => boolean = () => false;

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  private selected(layerId: string): boolean {
    return this.selectedLayerIds.indexOf(layerId) >= 0;
  }

  private finishAdd(action: () => void): void {
    action();
    this.addMenuExpanded = false;
  }

  @Builder
  private addChoice(label: string, action: () => void) {
    Button(lumenText(label, this.language))
      .height(34)
      .fontSize(LUMEN_METRICS.fontSm)
      .fontColor(this.tokens().textPrimary)
      .backgroundColor(this.tokens().control)
      .borderRadius(LUMEN_METRICS.radiusPill)
      .margin({ right: 6, bottom: 6 })
      .onClick(() => this.finishAdd(action))
  }

  build() {
    Column({ space: LUMEN_METRICS.spaceSm }) {
      Row() {
        Text(lumenText('图层', this.language))
          .fontSize(LUMEN_METRICS.fontLg)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.tokens().textPrimary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Blank()
        Text(lumenText(`${this.layers.length}`, this.language))
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.tokens().textTertiary)
        LumenIconButton({
          isDarkMode: this.isDarkMode,
          iconName: 'plus',
          accessibleLabel: '添加图层',
          action: () => { this.addMenuExpanded = !this.addMenuExpanded; }
        })
      }
      .width('100%')

      if (this.addMenuExpanded) {
        Flex({ wrap: FlexWrap.Wrap }) {
          this.addChoice('像素', this.onAddPixel)
          this.addChoice('图片', this.onAddImage)
          this.addChoice('文字', this.onAddText)
          this.addChoice('形状', this.onAddShape)
          this.addChoice('调整', this.onAddAdjustment)
          this.addChoice('图层组', this.onAddGroup)
        }
        .width('100%')
      }

      // 行内点按选择；纵向拖动排序；横向滑动进入/移出组或露出删除。
      ForEach(this.layers, (layer: EditorLayer) => {
        Stack({ alignContent: Alignment.End }) {
          Button({ type: ButtonType.Normal, stateEffect: true }) {
            Column({ space: 2 }) {
              LumenIcon({ name: 'trash', iconSize: 20, color: '#FFFFFF' })
              Text(lumenText('删除', this.language))
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(Color.White)
            }
          }
          .width(72)
          .height(56)
          .borderRadius(0)
          .backgroundColor(this.tokens().danger)
          .enabled(!this.layerLocked(layer.id) && this.layers.length > 1)
          .onClick(() => {
            this.onDelete(layer.id);
            this.swipedLayerId = '';
          })

          Row({ space: LUMEN_METRICS.spaceSm }) {
            if (layer.type === GROUP_LAYER_TYPE) {
              LumenIconButton({
                isDarkMode: this.isDarkMode,
                iconName: layer.groupCollapsed === true ? 'down' : 'up',
                accessibleLabel: layer.groupCollapsed === true ? '展开图层组' : '收起图层组',
                action: () => this.onToggleGroup(layer.id)
              })
            }
            Stack() {
              if (layer.type === GROUP_LAYER_TYPE) {
                LumenIcon({ name: 'layers', iconSize: 20, color: this.tokens().iconActive })
              } else if (layer.type === ADJUSTMENT_LAYER_TYPE) {
                LumenIcon({ name: 'slider', iconSize: 20, color: this.tokens().iconActive })
              } else if (layer.assetUri === '') {
                Column()
                  .width('100%')
                  .height('100%')
                  .backgroundColor(layer.color)
              } else {
                Image(this.layerPreviewUri(layer))
                  .width('100%')
                  .height('100%')
                  .objectFit(ImageFit.Cover)
                  .syncLoad(true)
              }
            }
            .width(38)
            .height(38)
            .borderRadius(LUMEN_METRICS.radiusSm)
            .backgroundColor(this.tokens().layerThumb)
            .border({ width: 1, color: this.tokens().divider })
            .opacity(layer.visible ? 1 : 0.4)

            Column({ space: 2 }) {
              Text(layer.name)
                .fontSize(LUMEN_METRICS.fontSm)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.tokens().textPrimary)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(lumenText(this.layerSummary(layer), this.language))
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.tokens().textTertiary)
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)

            LumenIconButton({
              isDarkMode: this.isDarkMode,
              iconName: layer.visible ? 'eye' : 'eyeOff',
              accessibleLabel: layer.visible ? '隐藏图层' : '显示图层',
              isEnabled: !this.layerLocked(layer.id),
              action: () => this.onToggleVisible(layer.id)
            })
            LumenIconButton({
              isDarkMode: this.isDarkMode,
              iconName: 'copy',
              accessibleLabel: '复制图层',
              isEnabled: !this.layerLocked(layer.id),
              action: () => this.onDuplicate(layer.id)
            })
            LumenIconButton({
              isDarkMode: this.isDarkMode,
              iconName: 'pen',
              accessibleLabel: layer.type === '文字' || layer.type === '形状' ? '编辑图层内容' : '重命名图层',
              action: () => this.onEdit(layer)
            })
            LumenIconButton({
              isDarkMode: this.isDarkMode,
              iconName: layer.locked ? 'lock' : 'unlock',
              accessibleLabel: layer.locked ? '解锁图层' : '锁定图层',
              action: () => this.onToggleLock(layer.id)
            })
          }
          .width('100%')
          .height(56)
          .padding({ left: LUMEN_METRICS.spaceSm + this.layerDepth(layer.id) * 18, right: LUMEN_METRICS.spaceSm })
          .border({ width: this.selected(layer.id) ? 1 : 0, color: this.tokens().selectionStroke })
          .backgroundColor(this.selected(layer.id) ? this.tokens().layerRowActive : this.tokens().sideBar)
          .translate({ x: this.swipedLayerId === layer.id ? -72 : 0, y: 0 })
          .onClick(() => {
            if (this.swipedLayerId === layer.id) {
              this.swipedLayerId = '';
              return;
            }
            this.swipedLayerId = '';
            this.onSelect(layer.id);
          })
          .gesture(
            PanGesture({ fingers: 1, direction: PanDirection.Horizontal })
              .onActionEnd((event: GestureEvent) => {
                this.swipedLayerId = this.onRowPan(layer, event.offsetX, event.offsetY) ? layer.id : '';
              })
              .onActionCancel(() => { this.swipedLayerId = ''; })
          )
        }
        .width('100%')
        .height(56)
        .borderRadius(LUMEN_METRICS.radiusSm)
        .backgroundColor(this.tokens().dangerBg)
        .clip(true)
      }, (layer: EditorLayer) => layer.id)

      if (this.selectedLayerIds.length === 1) {
        Column({ space: 8 }) {
          Row() {
            Text(lumenText('所选图层', this.language)).fontSize(LUMEN_METRICS.fontXs).fontWeight(FontWeight.Medium)
              .fontColor(this.tokens().textSecondary)
            Blank()
            Text(lumenText(`${Math.round(this.selectedOpacity)}%`, this.language)).fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.tokens().textPrimary)
          }.width('100%')
          Slider({ value: this.selectedOpacity, min: 0, max: 100, step: 1 })
            .width('100%').enabled(!this.selectedLocked)
            .selectedColor(this.tokens().accent).trackColor(this.tokens().control)
            .blockColor(this.tokens().textPrimary)
            .onChange((value: number, mode: SliderChangeMode) => {
              this.onSelectedOpacityChange(value);
              if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
                this.onSelectedOpacityCommit();
              }
            })
          Button(lumenText(`混合模式 · ${this.selectedBlendModeLabel}`, this.language))
            .width('100%').height(42).fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.tokens().textPrimary).backgroundColor(this.tokens().control)
            .borderRadius(10).enabled(!this.selectedLocked)
            .onClick(() => this.onCycleSelectedBlendMode())
        }
        .width('100%').padding(10).margin({ top: 4 }).borderRadius(12)
        .backgroundColor(this.tokens().panelMuted).alignItems(HorizontalAlign.Start)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .justifyContent(FlexAlign.Start)
    .padding({
      left: LUMEN_METRICS.spaceLg,
      right: LUMEN_METRICS.spaceLg,
      top: LUMEN_METRICS.spaceLg,
      bottom: LUMEN_METRICS.spaceLg
    })
  }
}
