import { CanvasExportFormat } from '../models/CanvasExportContracts';
import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';

/**
 * 单次成片导出后的系统交付弹窗。
 *
 * 页面只负责提供“查看文件”异步动作；忙碌、失败和提示文案
 * 属于弹窗自身生命周期，因此由组件内部维护。这样根页面不会继续累积只服务于一个
 * 弹窗的瞬时状态，新人也能在一个文件内读完整个交付交互。
 */
@Component
export struct LumenExportDeliveryDialog {
  @Prop isDarkMode: boolean = true;
  @Prop modalWidth: number = 470;
  @Prop projectName: string = '';
  @Prop format: CanvasExportFormat = 'JPEG';
  @Prop resultWidth: number = 0;
  @Prop resultHeight: number = 0;
  @Prop effectiveBits: number = 8;
  @Prop initialMessage: string = '';
  @State private busy: boolean = false;
  @State private failed: boolean = false;
  @State private actionMessage: string = '';
  onClose: () => void = () => {};
  onOpenFile: () => Promise<string> = async (): Promise<string> => '';
  onShare: () => Promise<string> = async (): Promise<string> => '';
  onSaveToGallery: () => Promise<string> = async (): Promise<string> => '';
  onReportFailure: (title: string, description: string) => void =
    (_title: string, _description: string): void => {};

  private tokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  private message(): string {
    return this.actionMessage === '' ? this.initialMessage : this.actionMessage;
  }

  /**
   * 统一串行化两个系统动作，避免用户连续点击造成两个系统面板同时竞争焦点。
   * 业务服务抛出的真实错误会保留给用户，也可一键带入反馈弹窗。
   */
  private async runDelivery(loadingMessage: string, action: () => Promise<string>): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.failed = false;
    this.actionMessage = loadingMessage;
    try {
      this.actionMessage = await action();
    } catch (error) {
      this.actionMessage = (error as Error).message;
      this.failed = true;
    } finally {
      this.busy = false;
    }
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.tokens().shadow)
        .onClick(() => {
          if (!this.busy) {
            this.onClose();
          }
        })

      Column({ space: 18 }) {
        Column({ space: 5 }) {
          Text('成片已导出')
            .fontSize(LUMEN_METRICS.fontXl)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.tokens().textPrimary)
          Text(`${this.format} · ${this.message()}`)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.tokens().textTertiary)
            .maxLines(2)
          if (this.resultWidth > 0 && this.resultHeight > 0) {
            Text(`${this.resultWidth} × ${this.resultHeight} · 有效精度 ${this.effectiveBits} 位/通道`)
              .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textSecondary)
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        if (this.failed) {
          Button('反馈此问题')
            .width('100%')
            .height(48)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.tokens().danger)
            .borderRadius(LUMEN_METRICS.radiusMd)
            .backgroundColor(this.tokens().dangerBg)
            .onClick(() => {
              this.onReportFailure(
                '成片交付失败',
                `项目：${this.projectName}\n格式：${this.format}\n问题：${this.message()}`
              );
            })
        }

        Button(this.busy ? '正在打开…' : '查看文件')
          .width('100%').height(48).fontSize(LUMEN_METRICS.fontSm)
          .fontColor('#FFFFFF').borderRadius(LUMEN_METRICS.radiusMd)
          .backgroundColor(this.tokens().accent).enabled(!this.busy)
          .onClick(() => { void this.runDelivery('正在交给系统图片查看器…', this.onOpenFile); })

        Row({ space: 10 }) {
          Button('分享到其他应用').height(48).layoutWeight(1).fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.tokens().textPrimary).backgroundColor(this.tokens().control)
            .borderRadius(LUMEN_METRICS.radiusMd).enabled(!this.busy)
            .onClick(() => { void this.runDelivery('正在打开系统分享面板…', this.onShare); })
          Button('保存到图库').height(48).layoutWeight(1).fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.tokens().textPrimary).backgroundColor(this.tokens().control)
            .borderRadius(LUMEN_METRICS.radiusMd).enabled(!this.busy)
            .onClick(() => { void this.runDelivery('正在保存到系统图库…', this.onSaveToGallery); })
        }.width('100%')

        Button('完成')
          .width('100%')
          .height(48)
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.tokens().textSecondary)
          .borderRadius(LUMEN_METRICS.radiusMd)
          .backgroundColor(this.tokens().control)
          .enabled(!this.busy)
          .onClick(() => this.onClose())
      }
      .width(this.modalWidth)
      .padding(22)
      .borderRadius(14)
      .backgroundColor(this.tokens().panelElevated)
      .border({ width: 1, color: this.tokens().border })
    }
    .width('100%')
    .height('100%')
    .zIndex(110)
  }
}
