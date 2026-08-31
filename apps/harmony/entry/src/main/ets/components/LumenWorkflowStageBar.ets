import { LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { workflowWorkbenchStageState } from '../models/WorkflowWorkbenchPresentation';

/** Read-only user journey. A later stage is not a button and never implies a generated result. */
@Component
export struct LumenWorkflowStageBar {
  @Prop isDarkMode: boolean = true;
  @Prop currentStep: number = 1;
  @Prop compact: boolean = false;

  private tokens(): LumenThemeTokens { return resolveLumenTheme(this.isDarkMode); }

  private stageColor(step: number): string {
    const state = workflowWorkbenchStageState(step, this.currentStep);
    return state === 'current' ? this.tokens().accent : state === 'completed'
      ? this.tokens().success : this.tokens().textDisabled;
  }

  @Builder
  private stage(step: number, label: string) {
    Row({ space: 7 }) {
      Text(step < this.currentStep ? '✓' : `${step}`).width(23).height(23)
        .textAlign(TextAlign.Center).fontSize(11).fontWeight(FontWeight.Medium)
        .fontColor(step <= this.currentStep ? this.tokens().accentText : this.tokens().textDisabled)
        .borderRadius(12).backgroundColor(step === this.currentStep ? this.tokens().accent :
          step < this.currentStep ? this.tokens().success : this.tokens().control)
      Text(label).fontSize(this.compact ? 10 : 12).fontWeight(step === this.currentStep
        ? FontWeight.Medium : FontWeight.Regular).fontColor(this.stageColor(step))
    }
    .padding({ left: this.compact ? 8 : 12, right: this.compact ? 8 : 12, top: 8, bottom: 8 })
    .borderRadius(10).backgroundColor(step === this.currentStep ? this.tokens().warningBg : Color.Transparent)
    .accessibilityText(`${label}，${step < this.currentStep ? '已完成' : step === this.currentStep ? '当前阶段' : '后续阶段'}`)
  }

  build() {
    Scroll() {
      Row({ space: this.compact ? 2 : 5 }) {
        this.stage(1, '选素材')
        this.stage(2, '自动检查')
        this.stage(3, '合成预览')
        this.stage(4, '诊断修正')
        this.stage(5, '精调导出')
      }
    }.width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
  }
}
