import { lumenText } from '../constants/LumenI18n';
import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';

/** 远程服务与权益的只读视图；网络刷新和持久化由页面控制器注入。 */
@Component
export struct LumenServiceStatusDialog {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop modalWidth: number = 600;
  @Prop refreshing: boolean = false;
  @Prop planLabel: string = '';
  @Prop statusLabel: string = '';
  @Prop status: string = 'offline';
  @Prop sourceLabel: string = '';
  @Prop expiryLabel: string = '';
  @Prop configLabel: string = '';
  @Prop timestampLabel: string = '';
  @Prop analyticsEnabled: boolean = false;
  @Prop detailMessage: string = '';
  @Prop gated: boolean = false;
  @Prop commerceBusy: boolean = false;
  @Prop signedIn: boolean = false;
  @Prop accountLabel: string = '';
  @Prop commerceConfigured: boolean = false;
  onClose: () => void = () => {};
  onAnalyticsChange: (enabled: boolean) => void = (_enabled: boolean) => {};
  onRefresh: () => void = () => {};
  onLogin: () => void = () => {};
  onSubscribeMonthly: () => void = () => {};
  onSubscribeYearly: () => void = () => {};
  onRestore: () => void = () => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  @Builder
  private statusRow(label: string, value: string) {
    Row() {
      Text(lumenText(label, this.language)).fontSize(LUMEN_METRICS.fontSm).fontColor(this.tokens().textTertiary)
      Blank()
      Text(lumenText(value, this.language))
        .fontSize(LUMEN_METRICS.fontSm)
        .fontColor(this.tokens().textPrimary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .height(36)
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.tokens().shadow)
        .onClick(() => {
          if (!this.refreshing && !this.commerceBusy) {
            this.onClose();
          }
        })
      Column() {
        Row() {
          Column({ space: 3 }) {
            Text(lumenText('服务与权益', this.language))
              .fontSize(LUMEN_METRICS.fontXl)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.tokens().textPrimary)
            Text(lumenText('查看当前方案、同步状态和隐私选项', this.language))
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.tokens().textTertiary)
          }
          .alignItems(HorizontalAlign.Start)
          Blank()
          Button(lumenText('关闭', this.language))
            .height(36)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.tokens().textSecondary)
            .borderRadius(LUMEN_METRICS.radiusSm)
            .backgroundColor(this.tokens().control)
            .enabled(!this.refreshing)
            .onClick(() => this.onClose())
        }
        .width('100%')
        .padding({ left: 22, right: 22, top: 18, bottom: 16 })
        .border({ width: { bottom: 1 }, color: this.tokens().divider })

        Column({ space: 14 }) {
          Row({ space: 10 }) {
            Text(lumenText(this.planLabel, this.language))
              .fontSize(LUMEN_METRICS.fontMd)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.tokens().iconActive)
              .padding({ left: 12, right: 12, top: 7, bottom: 7 })
              .borderRadius(10)
              .backgroundColor(this.tokens().layerRowActive)
            Text(lumenText(this.statusLabel, this.language))
              .fontSize(LUMEN_METRICS.fontSm)
              .fontColor(this.status === 'online' ? this.tokens().success
                : (this.status === 'partial' ? this.tokens().warning : this.tokens().textSecondary))
          }
          .width('100%')
          Column({ space: 2 }) {
            this.statusRow('权益来源', this.sourceLabel)
            this.statusRow('权益有效期', this.expiryLabel)
            this.statusRow('远程配置', this.configLabel)
            this.statusRow('最近刷新', this.timestampLabel)
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 8, bottom: 8 })
          .borderRadius(LUMEN_METRICS.radiusMd)
          .backgroundColor(this.tokens().panelStrong)

          Column({ space: 10 }) {
            Row() {
              Column({ space: 3 }) {
                Text(lumenText('华为账号与订阅', this.language))
                  .fontSize(LUMEN_METRICS.fontSm)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.tokens().textPrimary)
                Text(this.signedIn ? this.accountLabel : lumenText('免费版无需登录；Pro 购买与恢复必须登录', this.language))
                  .fontSize(LUMEN_METRICS.fontXs)
                  .fontColor(this.tokens().textTertiary)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              if (!this.signedIn) {
                Button(lumenText(this.commerceBusy ? '正在登录' : '登录账号', this.language))
                  .height(36)
                  .fontSize(LUMEN_METRICS.fontSm)
                  .fontColor(this.tokens().accentText)
                  .borderRadius(LUMEN_METRICS.radiusSm)
                  .backgroundColor(this.tokens().accent)
                  .enabled(!this.commerceBusy)
                  .onClick(() => this.onLogin())
              }
            }
            .width('100%')

            if (this.signedIn) {
              Row({ space: 8 }) {
                Button(lumenText('月度 Pro', this.language))
                  .layoutWeight(1)
                  .height(36)
                  .fontSize(LUMEN_METRICS.fontSm)
                  .fontColor(this.tokens().accentText)
                  .borderRadius(LUMEN_METRICS.radiusSm)
                  .backgroundColor(this.tokens().accent)
                  .enabled(!this.commerceBusy && this.commerceConfigured)
                  .onClick(() => this.onSubscribeMonthly())
                Button(lumenText('年度 Pro', this.language))
                  .layoutWeight(1)
                  .height(36)
                  .fontSize(LUMEN_METRICS.fontSm)
                  .fontColor(this.tokens().accentText)
                  .borderRadius(LUMEN_METRICS.radiusSm)
                  .backgroundColor(this.tokens().accent)
                  .enabled(!this.commerceBusy && this.commerceConfigured)
                  .onClick(() => this.onSubscribeYearly())
                Button(lumenText('恢复购买', this.language))
                  .layoutWeight(1)
                  .height(36)
                  .fontSize(LUMEN_METRICS.fontSm)
                  .fontColor(this.tokens().textPrimary)
                  .borderRadius(LUMEN_METRICS.radiusSm)
                  .backgroundColor(this.tokens().control)
                  .enabled(!this.commerceBusy)
                  .onClick(() => this.onRestore())
              }
              .width('100%')
            }
          }
          .width('100%')
          .padding(14)
          .borderRadius(LUMEN_METRICS.radiusMd)
          .backgroundColor(this.tokens().panelStrong)

          Row({ space: 12 }) {
            Column({ space: 3 }) {
              Text(lumenText('匿名产品事件', this.language))
                .fontSize(LUMEN_METRICS.fontSm)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.tokens().textPrimary)
              Text(lumenText('只统计受控功能阶段与结果；不采集照片、文件名、路径、项目内容或错误正文', this.language))
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.tokens().textTertiary)
                .maxLines(2)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.analyticsEnabled })
              .selectedColor(this.tokens().accent)
              .onChange((enabled: boolean) => this.onAnalyticsChange(enabled))
          }
          .width('100%')
          .padding(14)
          .borderRadius(LUMEN_METRICS.radiusMd)
          .backgroundColor(this.tokens().panelStrong)

          if (this.detailMessage !== '') {
            Text(lumenText(this.detailMessage, this.language))
              .width('100%')
              .fontSize(LUMEN_METRICS.fontSm)
              .fontColor(this.gated ? this.tokens().warning : this.tokens().textSecondary)
              .padding(12)
              .borderRadius(LUMEN_METRICS.radiusSm)
              .backgroundColor(this.gated ? this.tokens().warningBg : this.tokens().panel)
              .maxLines(3)
          }
          Text(lumenText('网络不可用时会使用尚未过期的上次同步权益。订阅购买、恢复和设备管理需要登录账号。', this.language))
            .width('100%')
            .fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.tokens().textTertiary)
            .maxLines(3)
          Button(lumenText(this.refreshing ? '正在刷新' : '刷新状态', this.language))
            .width('100%')
            .height(42)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.tokens().accentText)
            .borderRadius(LUMEN_METRICS.radiusSm)
            .backgroundColor(this.tokens().accent)
            .enabled(!this.refreshing && !this.commerceBusy)
            .onClick(() => this.onRefresh())
        }
        .width('100%')
        .padding(22)
        .alignItems(HorizontalAlign.Start)
      }
      .width(this.modalWidth)
      .borderRadius(LUMEN_METRICS.radiusMd)
      .backgroundColor(this.tokens().panelElevated)
      .border({ width: 1, color: this.tokens().borderStrong })
      .clip(true)
    }
    .width('100%')
    .height('100%')
  }
}

/** 通用可恢复失败弹窗，业务层提供标题、说明和反馈动作。 */
@Component
export struct LumenContextualFailureDialog {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop modalWidth: number = 520;
  @Prop title: string = '';
  @Prop description: string = '';
  @Prop feedbackLabel: string = '反馈此问题';
  onClose: () => void = () => {};
  onFeedback: () => void = () => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor(this.tokens().shadow)
      Column({ space: 18 }) {
        Column({ space: 7 }) {
          Text(lumenText(this.title, this.language))
            .width('100%')
            .fontSize(LUMEN_METRICS.fontXl)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.tokens().textPrimary)
          Text(lumenText(this.description, this.language))
            .width('100%')
            .fontSize(LUMEN_METRICS.fontSm)
            .lineHeight(21)
            .fontColor(this.tokens().textSecondary)
            .maxLines(8)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        Text(lumenText('这次失败不会改写原片；你可以关闭后重试，或附带诊断摘要提交反馈。', this.language))
          .width('100%')
          .fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.tokens().textTertiary)
        Row({ space: LUMEN_METRICS.spaceSm }) {
          Blank()
          Button(lumenText('稍后处理', this.language))
            .height(48)
            .fontSize(LUMEN_METRICS.fontMd)
            .fontColor(this.tokens().textPrimary)
            .backgroundColor(this.tokens().control)
            .borderRadius(LUMEN_METRICS.radiusMd)
            .onClick(() => this.onClose())
          Button(lumenText(this.feedbackLabel, this.language))
            .height(48)
            .fontSize(LUMEN_METRICS.fontMd)
            .fontColor(this.tokens().accentText)
            .backgroundColor(this.tokens().accent)
            .borderRadius(LUMEN_METRICS.radiusMd)
            .onClick(() => this.onFeedback())
        }
        .width('100%')
      }
      .width(this.modalWidth)
      .padding(22)
      .borderRadius(LUMEN_METRICS.radiusMd)
      .backgroundColor(this.tokens().panelElevated)
      .border({ width: 1, color: this.tokens().borderStrong })
    }
    .width('100%')
    .height('100%')
  }
}
