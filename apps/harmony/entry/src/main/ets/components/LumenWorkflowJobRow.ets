import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { lumenText } from '../constants/LumenI18n';
import { WorkflowJob } from '../models/LandscapeWorkflow';
import { LumenOverflowIcon } from './LumenIcon';

/** 首页工作流任务行；按钮只发出语义动作，交付、暂停和重试仍由页面服务编排。 */
@Component
export struct LumenWorkflowJobRow {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop job: WorkflowJob;
  @Prop title: string = '';
  @Prop statusLabel: string = '';
  @Prop deliveryBusy: boolean = false;
  @Prop hasTemporalCandidates: boolean = false;
  @Prop hasVideo: boolean = false;
  @Prop hasImageSequence: boolean = false;
  @Prop hasImage: boolean = false;
  @Prop canResume: boolean = false;
  @Prop canCancel: boolean = false;
  @Prop menuItems: MenuElement[] = [];
  onInspectCandidates: () => void = () => {};
  onSaveVideo: () => void = () => {};
  onSaveSequence: () => void = () => {};
  onSaveImage: () => void = () => {};
  onOpenProject: () => void = () => {};
  onOpenWorkbench: () => void = () => {};
  onResume: () => void = () => {};
  onPause: () => void = () => {};
  onCancel: () => void = () => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  private localizedMenuItems(): MenuElement[] {
    const items: MenuElement[] = [];
    for (const item of this.menuItems) {
      const value = item.value;
      items.push({ value: typeof value === 'string' ? lumenText(value, this.language) : value, action: item.action });
    }
    return items;
  }

  @Builder
  private actionButton(label: string, primary: boolean, enabled: boolean, action: () => void) {
    Button(lumenText(label, this.language))
      .height(44)
      .fontSize(LUMEN_METRICS.fontSm)
      .fontColor(primary ? this.tokens().accentText : this.tokens().textPrimary)
      .backgroundColor(primary ? this.tokens().accent : this.tokens().control)
      .borderRadius(LUMEN_METRICS.radiusSm)
      .enabled(enabled)
      .onClick(() => action())
  }

  build() {
    Row({ space: 12 }) {
      Column({ space: 5 }) {
        Row() {
          Text(lumenText(this.title, this.language))
            .fontSize(LUMEN_METRICS.fontSm)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.tokens().textPrimary)
          Blank()
          Text(lumenText(this.statusLabel, this.language))
            .fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.job.status === 'failed' ? this.tokens().danger : this.tokens().iconActive)
        }
        .width('100%')
        Progress({ value: Math.max(0, Math.min(100, this.job.progress.fraction * 100)),
          total: 100, type: ProgressType.Linear })
          .width('100%')
          .height(3)
          .color(this.job.status === 'failed' ? this.tokens().danger : this.tokens().accent)
        Text(lumenText(this.job.failure === undefined ? this.job.progress.message : this.job.failure.message,
          this.language))
          .width('100%')
          .fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.tokens().textTertiary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(lumenText('查看工作台 →', this.language)).fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().accent)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .accessibilityText(`${lumenText(this.title, this.language)}, ${lumenText(this.statusLabel, this.language)}, ${
        lumenText('打开工作台', this.language)}`)
      .onClick(() => this.onOpenWorkbench())

      if (this.job.status === 'succeeded') {
        if (this.hasTemporalCandidates) {
          this.actionButton('检查候选', false, !this.deliveryBusy, this.onInspectCandidates)
        }
        if (this.hasVideo) {
          this.actionButton(this.deliveryBusy ? '保存中' : '保存视频', true, !this.deliveryBusy, this.onSaveVideo)
        } else if (this.hasImageSequence) {
          this.actionButton(this.deliveryBusy ? '保存中' : '保存序列', true, !this.deliveryBusy,
            this.onSaveSequence)
        } else if (this.hasImage) {
          this.actionButton(this.deliveryBusy ? '保存中' : '保存成片', true, !this.deliveryBusy, this.onSaveImage)
        } else {
          this.actionButton('打开', true, true, this.onOpenProject)
        }
      } else if (this.canResume) {
        this.actionButton('继续', false, true, this.onResume)
      }
      if (this.job.status === 'running') {
        this.actionButton('暂停', false, true, this.onPause)
      }
      if (this.canCancel) {
        Button(lumenText('停止', this.language))
          .height(44)
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.tokens().danger)
          .backgroundColor(this.tokens().control)
          .borderRadius(LUMEN_METRICS.radiusSm)
          .onClick(() => this.onCancel())
      }
      if (this.menuItems.length > 0 && !this.deliveryBusy && this.job.status !== 'running' &&
        this.job.status !== 'queued' && this.job.status !== 'validating' &&
        this.job.status !== 'pause-requested' && this.job.status !== 'cancel-requested') {
        Button({ type: ButtonType.Normal }) {
          LumenOverflowIcon({ iconSize: 20, color: this.tokens().textSecondary })
        }
          .width(44)
          .height(44)
          .padding(0)
          .backgroundColor(this.tokens().control)
          .borderRadius(LUMEN_METRICS.radiusSm)
          .accessibilityText(lumenText('任务操作与错误详情', this.language))
          .enabled(!this.deliveryBusy)
          .bindMenu(this.localizedMenuItems(), { placement: Placement.BottomRight })
      }
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 10, bottom: 10 })
    .borderRadius(LUMEN_METRICS.radiusMd)
    .backgroundColor(this.tokens().panel)
    .border({ width: 1, color: this.tokens().divider })
  }
}
