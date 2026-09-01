import { lumenText } from '../constants/LumenI18n';
import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { LumenEditorDockActionId, LumenEditorDockGroup } from './LumenEditorBottomDock';
import { LumenIcon } from './LumenIcon';

/**
 * V1 基础编辑器检查器外壳。底部模式与右侧内容保持一一对应，不再恢复旧版
 * “底部一套分组、右侧另一套页签”的双导航。
 */
@Component
export struct LumenEditorModeInspector {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop mode: LumenEditorDockGroup = 'adjust';
  @Prop panelWidth: number = 340;
  @Prop panelHeight: number = 680;
  @Prop positionX: number = 0;
  @Prop positionY: number = 72;
  @BuilderParam adjustmentContent: () => void;
  @BuilderParam localContent: () => void;
  @BuilderParam layersContent: () => void;
  onDismiss: () => void = (): void => {};

  private tokens(): LumenThemeTokens { return resolveLumenTheme(this.isDarkMode); }

  private title(): string {
    if (this.mode === 'local') return '局部';
    if (this.mode === 'layers') return '图层';
    if (this.mode === 'crop') return '裁切';
    return '调整';
  }

  build() {
    Column() {
      Row() {
        Text(lumenText(this.title(), this.language)).fontSize(LUMEN_METRICS.fontLg).fontWeight(FontWeight.Medium)
          .fontColor(this.tokens().textPrimary)
        Blank()
        Button(lumenText('收起', this.language)).height(48).padding({ left: 12, right: 12 }).fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.tokens().textSecondary).backgroundColor(this.tokens().control)
          .borderRadius(10).onClick(() => this.onDismiss())
      }
      .width('100%').height(58).padding({ left: 16, right: 10 })
      .border({ width: { bottom: 1 }, color: this.tokens().divider })

      Scroll() {
        Column() {
          if (this.mode === 'local') {
            this.localContent()
          } else if (this.mode === 'layers') {
            this.layersContent()
          } else {
            this.adjustmentContent()
          }
        }
        .width('100%').constraintSize({ minHeight: '100%' })
        .padding({ left: 14, right: 14, top: 12, bottom: 18 })
        .alignItems(HorizontalAlign.Start).justifyContent(FlexAlign.Start)
      }
      .width('100%').layoutWeight(1).align(Alignment.TopStart).scrollBar(BarState.Off)
    }
    .width(this.panelWidth).height(this.panelHeight).borderRadius(14)
    .backgroundColor(this.tokens().panelElevated)
    .border({ width: 1, color: this.tokens().border })
    .shadow({ radius: 10, color: this.tokens().shadow, offsetX: 0, offsetY: 4 })
    .clip(true).position({ x: this.positionX, y: this.positionY })
    .gesture(PanGesture({ fingers: 1, direction: PanDirection.Horizontal })
      .onActionEnd((event: GestureEvent) => { if (event.offsetX > 54) this.onDismiss(); }))
  }
}

/** 调整模式顶部只放跨分组动作，具体参数仍由统一调整面板承担。 */
@Component
export struct LumenEditorAdjustmentToolsPanel {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop hasRawSource: boolean = false;
  @Prop canSyncParameters: boolean = false;
  onOpenPresets: () => void = (): void => {};
  onOpenLut: () => void = (): void => {};
  onOpenSync: () => void = (): void => {};
  onOpenRaw: () => void = (): void => {};

  private tokens(): LumenThemeTokens { return resolveLumenTheme(this.isDarkMode); }

  @Builder
  private action(label: string, callback: () => void, emphasized: boolean = false) {
    Button(lumenText(label, this.language)).height(40).padding({ left: 12, right: 12 }).fontSize(LUMEN_METRICS.fontXs)
      .fontColor(emphasized ? this.tokens().accentText : this.tokens().textPrimary)
      .backgroundColor(emphasized ? this.tokens().accent : this.tokens().control)
      .borderRadius(11).margin({ right: 6, bottom: 6 }).onClick(() => callback())
  }

  build() {
    Column({ space: 5 }) {
      Text(lumenText('风格与复用', this.language)).width('100%').fontSize(LUMEN_METRICS.fontXs)
        .fontColor(this.tokens().textTertiary)
      Flex({ wrap: FlexWrap.Wrap }) {
        this.action('滤镜与预设', this.onOpenPresets, true)
        this.action('3D LUT', this.onOpenLut)
        if (this.canSyncParameters) {
          this.action('同步参数', this.onOpenSync)
        }
        if (this.hasRawSource) {
          this.action('RAW 显影', this.onOpenRaw)
        }
      }.width('100%')
    }
    .width('100%').padding(10).margin({ bottom: 10 }).borderRadius(12)
    .backgroundColor(this.tokens().panelMuted).alignItems(HorizontalAlign.Start)
  }
}

/**
 * 局部模式集中呈现蒙版、范围选择和修复，所有动作仍回到已有控制器；组件不持有
 * 像素数据，也不会把一次笔触直接写入项目。
 */
@Component
export struct LumenEditorLocalPanel {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop selected: boolean = false;
  @Prop supportsPixelRangeMask: boolean = false;
  @Prop hasMask: boolean = false;
  @Prop maskEnabled: boolean = false;
  @Prop maskKindLabel: string = '';
  onAction: (id: LumenEditorDockActionId) => void = (_id: LumenEditorDockActionId): void => {};

  private tokens(): LumenThemeTokens { return resolveLumenTheme(this.isDarkMode); }

  @Builder
  private tool(icon: string, label: string, id: LumenEditorDockActionId, active: boolean = false) {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Row({ space: 8 }) {
        LumenIcon({ name: icon, iconSize: 18,
          color: active ? this.tokens().accentText : this.tokens().icon })
        Text(lumenText(label, this.language)).fontSize(LUMEN_METRICS.fontXs)
          .fontColor(active ? this.tokens().accentText : this.tokens().textPrimary)
      }
    }
    .layoutWeight(1).height(48).padding({ left: 10, right: 10 }).borderRadius(11)
    .backgroundColor(active ? this.tokens().accent : this.tokens().control)
    .enabled(this.selected).onClick(() => this.onAction(id))
  }

  build() {
    Column({ space: 12 }) {
      if (!this.selected) {
        Text(lumenText('请先选择要局部处理的照片或调整图层。', this.language)).width('100%')
          .fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textSecondary)
          .padding({ top: 18, bottom: 18 })
      } else {
        Text(lumenText('创建蒙版', this.language)).width('100%').fontSize(LUMEN_METRICS.fontSm)
          .fontWeight(FontWeight.Medium).fontColor(this.tokens().textPrimary)
        Row({ space: 8 }) {
          this.tool('pen', '画笔', 'mask-brush')
          this.tool('mask', '线性', 'linear-mask')
          this.tool('spot', '径向', 'radial-mask')
        }.width('100%')
        Row({ space: 8 }) {
          this.tool('slider', '亮度范围', 'luminance-mask')
          this.tool('lasso', '选区画笔', 'selection-brush')
        }.width('100%')
        if (this.supportsPixelRangeMask) {
          Row({ space: 8 }) {
            this.tool('magic', '天空', 'sky-mask')
            this.tool('layers', '地面', 'ground-mask')
            this.tool('spot', '星点', 'star-mask')
          }.width('100%')
        }

        if (this.hasMask) {
          Column({ space: 8 }) {
            Text(lumenText(`当前蒙版 · ${this.maskKindLabel}`, this.language)).width('100%').fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.tokens().textSecondary)
            Row({ space: 8 }) {
              this.tool('eye', this.maskEnabled ? '停用' : '启用', 'toggle-mask', this.maskEnabled)
              this.tool('reset', '反相', 'invert-mask')
              this.tool('trash', '移除', 'remove-mask')
            }.width('100%')
          }.width('100%').padding(10).borderRadius(12).backgroundColor(this.tokens().panelMuted)
        }

        Divider().color(this.tokens().divider)
        Text(lumenText('瑕疵处理', this.language)).width('100%').fontSize(LUMEN_METRICS.fontSm)
          .fontWeight(FontWeight.Medium).fontColor(this.tokens().textPrimary)
        Row({ space: 8 }) {
          this.tool('heal', '修复', 'heal')
          this.tool('stamp', '仿制', 'clone')
        }.width('100%')
        Text(lumenText('先选择来源与笔刷范围，再以非破坏方式写入当前图层；所有操作均可从历史记录回退。', this.language))
          .width('100%').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
