import { lumenText } from '../constants/LumenI18n';
import { LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { LumenColorMode, LumenLanguage } from '../models/AppPreferences';
import { LumenIcon } from './LumenIcon';
import { LumenSettingsChoice } from './LumenSettingsChoice';

/** 设置是完整页面而非层叠菜单；滚动内容适应平板分屏，离开时不卸载正在编辑的项目。 */
@Component
export struct LumenSettingsPage {
  @Prop isDarkMode: boolean = true;
  @Prop language: string = 'zh-Hans';
  @Prop colorMode: string = 'system';
  @Prop reduceMotion: boolean = false;
  @Prop busy: boolean = false;
  @Prop message: string = '';
  @Prop version: string = '';
  onClose: () => void = () => {};
  onLanguage: (value: LumenLanguage) => void = () => {};
  onColorMode: (value: LumenColorMode) => void = () => {};
  onReduceMotion: (value: boolean) => void = () => {};
  onFeedback: () => void = () => {};
  onGuide: () => void = () => {};
  onCompatibility: () => void = () => {};

  private tokens(): LumenThemeTokens { return resolveLumenTheme(this.isDarkMode); }
  private text(value: string): string { return lumenText(value, this.language); }

  @Builder
  private sectionTitle(value: string) {
    Text(this.text(value)).fontSize(17).fontWeight(FontWeight.Medium)
      .fontColor(this.tokens().textPrimary).width('100%').margin({ top: 22, bottom: 12 })
  }

  @Builder
  private linkRow(title: string, detail: string, action: () => void) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 16 }) {
        Column({ space: 5 }) {
          Text(this.text(title)).fontSize(16).fontColor(this.tokens().textPrimary)
          Text(this.text(detail)).fontSize(13).fontColor(this.tokens().textSecondary)
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        LumenIcon({ name: 'next', iconSize: 18, color: this.tokens().icon })
      }.width('100%').padding(16)
    }.width('100%').constraintSize({ minHeight: 72 }).borderRadius(14)
      .backgroundColor(this.tokens().panelStrong).onClick(action)
  }

  build() {
    Column() {
      Row({ space: 14 }) {
        Button({ type: ButtonType.Normal }) {
          LumenIcon({ name: 'back', iconSize: 22, color: this.tokens().icon })
        }.width(48).height(48).borderRadius(12).backgroundColor(Color.Transparent)
          .accessibilityText(this.text('返回')).onClick(this.onClose)
        Text(this.text('设置')).fontSize(22).fontWeight(FontWeight.Medium)
          .fontColor(this.tokens().textPrimary)
        Blank()
        if (this.busy) Text(this.text('正在保存…')).fontSize(13).fontColor(this.tokens().textSecondary)
      }.width('100%').height(72).padding({ left: 16, right: 24 })
        .backgroundColor(this.tokens().topBar)
      Scroll() {
        Column({ space: 8 }) {
          this.sectionTitle('语言')
          Row({ space: 12 }) {
            LumenSettingsChoice({ label: '简体中文', selected: this.language === 'zh-Hans',
              isDarkMode: this.isDarkMode, busy: this.busy, onSelect: () => this.onLanguage('zh-Hans') }).layoutWeight(1)
            LumenSettingsChoice({ label: 'English', selected: this.language === 'en',
              isDarkMode: this.isDarkMode, busy: this.busy, onSelect: () => this.onLanguage('en') }).layoutWeight(1)
          }.width('100%')
          Text(this.text('中英文切换即时生效，不修改项目与文件名称。'))
            .width('100%').fontSize(13).fontColor(this.tokens().textSecondary)
          this.sectionTitle('外观')
          Row({ space: 12 }) {
            LumenSettingsChoice({ label: this.text('跟随系统'), selected: this.colorMode === 'system',
              isDarkMode: this.isDarkMode, busy: this.busy, onSelect: () => this.onColorMode('system') }).layoutWeight(1)
            LumenSettingsChoice({ label: this.text('深色'), selected: this.colorMode === 'dark',
              isDarkMode: this.isDarkMode, busy: this.busy, onSelect: () => this.onColorMode('dark') }).layoutWeight(1)
            LumenSettingsChoice({ label: this.text('浅色'), selected: this.colorMode === 'light',
              isDarkMode: this.isDarkMode, busy: this.busy, onSelect: () => this.onColorMode('light') }).layoutWeight(1)
          }.width('100%')
          Text(this.text('界面主题不改变照片或导出结果。'))
            .width('100%').fontSize(13).fontColor(this.tokens().textSecondary)
          this.sectionTitle('辅助体验')
          Row({ space: 16 }) {
            Column({ space: 5 }) {
              Text(this.text('减少动态效果')).fontSize(16).fontColor(this.tokens().textPrimary)
              Text(this.text('省略启动转场，直接进入工作区。')).fontSize(13)
                .fontColor(this.tokens().textSecondary)
            }.alignItems(HorizontalAlign.Start).layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.reduceMotion })
              .selectedColor(this.tokens().accent).enabled(!this.busy)
              .accessibilityText(this.text('减少动态效果')).onChange(this.onReduceMotion)
          }.padding(16).width('100%').borderRadius(14).backgroundColor(this.tokens().panelStrong)
          this.sectionTitle('帮助与反馈')
          this.linkRow('使用指南', '了解导入、调整、图层与导出。', this.onGuide)
          this.linkRow('反馈建议', '告诉我们遇到的问题或你期待的功能。', this.onFeedback)
          this.sectionTitle('关于 Lumen')
          this.linkRow('格式与相机兼容性', '查看导入、导出格式与 RAW 支持情况。', this.onCompatibility)
          Column({ space: 10 }) {
            Text('Lumen').fontSize(24).fontWeight(FontWeight.Medium).fontColor(this.tokens().textPrimary)
            Text(this.text('风光摄影与图像编辑')).fontSize(14).fontColor(this.tokens().textSecondary)
            Text(`${this.text('版本')} ${this.version}`).fontSize(13).fontColor(this.tokens().textSecondary)
            Text(this.text('HarmonyOS 平板')).fontSize(13).fontColor(this.tokens().textSecondary)
            Text(this.text('修图在本机完成。发送反馈时，由你决定是否附加图片与诊断信息。'))
              .fontSize(13).fontColor(this.tokens().textSecondary).margin({ top: 8 })
          }.width('100%').alignItems(HorizontalAlign.Start).padding(20)
            .borderRadius(14).backgroundColor(this.tokens().panelStrong)
          if (this.message !== '') Text(this.text(this.message)).width('100%').fontSize(14)
            .fontColor(this.tokens().danger).margin({ top: 12 })
        }.width('92%').constraintSize({ maxWidth: 740 }).padding({ bottom: 36 })
      }.layoutWeight(1).width('100%').scrollBar(BarState.Auto)
    }.width('100%').height('100%').backgroundColor(this.tokens().background)
  }
}
