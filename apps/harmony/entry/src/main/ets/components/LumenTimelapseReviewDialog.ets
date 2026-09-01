import { lumenText } from '../constants/LumenI18n';
import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { LumenGhostButton, LumenPrimaryButton } from './LumenControls';
import {
  TimelapseReviewBrightnessPoint,
  TimelapseReviewFrame,
  TimelapseReviewManifest
} from '../models/TimelapseReviewContracts';

/**
 * 延时序列复核的纯展示组件。
 *
 * 亮度趋势抽样、异常原因文案和逐帧列表属于界面解释逻辑，集中在这里；页面只保留
 * “读取清单、写入决定、启动重算”三个业务动作，避免 Index 再次吸收工作流细节。
 */
@Component
export struct LumenTimelapseReviewDialog {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop modalWidth: number = 980;
  @Prop modalHeight: number = 720;
  @Prop manifest: TimelapseReviewManifest | undefined = undefined;
  @Prop frames: TimelapseReviewFrame[] = [];
  @Prop busy: boolean = false;
  @Prop message: string = '';
  onClose: () => void = (): void => {};
  onFrameIncludedChange: (assetId: string, included: boolean) => void =
    (_assetId: string, _included: boolean): void => {};
  onApply: () => void = (): void => {};

  private tokens(): LumenThemeTokens { return resolveLumenTheme(this.isDarkMode); }

  private closeIfIdle(): void {
    if (!this.busy) this.onClose();
  }

  private includedCount(): number {
    let count = 0;
    for (let index = 0; index < this.frames.length; index += 1) {
      if (this.frames[index].included) count += 1;
    }
    return count;
  }

  private reasonLabel(frame: TimelapseReviewFrame): string {
    if (frame.reasons.length === 0) return '未检测到明显异常';
    const labels: string[] = [];
    for (let index = 0; index < frame.reasons.length; index += 1) {
      if (frame.reasons[index] === 'exposure-jump') labels.push('曝光跳变');
      else if (frame.reasons[index] === 'severe-blur') labels.push('严重模糊');
      else if (frame.reasons[index] === 'low-alignment-confidence') labels.push('配准置信偏低');
      else labels.push('序列异常');
    }
    return labels.join('、');
  }

  private brightnessPreviewPoints(): TimelapseReviewBrightnessPoint[] {
    const source = this.manifest?.brightnessTrend ?? [];
    if (source.length <= 80) return source;
    const output: TimelapseReviewBrightnessPoint[] = [];
    const step = source.length / 80;
    for (let index = 0; index < 80; index += 1) {
      output.push(source[Math.min(source.length - 1, Math.floor(index * step))]);
    }
    return output;
  }

  private brightnessMaximum(): number {
    const points = this.manifest?.brightnessTrend ?? [];
    let maximum = 0.0001;
    for (let index = 0; index < points.length; index += 1) {
      maximum = Math.max(maximum, points[index].luminance, points[index].smoothedLuminance);
    }
    return maximum;
  }

  private brightnessBarHeight(point: TimelapseReviewBrightnessPoint, smoothed: boolean): number {
    const value = smoothed ? point.smoothedLuminance : point.luminance;
    return Math.max(4, Math.min(58, value / this.brightnessMaximum() * 58));
  }

  @Builder
  private choice(label: string, selected: boolean, action: () => void) {
    Button(lumenText(label, this.language))
      .height(34).padding({ left: 12, right: 12 }).fontSize(LUMEN_METRICS.fontXs)
      .fontColor(selected ? this.tokens().accentText : this.tokens().textPrimary)
      .backgroundColor(selected ? this.tokens().accent : this.tokens().control)
      .borderRadius(10).enabled(!this.busy).onClick(() => action())
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor(this.tokens().shadow)
        .onClick(() => this.closeIfIdle())

      Column() {
        Row() {
          Column({ space: 4 }) {
            Text(lumenText('延时序列检查', this.language)).fontSize(LUMEN_METRICS.fontXl).fontWeight(FontWeight.Medium)
              .fontColor(this.tokens().textPrimary)
            Text(lumenText('亮度、清晰度和配准判断均来自本次序列；逐帧改选会建立新版本。', this.language))
              .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary).maxLines(2)
          }
          .alignItems(HorizontalAlign.Start)
          Blank()
          LumenGhostButton({
            isDarkMode: this.isDarkMode,
            label: this.busy ? '处理中' : '关闭',
            action: (): void => this.closeIfIdle()
          })
        }
        .width('100%').padding({ left: 20, right: 20, top: 16, bottom: 14 })
        .border({ width: { bottom: 1 }, color: this.tokens().divider })

        Scroll() {
          Column({ space: 14 }) {
            if (this.manifest !== undefined) {
              Row({ space: 16 }) {
                Column({ space: 3 }) {
                  Text(lumenText(`${this.includedCount()} / ${this.manifest!.sourceFrameCount}`, this.language))
                    .fontSize(LUMEN_METRICS.fontLg).fontWeight(FontWeight.Medium)
                    .fontColor(this.tokens().textPrimary)
                  Text(lumenText('当前输出帧', this.language)).fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
                }.alignItems(HorizontalAlign.Start)
                Column({ space: 3 }) {
                  Text(lumenText(`${this.manifest!.framesPerSecond} fps`, this.language)).fontSize(LUMEN_METRICS.fontLg)
                    .fontWeight(FontWeight.Medium).fontColor(this.tokens().textPrimary)
                  Text(lumenText(`${this.manifest!.width} × ${this.manifest!.height}`, this.language))
                    .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
                }.alignItems(HorizontalAlign.Start)
                Column({ space: 3 }) {
                  Text(lumenText(`${Math.round(this.manifest!.safeCrop.retainedAreaRatio * 100)}%`, this.language))
                    .fontSize(LUMEN_METRICS.fontLg).fontWeight(FontWeight.Medium)
                    .fontColor(this.tokens().textPrimary)
                  Text(lumenText('稳定安全裁切面积', this.language)).fontSize(LUMEN_METRICS.fontXs)
                    .fontColor(this.tokens().textTertiary)
                }.alignItems(HorizontalAlign.Start)
              }
              .width('100%').padding(14).borderRadius(12).backgroundColor(this.tokens().panelMuted)

              Column({ space: 8 }) {
                Row() {
                  Text(lumenText('亮度趋势', this.language)).fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
                    .fontColor(this.tokens().textPrimary)
                  Blank()
                  Text(lumenText('灰：实测 · 蓝：稳健趋势', this.language)).fontSize(LUMEN_METRICS.fontXs)
                    .fontColor(this.tokens().textTertiary)
                }.width('100%')
                Scroll() {
                  Row({ space: 3 }) {
                    ForEach(this.brightnessPreviewPoints(), (point: TimelapseReviewBrightnessPoint) => {
                      Stack({ alignContent: Alignment.Bottom }) {
                        Column().width(7).height(this.brightnessBarHeight(point, false)).borderRadius(3)
                          .backgroundColor(this.tokens().borderStrong)
                        Column().width(3).height(this.brightnessBarHeight(point, true)).borderRadius(2)
                          .backgroundColor(this.tokens().accent)
                      }.width(8).height(62)
                    }, (point: TimelapseReviewBrightnessPoint) => `${point.assetId}-${point.sourceIndex}`)
                  }.height(64).alignItems(VerticalAlign.Bottom)
                }
                .width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
              }
              .width('100%').padding(14).borderRadius(12).backgroundColor(this.tokens().panelMuted)
            }

            Column({ space: 8 }) {
              ForEach(this.frames, (frame: TimelapseReviewFrame) => {
                Row({ space: 12 }) {
                  Column({ space: 3 }) {
                    Row({ space: 7 }) {
                      Text(`${frame.sourceIndex}. ${frame.sourceName}`).fontSize(LUMEN_METRICS.fontSm)
                        .fontWeight(FontWeight.Medium).fontColor(this.tokens().textPrimary).maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      if (frame.badFrame) {
                        Text(lumenText('需检查', this.language)).fontSize(10).fontColor(this.tokens().danger)
                          .padding({ left: 6, right: 6, top: 2, bottom: 2 }).borderRadius(6)
                          .backgroundColor(this.tokens().dangerBg)
                      }
                    }.width('100%')
                    Text(lumenText(`${this.reasonLabel(frame)} · 曝光偏差 ${frame.exposureDeltaEv.toFixed(2)} EV · ` +
                      `清晰度 ${Math.round(frame.relativeSharpness * 100)}% · ` +
                      `配准 ${Math.round(frame.alignmentConfidence * 100)}%`, this.language))
                      .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary).maxLines(2)
                  }
                  .layoutWeight(1).alignItems(HorizontalAlign.Start)
                  Row({ space: 7 }) {
                    this.choice('输出', frame.included, () => this.onFrameIncludedChange(frame.assetId, true))
                    this.choice('剔除', !frame.included, () => this.onFrameIncludedChange(frame.assetId, false))
                  }
                }
                .width('100%').padding(12).borderRadius(10).backgroundColor(this.tokens().panelMuted)
                .border({ width: 1, color: frame.badFrame
                  ? this.tokens().borderStrong : this.tokens().divider })
              }, (frame: TimelapseReviewFrame) => `${frame.assetId}-${frame.included}`)
            }.width('100%')

            if (this.message !== '') {
              Text(lumenText(this.message, this.language)).width('100%').fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.message.includes('失败') || this.message.includes('至少')
                  ? this.tokens().danger : this.tokens().textSecondary).maxLines(3)
            }
          }
          .width('100%').alignItems(HorizontalAlign.Start).padding(20)
        }
        .width('100%').layoutWeight(1).scrollBar(BarState.Auto)

        Row({ space: LUMEN_METRICS.spaceSm }) {
          Text(lumenText(`当前保留 ${this.includedCount()} 帧；原任务、原视频/序列和分析清单不会被覆盖。`, this.language))
            .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
            .layoutWeight(1).maxLines(2)
          LumenPrimaryButton({
            isDarkMode: this.isDarkMode,
            label: this.busy ? '正在建立新版本' : '应用并重新渲染',
            isEnabled: !this.busy && this.includedCount() >= 2,
            action: (): void => this.onApply()
          })
        }
        .width('100%').padding({ left: 20, right: 20, top: 12, bottom: 14 })
        .border({ width: { top: 1 }, color: this.tokens().divider })
      }
      .width(this.modalWidth).height(this.modalHeight).borderRadius(14)
      .backgroundColor(this.tokens().panelElevated)
      .border({ width: 1, color: this.tokens().borderStrong }).clip(true)
    }
    .width('100%').height('100%')
  }
}
