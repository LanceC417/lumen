import { LumenWorkflowStartDialog } from '../components/LumenWorkflowStartDialog';
import { LumenPanoramaCoordinateField } from '../components/LumenPanoramaRecipeControls';
import { LumenStandardRecipeNumberId } from '../components/LumenWorkflowRecipeControls';
import {
  LumenTimelapseGradeField,
  LumenTimelapseRecipeNumberId
} from '../components/LumenTimelapseRecipeControls';
import { OutputColorProfile } from '../models/ColorProfile';
import { HdrMergeMode, PanoramaProjection, StackIntent, TimelapseBadFramePolicy } from '../models/LandscapeWorkflow';
import { resolveResponsiveModalDimension } from '../services/editor/DesktopInputMath';
import { workflowDialogDescription, workflowSelectedResult } from '../services/workflow/WorkflowPresentationMath';
import { WorkflowPageState } from './IndexPageState';
import { WorkflowPageViewModel } from './WorkflowPageViewModel';
import { WorkflowStartPageBridge, WorkflowStartPageController } from './WorkflowStartPageController';

/**
 * Page-level assembly for the start/review workbench. The observed state stays shared with Index;
 * reusable visual components still receive only presentation values and semantic callbacks.
 */
@Component
export struct WorkflowStartPageSection {
  @ObjectLink state: WorkflowPageState;
  @Prop isDarkMode: boolean = true;
  @Prop viewportWidth: number = 1280;
  @Prop viewportHeight: number = 800;
  bridgeProvider: () => WorkflowStartPageBridge = (): WorkflowStartPageBridge => {
    throw new Error('工作流页面桥接尚未连接');
  };
  private controller: WorkflowStartPageController = new WorkflowStartPageController();

  private viewModel(): WorkflowPageViewModel { return new WorkflowPageViewModel(this.state); }

  private canReselect(): boolean {
    return this.state.workflowPendingAssetSetId !== '' && this.state.workflowRecomputeSourceTaskId === '' &&
      this.state.workflowRecomputeSourceLayerId === '' && this.state.workflowRevisionAssetSetId === '';
  }

  private primaryLabel(): string {
    if (this.state.workflowInFlight) return '正在准备';
    if (this.state.workflowRecomputeSourceTaskId !== '' || this.state.workflowRecomputeSourceLayerId !== '') {
      return '按新配方重新计算';
    }
    return this.state.workflowPendingAssetSetId === '' ? '选择素材' : '开始处理';
  }

  build() {
    LumenWorkflowStartDialog({
      isDarkMode: this.isDarkMode,
      modalWidth: resolveResponsiveModalDimension(1440, this.viewportWidth, 32, 240),
      modalHeight: resolveResponsiveModalDimension(this.viewportHeight, this.viewportHeight, 32, 320),
      title: this.viewModel().getSelectedWorkflowCard()?.title ?? '风光专项',
      description: workflowDialogDescription(
        this.state.workflowRecomputeSourceTaskId,
        this.state.workflowRecomputeSourceLayerId,
        this.state.workflowPendingAssetSetId
      ),
      inputText: this.viewModel().getSelectedWorkflowCard()?.input ?? '',
      resultText: workflowSelectedResult(
        this.viewModel().getSelectedWorkflowCard()?.kind ?? '',
        this.viewModel().getSelectedWorkflowCard()?.result ?? '',
        this.state.workflowTimelapseOutputFormat,
        this.state.workflowHdrMergeMode
      ),
      recipe: this.viewModel().recipePresentation(),
      showAssetReview: this.state.workflowPendingAssetSetId !== '' || this.state.workflowRevisionAssetSetId !== '',
      reviewItems: this.viewModel().reviewPresentations(),
      referenceAssetId: this.state.workflowReviewReferenceAssetId,
      groupingSummary: this.state.workflowReviewGroupingSummary,
      canApplyRecommendedGroup: this.viewModel().workflowReviewCanApplyRecommendedGroup(),
      statusMessage: this.state.workflowStatusMessage,
      inFlight: this.state.workflowInFlight,
      primaryLabel: this.primaryLabel(),
      primaryEnabled: this.viewModel().dialogPrimaryEnabled(),
      canReselect: this.canReselect(),
      onReselect: (): void => { void this.controller.reselect(this.bridgeProvider()); },
      onCancel: (): void => this.controller.cancelDialog(this.bridgeProvider()),
      onConfirm: (): void => this.controller.confirmDialog(this.bridgeProvider()),
      onApplyRecommendedGroup: (): void => this.viewModel().applyWorkflowRecommendedGroup(),
      onToggleAsset: (assetId: string): void => this.viewModel().toggleWorkflowReviewAsset(assetId),
      onSetRating: (assetId: string, rating: number): void =>
        this.viewModel().setWorkflowReviewRating(assetId, rating),
      onCycleMilkyWayRole: (assetId: string): void => this.viewModel().cycleWorkflowMilkyWayRole(assetId),
      onChooseReference: (assetId: string): void => this.viewModel().chooseWorkflowReference(assetId),
      onMoveAsset: (assetId: string, direction: number): void => this.viewModel().moveWorkflowReviewAsset(assetId, direction),
      onStandardNumberChange: (id: LumenStandardRecipeNumberId, value: number): void =>
        this.viewModel().applyStandardRecipeNumber(id, value),
      onHdrModeChange: (mode: HdrMergeMode): void => { this.state.workflowHdrMergeMode = mode; },
      onStackIntentChange: (intent: StackIntent): void => this.viewModel().selectWorkflowStackIntent(intent),
      onTimelapseNumberChange: (id: LumenTimelapseRecipeNumberId, value: number): void =>
        this.viewModel().applyTimelapseRecipeNumber(id, value),
      onTimelapseBadFramePolicyChange: (policy: TimelapseBadFramePolicy): void => {
        this.state.workflowTimelapseBadFramePolicy = policy;
      },
      onTimelapseKeyframeSelect: (index: number): void => { this.state.workflowTimelapseSelectedKeyframeIndex = index; },
      onTimelapseGradeChange: (field: LumenTimelapseGradeField, value: number): void =>
        this.viewModel().applyTimelapseGrade(field, value),
      onTimelapseKeyframeAdd: (): void => this.viewModel().addTimelapseKeyframe(),
      onTimelapseKeyframeRemove: (): void => this.viewModel().removeTimelapseKeyframe(
        this.state.workflowTimelapseSelectedKeyframeIndex),
      onTimelapseOutputFormatChange: (format: string): void => {
        this.state.workflowTimelapseOutputFormat = format;
        if (format === 'mp4') this.state.workflowOutputColorProfile = 'sRGB';
      },
      onPanoramaProjectionChange: (projection: PanoramaProjection): void => {
        this.state.workflowPanoramaProjection = projection;
      },
      onPanoramaCropChange: (enabled: boolean): void => { this.state.workflowPanoramaCropToContent = enabled; },
      onPanoramaHorizonChange: (value: number): void => { this.state.workflowPanoramaHorizonDegrees = value; },
      onPanoramaPairMove: (direction: number): void => this.viewModel().movePanoramaPairCursor(direction),
      onPanoramaControlPointAdd: (): void => this.viewModel().addPanoramaControlPoint(),
      onPanoramaControlPointSelect: (direction: number): void => this.viewModel().selectPanoramaControlPoint(direction),
      onPanoramaControlPointRemove: (): void => this.viewModel().removeSelectedPanoramaControlPoint(),
      onPanoramaCoordinateChange: (field: LumenPanoramaCoordinateField, value: number): void =>
        this.viewModel().updatePanoramaControlPoint(field, value),
      onPanoramaPreviewTouch: (reference: boolean, event: TouchEvent): void =>
        this.viewModel().updatePanoramaControlPointFromTouch(reference, event),
      onOutputColorProfileChange: (profile: OutputColorProfile): void => {
        this.state.workflowOutputColorProfile = this.state.selectedWorkflowKind === 'timelapse' &&
          this.state.workflowTimelapseOutputFormat === 'mp4' ? 'sRGB' : profile;
      }
    })
  }
}
