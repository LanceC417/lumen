import { lumenText } from '../constants/LumenI18n';
import { LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import {
  FormatCompatibilityCamera, FormatCompatibilityItem, FormatCompatibilitySection, FormatCompatibilityStatus
} from '../models/FormatCompatibility';
import { LumenIcon } from './LumenIcon';

/** 只展示按入口区分的能力事实；不以文件后缀代替相机或设备的支持承诺。 */
@Component
export struct LumenFormatCompatibilityPage {
  @Prop isDarkMode: boolean = true;
  @Prop language: string = 'zh-Hans';
  @Prop sections: FormatCompatibilitySection[] = [];
  @Prop cameras: FormatCompatibilityCamera[] = [];
  onClose: () => void = () => {};

  private tokens(): LumenThemeTokens { return resolveLumenTheme(this.isDarkMode); }
  private text(value: string): string { return lumenText(value, this.language); }

  private statusLabel(status: FormatCompatibilityStatus): string {
    if (status === 'available') return this.text('支持');
    if (status === 'conditional') return this.text('有条件支持');
    if (status === 'unverified') return this.text('尚未支持');
    return this.text('不支持');
  }

  private statusColor(status: FormatCompatibilityStatus): string {
    if (status === 'available') return this.tokens().success;
    if (status === 'conditional') return this.tokens().warning;
    return this.tokens().textSecondary;
  }

  build() {
    Column() {
      Row({ space: 14 }) {
        Button({ type: ButtonType.Normal }) {
          LumenIcon({ name: 'back', iconSize: 22, color: this.tokens().icon })
        }.width(48).height(48).borderRadius(12).backgroundColor(Color.Transparent)
          .accessibilityText(this.text('返回设置')).onClick(this.onClose)
        Text(this.text('格式与相机兼容性')).fontSize(22).fontWeight(FontWeight.Medium)
          .fontColor(this.tokens().textPrimary).layoutWeight(1)
      }.width('100%').height(72).padding({ left: 16, right: 24 }).backgroundColor(this.tokens().topBar)
      Scroll() {
        Column({ space: 20 }) {
          Text(this.text('格式支持随入口不同。请选择与你的操作对应的说明。'))
            .width('100%').fontSize(14).fontColor(this.tokens().textSecondary)
          ForEach(this.sections, (section: FormatCompatibilitySection) => {
            Column({ space: 12 }) {
              Text(this.text(section.title)).fontSize(18).fontWeight(FontWeight.Medium)
                .fontColor(this.tokens().textPrimary).width('100%')
              Text(this.text(section.note)).fontSize(14).fontColor(this.tokens().textSecondary).width('100%')
              Column() {
                ForEach(section.items, (item: FormatCompatibilityItem, index: number) => {
                  Column({ space: 8 }) {
                    Row({ space: 12 }) {
                      Text(this.text(item.label)).fontSize(16).fontWeight(FontWeight.Medium)
                        .fontColor(this.tokens().textPrimary).layoutWeight(1)
                      Text(this.statusLabel(item.status)).fontSize(13).fontColor(this.statusColor(item.status))
                    }.width('100%')
                    Text(this.text(item.detail)).fontSize(14).fontColor(this.tokens().textSecondary).width('100%')
                  }.padding(16).width('100%')
                  if (index < section.items.length - 1) Divider().color(this.tokens().divider)
                }, (item: FormatCompatibilityItem): string => item.id)
              }.width('100%').borderRadius(14).backgroundColor(this.tokens().panelStrong)
              if (section.id === 'raw' && this.cameras.length > 0) {
                ForEach(this.cameras, (camera: FormatCompatibilityCamera) => {
                  Text(`${camera.make} ${camera.model}`).fontSize(15).fontColor(this.tokens().textPrimary).width('100%')
                }, (camera: FormatCompatibilityCamera): string => `${camera.make}/${camera.model}`)
              }
            }.width('100%').alignItems(HorizontalAlign.Start)
          }, (section: FormatCompatibilitySection): string => section.id)
        }.width('92%').constraintSize({ maxWidth: 840 }).padding({ top: 24, bottom: 36 })
      }.layoutWeight(1).width('100%').scrollBar(BarState.Auto)
    }.width('100%').height('100%').backgroundColor(this.tokens().background)
  }
}
