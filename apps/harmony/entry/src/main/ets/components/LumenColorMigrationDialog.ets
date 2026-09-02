import { lumenText } from '../constants/LumenI18n';
import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { DocumentColorInputReference } from '../models/DocumentColorPipeline';

/** M4 项目级迁移确认。组件只收集来源语义和明确同意，不直接修改会话。 */
@Component
export struct LumenColorMigrationDialog {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop modalWidth: number = 660;
  @Prop modalHeight: number = 700;
  @Prop selectedReference: DocumentColorInputReference = 'DISPLAY_REFERRED';
  @Prop displayAvailable: boolean = true;
  @Prop displayBlocker: string = '';
  @Prop sceneAvailable: boolean = false;
  @Prop sceneBlocker: string = '';
  @Prop recipeLayerCount: number = 0;
  @Prop disclosures: string[] = [];
  @Prop message: string = '';
  @State private appearanceAccepted: boolean = false;
  onClose: () => void = (): void => {};
  onSelectReference: (reference: DocumentColorInputReference) => void =
    (_reference: DocumentColorInputReference): void => {};
  onConfirm: () => void = (): void => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  @Builder
  private referenceChoice(reference: DocumentColorInputReference, title: string,
    description: string, available: boolean, blocker: string) {
    Column({ space: 5 }) {
      Row({ space: 8 }) {
        Text(lumenText(title, this.language)).fontSize(LUMEN_METRICS.fontMd)
          .fontWeight(FontWeight.Medium)
          .fontColor(available ? this.tokens().textPrimary : this.tokens().textTertiary)
        Blank()
        if (this.selectedReference === reference) {
          Text(lumenText('已选择', this.language)).fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.tokens().accent)
        }
      }.width('100%')
      Text(lumenText(description, this.language)).width('100%').fontSize(LUMEN_METRICS.fontXs)
        .fontColor(this.tokens().textSecondary)
      if (!available && blocker !== '') {
        Text(lumenText(blocker, this.language)).width('100%').fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.tokens().warning)
      }
    }
    .width('100%').padding(12).borderRadius(LUMEN_METRICS.radiusSm)
    .backgroundColor(this.selectedReference === reference ? this.tokens().layerRowActive : this.tokens().control)
    .opacity(available ? 1 : 0.72)
    .onClick(() => { if (available) this.onSelectReference(reference); })
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor(this.tokens().shadow)
        .onClick(() => this.onClose())
      Column() {
        Row() {
          Column({ space: 3 }) {
            Text(lumenText('升级项目工作色彩', this.language)).fontSize(LUMEN_METRICS.fontXl)
              .fontWeight(FontWeight.Medium).fontColor(this.tokens().textPrimary)
            Text(lumenText('整份项目一次迁移，可通过一次撤销完整恢复', this.language))
              .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
          }.alignItems(HorizontalAlign.Start)
          Blank()
          Button(lumenText('关闭', this.language)).height(36).fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.tokens().textSecondary).backgroundColor(this.tokens().control)
            .borderRadius(LUMEN_METRICS.radiusSm).onClick(() => this.onClose())
        }
        .width('100%').padding({ left: 22, right: 22, top: 18, bottom: 16 })
        .border({ width: { bottom: 1 }, color: this.tokens().divider })

        Scroll() {
          Column({ space: 12 }) {
            Text(lumenText('选择输入语义', this.language)).width('100%')
              .fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
              .fontColor(this.tokens().textPrimary)
            this.referenceChoice('DISPLAY_REFERRED', '显示参考（JPEG / PNG / 普通照片）',
              '保留 1.0 为显示白点；有增益时使用配方驱动肩部保护高光。',
              this.displayAvailable, this.displayBlocker)
            this.referenceChoice('SCENE_REFERRED', '场景参考（已验证 RAW 线性图层）',
              '保留大于 1 的场景高光；只有全部像素层证据可信时可选。',
              this.sceneAvailable, this.sceneBlocker)

            Text(lumenText(`将升级 ${this.recipeLayerCount} 个图层配方`, this.language)).width('100%')
              .fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textSecondary)
            Column({ space: 8 }) {
              ForEach(this.disclosures, (item: string) => {
                Row({ space: 8 }) {
                  Text('•').fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().accent)
                  Text(lumenText(item, this.language)).layoutWeight(1).fontSize(LUMEN_METRICS.fontXs)
                    .fontColor(this.tokens().textSecondary)
                }.width('100%').alignItems(VerticalAlign.Top)
              }, (item: string) => item)
            }.width('100%').padding(12).borderRadius(LUMEN_METRICS.radiusSm)
              .backgroundColor(this.tokens().panelMuted)

            Row({ space: 10 }) {
              Toggle({ type: ToggleType.Switch, isOn: this.appearanceAccepted })
                .selectedColor(this.tokens().accent)
                .onChange((value: boolean) => { this.appearanceAccepted = value; })
              Text(lumenText('我已阅读并接受上述外观变化', this.language)).layoutWeight(1)
                .fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textPrimary)
            }.width('100%')
            if (this.message !== '') {
              Text(lumenText(this.message, this.language)).width('100%').fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.tokens().warning)
            }
          }.width('100%').padding(20).alignItems(HorizontalAlign.Start)
        }.layoutWeight(1).width('100%')

        Row({ space: 10 }) {
          Button(lumenText('取消', this.language)).layoutWeight(1).height(48)
            .fontColor(this.tokens().textSecondary).backgroundColor(this.tokens().control)
            .borderRadius(LUMEN_METRICS.radiusSm).onClick(() => this.onClose())
          Button(lumenText('迁移整份项目', this.language)).layoutWeight(1).height(48)
            .fontColor(this.tokens().accentText).backgroundColor(this.tokens().accent)
            .borderRadius(LUMEN_METRICS.radiusSm)
            .enabled(this.appearanceAccepted &&
              (this.selectedReference === 'DISPLAY_REFERRED' ? this.displayAvailable : this.sceneAvailable))
            .onClick(() => this.onConfirm())
        }.width('100%').padding({ left: 20, right: 20, top: 14, bottom: 18 })
          .border({ width: { top: 1 }, color: this.tokens().divider })
      }
      .width(this.modalWidth).height(this.modalHeight).borderRadius(LUMEN_METRICS.radiusLg)
      .backgroundColor(this.tokens().panel).clip(true)
    }.width('100%').height('100%')
  }
}
