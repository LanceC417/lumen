import { lumenText } from '../constants/LumenI18n';
import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { AdjustmentPreset } from '../models/AdjustmentPreset';
import { CubeLutDescriptor } from '../models/CubeLut';
import { LayerParameterSyncSelection } from '../models/LayerParameterSyncContracts';
import { LumenIcon } from './LumenIcon';
import { LumenGhostButton, LumenPrimaryButton } from './LumenControls';

export type LumenParameterSyncCategoryId =
  'exposure' | 'whiteBalance' | 'tone' | 'color' | 'toneCurve' | 'hsl' |
  'landscapeDetail' | 'lut' | 'lens' | 'perspective' | 'crop' | 'localAdjustments';

/** 精调预设库的纯交互视图；文件导入、导出和仓库写入仍由页面控制器完成。 */
@Component
export struct LumenAdjustmentPresetDialog {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop modalWidth: number = 560;
  @Prop modalHeight: number = 660;
  @Prop nameDraft: string = '';
  @Prop presets: AdjustmentPreset[] = [];
  @Prop busy: boolean = false;
  @Prop message: string = '';
  onClose: () => void = (): void => {};
  onNameDraftChange: (value: string) => void = (_value: string): void => {};
  onSave: () => void = (): void => {};
  onImport: () => void = (): void => {};
  onApply: (presetId: string) => void = (_presetId: string): void => {};
  onExport: (presetId: string) => void = (_presetId: string): void => {};
  onDelete: (presetId: string) => void = (_presetId: string): void => {};

  private tokens(): LumenThemeTokens { return resolveLumenTheme(this.isDarkMode); }

  @Builder
  private rowAction(label: string, danger: boolean, emphasized: boolean, action: () => void) {
    Button(lumenText(label, this.language)).height(32).fontSize(LUMEN_METRICS.fontXs)
      .fontColor(danger ? this.tokens().danger
        : (emphasized ? this.tokens().accentText : this.tokens().textSecondary))
      .borderRadius(9).backgroundColor(danger ? this.tokens().dangerBg
        : (emphasized ? this.tokens().accent : this.tokens().control)).onClick(() => action())
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor(this.tokens().shadow)
      Column() {
        Row() {
          Column({ space: 3 }) {
            Text(lumenText('滤镜与预设', this.language)).fontSize(LUMEN_METRICS.fontXl).fontWeight(FontWeight.Medium)
              .fontColor(this.tokens().textPrimary)
            Text(lumenText('内置滤镜与个人预设共用非破坏参数，不包含裁剪、位置或蒙版。', this.language))
              .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
          }.alignItems(HorizontalAlign.Start)
          Blank()
          LumenGhostButton({ isDarkMode: this.isDarkMode, label: '关闭', action: (): void => this.onClose() })
        }
        .width('100%').padding({ left: 20, right: 20, top: 18, bottom: 16 })
        .border({ width: { bottom: 1 }, color: this.tokens().divider })

        Column({ space: 10 }) {
          TextInput({ placeholder: lumenText('输入新预设名称', this.language), text: this.nameDraft }).width('100%').height(40)
            .fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textPrimary)
            .backgroundColor(this.tokens().control).borderRadius(LUMEN_METRICS.radiusSm)
            .onChange((value: string) => this.onNameDraftChange(value))
          Row({ space: 8 }) {
            LumenPrimaryButton({
              isDarkMode: this.isDarkMode, label: '保存当前参数',
              isEnabled: !this.busy && this.nameDraft.trim() !== '', action: (): void => this.onSave()
            })
            LumenGhostButton({ isDarkMode: this.isDarkMode, label: '导入预设', action: (): void => this.onImport() })
          }.width('100%')
        }
        .width('100%').padding(20).border({ width: { bottom: 1 }, color: this.tokens().divider })

        Scroll() {
          Column({ space: 8 }) {
            if (this.presets.length === 0) {
              Text(lumenText('还没有预设。调整照片后，在上方保存当前参数。', this.language)).width('100%')
                .fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textTertiary)
                .padding({ top: 24, bottom: 24 }).textAlign(TextAlign.Center)
            }
            ForEach(this.presets, (preset: AdjustmentPreset) => {
              Row({ space: 8 }) {
                Column({ space: 2 }) {
                  Text(preset.builtIn === true ? lumenText(preset.name, this.language) : preset.name)
                    .fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
                    .fontColor(this.tokens().textPrimary).maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(lumenText(preset.builtIn === true ? 'Lumen 内置滤镜' :
                    new Date(preset.updatedAt).toLocaleDateString(), this.language)).fontSize(LUMEN_METRICS.fontXs)
                    .fontColor(this.tokens().textTertiary)
                }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                this.rowAction('应用', false, true, () => this.onApply(preset.id))
                this.rowAction('导出', false, false, () => this.onExport(preset.id))
                if (preset.builtIn !== true) {
                  this.rowAction('删除', true, false, () => this.onDelete(preset.id))
                }
              }
              .width('100%').height(50).padding({ left: 12, right: 12 })
              .borderRadius(LUMEN_METRICS.radiusSm).backgroundColor(this.tokens().panelStrong)
            }, (preset: AdjustmentPreset) => `${preset.id}-${preset.updatedAt}`)
          }.width('100%').alignItems(HorizontalAlign.Start).padding(20)
        }.width('100%').layoutWeight(1).scrollBar(BarState.Off)
        if (this.message !== '') {
          Text(lumenText(this.message, this.language)).width('100%').fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.tokens().textSecondary).padding({ left: 20, right: 20, top: 10, bottom: 14 })
        }
      }
      .width(this.modalWidth).height(this.modalHeight).borderRadius(14)
      .backgroundColor(this.tokens().panelElevated)
      .border({ width: 1, color: this.tokens().borderStrong }).clip(true)
    }.width('100%').height('100%')
  }
}

/** 3D LUT 本地库；只展示描述符并回传导入或应用意图。 */
@Component
export struct LumenLutLibraryDialog {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop modalWidth: number = 580;
  @Prop luts: CubeLutDescriptor[] = [];
  @Prop selectedLutId: string = '';
  @Prop busy: boolean = false;
  @Prop message: string = '';
  onClose: () => void = (): void => {};
  onImport: () => void = (): void => {};
  onApply: (lut: CubeLutDescriptor) => void = (_lut: CubeLutDescriptor): void => {};

  private tokens(): LumenThemeTokens { return resolveLumenTheme(this.isDarkMode); }
  private closeIfIdle(): void { if (!this.busy) this.onClose(); }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor(this.tokens().shadow)
        .onClick(() => this.closeIfIdle())
      Column() {
        Row() {
          Column({ space: 3 }) {
            Text(lumenText('3D LUT', this.language)).fontSize(LUMEN_METRICS.fontXl).fontWeight(FontWeight.Medium)
              .fontColor(this.tokens().textPrimary)
            Text(lumenText('导入标准 .cube 文件；预览与全分辨率导出使用同一套三线性渲染。', this.language))
              .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
          }.alignItems(HorizontalAlign.Start)
          Blank()
          LumenGhostButton({ isDarkMode: this.isDarkMode, label: '关闭', action: (): void => this.closeIfIdle() })
        }
        .width('100%').padding({ left: 20, right: 20, top: 16, bottom: 14 })
        .border({ width: { bottom: 1 }, color: this.tokens().divider })
        Column({ space: 12 }) {
          LumenPrimaryButton({
            isDarkMode: this.isDarkMode, label: this.busy ? '正在校验 LUT' : '导入 .cube',
            isEnabled: !this.busy, action: (): void => this.onImport()
          })
          if (this.luts.length === 0) {
            Column({ space: 8 }) {
              LumenIcon({ name: 'magic', iconSize: 28, color: this.tokens().icon })
              Text(lumenText('本地还没有 LUT', this.language)).fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textSecondary)
              Text(lumenText('导入后会保存在本机，并可用于任意项目。', this.language))
                .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
            }.justifyContent(FlexAlign.Center).width('100%').height(180)
          } else {
            Scroll() {
              Column({ space: 8 }) {
                ForEach(this.luts, (lut: CubeLutDescriptor) => {
                  Row({ space: 12 }) {
                    Stack() {
                      Column().width(38).height(38).linearGradient({
                        angle: 135, colors: [['#2C8CFF', 0], ['#A855F7', 0.5], ['#FFB15A', 1]]
                      })
                      LumenIcon({ name: 'magic', iconSize: 18, color: '#FFFFFF' })
                    }.width(38).height(38).borderRadius(10).clip(true)
                    Column({ space: 2 }) {
                      Text(lut.name).fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
                        .fontColor(this.tokens().textPrimary).maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text(`${lut.size}³ · ${lut.inputColorSpace} · ${lut.sourceFileName}`)
                        .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary).maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                    if (this.selectedLutId === lut.id) {
                      Text(lumenText('当前', this.language)).fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().accentText)
                        .padding({ left: 8, right: 8, top: 4, bottom: 4 }).borderRadius(8)
                        .backgroundColor(this.tokens().accent)
                    } else {
                      Button(lumenText('应用', this.language)).height(32).fontSize(LUMEN_METRICS.fontXs)
                        .fontColor(this.tokens().textPrimary).borderRadius(10)
                        .backgroundColor(this.tokens().control).onClick(() => this.onApply(lut))
                    }
                  }
                  .width('100%').height(58).padding({ left: 10, right: 10 }).borderRadius(12)
                  .backgroundColor(this.tokens().panelStrong)
                }, (lut: CubeLutDescriptor) => `${lut.id}-${this.selectedLutId}`)
              }.width('100%')
            }.width('100%').height(300).scrollable(ScrollDirection.Vertical).scrollBar(BarState.Auto)
          }
          if (this.message !== '') {
            Text(lumenText(this.message, this.language)).width('100%').fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.message.includes('失败') || this.message.includes('无效')
                ? this.tokens().danger : this.tokens().textSecondary).maxLines(3)
          }
        }.width('100%').padding(20).alignItems(HorizontalAlign.Start)
      }
      .width(this.modalWidth).borderRadius(14).backgroundColor(this.tokens().panelElevated)
      .border({ width: 1, color: this.tokens().borderStrong }).clip(true)
    }.width('100%').height('100%')
  }
}

/** 同组参数同步选择器；类别含义集中在此处，页面只应用最终选择。 */
@Component
export struct LumenParameterSyncDialog {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop modalWidth: number = 600;
  @Prop sourceLayerName: string = '';
  @Prop selection: LayerParameterSyncSelection = {
    exposure: true, whiteBalance: true, tone: true, color: true, toneCurve: true, hsl: true,
    landscapeDetail: true, lut: true, lens: false, perspective: false, crop: false, localAdjustments: false
  };
  @Prop message: string = '';
  onClose: () => void = (): void => {};
  onToggleCategory: (id: LumenParameterSyncCategoryId) => void =
    (_id: LumenParameterSyncCategoryId): void => {};
  onApply: () => void = (): void => {};

  private tokens(): LumenThemeTokens { return resolveLumenTheme(this.isDarkMode); }

  @Builder
  private category(label: string, id: LumenParameterSyncCategoryId, selected: boolean) {
    Button(lumenText(label, this.language)).height(34).padding({ left: 12, right: 12 }).fontSize(LUMEN_METRICS.fontXs)
      .fontColor(selected ? this.tokens().accentText : this.tokens().textSecondary).borderRadius(10)
      .backgroundColor(selected ? this.tokens().accent : this.tokens().control)
      .margin({ right: 7, bottom: 7 }).onClick(() => this.onToggleCategory(id))
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor(this.tokens().shadow)
        .onClick(() => this.onClose())
      Column() {
        Row() {
          Column({ space: 3 }) {
            Text(lumenText('同步同组参数', this.language)).fontSize(LUMEN_METRICS.fontXl).fontWeight(FontWeight.Medium)
              .fontColor(this.tokens().textPrimary)
            Text(`${lumenText('参数来源', this.language)}: ${this.sourceLayerName}\n${
              lumenText('同步到同一组内的可编辑照片。', this.language)}`)
              .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary).maxLines(2)
          }.alignItems(HorizontalAlign.Start)
          Blank()
          LumenGhostButton({ isDarkMode: this.isDarkMode, label: '关闭', action: (): void => this.onClose() })
        }
        .width('100%').padding({ left: 20, right: 20, top: 16, bottom: 14 })
        .border({ width: { bottom: 1 }, color: this.tokens().divider })
        Column({ space: 12 }) {
          Text(lumenText('同步范围', this.language)).width('100%').fontSize(LUMEN_METRICS.fontSm)
            .fontWeight(FontWeight.Medium).fontColor(this.tokens().textPrimary)
          Flex({ wrap: FlexWrap.Wrap }) {
            this.category('曝光', 'exposure', this.selection.exposure)
            this.category('白平衡', 'whiteBalance', this.selection.whiteBalance)
            this.category('明暗', 'tone', this.selection.tone)
            this.category('色彩', 'color', this.selection.color)
            this.category('曲线', 'toneCurve', this.selection.toneCurve)
            this.category('HSL', 'hsl', this.selection.hsl)
            this.category('风光细节', 'landscapeDetail', this.selection.landscapeDetail)
            this.category('3D LUT', 'lut', this.selection.lut)
            this.category('镜头校正', 'lens', this.selection.lens)
            this.category('透视', 'perspective', this.selection.perspective)
            this.category('裁剪', 'crop', this.selection.crop)
            this.category('蒙版', 'localAdjustments', this.selection.localAdjustments)
          }.width('100%')
          if (this.selection.crop || this.selection.localAdjustments) {
            Text(lumenText('裁剪和蒙版通常需要逐张确认；当前已主动勾选，应用后仍可单独调整。', this.language))
              .width('100%').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().warning)
              .padding(10).borderRadius(10).backgroundColor(this.tokens().warningBg)
          }
          LumenPrimaryButton({
            isDarkMode: this.isDarkMode, label: '同步到同组照片', isEnabled: true,
            action: (): void => this.onApply()
          })
          if (this.message !== '') {
            Text(lumenText(this.message, this.language)).width('100%').fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.message.includes('失败') || this.message.includes('没有找到')
                ? this.tokens().danger : this.tokens().textSecondary).maxLines(3)
          }
        }.width('100%').padding(20).alignItems(HorizontalAlign.Start)
      }
      .width(this.modalWidth).borderRadius(14).backgroundColor(this.tokens().panelElevated)
      .border({ width: 1, color: this.tokens().borderStrong }).clip(true)
    }.width('100%').height('100%')
  }
}
