import { LumenEditorDockGroup } from '../components/LumenEditorBottomDock';
import {
  createDefaultLumenGeneralLayerDraft,
  LumenGeneralLayerDraft,
  LumenGeneralLayerMode
} from '../components/LumenGeneralLayerDialog';
import { FeedbackAttachmentUpload, FeedbackType } from '../contracts/LumenContracts';
import { AdjustmentPreset } from '../models/AdjustmentPreset';
import { BatchExportQueue } from '../models/BatchExportContracts';
import { CubeLutDescriptor } from '../models/CubeLut';
import { EditorCanvasInteractiveState } from '../models/EditorCanvasInteractiveState';
import { FontChoice } from '../models/FontContracts';
import { RawProbeResult } from '../models/ImageProbeContracts';
import { ImportedAsset } from '../models/ImportedAsset';
import {
  HdrMergeMode,
  MilkyWayTransientDecision,
  PanoramaControlPoint,
  PanoramaProjection,
  StackBlendMethod,
  StackIntent,
  StackMotionObjectDecision,
  TimelapseBadFrameDecision,
  TimelapseBadFramePolicy,
  TimelapseKeyframe,
  WorkflowAsset,
  WorkflowJob
} from '../models/LandscapeWorkflow';
import { LayerParameterSyncSelection } from '../models/LayerParameterSyncContracts';
import { ProjectMetadata } from '../models/ProjectStorage';
import { RawOutputFormat } from '../models/RawOutputContracts';
import { SelectionCombineMode, SelectionPoint } from '../models/SelectionContracts';
import { SourceFrameBrushSource } from '../models/SourceFrameBrushContracts';
import {
  TemporalCandidateManifest,
  TemporalCandidateManifestItem
} from '../models/TemporalCandidateContracts';
import { TimelapseReviewFrame, TimelapseReviewManifest } from '../models/TimelapseReviewContracts';
import { RemoteAccessSnapshot } from '../services/backend/RemoteAccessMath';
import { FontRepositoryService } from '../services/editor/FontRepositoryService';
import { LayerParameterSyncService } from '../services/editor/LayerParameterSyncService';
import { CanvasExportFormat } from '../services/render/CanvasExportService';
import { OutputColorProfile } from '../services/render/ColorProfileMath';
import { EditorCanvasPreviewPhase } from '../services/render/EditorPreviewCoordinator';
import { defaultTimelapseKeyframes } from '../services/workflow/TimelapseKeyframeMath';
import {
  AdjustmentPreviewEntry,
  EMPTY_IMPORTED_ASSET,
  EMPTY_RAW_RESULT,
  EMPTY_REMOTE_ACCESS_SNAPSHOT
} from './IndexPageContracts';

/**
 * Index 页面状态按业务变化原因分组。
 *
 * 使用 ArkUI V1 的 @Observed 保持字段赋值的响应式语义；页面只持有少量状态对象，
 * 不再把数百个互不相关的 @State 平铺在同一个 struct 中。这里仅保存展示状态，
 * 文件、网络、渲染和持久化副作用仍由各领域控制器负责。
 */

@Observed
export class AppShellState {
  showSettings: boolean = false;
  showFormatCompatibility: boolean = false;
  showContextualFailureDialog: boolean = false;
  contextualFailureTitle: string = '';
  contextualFailureDescription: string = '';
  contextualFailureFeedbackLabel: string = '反馈此问题';
  contextualFailureType: FeedbackType = 'bug';
  showServiceStatusDialog: boolean = false;
  showOnboardingGuide: boolean = false;
  remoteAccessRefreshing: boolean = false;
  remoteAccessGateMessage: string = '';
  remoteAccessState: RemoteAccessSnapshot = EMPTY_REMOTE_ACCESS_SNAPSHOT;
  commerceBusy: boolean = false;
  signedInUserId: string = '';
  identitySessionToken: string = '';
  identitySessionExpiresAt: string = '';
  analyticsCollectionEnabled: boolean = false;
  sessionRecoveredMessage: string = '未恢复会话';
  showLeaveProjectDialog: boolean = false;
  showNewCanvasDialog: boolean = false;
  newCanvasMessage: string = '';
  showCommandPalette: boolean = false;
}

@Observed
export class FeedbackPageState {
  feedbackType: FeedbackType = 'bug';
  feedbackTitleText: string = '';
  feedbackDescriptionText: string = '';
  feedbackContactText: string = '';
  feedbackSubmitMessage: string = '';
  feedbackIncludeDiagnostics: boolean = false;
  feedbackAttachments: FeedbackAttachmentUpload[] = [];
  feedbackAttachmentBusy: boolean = false;
  feedbackPendingCount: number = 0;
  feedbackOutboxBusy: boolean = false;
  showFeedbackDialog: boolean = false;
}

@Observed
export class ExportPageState {
  showExportDialog: boolean = false;
  exportFormat: CanvasExportFormat = 'JPEG';
  exportQuality: number = 95;
  exportTransparentBackground: boolean = false;
  exportKeepMetadata: boolean = true;
  exportColorProfile: OutputColorProfile = 'sRGB';
  exportOutputSharpening: number = 0;
  isExporting: boolean = false;
  exportProgress: number = 0;
  exportProgressMessage: string = '';
  exportCancelRequested: boolean = false;
  showExportDeliveryDialog: boolean = false;
  lastExportPath: string = '';
  lastExportFormat: CanvasExportFormat = 'JPEG';
  lastExportWidth: number = 0;
  lastExportHeight: number = 0;
  lastExportEffectiveBits: number = 8;
  exportDeliveryMessage: string = '';
}

@Observed
export class WorkflowPageState {
  selectedWorkflowKind: string = '';
  workflowJobs: WorkflowJob[] = [];
  workflowWorkbenchJobId: string = '';
  workflowWorkbenchAssets: WorkflowAsset[] = [];
  workflowWorkbenchFeedback: string = '';
  workflowStatusMessage: string = '';
  workflowInFlight: boolean = false;
  workflowDeliveryBusyJobId: string = '';
  workflowPendingAssetSetId: string = '';
  workflowRecomputeSourceTaskId: string = '';
  workflowRecomputeSourceLayerId: string = '';
  workflowRevisionAssetSetId: string = '';
  workflowReviewAssets: WorkflowAsset[] = [];
  workflowReviewReferenceAssetId: string = '';
  workflowReviewRecommendedGroupId: string = '';
  workflowReviewGroupingSummary: string = '';
  showDeepSpaceInfo: boolean = false;
  workflowOutputColorProfile: OutputColorProfile = 'sRGB';
  workflowHdrDeghostStrength: number = 50;
  workflowHdrToneCompression: number = 50;
  workflowHdrMergeMode: HdrMergeMode = 'natural-fusion';
  workflowFocusSmoothing: number = 35;
  workflowStarRadius: number = 2;
  workflowStarStrength: number = 45;
  workflowTimelapseFps: number = 25;
  workflowTimelapseOutputFormat: string = 'mp4';
  workflowTimelapseDeflickerStrength: number = 80;
  workflowTimelapseEndExposureEv: number = 0;
  workflowTimelapseKeyframes: TimelapseKeyframe[] = defaultTimelapseKeyframes(0);
  workflowTimelapseNewKeyframePosition: number = 50;
  workflowTimelapseSelectedKeyframeIndex: number = 0;
  workflowTimelapseStabilizationStrength: number = 100;
  workflowTimelapseLuminanceRoiPercent: number = 60;
  workflowTimelapseBadFramePolicy: TimelapseBadFramePolicy = 'exclude';
  workflowTimelapseBadFrameDecisions: TimelapseBadFrameDecision[] = [];
  workflowStackMethod: StackBlendMethod = 'average';
  workflowStackIntent: StackIntent = 'denoise';
  workflowStackOutlierRejection: number = 60;
  workflowStackMotionSmoothing: number = 100;
  workflowStackFrameExposureSeconds: number = 1;
  workflowStackObjectSensitivity: number = 70;
  workflowStackMotionObjectDecisions: StackMotionObjectDecision[] = [];
  workflowStackTrailGapRepairRadius: number = 1;
  workflowMilkyWayTransientSensitivity: number = 65;
  workflowMilkyWayTransientDecisions: MilkyWayTransientDecision[] = [];
  workflowPanoramaProjection: PanoramaProjection = 'auto';
  workflowPanoramaCropToContent: boolean = true;
  workflowPanoramaHorizonDegrees: number = 0;
  workflowPanoramaControlPoints: PanoramaControlPoint[] = [];
  workflowPanoramaPairCursor: number = 0;
  workflowPanoramaSelectedControlIndex: number = -1;
  showTemporalCandidateDialog: boolean = false;
  temporalCandidateJobId: string = '';
  temporalCandidateManifest: TemporalCandidateManifest | undefined = undefined;
  temporalCandidateDraft: TemporalCandidateManifestItem[] = [];
  temporalCandidateBaseUri: string = '';
  temporalCandidateOverlayUri: string = '';
  temporalCandidateMessage: string = '';
  temporalCandidateBusy: boolean = false;
  showTimelapseReviewDialog: boolean = false;
  timelapseReviewJobId: string = '';
  timelapseReviewManifest: TimelapseReviewManifest | undefined = undefined;
  timelapseReviewDraft: TimelapseReviewFrame[] = [];
  timelapseReviewMessage: string = '';
  timelapseReviewBusy: boolean = false;
}

@Observed
export class RawDevelopmentPageState {
  showRawDevelopmentDialog: boolean = false;
  rawDevelopmentBusy: boolean = false;
  rawDevelopmentMessage: string = '';
  rawDevelopmentProgress: number = 0;
  rawDevelopmentOutputFormat: RawOutputFormat = 'PNG';
  rawDevelopmentExposure: number = 0;
  rawDevelopmentTemperature: number = 6500;
  rawDevelopmentTint: number = 0;
  rawDevelopmentHighlightProtection: number = 40;
  rawDevelopmentPreviewUriValue: string = '';
  rawDevelopmentNeutralPreviewUri: string = '';
  rawDevelopmentPreviewBusy: boolean = false;
  rawDevelopmentPreviewProgress: number = 0;
  rawDevelopmentPreviewShadowClip: number = 0;
  rawDevelopmentPreviewHighlightClip: number = 0;
}

@Observed
export class LayerCreationPageState {
  generalLayerDialogMode: LumenGeneralLayerMode | '' = '';
  generalLayerEditingId: string = '';
  generalLayerBusy: boolean = false;
  generalLayerMessage: string = '';
  generalLayerDraft: LumenGeneralLayerDraft = createDefaultLumenGeneralLayerDraft();
  textLayerFontChoices: FontChoice[] = [FontRepositoryService.defaultChoice()];
  eyedropperActive: boolean = false;
  eyedropperBusy: boolean = false;
  eyedropperSourceMode: string = 'composite';
  eyedropperApplyTarget: string = 'auto';
  eyedropperMessage: string = '';
  eyedropperSampleHex: string = '';
  eyedropperSampleRgba: string = '';
  eyedropperSampleRed: number = 0;
  eyedropperSampleGreen: number = 0;
  eyedropperSampleBlue: number = 0;
  eyedropperSampleAlpha: number = 255;
  eyedropperMarkerVisible: boolean = false;
  eyedropperMarkerX: number = 0;
  eyedropperMarkerY: number = 0;
}

@Observed
export class ProjectPageState {
  importedAsset: ImportedAsset = EMPTY_IMPORTED_ASSET;
  hasImportedAsset: boolean = false;
  hasLocalProject: boolean = false;
  projectSummaries: ProjectMetadata[] = [];
  projectSearchQuery: string = '';
  projectReturnView: string = 'home';
  pendingDeleteProjectId: string = '';
  undoDeleteProjectId: string = '';
  undoDeleteProjectName: string = '';
  recoveryProjectId: string = '';
  recoveryProjectName: string = '';
  recoveryOccurredAt: string = '';
  projectDeleteBusy: boolean = false;
  importMessage: string = '尚未导入文件';
  activeImportAction: string = '';
  importStage: string = '';
  importCanCancel: boolean = false;
  importCanChooseWait: boolean = false;
  importCancelRequested: boolean = false;
  rawProbeResult: RawProbeResult = EMPTY_RAW_RESULT;
  rawProbeMessage: string = '导入素材后可读取照片信息';
  rawProbeRevision: number = 0;
  isEditingLayerName: boolean = false;
  layerNameDraft: string = '';
}

@Observed
export class EditorChromePageState {
  // 默认保持安静，只有导入、保存、错误等需要用户关注的事件才显示状态提示。
  editorStatusMessage: string = '';
  projectSavePhase: 'saved' | 'saving' | 'dirty' | 'failed' = 'saved';
  editorLastPanOffsetX: number = 0;
  editorLastPanOffsetY: number = 0;
  canUndo: boolean = false;
  canRedo: boolean = false;
  activePanInputType: 'touch' | 'stylus' = 'touch';
  viewportWidth: number = 1350;
  viewportHeight: number = 900;
  editorChromeVisible: boolean = true;
  editorInspectorVisible: boolean = true;
  editorHistoryVisible: boolean = false;
  editorDockExpanded: boolean = false;
  editorDockGroup: LumenEditorDockGroup = 'adjust';
  editorAdjustSection: string = 'tone';
  editorHslChannel: string = 'blue';
  editorCurveChannel: string = 'master';
  editorColorGradingZone: string = 'midtones';
  editorAdjustmentUiNonce: number = 0;
  editorAdjustmentNeutralResetRevision: number = -1;
  editorCropLeftPercent: number = 0;
  editorCropTopPercent: number = 0;
  editorCropRightPercent: number = 0;
  editorCropBottomPercent: number = 0;
  editorCropRotationDegrees: number = 0;
  /** 0 表示自由裁切；正数表示拖动边框时锁定的最终像素宽高比。 */
  editorCropAspectRatio: number = 0;
  showShadowClippingWarning: boolean = false;
  showHighlightClippingWarning: boolean = false;
  showAdjustmentPresetDialog: boolean = false;
  adjustmentPresets: AdjustmentPreset[] = [];
  adjustmentPresetName: string = '';
  adjustmentPresetMessage: string = '';
  adjustmentPresetBusy: boolean = false;
  showLutDialog: boolean = false;
  cubeLuts: CubeLutDescriptor[] = [];
  lutMessage: string = '';
  lutBusy: boolean = false;
  showParameterSyncDialog: boolean = false;
  showColorMigrationDialog: boolean = false;
  colorMigrationReference: string = 'DISPLAY_REFERRED';
  colorMigrationMessage: string = '';
  parameterSyncSelection: LayerParameterSyncSelection = LayerParameterSyncService.defaultSelection();
  parameterSyncTargetLayerIds: string[] = [];
  parameterSyncMessage: string = '';
  layerMoveBlockedByStylus: boolean = false;
  desktopInputHintVisible: boolean = false;
}

@Observed
export class SelectionPageState {
  showSelectionBrushDialog: boolean = false;
  selectionBrushTool: string = 'brush';
  selectionCombineMode: SelectionCombineMode = 'replace';
  selectionFeather: number = 0;
  selectionBrushRadius: number = 36;
  selectionBrushHardness: number = 70;
  selectionBrushFlow: number = 80;
  selectionBrushUseSelection: boolean = true;
  selectionBrushRed: number = 255;
  selectionBrushGreen: number = 255;
  selectionBrushBlue: number = 255;
  selectionBrushBusy: boolean = false;
  selectionBrushProgress: number = 0;
  selectionBrushPhase: string = '';
  selectionBrushMessage: string = '';
  selectionBrushImageWidth: number = 900;
  selectionBrushImageHeight: number = 600;
  selectionShapeActive: boolean = false;
  selectionShapeStartX: number = 0;
  selectionShapeStartY: number = 0;
  selectionShapeEndX: number = 0;
  selectionShapeEndY: number = 0;
  selectionPolygonPreviewPoints: SelectionPoint[] = [];
  selectionBrushCursorVisible: boolean = false;
  selectionBrushCursorX: number = 0;
  selectionBrushCursorY: number = 0;
}

@Observed
export class LayerMaskPageState {
  showLayerMaskDialog: boolean = false;
  layerMaskBusy: boolean = false;
  layerMaskMessage: string = '';
  layerMaskCombineMode: string = 'replace';
  hasCopiedLayerMask: boolean = false;
  layerMaskPaintMode: string = 'erase';
  layerMaskBrushRadius: number = 42;
  layerMaskBrushHardness: number = 65;
  layerMaskBrushFlow: number = 65;
  layerMaskGradientMode: string = '';
  layerMaskGradientActive: boolean = false;
  layerMaskGradientStartX: number = 0.5;
  layerMaskGradientStartY: number = 0;
  layerMaskGradientEndX: number = 0.5;
  layerMaskGradientEndY: number = 1;
  layerMaskGradientHardness: number = 25;
  layerMaskOverlayVisible: boolean = true;
  layerMaskLuminanceMinimum: number = 80;
  layerMaskLuminanceMaximum: number = 255;
  layerMaskLuminanceFeather: number = 24;
  layerMaskTargetRed: number = 80;
  layerMaskTargetGreen: number = 130;
  layerMaskTargetBlue: number = 210;
  layerMaskColorTolerance: number = 70;
  layerMaskColorFeather: number = 45;
  layerMaskSemanticProgress: number = 0;
  layerMaskSkySensitivity: number = 55;
  layerMaskSkyFeather: number = 6;
  layerMaskSkyEdgeProtection: number = 68;
  layerMaskStarSensitivity: number = 58;
  layerMaskStarRadius: number = 2.5;
  layerMaskStarMinimumBrightness: number = 72;
}

@Observed
export class LocalRepairPageState {
  showLocalRepairDialog: boolean = false;
  localRepairBusy: boolean = false;
  localRepairMessage: string = '';
  localRepairMode: string = 'heal';
  localRepairPickingSource: boolean = false;
  localRepairSourceReady: boolean = false;
  localRepairSourceX: number = 0;
  localRepairSourceY: number = 0;
  localRepairImageWidth: number = 900;
  localRepairImageHeight: number = 600;
  localRepairBrushRadius: number = 36;
  localRepairBrushHardness: number = 65;
  localRepairBrushOpacity: number = 90;
  localRepairProgress: number = 0;
  localRepairPhase: string = '';
  localRepairCursorVisible: boolean = false;
  localRepairCursorX: number = 0;
  localRepairCursorY: number = 0;
}

@Observed
export class SourceFrameBrushPageState {
  showSourceFrameBrushDialog: boolean = false;
  sourceFrameBrushSources: SourceFrameBrushSource[] = [];
  sourceFrameBrushSelectedAssetId: string = '';
  sourceFrameBrushStagedUri: string = '';
  sourceFrameBrushImageWidth: number = 900;
  sourceFrameBrushImageHeight: number = 600;
  sourceFrameBrushRadius: number = 42;
  sourceFrameBrushHardness: number = 70;
  sourceFrameBrushFlow: number = 85;
  sourceFrameBrushUseSelection: boolean = true;
  sourceFrameBrushBusy: boolean = false;
  sourceFrameBrushProgress: number = 0;
  sourceFrameBrushPhase: string = '';
  sourceFrameBrushMessage: string = '';
  sourceFrameBrushCursorVisible: boolean = false;
  sourceFrameBrushCursorX: number = 0;
  sourceFrameBrushCursorY: number = 0;
  sourceFrameBrushStrokeCount: number = 0;
}

@Observed
export class BatchExportPageState {
  showBatchExportDialog: boolean = false;
  batchExportBusy: boolean = false;
  batchExportRunningQueueId: string = '';
  batchExportMessage: string = '';
  batchExportSelectedProjectIds: string[] = [];
  batchExportQueues: BatchExportQueue[] = [];
  batchExportFormat: CanvasExportFormat = 'JPEG';
  batchExportQuality: number = 95;
}

@Observed
export class EditorPreviewPageState {
  previewUnadjustedColor: boolean = false;
  // 高频滑轨只写入这一组轻量展示状态。正式 EditorSession、历史和磁盘保存均在松手后提交，
  // 避免每个触控采样重建整份项目文档并反向牵制受控 Slider。
  interactiveAdjustmentActive: boolean = false;
  interactiveAdjustmentSettling: boolean = false;
  interactiveAdjustmentLayerId: string = '';
  interactiveAdjustmentControlId: string = '';
  interactiveAdjustmentBaseValue: number = 0;
  interactiveAdjustmentValue: number = 0;
  canvasInteractiveState: EditorCanvasInteractiveState = new EditorCanvasInteractiveState();
  adjustmentPreviews: AdjustmentPreviewEntry[] = [];
  canvasCompositePreviewUri: string = '';
  canvasCompositePreviewStale: boolean = true;
  canvasPreviewPhase: EditorCanvasPreviewPhase = 'idle';
  canvasPreviewMessage: string = '';
  histogramBins: number[] = [];
  histogramRedBins: number[] = [];
  histogramGreenBins: number[] = [];
  histogramBlueBins: number[] = [];
  histogramRedMean: number = 0;
  histogramGreenMean: number = 0;
  histogramBlueMean: number = 0;
  histogramBusy: boolean = false;
  histogramShadowClipping: number = 0;
  histogramHighlightClipping: number = 0;
  histogramShadowWarningUri: string = '';
  histogramHighlightWarningUri: string = '';
}
