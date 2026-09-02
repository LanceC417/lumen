import { LumenGlobalDialogId } from '../components/LumenGlobalDialogHost';
import {
  AppShellState,
  BatchExportPageState,
  EditorChromePageState,
  ExportPageState,
  FeedbackPageState,
  LayerCreationPageState,
  LayerMaskPageState,
  LocalRepairPageState,
  ProjectPageState,
  RawDevelopmentPageState,
  SelectionPageState,
  SourceFrameBrushPageState,
  WorkflowPageState
} from './IndexPageState';

/** 全局弹层优先级与快捷键阻断规则的只读投影。 */
export class AppDialogPageViewModel {
  static dismissEditorTools(shell: AppShellState, chrome: EditorChromePageState,
    mask: LayerMaskPageState, repair: LocalRepairPageState, sourceFrame: SourceFrameBrushPageState,
    selection: SelectionPageState): void {
    shell.showCommandPalette = false;
    if (!chrome.adjustmentPresetBusy) chrome.showAdjustmentPresetDialog = false;
    if (!chrome.lutBusy) chrome.showLutDialog = false;
    chrome.showColorMigrationDialog = false;
    chrome.showParameterSyncDialog = false;
    if (!mask.layerMaskBusy) mask.showLayerMaskDialog = false;
    if (!repair.localRepairBusy) repair.showLocalRepairDialog = false;
    if (!sourceFrame.sourceFrameBrushBusy) sourceFrame.showSourceFrameBrushDialog = false;
    if (!selection.selectionBrushBusy) selection.showSelectionBrushDialog = false;
  }

  static shortcutBlocked(shell: AppShellState, feedback: FeedbackPageState, raw: RawDevelopmentPageState,
    project: ProjectPageState, workflow: WorkflowPageState, layerCreation: LayerCreationPageState,
    exportState: ExportPageState, chrome: EditorChromePageState, mask: LayerMaskPageState,
    repair: LocalRepairPageState, sourceFrame: SourceFrameBrushPageState, batch: BatchExportPageState,
    selection: SelectionPageState): boolean {
    return feedback.showFeedbackDialog || shell.showContextualFailureDialog || shell.showServiceStatusDialog ||
      shell.showNewCanvasDialog || raw.showRawDevelopmentDialog || shell.showLeaveProjectDialog ||
      project.pendingDeleteProjectId !== '' || workflow.selectedWorkflowKind !== '' || workflow.workflowWorkbenchJobId !== '' || workflow.showDeepSpaceInfo ||
      layerCreation.generalLayerDialogMode !== '' || exportState.showExportDialog ||
      exportState.showExportDeliveryDialog || chrome.showAdjustmentPresetDialog || mask.showLayerMaskDialog ||
      repair.showLocalRepairDialog || sourceFrame.showSourceFrameBrushDialog || batch.showBatchExportDialog ||
      chrome.showLutDialog || chrome.showParameterSyncDialog || selection.showSelectionBrushDialog ||
      chrome.showColorMigrationDialog ||
      workflow.showTemporalCandidateDialog || workflow.showTimelapseReviewDialog || shell.showOnboardingGuide ||
      shell.showCommandPalette || project.isEditingLayerName;
  }

  static active(shell: AppShellState, feedback: FeedbackPageState, batch: BatchExportPageState,
    sourceFrame: SourceFrameBrushPageState, repair: LocalRepairPageState, mask: LayerMaskPageState,
    selection: SelectionPageState, chrome: EditorChromePageState, exportState: ExportPageState,
    layerCreation: LayerCreationPageState, workflow: WorkflowPageState,
    raw: RawDevelopmentPageState): LumenGlobalDialogId {
    if (feedback.showFeedbackDialog) return 'feedback';
    if (shell.showContextualFailureDialog) return 'contextual-failure';
    if (shell.showOnboardingGuide) return 'onboarding';
    if (shell.showServiceStatusDialog) return 'service-status';
    if (batch.showBatchExportDialog) return 'batch-export';
    if (sourceFrame.showSourceFrameBrushDialog) return 'source-frame-brush';
    if (repair.showLocalRepairDialog) return 'local-repair';
    if (selection.showSelectionBrushDialog) return 'selection-brush';
    if (chrome.showParameterSyncDialog) return 'parameter-sync';
    if (chrome.showColorMigrationDialog) return 'color-migration';
    if (chrome.showLutDialog) return 'lut-library';
    if (chrome.showAdjustmentPresetDialog) return 'adjustment-preset';
    if (layerCreation.generalLayerDialogMode !== '') return 'general-layer';
    if (workflow.showTimelapseReviewDialog) return 'timelapse-review';
    if (workflow.showTemporalCandidateDialog) return 'temporal-candidate';
    if (workflow.showDeepSpaceInfo) return 'deep-space-info';
    if (workflow.selectedWorkflowKind !== '') return 'workflow-start';
    if (workflow.workflowWorkbenchJobId !== '') return 'workflow-run';
    if (shell.showLeaveProjectDialog) return 'leave-project';
    if (raw.showRawDevelopmentDialog) return 'raw-development';
    if (shell.showNewCanvasDialog) return 'new-canvas';
    return 'none';
  }
}
