import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { LumenGhostButton, LumenPrimaryButton } from './LumenControls';

/**
 * 图层检查器的身份区：标题、重命名以及文字/形状入口。
 *
 * 这里不读取 EditorSession，只消费页面投影后的字符串和布尔值。新人可以修改检查器
 * 的排列与文案，而不会意外改动历史栈、图层模型或渲染管线。
 */
@Component
export struct LumenLayerIdentityPanel {
  @Prop isDarkMode: boolean = true;
  @Prop selected: boolean = false;
  @Prop group: boolean = false;
  @Prop title: string = '';
  @Prop layerName: string = '';
  @Prop editingName: boolean = false;
  @Prop nameDraft: string = '';
  @Prop textLayer: boolean = false;
  @Prop shapeLayer: boolean = false;
  onOpenPresets: () => void = (): void => {};
  onOpenSync: () => void = (): void => {};
  onResetSection: () => void = (): void => {};
  onNameDraftChange: (value: string) => void = (_value: string): void => {};
  onStartRename: () => void = (): void => {};
  onApplyRename: () => void = (): void => {};
  onCancelRename: () => void = (): void => {};
  onEditText: () => void = (): void => {};
  onEditShape: () => void = (): void => {};

  private tokens(): LumenThemeTokens { return resolveLumenTheme(this.isDarkMode); }

  @Builder
  private infoRow(label: string, value: string) {
    Row({ space: 8 }) {
      Text(label).fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
      Blank()
      Text(value).fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textPrimary)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
  }

  @Builder
  private compactAction(label: string, action: () => void) {
    Button(label).height(32).fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textSecondary)
      .borderRadius(10).backgroundColor(this.tokens().control).onClick(() => action())
  }

  build() {
    Column({ space: LUMEN_METRICS.spaceMd }) {
      Row({ space: 8 }) {
        Text(this.title).fontSize(LUMEN_METRICS.fontLg).fontWeight(FontWeight.Medium)
          .fontColor(this.tokens().textPrimary).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Blank()
        if (this.selected && !this.group) {
          this.compactAction('预设', () => this.onOpenPresets())
          this.compactAction('同步', () => this.onOpenSync())
          this.compactAction('重置本组', () => this.onResetSection())
        }
      }
      .width('100%')

      if (!this.selected) {
        Text('在画布或图层列表中选择一个图层。').fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.tokens().textTertiary).padding({ top: 16, bottom: 16 })
      } else {
        this.infoRow('图层', this.layerName)
        if (this.editingName) {
          TextInput({ placeholder: '输入图层名称', text: this.nameDraft })
            .fontSize(LUMEN_METRICS.fontSm).backgroundColor(this.tokens().panelStrong)
            .borderRadius(LUMEN_METRICS.radiusSm).onChange((value: string) => this.onNameDraftChange(value))
          Row({ space: LUMEN_METRICS.spaceSm }) {
            LumenPrimaryButton({
              isDarkMode: this.isDarkMode, label: '确定', isEnabled: true,
              action: (): void => this.onApplyRename()
            })
            LumenGhostButton({
              isDarkMode: this.isDarkMode, label: '取消', action: (): void => this.onCancelRename()
            })
          }
        } else {
          LumenGhostButton({
            isDarkMode: this.isDarkMode, label: '重命名', action: (): void => this.onStartRename()
          })
        }

        if (this.textLayer) {
          LumenGhostButton({
            isDarkMode: this.isDarkMode, label: '编辑文字内容', action: (): void => this.onEditText()
          })
        } else if (this.shapeLayer) {
          LumenGhostButton({
            isDarkMode: this.isDarkMode, label: '编辑形状内容', action: (): void => this.onEditShape()
          })
        }

      }
    }
    .width('100%').alignItems(HorizontalAlign.Start)
  }
}

/** 蒙版摘要单独成段，确保它在工作流接管区之后出现，保持既有检查器顺序。 */
@Component
export struct LumenMaskSummaryPanel {
  @Prop isDarkMode: boolean = true;
  @Prop kindLabel: string = '';
  @Prop maskEnabled: boolean = false;
  onEdit: () => void = (): void => {};

  private tokens(): LumenThemeTokens { return resolveLumenTheme(this.isDarkMode); }

  build() {
    Row({ space: 8 }) {
      Text(`蒙版 · ${this.kindLabel} · ${this.maskEnabled ? '启用' : '停用'}`)
        .layoutWeight(1).fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textSecondary)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      Button('编辑').height(30).fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textPrimary)
        .borderRadius(9).backgroundColor(this.tokens().control).onClick(() => this.onEdit())
    }
    .width('100%').padding({ left: 10, right: 8, top: 7, bottom: 7 }).borderRadius(10)
    .backgroundColor(this.tokens().layerRowActive)
  }
}

/** 工作流结果的手动接管入口；所有按钮都只回传意图，不直接调用工作流服务。 */
@Component
export struct LumenWorkflowTakeoverPanel {
  @Prop isDarkMode: boolean = true;
  @Prop title: string = '手动接管';
  @Prop guidance: string = '';
  @Prop diagnosticsVisible: boolean = false;
  @Prop maskActionLabel: string = '编辑蒙版';
  @Prop supportsSourceFrameBrush: boolean = false;
  onEnter: () => void = (): void => {};
  onToggleDiagnostics: () => void = (): void => {};
  onEditMask: () => void = (): void => {};
  onPixelHeal: () => void = (): void => {};
  onPixelClone: () => void = (): void => {};
  onReopenRecipe: () => void = (): void => {};
  onOpenSourceFrameBrush: () => void = (): void => {};

  private tokens(): LumenThemeTokens { return resolveLumenTheme(this.isDarkMode); }

  @Builder
  private action(label: string, weight: number, callback: () => void) {
    Button(label).layoutWeight(weight).height(32).fontSize(LUMEN_METRICS.fontXs)
      .fontColor(this.tokens().textPrimary).backgroundColor(this.tokens().control)
      .borderRadius(9).onClick(() => callback())
  }

  build() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Text(this.title).layoutWeight(1).fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
          .fontColor(this.tokens().textPrimary).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Button('进入').height(30).fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().accentText)
          .backgroundColor(this.tokens().controlActive).borderRadius(9).onClick(() => this.onEnter())
      }.width('100%')
      Text(this.guidance).width('100%').fontSize(LUMEN_METRICS.fontXs)
        .fontColor(this.tokens().textSecondary).maxLines(3)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Row({ space: 6 }) {
        this.action(this.diagnosticsVisible ? '隐藏诊断' : '显示诊断', 1, () => this.onToggleDiagnostics())
        this.action(this.maskActionLabel, 1, () => this.onEditMask())
        this.action('像素修补', 1, () => this.onPixelHeal())
      }.width('100%')
      Row({ space: 6 }) {
        this.action('取样克隆', 1, () => this.onPixelClone())
        this.action('调整素材与参考帧', 2, () => this.onReopenRecipe())
      }.width('100%')
      if (this.supportsSourceFrameBrush) {
        Button('从指定来源帧刷入像素').width('100%').height(36).fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.tokens().accentText).backgroundColor(this.tokens().accent).borderRadius(9)
          .onClick(() => this.onOpenSourceFrameBrush())
      }
    }
    .width('100%').padding(10).borderRadius(12).backgroundColor(this.tokens().layerRowActive)
  }
}

/** 组图层专用属性；透明度的实时更新与历史提交由页面分别注入。 */
@Component
export struct LumenGroupPropertiesPanel {
  @Prop isDarkMode: boolean = true;
  @Prop childCount: number = 0;
  @Prop layerOpacity: number = 100;
  @Prop locked: boolean = false;
  @Prop blendModeLabel: string = '';
  @Prop collapsed: boolean = false;
  onOpacityChange: (value: number) => void = (_value: number): void => {};
  onOpacityCommit: () => void = (): void => {};
  onCycleBlendMode: () => void = (): void => {};
  onToggleCollapsed: () => void = (): void => {};

  private tokens(): LumenThemeTokens { return resolveLumenTheme(this.isDarkMode); }

  @Builder
  private fullAction(label: string, callback: () => void) {
    Button(label).width('100%').height(42).fontSize(LUMEN_METRICS.fontSm)
      .fontColor(this.tokens().textPrimary).backgroundColor(this.tokens().control)
      .borderRadius(10).onClick(() => callback())
  }

  build() {
    Column({ space: LUMEN_METRICS.spaceMd }) {
      Text('组内图层会先在透明缓冲区合成，再统一应用显隐、透明度、混合模式与蒙版。')
        .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textSecondary).width('100%')
      Row() {
        Text('直接子项').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
        Blank()
        Text(`${this.childCount} 个`).fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textPrimary)
      }.width('100%')
      Column({ space: 6 }) {
        Row() {
          Text('透明度').fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textSecondary)
          Blank()
          Text(`${Math.round(this.layerOpacity)}%`).fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.tokens().textPrimary).padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(4).backgroundColor(this.tokens().control)
        }.width('100%')
        Slider({ value: this.layerOpacity, min: 0, max: 100, step: 1 }).enabled(!this.locked)
          .selectedColor(this.tokens().accent).trackColor(this.tokens().control)
          .blockColor(this.tokens().textPrimary)
          .onChange((value: number, mode: SliderChangeMode) => {
            this.onOpacityChange(value);
            if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) this.onOpacityCommit();
          })
      }.width('100%')
      this.fullAction(`混合模式 · ${this.blendModeLabel}`, () => this.onCycleBlendMode())
      this.fullAction(this.collapsed ? '展开组内容' : '收起组内容', () => this.onToggleCollapsed())
    }
    .width('100%').alignItems(HorizontalAlign.Start)
  }
}
