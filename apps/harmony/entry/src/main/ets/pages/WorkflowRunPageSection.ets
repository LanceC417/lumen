import { LumenHomeJobActionId, LumenHomeJobPresentation } from '../components/LumenHomeComponents';
import { lumenText } from '../constants/LumenI18n';
import { LumenWorkflowRunDialog } from '../components/LumenWorkflowRunDialog';
import { WorkflowPageState } from './IndexPageState';
import { WorkflowWorkbenchPageBridge, WorkflowWorkbenchPageController } from './WorkflowWorkbenchPageController';

/** 页面级装配：工作台关闭只隐藏界面，不中止处理；所有任务动作回到既有控制器。 */
@Component
export struct WorkflowRunPageSection {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @ObjectLink state: WorkflowPageState;
  @Prop isDarkMode: boolean = true;
  @Prop viewportWidth: number = 1280;
  @Prop viewportHeight: number = 800;
  bridgeProvider: () => WorkflowWorkbenchPageBridge = (): WorkflowWorkbenchPageBridge => {
    throw new Error('工作流运行页面桥接尚未连接');
  };

  private selected(): LumenHomeJobPresentation | undefined {
    return WorkflowWorkbenchPageController.selected(this.bridgeProvider());
  }

  private action(id: LumenHomeJobActionId): void {
    const item = this.selected();
    if (item === undefined) return;
    this.bridgeProvider().homeAction(id, item.job);
  }

  private editRecipe(): void {
    const item = this.selected();
    if (item !== undefined) this.bridgeProvider().editRecipe(item.job);
  }

  private reviewTimelapse(): void {
    const item = this.selected();
    if (item !== undefined) this.bridgeProvider().openTimelapseReview(item.job);
  }

  @Builder
  private workbench(item: LumenHomeJobPresentation) {
    LumenWorkflowRunDialog({
      isDarkMode: this.isDarkMode, modalWidth: Math.max(280, Math.min(1440, this.viewportWidth - 24)),
      modalHeight: Math.max(320, this.viewportHeight - 24), title: item.title, statusLabel: item.statusLabel,
      progress: item.job.progress.fraction, stageLabel: WorkflowWorkbenchPageController.stageLabel(item.job),
      message: this.state.workflowWorkbenchFeedback || item.job.progress.message,
      resultUri: WorkflowWorkbenchPageController.resultUri(item.job),
      diagnosticUri: WorkflowWorkbenchPageController.diagnosticUri(item.job),
      assets: WorkflowWorkbenchPageController.assets(this.state),
      diagnostics: WorkflowWorkbenchPageController.diagnostics(item.job),
      succeeded: item.job.status === 'succeeded', running: item.job.status === 'running',
      transitioning: item.job.status === 'pause-requested' || item.job.status === 'cancel-requested',
      deliveryBusy: item.deliveryBusy,
      canResume: item.canResume, canCancel: item.canCancel, hasImage: item.hasImage,
      hasVideo: item.hasVideo, hasSequence: item.hasImageSequence,
      hasTemporalReview: item.hasTemporalCandidates, hasTimelapseReview: this.bridgeProvider().hasTimelapseReview(item.job),
      menuItems: item.menuItems, onClose: (): void => WorkflowWorkbenchPageController.close(this.state),
      onPause: (): void => this.action('pause'), onResume: (): void => this.action('resume'),
      onCancel: (): void => this.action('cancel'), onOpenProject: (): void => this.action('open-project'),
      onSaveImage: (): void => this.action('save-image'), onSaveVideo: (): void => this.action('save-video'),
      onSaveSequence: (): void => this.action('save-sequence'), onTemporalReview: (): void => this.action('candidates'),
      onTimelapseReview: (): void => this.reviewTimelapse(), onEditRecipe: (): void => this.editRecipe()
    })
  }

  build() {
    if (this.selected() !== undefined) {
      this.workbench(this.selected()!)
    } else {
      Column({ space: 16 }) {
        Text(lumenText('任务已不存在，请返回任务列表查看。', this.language)).fontColor(Color.White)
        Button(lumenText('返回任务列表', this.language)).onClick(() => WorkflowWorkbenchPageController.close(this.state))
      }.width('100%').height('100%').justifyContent(FlexAlign.Center).backgroundColor('#151619')
    }
  }
}
