import { lumenText } from '../constants/LumenI18n';
import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';

/**
 * 离开项目确认框。它只发出用户选择，不读写项目仓储；保存策略由页面控制器决定。
 */
@Component
export struct LumenLeaveProjectDialog {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop modalWidth: number = 520;
  onContinue: () => void = () => {};
  onDiscard: () => void = () => {};
  onSave: () => void = () => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor(this.tokens().shadow)
      Column({ space: 18 }) {
        Column({ space: 6 }) {
          Text(lumenText('保存当前修改？', this.language))
            .fontSize(LUMEN_METRICS.fontXl)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.tokens().textPrimary)
          Text(lumenText('返回项目页前，可以先保存本次调整。', this.language))
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.tokens().textTertiary)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        Row({ space: LUMEN_METRICS.spaceSm }) {
          Button(lumenText('继续编辑', this.language))
            .height(48)
            .fontSize(LUMEN_METRICS.fontMd)
            .fontColor(this.tokens().textPrimary)
            .backgroundColor(this.tokens().control)
            .borderRadius(LUMEN_METRICS.radiusMd)
            .onClick(() => this.onContinue())
          Blank()
          Button(lumenText('不保存', this.language))
            .height(48)
            .fontSize(LUMEN_METRICS.fontMd)
            .fontColor(this.tokens().danger)
            .backgroundColor(this.tokens().control)
            .borderRadius(LUMEN_METRICS.radiusMd)
            .onClick(() => this.onDiscard())
          Button(lumenText('保存并返回', this.language))
            .height(48)
            .fontSize(LUMEN_METRICS.fontMd)
            .fontColor(this.tokens().accentText)
            .backgroundColor(this.tokens().accent)
            .borderRadius(LUMEN_METRICS.radiusMd)
            .onClick(() => this.onSave())
        }
        .width('100%')
      }
      .width(this.modalWidth)
      .padding(22)
      .borderRadius(14)
      .backgroundColor(this.tokens().panelElevated)
      .border({ width: 1, color: this.tokens().border })
    }
    .width('100%')
    .height('100%')
  }
}

/** 深空工作台尚未交付时只说明产品路线，不创建假的处理任务。 */
@Component
export struct LumenDeepSpaceInfoDialog {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop modalWidth: number = 560;
  onClose: () => void = () => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.tokens().shadow)
        .onClick(() => this.onClose())
      Column({ space: 16 }) {
        Column({ space: 6 }) {
          Text(lumenText('深空摄影路线', this.language))
            .fontSize(LUMEN_METRICS.fontXl)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.tokens().textPrimary)
          Text(lumenText('深空需要校准帧、星点配准、拒绝图和高位深积分，是独立专业工作台。', this.language))
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.tokens().textSecondary)
            .maxLines(3)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        Text(lumenText('路线包含 Light / Dark / Flat / Bias 分类、FITS 与相机 RAW、星点评分、积分、Drizzle、背景梯度和窄带组合。当前版本仅提供路线说明，不会创建处理任务。', this.language))
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.tokens().textTertiary)
          .lineHeight(22)
        Row() {
          Blank()
          Button(lumenText('知道了', this.language))
            .height(40)
            .fontSize(LUMEN_METRICS.fontMd)
            .fontColor(this.tokens().accentText)
            .backgroundColor(this.tokens().accent)
            .borderRadius(LUMEN_METRICS.radiusMd)
            .onClick(() => this.onClose())
        }
        .width('100%')
      }
      .width(this.modalWidth)
      .padding(22)
      .borderRadius(14)
      .backgroundColor(this.tokens().panelElevated)
      .border({ width: 1, color: this.tokens().border })
    }
    .width('100%')
    .height('100%')
  }
}

/** 删除确认只负责防误触；级联清理、引用计数和失败提示留在项目服务。 */
@Component
export struct LumenDeleteProjectDialog {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop modalWidth: number = 460;
  @Prop busy: boolean = false;
  onCancel: () => void = () => {};
  onConfirm: () => void = () => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor(this.tokens().shadow)
      Column({ space: 18 }) {
        Column({ space: 6 }) {
          Text(lumenText('删除这个项目？', this.language))
            .fontSize(LUMEN_METRICS.fontXl)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.tokens().textPrimary)
          Text(lumenText('项目、撤销历史、专属任务、素材副本与输出会一并清理；仍被其他项目引用的文件会保留。', this.language))
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.tokens().textTertiary)
          Text(lumenText('只删除 Lumen 项目，不删除您选择的原始照片；确认后 8 秒内可撤销。', this.language))
            .fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
            .fontColor(this.tokens().textPrimary)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        Row({ space: LUMEN_METRICS.spaceSm }) {
          Blank()
          Button(lumenText('取消', this.language))
            .height(48)
            .fontSize(LUMEN_METRICS.fontMd)
            .fontColor(this.tokens().textPrimary)
            .backgroundColor(this.tokens().control)
            .borderRadius(LUMEN_METRICS.radiusMd)
            .enabled(!this.busy)
            .onClick(() => this.onCancel())
          Button(lumenText(this.busy ? '正在删除' : '删除', this.language))
            .height(48)
            .fontSize(LUMEN_METRICS.fontMd)
            .fontColor(Color.White)
            .backgroundColor(this.tokens().danger)
            .borderRadius(LUMEN_METRICS.radiusMd)
            .enabled(!this.busy)
            .onClick(() => this.onConfirm())
        }
        .width('100%')
      }
      .width(this.modalWidth)
      .padding(22)
      .borderRadius(14)
      .backgroundColor(this.tokens().panelElevated)
      .border({ width: 1, color: this.tokens().border })
    }
    .width('100%')
    .height('100%')
  }
}
