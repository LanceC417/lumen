import { lumenText } from '../constants/LumenI18n';
import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { LumenIcon } from './LumenIcon';
import { LumenGhostButton, LumenPrimaryButton } from './LumenControls';
import {
  TemporalCandidateManifest,
  TemporalCandidateManifestAction,
  TemporalCandidateManifestItem
} from '../models/TemporalCandidateContracts';

/**
 * 时序候选的纯展示与选择组件。
 *
 * 页面控制器负责读取候选清单、保存决定和创建重算任务；本组件只解释真实分析结果并
 * 回传用户选择。这样新人维护候选列表布局时，不需要接触文件系统和工作流执行器。
 */
@Component
export struct LumenTemporalCandidateDialog {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop isDarkMode: boolean = true;
  @Prop modalWidth: number = 900;
  @Prop modalHeight: number = 640;
  @Prop manifest: TemporalCandidateManifest | undefined = undefined;
  @Prop candidates: TemporalCandidateManifestItem[] = [];
  @Prop baseImageUri: string = '';
  @Prop overlayImageUri: string = '';
  @Prop busy: boolean = false;
  @Prop message: string = '';
  onClose: () => void = (): void => {};
  onDecisionChange: (candidateId: string, action: TemporalCandidateManifestAction) => void =
    (_candidateId: string, _action: TemporalCandidateManifestAction): void => {};
  onApply: () => void = (): void => {};

  private tokens(): LumenThemeTokens { return resolveLumenTheme(this.isDarkMode); }

  private isGalaxyWorkflow(): boolean {
    return this.manifest?.workflowKind === 'milky-way-star-reduction';
  }

  private closeIfIdle(): void {
    if (!this.busy) this.onClose();
  }

  @Builder
  private decisionButton(label: string, selected: boolean, action: () => void) {
    Button(lumenText(label, this.language))
      .layoutWeight(1)
      .height(34)
      .fontSize(LUMEN_METRICS.fontXs)
      .fontColor(selected ? this.tokens().accentText : this.tokens().textPrimary)
      .backgroundColor(selected ? this.tokens().accent : this.tokens().control)
      .borderRadius(10)
      .enabled(!this.busy)
      .onClick(() => action())
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.tokens().shadow)
        .onClick(() => this.closeIfIdle())

      Column() {
        Row() {
          Column({ space: 4 }) {
            Text(lumenText(this.isGalaxyWorkflow() ? '星空轨迹候选' : '运动区域候选', this.language))
              .fontSize(LUMEN_METRICS.fontXl)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.tokens().textPrimary)
            Text(lumenText('逐项选择后会建立独立新版本；原任务、原结果和来源素材保持不变。', this.language))
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.tokens().textTertiary)
              .maxLines(2)
          }
          .alignItems(HorizontalAlign.Start)
          Blank()
          LumenGhostButton({
            isDarkMode: this.isDarkMode,
            label: this.busy ? '处理中' : '关闭',
            action: (): void => this.closeIfIdle()
          })
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 16, bottom: 14 })
        .border({ width: { bottom: 1 }, color: this.tokens().divider })

        Scroll() {
          Column({ space: 14 }) {
            if (this.baseImageUri !== '' && this.overlayImageUri !== '') {
              Stack({ alignContent: Alignment.Center }) {
                Image(this.baseImageUri).width('100%').height(220).objectFit(ImageFit.Contain)
                Image(this.overlayImageUri).width('100%').height(220).objectFit(ImageFit.Contain).opacity(0.82)
              }
              .width('100%').height(220).borderRadius(12).backgroundColor('#111418').clip(true)
              .border({ width: 1, color: this.tokens().borderStrong })
            }

            if (this.manifest !== undefined) {
              Text(lumenText(this.manifest!.analysisNote, this.language))
                .width('100%').fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
                .maxLines(3)
            }

            if (this.candidates.length === 0) {
              Column({ space: 8 }) {
                LumenIcon({ name: 'mask', iconSize: 28, color: this.tokens().icon })
                Text(lumenText('没有需要逐项处理的候选', this.language))
                  .fontSize(LUMEN_METRICS.fontMd).fontColor(this.tokens().textSecondary)
                Text(lumenText('当前序列没有达到灵敏度阈值的候选；可返回调整灵敏度后重新分析。', this.language))
                  .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
              }
              .width('100%').padding(28).borderRadius(12).backgroundColor(this.tokens().panelMuted)
            } else {
              Column({ space: 8 }) {
                ForEach(this.candidates, (item: TemporalCandidateManifestItem, index: number) => {
                  Column({ space: 8 }) {
                    Row() {
                      Column({ space: 3 }) {
                        Text(lumenText(item.label, this.language)).fontSize(LUMEN_METRICS.fontSm).fontWeight(FontWeight.Medium)
                          .fontColor(this.tokens().textPrimary)
                        Text(lumenText(`来源帧 ${item.sourceFrameIndex + 1} · 置信度 ${Math.round(item.confidence * 100)}% · ` +
                          `范围 ${Math.round(item.normalizedBounds.width * 100)}% × ` +
                          `${Math.round(item.normalizedBounds.height * 100)}%`, this.language))
                          .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary).maxLines(1)
                      }
                      .layoutWeight(1).alignItems(HorizontalAlign.Start)
                      Text(lumenText(`${index + 1} / ${this.candidates.length}`, this.language))
                        .fontSize(10).fontColor(this.tokens().textDisabled)
                    }
                    .width('100%')
                    Row({ space: 8 }) {
                      this.decisionButton('删除', item.decision === 'delete', () =>
                        this.onDecisionChange(item.candidateId, 'delete'))
                      this.decisionButton('保留', item.decision === 'keep', () =>
                        this.onDecisionChange(item.candidateId, 'keep'))
                      if (this.isGalaxyWorkflow()) {
                        this.decisionButton('单独输出', item.decision === 'separate-output', () =>
                          this.onDecisionChange(item.candidateId, 'separate-output'))
                      }
                    }
                    .width('100%')
                  }
                  .width('100%').padding(12).borderRadius(10).backgroundColor(this.tokens().panelMuted)
                  .border({ width: 1, color: this.tokens().divider })
                }, (item: TemporalCandidateManifestItem) => `${item.candidateId}-${item.decision}`)
              }
              .width('100%')
            }

            if (this.message !== '') {
              Text(lumenText(this.message, this.language))
                .width('100%').fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.message.includes('失败') || this.message.includes('无法')
                  ? this.tokens().danger : this.tokens().textSecondary)
                .maxLines(3)
            }
          }
          .width('100%').alignItems(HorizontalAlign.Start).padding(20)
        }
        .width('100%').layoutWeight(1).scrollBar(BarState.Auto)

        Row({ space: LUMEN_METRICS.spaceSm }) {
          Text(lumenText(this.isGalaxyWorkflow()
            ? '删除：主结果去除 · 保留：来源帧覆盖 · 单独输出：透明 PNG'
            : '删除：多帧中值背景 · 保留：候选主导来源帧', this.language))
            .fontSize(LUMEN_METRICS.fontXs).fontColor(this.tokens().textTertiary)
            .layoutWeight(1).maxLines(2)
          LumenPrimaryButton({
            isDarkMode: this.isDarkMode,
            label: this.busy ? '正在建立新版本' : '应用并重新处理',
            isEnabled: !this.busy && this.candidates.length > 0,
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
