import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { LumenIcon } from '../components/LumenIcon';
import { OnboardingGuide } from '../components/OnboardingGuide';
import { common } from '@kit.AbilityKit';
import { picker } from '@kit.CoreFileKit';
import {
  FeedbackAttachmentUpload,
  FeedbackCreateRequest,
  FeedbackCreateResponse,
  FeedbackType
} from '../contracts/LumenContracts';
import { deviceInfo } from '@kit.BasicServicesKit';
import { KeyCode } from '@kit.InputKit';
import {
  ColorGradingAdjustments,
  ColorGradingZoneAdjustment,
  EditorLayer,
  EditorSession,
  HslAdjustments,
  HslChannelAdjustment,
  LayerAdjustments,
  RgbCurveAdjustments,
  ToneCurvePoint
} from '../models/EditorSession';
import { ImportedAsset } from '../models/ImportedAsset';
import { AdjustmentPreset } from '../models/AdjustmentPreset';
import {
  BrownConradyCorrection,
  GeometryTransformParameters,
  LateralChromaticAberrationCorrection,
  NormalizedGeometryTransformParameters,
  VignetteCorrection
} from '../models/GeometryContracts';
import {
  LayerMaskDescriptor,
  MaskCombineMode,
  MaskBrushPoint,
  MaskBrushStroke,
  MaskSize,
  RasterMaskError,
  SemanticMaskProgress,
  SkyMaskSpec,
  StarMaskSpec
} from '../models/LayerMaskContracts';
import { CubeLutDescriptor, LayerLutSettings } from '../models/CubeLut';
import {
  LayerParameterSyncOptions,
  LayerParameterSyncSelection
} from '../models/LayerParameterSyncContracts';
import {
  PixelBrushColor,
  PixelBrushError,
  PixelBrushPoint,
  PixelBrushStroke
} from '../models/PixelBrushContracts';
import {
  SourceFrameAlignmentManifest,
  SourceFrameBrushError,
  SourceFrameBrushProgress,
  SourceFrameBrushSource
} from '../models/SourceFrameBrushContracts';
import {
  SelectionCombineMode,
  SelectionDescriptor,
  SelectionError,
  SelectionPoint
} from '../models/SelectionContracts';
import { RawExifItem, RawProbeResult } from '../models/ImageProbeContracts';
import {
  BatchExportItem,
  BatchExportProgressUpdate,
  BatchExportQueue
} from '../models/BatchExportContracts';
import { BackendService } from '../services/backend/BackendService';
import { AnalyticsOutboxService, AnalyticsTrackInput } from '../services/backend/AnalyticsOutboxService';
import {
  AnalyticsEventName,
  AnalyticsEventSource,
  AnalyticsEventStage,
  AnalyticsFailureCategory,
  AnalyticsMediaFormat,
  AnalyticsOutputKind,
  AnalyticsPropertyValue
} from '../services/backend/AnalyticsEventMath';
import { FeatureGateService } from '../services/backend/FeatureGateService';
import {
  effectiveNow,
  FeatureGateDecision,
  isEntitlementCurrent,
  planLabel,
  RemoteAccessSnapshot,
  RemoteAccessSource
} from '../services/backend/RemoteAccessMath';
import { RemoteAccessService } from '../services/backend/RemoteAccessService';
import { EditorSessionService } from '../services/editor/EditorSessionService';
import {
  DesktopAxisMotion,
  resolveDesktopAxisMotion,
  zoomDesktopViewportAroundPointer
} from '../services/editor/DesktopInputMath';
import { LayerAlignment, LayerDistribution } from '../services/editor/LayerLayoutMath';
import { findVisibleClippingBaseIndex } from '../services/editor/LayerClippingMath';
import {
  ADJUSTMENT_LAYER_TYPE,
  buildLayerHierarchy,
  collectEffectivelyVisibleLayerIndexes,
  GROUP_LAYER_TYPE,
  LayerTreeNode
} from '../services/editor/LayerStructureMath';
import { AdjustmentPresetRepositoryService } from '../services/editor/AdjustmentPresetRepositoryService';
import { GeneralLayerService } from '../services/editor/GeneralLayerService';
import { ColorSamplerService } from '../services/editor/ColorSamplerService';
import {
  canvasPointToLayerNormalized,
  EyedropperColorSample
} from '../services/editor/EyedropperMath';
import {
  FontChoice,
  FontChoiceSource,
  FontRepositoryService
} from '../services/editor/FontRepositoryService';
import {
  LocalRepairDocumentCancelToken,
  LocalRepairDocumentError,
  LocalRepairDocumentProbe,
  LocalRepairDocumentProgress,
  LocalRepairDocumentService
} from '../services/editor/LocalRepairDocumentService';
import { LocalRepairPointInput } from '../services/editor/LocalRepairMath';
import {
  RasterMaskService,
  SemanticMaskCancelToken
} from '../services/editor/RasterMaskService';
import { CubeLutRepositoryService } from '../services/editor/CubeLutRepositoryService';
import { LayerParameterSyncService } from '../services/editor/LayerParameterSyncService';
import {
  PixelBrushDocumentCancelToken,
  PixelBrushDocumentProgress,
  PixelBrushDocumentService
} from '../services/editor/PixelBrushDocumentService';
import { SelectionService, SelectionTargetInput } from '../services/editor/SelectionService';
import { FeedbackAttachmentService } from '../services/feedback/FeedbackAttachmentService';
import { FeedbackOutboxService } from '../services/feedback/FeedbackOutboxService';
import { ImportService } from '../services/import/ImportService';
import { ClipboardImageImportService } from '../services/import/ClipboardImageImportService';
import { ExternalImportReceipt, ExternalImportService } from '../services/import/ExternalImportService';
import { LUMEN_EXTERNAL_IMPORT_EVENT } from '../services/import/ExternalImportMath';
import { ContinuationService } from '../services/continuation/ContinuationService';
import { LUMEN_CONTINUATION_EVENT } from '../services/continuation/ContinuationMath';
import { OnboardingService } from '../services/onboarding/OnboardingService';
import { ProjectMetadata } from '../models/ProjectStorage';
import { ProjectHistoryState } from '../models/ProjectHistory';
import {
  AssetSet,
  HdrMergeMode,
  LandscapeWorkflowKind,
  MilkyWayTransientDecision,
  PanoramaControlPoint,
  PanoramaProjection,
  StackBlendMethod,
  StackIntent,
  StackMotionObjectDecision,
  TimelapseBadFrameDecision,
  TimelapseBadFramePolicy,
  TimelapseKeyframe,
  WorkflowJob,
  WorkflowOutputArtifact,
  WorkflowAsset,
  WorkflowParameters,
  WorkflowTask,
  WorkflowTaskJobBundle
} from '../models/LandscapeWorkflow';
import {
  TemporalCandidateManifest,
  TemporalCandidateManifestAction,
  TemporalCandidateManifestItem
} from '../models/TemporalCandidateContracts';
import {
  TimelapseReviewBrightnessPoint,
  TimelapseReviewFrame,
  TimelapseReviewManifest
} from '../models/TimelapseReviewContracts';
import { ProjectHistoryRepositoryService } from '../services/project/ProjectHistoryRepositoryService';
import { ProjectRepositoryService } from '../services/project/ProjectRepositoryService';
import { ProjectWorkflowLifecycleService } from '../services/project/ProjectWorkflowLifecycleService';
import { RawProbeService } from '../services/raw/RawProbeService';
import {
  RawDevelopmentCancelToken,
  RawDevelopmentProgress,
  RawDevelopmentResult,
  RawOutputFormat
} from '../services/raw/RawDevelopmentContracts';
import { RawDevelopmentService } from '../services/raw/RawDevelopmentService';
import {
  RawPreviewError,
  RawPreviewResult,
  RawPreviewToken
} from '../services/raw/RawPreviewContracts';
import { RawPreviewService } from '../services/raw/RawPreviewService';
import { BlankLayerService } from '../services/render/BlankLayerService';
import { GeometryPipelineService } from '../services/render/GeometryPipelineService';
import { BatchExportService } from '../services/render/BatchExportService';
import { ShapeRasterSpec, TextRasterSpec } from '../services/render/RasterLayerService';
import {
  CanvasExportFormat,
  CanvasExportProgress,
  CanvasExportResult,
  CanvasExportService,
  CanvasExportSettings,
  ExportDeliveryService
} from '../services/render/CanvasExportService';
import { normalizeOutputColorProfile, OutputColorProfile } from '../services/render/ColorProfileMath';
import {
  AdjustmentPreviewError,
  AdjustmentPreviewResult,
  AdjustmentPreviewService,
  AdjustmentPreviewToken
} from '../services/render/AdjustmentPreviewService';
import { AdjustmentPipelineService } from '../services/render/AdjustmentPipelineService';
import {
  CanvasCompositePreviewError,
  CanvasCompositePreviewResult,
  CanvasCompositePreviewService,
  CanvasCompositePreviewToken
} from '../services/render/CanvasCompositePreviewService';
import { AssetSetRepositoryService } from '../services/workflow/AssetSetRepositoryService';
import { WorkflowCatalogService } from '../services/workflow/WorkflowCatalogService';
import { WorkflowExecutionService } from '../services/workflow/WorkflowExecutionService';
import { WorkflowJobService } from '../services/workflow/WorkflowJobService';
import { TemporalCandidateDecisionService } from '../services/workflow/TemporalCandidateDecisionService';
import { WorkflowResultDeliveryService } from '../services/workflow/WorkflowResultDeliveryService';
import { WorkflowEditableResultService } from '../services/workflow/WorkflowEditableResultService';
import {
  SourceFrameBrushCancelToken,
  SourceFrameBrushDocumentService
} from '../services/workflow/SourceFrameBrushDocumentService';
import {
  WorkflowManualTakeoverResult,
  WorkflowManualTakeoverService
} from '../services/workflow/WorkflowManualTakeoverService';
import { WorkflowManualTakeoverPlan } from '../services/workflow/WorkflowManualTakeoverRules';
import { WorkflowArtifactDeliveryService } from '../services/workflow/WorkflowArtifactDeliveryService';
import { TimelapseVideoDeliveryService } from '../services/workflow/TimelapseVideoDeliveryService';
import { TimelapseSequenceDeliveryService } from '../services/workflow/TimelapseSequenceDeliveryService';
import { TimelapseReviewService } from '../services/workflow/TimelapseReviewService';
import {
  copyTimelapseKeyframes,
  defaultTimelapseKeyframes,
  interpolateTimelapseKeyframe,
  normalizeTimelapseKeyframes
} from '../services/workflow/TimelapseKeyframeMath';

const EMPTY_IMPORTED_ASSET: ImportedAsset = {
  source: '文件',
  uri: '',
  fileName: '',
  extension: '',
  isRawCandidate: false,
  sizeText: '',
  sizeBytes: 0,
  modifiedTimeText: '',
  isOriginalPhoto: false
};

const EMPTY_RAW_RESULT: RawProbeResult = {
  status: '尚未读取照片信息',
  imageInfo: '尚未读取',
  previewStatus: '尚未读取',
  exifItems: []
};

const APP_VERSION = '0.1.0';
const MAX_EDITOR_HISTORY_STEPS = 24;
const EMPTY_REMOTE_ACCESS_SNAPSHOT: RemoteAccessSnapshot = {
  deviceId: '',
  configured: false,
  status: 'unconfigured',
  configSource: 'none',
  entitlementSource: 'none',
  configReceivedAt: '',
  entitlementReceivedAt: '',
  lastRefreshAt: '',
  latestObservedAt: new Date(0).toISOString(),
  message: '服务状态尚未读取'
};

interface FeedbackTypeOption {
  value: FeedbackType;
  label: string;
}

interface WorkflowCardDefinition {
  kind: string;
  title: string;
  input: string;
  result: string;
  icon: string;
}

interface AdjustmentPreviewEntry {
  layerId: string;
  sourceUri: string;
  uri: string;
  version: number;
}

interface LayerDisplayItem {
  layer: EditorLayer;
  depth: number;
}

interface LayerMaskClipboardEntry {
  descriptor: LayerMaskDescriptor;
  enabled: boolean;
  inverted: boolean;
  density: number;
}

interface AnalyticsCodedError extends Error {
  code?: string;
}

const FEEDBACK_TYPE_OPTIONS: FeedbackTypeOption[] = [
  { value: 'bug', label: '问题' },
  { value: 'suggestion', label: '产品建议' },
  { value: 'rawCompatibility', label: 'RAW 兼容' },
  { value: 'importExport', label: '导入导出' },
  { value: 'subscription', label: '订阅' },
  { value: 'crash', label: '崩溃' },
  { value: 'other', label: '其他' }
];

const WORKFLOW_CARDS: WorkflowCardDefinition[] = [
  { kind: 'single-raw', title: '单张风光 RAW', input: '1 张相机或手机 RAW', result: '非破坏显影项目', icon: 'folder' },
  { kind: 'hdr', title: 'HDR / 曝光融合', input: '2–9 张包围曝光', result: '自然高动态结果', icon: 'slider' },
  { kind: 'focus-stack', title: '景深合成', input: '2–200 张焦点序列', result: '全景深合成', icon: 'layers' },
  { kind: 'stack', title: '降噪 / 长曝光 / 轨迹', input: '2–500 张同机位照片', result: '堆栈合成', icon: 'copy' },
  { kind: 'panorama', title: '全景拼接', input: '2–100 张重叠照片', result: '宽幅全景', icon: 'move' },
  { kind: 'milky-way-star-reduction', title: '银河堆栈与缩星', input: '1–100 张星野照片', result: '对齐降噪并保护背景缩星', icon: 'magic' },
  { kind: 'timelapse', title: '延时摄影', input: '2–500 张连续序列', result: 'H.264 视频或去闪序列', icon: 'redo' },
  { kind: 'deep-space-info', title: '深空摄影', input: 'Light / Dark / Flat / Bias', result: '查看专业路线说明', icon: 'help' }
];

@Entry
@Component
struct Index {
  // 跟随系统深浅色：由 EntryAbility 写入 AppStorage，@StorageProp 自动同步，无需页面手动读取。
  @StorageProp('lumenIsDarkMode') private isDarkMode: boolean = false;
  @State private currentView: string = 'home';
  @State private editorSession: EditorSession = EditorSessionService.createBlankSession();
  @State private editorStatusMessage: string = '编辑器已就绪';
  @State private editorLastPanOffsetX: number = 0;
  @State private editorLastPanOffsetY: number = 0;
  @State private feedbackType: FeedbackType = 'bug';
  @State private feedbackTitleText: string = '';
  @State private feedbackDescriptionText: string = '';
  @State private feedbackContactText: string = '';
  @State private feedbackSubmitMessage: string = '';
  @State private feedbackIncludeDiagnostics: boolean = false;
  @State private feedbackAttachments: FeedbackAttachmentUpload[] = [];
  @State private feedbackAttachmentBusy: boolean = false;
  @State private feedbackPendingCount: number = 0;
  @State private feedbackOutboxBusy: boolean = false;
  @State private showContextualFailureDialog: boolean = false;
  @State private contextualFailureTitle: string = '';
  @State private contextualFailureDescription: string = '';
  @State private contextualFailureFeedbackLabel: string = '反馈此问题';
  @State private contextualFailureType: FeedbackType = 'bug';
  @State private showServiceStatusDialog: boolean = false;
  @State private showOnboardingGuide: boolean = false;
  @State private remoteAccessRefreshing: boolean = false;
  @State private remoteAccessGateMessage: string = '';
  @State private remoteAccessState: RemoteAccessSnapshot = EMPTY_REMOTE_ACCESS_SNAPSHOT;
  @State private analyticsCollectionEnabled: boolean = false;
  @State private sessionRecoveredMessage: string = '未恢复会话';
  @State private showExportDialog: boolean = false;
  @State private exportFormat: CanvasExportFormat = 'JPEG';
  @State private exportQuality: number = 95;
  @State private exportTransparentBackground: boolean = false;
  @State private exportKeepMetadata: boolean = true;
  @State private exportColorProfile: OutputColorProfile = 'sRGB';
  @State private exportWidthText: string = '0';
  @State private exportHeightText: string = '0';
  @State private exportOutputSharpening: number = 0;
  @State private isExporting: boolean = false;
  @State private showExportDeliveryDialog: boolean = false;
  @State private lastExportPath: string = '';
  @State private lastExportFormat: CanvasExportFormat = 'JPEG';
  @State private exportDeliveryMessage: string = '';
  @State private exportDeliveryBusy: boolean = false;
  @State private exportDeliveryFailed: boolean = false;
  @State private selectedWorkflowKind: string = '';
  @State private workflowJobs: WorkflowJob[] = [];
  @State private workflowStatusMessage: string = '';
  @State private workflowInFlight: boolean = false;
  @State private workflowDeliveryBusyJobId: string = '';
  @State private workflowPendingAssetSetId: string = '';
  @State private workflowRecomputeSourceTaskId: string = '';
  @State private workflowRecomputeSourceLayerId: string = '';
  @State private workflowRevisionAssetSetId: string = '';
  @State private workflowReviewAssets: WorkflowAsset[] = [];
  @State private workflowReviewReferenceAssetId: string = '';
  @State private workflowReviewRecommendedGroupId: string = '';
  @State private workflowReviewGroupingSummary: string = '';
  @State private showDeepSpaceInfo: boolean = false;
  @State private workflowRecipeExpanded: boolean = true;
  @State private workflowOutputColorProfile: OutputColorProfile = 'sRGB';
  @State private workflowHdrDeghostStrength: number = 50;
  @State private workflowHdrToneCompression: number = 50;
  @State private workflowHdrMergeMode: HdrMergeMode = 'natural-fusion';
  @State private workflowFocusSmoothing: number = 35;
  @State private workflowStarRadius: number = 2;
  @State private workflowStarStrength: number = 45;
  @State private workflowTimelapseFps: number = 25;
  @State private workflowTimelapseOutputFormat: string = 'mp4';
  @State private workflowTimelapseDeflickerStrength: number = 80;
  @State private workflowTimelapseEndExposureEv: number = 0;
  @State private workflowTimelapseKeyframes: TimelapseKeyframe[] = defaultTimelapseKeyframes(0);
  @State private workflowTimelapseNewKeyframePosition: number = 50;
  @State private workflowTimelapseSelectedKeyframeIndex: number = 0;
  @State private workflowTimelapseStabilizationStrength: number = 100;
  @State private workflowTimelapseLuminanceRoiPercent: number = 60;
  @State private workflowTimelapseBadFramePolicy: TimelapseBadFramePolicy = 'exclude';
  @State private workflowTimelapseBadFrameDecisions: TimelapseBadFrameDecision[] = [];
  @State private workflowTimelapseGradeAdvancedExpanded: boolean = false;
  @State private workflowStackMethod: StackBlendMethod = 'average';
  @State private workflowStackIntent: StackIntent = 'denoise';
  @State private workflowStackOutlierRejection: number = 60;
  @State private workflowStackMotionSmoothing: number = 100;
  @State private workflowStackFrameExposureSeconds: number = 1;
  @State private workflowStackObjectSensitivity: number = 70;
  @State private workflowStackMotionObjectDecisions: StackMotionObjectDecision[] = [];
  @State private workflowStackTrailGapRepairRadius: number = 1;
  @State private workflowMilkyWayTransientSensitivity: number = 65;
  @State private workflowMilkyWayTransientDecisions: MilkyWayTransientDecision[] = [];
  @State private workflowPanoramaProjection: PanoramaProjection = 'auto';
  @State private workflowPanoramaCropToContent: boolean = true;
  @State private workflowPanoramaHorizonDegrees: number = 0;
  @State private workflowPanoramaControlPoints: PanoramaControlPoint[] = [];
  @State private workflowPanoramaPairCursor: number = 0;
  @State private workflowPanoramaSelectedControlIndex: number = -1;
  @State private workflowPanoramaPrecisionExpanded: boolean = false;
  @State private showTemporalCandidateDialog: boolean = false;
  @State private temporalCandidateJobId: string = '';
  @State private temporalCandidateManifest: TemporalCandidateManifest | undefined = undefined;
  @State private temporalCandidateDraft: TemporalCandidateManifestItem[] = [];
  @State private temporalCandidateBaseUri: string = '';
  @State private temporalCandidateOverlayUri: string = '';
  @State private temporalCandidateMessage: string = '';
  @State private temporalCandidateBusy: boolean = false;
  @State private showTimelapseReviewDialog: boolean = false;
  @State private timelapseReviewJobId: string = '';
  @State private timelapseReviewManifest: TimelapseReviewManifest | undefined = undefined;
  @State private timelapseReviewDraft: TimelapseReviewFrame[] = [];
  @State private timelapseReviewMessage: string = '';
  @State private timelapseReviewBusy: boolean = false;
  @State private showFeedbackDialog: boolean = false;
  @State private showLeaveProjectDialog: boolean = false;
  @State private showNewCanvasDialog: boolean = false;
  @State private newCanvasWidth: number = 6000;
  @State private newCanvasHeight: number = 4000;
  @State private newCanvasProfile: string = 'sRGB';
  @State private newCanvasMessage: string = '';
  @State private showRawDevelopmentDialog: boolean = false;
  @State private rawDevelopmentBusy: boolean = false;
  @State private rawDevelopmentMessage: string = '';
  @State private rawDevelopmentProgress: number = 0;
  @State private rawDevelopmentOutputFormat: RawOutputFormat = 'PNG';
  @State private rawDevelopmentExposure: number = 0;
  @State private rawDevelopmentTemperature: number = 6500;
  @State private rawDevelopmentTint: number = 0;
  @State private rawDevelopmentHighlightProtection: number = 40;
  @State private rawDevelopmentPreviewOriginal: boolean = false;
  @State private rawDevelopmentPreviewUriValue: string = '';
  @State private rawDevelopmentNeutralPreviewUri: string = '';
  @State private rawDevelopmentPreviewBusy: boolean = false;
  @State private rawDevelopmentPreviewProgress: number = 0;
  @State private rawDevelopmentPreviewShadowClip: number = 0;
  @State private rawDevelopmentPreviewHighlightClip: number = 0;
  private rawDevelopmentSourceUri: string = '';
  private rawDevelopmentSourceFileName: string = '';
  private rawDevelopmentCancelToken: RawDevelopmentCancelToken | undefined = undefined;
  private rawDevelopmentPreviewTimer: number = -1;
  private rawDevelopmentPreviewVersion: number = 0;
  private rawDevelopmentPreviewToken: RawPreviewToken | undefined = undefined;
  @State private generalLayerDialogMode: string = '';
  @State private generalLayerEditingId: string = '';
  @State private generalLayerBusy: boolean = false;
  @State private generalLayerMessage: string = '';
  @State private textLayerContent: string = '文字';
  @State private textLayerFontSize: number = 64;
  @State private textLayerColor: string = '#FFFFFF';
  @State private textLayerFontFamily: string = 'HarmonyOS Sans';
  @State private textLayerFontUri: string = '';
  @State private textLayerFontSource: FontChoiceSource = 'default';
  @State private textLayerFontChoices: FontChoice[] = [FontRepositoryService.defaultChoice()];
  @State private textLayerFontImportBusy: boolean = false;
  @State private textLayerFontWeight: string = 'regular';
  @State private textLayerAlignment: string = 'left';
  @State private textLayerLetterSpacing: number = 0;
  @State private textLayerLineHeight: number = 1.35;
  @State private textLayerShadowEnabled: boolean = false;
  @State private textLayerShadowColor: string = '#80000000';
  @State private textLayerShadowBlur: number = 8;
  @State private textLayerShadowOffsetX: number = 4;
  @State private textLayerShadowOffsetY: number = 4;
  @State private shapeLayerType: string = 'rectangle';
  @State private shapeLayerFillColor: string = '#2C8CFF';
  @State private shapeLayerStrokeColor: string = '#FFFFFF';
  @State private shapeLayerStrokeWidth: number = 0;
  @State private shapeLayerWidth: number = 640;
  @State private shapeLayerHeight: number = 360;
  @State private eyedropperActive: boolean = false;
  @State private eyedropperBusy: boolean = false;
  @State private eyedropperSourceMode: string = 'composite';
  @State private eyedropperApplyTarget: string = 'auto';
  @State private eyedropperMessage: string = '';
  @State private eyedropperSampleHex: string = '';
  @State private eyedropperSampleRgba: string = '';
  @State private eyedropperSampleRed: number = 0;
  @State private eyedropperSampleGreen: number = 0;
  @State private eyedropperSampleBlue: number = 0;
  @State private eyedropperSampleAlpha: number = 255;
  @State private eyedropperMarkerVisible: boolean = false;
  @State private eyedropperMarkerX: number = 0;
  @State private eyedropperMarkerY: number = 0;
  @State private swipedLayerId: string = '';
  @State private canUndo: boolean = false;
  @State private canRedo: boolean = false;
  private editorHistory: EditorSession[] = [];
  private editorHistoryCursor = -1;
  @State private importedAsset: ImportedAsset = EMPTY_IMPORTED_ASSET;
  @State private hasImportedAsset: boolean = false;
  @State private hasLocalProject: boolean = false;
  @State private projectSummaries: ProjectMetadata[] = [];
  @State private projectSearchQuery: string = '';
  @State private pendingDeleteProjectId: string = '';
  @State private projectDeleteBusy: boolean = false;
  @State private importMessage: string = '尚未导入文件';
  @State private activeImportAction: string = '';
  @State private rawProbeResult: RawProbeResult = EMPTY_RAW_RESULT;
  @State private rawProbeMessage: string = '导入素材后可读取照片信息';
  @State private rawProbeRevision: number = 0;
  @State private isEditingLayerName: boolean = false;
  @State private layerNameDraft: string = '';
  @State private activePanInputType: 'touch' | 'stylus' = 'touch';
  @State private viewportWidth: number = 1350;
  @State private viewportHeight: number = 900;
  @State private editorChromeVisible: boolean = false;
  @State private editorInspectorVisible: boolean = true;
  @State private editorDockExpanded: boolean = false;
  @State private editorDockGroup: string = 'organize';
  @State private editorAdjustSection: string = 'tone';
  @State private editorHslChannel: string = 'blue';
  @State private editorCurveChannel: string = 'master';
  @State private editorColorGradingZone: string = 'midtones';
  @State private showAdjustmentPresetDialog: boolean = false;
  @State private adjustmentPresets: AdjustmentPreset[] = [];
  @State private adjustmentPresetName: string = '';
  @State private adjustmentPresetMessage: string = '';
  @State private adjustmentPresetBusy: boolean = false;
  @State private showLutDialog: boolean = false;
  @State private cubeLuts: CubeLutDescriptor[] = [];
  @State private lutMessage: string = '';
  @State private lutBusy: boolean = false;
  @State private showParameterSyncDialog: boolean = false;
  @State private parameterSyncSelection: LayerParameterSyncSelection = LayerParameterSyncService.defaultSelection();
  @State private parameterSyncMessage: string = '';
  @State private showSelectionBrushDialog: boolean = false;
  @State private selectionBrushTool: string = 'brush';
  @State private selectionCombineMode: SelectionCombineMode = 'replace';
  @State private selectionFeather: number = 0;
  @State private selectionBrushRadius: number = 36;
  @State private selectionBrushHardness: number = 70;
  @State private selectionBrushFlow: number = 80;
  @State private selectionBrushUseSelection: boolean = true;
  @State private selectionBrushRed: number = 255;
  @State private selectionBrushGreen: number = 255;
  @State private selectionBrushBlue: number = 255;
  @State private selectionBrushBusy: boolean = false;
  @State private selectionBrushProgress: number = 0;
  @State private selectionBrushPhase: string = '';
  @State private selectionBrushMessage: string = '';
  @State private selectionBrushImageWidth: number = 900;
  @State private selectionBrushImageHeight: number = 600;
  @State private selectionShapeActive: boolean = false;
  @State private selectionShapeStartX: number = 0;
  @State private selectionShapeStartY: number = 0;
  @State private selectionShapeEndX: number = 0;
  @State private selectionShapeEndY: number = 0;
  @State private selectionPolygonPreviewPoints: SelectionPoint[] = [];
  @State private selectionBrushCursorVisible: boolean = false;
  @State private selectionBrushCursorX: number = 0;
  @State private selectionBrushCursorY: number = 0;
  @State private showLayerMaskDialog: boolean = false;
  @State private layerMaskBusy: boolean = false;
  @State private layerMaskMessage: string = '';
  @State private layerMaskCombineMode: string = 'replace';
  @State private hasCopiedLayerMask: boolean = false;
  @State private layerMaskPaintMode: string = 'erase';
  @State private layerMaskOverlayVisible: boolean = true;
  @State private layerMaskBrushRadius: number = 42;
  @State private layerMaskBrushHardness: number = 65;
  @State private layerMaskBrushFlow: number = 65;
  @State private layerMaskLuminanceMinimum: number = 80;
  @State private layerMaskLuminanceMaximum: number = 255;
  @State private layerMaskLuminanceFeather: number = 24;
  @State private layerMaskTargetRed: number = 80;
  @State private layerMaskTargetGreen: number = 130;
  @State private layerMaskTargetBlue: number = 210;
  @State private layerMaskColorTolerance: number = 70;
  @State private layerMaskColorFeather: number = 45;
  @State private layerMaskSemanticSettingsExpanded: boolean = false;
  @State private layerMaskSemanticProgress: number = 0;
  @State private layerMaskSkySensitivity: number = 55;
  @State private layerMaskSkyFeather: number = 6;
  @State private layerMaskSkyEdgeProtection: number = 68;
  @State private layerMaskStarSensitivity: number = 58;
  @State private layerMaskStarRadius: number = 2.5;
  @State private layerMaskStarMinimumBrightness: number = 72;
  private layerMaskSemanticCancelToken: SemanticMaskCancelToken | undefined = undefined;
  @State private showLocalRepairDialog: boolean = false;
  @State private localRepairBusy: boolean = false;
  @State private localRepairMessage: string = '';
  @State private localRepairMode: string = 'heal';
  @State private localRepairPickingSource: boolean = false;
  @State private localRepairSourceReady: boolean = false;
  @State private localRepairSourceX: number = 0;
  @State private localRepairSourceY: number = 0;
  @State private localRepairImageWidth: number = 900;
  @State private localRepairImageHeight: number = 600;
  @State private localRepairBrushRadius: number = 36;
  @State private localRepairBrushHardness: number = 65;
  @State private localRepairBrushOpacity: number = 90;
  @State private localRepairProgress: number = 0;
  @State private localRepairPhase: string = '';
  @State private localRepairCursorVisible: boolean = false;
  @State private localRepairCursorX: number = 0;
  @State private localRepairCursorY: number = 0;
  @State private showSourceFrameBrushDialog: boolean = false;
  @State private sourceFrameBrushSources: SourceFrameBrushSource[] = [];
  @State private sourceFrameBrushSelectedAssetId: string = '';
  @State private sourceFrameBrushStagedUri: string = '';
  @State private sourceFrameBrushImageWidth: number = 900;
  @State private sourceFrameBrushImageHeight: number = 600;
  @State private sourceFrameBrushRadius: number = 42;
  @State private sourceFrameBrushHardness: number = 70;
  @State private sourceFrameBrushFlow: number = 85;
  @State private sourceFrameBrushUseSelection: boolean = true;
  @State private sourceFrameBrushBusy: boolean = false;
  @State private sourceFrameBrushProgress: number = 0;
  @State private sourceFrameBrushPhase: string = '';
  @State private sourceFrameBrushMessage: string = '';
  @State private sourceFrameBrushCursorVisible: boolean = false;
  @State private sourceFrameBrushCursorX: number = 0;
  @State private sourceFrameBrushCursorY: number = 0;
  @State private sourceFrameBrushStrokeCount: number = 0;
  @State private showBatchExportDialog: boolean = false;
  @State private batchExportBusy: boolean = false;
  @State private batchExportRunningQueueId: string = '';
  @State private batchExportMessage: string = '';
  @State private batchExportSelectedProjectIds: string[] = [];
  @State private batchExportQueues: BatchExportQueue[] = [];
  @State private batchExportFormat: CanvasExportFormat = 'JPEG';
  @State private batchExportQuality: number = 95;
  @State private previewUnadjustedColor: boolean = false;
  @State private adjustmentPreviews: AdjustmentPreviewEntry[] = [];
  @State private canvasCompositePreviewUri: string = '';
  @State private canvasCompositePreviewStale: boolean = true;
  @State private layerAddMenuExpanded: boolean = false;
  @State private layerPinchStartScale: number = 1;
  @State private layerMoveBlockedByStylus: boolean = false;
  @State private desktopInputHintVisible: boolean = false;
  @State private showCommandPalette: boolean = false;
  @State private commandSearchQuery: string = '';
  private desktopSpacePressed: boolean = false;
  private desktopControlPressed: boolean = false;
  private desktopMetaPressed: boolean = false;
  private desktopShiftPressed: boolean = false;
  private desktopCanvasPanActive: boolean = false;
  private desktopCanvasLastX: number = 0;
  private desktopCanvasLastY: number = 0;
  private desktopAxisLastPinchScale: number = 1;
  private desktopInputHintShown: boolean = false;
  private desktopInputHintTimer: number = -1;
  private layerMoveBlockedByDesktopPan: boolean = false;
  private lastPanOffsetX: number = 0;
  private lastPanOffsetY: number = 0;
  private canvasPinchStartZoom: number = 1;
  private layerLastPanOffsetX: number = 0;
  private layerLastPanOffsetY: number = 0;
  private layerGestureChanged: boolean = false;
  private layerSnapHint: string = '';
  private autoSaveTimer: number = -1;
  private workflowPollTimer: number = -1;
  private workflowRecoveryInFlight: boolean = false;
  private workflowReconcileInFlight: boolean = false;
  private workflowReconcileLastAtMs: number = 0;
  private continuationEventSubscribed: boolean = false;
  private externalImportEventSubscribed: boolean = false;
  private externalWorkflowReceiptId: string = '';
  private externalWorkflowInboxUris: string[] = [];
  private adjustmentPreviewTimer: number = -1;
  private adjustmentPreviewVersion: number = 0;
  private adjustmentPreviewTokens: Map<string, AdjustmentPreviewToken> = new Map<string, AdjustmentPreviewToken>();
  private canvasCompositePreviewTimer: number = -1;
  private canvasCompositePreviewVersion: number = 0;
  private canvasCompositePreviewToken: CanvasCompositePreviewToken | undefined = undefined;
  private canvasCompositePreviewSignature: string = '';
  private layerMaskBrushPoints: MaskBrushPoint[] = [];
  private copiedLayerMask: LayerMaskClipboardEntry | undefined = undefined;
  private selectionPixelStrokePoints: PixelBrushPoint[] = [];
  private selectionBrushCancelToken: PixelBrushDocumentCancelToken | undefined = undefined;
  private localRepairStrokePoints: LocalRepairPointInput[] = [];
  private localRepairCancelToken: LocalRepairDocumentCancelToken | undefined = undefined;
  private localRepairSamplingGesture: boolean = false;
  private sourceFrameBrushManifest: SourceFrameAlignmentManifest | undefined = undefined;
  private sourceFrameBrushLayerId: string = '';
  private sourceFrameBrushOriginalUri: string = '';
  private sourceFrameBrushStagedUris: string[] = [];
  private sourceFrameBrushPoints: PixelBrushPoint[] = [];
  private sourceFrameBrushCancelToken: SourceFrameBrushCancelToken | undefined = undefined;
  // 笔端位移速率优化参数：降低 M-Pencil 在高压感采样下的“跳动/过冲”。
  private readonly penPanStepLimitPx: number = 24;
  private readonly penPanScaleTouch: number = 1;
  private readonly penPanScaleStylus: number = 0.5;
  // 主题 token：通过方法实时跟随 isDarkMode 取值。ArkTS struct 不支持 getter
  // （getter 在 build 中返回 undefined），改用普通方法，每次返回对应主题 const 引用，
  // 深浅切换时 @StorageProp 触发刷新，build 重新调用方法取新值。
  private themeTokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  private modifierPressed(event: KeyEvent, modifier: string): boolean {
    if (event.getModifierKeyState === undefined) {
      return false;
    }
    try {
      return event.getModifierKeyState([modifier]);
    } catch (_error) {
      return false;
    }
  }

  private axisModifierPressed(event: AxisEvent, modifier: string): boolean {
    if (event.getModifierKeyState === undefined) {
      return false;
    }
    try {
      if (event.getModifierKeyState([modifier])) {
        return true;
      }
      return event.getModifierKeyState([modifier.toLowerCase()]);
    } catch (_error) {
      return false;
    }
  }

  private editorShortcutBlocked(): boolean {
    return this.showFeedbackDialog || this.showContextualFailureDialog || this.showServiceStatusDialog ||
      this.showNewCanvasDialog || this.showRawDevelopmentDialog ||
      this.showLeaveProjectDialog || this.pendingDeleteProjectId !== '' || this.selectedWorkflowKind !== '' ||
      this.showDeepSpaceInfo || this.generalLayerDialogMode !== '' || this.showExportDialog ||
      this.showExportDeliveryDialog || this.showAdjustmentPresetDialog || this.showLayerMaskDialog ||
      this.showLocalRepairDialog || this.showSourceFrameBrushDialog || this.showBatchExportDialog || this.showLutDialog ||
      this.showParameterSyncDialog || this.showSelectionBrushDialog || this.showTemporalCandidateDialog ||
      this.showTimelapseReviewDialog ||
      this.showOnboardingGuide || this.showCommandPalette || this.isEditingLayerName;
  }

  private updateDesktopModifierState(event: KeyEvent): void {
    const pressed = event.type === KeyType.Down;
    if (event.keyCode === KeyCode.KEYCODE_CTRL_LEFT || event.keyCode === KeyCode.KEYCODE_CTRL_RIGHT) {
      this.desktopControlPressed = pressed;
    } else if (event.keyCode === KeyCode.KEYCODE_META_LEFT || event.keyCode === KeyCode.KEYCODE_META_RIGHT) {
      this.desktopMetaPressed = pressed;
    } else if (event.keyCode === KeyCode.KEYCODE_SHIFT_LEFT || event.keyCode === KeyCode.KEYCODE_SHIFT_RIGHT) {
      this.desktopShiftPressed = pressed;
    }
  }

  private moveSelectedLayerFromKeyboard(deltaX: number, deltaY: number): void {
    const layer = this.getEditorLayer(this.editorSession.selectedLayerId);
    if (layer === undefined || this.isEditorLayerLocked(layer.id)) {
      this.editorStatusMessage = '请先选择并解锁要移动的图层';
      return;
    }
    const move = EditorSessionService.moveSelectedLayersWithSnap(this.editorSession, deltaX, deltaY, 6);
    this.updateEditorSession(move.session);
    const selectedCount = this.selectedEditorLayerCount();
    this.editorStatusMessage = `${move.snappedX || move.snappedY ? '已吸附 · ' : ''}${
      selectedCount > 1 ? `已移动 ${selectedCount} 个图层` : `已移动“${layer.name}”`}`;
  }

  private handleEditorKeyEvent(event: KeyEvent): boolean {
    if (this.currentView !== 'editor') {
      return false;
    }
    this.updateDesktopModifierState(event);
    if (event.keyCode === KeyCode.KEYCODE_SPACE) {
      if (event.type === KeyType.Up) {
        this.desktopSpacePressed = false;
        return true;
      }
      if (event.type === KeyType.Down && !this.editorShortcutBlocked()) {
        this.desktopSpacePressed = true;
        this.editorStatusMessage = '按住空格并拖拽可平移画布';
        return true;
      }
      return false;
    }
    if (event.type !== KeyType.Down) {
      return false;
    }
    const commandPressed = this.modifierPressed(event, 'ctrl') || this.desktopControlPressed ||
      this.desktopMetaPressed;
    if (commandPressed && event.keyCode === KeyCode.KEYCODE_K) {
      this.showCommandPalette = !this.showCommandPalette;
      this.commandSearchQuery = '';
      return true;
    }
    if (this.editorShortcutBlocked()) {
      return false;
    }
    const shiftPressed = this.modifierPressed(event, 'shift') || this.desktopShiftPressed;
    if (commandPressed && event.keyCode === KeyCode.KEYCODE_S) {
      void this.saveSessionToFile();
      return true;
    }
    if (commandPressed && event.keyCode === KeyCode.KEYCODE_O) {
      void this.importFromPrimaryEntry();
      return true;
    }
    if (commandPressed && event.keyCode === KeyCode.KEYCODE_V) {
      void this.importFromClipboard();
      return true;
    }
    if (commandPressed && event.keyCode === KeyCode.KEYCODE_E) {
      this.showExportDialog = true;
      return true;
    }
    if (commandPressed && event.keyCode === KeyCode.KEYCODE_Z) {
      if (shiftPressed) {
        this.redo();
      } else {
        this.undo();
      }
      return true;
    }
    if (commandPressed && event.keyCode === KeyCode.KEYCODE_Y) {
      this.redo();
      return true;
    }
    if (commandPressed && event.keyCode === KeyCode.KEYCODE_D) {
      this.duplicateLayer(this.editorSession.selectedLayerId);
      return true;
    }
    if (commandPressed && event.keyCode === KeyCode.KEYCODE_0) {
      this.resetEditorCanvas();
      return true;
    }
    if (commandPressed &&
      (event.keyCode === KeyCode.KEYCODE_PLUS || event.keyCode === KeyCode.KEYCODE_EQUALS ||
        event.keyCode === KeyCode.KEYCODE_NUMPAD_ADD)) {
      this.zoomEditorCanvas(0.1);
      return true;
    }
    if (commandPressed &&
      (event.keyCode === KeyCode.KEYCODE_MINUS || event.keyCode === KeyCode.KEYCODE_NUMPAD_SUBTRACT)) {
      this.zoomEditorCanvas(-0.1);
      return true;
    }
    if (commandPressed && shiftPressed && event.keyCode === KeyCode.KEYCODE_F) {
      this.editorChromeVisible = !this.editorChromeVisible;
      return true;
    }
    if (!commandPressed && event.keyCode === KeyCode.KEYCODE_TAB) {
      this.editorInspectorVisible = !this.editorInspectorVisible;
      this.editorStatusMessage = this.editorInspectorVisible ? '已显示检查器' : '已隐藏检查器';
      return true;
    }
    if (!commandPressed && event.keyCode === KeyCode.KEYCODE_ESCAPE && this.editorChromeVisible) {
      this.editorChromeVisible = false;
      return true;
    }
    const keyboardStep = shiftPressed ? 10 : 1;
    if (!commandPressed && event.keyCode === KeyCode.KEYCODE_DPAD_LEFT) {
      this.moveSelectedLayerFromKeyboard(0 - keyboardStep, 0);
      return true;
    }
    if (!commandPressed && event.keyCode === KeyCode.KEYCODE_DPAD_RIGHT) {
      this.moveSelectedLayerFromKeyboard(keyboardStep, 0);
      return true;
    }
    if (!commandPressed && event.keyCode === KeyCode.KEYCODE_DPAD_UP) {
      this.moveSelectedLayerFromKeyboard(0, 0 - keyboardStep);
      return true;
    }
    if (!commandPressed && event.keyCode === KeyCode.KEYCODE_DPAD_DOWN) {
      this.moveSelectedLayerFromKeyboard(0, keyboardStep);
      return true;
    }
    if (!commandPressed &&
      (event.keyCode === KeyCode.KEYCODE_DEL || event.keyCode === KeyCode.KEYCODE_FORWARD_DEL)) {
      this.deleteLayer(this.editorSession.selectedLayerId);
      return true;
    }
    return false;
  }

  private fitCanvasScale(): number {
    // 目标设备为 3:2 横屏，画布也以 3:2 逻辑坐标呈现；不再人为预留灰黑边。
    // 非 3:2 窗口仍保持完整画面，只有比例差异本身产生的最小留白。
    const horizontal = Math.max(0.2, this.viewportWidth / 900);
    const vertical = Math.max(0.2, this.viewportHeight / 600);
    return Math.min(horizontal, vertical);
  }

  private inspectorWidth(): number {
    return Math.min(340, Math.max(288, this.viewportWidth * 0.245));
  }

  private editorDockWidth(): number {
    const availableWidth = Math.max(360, this.viewportWidth - 32);
    return this.editorDockExpanded ? Math.min(760, availableWidth) : Math.min(480, availableWidth);
  }

  private responsiveModalWidth(preferred: number, margin: number = 32): number {
    return Math.max(240, Math.min(preferred, this.viewportWidth - margin));
  }

  private responsiveModalHeight(preferred: number, margin: number = 32): number {
    return Math.max(320, Math.min(preferred, this.viewportHeight - margin));
  }

  private activateEditorAdjustmentSection(section: string): void {
    this.editorAdjustSection = section;
    this.editorInspectorVisible = true;
    this.editorDockExpanded = false;
    this.selectEditorPanel('检查器');
  }

  private rotateSelectedLayerBy(delta: number): void {
    if (!this.hasSelectedEditorLayer() || this.isEditorLayerLocked(this.editorSession.selectedLayerId)) {
      return;
    }
    this.setLayerRotation(
      this.editorSession.selectedLayerId,
      this.getSelectedEditorLayerRotation() + delta
    );
    this.pushHistory(this.editorSession);
  }

  private onFirstAppear(): void {
    const initialSession = EditorSessionService.updateTool(EditorSessionService.createBlankSession(), '浏览');
    this.updateEditorSession(initialSession, true);
    this.resetHistory(initialSession);
    this.syncSelectedLayerDraft(initialSession);
    this.refreshSystemTheme();
    this.feedbackSubmitMessage = '';
    this.subscribeContinuationRestore();
    this.subscribeExternalImport();
    if (!this.applyPendingContinuationRestore()) {
      this.restoreSessionFromLocal();
    }
    this.applyPendingExternalImport();
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext !== undefined) {
      // 读取失败时引导服务会回退为“尚未完成”；引导本身始终可跳过，不阻断已有编辑流程。
      this.showOnboardingGuide = OnboardingService.shouldPresent(hostContext);
      this.analyticsCollectionEnabled = AnalyticsOutboxService.isCollectionEnabled(hostContext);
      this.feedbackPendingCount = FeedbackOutboxService.load(hostContext).length;
      if (this.feedbackPendingCount > 0 && BackendService.isConfigured()) {
        void this.flushFeedbackOutbox(false);
      }
      try {
        this.remoteAccessState = RemoteAccessService.load(hostContext);
        if (BackendService.isConfigured()) {
          void this.refreshRemoteAccess();
        }
      } catch (_error) {
        this.remoteAccessState = {
          deviceId: '',
          configured: false,
          status: 'unconfigured',
          configSource: 'none',
          entitlementSource: 'none',
          configReceivedAt: '',
          entitlementReceivedAt: '',
          lastRefreshAt: '',
          latestObservedAt: new Date(0).toISOString(),
          message: '暂时无法读取服务状态；现有本地功能保持可用'
        };
      }
      try {
        AssetSetRepositoryService.cleanupAbandonedReviews(hostContext);
      } catch (_error) {
      }
      void this.recoverPersistentWorkflowState(hostContext);
    }
    this.refreshWorkflowJobs();
  }

  private openOnboardingGuide(): void {
    this.showOnboardingGuide = true;
  }

  private completeOnboardingGuide(): void {
    // 先关闭遮罩，确保存储异常也不会把用户困在首次引导中。
    this.showOnboardingGuide = false;
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      this.editorStatusMessage = '快速入门已关闭；当前无法保存完成状态';
      return;
    }
    try {
      OnboardingService.markCompleted(hostContext);
    } catch (error) {
      this.editorStatusMessage = (error as Error).message;
    }
  }

  private async refreshRemoteAccess(): Promise<void> {
    if (this.remoteAccessRefreshing) {
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      this.remoteAccessGateMessage = '暂时无法读取服务状态，请重新打开页面后再试';
      return;
    }
    this.remoteAccessRefreshing = true;
    this.remoteAccessGateMessage = '';
    try {
      this.remoteAccessState = await RemoteAccessService.refresh(hostContext, APP_VERSION);
    } catch (_error) {
      this.remoteAccessGateMessage = '状态刷新没有完成，已继续使用本机已有信息';
    } finally {
      this.remoteAccessRefreshing = false;
    }
  }

  private presentGateDecision(decision: FeatureGateDecision): boolean {
    if (decision.allowed) {
      return true;
    }
    this.remoteAccessGateMessage = decision.reason;
    this.showServiceStatusDialog = true;
    return false;
  }

  private remoteAccessStatusLabel(): string {
    if (this.remoteAccessState.status === 'online') {
      return '已在线同步';
    }
    if (this.remoteAccessState.status === 'partial') {
      return '部分状态已同步';
    }
    if (this.remoteAccessState.status === 'offline') {
      return this.remoteAccessState.configSource === 'cache' || this.remoteAccessState.entitlementSource === 'cache'
        ? '离线 · 使用上次同步结果'
        : '暂时离线';
    }
    return '本机模式';
  }

  private remoteAccessSourceLabel(source: RemoteAccessSource): string {
    if (source === 'network') {
      return '本次在线同步';
    }
    if (source === 'cache') {
      return '上次同步缓存';
    }
    return '尚未同步';
  }

  private remoteAccessPlanLabel(): string {
    const token = this.remoteAccessState.entitlement;
    if (token === undefined) {
      return '尚未同步';
    }
    if (!isEntitlementCurrent(token, effectiveNow(this.remoteAccessState, Date.now()))) {
      return `${planLabel(token.plan)} · 需要刷新`;
    }
    return planLabel(token.plan);
  }

  private remoteAccessTimestampLabel(value: string): string {
    if (value === '' || !Number.isFinite(Date.parse(value))) {
      return '尚无记录';
    }
    const date = new Date(value);
    const pad = (part: number): string => part < 10 ? `0${part}` : `${part}`;
    return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())} ${
      pad(date.getHours())}:${pad(date.getMinutes())}`;
  }

  private remoteAccessExpiryLabel(): string {
    const token = this.remoteAccessState.entitlement;
    if (token === undefined) {
      return '联网同步后显示';
    }
    return this.remoteAccessTimestampLabel(token.expiresAt);
  }

  private remoteAccessConfigLabel(): string {
    const config = this.remoteAccessState.config;
    return config === undefined
      ? '尚未同步'
      : `版本 ${config.version} · ${this.remoteAccessSourceLabel(this.remoteAccessState.configSource)}`;
  }

  private remoteAccessDetailMessage(): string {
    return this.remoteAccessGateMessage === '' ? this.remoteAccessState.message : this.remoteAccessGateMessage;
  }

  /** 恢复上次被系统中止的删除与结果交付；所有操作都可重复执行。 */
  private async recoverPersistentWorkflowState(hostContext: common.Context): Promise<void> {
    if (this.workflowRecoveryInFlight) {
      return;
    }
    this.workflowRecoveryInFlight = true;
    try {
      const deletionReport = await ProjectWorkflowLifecycleService.reconcilePendingProjectDeletions(hostContext);
      if (this.editorSession.dirty) {
        await this.saveSessionToFile(true);
      }
      if (!this.editorSession.dirty) {
        const deliveryReport = await WorkflowResultDeliveryService.reconcileSucceededImageOutputs(
          hostContext,
          true
        );
        if (deliveryReport.attachedCount > 0) {
          this.publishWorkflowProjectSnapshot(hostContext, this.editorSession.document.projectId);
        }
        if (deliveryReport.issues.length > 0) {
          this.workflowStatusMessage = `${deliveryReport.issues.length} 个合成结果尚未加入项目，可在任务菜单重试`;
        }
      }
      if (deletionReport.issues.length > 0) {
        this.importMessage = `${deletionReport.issues.length} 个项目仍在清理，将在下次启动继续`;
      }
      this.refreshProjectLibrary();
      this.workflowJobs = WorkflowJobService.listJobs(hostContext);
    } catch (error) {
      this.workflowStatusMessage = `本地任务恢复失败：${WorkflowJobService.formatError(error as Error)}`;
    } finally {
      this.workflowRecoveryInFlight = false;
    }
  }

  private getUiDeviceType(): 'pc' | 'pad' | 'unknown' {
    if (deviceInfo.deviceType === 'tablet') {
      return 'pad';
    }
    if (deviceInfo.deviceType === '2in1') {
      return 'pc';
    }
    return 'unknown';
  }

  private trackAnalytics(
    name: AnalyticsEventName,
    properties?: Record<string, AnalyticsPropertyValue>
  ): void {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined || !BackendService.isConfigured() || !this.analyticsCollectionEnabled) {
      return;
    }
    try {
      const access = this.remoteAccessState.deviceId === ''
        ? RemoteAccessService.load(hostContext) : this.remoteAccessState;
      const input: AnalyticsTrackInput = {
        name,
        anonymousDeviceId: access.deviceId,
        appVersion: APP_VERSION,
        deviceType: this.getUiDeviceType()
      };
      if (properties !== undefined) {
        input.properties = properties;
      }
      void AnalyticsOutboxService.record(hostContext, input);
    } catch (_error) {
      // 事件上报不能改变本地编辑、导出或任务结果。
    }
  }

  private setAnalyticsCollectionEnabled(enabled: boolean): void {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    try {
      AnalyticsOutboxService.setCollectionEnabled(hostContext, enabled);
      this.analyticsCollectionEnabled = enabled;
      if (enabled && BackendService.isConfigured()) {
        const access = this.remoteAccessState.deviceId === ''
          ? RemoteAccessService.load(hostContext) : this.remoteAccessState;
        void AnalyticsOutboxService.flush(hostContext).then(() =>
          AnalyticsOutboxService.recordAppOpenOnce(
            hostContext,
            access.deviceId,
            APP_VERSION,
            this.getUiDeviceType()
          )
        );
      }
    } catch (_error) {
      this.remoteAccessGateMessage = '产品事件设置暂时无法保存';
    }
  }

  private analyticsMediaFormat(extension: string): AnalyticsMediaFormat {
    const normalized = extension.trim().toLowerCase().replace('.', '');
    if (normalized === 'jpg' || normalized === 'jpeg') {
      return 'jpeg';
    }
    if (normalized === 'png') {
      return 'png';
    }
    if (normalized === 'tif' || normalized === 'tiff') {
      return 'tiff';
    }
    if (normalized === 'heif' || normalized === 'heic') {
      return 'heif';
    }
    if (normalized === 'mp4') {
      return 'mp4';
    }
    if (['dng', 'raw', 'cr2', 'cr3', 'nef', 'arw', 'raf', 'orf', 'rw2'].indexOf(normalized) >= 0) {
      return 'raw';
    }
    return 'other';
  }

  private analyticsFailureCategory(error: Error): AnalyticsFailureCategory {
    const coded = error as AnalyticsCodedError;
    return this.analyticsFailureCategoryFromCode(`${coded.code ?? ''}`);
  }

  private analyticsFailureCategoryFromCode(value: string): AnalyticsFailureCategory {
    const code = value.toUpperCase();
    if (code.includes('CANCEL')) {
      return 'cancelled';
    }
    if (code.includes('PERMISSION') || code.includes('ACCESS')) {
      return 'permission_denied';
    }
    if (code.includes('UNSUPPORTED') || code.includes('FORMAT')) {
      return 'unsupported_format';
    }
    if (code.includes('MEMORY') || code.includes('OOM') || code.includes('TOO_LARGE') || code.includes('PIXEL_LIMIT')) {
      return 'memory_limit';
    }
    if (code.includes('STORAGE') || code.includes('SPACE') || code.includes('DISK')) {
      return 'insufficient_storage';
    }
    if (code.includes('CORRUPT')) {
      return 'corrupted_file';
    }
    if (code.includes('DECODE') || code.includes('READ')) {
      return 'decode_failed';
    }
    if (code.includes('ENCODE') || code.includes('WRITE')) {
      return 'encode_failed';
    }
    if (code.includes('ALIGN') || code.includes('MATCH') || code.includes('FEATURE') ||
      code.includes('OVERLAP') || code.includes('CONTROL_POINT')) {
      return 'alignment_failed';
    }
    if (code.includes('INVALID') || code.includes('PREFLIGHT') || code.includes('DIMENSION') ||
      code.includes('COUNT')) {
      return 'invalid_input';
    }
    return 'unknown';
  }

  private analyticsWorkflowStage(phase: string): AnalyticsEventStage {
    const normalized = phase.trim().toLowerCase();
    if (normalized.includes('align') || normalized.includes('feature') || normalized.includes('solve') ||
      normalized.includes('warp')) {
      return 'align';
    }
    if (normalized.includes('write') || normalized.includes('encode')) {
      return 'encode';
    }
    if (normalized.includes('decode') || normalized.includes('analy') || normalized.includes('valid')) {
      return 'preflight';
    }
    if (normalized.includes('render') || normalized.includes('tone') || normalized.includes('reconstruct')) {
      return 'render';
    }
    return 'merge';
  }

  private analyticsWorkflowOutputKind(
    kind: LandscapeWorkflowKind,
    parameters?: WorkflowParameters
  ): AnalyticsOutputKind {
    if (kind !== 'timelapse') {
      return 'image';
    }
    return parameters?.timelapseOutputFormat === 'image-sequence' ? 'image_sequence' : 'video';
  }

  private trackDeliveryFailure(job: WorkflowJob, outputKind: AnalyticsOutputKind, error: Error): void {
    const properties: Record<string, AnalyticsPropertyValue> = {};
    properties['workflowKind'] = job.workflowKind;
    properties['outputKind'] = outputKind;
    properties['stage'] = 'deliver';
    properties['failureCategory'] = this.analyticsFailureCategory(error);
    this.trackAnalytics('delivery_failed', properties);
  }

  private trackDeliveryFailureCode(job: WorkflowJob, outputKind: AnalyticsOutputKind,
    code?: string): void {
    const deliveryError = new Error('workflow artifact delivery failed') as AnalyticsCodedError;
    deliveryError.code = code;
    this.trackDeliveryFailure(job, outputKind, deliveryError);
  }

  private getFeedbackTypeLabel(): string {
    if (this.feedbackType === 'suggestion') {
      return '产品建议';
    }
    if (this.feedbackType === 'bug') {
      return '问题';
    }
    if (this.feedbackType === 'crash') {
      return '崩溃';
    }
    if (this.feedbackType === 'rawCompatibility') {
      return 'RAW 兼容';
    }
    if (this.feedbackType === 'importExport') {
      return '导入导出';
    }
    if (this.feedbackType === 'subscription') {
      return '订阅';
    }
    return '其他';
  }

  private getFeedbackStatusLabel(status: string): string {
    if (status === 'new') {
      return '已收到';
    }
    if (status === 'viewed') {
      return '已查看';
    }
    if (status === 'confirmed') {
      return '已确认';
    }
    return '已提交';
  }

  /**
   * 从失败现场进入反馈时保留用户可理解的上下文，并默认附上诊断摘要。
   * 不自动截屏、不自动提交，用户仍可在发送前检查和删除全部内容。
   */
  private openIssueFeedback(title: string, description: string, type: FeedbackType = 'bug'): void {
    this.feedbackType = type;
    this.feedbackTitleText = title.trim().slice(0, 120);
    this.feedbackDescriptionText = description.trim().slice(0, 4000);
    this.feedbackSubmitMessage = '';
    this.feedbackIncludeDiagnostics = true;
    this.showFeedbackDialog = true;
  }

  /**
   * 失败页只在真实操作失败后出现，常态编辑界面不增加固定入口。
   * 用户可以先关闭并继续工作，也可以把已经整理好的现场信息带入反馈表单。
   */
  private openContextualFailure(title: string, description: string, type: FeedbackType = 'bug',
    feedbackLabel: string = '反馈此问题'): void {
    this.contextualFailureTitle = title.trim().slice(0, 120);
    this.contextualFailureDescription = description.trim().slice(0, 4000);
    this.contextualFailureType = type;
    this.contextualFailureFeedbackLabel = feedbackLabel;
    this.showContextualFailureDialog = true;
  }

  private reportContextualFailure(): void {
    const title = this.contextualFailureTitle;
    const description = this.contextualFailureDescription;
    const type = this.contextualFailureType;
    this.showContextualFailureDialog = false;
    this.openIssueFeedback(title, description, type);
  }

  private refreshSystemTheme(): void {
    // 主题由 AppStorage 的 lumenIsDarkMode 驱动（EntryAbility 写入系统颜色模式），
    // @StorageProp 自动同步，这里无需手动读取，保留方法以兼容 onFirstAppear 调用。
  }

  private updatePanInputModeFromEvent(event: GestureEvent | TouchEvent): void {
    // API 23 已稳定暴露 sourceTool，可区分手指与 M-Pencil，并为笔迹工具保留独立分支。
    this.activePanInputType = event.sourceTool === SourceTool.Pen ? 'stylus' : 'touch';
  }

  // 限制每次增量步长，减少 M-Pencil 采样抖动导致的过大偏移。
  private calculatePanStep(rawDelta: number, useStylusScale: boolean): number {
    const scaledDelta = rawDelta * (useStylusScale ? this.penPanScaleStylus : this.penPanScaleTouch);
    if (!useStylusScale) {
      return scaledDelta;
    }

    const absDelta = Math.abs(scaledDelta);
    if (absDelta <= this.penPanStepLimitPx) {
      return scaledDelta;
    }
    return (scaledDelta > 0 ? 1 : -1) * this.penPanStepLimitPx;
  }

  // 同步清理两处手势偏移基准，防止切换输入设备后出现一次性漂移。
  private resetPanOffsets(): void {
    this.editorLastPanOffsetX = 0;
    this.editorLastPanOffsetY = 0;
    this.lastPanOffsetX = 0;
    this.lastPanOffsetY = 0;
  }

  private undo(): void {
    if (!this.canUndoHistory()) {
      return;
    }
    this.restoreHistorySession(this.editorHistoryCursor - 1);
  }

  private redo(): void {
    if (!this.canRedoHistory()) {
      return;
    }
    this.restoreHistorySession(this.editorHistoryCursor + 1);
  }

  private feedbackDiagnosticSummary(): string {
    const projectName = this.currentView === 'editor'
      ? this.editorSession.document.projectName.trim() : '';
    const lines: string[] = [
      `应用：Lumen ${APP_VERSION}`,
      `设备类型：${this.getUiDeviceType()}`,
      `系统：${deviceInfo.osFullName}`,
      `界面：${this.currentView === 'editor' ? '编辑器' : '项目主页'}`,
      `窗口：${Math.round(this.viewportWidth)} × ${Math.round(this.viewportHeight)}`
    ];
    if (projectName !== '') {
      lines.push(`项目：${projectName}`);
      lines.push(`画布：${this.editorSession.document.width} × ${this.editorSession.document.height}`);
      lines.push(`图层数：${this.editorSession.document.layers.length}`);
    }
    if (this.editorStatusMessage.trim() !== '') {
      lines.push(`最近状态：${this.editorStatusMessage.trim()}`);
    }
    if (this.workflowStatusMessage.trim() !== '') {
      lines.push(`专项状态：${this.workflowStatusMessage.trim()}`);
    }
    return lines.join('\n');
  }

  private async captureFeedbackScreenshot(): Promise<void> {
    if (this.feedbackAttachmentBusy) {
      return;
    }
    this.feedbackAttachmentBusy = true;
    this.feedbackSubmitMessage = '正在截取当前应用界面';
    try {
      const attachment = await FeedbackAttachmentService.captureComponent(
        this.getUIContext(),
        'lumen-feedback-capture',
        `Lumen-${this.currentView === 'editor' ? '编辑器' : '项目主页'}.jpg`
      );
      const withoutOldScreenshot: FeedbackAttachmentUpload[] = [];
      for (let index = 0; index < this.feedbackAttachments.length; index += 1) {
        if (this.feedbackAttachments[index].kind !== 'screenshot') {
          withoutOldScreenshot.push(this.feedbackAttachments[index]);
        }
      }
      this.feedbackAttachments = FeedbackAttachmentService.combine(withoutOldScreenshot, [attachment]);
      this.feedbackSubmitMessage = '已附加当前应用界面截图；提交前可删除';
    } catch (error) {
      this.feedbackSubmitMessage = (error as Error).message;
    } finally {
      this.feedbackAttachmentBusy = false;
    }
  }

  private async pickFeedbackImages(): Promise<void> {
    if (this.feedbackAttachmentBusy) {
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      this.feedbackSubmitMessage = '无法打开文件选择器，请重新打开应用后再试';
      return;
    }
    this.feedbackAttachmentBusy = true;
    this.feedbackSubmitMessage = '请选择 JPEG 或 PNG 图片';
    try {
      const additions = await FeedbackAttachmentService.pickImages(hostContext);
      if (additions.length === 0) {
        this.feedbackSubmitMessage = '已取消选择图片';
        return;
      }
      this.feedbackAttachments = FeedbackAttachmentService.combine(this.feedbackAttachments, additions);
      this.feedbackSubmitMessage = `已附加 ${additions.length} 张图片；提交前可删除`;
    } catch (error) {
      this.feedbackSubmitMessage = (error as Error).message;
    } finally {
      this.feedbackAttachmentBusy = false;
    }
  }

  private removeFeedbackAttachment(clientAttachmentId: string): void {
    const next: FeedbackAttachmentUpload[] = [];
    for (let index = 0; index < this.feedbackAttachments.length; index += 1) {
      if (this.feedbackAttachments[index].clientAttachmentId !== clientAttachmentId) {
        next.push(this.feedbackAttachments[index]);
      }
    }
    this.feedbackAttachments = next;
    this.feedbackSubmitMessage = next.length === 0 ? '附件已清空' : `还附加 ${next.length} 个文件`;
  }

  private feedbackAttachmentKindLabel(attachment: FeedbackAttachmentUpload): string {
    if (attachment.kind === 'screenshot') {
      return '应用截图';
    }
    if (attachment.kind === 'diagnostic') {
      return '诊断摘要';
    }
    return '补充图片';
  }

  private async submitFeedback(): Promise<void> {
    const title = this.feedbackTitleText.trim();
    const description = this.feedbackDescriptionText.trim();
    if (title === '') {
      this.feedbackSubmitMessage = '请填写反馈标题';
      return;
    }
    if (description === '') {
      this.feedbackSubmitMessage = '请描述遇到的问题或建议';
      return;
    }

    let attachments = this.feedbackAttachments.slice();
    try {
      if (this.feedbackIncludeDiagnostics) {
        attachments = FeedbackAttachmentService.combine(attachments, [
          FeedbackAttachmentService.createDiagnosticAttachment(this.feedbackDiagnosticSummary())
        ]);
      }
    } catch (error) {
      this.feedbackSubmitMessage = (error as Error).message;
      return;
    }
    const request: FeedbackCreateRequest = {
      type: this.feedbackType,
      title,
      description,
      appVersion: APP_VERSION,
      deviceType: this.getUiDeviceType(),
      systemVersion: deviceInfo.osFullName,
      contact: this.feedbackContactText.trim() || undefined,
      includeDiagnosticLog: this.feedbackIncludeDiagnostics,
      attachments
    };
    this.feedbackSubmitMessage = '提交中';
    const response: FeedbackCreateResponse | undefined = await BackendService.submitFeedback(request);

    if (response === undefined) {
      const hostContext = this.getUIContext().getHostContext();
      if (hostContext === undefined) {
        this.feedbackSubmitMessage = '暂时无法保存反馈，请稍后重试';
        return;
      }
      try {
        const pending = FeedbackOutboxService.enqueue(hostContext, request);
        this.feedbackPendingCount = FeedbackOutboxService.load(hostContext).length;
        this.feedbackSubmitMessage = `网络不可用，已保存在本机（${pending.localId}）`;
        const properties: Record<string, AnalyticsPropertyValue> = {};
        properties['type'] = this.feedbackType;
        properties['queued'] = true;
        this.trackAnalytics('feedback_submit', properties);
      } catch (_error) {
        this.feedbackSubmitMessage = '反馈未发送且无法保存，请稍后重试';
      }
      return;
    }

    this.feedbackSubmitMessage = `${this.getFeedbackStatusLabel(response.status)}：${response.feedbackId}`;
    this.feedbackTitleText = '';
    this.feedbackDescriptionText = '';
    this.feedbackContactText = '';
    this.feedbackIncludeDiagnostics = false;
    this.feedbackAttachments = [];
    const properties: Record<string, AnalyticsPropertyValue> = {};
    properties['type'] = this.feedbackType;
    properties['queued'] = false;
    this.trackAnalytics('feedback_submit', properties);
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext !== undefined && FeedbackOutboxService.load(hostContext).length > 0) {
      void this.flushFeedbackOutbox(false);
    }
  }

  private async flushFeedbackOutbox(showResult: boolean): Promise<void> {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined || this.feedbackOutboxBusy) {
      return;
    }
    this.feedbackOutboxBusy = true;
    if (showResult) {
      this.feedbackSubmitMessage = '正在重发本机待发送反馈';
    }
    try {
      const result = await FeedbackOutboxService.flush(hostContext);
      this.feedbackPendingCount = result.remainingCount;
      if (showResult || result.sentCount > 0) {
        this.feedbackSubmitMessage = result.remainingCount === 0
          ? `已发送 ${result.sentCount} 条本机反馈`
          : `已发送 ${result.sentCount} 条，仍有 ${result.remainingCount} 条等待网络恢复`;
      }
    } catch (_error) {
      this.feedbackPendingCount = FeedbackOutboxService.load(hostContext).length;
      if (showResult) {
        this.feedbackSubmitMessage = '待发送队列暂时无法更新，请稍后重试';
      }
    } finally {
      this.feedbackOutboxBusy = false;
    }
  }

  private switchFeedbackType(nextType: FeedbackType): void {
    this.feedbackType = nextType;
    this.feedbackSubmitMessage = '';
  }

  private resetHistory(session: EditorSession): void {
    const snapshot = EditorSessionService.cloneSession(session);
    this.editorHistory = [snapshot];
    this.editorHistoryCursor = 0;
    this.updateHistoryState();
  }

  private pushHistory(session: EditorSession): void {
    const nextSnapshot = EditorSessionService.cloneSession(session);
    if (this.editorHistoryCursor < this.editorHistory.length - 1) {
      this.editorHistory = this.editorHistory.slice(0, this.editorHistoryCursor + 1);
    }

    this.editorHistory.push(nextSnapshot);
    if (this.editorHistory.length > MAX_EDITOR_HISTORY_STEPS) {
      const overflow = this.editorHistory.length - MAX_EDITOR_HISTORY_STEPS;
      this.editorHistory.splice(0, overflow);
    }

    this.editorHistoryCursor = this.editorHistory.length - 1;
    this.updateHistoryState();
  }

  private updateEditorSession(nextSession: EditorSession, recordHistory: boolean = true): void {
    this.editorSession = nextSession;
    ContinuationService.publishActiveSession(nextSession);
    if (recordHistory) {
      this.pushHistory(nextSession);
    }
    this.updateHistoryState();
    if (nextSession.dirty) {
      this.scheduleAutoSave();
    }
    // 普通单层的曝光/色彩/变换由 ArkUI 直接实时预览；每次滑动都启动
    // 900px 全画布合成会阻塞 API 23 主线程数秒。只有组、调整图层、
    // 剪贴与复杂风光光效才需要完整合成预览。
    if (this.sessionHasStructuredLayers(nextSession)) {
      this.requestCanvasCompositePreview(nextSession);
    } else {
      if (this.canvasCompositePreviewTimer >= 0) {
        clearTimeout(this.canvasCompositePreviewTimer);
        this.canvasCompositePreviewTimer = -1;
      }
      if (this.canvasCompositePreviewToken !== undefined) {
        CanvasCompositePreviewService.cancel(this.canvasCompositePreviewToken);
      }
      this.canvasCompositePreviewStale = true;
    }
  }

  /**
   * 冷启动的接续通知在首帧直接消费；目标 Ability 已存在时通过 EventHub
   * 立即重新打开写入后验证过的项目。本层只做 UI 会话切换，冲突和完整性
   * 已由 ContinuationService 在项目仓储层处理。
   */
  private subscribeContinuationRestore(): void {
    if (this.continuationEventSubscribed) {
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    hostContext.eventHub.on(LUMEN_CONTINUATION_EVENT, (_noticeJson: string) => {
      this.applyPendingContinuationRestore();
    });
    this.continuationEventSubscribed = true;
  }

  private applyPendingContinuationRestore(): boolean {
    const notice = ContinuationService.consumePendingRestoreNotice();
    if (notice === undefined) {
      return false;
    }
    if (!this.restoreSessionFromLocal(notice.projectId)) {
      this.importMessage = '接续项目已到达，但本机项目快照无法打开';
      return true;
    }
    this.currentView = 'editor';
    this.editorStatusMessage = notice.message;
    this.importMessage = notice.missingAssetLabels.length === 0
      ? `已从其他设备接续：${notice.projectName}`
      : `需要重新定位 ${notice.missingAssetLabels.length} 项原片/外部素材`;
    if (notice.workflowSummary !== '') {
      this.workflowStatusMessage = notice.workflowSummary;
    }
    return true;
  }

  /**
   * 分享 URI 在 EntryAbility 收到后已立即复制进沙箱。页面只消费
   * 持久回执：单张复用现有新建/追加逻辑，多张等用户选定专项
   * 工作流后才建立 AssetSet，不默认猜测 HDR 或堆栈。
   */
  private subscribeExternalImport(): void {
    if (this.externalImportEventSubscribed) {
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    hostContext.eventHub.on(LUMEN_EXTERNAL_IMPORT_EVENT, (_acceptedCount: number) => {
      this.applyPendingExternalImport();
    });
    this.externalImportEventSubscribed = true;
  }

  private applyPendingExternalImport(): boolean {
    if (this.activeImportAction !== '' || this.workflowInFlight || this.externalWorkflowReceiptId !== '') {
      return false;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return false;
    }
    const receipt: ExternalImportReceipt | undefined = ExternalImportService.consumePendingReceipt();
    if (receipt === undefined) {
      return false;
    }
    if (receipt.mode === 'single' && receipt.asset !== undefined) {
      this.handleImportResult(receipt.asset, receipt.message, 'external');
      this.importMessage = receipt.message;
      ExternalImportService.acknowledgeReceipt(hostContext, receipt.receiptId);
      return true;
    }
    if (receipt.mode === 'multiple' && receipt.inboxUris.length > 1) {
      this.externalWorkflowReceiptId = receipt.receiptId;
      this.externalWorkflowInboxUris = receipt.inboxUris.slice();
      this.importMessage = receipt.message;
      this.workflowStatusMessage = '点击 HDR、景深、堆栈、全景、银河或延时，已接收照片会直接进入素材审阅';
      return true;
    }
    this.importMessage = receipt.message;
    this.editorStatusMessage = receipt.message;
    ExternalImportService.acknowledgeReceipt(hostContext, receipt.receiptId);
    return true;
  }

  private scheduleAutoSave(): void {
    if (this.autoSaveTimer >= 0) {
      clearTimeout(this.autoSaveTimer);
    }
    this.autoSaveTimer = setTimeout(() => {
      this.autoSaveTimer = -1;
      if (this.editorSession.dirty) {
        void this.saveSessionToFile(true);
      }
    }, 1200);
  }

  private updateHistoryState(): void {
    this.canUndo = this.editorHistoryCursor > 0;
    this.canRedo = this.editorHistoryCursor < this.editorHistory.length - 1 && this.editorHistory.length > 0;
  }

  private restoreHistorySession(targetIndex: number): void {
    if (targetIndex < 0 || targetIndex >= this.editorHistory.length) {
      this.editorStatusMessage = '历史记录索引越界';
      return;
    }

    const targetSession = EditorSessionService.cloneSession(this.editorHistory[targetIndex]);
    this.editorHistoryCursor = targetIndex;
    this.editorSession = targetSession;
    ContinuationService.publishActiveSession(targetSession);
    this.editorStatusMessage = `已回到历史记录 ${targetIndex + 1}/${this.editorHistory.length}`;
    this.updateHistoryState();
    this.requestSelectedAdjustmentPreview(0);
    this.requestCanvasCompositePreview(targetSession, 0, true);
  }

  private documentPreviewSignature(session: EditorSession): string {
    try {
      return JSON.stringify(session.document);
    } catch (_error) {
      return `${session.document.projectId}-${session.document.layers.length}-${session.document.documentVersion}`;
    }
  }

  private requestCanvasCompositePreview(
    session: EditorSession,
    delay: number = 160,
    force: boolean = false
  ): void {
    const signature = this.documentPreviewSignature(session);
    if (!force && signature === this.canvasCompositePreviewSignature) {
      return;
    }
    this.canvasCompositePreviewSignature = signature;
    this.canvasCompositePreviewStale = true;
    if (this.canvasCompositePreviewTimer >= 0) {
      clearTimeout(this.canvasCompositePreviewTimer);
      this.canvasCompositePreviewTimer = -1;
    }
    if (this.canvasCompositePreviewToken !== undefined) {
      CanvasCompositePreviewService.cancel(this.canvasCompositePreviewToken);
    }
    this.canvasCompositePreviewVersion += 1;
    const token = CanvasCompositePreviewService.createToken(this.canvasCompositePreviewVersion);
    const snapshot = EditorSessionService.cloneSession(session);
    this.canvasCompositePreviewToken = token;
    this.canvasCompositePreviewTimer = setTimeout(() => {
      this.canvasCompositePreviewTimer = -1;
      void this.renderCanvasCompositePreview(snapshot, token);
    }, Math.max(0, delay));
  }

  private sessionHasVisibleRaw(session: EditorSession): boolean {
    const hierarchy = buildLayerHierarchy(session.document.layers);
    if (!hierarchy.valid) {
      return false;
    }
    const visibleIndexes = collectEffectivelyVisibleLayerIndexes(session.document.layers, hierarchy);
    for (let index = 0; index < visibleIndexes.length; index += 1) {
      if (session.document.layers[visibleIndexes[index]].type === 'RAW') {
        return true;
      }
    }
    return false;
  }

  private sessionHasStructuredLayers(session: EditorSession): boolean {
    for (let index = 0; index < session.document.layers.length; index += 1) {
      const layer = session.document.layers[index];
      const type = layer.type;
      if (type === GROUP_LAYER_TYPE || type === ADJUSTMENT_LAYER_TYPE) {
        return true;
      }
      if (layer.clipToBelow === true || (layer.glow ?? 0) > 0 ||
        (layer.highlightBloom ?? 0) > 0 || (layer.gradientSmoothing ?? 0) > 0) {
        return true;
      }
    }
    return false;
  }

  private async renderCanvasCompositePreview(
    snapshot: EditorSession,
    token: CanvasCompositePreviewToken
  ): Promise<void> {
    if (this.sessionHasVisibleRaw(snapshot)) {
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    try {
      const result = await CanvasCompositePreviewService.render(hostContext, snapshot, 900, token);
      if (token.cancelled || this.canvasCompositePreviewToken !== token) {
        return;
      }
      this.publishCanvasCompositePreview(result);
    } catch (error) {
      const previewError = error as CanvasCompositePreviewError;
      if (previewError.code === 'CANCELLED' || previewError.code === 'STALE_REQUEST') {
        return;
      }
      if (this.sessionHasStructuredLayers(snapshot) && this.canvasCompositePreviewToken === token) {
        this.editorStatusMessage = `画布预览暂不可用：${previewError.message}`;
      }
    }
  }

  private publishCanvasCompositePreview(result: CanvasCompositePreviewResult): void {
    if (result.version !== this.canvasCompositePreviewVersion) {
      return;
    }
    this.canvasCompositePreviewUri = result.uri;
    this.canvasCompositePreviewStale = false;
  }

  private requestSelectedAdjustmentPreview(delay: number = 120): void {
    if (this.adjustmentPreviewTimer >= 0) {
      clearTimeout(this.adjustmentPreviewTimer);
    }
    this.adjustmentPreviewTimer = setTimeout(() => {
      this.adjustmentPreviewTimer = -1;
      void this.renderSelectedAdjustmentPreview();
    }, Math.max(0, delay));
  }

  private async renderSelectedAdjustmentPreview(): Promise<void> {
    const layerId = this.editorSession.selectedLayerId;
    const layer = this.getEditorLayer(layerId);
    if (layer === undefined || layer.assetUri.trim() === '') {
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    const previousToken = this.adjustmentPreviewTokens.get(layerId);
    if (previousToken !== undefined) {
      AdjustmentPreviewService.cancel(previousToken);
    }
    this.adjustmentPreviewVersion += 1;
    const token = AdjustmentPreviewService.createToken(this.adjustmentPreviewVersion);
    this.adjustmentPreviewTokens.set(layerId, token);
    try {
      // 编辑画布的逻辑长边为 900px。1200px 预览足以覆盖屏幕观察，同时把
      // API 23 设备上的解码、逐像素处理和编码时间控制在可交互范围内；导出
      // 仍始终使用原始像素，不受此预览尺寸影响。
      const result = await AdjustmentPreviewService.render(hostContext, layer, 1200, token);
      if (token.cancelled || this.adjustmentPreviewTokens.get(layerId) !== token) {
        return;
      }
      this.publishAdjustmentPreview(result);
    } catch (error) {
      const previewError = error as AdjustmentPreviewError;
      if (previewError.code === 'CANCELLED' || previewError.code === 'STALE_REQUEST') {
        return;
      }
      this.editorStatusMessage = previewError.message === '' ? '无法刷新精调预览' : previewError.message;
    }
  }

  private publishAdjustmentPreview(result: AdjustmentPreviewResult): void {
    const retained: AdjustmentPreviewEntry[] = [];
    for (let index = 0; index < this.adjustmentPreviews.length; index += 1) {
      if (this.adjustmentPreviews[index].layerId !== result.layerId) {
        retained.push(this.adjustmentPreviews[index]);
      }
    }
    if (!result.usedOriginalSource && result.uri !== result.sourceUri) {
      retained.push({
        layerId: result.layerId,
        sourceUri: result.sourceUri,
        uri: result.uri,
        version: result.version
      });
    }
    this.adjustmentPreviews = retained;
  }

  private removeAdjustmentPreview(layerId: string, removeFile: boolean = true): void {
    const token = this.adjustmentPreviewTokens.get(layerId);
    if (token !== undefined) {
      AdjustmentPreviewService.cancel(token);
      this.adjustmentPreviewTokens.delete(layerId);
    }
    const retained: AdjustmentPreviewEntry[] = [];
    for (let index = 0; index < this.adjustmentPreviews.length; index += 1) {
      if (this.adjustmentPreviews[index].layerId !== layerId) {
        retained.push(this.adjustmentPreviews[index]);
      }
    }
    this.adjustmentPreviews = retained;
    if (removeFile) {
      const hostContext = this.getUIContext().getHostContext();
      if (hostContext !== undefined) {
        AdjustmentPreviewService.invalidateLayer(hostContext, layerId);
      }
    }
  }

  private canUndoHistory(): boolean {
    return this.editorHistoryCursor > 0;
  }

  private canRedoHistory(): boolean {
    return this.editorHistoryCursor >= 0 && this.editorHistoryCursor < this.editorHistory.length - 1;
  }

  private openHome(): void {
    if (this.editorSession.dirty) {
      this.showLeaveProjectDialog = true;
      return;
    }
    this.currentView = 'home';
  }

  private openEditor(): void {
    if (!this.hasLocalProject || this.projectSummaries.length === 0) {
      this.importMessage = '还没有最近项目，请先导入照片或新建画布';
      return;
    }
    this.openProject(this.projectSummaries[0].projectId);
  }

  private openProject(projectId: string): void {
    if (!this.restoreSessionFromLocal(projectId)) {
      this.importMessage = '项目无法打开，文件可能已移动或损坏';
      return;
    }
    this.currentView = 'editor';
  }

  private discardAndOpenHome(): void {
    this.showLeaveProjectDialog = false;
    this.restoreSessionFromLocal(this.editorSession.document.projectId);
    this.currentView = 'home';
  }

  private async saveAndOpenHome(): Promise<void> {
    await this.saveSessionToFile();
    if (!this.editorSession.dirty) {
      this.showLeaveProjectDialog = false;
      this.currentView = 'home';
    }
  }

  private openNewCanvasDialog(): void {
    if (!this.presentGateDecision(FeatureGateService.createProject(
      this.remoteAccessState,
      this.projectSummaries.length
    ))) {
      return;
    }
    this.newCanvasWidth = 6000;
    this.newCanvasHeight = 4000;
    this.newCanvasProfile = 'sRGB';
    this.newCanvasMessage = '';
    this.showNewCanvasDialog = true;
  }

  private createBlankEditorProject(): void {
    try {
      const newSession = EditorSessionService.updateTool(
        EditorSessionService.createBlankSession(
          Math.round(this.newCanvasWidth),
          Math.round(this.newCanvasHeight),
          this.newCanvasProfile
        ),
        '浏览'
      );
      this.updateEditorSession(newSession, false);
      this.resetHistory(newSession);
      this.syncSelectedLayerDraft(newSession);
      this.editorStatusMessage = `已创建 ${newSession.document.width} × ${newSession.document.height} 空白项目`;
      this.importedAsset = EMPTY_IMPORTED_ASSET;
      this.hasImportedAsset = false;
      this.importMessage = '空白项目尚未导入素材';
      this.rawProbeResult = EMPTY_RAW_RESULT;
      this.rawProbeMessage = '导入素材后可读取照片信息';
      this.hasLocalProject = true;
      this.showNewCanvasDialog = false;
      this.currentView = 'editor';
      void this.saveSessionToFile();
      const properties: Record<string, AnalyticsPropertyValue> = {};
      properties['source'] = 'blank';
      properties['width'] = newSession.document.width;
      properties['height'] = newSession.document.height;
      this.trackAnalytics('project_create', properties);
    } catch (error) {
      this.newCanvasMessage = (error as Error).message;
    }
  }

  private async importFromPrimaryEntry(): Promise<void> {
    await this.importFromFilePicker();
  }

  private canImportIntoCurrentView(): boolean {
    if (this.currentView === 'home') {
      return this.presentGateDecision(FeatureGateService.createProject(
        this.remoteAccessState,
        this.projectSummaries.length
      ));
    }
    if (this.currentView === 'editor') {
      return this.presentGateDecision(FeatureGateService.addLayer(
        this.remoteAccessState,
        this.editorSession.document.layers.length
      ));
    }
    return true;
  }

  private createEditorProjectFromAsset(asset: ImportedAsset): void {
    const createdSession = EditorSessionService.updateTool(EditorSessionService.createSessionFromAsset(asset), '浏览');
    this.updateEditorSession(createdSession, false);
    this.resetHistory(createdSession);
    this.syncSelectedLayerDraft(createdSession);
    this.editorStatusMessage = `已用 ${asset.fileName} 创建编辑项目`;
    this.hasLocalProject = true;
    this.currentView = 'editor';
    void this.saveSessionToFile();
  }

  private appendAssetToEditor(asset: ImportedAsset): void {
    if (!this.presentGateDecision(FeatureGateService.addLayer(
      this.remoteAccessState,
      this.editorSession.document.layers.length
    ))) {
      return;
    }
    const nextSession = EditorSessionService.appendAssetAsLayer(this.editorSession, asset);
    this.updateEditorSession(nextSession);
    this.syncSelectedLayerDraft(nextSession);
    this.editorStatusMessage = `已追加图层：${asset.fileName}`;
    this.currentView = 'editor';
  }

  private async createBlankLayer(): Promise<void> {
    if (!this.presentGateDecision(FeatureGateService.addLayer(
      this.remoteAccessState,
      this.editorSession.document.layers.length
    ))) {
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      this.editorStatusMessage = '无法创建图层，请重新打开项目后再试';
      return;
    }
    try {
      const assetUri = await BlankLayerService.createTransparentAsset(hostContext);
      const nextSession = EditorSessionService.addBlankLayer(this.editorSession, assetUri);
      this.updateEditorSession(nextSession);
      this.syncSelectedLayerDraft(nextSession);
      this.editorStatusMessage = `已新建透明图层：${this.getEditorLayerName(nextSession.selectedLayerId)}`;
    } catch (error) {
      this.editorStatusMessage = (error as Error).message;
    }
  }

  private appendTextFontChoice(choices: FontChoice[], choice: FontChoice): void {
    for (let index = 0; index < choices.length; index += 1) {
      if (choices[index].id === choice.id ||
        (choices[index].family === choice.family && choices[index].uri === choice.uri)) {
        return;
      }
    }
    choices.push(choice);
  }

  private refreshTextFontChoices(): void {
    const choices: FontChoice[] = [FontRepositoryService.defaultChoice()];
    if (this.textLayerFontSource !== 'default') {
      this.appendTextFontChoice(choices, {
        id: `${this.textLayerFontSource}:${this.textLayerFontUri}`,
        label: this.textLayerFontFamily,
        family: this.textLayerFontFamily,
        uri: this.textLayerFontUri,
        source: this.textLayerFontSource
      });
    }
    try {
      const fontManager = this.getUIContext().getFont();
      const names = fontManager.getSystemFontList();
      // 部分 2-in-1 设备会返回同一字体的多个样式；去重后最多展示 96 个，避免面板过载。
      for (let index = 0; index < names.length && choices.length < 97; index += 1) {
        try {
          const info = fontManager.getFontByName(names[index]);
          const choice = FontRepositoryService.systemChoice(
            names[index],
            info.family === '' ? info.fullName : info.family,
            info.path
          );
          if (choice !== undefined) {
            this.appendTextFontChoice(choices, choice);
          }
        } catch (_fontError) {
        }
      }
    } catch (_error) {
      // Pad 可能不开放系统字体枚举；系统默认与文件导入仍然可用。
    }
    this.textLayerFontChoices = choices;
  }

  private selectTextFont(choice: FontChoice): void {
    this.textLayerFontFamily = choice.family;
    this.textLayerFontUri = choice.uri;
    this.textLayerFontSource = choice.source;
    this.generalLayerMessage = choice.source === 'default'
      ? '使用系统默认字体' : `已选择字体：${choice.family}`;
  }

  private isTextFontSelected(choice: FontChoice): boolean {
    return choice.source === this.textLayerFontSource && choice.uri === this.textLayerFontUri &&
      choice.family === this.textLayerFontFamily;
  }

  private async importTextFont(): Promise<void> {
    if (this.textLayerFontImportBusy || this.generalLayerBusy) {
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      this.generalLayerMessage = '无法访问本机字体目录，请重新打开项目';
      return;
    }
    this.textLayerFontImportBusy = true;
    this.generalLayerMessage = '请选择 TTF 或 OTF 字体文件';
    try {
      const options = new picker.DocumentSelectOptions();
      options.fileSuffixFilters = ['字体|ttf,otf'];
      options.maxSelectNumber = 1;
      const uris = await new picker.DocumentViewPicker(hostContext).select(options);
      if (uris.length === 0) {
        this.generalLayerMessage = '已取消导入字体';
        return;
      }
      const choice = await FontRepositoryService.importFont(hostContext, uris[0]);
      try {
        this.getUIContext().getFont().registerFont({
          familyName: choice.family,
          familySrc: choice.uri
        });
      } catch (_registerError) {
        // Drawing 栅格器已验证字体；UI 注册失败不影响文字 PNG 与导出一致性。
      }
      this.selectTextFont(choice);
      const choices = this.textLayerFontChoices.slice();
      this.appendTextFontChoice(choices, choice);
      this.textLayerFontChoices = choices;
      this.generalLayerMessage = `已导入字体：${choice.family}`;
    } catch (error) {
      this.generalLayerMessage = (error as Error).message;
    } finally {
      this.textLayerFontImportBusy = false;
    }
  }

  private openTextLayerDialog(editSelected: boolean = false): void {
    if (!editSelected && !this.presentGateDecision(FeatureGateService.addLayer(
      this.remoteAccessState,
      this.editorSession.document.layers.length
    ))) {
      return;
    }
    const selected = this.getEditorLayer(this.editorSession.selectedLayerId);
    this.generalLayerEditingId = editSelected && selected !== undefined && selected.type === '文字'
      ? selected.id
      : '';
    this.textLayerContent = this.generalLayerEditingId !== '' ? (selected?.textContent ?? '文字') : '文字';
    this.textLayerFontSize = this.generalLayerEditingId !== '' ? (selected?.fontSize ?? 64) : 64;
    this.textLayerColor = this.generalLayerEditingId !== '' ? (selected?.textColor ?? '#FFFFFF') : '#FFFFFF';
    this.textLayerFontFamily = this.generalLayerEditingId !== ''
      ? (selected?.textFontFamily ?? 'HarmonyOS Sans') : 'HarmonyOS Sans';
    this.textLayerFontUri = this.generalLayerEditingId !== '' ? (selected?.textFontUri ?? '') : '';
    const storedFontSource = this.generalLayerEditingId !== '' ? (selected?.textFontSource ?? 'default') : 'default';
    this.textLayerFontSource = storedFontSource === 'system' || storedFontSource === 'imported'
      ? storedFontSource : 'default';
    this.textLayerFontWeight = this.generalLayerEditingId !== '' ? (selected?.textFontWeight ?? 'regular') : 'regular';
    this.textLayerAlignment = this.generalLayerEditingId !== '' ? (selected?.textAlignment ?? 'left') : 'left';
    this.textLayerLetterSpacing = this.generalLayerEditingId !== '' ? (selected?.textLetterSpacing ?? 0) : 0;
    this.textLayerLineHeight = this.generalLayerEditingId !== '' ? (selected?.textLineHeight ?? 1.35) : 1.35;
    this.textLayerShadowEnabled = this.generalLayerEditingId !== '' ? (selected?.textShadowEnabled ?? false) : false;
    this.textLayerShadowColor = this.generalLayerEditingId !== '' ? (selected?.textShadowColor ?? '#80000000') : '#80000000';
    this.textLayerShadowBlur = this.generalLayerEditingId !== '' ? (selected?.textShadowBlur ?? 8) : 8;
    this.textLayerShadowOffsetX = this.generalLayerEditingId !== '' ? (selected?.textShadowOffsetX ?? 4) : 4;
    this.textLayerShadowOffsetY = this.generalLayerEditingId !== '' ? (selected?.textShadowOffsetY ?? 4) : 4;
    this.generalLayerMessage = '';
    this.refreshTextFontChoices();
    if (this.textLayerFontSource === 'imported' && this.textLayerFontUri !== '') {
      try {
        this.getUIContext().getFont().registerFont({
          familyName: this.textLayerFontFamily,
          familySrc: this.textLayerFontUri
        });
      } catch (_error) {
      }
    }
    this.generalLayerDialogMode = 'text';
  }

  private openShapeLayerDialog(editSelected: boolean = false): void {
    if (!editSelected && !this.presentGateDecision(FeatureGateService.addLayer(
      this.remoteAccessState,
      this.editorSession.document.layers.length
    ))) {
      return;
    }
    const selected = this.getEditorLayer(this.editorSession.selectedLayerId);
    this.generalLayerEditingId = editSelected && selected !== undefined && selected.type === '形状'
      ? selected.id
      : '';
    this.shapeLayerType = this.generalLayerEditingId !== '' ? (selected?.shapeType ?? 'rectangle') : 'rectangle';
    this.shapeLayerFillColor = this.generalLayerEditingId !== '' ? (selected?.fillColor ?? '#2C8CFF') : '#2C8CFF';
    this.shapeLayerStrokeColor = this.generalLayerEditingId !== '' ? (selected?.strokeColor ?? '#FFFFFF') : '#FFFFFF';
    this.shapeLayerStrokeWidth = this.generalLayerEditingId !== '' ? (selected?.strokeWidth ?? 0) : 0;
    this.shapeLayerWidth = this.generalLayerEditingId !== '' ? (selected?.rasterWidth ?? 640) : 640;
    this.shapeLayerHeight = this.generalLayerEditingId !== '' ? (selected?.rasterHeight ?? 360) : 360;
    this.generalLayerMessage = '';
    this.generalLayerDialogMode = 'shape';
  }

  private async confirmGeneralLayer(): Promise<void> {
    if (this.generalLayerBusy || this.generalLayerDialogMode === '') {
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      this.generalLayerMessage = '无法访问本地素材目录，请重新打开项目';
      return;
    }
    this.generalLayerBusy = true;
    try {
      let nextSession: EditorSession;
      if (this.generalLayerDialogMode === 'text') {
        const spec: TextRasterSpec = {
          content: this.textLayerContent,
          fontSize: Math.round(this.textLayerFontSize),
          color: this.textLayerColor.trim(),
          fontFamily: this.textLayerFontFamily,
          fontUri: this.textLayerFontUri,
          fontSource: this.textLayerFontSource,
          fontWeight: this.textLayerFontWeight,
          alignment: this.textLayerAlignment,
          letterSpacing: this.textLayerLetterSpacing,
          lineHeight: this.textLayerLineHeight,
          shadowEnabled: this.textLayerShadowEnabled,
          shadowColor: this.textLayerShadowColor.trim(),
          shadowBlur: this.textLayerShadowBlur,
          shadowOffsetX: this.textLayerShadowOffsetX,
          shadowOffsetY: this.textLayerShadowOffsetY
        };
        nextSession = this.generalLayerEditingId === ''
          ? await GeneralLayerService.createTextLayer(hostContext, this.editorSession, spec)
          : await GeneralLayerService.updateTextLayer(hostContext, this.editorSession, this.generalLayerEditingId, spec);
      } else {
        const spec: ShapeRasterSpec = {
          shapeType: this.shapeLayerType,
          fillColor: this.shapeLayerFillColor.trim(),
          width: Math.round(this.shapeLayerWidth),
          height: Math.round(this.shapeLayerHeight),
          strokeColor: this.shapeLayerStrokeColor.trim(),
          strokeWidth: this.shapeLayerStrokeWidth
        };
        nextSession = this.generalLayerEditingId === ''
          ? await GeneralLayerService.createShapeLayer(hostContext, this.editorSession, spec)
          : await GeneralLayerService.updateShapeLayer(hostContext, this.editorSession, this.generalLayerEditingId, spec);
      }
      const wasEditing = this.generalLayerEditingId !== '';
      const layerKind = this.generalLayerDialogMode === 'text' ? '文字' : '形状';
      this.updateEditorSession(nextSession);
      this.syncSelectedLayerDraft(nextSession);
      this.generalLayerDialogMode = '';
      this.generalLayerEditingId = '';
      this.editorStatusMessage = wasEditing ? `已更新${layerKind}图层` : `已添加${layerKind}图层`;
    } catch (error) {
      this.generalLayerMessage = (error as Error).message;
    } finally {
      this.generalLayerBusy = false;
    }
  }

  private selectEditorLayer(layerId: string): void {
    const orderedLayerIds = this.editorLayerDisplayItems().map((item: LayerDisplayItem): string => item.layer.id);
    let nextSession: EditorSession;
    if (this.desktopShiftPressed) {
      nextSession = EditorSessionService.updateLayerSelection(this.editorSession, layerId, 'range', orderedLayerIds);
    } else if (this.desktopMetaPressed || this.desktopControlPressed) {
      nextSession = EditorSessionService.updateLayerSelection(this.editorSession, layerId, 'toggle', orderedLayerIds);
    } else {
      nextSession = EditorSessionService.updateLayerSelection(this.editorSession, layerId, 'replace', orderedLayerIds);
    }
    this.updateEditorSession(nextSession, false);
    this.syncSelectedLayerDraft(nextSession);
    const selected = this.getEditorLayer(layerId);
    if (selected !== undefined && selected.type === ADJUSTMENT_LAYER_TYPE && this.editorAdjustSection === 'geometry') {
      this.editorAdjustSection = 'tone';
    }
    const selectedCount = EditorSessionService.getSelectedLayerIds(nextSession).length;
    this.editorStatusMessage = selectedCount > 1 ? `已选择 ${selectedCount} 个图层` : `当前图层：${this.getEditorLayerName(layerId)}`;
  }

  private isEditorLayerSelected(layerId: string): boolean {
    return EditorSessionService.getSelectedLayerIds(this.editorSession).indexOf(layerId) >= 0;
  }

  private selectedEditorLayerCount(): number {
    return EditorSessionService.getSelectedLayerIds(this.editorSession).length;
  }

  private alignEditorSelection(alignment: LayerAlignment, label: string): void {
    if (this.selectedEditorLayerCount() < 2) {
      this.editorStatusMessage = '请先按 Shift 或 Cmd/Ctrl 选择至少两个图层';
      return;
    }
    const nextSession = EditorSessionService.alignSelectedLayers(this.editorSession, alignment);
    if (nextSession === this.editorSession) {
      this.editorStatusMessage = '所选图层无法对齐，请检查是否被锁定';
      return;
    }
    this.updateEditorSession(nextSession);
    this.editorStatusMessage = `已${label} ${this.selectedEditorLayerCount()} 个图层`;
  }

  private distributeEditorSelection(direction: LayerDistribution, label: string): void {
    if (this.selectedEditorLayerCount() < 3) {
      this.editorStatusMessage = '均匀分布需要至少三个未锁定图层';
      return;
    }
    const nextSession = EditorSessionService.distributeSelectedLayers(this.editorSession, direction);
    if (nextSession === this.editorSession) {
      this.editorStatusMessage = '所选图层无法分布，请检查是否被锁定';
      return;
    }
    this.updateEditorSession(nextSession);
    this.editorStatusMessage = `已${label} ${this.selectedEditorLayerCount()} 个图层`;
  }

  private syncSelectedLayerDraft(session: EditorSession): void {
    this.isEditingLayerName = false;
    this.layerNameDraft = this.getEditorLayerName(session.selectedLayerId);
  }

  private selectEditorPanel(panelName: string): void {
    const normalizedPanel = this.normalizeActivePanel(panelName);
    const nextSession = EditorSessionService.updateActivePanel(this.editorSession, normalizedPanel);
    this.updateEditorSession(nextSession, false);
  }

  private getEditorLayerName(layerId: string): string {
    const matchedLayers = this.editorSession.document.layers.filter((layer: EditorLayer) => layer.id === layerId);
    return matchedLayers.length > 0 ? matchedLayers[0].name : '未选中图层';
  }

  private getEditorLayer(layerId: string): EditorLayer | undefined {
    const matchedLayers = this.editorSession.document.layers.filter((layer: EditorLayer) => layer.id === layerId);
    if (matchedLayers.length === 0) {
      return undefined;
    }
    return matchedLayers[0];
  }

  private hasSelectedEditorLayer(): boolean {
    return this.getEditorLayer(this.editorSession.selectedLayerId) !== undefined;
  }

  private isSelectedLayerType(type: string): boolean {
    const layer = this.getEditorLayer(this.editorSession.selectedLayerId);
    return layer !== undefined && layer.type === type;
  }

  private isSelectedLayerGroup(): boolean {
    return this.isSelectedLayerType(GROUP_LAYER_TYPE);
  }

  private isSelectedAdjustmentLayer(): boolean {
    return this.isSelectedLayerType(ADJUSTMENT_LAYER_TYPE);
  }

  private selectedInspectorTitle(): string {
    if (this.isSelectedLayerGroup()) {
      return '图层组';
    }
    if (this.isSelectedAdjustmentLayer()) {
      return '调整图层';
    }
    return '图像与变换';
  }

  private hasRawSourceForDevelopment(): boolean {
    const selected = this.getEditorLayer(this.editorSession.selectedLayerId);
    return (selected !== undefined && (selected.type === 'RAW' || selected.rawSourceUri !== undefined)) ||
      (this.hasImportedAsset && this.importedAsset.isRawCandidate);
  }

  private getExportPreviewUri(): string {
    if (!this.canvasCompositePreviewStale && this.canvasCompositePreviewUri.trim() !== '') {
      return this.canvasCompositePreviewUri;
    }
    // 含组或调整图层时，单独显示某个像素图层会把最终效果误导成导出结果。
    // 合成预览刷新期间宁可显示占位，也不回退到错误的单层预览。
    if (this.sessionHasStructuredLayers(this.editorSession)) {
      return '';
    }
    const selectedLayer = this.getEditorLayer(this.editorSession.selectedLayerId);
    if (selectedLayer !== undefined && selectedLayer.visible && selectedLayer.assetUri !== '' && selectedLayer.type !== 'RAW') {
      return selectedLayer.assetUri;
    }
    const hierarchy = buildLayerHierarchy(this.editorSession.document.layers);
    const visibleIndexes = collectEffectivelyVisibleLayerIndexes(this.editorSession.document.layers, hierarchy);
    for (let index = visibleIndexes.length - 1; index >= 0; index -= 1) {
      const layer = this.editorSession.document.layers[visibleIndexes[index]];
      if (layer.assetUri.trim() !== '' && layer.type !== 'RAW') {
        return layer.assetUri;
      }
    }
    return '';
  }

  private hasRenderableImage(): boolean {
    const hierarchy = buildLayerHierarchy(this.editorSession.document.layers);
    if (!hierarchy.valid) {
      return false;
    }
    const visibleIndexes = collectEffectivelyVisibleLayerIndexes(this.editorSession.document.layers, hierarchy);
    for (let index = 0; index < visibleIndexes.length; index += 1) {
      const layer = this.editorSession.document.layers[visibleIndexes[index]];
      if (layer.assetUri.trim() !== '' && layer.type !== 'RAW') {
        return true;
      }
    }
    return false;
  }

  private getSelectedEditorLayerOpacityText(): string {
    const layer = this.getEditorLayer(this.editorSession.selectedLayerId);
    if (layer === undefined) {
      return '未选中';
    }
    return `${Math.round(layer.opacity * 100)}%`;
  }

  private getSelectedEditorLayerOpacityValue(): number {
    const layer = this.getEditorLayer(this.editorSession.selectedLayerId);
    return layer === undefined ? 100 : Math.round(layer.opacity * 100);
  }

  private normalizeActivePanel(panelName: string): string {
    return panelName === '' || panelName === '属性' ? '检查器' : panelName;
  }

  private zoomEditorCanvas(delta: number): void {
    const nextZoom = Math.max(0.25, Math.min(4, this.editorSession.viewport.zoom + delta));
    const nextSession = EditorSessionService.updateViewport(this.editorSession, {
      zoom: nextZoom,
      offsetX: this.editorSession.viewport.offsetX,
      offsetY: this.editorSession.viewport.offsetY,
      rotation: this.editorSession.viewport.rotation
    });
    this.updateEditorSession(nextSession, false);
  }

  private resetEditorCanvas(): void {
    const resetSession = EditorSessionService.updateViewport(this.editorSession, {
      zoom: 1,
      offsetX: 0,
      offsetY: 0,
      rotation: 0
    });
    this.updateEditorSession(resetSession, false);
    this.editorLastPanOffsetX = 0;
    this.editorLastPanOffsetY = 0;
    this.editorStatusMessage = '画布已恢复为 100%';
  }

  private startCanvasPinch(): void {
    this.canvasPinchStartZoom = this.editorSession.viewport.zoom;
  }

  private updateCanvasPinch(event: GestureEvent): void {
    const nextZoom = Math.max(0.25, Math.min(4, this.canvasPinchStartZoom * event.scale));
    this.updateEditorSession(EditorSessionService.updateViewport(this.editorSession, {
      zoom: nextZoom,
      offsetX: this.editorSession.viewport.offsetX,
      offsetY: this.editorSession.viewport.offsetY,
      rotation: this.editorSession.viewport.rotation
    }), false);
  }

  private finishCanvasPinch(): void {
    this.editorStatusMessage = `画布缩放：${Math.round(this.editorSession.viewport.zoom * 100)}%`;
  }

  private applyDesktopCanvasPan(deltaX: number, deltaY: number): void {
    const viewportZoom = Math.max(0.25, this.editorSession.viewport.zoom);
    this.updateEditorSession(EditorSessionService.updateViewport(this.editorSession, {
      zoom: this.editorSession.viewport.zoom,
      offsetX: this.editorSession.viewport.offsetX + deltaX / viewportZoom,
      offsetY: this.editorSession.viewport.offsetY + deltaY / viewportZoom,
      rotation: this.editorSession.viewport.rotation
    }), false);
  }

  private zoomDesktopCanvasAt(pointerX: number, pointerY: number, zoomFactor: number): void {
    const nextViewport = zoomDesktopViewportAroundPointer(
      this.editorSession.viewport,
      this.editorSession.viewport.zoom * zoomFactor,
      pointerX,
      pointerY,
      this.viewportWidth,
      this.viewportHeight
    );
    this.updateEditorSession(EditorSessionService.updateViewport(this.editorSession, {
      zoom: nextViewport.zoom,
      offsetX: nextViewport.offsetX,
      offsetY: nextViewport.offsetY,
      rotation: this.editorSession.viewport.rotation
    }), false);
    this.editorStatusMessage = `画布缩放：${Math.round(nextViewport.zoom * 100)}%`;
  }

  private handleEditorCanvasAxis(event: AxisEvent): void {
    if (event.action === AxisAction.BEGIN) {
      this.desktopAxisLastPinchScale = 1;
      return;
    }
    if (event.action === AxisAction.END || event.action === AxisAction.CANCEL) {
      this.desktopAxisLastPinchScale = 1;
      return;
    }
    if (event.action !== AxisAction.UPDATE || this.editorShortcutBlocked()) {
      return;
    }
    let pinchScale = 1;
    try {
      const reportedPinchScale = event.getPinchAxisScaleValue();
      if (reportedPinchScale > 0) {
        pinchScale = reportedPinchScale / Math.max(0.0001, this.desktopAxisLastPinchScale);
        this.desktopAxisLastPinchScale = reportedPinchScale;
      }
    } catch (_error) {
    }
    const motion: DesktopAxisMotion = resolveDesktopAxisMotion(
      event.getVerticalAxisValue(),
      event.getHorizontalAxisValue(),
      event.scrollStep,
      this.axisModifierPressed(event, 'Ctrl') || this.desktopControlPressed || this.desktopMetaPressed,
      this.axisModifierPressed(event, 'Shift') || this.desktopShiftPressed,
      pinchScale
    );
    if (Math.abs(motion.zoomFactor - 1) > 0.0001) {
      this.zoomDesktopCanvasAt(event.x, event.y, motion.zoomFactor);
      return;
    }
    if (Math.abs(motion.panX) > 0.0001 || Math.abs(motion.panY) > 0.0001) {
      this.applyDesktopCanvasPan(motion.panX, motion.panY);
      this.editorStatusMessage = '滚轮平移画布 · 按 Ctrl 滚动可缩放';
    }
  }

  private handleEditorCanvasMouse(event: MouseEvent): void {
    if (event.action === MouseAction.Hover && !this.desktopInputHintShown) {
      this.desktopInputHintShown = true;
      this.desktopInputHintVisible = true;
      this.editorStatusMessage = '桌面操作：滚轮平移，Ctrl + 滚轮缩放，空格拖拽，右键打开命令';
      this.desktopInputHintTimer = setTimeout(() => {
        this.desktopInputHintTimer = -1;
        this.desktopInputHintVisible = false;
      }, 3600);
      return;
    }
    const startsPan = event.action === MouseAction.Press &&
      (event.button === MouseButton.Middle || (event.button === MouseButton.Left && this.desktopSpacePressed));
    if (startsPan) {
      this.desktopCanvasPanActive = true;
      this.desktopCanvasLastX = event.x;
      this.desktopCanvasLastY = event.y;
      event.stopPropagation();
      return;
    }
    if (event.action === MouseAction.Move && this.desktopCanvasPanActive) {
      const deltaX = event.x - this.desktopCanvasLastX;
      const deltaY = event.y - this.desktopCanvasLastY;
      this.desktopCanvasLastX = event.x;
      this.desktopCanvasLastY = event.y;
      this.applyDesktopCanvasPan(deltaX, deltaY);
      event.stopPropagation();
      return;
    }
    if (event.action === MouseAction.Release && this.desktopCanvasPanActive) {
      this.desktopCanvasPanActive = false;
      this.desktopCanvasLastX = 0;
      this.desktopCanvasLastY = 0;
      this.editorStatusMessage = '画布位置已更新';
      event.stopPropagation();
    }
  }

  private selectLayerFromDesktopContext(layerId: string, event: MouseEvent): void {
    if (event.action !== MouseAction.Press || event.button !== MouseButton.Right ||
      this.isEditorLayerSelected(layerId)) {
      return;
    }
    const selectedSession = EditorSessionService.updateSelectedLayer(this.editorSession, layerId);
    this.updateEditorSession(selectedSession, false);
    this.syncSelectedLayerDraft(selectedSession);
  }

  private startLayerMove(layer: EditorLayer, event: GestureEvent): void {
    if (layer.locked) {
      return;
    }
    this.updatePanInputModeFromEvent(event);
    this.layerMoveBlockedByStylus = this.activePanInputType === 'stylus';
    this.layerMoveBlockedByDesktopPan = this.desktopSpacePressed || this.desktopCanvasPanActive;
    this.layerLastPanOffsetX = 0;
    this.layerLastPanOffsetY = 0;
    this.layerGestureChanged = false;
    this.layerSnapHint = '';
    if (!this.isEditorLayerSelected(layer.id)) {
      const selectedSession = EditorSessionService.updateLayerSelection(this.editorSession, layer.id, 'replace');
      this.updateEditorSession(selectedSession, false);
      this.syncSelectedLayerDraft(selectedSession);
    }
    if (this.layerMoveBlockedByStylus) {
      this.editorStatusMessage = '手写笔已保留给局部编辑；请用手指移动图层';
    } else if (this.layerMoveBlockedByDesktopPan) {
      this.editorStatusMessage = '正在平移画布';
    }
  }

  private updateLayerMove(layer: EditorLayer, event: GestureEvent): void {
    if (layer.locked || this.layerMoveBlockedByStylus || this.layerMoveBlockedByDesktopPan) {
      return;
    }

    const useStylusScale = this.activePanInputType === 'stylus';
    const deltaX = this.calculatePanStep(event.offsetX - this.layerLastPanOffsetX, useStylusScale);
    const deltaY = this.calculatePanStep(event.offsetY - this.layerLastPanOffsetY, useStylusScale);
    const viewportZoom = Math.max(0.1, this.fitCanvasScale() * this.editorSession.viewport.zoom);
    const move = EditorSessionService.moveSelectedLayersWithSnap(
      this.editorSession,
      deltaX / viewportZoom,
      deltaY / viewportZoom,
      6 / viewportZoom
    );
    this.updateEditorSession(move.session, false);
    if (move.snappedX || move.snappedY) {
      this.layerSnapHint = move.snappedX && move.snappedY ? '已吸附横纵参考线' :
        (move.snappedX ? '已吸附垂直参考线' : '已吸附水平参考线');
      this.editorStatusMessage = this.layerSnapHint;
    } else {
      this.layerSnapHint = '';
    }
    this.layerLastPanOffsetX = event.offsetX;
    this.layerLastPanOffsetY = event.offsetY;
    this.layerGestureChanged = true;
  }

  private finishLayerMove(layer: EditorLayer): void {
    if (this.layerGestureChanged) {
      // 连续拖动只在结束时写入一次撤销历史，避免每个采样点占用历史记录。
      this.pushHistory(this.editorSession);
      const selectedCount = this.selectedEditorLayerCount();
      this.editorStatusMessage = `${this.layerSnapHint === '' ? '' : `${this.layerSnapHint} · `}${
        selectedCount > 1 ? `已移动 ${selectedCount} 个图层` : `已移动图层：${layer.name}`}`;
    }
    this.layerLastPanOffsetX = 0;
    this.layerLastPanOffsetY = 0;
    this.layerGestureChanged = false;
    this.layerSnapHint = '';
    this.layerMoveBlockedByStylus = false;
    this.layerMoveBlockedByDesktopPan = false;
  }

  private startLayerPinch(layer: EditorLayer): void {
    if (layer.locked) {
      return;
    }
    this.layerPinchStartScale = layer.scaleX;
    this.layerGestureChanged = false;
    if (!this.isEditorLayerSelected(layer.id)) {
      const selectedSession = EditorSessionService.updateLayerSelection(this.editorSession, layer.id, 'replace');
      this.updateEditorSession(selectedSession, false);
    }
  }

  private updateLayerPinch(layer: EditorLayer, event: GestureEvent): void {
    if (layer.locked) {
      return;
    }
    const nextScale = Math.max(0.2, Math.min(3, this.layerPinchStartScale * event.scale));
    this.updateEditorSession(EditorSessionService.setLayerScale(this.editorSession, layer.id, nextScale), false);
    this.layerGestureChanged = true;
  }

  private finishLayerPinch(layer: EditorLayer): void {
    if (this.layerGestureChanged) {
      this.pushHistory(this.editorSession);
      this.editorStatusMessage = `已缩放图层：${layer.name}`;
    }
    this.layerGestureChanged = false;
  }

  private inspectLayerFromGesture(layerId: string): void {
    const selectedSession = EditorSessionService.updateSelectedLayer(this.editorSession, layerId);
    const inspectedSession = EditorSessionService.updateActivePanel(selectedSession, '检查器');
    this.updateEditorSession(inspectedSession, false);
    this.editorDockGroup = 'adjust';
    this.syncSelectedLayerDraft(inspectedSession);
    this.editorStatusMessage = `正在调整：${this.getEditorLayerName(layerId)}`;
  }

  private focusLayerFromLongPress(layerId: string): void {
    const selectedSession = EditorSessionService.updateSelectedLayer(this.editorSession, layerId);
    this.updateEditorSession(selectedSession, false);
    this.syncSelectedLayerDraft(selectedSession);
    this.editorStatusMessage = `已选中图层：${this.getEditorLayerName(layerId)}`;
  }

  private async importFromPhotoLibrary(): Promise<void> {
    if (this.activeImportAction !== '') {
      this.importMessage = '当前已有导入任务，请先完成或取消';
      return;
    }
    if (!this.canImportIntoCurrentView()) {
      return;
    }

    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      this.importMessage = '暂时无法打开图库，请重新进入项目后再试';
      return;
    }

    this.activeImportAction = 'photo';
    this.importMessage = '正在打开系统图库...';
    try {
      const asset = await ImportService.pickFromPhotoLibrary(hostContext);
      this.handleImportResult(asset, '图库导入已取消', 'gallery');
    } catch (error) {
      this.importMessage = ImportService.formatImportError(error as Error);
    } finally {
      this.activeImportAction = '';
      this.applyPendingExternalImport();
    }
  }

  private async importFromFilePicker(): Promise<void> {
    if (this.activeImportAction !== '') {
      this.importMessage = '当前已有导入任务，请先完成或取消';
      return;
    }
    if (!this.canImportIntoCurrentView()) {
      return;
    }

    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      this.importMessage = '暂时无法打开文件，请重新进入项目后再试';
      return;
    }

    this.activeImportAction = 'file';
    this.importMessage = '正在打开文件选择器...';
    try {
      const asset = await ImportService.pickFromFile(hostContext);
      this.handleImportResult(asset, '文件导入已取消', 'file_picker');
    } catch (error) {
      this.importMessage = ImportService.formatImportError(error as Error);
    } finally {
      this.activeImportAction = '';
      this.applyPendingExternalImport();
    }
  }

  private async importRawFromFilePicker(): Promise<void> {
    if (this.activeImportAction !== '') {
      this.importMessage = '当前已有导入任务，请先完成或取消';
      return;
    }
    if (!this.canImportIntoCurrentView()) {
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      this.importMessage = '暂时无法打开 RAW 文件选择器';
      this.openContextualFailure(
        'RAW 导入失败',
        `${this.importMessage}\n文件：尚未选择`,
        'rawCompatibility',
        '提交 RAW 兼容反馈'
      );
      return;
    }
    this.activeImportAction = 'raw';
    this.importMessage = '请选择一张相机 RAW 原片';
    try {
      const asset = await ImportService.pickRawFromFile(hostContext);
      this.handleImportResult(asset, 'RAW 导入已取消', 'file_picker');
    } catch (error) {
      this.importMessage = ImportService.formatImportError(error as Error);
      this.editorStatusMessage = this.importMessage;
      this.openContextualFailure(
        'RAW 导入失败',
        `文件选择或导入阶段未完成。\n问题：${this.importMessage}`,
        'rawCompatibility',
        '提交 RAW 兼容反馈'
      );
      const properties: Record<string, AnalyticsPropertyValue> = {};
      properties['stage'] = 'import';
      properties['failureCategory'] = this.analyticsFailureCategory(error as Error);
      properties['format'] = 'raw';
      this.trackAnalytics('raw_import_failed', properties);
    } finally {
      this.activeImportAction = '';
      this.applyPendingExternalImport();
    }
  }

  private async importFromClipboard(): Promise<void> {
    if (this.activeImportAction !== '') {
      this.importMessage = '当前已有导入任务，请先完成或取消';
      return;
    }
    if (!this.canImportIntoCurrentView()) {
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      this.importMessage = '无法访问系统剪贴板，请重新打开应用后再试';
      return;
    }

    this.activeImportAction = 'clipboard';
    this.importMessage = '正在读取剪贴板图片…';
    try {
      const asset = await ClipboardImageImportService.importFirstImage(hostContext as common.UIAbilityContext);
      this.handleImportResult(asset, '剪贴板导入已取消', 'clipboard');
    } catch (error) {
      this.importMessage = (error as Error).message;
      this.editorStatusMessage = this.importMessage;
    } finally {
      this.activeImportAction = '';
      this.applyPendingExternalImport();
    }
  }

  private handleImportResult(
    asset: ImportedAsset | undefined,
    cancelMessage: string,
    source: AnalyticsEventSource = 'file_picker'
  ): void {
    if (asset === undefined) {
      this.importMessage = cancelMessage;
      return;
    }

    this.importedAsset = asset;
    this.hasImportedAsset = true;
    this.importMessage = `${asset.source}导入成功：${asset.fileName}`;
    this.rawProbeMessage = asset.isRawCandidate ? 'RAW 已导入，可立即读取照片信息' : '图片已导入';
    this.rawProbeResult = EMPTY_RAW_RESULT;
    this.rawProbeRevision += 1;

    const createdProject = this.currentView === 'home';
    if (createdProject) {
      this.createEditorProjectFromAsset(asset);
    } else if (this.currentView === 'editor') {
      this.appendAssetToEditor(asset);
    } else {
      void this.saveSessionToFile();
    }
    if (asset.isRawCandidate) {
      this.openRawDevelopmentDialog(asset);
    }
    const importProperties: Record<string, AnalyticsPropertyValue> = {};
    importProperties['source'] = source;
    importProperties['format'] = this.analyticsMediaFormat(asset.extension);
    importProperties['createdProject'] = createdProject;
    this.trackAnalytics(asset.isRawCandidate ? 'raw_import' : 'image_import', importProperties);
    if (createdProject) {
      const projectProperties: Record<string, AnalyticsPropertyValue> = {};
      projectProperties['source'] = source;
      projectProperties['width'] = Math.max(1, this.editorSession.document.width);
      projectProperties['height'] = Math.max(1, this.editorSession.document.height);
      this.trackAnalytics('project_create', projectProperties);
    }
  }

  private openRawDevelopmentDialog(asset?: ImportedAsset): void {
    const selected = this.getEditorLayer(this.editorSession.selectedLayerId);
    const sourceUri = asset !== undefined
      ? asset.uri
      : (selected?.type === 'RAW' ? selected.assetUri : (selected?.rawSourceUri ?? this.importedAsset.uri));
    const sourceName = asset !== undefined
      ? asset.fileName
      : (selected?.rawSourceFileName ?? (this.importedAsset.isRawCandidate ? this.importedAsset.fileName : 'RAW-原片'));
    if (sourceUri === '') {
      this.editorStatusMessage = '当前项目没有可重新显影的 RAW 原片';
      return;
    }
    this.rawDevelopmentSourceUri = sourceUri;
    this.rawDevelopmentSourceFileName = sourceName;
    this.rawDevelopmentExposure = selected?.rawExposureEv ?? 0;
    this.rawDevelopmentTemperature = selected?.rawTemperatureKelvin ?? 6500;
    this.rawDevelopmentTint = selected?.rawTint ?? 0;
    this.rawDevelopmentHighlightProtection = (selected?.rawHighlightProtection ?? 0.4) * 100;
    this.rawDevelopmentOutputFormat = 'PNG';
    this.rawDevelopmentProgress = 0;
    this.rawDevelopmentPreviewOriginal = false;
    this.rawDevelopmentPreviewUriValue = '';
    this.rawDevelopmentNeutralPreviewUri = '';
    this.rawDevelopmentPreviewProgress = 0;
    this.rawDevelopmentPreviewShadowClip = 0;
    this.rawDevelopmentPreviewHighlightClip = 0;
    this.rawDevelopmentMessage = '正在生成可调节预览；原片不会被覆盖。';
    this.showRawDevelopmentDialog = true;
    this.scheduleRawDevelopmentPreview(true);
  }

  private rawDevelopmentPreviewUri(): string {
    if (this.rawDevelopmentPreviewOriginal) {
      return this.rawDevelopmentNeutralPreviewUri;
    }
    if (this.rawDevelopmentPreviewUriValue !== '') {
      return this.rawDevelopmentPreviewUriValue;
    }
    const selected = this.getEditorLayer(this.editorSession.selectedLayerId);
    if (selected !== undefined && selected.rawSourceUri === this.rawDevelopmentSourceUri &&
      selected.assetUri.trim() !== '') {
      return selected.assetUri;
    }
    return this.rawDevelopmentNeutralPreviewUri;
  }

  private rawDevelopmentPreviewConsumerId(): string {
    const projectId = this.editorSession.document.projectId.trim();
    return `raw-development:${projectId === '' ? 'unsaved' : projectId}`;
  }

  private cancelRawDevelopmentPreview(invalidate: boolean): void {
    if (this.rawDevelopmentPreviewTimer >= 0) {
      clearTimeout(this.rawDevelopmentPreviewTimer);
      this.rawDevelopmentPreviewTimer = -1;
    }
    if (this.rawDevelopmentPreviewToken !== undefined) {
      RawPreviewService.cancel(this.rawDevelopmentPreviewToken);
      this.rawDevelopmentPreviewToken = undefined;
    }
    if (invalidate) {
      RawPreviewService.invalidateConsumer(this.rawDevelopmentPreviewConsumerId());
    }
    this.rawDevelopmentPreviewBusy = false;
  }

  private scheduleRawDevelopmentPreview(immediate: boolean = false): void {
    if (!this.showRawDevelopmentDialog || this.rawDevelopmentBusy || this.rawDevelopmentSourceUri === '') {
      return;
    }
    this.cancelRawDevelopmentPreview(false);
    this.rawDevelopmentPreviewVersion += 1;
    const version = this.rawDevelopmentPreviewVersion;
    this.rawDevelopmentPreviewBusy = true;
    this.rawDevelopmentPreviewProgress = 0;
    this.rawDevelopmentPreviewTimer = setTimeout(() => {
      this.rawDevelopmentPreviewTimer = -1;
      void this.renderRawDevelopmentPreview(version);
    }, immediate ? 0 : 120);
  }

  private async renderRawDevelopmentPreview(version: number): Promise<void> {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined || !this.showRawDevelopmentDialog || version !== this.rawDevelopmentPreviewVersion) {
      this.rawDevelopmentPreviewBusy = false;
      return;
    }
    const token = RawPreviewService.createToken(this.rawDevelopmentPreviewConsumerId(), version);
    this.rawDevelopmentPreviewToken = token;
    try {
      const result: RawPreviewResult = await RawPreviewService.render({
        context: hostContext,
        uri: this.rawDevelopmentSourceUri,
        fileName: this.rawDevelopmentSourceFileName,
        maximumLongEdge: 1400,
        adjustments: {
          exposureEv: this.rawDevelopmentExposure,
          temperatureKelvin: Math.round(this.rawDevelopmentTemperature),
          tint: this.rawDevelopmentTint,
          highlightProtection: this.rawDevelopmentHighlightProtection / 100
        },
        onProgress: (progress: RawDevelopmentProgress): void => {
          if (this.rawDevelopmentPreviewToken === token && !token.cancelled) {
            this.rawDevelopmentPreviewProgress = progress.total <= 0 ? 0 : progress.completed / progress.total;
          }
        }
      }, token);
      if (this.rawDevelopmentPreviewToken !== token || token.cancelled ||
        result.requestVersion !== this.rawDevelopmentPreviewVersion || !this.showRawDevelopmentDialog) {
        return;
      }
      this.rawDevelopmentPreviewUriValue = result.uri;
      this.rawDevelopmentNeutralPreviewUri = result.neutralUri;
      this.rawDevelopmentPreviewShadowClip = result.shadowClippingRatio;
      this.rawDevelopmentPreviewHighlightClip = result.highlightClippingRatio;
      this.rawDevelopmentPreviewProgress = 1;
      this.rawDevelopmentMessage = '预览已更新；开始显影时会重新处理全分辨率原片。';
    } catch (error) {
      const previewError = error as RawPreviewError;
      if (previewError.code !== 'CANCELLED' && previewError.code !== 'STALE_REQUEST' &&
        this.rawDevelopmentPreviewToken === token) {
        this.rawDevelopmentMessage = previewError.message === ''
          ? '暂时无法生成预览，仍可尝试全分辨率显影。'
          : `预览暂不可用：${previewError.message}`;
      }
    } finally {
      if (this.rawDevelopmentPreviewToken === token) {
        this.rawDevelopmentPreviewToken = undefined;
        this.rawDevelopmentPreviewBusy = false;
      }
    }
  }

  private rawDevelopmentPreviewClippingText(): string {
    const shadow = Math.round(this.rawDevelopmentPreviewShadowClip * 1000) / 10;
    const highlight = Math.round(this.rawDevelopmentPreviewHighlightClip * 1000) / 10;
    return `显示预览接近黑场 ${shadow.toFixed(1)}% · 接近白场 ${highlight.toFixed(1)}%`;
  }

  private closeRawDevelopmentDialog(): void {
    this.cancelRawDevelopmentPreview(true);
    this.rawDevelopmentPreviewOriginal = false;
    this.showRawDevelopmentDialog = false;
  }

  private cancelRawDevelopment(): void {
    if (this.rawDevelopmentCancelToken !== undefined) {
      this.rawDevelopmentCancelToken.cancelled = true;
      this.rawDevelopmentMessage = '正在安全停止显影';
      return;
    }
    this.closeRawDevelopmentDialog();
  }

  private async confirmRawDevelopment(): Promise<void> {
    if (!this.presentGateDecision(FeatureGateService.fullWorkflow(this.remoteAccessState))) {
      return;
    }
    if (this.rawDevelopmentBusy || this.rawDevelopmentSourceUri === '') {
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      this.rawDevelopmentMessage = '无法访问本地显影目录';
      this.openContextualFailure(
        'RAW 显影失败',
        `文件：${this.rawDevelopmentSourceFileName}\n问题：${this.rawDevelopmentMessage}`,
        'rawCompatibility',
        '提交 RAW 兼容反馈'
      );
      return;
    }
    const cancelToken: RawDevelopmentCancelToken = { cancelled: false };
    this.cancelRawDevelopmentPreview(false);
    this.rawDevelopmentCancelToken = cancelToken;
    this.rawDevelopmentBusy = true;
    this.rawDevelopmentProgress = 0;
    try {
      const result: RawDevelopmentResult = await RawDevelopmentService.develop({
        context: hostContext,
        uri: this.rawDevelopmentSourceUri,
        fileName: this.rawDevelopmentSourceFileName,
        outputFormat: this.rawDevelopmentOutputFormat,
        outputBaseName: this.rawDevelopmentSourceFileName,
        allowPngFallback: true,
        adjustments: {
          exposureEv: this.rawDevelopmentExposure,
          temperatureKelvin: Math.round(this.rawDevelopmentTemperature),
          tint: this.rawDevelopmentTint,
          highlightProtection: this.rawDevelopmentHighlightProtection / 100
        },
        cancelToken
      }, (progress: RawDevelopmentProgress) => {
        this.rawDevelopmentProgress = progress.total <= 0 ? 0 : progress.completed / progress.total;
        this.rawDevelopmentMessage = progress.message;
      });
      const resultAsset = await ImportService.createManagedAsset(result.path);
      const nextSession = EditorSessionService.upsertRawDevelopmentLayer(this.editorSession, {
        asset: resultAsset,
        rawSourceUri: this.rawDevelopmentSourceUri,
        rawSourceFileName: this.rawDevelopmentSourceFileName,
        exposureEv: result.adjustments.exposureEv,
        temperatureKelvin: result.adjustments.temperatureKelvin,
        tint: result.adjustments.tint,
        highlightProtection: result.adjustments.highlightProtection,
        workingPrecision: result.workingPrecision,
        outputBitsPerChannel: result.outputBitsPerChannel
      });
      this.updateEditorSession(nextSession);
      this.syncSelectedLayerDraft(nextSession);
      const containerBits = result.outputContainerBitsPerChannel === undefined
        ? '输出容器位深未报告' : `${result.outputContainerBitsPerChannel} 位容器`;
      const effectiveBits = result.outputEffectiveBitsPerChannel === undefined
        ? '来源有效精度未验证' : `有效精度 ${result.outputEffectiveBitsPerChannel} 位/通道`;
      const workingStorage = result.workingPrecision === 'RGBA_F16'
        ? '16 位浮点存储缓冲' : '8 位存储缓冲';
      this.editorStatusMessage = `RAW 显影完成 · ${workingStorage} · ${containerBits} · ${effectiveBits}`;
      this.rawDevelopmentMessage = result.warnings.length === 0 ? 'RAW 显影完成' : result.warnings[0];
      this.rawDevelopmentProgress = 1;
      this.closeRawDevelopmentDialog();
      void this.saveSessionToFile(true);
    } catch (error) {
      this.rawDevelopmentMessage = (error as Error).message;
      this.openContextualFailure(
        'RAW 显影失败',
        `文件：${this.rawDevelopmentSourceFileName}\n问题：${this.rawDevelopmentMessage}`,
        'rawCompatibility',
        '提交 RAW 兼容反馈'
      );
      const properties: Record<string, AnalyticsPropertyValue> = {};
      properties['stage'] = 'develop';
      properties['failureCategory'] = this.analyticsFailureCategory(error as Error);
      properties['format'] = 'raw';
      this.trackAnalytics('raw_import_failed', properties);
    } finally {
      this.rawDevelopmentCancelToken = undefined;
      this.rawDevelopmentBusy = false;
    }
  }

  private async runRawProbe(): Promise<void> {
    if (!this.hasImportedAsset) {
      this.rawProbeMessage = '请先导入素材后再读取照片信息';
      return;
    }

    const isNativeReady = this.hasImportedAsset && this.importedAsset.uri !== '';
    this.rawProbeMessage = isNativeReady ? '正在读取照片信息' : '正在读取照片信息';
    try {
      const result = await RawProbeService.probe(this.importedAsset);
      this.rawProbeResult = result;
      this.rawProbeMessage = result.status;
      this.rawProbeRevision += 1;
    } catch (error) {
      this.rawProbeMessage = RawProbeService.formatError(error as Error);
    }
  }

  private toggleEditorLayerVisibility(layerId: string): void {
    if (this.isEditorLayerLocked(layerId)) {
      this.editorStatusMessage = `图层已锁定，无法修改显隐：${this.getEditorLayerName(layerId)}`;
      return;
    }

    const nextSession = EditorSessionService.updateLayerVisibility(this.editorSession, layerId);
    this.updateEditorSession(nextSession);
    this.editorStatusMessage = `图层显隐已更新：${this.getEditorLayerName(layerId)}`;
  }

  private setEditorLayerOpacity(layerId: string, value: number): void {
    if (this.isEditorLayerLocked(layerId)) {
      this.editorStatusMessage = `图层已锁定，无法修改透明度：${this.getEditorLayerName(layerId)}`;
      return;
    }
    const nextSession = EditorSessionService.setLayerOpacity(this.editorSession, layerId, value / 100);
    this.updateEditorSession(nextSession, false);
    this.editorStatusMessage = `图层透明度：${Math.round(value)}%`;
  }

  private toggleEditorLayerLock(layerId: string): void {
    const nextSession = EditorSessionService.toggleLayerLock(this.editorSession, layerId);
    this.updateEditorSession(nextSession);
    this.editorStatusMessage = `图层锁定状态已切换：${this.getEditorLayerName(layerId)}`;
  }

  private cycleEditorLayerBlendMode(layerId: string): void {
    if (this.isEditorLayerLocked(layerId)) {
      this.editorStatusMessage = `图层已锁定，无法切换混合模式：${this.getEditorLayerName(layerId)}`;
      return;
    }

    const nextSession = EditorSessionService.cycleLayerBlendMode(this.editorSession, layerId);
    this.updateEditorSession(nextSession);
    const currentLayer = this.editorSession.document.layers.filter((item: EditorLayer) => item.id === layerId);
    const currentBlendMode = currentLayer.length > 0 ? currentLayer[0].blendMode : '--';
    this.editorStatusMessage = `图层混合模式已切换：${this.getEditorLayerName(layerId)} -> ${currentBlendMode}`;
  }

  private enterLayerRenameMode(): void {
    const layerName = this.getEditorLayerName(this.editorSession.selectedLayerId);
    if (layerName === '未选中图层') {
      this.editorStatusMessage = '请先在图层列表选中一个图层';
      return;
    }

    this.layerNameDraft = layerName;
    this.isEditingLayerName = true;
  }

  private applyLayerRename(): void {
    if (!this.isEditingLayerName) {
      return;
    }

    const layerId = this.editorSession.selectedLayerId;
    if (layerId === '') {
      this.editorStatusMessage = '请先在图层列表选中一个图层';
      this.isEditingLayerName = false;
      this.layerNameDraft = '';
      return;
    }
    if (this.isEditorLayerLocked(layerId)) {
      this.editorStatusMessage = '图层或其父组已锁定，无法重命名';
      return;
    }

    const nextSession = EditorSessionService.renameLayer(this.editorSession, layerId, this.layerNameDraft);
    if (nextSession === this.editorSession) {
      this.editorStatusMessage = '图层名称未变化';
      this.isEditingLayerName = false;
      this.layerNameDraft = this.getEditorLayerName(layerId);
      return;
    }

    this.updateEditorSession(nextSession);
    this.isEditingLayerName = false;
    this.editorStatusMessage = `图层名称已更新：${this.getEditorLayerName(layerId)}`;
  }

  private cancelLayerRename(): void {
    this.syncSelectedLayerDraft(this.editorSession);
  }

  private duplicateLayer(layerId: string): void {
    if (this.isEditorLayerLocked(layerId)) {
      this.editorStatusMessage = '图层或其父组已锁定，无法复制';
      return;
    }
    if (!this.presentGateDecision(FeatureGateService.addLayer(
      this.remoteAccessState,
      this.editorSession.document.layers.length
    ))) {
      return;
    }
    const nextSession = EditorSessionService.duplicateLayer(this.editorSession, layerId);
    if (nextSession === this.editorSession) {
      this.editorStatusMessage = '复制图层失败：当前图层不存在';
      return;
    }

    this.updateEditorSession(nextSession);
    this.syncSelectedLayerDraft(nextSession);
    this.editorStatusMessage = `已复制图层：${this.getEditorLayerName(nextSession.selectedLayerId)}`;
  }

  private selectedLayerParentContext(): string | undefined {
    const selected = this.getEditorLayer(this.editorSession.selectedLayerId);
    if (selected === undefined) {
      return undefined;
    }
    return selected.type === GROUP_LAYER_TYPE ? selected.id : selected.parentGroupId;
  }

  private createLayerGroup(): void {
    if (!this.presentGateDecision(FeatureGateService.addLayer(
      this.remoteAccessState,
      this.editorSession.document.layers.length
    ))) {
      return;
    }
    try {
      const nextSession = EditorSessionService.addLayerGroup(
        this.editorSession,
        '图层组',
        this.selectedLayerParentContext()
      );
      this.updateEditorSession(nextSession);
      this.syncSelectedLayerDraft(nextSession);
      this.layerAddMenuExpanded = false;
      this.editorStatusMessage = '已创建图层组；将图层向右滑可移入上方组';
    } catch (error) {
      this.editorStatusMessage = (error as Error).message;
    }
  }

  private createAdjustmentLayer(): void {
    if (!this.presentGateDecision(FeatureGateService.advancedAdjustments(this.remoteAccessState)) ||
      !this.presentGateDecision(FeatureGateService.addLayer(
        this.remoteAccessState,
        this.editorSession.document.layers.length
      ))) {
      return;
    }
    try {
      const nextSession = EditorSessionService.addAdjustmentLayer(
        this.editorSession,
        undefined,
        '调整图层',
        this.selectedLayerParentContext()
      );
      this.updateEditorSession(nextSession);
      this.syncSelectedLayerDraft(nextSession);
      this.layerAddMenuExpanded = false;
      this.editorAdjustSection = 'tone';
      this.selectEditorPanel('检查器');
      this.editorStatusMessage = '已创建非破坏调整图层；参数会作用于同组下方内容';
    } catch (error) {
      this.editorStatusMessage = (error as Error).message;
    }
  }

  private toggleLayerGroupCollapsed(layerId: string): void {
    const nextSession = EditorSessionService.toggleLayerGroupCollapsed(this.editorSession, layerId);
    if (nextSession === this.editorSession) {
      return;
    }
    this.updateEditorSession(nextSession, false);
  }

  private nearestDisplayGroupAbove(layerId: string): EditorLayer | undefined {
    const items = this.editorLayerDisplayItems();
    let sourceIndex = -1;
    for (let index = 0; index < items.length; index += 1) {
      if (items[index].layer.id === layerId) {
        sourceIndex = index;
        break;
      }
    }
    for (let index = sourceIndex - 1; index >= 0; index -= 1) {
      const candidate = items[index].layer;
      if (candidate.type === GROUP_LAYER_TYPE && candidate.id !== layerId) {
        return candidate;
      }
    }
    return undefined;
  }

  private moveLayerIntoNearestGroup(layer: EditorLayer): void {
    if (this.isEditorLayerLocked(layer.id)) {
      this.editorStatusMessage = '请先解锁图层及其父组再调整层级';
      return;
    }
    const target = this.nearestDisplayGroupAbove(layer.id);
    if (target === undefined) {
      this.editorStatusMessage = '上方没有可用图层组；请先新建或展开图层组';
      return;
    }
    try {
      const nextSession = EditorSessionService.setLayerParentGroup(this.editorSession, layer.id, target.id);
      if (nextSession !== this.editorSession) {
        this.updateEditorSession(nextSession);
        this.editorStatusMessage = `已移入“${target.name}”`;
      }
    } catch (error) {
      this.editorStatusMessage = (error as Error).message;
    }
  }

  private removeLayerFromCurrentGroup(layer: EditorLayer): void {
    if (this.isEditorLayerLocked(layer.id) || layer.parentGroupId === undefined) {
      return;
    }
    const nextSession = EditorSessionService.removeLayerFromGroup(this.editorSession, layer.id);
    if (nextSession !== this.editorSession) {
      this.updateEditorSession(nextSession);
      this.editorStatusMessage = `已将“${layer.name}”移回顶层`;
    }
  }

  private deleteLayer(layerId: string): void {
    const layerName = this.getEditorLayerName(layerId);
    if (this.isEditorLayerLocked(layerId)) {
      this.editorStatusMessage = `删除失败：${layerName} 或其父组已锁定`;
      return;
    }
    const nextSession = EditorSessionService.deleteLayer(this.editorSession, layerId);
    if (nextSession === this.editorSession) {
      this.editorStatusMessage = `删除失败：${layerName} 被锁定或为唯一图层`;
      return;
    }

    this.removeAdjustmentPreview(layerId);
    this.updateEditorSession(nextSession);
    this.syncSelectedLayerDraft(nextSession);
    this.editorStatusMessage = `已删除图层：${layerName}`;
  }

  // 图层行纵向拖动排序；右滑进入上方组，组内图层左滑移出，顶层图层左滑露出删除。
  private finishLayerRowPan(layer: EditorLayer, offsetX: number, offsetY: number): void {
    if (Math.abs(offsetY) > Math.abs(offsetX) && Math.abs(offsetY) > 30) {
      if (this.isEditorLayerLocked(layer.id)) {
        this.editorStatusMessage = '锁定图层或锁定组内图层不能调整顺序';
        return;
      }
      const reorderedSession = offsetY < 0
        ? EditorSessionService.moveLayerUp(this.editorSession, layer.id)
        : EditorSessionService.moveLayerDown(this.editorSession, layer.id);
      if (reorderedSession !== this.editorSession) {
        this.updateEditorSession(reorderedSession);
        this.editorStatusMessage = `已调整图层顺序：${layer.name}`;
      }
      this.swipedLayerId = '';
      return;
    }

    if (offsetX > 42) {
      this.swipedLayerId = '';
      this.moveLayerIntoNearestGroup(layer);
      return;
    }

    if (offsetX < -42 && layer.parentGroupId !== undefined) {
      this.swipedLayerId = '';
      this.removeLayerFromCurrentGroup(layer);
      return;
    }

    const canDelete = !this.isEditorLayerLocked(layer.id) && this.editorSession.document.layers.length > 1;
    if (offsetX < -36 && canDelete) {
      this.swipedLayerId = layer.id;
      return;
    }

    this.swipedLayerId = '';
    if (offsetX < -36 && !canDelete) {
      this.editorStatusMessage = this.isEditorLayerLocked(layer.id)
        ? '锁定图层或锁定组内图层不能删除' : '项目至少需要保留一个图层';
    }
  }

  private setLayerPosition(layerId: string, x: number, y: number): void {
    if (this.isEditorLayerLocked(layerId)) {
      return;
    }
    this.updateEditorSession(EditorSessionService.setLayerPosition(this.editorSession, layerId, x, y), false);
    this.editorStatusMessage = `位置：${Math.round(x)}, ${Math.round(y)}`;
  }

  private setLayerScale(layerId: string, percent: number): void {
    if (this.isEditorLayerLocked(layerId)) {
      return;
    }
    this.updateEditorSession(EditorSessionService.setLayerScale(this.editorSession, layerId, percent / 100), false);
    this.editorStatusMessage = `缩放：${Math.round(percent)}%`;
  }

  private setLayerRotation(layerId: string, rotation: number): void {
    if (this.isEditorLayerLocked(layerId)) {
      return;
    }
    this.updateEditorSession(EditorSessionService.setLayerRotation(this.editorSession, layerId, rotation), false);
    this.editorStatusMessage = `旋转：${Math.round(rotation)}°`;
  }

  private setLayerBrightness(layerId: string, brightness: number): void {
    if (this.isEditorLayerLocked(layerId)) {
      return;
    }
    this.removeAdjustmentPreview(layerId, false);
    this.updateEditorSession(EditorSessionService.setLayerBrightness(this.editorSession, layerId, brightness), false);
    this.editorStatusMessage = `亮度：${Math.round(brightness)}`;
  }

  private setLayerExposure(layerId: string, exposure: number): void {
    if (this.isEditorLayerLocked(layerId)) {
      return;
    }
    this.removeAdjustmentPreview(layerId, false);
    this.updateEditorSession(EditorSessionService.setLayerExposure(this.editorSession, layerId, exposure), false);
    this.editorStatusMessage = `曝光：${exposure.toFixed(1)} EV`;
  }

  private setLayerTemperature(layerId: string, temperature: number): void {
    if (this.isEditorLayerLocked(layerId)) {
      return;
    }
    this.removeAdjustmentPreview(layerId, false);
    this.updateEditorSession(EditorSessionService.setLayerTemperature(this.editorSession, layerId, temperature), false);
    this.editorStatusMessage = `色温：${Math.round(temperature)}`;
  }

  private setLayerTint(layerId: string, tint: number): void {
    if (this.isEditorLayerLocked(layerId)) {
      return;
    }
    this.removeAdjustmentPreview(layerId, false);
    this.updateEditorSession(EditorSessionService.setLayerTint(this.editorSession, layerId, tint), false);
    this.editorStatusMessage = `色调：${Math.round(tint)}`;
  }

  private setLayerContrast(layerId: string, contrast: number): void {
    if (this.isEditorLayerLocked(layerId)) {
      return;
    }
    this.removeAdjustmentPreview(layerId, false);
    this.updateEditorSession(EditorSessionService.setLayerContrast(this.editorSession, layerId, contrast), false);
    this.editorStatusMessage = `对比度：${Math.round(contrast)}`;
  }

  private setLayerSaturation(layerId: string, saturation: number): void {
    if (this.isEditorLayerLocked(layerId)) {
      return;
    }
    this.removeAdjustmentPreview(layerId, false);
    this.updateEditorSession(EditorSessionService.setLayerSaturation(this.editorSession, layerId, saturation), false);
    this.editorStatusMessage = `饱和度：${Math.round(saturation)}`;
  }

  private selectedLayerAdjustments(): LayerAdjustments {
    return EditorSessionService.getLayerAdjustments(this.editorSession, this.editorSession.selectedLayerId);
  }

  private selectedAdvancedAdjustment(name: string): number {
    const adjustments = this.selectedLayerAdjustments();
    if (name === 'highlights') {
      return adjustments.highlights;
    }
    if (name === 'shadows') {
      return adjustments.shadows;
    }
    if (name === 'whites') {
      return adjustments.whites;
    }
    if (name === 'blacks') {
      return adjustments.blacks;
    }
    if (name === 'vibrance') {
      return adjustments.vibrance;
    }
    if (name === 'texture') {
      return adjustments.texture;
    }
    if (name === 'clarity') {
      return adjustments.clarity;
    }
    if (name === 'dehaze') {
      return adjustments.dehaze;
    }
    if (name === 'sharpening') {
      return adjustments.sharpening;
    }
    if (name === 'noiseReduction') {
      return adjustments.noiseReduction;
    }
    if (name === 'vignette') {
      return adjustments.vignette;
    }
    return 0;
  }

  private setAdvancedAdjustment(name: string, value: number, label: string): void {
    const layerId = this.editorSession.selectedLayerId;
    if (layerId === '' || this.isEditorLayerLocked(layerId)) {
      return;
    }
    if ((name === 'texture' || name === 'clarity' || name === 'dehaze' || name === 'sharpening' ||
      name === 'noiseReduction' || name === 'vignette') &&
      !this.presentGateDecision(FeatureGateService.advancedAdjustments(this.remoteAccessState))) {
      return;
    }
    let nextSession = this.editorSession;
    if (name === 'highlights') {
      nextSession = EditorSessionService.setLayerHighlights(this.editorSession, layerId, value);
    } else if (name === 'shadows') {
      nextSession = EditorSessionService.setLayerShadows(this.editorSession, layerId, value);
    } else if (name === 'whites') {
      nextSession = EditorSessionService.setLayerWhites(this.editorSession, layerId, value);
    } else if (name === 'blacks') {
      nextSession = EditorSessionService.setLayerBlacks(this.editorSession, layerId, value);
    } else if (name === 'vibrance') {
      nextSession = EditorSessionService.setLayerVibrance(this.editorSession, layerId, value);
    } else if (name === 'texture') {
      nextSession = EditorSessionService.setLayerTexture(this.editorSession, layerId, value);
    } else if (name === 'clarity') {
      nextSession = EditorSessionService.setLayerClarity(this.editorSession, layerId, value);
    } else if (name === 'dehaze') {
      nextSession = EditorSessionService.setLayerDehaze(this.editorSession, layerId, value);
    } else if (name === 'sharpening') {
      nextSession = EditorSessionService.setLayerSharpening(this.editorSession, layerId, value);
    } else if (name === 'noiseReduction') {
      nextSession = EditorSessionService.setLayerNoiseReduction(this.editorSession, layerId, value);
    } else if (name === 'vignette') {
      nextSession = EditorSessionService.setLayerVignette(this.editorSession, layerId, value);
    }
    this.updateEditorSession(nextSession, false);
    this.editorStatusMessage = `${label}：${Math.round(value)}`;
  }

  private selectedCurvePoints(): ToneCurvePoint[] {
    const adjustments = this.selectedLayerAdjustments();
    if (this.editorCurveChannel === 'red') {
      return adjustments.rgbCurves.red;
    }
    if (this.editorCurveChannel === 'green') {
      return adjustments.rgbCurves.green;
    }
    if (this.editorCurveChannel === 'blue') {
      return adjustments.rgbCurves.blue;
    }
    return adjustments.toneCurve;
  }

  private curveOutputAt(input: number): number {
    const points = this.selectedCurvePoints();
    if (points.length === 0) {
      return input;
    }
    for (let index = 0; index < points.length; index += 1) {
      if (Math.abs(points[index].input - input) < 0.0001) {
        return points[index].output;
      }
      if (points[index].input > input) {
        const right = points[index];
        const left: ToneCurvePoint = index === 0 ? { input: 0, output: 0 } : points[index - 1];
        const span = Math.max(0.0001, right.input - left.input);
        return left.output + (right.output - left.output) * (input - left.input) / span;
      }
    }
    return points[points.length - 1].output;
  }

  private setToneCurveControl(input: number, value: number): void {
    const layerId = this.editorSession.selectedLayerId;
    if (layerId === '' || this.isEditorLayerLocked(layerId)) {
      return;
    }
    if (!this.presentGateDecision(FeatureGateService.advancedAdjustments(this.remoteAccessState))) {
      return;
    }
    const target = Math.max(0, Math.min(1, value / 100));
    const points: ToneCurvePoint[] = [
      { input: 0, output: 0 },
      { input: 0.25, output: input === 0.25 ? target : this.curveOutputAt(0.25) },
      { input: 0.5, output: input === 0.5 ? target : this.curveOutputAt(0.5) },
      { input: 0.75, output: input === 0.75 ? target : this.curveOutputAt(0.75) },
      { input: 1, output: 1 }
    ];
    if (this.editorCurveChannel === 'master') {
      this.updateEditorSession(EditorSessionService.setLayerToneCurve(this.editorSession, layerId, points), false);
    } else {
      const curves: RgbCurveAdjustments = this.selectedLayerAdjustments().rgbCurves;
      if (this.editorCurveChannel === 'red') {
        curves.red = points;
      } else if (this.editorCurveChannel === 'green') {
        curves.green = points;
      } else {
        curves.blue = points;
      }
      this.updateEditorSession(EditorSessionService.setLayerRgbCurves(this.editorSession, layerId, curves), false);
    }
    this.editorStatusMessage = this.editorCurveChannel === 'master' ? '主曲线已更新' : 'RGB 通道曲线已更新';
  }

  private selectedHslAdjustment(): HslChannelAdjustment {
    const hsl = this.selectedLayerAdjustments().hsl;
    if (this.editorHslChannel === 'red') {
      return hsl.red;
    }
    if (this.editorHslChannel === 'orange') {
      return hsl.orange;
    }
    if (this.editorHslChannel === 'yellow') {
      return hsl.yellow;
    }
    if (this.editorHslChannel === 'green') {
      return hsl.green;
    }
    if (this.editorHslChannel === 'aqua') {
      return hsl.aqua;
    }
    if (this.editorHslChannel === 'purple') {
      return hsl.purple;
    }
    if (this.editorHslChannel === 'magenta') {
      return hsl.magenta;
    }
    return hsl.blue;
  }

  private setHslChannelAdjustment(name: string, value: number): void {
    const layerId = this.editorSession.selectedLayerId;
    if (layerId === '' || this.isEditorLayerLocked(layerId)) {
      return;
    }
    if (!this.presentGateDecision(FeatureGateService.advancedAdjustments(this.remoteAccessState))) {
      return;
    }
    const hsl: HslAdjustments = this.selectedLayerAdjustments().hsl;
    let channel: HslChannelAdjustment = hsl.blue;
    if (this.editorHslChannel === 'red') {
      channel = hsl.red;
    } else if (this.editorHslChannel === 'orange') {
      channel = hsl.orange;
    } else if (this.editorHslChannel === 'yellow') {
      channel = hsl.yellow;
    } else if (this.editorHslChannel === 'green') {
      channel = hsl.green;
    } else if (this.editorHslChannel === 'aqua') {
      channel = hsl.aqua;
    } else if (this.editorHslChannel === 'purple') {
      channel = hsl.purple;
    } else if (this.editorHslChannel === 'magenta') {
      channel = hsl.magenta;
    }
    if (name === 'hue') {
      channel.hue = value;
    } else if (name === 'saturation') {
      channel.saturation = value;
    } else {
      channel.luminance = value;
    }
    this.updateEditorSession(EditorSessionService.setLayerHsl(this.editorSession, layerId, hsl), false);
    this.editorStatusMessage = 'HSL 已更新';
  }

  private selectedColorGradingAdjustment(): ColorGradingZoneAdjustment {
    const grading = this.selectedLayerAdjustments().colorGrading;
    if (this.editorColorGradingZone === 'shadows') {
      return grading.shadows;
    }
    if (this.editorColorGradingZone === 'highlights') {
      return grading.highlights;
    }
    return grading.midtones;
  }

  private setColorGradingAdjustment(name: string, value: number): void {
    const layerId = this.editorSession.selectedLayerId;
    if (layerId === '' || this.isEditorLayerLocked(layerId)) {
      return;
    }
    if (!this.presentGateDecision(FeatureGateService.advancedAdjustments(this.remoteAccessState))) {
      return;
    }
    const grading: ColorGradingAdjustments = this.selectedLayerAdjustments().colorGrading;
    let zone: ColorGradingZoneAdjustment = grading.midtones;
    if (this.editorColorGradingZone === 'shadows') {
      zone = grading.shadows;
    } else if (this.editorColorGradingZone === 'highlights') {
      zone = grading.highlights;
    }
    if (name === 'hue') {
      zone.hue = value;
    } else if (name === 'saturation') {
      zone.saturation = value;
    } else if (name === 'luminance') {
      zone.luminance = value;
    } else if (name === 'balance') {
      grading.balance = value;
    } else if (name === 'blending') {
      grading.blending = value;
    }
    this.updateEditorSession(
      EditorSessionService.setLayerColorGrading(this.editorSession, layerId, grading), false
    );
    this.editorStatusMessage = '三向色彩分级已更新';
  }

  private openAdjustmentPresets(): void {
    if (!this.presentGateDecision(FeatureGateService.advancedAdjustments(this.remoteAccessState))) {
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      this.editorStatusMessage = '无法访问本地预设目录';
      return;
    }
    this.adjustmentPresets = AdjustmentPresetRepositoryService.list(hostContext);
    this.adjustmentPresetName = '';
    this.adjustmentPresetMessage = '';
    this.showAdjustmentPresetDialog = true;
  }

  private saveCurrentAdjustmentPreset(): void {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined || this.editorSession.selectedLayerId === '') {
      this.adjustmentPresetMessage = '请先选择要保存参数的图层';
      return;
    }
    try {
      const saved = AdjustmentPresetRepositoryService.save(
        hostContext,
        this.adjustmentPresetName,
        this.selectedLayerAdjustments()
      );
      this.adjustmentPresets = AdjustmentPresetRepositoryService.list(hostContext);
      this.adjustmentPresetName = '';
      this.adjustmentPresetMessage = `已保存“${saved.name}”`;
    } catch (error) {
      this.adjustmentPresetMessage = (error as Error).message;
    }
  }

  private applyAdjustmentPreset(presetId: string): void {
    const hostContext = this.getUIContext().getHostContext();
    const layerId = this.editorSession.selectedLayerId;
    if (hostContext === undefined || layerId === '' || this.isEditorLayerLocked(layerId)) {
      this.adjustmentPresetMessage = '当前图层不可应用预设';
      return;
    }
    const preset = AdjustmentPresetRepositoryService.find(hostContext, presetId);
    if (preset === undefined) {
      this.adjustmentPresetMessage = '预设不存在或已经删除';
      return;
    }
    this.updateEditorSession(EditorSessionService.setLayerAdjustments(this.editorSession, layerId, preset.adjustments));
    this.requestSelectedAdjustmentPreview(0);
    this.adjustmentPresetMessage = `已应用“${preset.name}”`;
    this.editorStatusMessage = this.adjustmentPresetMessage;
  }

  private deleteAdjustmentPreset(presetId: string): void {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    try {
      AdjustmentPresetRepositoryService.delete(hostContext, presetId);
      this.adjustmentPresets = AdjustmentPresetRepositoryService.list(hostContext);
      this.adjustmentPresetMessage = '预设已删除';
    } catch (error) {
      this.adjustmentPresetMessage = (error as Error).message;
    }
  }

  private async importAdjustmentPreset(): Promise<void> {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined || this.adjustmentPresetBusy) {
      return;
    }
    this.adjustmentPresetBusy = true;
    try {
      const uri = await ImportService.pickAdjustmentPresetSource(hostContext);
      if (uri === undefined) {
        this.adjustmentPresetMessage = '已取消导入';
        return;
      }
      const preset = AdjustmentPresetRepositoryService.importFromUri(hostContext, uri);
      this.adjustmentPresets = AdjustmentPresetRepositoryService.list(hostContext);
      this.adjustmentPresetMessage = `已导入“${preset.name}”`;
    } catch (error) {
      this.adjustmentPresetMessage = (error as Error).message;
    } finally {
      this.adjustmentPresetBusy = false;
    }
  }

  private async exportAdjustmentPreset(presetId: string): Promise<void> {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined || this.adjustmentPresetBusy) {
      return;
    }
    const preset = AdjustmentPresetRepositoryService.find(hostContext, presetId);
    if (preset === undefined) {
      this.adjustmentPresetMessage = '预设不存在或已经删除';
      return;
    }
    this.adjustmentPresetBusy = true;
    try {
      const destination = await ImportService.pickAdjustmentPresetDestination(hostContext, preset.name);
      if (destination === undefined) {
        this.adjustmentPresetMessage = '已取消导出';
        return;
      }
      AdjustmentPresetRepositoryService.exportToUri(hostContext, presetId, destination);
      this.adjustmentPresetMessage = `已导出“${preset.name}”`;
    } catch (error) {
      this.adjustmentPresetMessage = (error as Error).message;
    } finally {
      this.adjustmentPresetBusy = false;
    }
  }

  private selectedLayerLut(): LayerLutSettings | undefined {
    const layer = this.getEditorLayer(this.editorSession.selectedLayerId);
    return layer === undefined || layer.lut === undefined ? undefined : layer.lut as LayerLutSettings;
  }

  private openLutLibrary(): void {
    if (!this.presentGateDecision(FeatureGateService.advancedAdjustments(this.remoteAccessState))) {
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined || this.editorSession.selectedLayerId === '') {
      this.editorStatusMessage = '请先选择要应用 LUT 的图层';
      return;
    }
    this.cubeLuts = CubeLutRepositoryService.list(hostContext);
    this.lutMessage = '';
    this.showLutDialog = true;
  }

  private lutSourceFileName(uri: string): string {
    const normalized = uri.split('?')[0];
    const slash = Math.max(normalized.lastIndexOf('/'), normalized.lastIndexOf('\\'));
    const encoded = slash >= 0 ? normalized.substring(slash + 1) : normalized;
    try {
      return decodeURIComponent(encoded);
    } catch (_error) {
      return encoded;
    }
  }

  private async importCubeLut(): Promise<void> {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined || this.lutBusy) {
      return;
    }
    this.lutBusy = true;
    this.lutMessage = '正在读取并校验 3D LUT';
    try {
      const options = new picker.DocumentSelectOptions();
      options.fileSuffixFilters = ['3D LUT|cube'];
      options.maxSelectNumber = 1;
      const result = await new picker.DocumentViewPicker(hostContext).select(options);
      if (result.length === 0) {
        this.lutMessage = '已取消导入';
        return;
      }
      const imported = CubeLutRepositoryService.importFromUri(
        hostContext,
        result[0],
        this.lutSourceFileName(result[0]),
        ''
      );
      this.cubeLuts = CubeLutRepositoryService.list(hostContext);
      this.applyCubeLut(imported.descriptor);
      this.lutMessage = imported.reusedExisting
        ? `“${imported.descriptor.name}”已在本地，已直接应用`
        : `已导入并应用“${imported.descriptor.name}”`;
    } catch (error) {
      this.lutMessage = (error as Error).message;
    } finally {
      this.lutBusy = false;
    }
  }

  private applyCubeLut(descriptor: CubeLutDescriptor): void {
    const layerId = this.editorSession.selectedLayerId;
    if (layerId === '' || this.isEditorLayerLocked(layerId)) {
      this.lutMessage = '当前图层已锁定或不可应用 LUT';
      return;
    }
    try {
      const settings = CubeLutRepositoryService.toLayerSettings(descriptor, 1);
      const nextSession = EditorSessionService.setLayerLut(this.editorSession, layerId, settings);
      if (nextSession !== this.editorSession) {
        this.updateEditorSession(nextSession);
        this.requestSelectedAdjustmentPreview(0);
      }
      this.lutMessage = `已应用“${descriptor.name}”`;
      this.editorStatusMessage = this.lutMessage;
    } catch (error) {
      this.lutMessage = (error as Error).message;
    }
  }

  private clearSelectedLayerLut(): void {
    const layerId = this.editorSession.selectedLayerId;
    if (layerId === '' || this.isEditorLayerLocked(layerId)) {
      return;
    }
    const nextSession = EditorSessionService.setLayerLut(this.editorSession, layerId, undefined);
    if (nextSession !== this.editorSession) {
      this.updateEditorSession(nextSession);
      this.requestSelectedAdjustmentPreview(0);
      this.editorStatusMessage = '已移除图层 LUT';
    }
  }

  private setSelectedLayerLutStrength(value: number): void {
    const layerId = this.editorSession.selectedLayerId;
    if (layerId === '' || this.isEditorLayerLocked(layerId)) {
      return;
    }
    const nextSession = EditorSessionService.setLayerLutStrength(this.editorSession, layerId, value / 100);
    this.updateEditorSession(nextSession, false);
    this.editorStatusMessage = `LUT 强度：${Math.round(value)}%`;
  }

  private openParameterSync(): void {
    if (!this.presentGateDecision(FeatureGateService.advancedAdjustments(this.remoteAccessState))) {
      return;
    }
    const layer = this.getEditorLayer(this.editorSession.selectedLayerId);
    if (layer === undefined || layer.type === GROUP_LAYER_TYPE) {
      this.editorStatusMessage = '请选择组内照片或调整图层作为同步源';
      return;
    }
    this.parameterSyncSelection = LayerParameterSyncService.selectionForSession(this.editorSession);
    this.parameterSyncMessage = '';
    this.showParameterSyncDialog = true;
  }

  private toggleParameterSyncCategory(name: string): void {
    const current = this.parameterSyncSelection;
    const next: LayerParameterSyncSelection = {
      exposure: current.exposure,
      whiteBalance: current.whiteBalance,
      tone: current.tone,
      color: current.color,
      toneCurve: current.toneCurve,
      hsl: current.hsl,
      landscapeDetail: current.landscapeDetail,
      lut: current.lut,
      lens: current.lens,
      perspective: current.perspective,
      crop: current.crop,
      localAdjustments: current.localAdjustments
    };
    if (name === 'exposure') next.exposure = !next.exposure;
    else if (name === 'whiteBalance') next.whiteBalance = !next.whiteBalance;
    else if (name === 'tone') next.tone = !next.tone;
    else if (name === 'color') next.color = !next.color;
    else if (name === 'toneCurve') next.toneCurve = !next.toneCurve;
    else if (name === 'hsl') next.hsl = !next.hsl;
    else if (name === 'landscapeDetail') next.landscapeDetail = !next.landscapeDetail;
    else if (name === 'lut') next.lut = !next.lut;
    else if (name === 'lens') next.lens = !next.lens;
    else if (name === 'perspective') next.perspective = !next.perspective;
    else if (name === 'crop') next.crop = !next.crop;
    else if (name === 'localAdjustments') next.localAdjustments = !next.localAdjustments;
    this.parameterSyncSelection = next;
  }

  private applyParameterSync(): void {
    try {
      const options: LayerParameterSyncOptions = {
        exposure: this.parameterSyncSelection.exposure,
        whiteBalance: this.parameterSyncSelection.whiteBalance,
        tone: this.parameterSyncSelection.tone,
        color: this.parameterSyncSelection.color,
        toneCurve: this.parameterSyncSelection.toneCurve,
        hsl: this.parameterSyncSelection.hsl,
        landscapeDetail: this.parameterSyncSelection.landscapeDetail,
        lut: this.parameterSyncSelection.lut,
        lens: this.parameterSyncSelection.lens,
        perspective: this.parameterSyncSelection.perspective,
        crop: this.parameterSyncSelection.crop,
        localAdjustments: this.parameterSyncSelection.localAdjustments
      };
      const result = LayerParameterSyncService.synchronizeSameGroup(
        this.editorSession,
        this.editorSession.selectedLayerId,
        undefined,
        options
      );
      if (result.session !== this.editorSession) {
        for (let index = 0; index < result.appliedLayerIds.length; index += 1) {
          this.removeAdjustmentPreview(result.appliedLayerIds[index]);
        }
        this.updateEditorSession(result.session);
        this.requestSelectedAdjustmentPreview(0);
      }
      this.parameterSyncMessage = result.appliedLayerIds.length === 0
        ? '同组没有需要更新的可编辑图层'
        : `已同步 ${result.appliedLayerIds.length} 个同组图层`;
      if (result.skippedTargets.length > 0) {
        this.parameterSyncMessage += `，跳过 ${result.skippedTargets.length} 个`;
      }
      this.editorStatusMessage = this.parameterSyncMessage;
    } catch (error) {
      this.parameterSyncMessage = (error as Error).message;
    }
  }

  private async openSelectionBrushEditor(initialTool: string = 'brush'): Promise<void> {
    if (this.selectionBrushBusy) {
      return;
    }
    const layer = this.getEditorLayer(this.editorSession.selectedLayerId);
    if (layer === undefined || this.isEditorLayerLocked(layer.id) || layer.assetUri.trim() === '' || layer.type === 'RAW' ||
      layer.type === GROUP_LAYER_TYPE || layer.type === ADJUSTMENT_LAYER_TYPE) {
      this.editorStatusMessage = '选区与像素画笔需要未锁定的本地像素图层';
      return;
    }
    this.selectionBrushTool = initialTool;
    this.selectionBrushBusy = true;
    this.selectionBrushMessage = '正在读取图层尺寸';
    try {
      const probe = await PixelBrushDocumentService.probeUri(layer.assetUri);
      this.selectionBrushImageWidth = probe.width;
      this.selectionBrushImageHeight = probe.height;
      this.selectionPolygonPreviewPoints = [];
      this.selectionPixelStrokePoints = [];
      this.selectionShapeActive = false;
      this.selectionBrushCursorVisible = false;
      this.selectionBrushProgress = 0;
      this.selectionBrushPhase = '';
      this.selectionBrushMessage = this.editorSession.document.selection === undefined
        ? '拖动创建选区，或直接在照片上涂抹'
        : '活动选区会限制画笔与橡皮的作用范围';
      this.showSelectionBrushDialog = true;
    } catch (error) {
      this.editorStatusMessage = (error as Error).message;
    } finally {
      this.selectionBrushBusy = false;
    }
  }

  private closeSelectionBrushEditor(): void {
    if (this.selectionBrushBusy) {
      return;
    }
    this.showSelectionBrushDialog = false;
    this.selectionPixelStrokePoints = [];
    this.selectionPolygonPreviewPoints = [];
    this.selectionShapeActive = false;
    this.selectionBrushCursorVisible = false;
  }

  private cancelSelectionBrushTask(): void {
    if (this.selectionBrushCancelToken !== undefined) {
      PixelBrushDocumentService.cancel(this.selectionBrushCancelToken);
      this.selectionBrushMessage = '正在取消本次笔触';
    }
  }

  private selectionEditorPreviewWidth(): number {
    return Math.min(700, Math.max(420, this.viewportWidth - 390));
  }

  private selectionEditorPreviewHeight(): number {
    return Math.min(620, Math.max(320, this.viewportHeight - 150));
  }

  private selectionEditorScale(): number {
    return Math.min(
      this.selectionEditorPreviewWidth() / Math.max(1, this.selectionBrushImageWidth),
      this.selectionEditorPreviewHeight() / Math.max(1, this.selectionBrushImageHeight)
    );
  }

  private selectionEditorImageWidth(): number {
    return this.selectionBrushImageWidth * this.selectionEditorScale();
  }

  private selectionEditorImageHeight(): number {
    return this.selectionBrushImageHeight * this.selectionEditorScale();
  }

  private selectionEditorOffsetX(): number {
    return (this.selectionEditorPreviewWidth() - this.selectionEditorImageWidth()) / 2;
  }

  private selectionEditorOffsetY(): number {
    return (this.selectionEditorPreviewHeight() - this.selectionEditorImageHeight()) / 2;
  }

  private selectionEditorPoint(touchX: number, touchY: number): SelectionPoint | undefined {
    const localX = touchX - this.selectionEditorOffsetX();
    const localY = touchY - this.selectionEditorOffsetY();
    if (localX < 0 || localY < 0 || localX > this.selectionEditorImageWidth() ||
      localY > this.selectionEditorImageHeight()) {
      return undefined;
    }
    return {
      x: Math.max(0, Math.min(this.selectionBrushImageWidth - 1,
        localX / Math.max(1, this.selectionEditorImageWidth()) * this.selectionBrushImageWidth)),
      y: Math.max(0, Math.min(this.selectionBrushImageHeight - 1,
        localY / Math.max(1, this.selectionEditorImageHeight()) * this.selectionBrushImageHeight))
    };
  }

  private selectionPointPreviewX(point: SelectionPoint): number {
    return this.selectionEditorOffsetX() + point.x / Math.max(1, this.selectionBrushImageWidth) *
      this.selectionEditorImageWidth();
  }

  private selectionPointPreviewY(point: SelectionPoint): number {
    return this.selectionEditorOffsetY() + point.y / Math.max(1, this.selectionBrushImageHeight) *
      this.selectionEditorImageHeight();
  }

  private selectionShapePreviewLeft(): number {
    return this.selectionEditorOffsetX() + Math.min(this.selectionShapeStartX, this.selectionShapeEndX) /
      Math.max(1, this.selectionBrushImageWidth) * this.selectionEditorImageWidth();
  }

  private selectionShapePreviewTop(): number {
    return this.selectionEditorOffsetY() + Math.min(this.selectionShapeStartY, this.selectionShapeEndY) /
      Math.max(1, this.selectionBrushImageHeight) * this.selectionEditorImageHeight();
  }

  private selectionShapePreviewWidth(): number {
    return Math.abs(this.selectionShapeEndX - this.selectionShapeStartX) /
      Math.max(1, this.selectionBrushImageWidth) * this.selectionEditorImageWidth();
  }

  private selectionShapePreviewHeight(): number {
    return Math.abs(this.selectionShapeEndY - this.selectionShapeStartY) /
      Math.max(1, this.selectionBrushImageHeight) * this.selectionEditorImageHeight();
  }

  private handleSelectionBrushTouch(event: TouchEvent): void {
    if (this.selectionBrushBusy) {
      return;
    }
    if (event.type === TouchType.Cancel) {
      this.selectionPixelStrokePoints = [];
      this.selectionShapeActive = false;
      this.selectionBrushCursorVisible = false;
      return;
    }
    const touches = event.touches.length > 0 ? event.touches : event.changedTouches;
    if (touches.length === 0) {
      return;
    }
    const touch = touches[0];
    const point = this.selectionEditorPoint(touch.x, touch.y);
    if (point === undefined) {
      if (event.type === TouchType.Up && this.selectionPixelStrokePoints.length > 0) {
        const outsideStroke = this.selectionPixelStrokePoints.slice();
        this.selectionPixelStrokePoints = [];
        this.selectionBrushCursorVisible = false;
        void this.commitSelectionPixelStroke(outsideStroke);
      }
      return;
    }
    this.selectionBrushCursorVisible = this.selectionBrushTool === 'brush' || this.selectionBrushTool === 'eraser';
    this.selectionBrushCursorX = touch.x;
    this.selectionBrushCursorY = touch.y;
    if (this.selectionBrushTool === 'rectangle' || this.selectionBrushTool === 'ellipse') {
      if (event.type === TouchType.Down) {
        this.selectionShapeActive = true;
        this.selectionShapeStartX = point.x;
        this.selectionShapeStartY = point.y;
      }
      this.selectionShapeEndX = point.x;
      this.selectionShapeEndY = point.y;
      if (event.type === TouchType.Up && this.selectionShapeActive) {
        this.selectionShapeActive = false;
        this.applyDraggedSelection(this.selectionBrushTool);
      }
      return;
    }
    if (this.selectionBrushTool === 'polygon') {
      if (event.type === TouchType.Down) {
        const nextPoints = this.selectionPolygonPreviewPoints.slice();
        nextPoints.push(point);
        this.selectionPolygonPreviewPoints = nextPoints;
        this.selectionBrushMessage = `${nextPoints.length} 个顶点；至少 3 个后点“完成多边形”`;
      }
      return;
    }
    if (event.type === TouchType.Down) {
      this.selectionPixelStrokePoints = [];
    }
    const pressure = touch.pressure === undefined || touch.pressure <= 0 ? 1 : Math.min(1, touch.pressure);
    const brushPoint: PixelBrushPoint = { x: point.x, y: point.y, pressure };
    const previous = this.selectionPixelStrokePoints.length === 0
      ? undefined : this.selectionPixelStrokePoints[this.selectionPixelStrokePoints.length - 1];
    if (previous === undefined || Math.abs(previous.x - brushPoint.x) + Math.abs(previous.y - brushPoint.y) >= 1) {
      this.selectionPixelStrokePoints.push(brushPoint);
    }
    if (event.type === TouchType.Up) {
      const strokePoints = this.selectionPixelStrokePoints.slice();
      this.selectionPixelStrokePoints = [];
      this.selectionBrushCursorVisible = false;
      void this.commitSelectionPixelStroke(strokePoints);
    }
  }

  private selectionTarget(): SelectionTargetInput {
    return {
      targetLayerId: this.editorSession.selectedLayerId,
      width: this.selectionBrushImageWidth,
      height: this.selectionBrushImageHeight,
      combineMode: this.selectionCombineMode,
      featherRadius: this.selectionFeather
    };
  }

  private applyDraggedSelection(kind: string): void {
    const x = Math.min(this.selectionShapeStartX, this.selectionShapeEndX);
    const y = Math.min(this.selectionShapeStartY, this.selectionShapeEndY);
    const width = Math.abs(this.selectionShapeEndX - this.selectionShapeStartX);
    const height = Math.abs(this.selectionShapeEndY - this.selectionShapeStartY);
    if (width < 1 || height < 1) {
      this.selectionBrushMessage = '选区范围太小，请重新拖动';
      return;
    }
    try {
      const nextSession = kind === 'ellipse'
        ? SelectionService.applyEllipse(this.editorSession, this.selectionTarget(), { x, y, width, height })
        : SelectionService.applyRectangle(this.editorSession, this.selectionTarget(), { x, y, width, height });
      this.updateEditorSession(nextSession);
      this.selectionBrushMessage = kind === 'ellipse' ? '椭圆选区已建立' : '矩形选区已建立';
      this.editorStatusMessage = this.selectionBrushMessage;
    } catch (error) {
      this.selectionBrushMessage = (error as SelectionError).message;
    }
  }

  private finishPolygonSelection(): void {
    if (this.selectionPolygonPreviewPoints.length < 3) {
      this.selectionBrushMessage = '自由多边形至少需要 3 个顶点';
      return;
    }
    try {
      const nextSession = SelectionService.applyPolygon(
        this.editorSession,
        this.selectionTarget(),
        this.selectionPolygonPreviewPoints
      );
      this.updateEditorSession(nextSession);
      this.selectionPolygonPreviewPoints = [];
      this.selectionBrushMessage = '自由多边形选区已建立';
      this.editorStatusMessage = this.selectionBrushMessage;
    } catch (error) {
      this.selectionBrushMessage = (error as SelectionError).message;
    }
  }

  private invertActiveSelection(): void {
    try {
      this.updateEditorSession(SelectionService.invert(this.editorSession));
      this.selectionBrushMessage = '活动选区已反选';
    } catch (error) {
      this.selectionBrushMessage = (error as SelectionError).message;
    }
  }

  private clearActiveSelection(): void {
    const nextSession = SelectionService.clear(this.editorSession);
    if (nextSession !== this.editorSession) {
      this.updateEditorSession(nextSession);
    }
    this.selectionBrushMessage = '活动选区已清除';
  }

  private selectedPixelBrushColor(): PixelBrushColor {
    return {
      red: Math.round(this.selectionBrushRed),
      green: Math.round(this.selectionBrushGreen),
      blue: Math.round(this.selectionBrushBlue),
      alpha: 255
    };
  }

  private pixelBrushPhaseLabel(phase: string): string {
    if (phase === 'opening' || phase === 'decoding') return '读取图层';
    if (phase === 'selection') return '计算选区';
    if (phase === 'painting') return '合成笔触';
    if (phase === 'encoding') return '保存像素';
    if (phase === 'verifying') return '校验结果';
    if (phase === 'committing') return '提交图层';
    return phase === 'complete' ? '完成' : '处理中';
  }

  private async commitSelectionPixelStroke(points: PixelBrushPoint[]): Promise<void> {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined || points.length === 0 || this.selectionBrushBusy) {
      return;
    }
    const token = PixelBrushDocumentService.createCancelToken();
    this.selectionBrushCancelToken = token;
    this.selectionBrushBusy = true;
    this.selectionBrushProgress = 0;
    this.selectionBrushMessage = this.selectionBrushTool === 'eraser' ? '正在擦除像素' : '正在绘制像素';
    const stroke: PixelBrushStroke = {
      mode: this.selectionBrushTool === 'eraser' ? 'erase' : 'paint',
      points,
      radius: this.selectionBrushRadius,
      hardness: this.selectionBrushHardness / 100,
      flow: this.selectionBrushFlow / 100,
      color: this.selectedPixelBrushColor()
    };
    try {
      const result = await PixelBrushDocumentService.applyToSelectedLayer(
        hostContext,
        this.editorSession,
        {
          stroke,
          useActiveSelection: this.selectionBrushUseSelection,
          outputBaseName: `${this.getEditorLayerName(this.editorSession.selectedLayerId)}-像素笔触`
        },
        token,
        (progress: PixelBrushDocumentProgress): void => {
          this.selectionBrushProgress = Math.round(progress.fraction * 100);
          this.selectionBrushPhase = this.pixelBrushPhaseLabel(progress.phase);
        }
      );
      this.updateEditorSession(result.session);
      this.requestSelectedAdjustmentPreview(0);
      this.selectionBrushImageWidth = result.documentResult.width;
      this.selectionBrushImageHeight = result.documentResult.height;
      this.selectionBrushProgress = 100;
      this.selectionBrushPhase = '完成';
      this.selectionBrushMessage = `${stroke.mode === 'erase' ? '橡皮擦' : '画笔'}已修改 ` +
        `${result.documentResult.affectedPixelCount} 个像素${result.documentResult.selectionApplied ? '（受活动选区限制）' : ''}`;
      this.editorStatusMessage = this.selectionBrushMessage;
    } catch (error) {
      const brushError = error as PixelBrushError;
      this.selectionBrushMessage = brushError.code === 'CANCELLED'
        ? '已取消本次笔触' : (brushError.message === '' ? '像素笔触处理失败' : brushError.message);
    } finally {
      if (this.selectionBrushCancelToken === token) {
        this.selectionBrushCancelToken = undefined;
      }
      this.selectionBrushBusy = false;
    }
  }

  private selectedLayerMask(): EditorLayer | undefined {
    return this.getEditorLayer(this.editorSession.selectedLayerId);
  }

  private selectedLayerHasMask(): boolean {
    const layer = this.selectedLayerMask();
    return layer !== undefined && layer.maskUri !== undefined && layer.maskUri.trim() !== '';
  }

  private selectedLayerMaskUri(): string {
    const layer = this.selectedLayerMask();
    return layer === undefined || layer.maskUri === undefined ? '' : layer.maskUri;
  }

  private selectedLayerAssetUri(): string {
    const layer = this.selectedLayerMask();
    return layer === undefined ? '' : layer.assetUri;
  }

  private selectedLayerMaskUsesCanvasPreview(): boolean {
    const layer = this.selectedLayerMask();
    return layer !== undefined && (layer.type === GROUP_LAYER_TYPE || layer.type === ADJUSTMENT_LAYER_TYPE);
  }

  private selectedLayerMaskPreviewUri(): string {
    const sourceUri = this.selectedLayerAssetUri().trim();
    if (sourceUri !== '') {
      return sourceUri;
    }
    if (this.selectedLayerMaskUsesCanvasPreview() && this.canvasCompositePreviewStale) {
      return '';
    }
    return this.canvasCompositePreviewUri.trim();
  }

  private selectedLayerSupportsPixelRangeMask(): boolean {
    return this.selectedLayerAssetUri().trim() !== '';
  }

  private selectedLayerMaskEnabled(): boolean {
    const layer = this.selectedLayerMask();
    if (layer === undefined || layer.maskUri === undefined || layer.maskUri.trim() === '') {
      return false;
    }
    return layer.maskEnabled !== false;
  }

  private selectedLayerMaskDensity(): number {
    const layer = this.selectedLayerMask();
    if (layer === undefined || layer.maskUri === undefined || layer.maskUri.trim() === '') {
      return 100;
    }
    return Math.max(0, Math.min(100, (layer.maskDensity === undefined ? 1 : layer.maskDensity) * 100));
  }

  private setSelectedLayerMaskDensity(value: number): void {
    const layerId = this.editorSession.selectedLayerId;
    const nextSession = EditorSessionService.setLayerMaskDensity(this.editorSession, layerId, value / 100);
    if (nextSession === this.editorSession) {
      return;
    }
    this.updateEditorSession(nextSession, false);
    this.removeAdjustmentPreview(layerId);
    this.requestSelectedAdjustmentPreview();
    this.layerMaskMessage = `蒙版密度：${Math.round(value)}%`;
  }

  private selectedLayerMaskSize(): MaskSize {
    const layer = this.selectedLayerMask();
    if (layer !== undefined && layer.maskWidth !== undefined && layer.maskHeight !== undefined) {
      return { width: layer.maskWidth, height: layer.maskHeight };
    }
    return { width: 900, height: 600 };
  }

  private layerMaskKindLabel(): string {
    const layer = this.selectedLayerMask();
    if (layer === undefined || layer.maskKind === undefined) {
      return '无';
    }
    if (layer.maskKind === 'brush') {
      return '画笔';
    }
    if (layer.maskKind === 'linear-gradient') {
      return '线性渐变';
    }
    if (layer.maskKind === 'radial-gradient') {
      return '径向渐变';
    }
    if (layer.maskKind === 'luminance-range') {
      return '亮度范围';
    }
    if (layer.maskKind === 'color-range') {
      return '颜色范围';
    }
    if (layer.maskKind === 'sky') {
      return '天空';
    }
    if (layer.maskKind === 'ground') {
      return '地景';
    }
    if (layer.maskKind === 'stars') {
      return '星点';
    }
    if (layer.maskKind === 'selection') {
      return '选区';
    }
    if (layer.maskKind === 'inverted') {
      return '反相像素';
    }
    if (layer.maskKind === 'hdr-deghost') {
      return '去鬼影范围';
    }
    if (layer.maskKind === 'focus-source') {
      return '焦点来源范围';
    }
    if (layer.maskKind === 'panorama-seam') {
      return '接缝修补范围';
    }
    if (layer.maskKind === 'milky-way-boundary') {
      return '天空边界';
    }
    return layer.maskKind === 'blank' ? '基础蒙版' : '组合蒙版';
  }

  private async openLayerMaskEditor(): Promise<void> {
    if (!this.presentGateDecision(FeatureGateService.maskTools(this.remoteAccessState))) {
      return;
    }
    const layer = this.selectedLayerMask();
    if (layer === undefined) {
      this.editorStatusMessage = '请先选择可编辑的图像图层';
      return;
    }
    if (layer.assetUri.trim() === '' && layer.type !== GROUP_LAYER_TYPE && layer.type !== ADJUSTMENT_LAYER_TYPE) {
      this.editorStatusMessage = '当前图层没有可用于蒙版的画布内容';
      return;
    }
    if (layer.locked) {
      this.editorStatusMessage = '请先解锁图层再编辑蒙版';
      return;
    }
    if (this.selectedLayerMaskUsesCanvasPreview() &&
      (this.canvasCompositePreviewUri.trim() === '' || this.canvasCompositePreviewStale)) {
      this.requestCanvasCompositePreview(this.editorSession, 0, true);
    }
    this.showLayerMaskDialog = true;
    this.layerMaskMessage = '';
    this.layerMaskSemanticProgress = 0;
    this.layerMaskSemanticCancelToken = undefined;
    this.layerMaskBrushPoints = [];
    if (!this.selectedLayerHasMask()) {
      await this.createSolidLayerMask(true);
    }
  }

  private applyLayerMaskDescriptor(descriptor: LayerMaskDescriptor, message: string,
    layerId: string = this.editorSession.selectedLayerId): void {
    const nextSession = EditorSessionService.attachLayerMask(this.editorSession, layerId, descriptor);
    if (nextSession === this.editorSession) {
      this.layerMaskMessage = '当前图层无法挂接蒙版';
      return;
    }
    this.updateEditorSession(nextSession);
    this.removeAdjustmentPreview(layerId);
    if (this.editorSession.selectedLayerId === layerId) {
      this.requestSelectedAdjustmentPreview(0);
    }
    this.layerMaskMessage = message;
    this.editorStatusMessage = message;
  }

  private async applyGeneratedLayerMaskDescriptor(
    hostContext: common.Context,
    descriptor: LayerMaskDescriptor,
    message: string,
    targetLayerId: string,
    baseMaskUri: string,
    combineMode: string
  ): Promise<void> {
    const targetBeforeCombine = this.getEditorLayer(targetLayerId);
    const targetMaskBeforeCombine = targetBeforeCombine === undefined || targetBeforeCombine.maskUri === undefined
      ? '' : targetBeforeCombine.maskUri;
    if (targetBeforeCombine === undefined || targetBeforeCombine.locked || targetMaskBeforeCombine !== baseMaskUri) {
      this.layerMaskMessage = '生成期间目标图层或原蒙版已改变，请重试';
      return;
    }
    let resolved = descriptor;
    let resolvedMessage = message;
    if (baseMaskUri.trim() !== '' && combineMode !== 'replace') {
      resolved = await RasterMaskService.combine(
        hostContext, baseMaskUri, descriptor.maskUri, combineMode as MaskCombineMode
      );
      const operation = combineMode === 'union' ? '并入' : (combineMode === 'intersection' ? '相交' : '减去');
      resolvedMessage = `${message}，已与原蒙版${operation}`;
    }
    // 组合和写盘均为异步；用稳定图层 ID 与原蒙版 URI 做乐观锁，避免切层或另一项操作覆盖新结果。
    const targetBeforeCommit = this.getEditorLayer(targetLayerId);
    const targetMaskBeforeCommit = targetBeforeCommit === undefined || targetBeforeCommit.maskUri === undefined
      ? '' : targetBeforeCommit.maskUri;
    if (targetBeforeCommit === undefined || targetBeforeCommit.locked || targetMaskBeforeCommit !== baseMaskUri) {
      this.layerMaskMessage = '处理期间目标图层或原蒙版已改变，未覆盖现有蒙版';
      return;
    }
    this.applyLayerMaskDescriptor(resolved, resolvedMessage, targetLayerId);
  }

  private async copySelectedLayerMask(): Promise<void> {
    const layer = this.selectedLayerMask();
    if (layer === undefined || layer.maskUri === undefined || layer.maskUri.trim() === '' || this.layerMaskBusy) {
      this.layerMaskMessage = '当前图层没有可复制的蒙版';
      return;
    }
    const targetLayerId = layer.id;
    const maskUri = layer.maskUri;
    const expectedSize: MaskSize | undefined = layer.maskWidth === undefined || layer.maskHeight === undefined
      ? undefined : { width: layer.maskWidth, height: layer.maskHeight };
    this.layerMaskBusy = true;
    this.layerMaskMessage = '正在验证蒙版像素';
    try {
      const descriptor = await RasterMaskService.validate(maskUri, expectedSize);
      const current = this.getEditorLayer(targetLayerId);
      if (current === undefined || current.maskUri !== maskUri) {
        this.layerMaskMessage = '复制期间目标蒙版已改变，请重试';
        return;
      }
      this.copiedLayerMask = {
        descriptor,
        enabled: current.maskEnabled !== false,
        inverted: current.maskInverted === true,
        density: current.maskDensity === undefined ? 1 : Math.max(0, Math.min(1, current.maskDensity))
      };
      this.hasCopiedLayerMask = true;
      this.layerMaskMessage = `已复制 ${descriptor.width} × ${descriptor.height} 蒙版`;
    } catch (error) {
      this.layerMaskMessage = this.layerMaskErrorMessage(error as Error);
    } finally {
      this.layerMaskBusy = false;
    }
  }

  private async pasteLayerMaskToSelectedLayer(): Promise<void> {
    const layer = this.selectedLayerMask();
    const clipboard = this.copiedLayerMask;
    if (layer === undefined || clipboard === undefined || this.layerMaskBusy) {
      this.layerMaskMessage = '还没有可粘贴的蒙版';
      return;
    }
    if (layer.locked) {
      this.layerMaskMessage = '请先解锁目标图层';
      return;
    }
    const targetLayerId = layer.id;
    const targetMaskUri = layer.maskUri === undefined ? '' : layer.maskUri;
    const targetMaskWidth = layer.maskWidth;
    const targetMaskHeight = layer.maskHeight;
    // 已有蒙版明确了目标像素网格；粘贴不能静默缩放。无蒙版的新目标采用复制蒙版本身的固定网格。
    if (layer.maskWidth !== undefined && layer.maskHeight !== undefined &&
      (layer.maskWidth !== clipboard.descriptor.width || layer.maskHeight !== clipboard.descriptor.height)) {
      this.layerMaskMessage = `目标蒙版为 ${layer.maskWidth} × ${layer.maskHeight}，与复制的 ` +
        `${clipboard.descriptor.width} × ${clipboard.descriptor.height} 不一致`;
      return;
    }
    this.layerMaskBusy = true;
    this.layerMaskMessage = '正在核对并粘贴蒙版';
    try {
      const descriptor = await RasterMaskService.validate(clipboard.descriptor.maskUri, {
        width: clipboard.descriptor.width,
        height: clipboard.descriptor.height
      });
      const current = this.getEditorLayer(targetLayerId);
      const currentMaskUri = current === undefined || current.maskUri === undefined ? '' : current.maskUri;
      if (current === undefined || current.locked || currentMaskUri !== targetMaskUri ||
        current.maskWidth !== targetMaskWidth || current.maskHeight !== targetMaskHeight) {
        this.layerMaskMessage = '粘贴期间目标图层已改变';
        return;
      }
      let nextSession = EditorSessionService.attachLayerMask(this.editorSession, targetLayerId, descriptor);
      nextSession = EditorSessionService.setLayerMaskEnabled(nextSession, targetLayerId, clipboard.enabled);
      nextSession = EditorSessionService.setLayerMaskInverted(nextSession, targetLayerId, clipboard.inverted);
      nextSession = EditorSessionService.setLayerMaskDensity(nextSession, targetLayerId, clipboard.density);
      if (nextSession === this.editorSession) {
        this.layerMaskMessage = '当前图层无法粘贴蒙版';
        return;
      }
      this.updateEditorSession(nextSession);
      this.removeAdjustmentPreview(targetLayerId);
      if (this.editorSession.selectedLayerId === targetLayerId) {
        this.requestSelectedAdjustmentPreview(0);
      }
      this.layerMaskMessage = '蒙版已粘贴；像素文件保持不可变共享';
      this.editorStatusMessage = this.layerMaskMessage;
    } catch (error) {
      this.layerMaskMessage = this.layerMaskErrorMessage(error as Error);
    } finally {
      this.layerMaskBusy = false;
    }
  }

  private async createSolidLayerMask(selected: boolean): Promise<void> {
    const hostContext = this.getUIContext().getHostContext();
    const layer = this.selectedLayerMask();
    if (hostContext === undefined || layer === undefined || this.layerMaskBusy) {
      return;
    }
    const targetLayerId = layer.id;
    const baseMaskUri = layer.maskUri === undefined ? '' : layer.maskUri;
    const combineMode = this.layerMaskCombineMode;
    this.layerMaskBusy = true;
    this.layerMaskMessage = selected ? '正在创建全显蒙版' : '正在创建全隐蒙版';
    try {
      const descriptor = await RasterMaskService.createBlank(hostContext, { width: 900, height: 600 }, selected);
      await this.applyGeneratedLayerMaskDescriptor(
        hostContext, descriptor, selected ? '已创建全显蒙版' : '已创建全隐蒙版',
        targetLayerId, baseMaskUri, combineMode
      );
      this.layerMaskPaintMode = selected ? 'erase' : 'add';
    } catch (error) {
      this.layerMaskMessage = this.layerMaskErrorMessage(error as Error);
    } finally {
      this.layerMaskBusy = false;
    }
  }

  private async createLinearLayerMask(): Promise<void> {
    const hostContext = this.getUIContext().getHostContext();
    const layer = this.selectedLayerMask();
    if (hostContext === undefined || layer === undefined || this.layerMaskBusy) {
      return;
    }
    const targetLayerId = layer.id;
    const baseMaskUri = layer.maskUri === undefined ? '' : layer.maskUri;
    const combineMode = this.layerMaskCombineMode;
    const size = this.selectedLayerMaskSize();
    this.layerMaskBusy = true;
    this.layerMaskMessage = '正在生成线性渐变';
    try {
      const descriptor = await RasterMaskService.createLinearGradient(hostContext, size, {
        startX: size.width / 2,
        startY: 0,
        endX: size.width / 2,
        endY: size.height,
        hardness: 0.25,
        invert: false
      });
      await this.applyGeneratedLayerMaskDescriptor(
        hostContext, descriptor, '已生成从上到下的线性渐变蒙版',
        targetLayerId, baseMaskUri, combineMode
      );
    } catch (error) {
      this.layerMaskMessage = this.layerMaskErrorMessage(error as Error);
    } finally {
      this.layerMaskBusy = false;
    }
  }

  private async createRadialLayerMask(): Promise<void> {
    const hostContext = this.getUIContext().getHostContext();
    const layer = this.selectedLayerMask();
    if (hostContext === undefined || layer === undefined || this.layerMaskBusy) {
      return;
    }
    const targetLayerId = layer.id;
    const baseMaskUri = layer.maskUri === undefined ? '' : layer.maskUri;
    const combineMode = this.layerMaskCombineMode;
    const size = this.selectedLayerMaskSize();
    this.layerMaskBusy = true;
    this.layerMaskMessage = '正在生成径向渐变';
    try {
      const descriptor = await RasterMaskService.createRadialGradient(hostContext, size, {
        centerX: size.width / 2,
        centerY: size.height / 2,
        radiusX: size.width * 0.42,
        radiusY: size.height * 0.42,
        hardness: 0.2,
        invert: false
      });
      await this.applyGeneratedLayerMaskDescriptor(
        hostContext, descriptor, '已生成居中的径向渐变蒙版',
        targetLayerId, baseMaskUri, combineMode
      );
    } catch (error) {
      this.layerMaskMessage = this.layerMaskErrorMessage(error as Error);
    } finally {
      this.layerMaskBusy = false;
    }
  }

  private async createLuminanceLayerMask(): Promise<void> {
    const hostContext = this.getUIContext().getHostContext();
    const layer = this.selectedLayerMask();
    if (hostContext === undefined || layer === undefined || this.layerMaskBusy) {
      return;
    }
    if (layer.assetUri.trim() === '') {
      this.layerMaskMessage = '亮度范围需要像素图层；组与调整图层可使用画笔、线性或径向蒙版';
      return;
    }
    const targetLayerId = layer.id;
    const baseMaskUri = layer.maskUri === undefined ? '' : layer.maskUri;
    const combineMode = this.layerMaskCombineMode;
    this.layerMaskBusy = true;
    this.layerMaskMessage = '正在分析画面亮度';
    try {
      const descriptor = await RasterMaskService.createLuminanceRange(hostContext, layer.assetUri, {
        minimum: Math.round(Math.min(this.layerMaskLuminanceMinimum, this.layerMaskLuminanceMaximum)),
        maximum: Math.round(Math.max(this.layerMaskLuminanceMinimum, this.layerMaskLuminanceMaximum)),
        feather: Math.round(this.layerMaskLuminanceFeather),
        invert: false
      });
      await this.applyGeneratedLayerMaskDescriptor(
        hostContext, descriptor, '亮度范围蒙版已按原图像素生成',
        targetLayerId, baseMaskUri, combineMode
      );
    } catch (error) {
      this.layerMaskMessage = this.layerMaskErrorMessage(error as Error);
    } finally {
      this.layerMaskBusy = false;
    }
  }

  private async createColorLayerMask(): Promise<void> {
    const hostContext = this.getUIContext().getHostContext();
    const layer = this.selectedLayerMask();
    if (hostContext === undefined || layer === undefined || this.layerMaskBusy) {
      return;
    }
    if (layer.assetUri.trim() === '') {
      this.layerMaskMessage = '颜色范围需要像素图层；组与调整图层可使用画笔、线性或径向蒙版';
      return;
    }
    const targetLayerId = layer.id;
    const baseMaskUri = layer.maskUri === undefined ? '' : layer.maskUri;
    const combineMode = this.layerMaskCombineMode;
    this.layerMaskBusy = true;
    this.layerMaskMessage = '正在分析画面颜色';
    try {
      const descriptor = await RasterMaskService.createColorRange(hostContext, layer.assetUri, {
        target: {
          red: Math.round(this.layerMaskTargetRed),
          green: Math.round(this.layerMaskTargetGreen),
          blue: Math.round(this.layerMaskTargetBlue)
        },
        tolerance: this.layerMaskColorTolerance,
        feather: this.layerMaskColorFeather,
        invert: false
      });
      await this.applyGeneratedLayerMaskDescriptor(
        hostContext, descriptor, '颜色范围蒙版已按原图像素生成',
        targetLayerId, baseMaskUri, combineMode
      );
    } catch (error) {
      this.layerMaskMessage = this.layerMaskErrorMessage(error as Error);
    } finally {
      this.layerMaskBusy = false;
    }
  }

  private cancelSemanticLayerMask(): void {
    if (this.layerMaskSemanticCancelToken === undefined) {
      return;
    }
    RasterMaskService.cancelSemantic(this.layerMaskSemanticCancelToken);
    this.layerMaskMessage = '正在安全停止识别';
  }

  private async createSemanticLayerMask(kind: string): Promise<void> {
    const hostContext = this.getUIContext().getHostContext();
    const layer = this.selectedLayerMask();
    if (hostContext === undefined || layer === undefined || this.layerMaskBusy) {
      return;
    }
    if (layer.assetUri.trim() === '') {
      this.layerMaskMessage = '天空、地景和星点识别需要直接读取像素图层';
      return;
    }
    const targetLayerId = layer.id;
    const baseMaskUri = layer.maskUri === undefined ? '' : layer.maskUri;
    const combineMode = this.layerMaskCombineMode;
    const token = RasterMaskService.createSemanticCancelToken();
    this.layerMaskSemanticCancelToken = token;
    this.layerMaskSemanticProgress = 0;
    this.layerMaskBusy = true;
    this.layerMaskMessage = kind === 'sky' ? '正在识别天空' :
      (kind === 'ground' ? '正在识别地景' : '正在识别星点');
    this.editorStatusMessage = this.layerMaskMessage;
    const progressHandler = (progress: SemanticMaskProgress): void => {
      if (this.layerMaskSemanticCancelToken === token && !token.cancelled) {
        this.layerMaskSemanticProgress = progress.fraction;
      }
    };
    try {
      let descriptor: LayerMaskDescriptor;
      if (kind === 'sky' || kind === 'ground') {
        const skySpec: SkyMaskSpec = {
          sensitivity: this.layerMaskSkySensitivity / 100,
          featherRadius: Math.round(this.layerMaskSkyFeather),
          edgeProtection: this.layerMaskSkyEdgeProtection / 100
        };
        descriptor = kind === 'sky'
          ? await RasterMaskService.createSkyMask(
            hostContext, layer.assetUri, skySpec, token, progressHandler
          )
          : await RasterMaskService.createGroundMask(
            hostContext, layer.assetUri, skySpec, token, progressHandler
          );
      } else {
        const starSpec: StarMaskSpec = {
          sensitivity: this.layerMaskStarSensitivity / 100,
          radius: this.layerMaskStarRadius,
          minimumBrightness: Math.round(this.layerMaskStarMinimumBrightness),
          colorProtection: RasterMaskService.defaultStarMaskSpec().colorProtection
        };
        descriptor = await RasterMaskService.createStarMask(
          hostContext, layer.assetUri, starSpec, token, progressHandler
        );
      }
      if (token.cancelled || this.layerMaskSemanticCancelToken !== token) {
        return;
      }
      const message = kind === 'sky' ? '天空蒙版已生成，可继续用画笔修边' :
        (kind === 'ground' ? '地景蒙版已生成，可继续用画笔修边' : '星点蒙版已生成，可继续增减范围');
      this.layerMaskSemanticProgress = 1;
      await this.applyGeneratedLayerMaskDescriptor(
        hostContext, descriptor, message, targetLayerId, baseMaskUri, combineMode
      );
    } catch (error) {
      const maskError = error as RasterMaskError;
      this.layerMaskMessage = maskError.code === 'CANCELLED'
        ? '已停止识别，原蒙版未改变' : this.layerMaskErrorMessage(error as Error);
      this.editorStatusMessage = this.layerMaskMessage;
    } finally {
      if (this.layerMaskSemanticCancelToken === token) {
        this.layerMaskSemanticCancelToken = undefined;
        this.layerMaskBusy = false;
      }
    }
  }

  private toggleSelectedLayerMaskEnabled(): void {
    const nextSession = EditorSessionService.toggleLayerMaskEnabled(
      this.editorSession, this.editorSession.selectedLayerId
    );
    if (nextSession !== this.editorSession) {
      this.updateEditorSession(nextSession);
      this.requestSelectedAdjustmentPreview(0);
      this.layerMaskMessage = this.selectedLayerMaskEnabled() ? '蒙版已启用' : '蒙版已停用';
    }
  }

  private toggleSelectedLayerMaskInverted(): void {
    const nextSession = EditorSessionService.toggleLayerMaskInverted(
      this.editorSession, this.editorSession.selectedLayerId
    );
    if (nextSession !== this.editorSession) {
      this.updateEditorSession(nextSession);
      this.requestSelectedAdjustmentPreview(0);
      this.layerMaskMessage = '蒙版反相状态已更新';
    }
  }

  private removeSelectedLayerMask(): void {
    const nextSession = EditorSessionService.removeLayerMask(this.editorSession, this.editorSession.selectedLayerId);
    if (nextSession !== this.editorSession) {
      this.updateEditorSession(nextSession);
      this.requestSelectedAdjustmentPreview(0);
      this.layerMaskMessage = '蒙版已移除';
      this.showLayerMaskDialog = false;
      this.editorStatusMessage = '图层蒙版已移除';
    }
  }

  private maskEditorPreviewWidth(): number {
    return Math.min(600, Math.max(420, this.viewportWidth - 390));
  }

  private maskEditorPreviewHeight(): number {
    return this.maskEditorPreviewWidth() * 2 / 3;
  }

  private handleLayerMaskTouch(event: TouchEvent): void {
    if (this.layerMaskBusy || !this.selectedLayerHasMask()) {
      return;
    }
    if (this.selectedLayerMaskUsesCanvasPreview() && this.canvasCompositePreviewStale) {
      this.layerMaskMessage = '合成预览仍在更新，完成后即可落笔';
      return;
    }
    if (event.type === TouchType.Cancel) {
      this.layerMaskBrushPoints = [];
      return;
    }
    const touches = event.touches.length > 0 ? event.touches : event.changedTouches;
    if (touches.length === 0) {
      return;
    }
    if (event.type === TouchType.Down) {
      this.layerMaskBrushPoints = [];
    }
    const touch = touches[0];
    const size = this.selectedLayerMaskSize();
    const pressure = touch.pressure === undefined || touch.pressure <= 0 ? 1 : Math.min(1, touch.pressure);
    const point: MaskBrushPoint = {
      x: Math.max(0, Math.min(size.width - 1, touch.x / this.maskEditorPreviewWidth() * size.width)),
      y: Math.max(0, Math.min(size.height - 1, touch.y / this.maskEditorPreviewHeight() * size.height)),
      pressure
    };
    const previous = this.layerMaskBrushPoints.length === 0
      ? undefined
      : this.layerMaskBrushPoints[this.layerMaskBrushPoints.length - 1];
    if (previous === undefined || Math.abs(previous.x - point.x) + Math.abs(previous.y - point.y) >= 1) {
      this.layerMaskBrushPoints.push(point);
    }
    if (event.type === TouchType.Up) {
      const strokePoints = this.layerMaskBrushPoints.slice();
      this.layerMaskBrushPoints = [];
      void this.commitLayerMaskBrushStroke(strokePoints);
    }
  }

  private async commitLayerMaskBrushStroke(points: MaskBrushPoint[]): Promise<void> {
    const hostContext = this.getUIContext().getHostContext();
    const layer = this.selectedLayerMask();
    if (hostContext === undefined || layer === undefined || layer.maskUri === undefined ||
      layer.maskUri.trim() === '' || points.length === 0 || this.layerMaskBusy) {
      return;
    }
    const size = this.selectedLayerMaskSize();
    const radius = this.layerMaskBrushRadius / this.maskEditorPreviewWidth() * size.width;
    const stroke: MaskBrushStroke = {
      points,
      radius: Math.max(1, radius),
      hardness: this.layerMaskBrushHardness / 100,
      flow: this.layerMaskBrushFlow / 100,
      mode: this.layerMaskPaintMode === 'erase' ? 'erase' : 'add'
    };
    this.layerMaskBusy = true;
    this.layerMaskMessage = '正在写入蒙版笔触';
    try {
      const descriptor = await RasterMaskService.applyBrushStroke(hostContext, layer.maskUri, stroke);
      this.applyLayerMaskDescriptor(
        descriptor,
        this.layerMaskPaintMode === 'erase' ? '已擦除蒙版区域' : '已添加蒙版区域',
        layer.id
      );
    } catch (error) {
      this.layerMaskMessage = this.layerMaskErrorMessage(error as Error);
    } finally {
      this.layerMaskBusy = false;
    }
  }

  private layerMaskErrorMessage(error: Error): string {
    const maskError = error as RasterMaskError;
    return maskError.message === '' ? '局部蒙版处理失败' : maskError.message;
  }

  private async openLocalRepairEditor(mode: string): Promise<void> {
    const layer = this.getEditorLayer(this.editorSession.selectedLayerId);
    if (layer === undefined || layer.assetUri.trim() === '') {
      this.editorStatusMessage = '请先选择可编辑的图像图层';
      return;
    }
    if (layer.type === 'RAW') {
      this.editorStatusMessage = 'RAW 原片需要先显影，再进行局部修复';
      return;
    }
    if (layer.locked) {
      this.editorStatusMessage = '请先解锁图层再进行局部修复';
      return;
    }
    this.localRepairMode = mode === 'clone' ? 'clone' : 'heal';
    this.localRepairPickingSource = this.localRepairMode === 'clone';
    this.localRepairSourceReady = false;
    this.localRepairStrokePoints = [];
    this.localRepairSamplingGesture = false;
    this.localRepairProgress = 0;
    this.localRepairPhase = '';
    this.localRepairCursorVisible = false;
    this.localRepairBusy = true;
    this.localRepairMessage = '正在读取图像尺寸';
    this.showLocalRepairDialog = true;
    try {
      const size = await LocalRepairDocumentService.probeUri(layer.assetUri) as LocalRepairDocumentProbe;
      this.localRepairImageWidth = size.width;
      this.localRepairImageHeight = size.height;
      this.localRepairMessage = this.localRepairMode === 'clone'
        ? '轻点照片设置取样点，然后在目标区域涂抹'
        : '直接在瑕疵上涂抹；修复会自动从邻近区域取样';
    } catch (error) {
      const message = (error as Error).message;
      this.showLocalRepairDialog = false;
      this.editorStatusMessage = message === '' ? '无法读取局部修复图层' : message;
    } finally {
      this.localRepairBusy = false;
    }
  }

  private closeLocalRepairEditor(): void {
    if (this.localRepairBusy) {
      return;
    }
    this.showLocalRepairDialog = false;
    this.localRepairStrokePoints = [];
    this.localRepairSamplingGesture = false;
    this.localRepairCursorVisible = false;
  }

  private setLocalRepairMode(mode: string): void {
    if (this.localRepairBusy) {
      return;
    }
    this.localRepairMode = mode === 'clone' ? 'clone' : 'heal';
    this.localRepairStrokePoints = [];
    this.localRepairCursorVisible = false;
    if (this.localRepairMode === 'clone' && !this.localRepairSourceReady) {
      this.localRepairPickingSource = true;
      this.localRepairMessage = '轻点照片设置克隆取样点';
    } else {
      this.localRepairPickingSource = false;
      this.localRepairMessage = this.localRepairMode === 'clone'
        ? '在目标区域涂抹，取样点会保持固定偏移'
        : '直接在瑕疵上涂抹；修复会自动从邻近区域取样';
    }
  }

  private beginLocalRepairSourcePick(): void {
    if (this.localRepairBusy) {
      return;
    }
    this.localRepairPickingSource = true;
    this.localRepairStrokePoints = [];
    this.localRepairCursorVisible = false;
    this.localRepairMessage = '轻点照片设置取样点';
  }

  private localRepairPreviewWidth(): number {
    return Math.min(700, Math.max(440, this.viewportWidth - 430));
  }

  private localRepairPreviewHeight(): number {
    return Math.min(480, Math.max(320, this.viewportHeight - 210));
  }

  private localRepairRenderedScale(): number {
    const width = Math.max(1, this.localRepairImageWidth);
    const height = Math.max(1, this.localRepairImageHeight);
    return Math.min(this.localRepairPreviewWidth() / width, this.localRepairPreviewHeight() / height);
  }

  private localRepairRenderedWidth(): number {
    return this.localRepairImageWidth * this.localRepairRenderedScale();
  }

  private localRepairRenderedHeight(): number {
    return this.localRepairImageHeight * this.localRepairRenderedScale();
  }

  private localRepairImageOffsetX(): number {
    return (this.localRepairPreviewWidth() - this.localRepairRenderedWidth()) / 2;
  }

  private localRepairImageOffsetY(): number {
    return (this.localRepairPreviewHeight() - this.localRepairRenderedHeight()) / 2;
  }

  private localRepairSourcePreviewX(): number {
    return this.localRepairImageOffsetX() + this.localRepairSourceX / Math.max(1, this.localRepairImageWidth) *
      this.localRepairRenderedWidth();
  }

  private localRepairSourcePreviewY(): number {
    return this.localRepairImageOffsetY() + this.localRepairSourceY / Math.max(1, this.localRepairImageHeight) *
      this.localRepairRenderedHeight();
  }

  private localRepairBrushPreviewDiameter(): number {
    return Math.max(10, this.localRepairBrushRadius * 2 * this.localRepairRenderedScale());
  }

  private handleLocalRepairTouch(event: TouchEvent): void {
    if (this.localRepairBusy) {
      return;
    }
    if (event.type === TouchType.Cancel) {
      this.localRepairStrokePoints = [];
      this.localRepairSamplingGesture = false;
      this.localRepairCursorVisible = false;
      return;
    }
    const touches = event.touches.length > 0 ? event.touches : event.changedTouches;
    if (touches.length === 0) {
      return;
    }
    if (this.localRepairSamplingGesture) {
      if (event.type === TouchType.Up) {
        this.localRepairSamplingGesture = false;
      }
      return;
    }
    if (this.localRepairMode === 'clone' && !this.localRepairSourceReady && !this.localRepairPickingSource) {
      this.beginLocalRepairSourcePick();
      return;
    }
    const touch = touches[0];
    const localX = touch.x - this.localRepairImageOffsetX();
    const localY = touch.y - this.localRepairImageOffsetY();
    const inside = localX >= 0 && localY >= 0 && localX <= this.localRepairRenderedWidth() &&
      localY <= this.localRepairRenderedHeight();
    if (!inside) {
      if (event.type === TouchType.Up && this.localRepairStrokePoints.length > 0) {
        const points = this.localRepairStrokePoints.slice();
        this.localRepairStrokePoints = [];
        this.localRepairCursorVisible = false;
        void this.commitLocalRepairStroke(points);
      }
      return;
    }
    const pressure = touch.pressure === undefined || touch.pressure <= 0 ? 1 : Math.min(1, touch.pressure);
    const point: LocalRepairPointInput = {
      x: Math.max(0, Math.min(this.localRepairImageWidth - 1,
        localX / Math.max(1, this.localRepairRenderedWidth()) * this.localRepairImageWidth)),
      y: Math.max(0, Math.min(this.localRepairImageHeight - 1,
        localY / Math.max(1, this.localRepairRenderedHeight()) * this.localRepairImageHeight)),
      pressure
    };
    if (this.localRepairPickingSource && event.type === TouchType.Down) {
      this.localRepairSourceX = point.x;
      this.localRepairSourceY = point.y;
      this.localRepairSourceReady = true;
      this.localRepairPickingSource = false;
      this.localRepairSamplingGesture = true;
      this.localRepairMessage = '取样点已设置；现在在目标区域涂抹';
      return;
    }
    if (event.type === TouchType.Down) {
      this.localRepairStrokePoints = [];
    }
    this.localRepairCursorVisible = event.type !== TouchType.Up;
    this.localRepairCursorX = touch.x;
    this.localRepairCursorY = touch.y;
    const previous = this.localRepairStrokePoints.length === 0
      ? undefined : this.localRepairStrokePoints[this.localRepairStrokePoints.length - 1];
    if (previous === undefined || Math.abs(previous.x - point.x) + Math.abs(previous.y - point.y) >= 0.75) {
      this.localRepairStrokePoints.push(point);
    }
    if (event.type === TouchType.Up) {
      const points = this.localRepairStrokePoints.slice();
      this.localRepairStrokePoints = [];
      this.localRepairCursorVisible = false;
      void this.commitLocalRepairStroke(points);
    }
  }

  private localRepairPhaseLabel(phase: string): string {
    if (phase === 'opening') {
      return '打开图像';
    }
    if (phase === 'decoding') {
      return '解码像素';
    }
    if (phase === 'repairing') {
      return this.localRepairMode === 'clone' ? '克隆像素' : '融合修复';
    }
    if (phase === 'encoding') {
      return '生成结果';
    }
    if (phase === 'verifying') {
      return '校验结果';
    }
    if (phase === 'committing') {
      return '写入项目';
    }
    return phase === 'complete' ? '完成' : '处理中';
  }

  private async commitLocalRepairStroke(points: LocalRepairPointInput[]): Promise<void> {
    const hostContext = this.getUIContext().getHostContext();
    const layerId = this.editorSession.selectedLayerId;
    const layer = this.getEditorLayer(layerId);
    if (hostContext === undefined || layer === undefined || layer.assetUri.trim() === '' ||
      layer.locked || layer.type === 'RAW' || points.length === 0 || this.localRepairBusy) {
      return;
    }
    if (this.localRepairMode === 'clone' && !this.localRepairSourceReady) {
      this.beginLocalRepairSourcePick();
      return;
    }
    const first = points[0];
    let sourceOffsetX = 0;
    let sourceOffsetY = 0;
    if (this.localRepairSourceReady) {
      sourceOffsetX = this.localRepairSourceX - first.x;
      sourceOffsetY = this.localRepairSourceY - first.y;
    } else {
      const spacing = Math.max(this.localRepairBrushRadius * 3, this.localRepairImageWidth * 0.04);
      const sourceX = first.x + spacing < this.localRepairImageWidth
        ? first.x + spacing : Math.max(0, first.x - spacing);
      sourceOffsetX = sourceX - first.x;
    }
    const sourceUri = layer.assetUri;
    const token = LocalRepairDocumentService.createCancelToken();
    this.localRepairCancelToken = token;
    this.localRepairBusy = true;
    this.localRepairProgress = 0;
    this.localRepairPhase = '准备处理';
    this.localRepairMessage = this.localRepairMode === 'clone' ? '正在克隆取样区域' : '正在融合邻近区域';
    try {
      const result = await LocalRepairDocumentService.repairUri(hostContext, {
        sourceUri,
        outputBaseName: `${layer.name}-${this.localRepairMode === 'clone' ? '克隆' : '修复'}`,
        stroke: {
          mode: this.localRepairMode === 'clone' ? 'clone' : 'heal',
          points,
          radius: this.localRepairBrushRadius,
          hardness: this.localRepairBrushHardness / 100,
          opacity: this.localRepairBrushOpacity / 100,
          sourceOffsetX,
          sourceOffsetY
        }
      }, token, (progress: LocalRepairDocumentProgress): void => {
        this.localRepairProgress = Math.round(progress.fraction * 100);
        this.localRepairPhase = this.localRepairPhaseLabel(progress.phase);
      });
      const currentLayer = this.getEditorLayer(layerId);
      if (currentLayer === undefined || currentLayer.assetUri !== sourceUri) {
        this.localRepairMessage = '图层已发生变化，本次结果未覆盖当前编辑状态';
        return;
      }
      const nextSession = EditorSessionService.replaceLayerRasterAsset(this.editorSession, layerId, result.uri);
      if (nextSession === this.editorSession) {
        this.localRepairMessage = '当前图层无法写入局部修复结果';
        return;
      }
      this.removeAdjustmentPreview(layerId);
      this.updateEditorSession(nextSession);
      this.requestSelectedAdjustmentPreview(0);
      this.localRepairImageWidth = result.width;
      this.localRepairImageHeight = result.height;
      this.localRepairProgress = 100;
      this.localRepairPhase = '完成';
      this.localRepairMessage = this.localRepairMode === 'clone'
        ? `已克隆 ${result.affectedPixelCount} 个像素，可撤销`
        : `已修复 ${result.affectedPixelCount} 个像素，可撤销`;
      this.editorStatusMessage = this.localRepairMode === 'clone' ? '克隆笔触已应用' : '局部修复已应用';
    } catch (error) {
      const repairError = error as LocalRepairDocumentError;
      if (repairError.code === 'CANCELLED') {
        this.localRepairMessage = '已取消本次局部修复';
      } else {
        this.localRepairMessage = repairError.message === '' ? '局部修复失败' : repairError.message;
      }
    } finally {
      if (this.localRepairCancelToken === token) {
        this.localRepairCancelToken = undefined;
      }
      this.localRepairBusy = false;
    }
  }

  private cancelLocalRepairTask(): void {
    if (this.localRepairCancelToken === undefined) {
      return;
    }
    LocalRepairDocumentService.cancel(this.localRepairCancelToken);
    this.localRepairMessage = '正在取消本次处理';
  }

  private setLayerGlow(layerId: string, glow: number): void {
    if (this.isEditorLayerLocked(layerId)) {
      return;
    }
    this.updateEditorSession(EditorSessionService.setLayerGlow(this.editorSession, layerId, glow), false);
    this.editorStatusMessage = `Orton 柔光：${Math.round(glow)}%`;
  }

  private selectedLayerClippingBaseIndex(): number {
    const selectedIndex = this.editorSession.document.layers.findIndex(
      (layer: EditorLayer) => layer.id === this.editorSession.selectedLayerId
    );
    return findVisibleClippingBaseIndex(this.editorSession.document.layers, selectedIndex);
  }

  private canSelectedLayerClipToBelow(): boolean {
    const layer = this.getEditorLayer(this.editorSession.selectedLayerId);
    return layer !== undefined && !layer.locked && layer.type !== GROUP_LAYER_TYPE &&
      layer.type !== ADJUSTMENT_LAYER_TYPE && layer.type !== '背景' &&
      this.selectedLayerClippingBaseIndex() >= 0;
  }

  private selectedLayerClippingBaseName(): string {
    const index = this.selectedLayerClippingBaseIndex();
    return index < 0 ? '没有可用的下方图层' : this.editorSession.document.layers[index].name;
  }

  private selectedLayerClipToBelowEnabled(): boolean {
    return this.getEditorLayer(this.editorSession.selectedLayerId)?.clipToBelow === true;
  }

  private toggleSelectedLayerClipToBelow(): void {
    const layer = this.getEditorLayer(this.editorSession.selectedLayerId);
    if (layer === undefined || (!this.canSelectedLayerClipToBelow() && layer.clipToBelow !== true)) {
      this.editorStatusMessage = '剪贴需要同一组内紧邻的可见下方图层';
      return;
    }
    const enabled = layer.clipToBelow !== true;
    this.updateEditorSession(
      EditorSessionService.setLayerClipToBelow(this.editorSession, layer.id, enabled),
      false
    );
    this.pushHistory(this.editorSession);
    this.editorStatusMessage = enabled
      ? `已剪贴到“${this.selectedLayerClippingBaseName()}”的透明范围`
      : '已取消剪贴关系';
  }

  private setLayerHighlightBloom(layerId: string, strength: number): void {
    if (this.isEditorLayerLocked(layerId)) {
      return;
    }
    this.updateEditorSession(
      EditorSessionService.setLayerHighlightBloom(this.editorSession, layerId, strength),
      false
    );
    this.editorStatusMessage = `高光扩散：${Math.round(strength)}%`;
  }

  private setLayerGradientSmoothing(layerId: string, strength: number): void {
    if (this.isEditorLayerLocked(layerId)) {
      return;
    }
    this.updateEditorSession(
      EditorSessionService.setLayerGradientSmoothing(this.editorSession, layerId, strength),
      false
    );
    this.editorStatusMessage = `渐变平滑：${Math.round(strength)}%`;
  }

  private setLayerCropPercent(layerId: string, cropPercent: number): void {
    if (this.isEditorLayerLocked(layerId)) {
      return;
    }
    this.updateEditorSession(EditorSessionService.setLayerCropPercent(this.editorSession, layerId, cropPercent), false);
    this.editorStatusMessage = `边缘裁剪：${Math.round(cropPercent)}%`;
  }

  private selectedGeometry(): NormalizedGeometryTransformParameters {
    const geometry = EditorSessionService.getLayerGeometry(
      this.editorSession,
      this.editorSession.selectedLayerId
    );
    return GeometryPipelineService.normalizeParameters(geometry);
  }

  private setSelectedGeometryValue(name: string, value: number, label: string): void {
    const layerId = this.editorSession.selectedLayerId;
    if (layerId === '' || this.isEditorLayerLocked(layerId)) {
      return;
    }
    const geometry: GeometryTransformParameters = EditorSessionService.getLayerGeometry(this.editorSession, layerId);
    if (name === 'k1' || name === 'k2' || name === 'k3' || name === 'p1' || name === 'p2') {
      const emptyLens: BrownConradyCorrection = {};
      const lens: BrownConradyCorrection = geometry.lens === undefined ? emptyLens : geometry.lens;
      if (name === 'k1') {
        lens.k1 = value;
      } else if (name === 'k2') {
        lens.k2 = value;
      } else if (name === 'k3') {
        lens.k3 = value;
      } else if (name === 'p1') {
        lens.p1 = value;
      } else {
        lens.p2 = value;
      }
      geometry.lens = lens;
    } else if (name === 'redScale' || name === 'blueScale') {
      const emptyChromatic: LateralChromaticAberrationCorrection = {};
      const chromatic: LateralChromaticAberrationCorrection = geometry.chromaticAberration === undefined
        ? emptyChromatic
        : geometry.chromaticAberration;
      if (name === 'redScale') {
        chromatic.redScale = value;
      } else {
        chromatic.blueScale = value;
      }
      geometry.chromaticAberration = chromatic;
    } else if (name === 'vignetteAmount' || name === 'vignetteFalloff') {
      const emptyVignette: VignetteCorrection = {};
      const vignette: VignetteCorrection = geometry.vignette === undefined ? emptyVignette : geometry.vignette;
      if (name === 'vignetteAmount') {
        vignette.amount = value;
      } else {
        vignette.falloff = value;
      }
      geometry.vignette = vignette;
    } else if (name === 'horizonDegrees') {
      geometry.horizonDegrees = value;
    } else if (name === 'verticalPerspective') {
      geometry.verticalPerspective = value;
    } else if (name === 'horizontalPerspective') {
      geometry.horizontalPerspective = value;
    } else if (name === 'scale') {
      geometry.scale = value;
    } else if (name === 'crop') {
      geometry.crop = { left: value, top: value, right: value, bottom: value };
    }
    this.updateEditorSession(EditorSessionService.setLayerGeometry(this.editorSession, layerId, geometry), false);
    this.editorStatusMessage = `${label}：${value.toFixed(2)}`;
  }

  private getSelectedEditorLayerX(): number {
    const layer = this.getEditorLayer(this.editorSession.selectedLayerId);
    return layer === undefined ? 0 : layer.x;
  }

  private getSelectedEditorLayerY(): number {
    const layer = this.getEditorLayer(this.editorSession.selectedLayerId);
    return layer === undefined ? 0 : layer.y;
  }

  private getSelectedEditorLayerScalePercent(): number {
    const layer = this.getEditorLayer(this.editorSession.selectedLayerId);
    return layer === undefined ? 100 : Math.round(layer.scaleX * 100);
  }

  private getSelectedEditorLayerRotation(): number {
    const layer = this.getEditorLayer(this.editorSession.selectedLayerId);
    return layer === undefined ? 0 : layer.rotation;
  }

  private getSelectedEditorLayerBrightness(): number {
    const layer = this.getEditorLayer(this.editorSession.selectedLayerId);
    return layer === undefined || layer.brightness === undefined ? 0 : layer.brightness;
  }

  private getSelectedEditorLayerExposure(): number {
    const layer = this.getEditorLayer(this.editorSession.selectedLayerId);
    return layer === undefined || layer.exposure === undefined ? 0 : layer.exposure;
  }

  private getSelectedEditorLayerTemperature(): number {
    const layer = this.getEditorLayer(this.editorSession.selectedLayerId);
    return layer === undefined || layer.temperature === undefined ? 0 : layer.temperature;
  }

  private getSelectedEditorLayerTint(): number {
    const layer = this.getEditorLayer(this.editorSession.selectedLayerId);
    return layer === undefined || layer.tint === undefined ? 0 : layer.tint;
  }

  private getSelectedEditorLayerContrast(): number {
    const layer = this.getEditorLayer(this.editorSession.selectedLayerId);
    return layer === undefined || layer.contrast === undefined ? 0 : layer.contrast;
  }

  private getSelectedEditorLayerSaturation(): number {
    const layer = this.getEditorLayer(this.editorSession.selectedLayerId);
    return layer === undefined || layer.saturation === undefined ? 0 : layer.saturation;
  }

  private getSelectedEditorLayerGlow(): number {
    const layer = this.getEditorLayer(this.editorSession.selectedLayerId);
    return layer === undefined || layer.glow === undefined ? 0 : layer.glow;
  }

  private getSelectedEditorLayerHighlightBloom(): number {
    const layer = this.getEditorLayer(this.editorSession.selectedLayerId);
    return layer === undefined || layer.highlightBloom === undefined ? 0 : layer.highlightBloom;
  }

  private getSelectedEditorLayerGradientSmoothing(): number {
    const layer = this.getEditorLayer(this.editorSession.selectedLayerId);
    return layer === undefined || layer.gradientSmoothing === undefined ? 0 : layer.gradientSmoothing;
  }

  private getSelectedEditorLayerCropPercent(): number {
    const layer = this.getEditorLayer(this.editorSession.selectedLayerId);
    return layer === undefined || layer.cropPercent === undefined ? 0 : layer.cropPercent;
  }

  private layerGlowValue(layer: EditorLayer): number {
    return this.previewUnadjustedColor || layer.glow === undefined ? 0 : layer.glow;
  }

  private adjustmentPreviewForLayer(layer: EditorLayer): AdjustmentPreviewEntry | undefined {
    for (let index = 0; index < this.adjustmentPreviews.length; index += 1) {
      const entry = this.adjustmentPreviews[index];
      if (entry.layerId === layer.id && entry.sourceUri === layer.assetUri) {
        return entry;
      }
    }
    return undefined;
  }

  private layerUsesRasterizedAdjustmentPreview(layer: EditorLayer): boolean {
    return !this.previewUnadjustedColor && this.adjustmentPreviewForLayer(layer) !== undefined;
  }

  private selectedLayerNeedsRasterAdjustmentPreview(): boolean {
    const layer = this.getEditorLayer(this.editorSession.selectedLayerId);
    return layer !== undefined && AdjustmentPipelineService.requiresRasterPreview(layer);
  }

  private layerPreviewUri(layer: EditorLayer): string {
    if (this.previewUnadjustedColor) {
      return this.displayImageUri(layer.assetUri);
    }
    const preview = this.adjustmentPreviewForLayer(layer);
    return this.displayImageUri(preview === undefined ? layer.assetUri : preview.uri);
  }

  /**
   * ImageKit/fileIo accept absolute sandbox paths directly, but ArkUI Image on
   * API 23 requires a file URI. Keep the persisted model as a normal path for
   * processing services and normalize only at the visual boundary.
   */
  private displayImageUri(uri: string): string {
    const normalized = uri.trim();
    if (normalized.startsWith('/')) {
      return `file://${normalized}`;
    }
    return normalized;
  }

  private layerBrightnessFactor(layer: EditorLayer): number {
    if (this.previewUnadjustedColor || this.layerUsesRasterizedAdjustmentPreview(layer)) {
      return 1;
    }
    const exposure = layer.exposure === undefined ? 0 : layer.exposure;
    return Math.pow(2, exposure) * (1 + (layer.brightness === undefined ? 0 : layer.brightness) / 100);
  }

  private layerContrastFactor(layer: EditorLayer): number {
    return this.previewUnadjustedColor || this.layerUsesRasterizedAdjustmentPreview(layer)
      ? 1
      : 1 + (layer.contrast === undefined ? 0 : layer.contrast) / 100;
  }

  private layerSaturationFactor(layer: EditorLayer): number {
    return this.previewUnadjustedColor || this.layerUsesRasterizedAdjustmentPreview(layer)
      ? 1
      : 1 + (layer.saturation === undefined ? 0 : layer.saturation) / 100;
  }

  private layerColorFilter(layer: EditorLayer): ColorFilter {
    if (this.previewUnadjustedColor || this.layerUsesRasterizedAdjustmentPreview(layer)) {
      return new ColorFilter([1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0]);
    }
    const temperature = layer.temperature === undefined ? 0 : layer.temperature;
    const tint = layer.tint === undefined ? 0 : layer.tint;
    // ArkUI Image.brightness on API 23 treats values above its documented
    // visual range as a fully white layer. Exposure is an EV gain and can be
    // greater than 1, so fold it into the color matrix instead. This keeps the
    // direct manipulation preview responsive while preserving the same gain
    // used by the pixel pipeline and export path.
    const lightGain = Math.max(0, Math.min(16, this.layerBrightnessFactor(layer)));
    const redGain = lightGain * Math.max(0.7, 1 + temperature * 0.0025 + tint * 0.001);
    const greenGain = lightGain * Math.max(0.7, 1 - tint * 0.002);
    const blueGain = lightGain * Math.max(0.7, 1 - temperature * 0.0025 + tint * 0.001);
    return new ColorFilter([
      redGain, 0, 0, 0, 0,
      0, greenGain, 0, 0, 0,
      0, 0, blueGain, 0, 0,
      0, 0, 0, 1, 0
    ]);
  }

  private resetSelectedAdjustmentSection(): void {
    const layerId = this.editorSession.selectedLayerId;
    if (layerId === '' || this.isEditorLayerLocked(layerId)) {
      return;
    }
    let nextSession = this.editorSession;
    if (this.editorAdjustSection === 'tone') {
      const adjustments = EditorSessionService.getLayerAdjustments(this.editorSession, layerId);
      adjustments.exposure = 0;
      adjustments.contrast = 0;
      adjustments.highlights = 0;
      adjustments.shadows = 0;
      adjustments.whites = 0;
      adjustments.blacks = 0;
      adjustments.toneCurve = [{ input: 0, output: 0 }, { input: 1, output: 1 }];
      adjustments.rgbCurves = {
        red: [{ input: 0, output: 0 }, { input: 1, output: 1 }],
        green: [{ input: 0, output: 0 }, { input: 1, output: 1 }],
        blue: [{ input: 0, output: 0 }, { input: 1, output: 1 }]
      };
      nextSession = EditorSessionService.setLayerAdjustments(this.editorSession, layerId, adjustments);
      nextSession = EditorSessionService.setLayerBrightness(nextSession, layerId, 0);
    } else if (this.editorAdjustSection === 'color') {
      const adjustments = EditorSessionService.getLayerAdjustments(this.editorSession, layerId);
      adjustments.temperature = 0;
      adjustments.tint = 0;
      adjustments.vibrance = 0;
      adjustments.saturation = 0;
      adjustments.hsl = {
        red: { hue: 0, saturation: 0, luminance: 0 },
        orange: { hue: 0, saturation: 0, luminance: 0 },
        yellow: { hue: 0, saturation: 0, luminance: 0 },
        green: { hue: 0, saturation: 0, luminance: 0 },
        aqua: { hue: 0, saturation: 0, luminance: 0 },
        blue: { hue: 0, saturation: 0, luminance: 0 },
        purple: { hue: 0, saturation: 0, luminance: 0 },
        magenta: { hue: 0, saturation: 0, luminance: 0 }
      };
      adjustments.colorGrading = {
        shadows: { hue: 0, saturation: 0, luminance: 0 },
        midtones: { hue: 0, saturation: 0, luminance: 0 },
        highlights: { hue: 0, saturation: 0, luminance: 0 },
        balance: 0,
        blending: 50
      };
      nextSession = EditorSessionService.setLayerAdjustments(this.editorSession, layerId, adjustments);
    } else if (this.editorAdjustSection === 'effects') {
      const adjustments = EditorSessionService.getLayerAdjustments(this.editorSession, layerId);
      adjustments.texture = 0;
      adjustments.clarity = 0;
      adjustments.dehaze = 0;
      adjustments.sharpening = 0;
      adjustments.noiseReduction = 0;
      adjustments.vignette = 0;
      nextSession = EditorSessionService.setLayerAdjustments(this.editorSession, layerId, adjustments);
      nextSession = EditorSessionService.resetLayerEffects(nextSession, layerId);
    } else {
      nextSession = EditorSessionService.resetLayerGeometry(this.editorSession, layerId);
    }
    this.updateEditorSession(nextSession);
    this.requestSelectedAdjustmentPreview(0);
    this.editorStatusMessage = '当前分组已重置';
  }

  private isEditorLayerLocked(layerId: string): boolean {
    let currentId = layerId;
    const visited: string[] = [];
    while (currentId !== '') {
      if (visited.indexOf(currentId) >= 0) {
        return true;
      }
      visited.push(currentId);
      const layer = this.getEditorLayer(currentId);
      if (layer === undefined) {
        return false;
      }
      if (layer.locked) {
        return true;
      }
      currentId = layer.parentGroupId === undefined ? '' : layer.parentGroupId;
    }
    return false;
  }

  private getEditorLayerBlendMode(layerId: string): string {
    const matchedLayers = this.editorSession.document.layers.filter((layer: EditorLayer) => layer.id === layerId);
    return matchedLayers.length > 0 ? matchedLayers[0].blendMode : 'normal';
  }

  private getBlendModeLabel(mode: string): string {
    if (mode === 'screen') {
      return '滤色';
    }
    if (mode === 'multiply') {
      return '正片叠底';
    }
    if (mode === 'overlay') {
      return '叠加';
    }
    if (mode === 'soft-light') {
      return '柔光';
    }
    if (mode === 'hard-light') {
      return '强光';
    }
    if (mode === 'color') {
      return '颜色';
    }
    if (mode === 'luminosity') {
      return '明度';
    }
    return '正常';
  }

  private getLayerBlendModeValue(layer: EditorLayer): BlendMode {
    if (layer.blendMode === 'screen') {
      return BlendMode.SCREEN;
    }
    if (layer.blendMode === 'multiply') {
      return BlendMode.MULTIPLY;
    }
    if (layer.blendMode === 'overlay') {
      return BlendMode.OVERLAY;
    }
    if (layer.blendMode === 'soft-light') {
      return BlendMode.SOFT_LIGHT;
    }
    if (layer.blendMode === 'hard-light') {
      return BlendMode.HARD_LIGHT;
    }
    if (layer.blendMode === 'color') {
      return BlendMode.COLOR;
    }
    if (layer.blendMode === 'luminosity') {
      return BlendMode.LUMINOSITY;
    }
    return BlendMode.SRC_OVER;
  }

  private getDocumentSizeText(): string {
    if (this.editorSession.document.width <= 0 || this.editorSession.document.height <= 0) {
      return '尺寸尚未读取';
    }
    return `${this.editorSession.document.width} × ${this.editorSession.document.height}`;
  }

  private async saveSessionToFile(silent: boolean = false): Promise<void> {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      this.sessionRecoveredMessage = '保存失败：暂时无法访问本地项目存储';
      if (!silent) {
        this.openContextualFailure(
          '项目保存失败',
          `项目：${this.editorSession.document.projectName}\n问题：${this.sessionRecoveredMessage}`
        );
      }
      return;
    }

    try {
      const savedSession = EditorSessionService.markSaved(this.editorSession);
      ProjectRepositoryService.saveProject(hostContext, savedSession);
      this.updateEditorSession(savedSession, false);
      if (this.editorHistoryCursor >= 0 && this.editorHistoryCursor < this.editorHistory.length) {
        this.editorHistory[this.editorHistoryCursor] = EditorSessionService.cloneSession(savedSession);
      } else {
        this.resetHistory(savedSession);
      }
      try {
        ProjectHistoryRepositoryService.save(
          hostContext,
          savedSession.document.projectId,
          this.editorHistory,
          this.editorHistoryCursor
        );
      } catch (_historyError) {
        this.sessionRecoveredMessage = '项目已保存，但撤销历史暂时无法写入';
      }
      this.refreshProjectLibrary();
      this.sessionRecoveredMessage = `已保存：${savedSession.document.projectName}`;
      if (!silent) {
        this.editorStatusMessage = '项目已保存到本机';
      }
      this.hasLocalProject = true;
    } catch (error) {
      this.sessionRecoveredMessage = ProjectRepositoryService.formatError(error as Error);
      if (!silent) {
        this.editorStatusMessage = '项目保存失败，请检查存储空间后重试';
        this.openContextualFailure(
          '项目保存失败',
          `项目：${this.editorSession.document.projectName}\n问题：${this.sessionRecoveredMessage}`
        );
      }
    }
  }

  private refreshProjectLibrary(): void {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    try {
      this.projectSummaries = ProjectRepositoryService.listProjects(hostContext);
      this.hasLocalProject = this.projectSummaries.length > 0;
    } catch (error) {
      this.projectSummaries = [];
      this.hasLocalProject = false;
      this.sessionRecoveredMessage = ProjectRepositoryService.formatError(error as Error);
      this.openContextualFailure(
        '本地项目读取失败',
        `项目列表暂时无法恢复。\n问题：${this.sessionRecoveredMessage}`,
        'crash'
      );
    }
  }

  private visibleProjectSummaries(): ProjectMetadata[] {
    const query = this.projectSearchQuery.trim().toLowerCase();
    if (query === '') {
      return this.projectSummaries;
    }
    return this.projectSummaries.filter((project: ProjectMetadata) => {
      return project.name.toLowerCase().indexOf(query) >= 0;
    });
  }

  private restoreSessionFromLocal(projectId?: string): boolean {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return false;
    }

    this.refreshProjectLibrary();
    const targetProjectId = projectId === undefined
      ? (this.projectSummaries.length > 0 ? this.projectSummaries[0].projectId : '')
      : projectId;
    if (targetProjectId === '') {
      this.sessionRecoveredMessage = '本机还没有项目';
      return false;
    }

    const sessionFromFile = ProjectRepositoryService.loadProject(hostContext, targetProjectId);
    if (sessionFromFile === undefined) {
      this.sessionRecoveredMessage = '项目无法读取';
      this.openContextualFailure(
        '项目恢复失败',
        `项目标识：${targetProjectId}\n问题：${this.sessionRecoveredMessage}`,
        'crash'
      );
      this.refreshProjectLibrary();
      return false;
    }

    const migratedSession = EditorSessionService.normalizeCanvasLayout(sessionFromFile);
    let normalizedSession = migratedSession.activeTool === '移动'
      ? EditorSessionService.updateTool(migratedSession, '浏览')
      : migratedSession;
    normalizedSession = EditorSessionService.updateActivePanel(
      normalizedSession,
      this.normalizeActivePanel(normalizedSession.activePanel)
    );

    this.updateEditorSession(normalizedSession, false);
    this.syncSelectedLayerDraft(normalizedSession);
    const restoredHistory: ProjectHistoryState | undefined = ProjectHistoryRepositoryService.load(
      hostContext,
      targetProjectId
    );
    if (restoredHistory === undefined) {
      this.resetHistory(normalizedSession);
    } else {
      const normalizedSnapshots: EditorSession[] = [];
      for (let index = 0; index < restoredHistory.snapshots.length; index++) {
        normalizedSnapshots.push(EditorSessionService.normalizeCanvasLayout(restoredHistory.snapshots[index]));
      }
      this.editorHistory = normalizedSnapshots;
      this.editorHistoryCursor = Math.max(0, Math.min(restoredHistory.cursor, normalizedSnapshots.length - 1));
      this.editorHistory[this.editorHistoryCursor] = EditorSessionService.cloneSession(normalizedSession);
      this.updateHistoryState();
    }
    this.sessionRecoveredMessage = `已恢复本地会话：${normalizedSession.document.projectName}`;
    this.hasLocalProject = true;
    this.hasImportedAsset = normalizedSession.document.hasImportedAsset;
    this.importedAsset = normalizedSession.document.importedAsset;
    this.importMessage = normalizedSession.document.hasImportedAsset
      ? `最近素材：${normalizedSession.document.importedAsset.fileName}`
      : '空白项目尚未导入素材';
    this.editorDockGroup = normalizedSession.activePanel === '图层' ? 'organize' : 'color';
    this.refreshProjectLibrary();
    this.requestSelectedAdjustmentPreview(0);
    return true;
  }

  private duplicateProject(projectId: string): void {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      this.importMessage = '暂时无法复制项目，请重新打开应用后重试';
      return;
    }
    try {
      const duplicated = ProjectRepositoryService.duplicateProject(hostContext, projectId);
      this.refreshProjectLibrary();
      this.importMessage = duplicated === undefined ? '项目复制失败' : `已创建“${duplicated.name}”`;
    } catch (error) {
      this.importMessage = `项目复制失败：${ProjectRepositoryService.formatError(error as Error)}`;
    }
  }

  private requestDeleteProject(projectId: string): void {
    this.pendingDeleteProjectId = projectId;
  }

  private confirmDeleteProject(): void {
    if (this.pendingDeleteProjectId === '' || this.projectDeleteBusy) {
      return;
    }
    void this.performDeleteProjectCascade(this.pendingDeleteProjectId);
  }

  private async performDeleteProjectCascade(projectId: string): Promise<void> {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      this.pendingDeleteProjectId = '';
      this.importMessage = '暂时无法删除项目，请重新打开应用后重试';
      return;
    }
    this.projectDeleteBusy = true;
    this.importMessage = '正在删除项目及其关联任务';
    try {
      const result = await ProjectWorkflowLifecycleService.deleteProjectCascade(hostContext, projectId);
      this.pendingDeleteProjectId = '';
      this.refreshProjectLibrary();
      this.refreshWorkflowJobs();
      this.importMessage = `项目已删除 · ${result.deletedJobCount} 个任务 · ` +
        `${result.deletedAssetSetCount} 组素材 · ${result.deletedOutputCount} 个输出`;
      if (!this.hasLocalProject) {
        const blank = EditorSessionService.updateTool(EditorSessionService.createBlankSession(), '浏览');
        this.updateEditorSession(blank, false);
        this.resetHistory(blank);
      }
    } catch (error) {
      this.pendingDeleteProjectId = '';
      this.importMessage = `项目删除失败：${ProjectRepositoryService.formatError(error as Error)}`;
    } finally {
      this.projectDeleteBusy = false;
    }
  }

  private projectMenu(projectId: string): MenuElement[] {
    return [
      { value: '制作副本', action: () => this.duplicateProject(projectId) },
      { value: '删除项目', action: () => this.requestDeleteProject(projectId) }
    ];
  }

  private formatProjectDate(isoTime: string): string {
    const timestamp = Date.parse(isoTime);
    return Number.isFinite(timestamp) ? new Date(timestamp).toLocaleDateString() : '';
  }

  private refreshWorkflowJobs(): void {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    try {
      this.workflowJobs = WorkflowJobService.listJobs(hostContext);
      if (!this.workflowInFlight && !this.projectDeleteBusy && !this.workflowRecoveryInFlight) {
        void this.reconcileCurrentWorkflowOutputs(hostContext);
      }
    } catch (error) {
      this.workflowStatusMessage = `任务列表无法读取：${WorkflowJobService.formatError(error as Error)}`;
    }
  }

  /**
   * 轮询只做轻量、节流的当前项目对账。崩溃遗留的 pending 回执会恢复，
   * failed 回执只在用户明确点击“重试结果交付”时再次尝试。
   */
  private async reconcileCurrentWorkflowOutputs(hostContext: common.Context,
    retryFailed: boolean = false, force: boolean = false): Promise<void> {
    if (this.workflowReconcileInFlight || this.workflowRecoveryInFlight || this.projectDeleteBusy ||
      this.editorSession.dirty) {
      return;
    }
    const now = Date.now();
    if (!force && now - this.workflowReconcileLastAtMs < 1500) {
      return;
    }
    const projectId = this.editorSession.document.projectId;
    if (ProjectRepositoryService.loadProjectSnapshot(hostContext, projectId) === undefined) {
      return;
    }
    this.workflowReconcileInFlight = true;
    this.workflowReconcileLastAtMs = now;
    try {
      const report = await WorkflowResultDeliveryService.reconcileSucceededImageOutputs(
        hostContext,
        retryFailed,
        projectId
      );
      if (report.attachedCount > 0) {
        this.publishWorkflowProjectSnapshot(hostContext, projectId);
        this.refreshProjectLibrary();
        this.workflowStatusMessage = report.attachedCount === 1
          ? '已恢复 1 个合成结果到当前项目'
          : `已恢复 ${report.attachedCount} 个合成结果到当前项目`;
      }
      if (retryFailed && report.issues.length > 0) {
        this.workflowStatusMessage = `结果交付仍失败：${report.issues[0].message}`;
      }
    } catch (error) {
      if (retryFailed) {
        this.workflowStatusMessage = `结果交付失败：${WorkflowJobService.formatError(error as Error)}`;
      }
    } finally {
      this.workflowReconcileInFlight = false;
    }
  }

  /** 当前项目没有未保存修改时，把后台交付后的磁盘快照作为一个新的撤销节点发布到界面。 */
  private publishWorkflowProjectSnapshot(hostContext: common.Context, projectId: string): void {
    if (this.editorSession.dirty || this.editorSession.document.projectId !== projectId) {
      return;
    }
    const savedSession = ProjectRepositoryService.loadProjectSnapshot(hostContext, projectId);
    if (savedSession === undefined ||
      this.documentPreviewSignature(savedSession) === this.documentPreviewSignature(this.editorSession)) {
      return;
    }
    this.updateEditorSession(savedSession, false);
    const latestHistory = this.editorHistory.length === 0
      ? '' : this.documentPreviewSignature(this.editorHistory[this.editorHistory.length - 1]);
    if (latestHistory !== this.documentPreviewSignature(savedSession)) {
      this.pushHistory(savedSession);
    }
    this.syncSelectedLayerDraft(savedSession);
    this.importedAsset = savedSession.document.importedAsset;
    this.hasImportedAsset = savedSession.document.hasImportedAsset;
    this.hasLocalProject = true;
    try {
      ProjectHistoryRepositoryService.save(
        hostContext,
        projectId,
        this.editorHistory,
        this.editorHistoryCursor
      );
    } catch (_error) {
      this.sessionRecoveredMessage = '合成结果已恢复，但撤销历史暂时无法写入';
    }
  }

  private selectWorkflow(kind: string): void {
    if (kind === 'deep-space-info') {
      this.showDeepSpaceInfo = true;
      return;
    }
    if (!this.presentGateDecision(FeatureGateService.fullWorkflow(this.remoteAccessState))) {
      return;
    }
    if (kind === 'single-raw') {
      if (this.externalWorkflowReceiptId !== '') {
        this.importMessage = '当前收到的是多张照片，请选择 HDR、景深、堆栈、全景、银河或延时';
        return;
      }
      void this.importRawFromFilePicker();
      return;
    }
    const workflowKind = kind as LandscapeWorkflowKind;
    this.loadWorkflowParameterState(workflowKind, WorkflowCatalogService.createDefaultParameters(workflowKind));
    this.workflowRecipeExpanded = true;
    this.workflowRecomputeSourceTaskId = '';
    this.workflowRecomputeSourceLayerId = '';
    this.workflowRevisionAssetSetId = '';
    this.selectedWorkflowKind = kind;
    this.workflowStatusMessage = '';
    if (this.externalWorkflowReceiptId !== '' && this.externalWorkflowInboxUris.length > 1) {
      void this.prepareExternalWorkflowReview(workflowKind);
    }
  }

  private async prepareExternalWorkflowReview(kind: LandscapeWorkflowKind): Promise<void> {
    if (this.externalWorkflowReceiptId === '' || this.externalWorkflowInboxUris.length < 2 || this.workflowInFlight) {
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      this.workflowStatusMessage = '暂时无法读取已接收的照片，请重新打开应用';
      return;
    }
    const receiptId = this.externalWorkflowReceiptId;
    const inboxUris = this.externalWorkflowInboxUris.slice();
    this.workflowInFlight = true;
    this.workflowStatusMessage = `正在检查 ${inboxUris.length} 张已接收照片`;
    try {
      const assetSet = await AssetSetRepositoryService.createFromUris(hostContext, kind, inboxUris);
      if (assetSet.state !== 'valid') {
        const message = assetSet.diagnostics.length === 0
          ? '已接收素材不符合该工作流要求'
          : assetSet.diagnostics[0].message;
        AssetSetRepositoryService.discardPendingReview(hostContext, assetSet.assetSetId);
        this.workflowStatusMessage = `${message}；可保留这批照片并改选其他工作流`;
        return;
      }
      const availableAssets = assetSet.assets.filter((item: WorkflowAsset): boolean => item.state === 'available');
      if (availableAssets.length === 0) {
        AssetSetRepositoryService.discardPendingReview(hostContext, assetSet.assetSetId);
        this.workflowStatusMessage = '已接收照片都无法解码，请检查原文件';
        return;
      }
      this.workflowPendingAssetSetId = assetSet.assetSetId;
      this.workflowReviewAssets = JSON.parse(JSON.stringify(assetSet.assets)) as WorkflowAsset[];
      this.workflowReviewRecommendedGroupId = assetSet.recommendedGroupId ?? '';
      this.workflowReviewGroupingSummary = assetSet.groupingRecommendationSummary ?? '';
      this.workflowRecipeExpanded = false;
      this.workflowReviewReferenceAssetId = assetSet.recommendedReferenceAssetId === ''
        ? availableAssets[0].assetId : assetSet.recommendedReferenceAssetId;
      const reference = availableAssets.filter((item: WorkflowAsset): boolean =>
        item.assetId === this.workflowReviewReferenceAssetId);
      this.workflowStatusMessage = reference.length === 0
        ? `已检查 ${availableAssets.length} 张分享素材，请确认参与项`
        : `已检查 ${availableAssets.length} 张分享素材，建议以 ${reference[0].displayName} 为参考`;
      if (this.workflowReviewGroupingSummary !== '') {
        this.workflowStatusMessage += `；${this.workflowReviewGroupingSummary}`;
      }
      // AssetSet 已拥有独立的真实沙箱副本，此时才能删除收件箱授权副本。
      ExternalImportService.acknowledgeReceipt(hostContext, receiptId);
      this.externalWorkflowReceiptId = '';
      this.externalWorkflowInboxUris = [];
    } catch (error) {
      this.workflowStatusMessage = `已接收素材准备失败：${WorkflowJobService.formatError(error as Error)}`;
    } finally {
      this.workflowInFlight = false;
    }
  }

  private loadWorkflowParameterState(kind: LandscapeWorkflowKind, parameters: WorkflowParameters): void {
    const defaults = WorkflowCatalogService.createDefaultParameters(kind);
    this.workflowOutputColorProfile = normalizeOutputColorProfile(parameters.outputColorProfile) ?? 'sRGB';
    this.workflowHdrMergeMode = parameters.hdrMergeMode ?? defaults.hdrMergeMode ?? 'natural-fusion';
    this.workflowHdrDeghostStrength = parameters.hdrDeghostStrength ?? defaults.hdrDeghostStrength ?? 50;
    this.workflowHdrToneCompression = parameters.hdrToneCompression ?? defaults.hdrToneCompression ?? 50;
    this.workflowFocusSmoothing = parameters.focusDepthSmoothing ?? defaults.focusDepthSmoothing ?? 35;
    this.workflowStarRadius = parameters.starReductionRadius ?? defaults.starReductionRadius ?? 2;
    this.workflowStarStrength = parameters.starReductionStrength ?? defaults.starReductionStrength ?? 45;
    this.workflowMilkyWayTransientSensitivity = parameters.milkyWayTransientSensitivity ??
      defaults.milkyWayTransientSensitivity ?? 65;
    this.workflowMilkyWayTransientDecisions = JSON.parse(JSON.stringify(
      parameters.milkyWayTransientDecisions ?? defaults.milkyWayTransientDecisions ?? []
    )) as MilkyWayTransientDecision[];
    this.workflowTimelapseFps = parameters.timelapseFramesPerSecond ?? defaults.timelapseFramesPerSecond ?? 25;
    this.workflowTimelapseOutputFormat = (parameters.timelapseOutputFormat ?? defaults.timelapseOutputFormat) ===
      'image-sequence' ? 'image-sequence' : 'mp4';
    if (kind === 'timelapse' && this.workflowTimelapseOutputFormat === 'mp4') {
      this.workflowOutputColorProfile = 'sRGB';
    }
    this.workflowTimelapseDeflickerStrength = parameters.timelapseDeflickerStrength ??
      defaults.timelapseDeflickerStrength ?? 80;
    this.workflowTimelapseEndExposureEv = parameters.timelapseEndExposureEv ?? defaults.timelapseEndExposureEv ?? 0;
    this.workflowTimelapseKeyframes = normalizeTimelapseKeyframes(
      parameters.timelapseKeyframes,
      this.workflowTimelapseEndExposureEv
    );
    this.workflowTimelapseSelectedKeyframeIndex = 0;
    this.workflowTimelapseStabilizationStrength = parameters.timelapseStabilizationStrength ??
      defaults.timelapseStabilizationStrength ?? 100;
    this.workflowTimelapseLuminanceRoiPercent = parameters.timelapseLuminanceRoiPercent ??
      defaults.timelapseLuminanceRoiPercent ?? 60;
    this.workflowTimelapseBadFramePolicy = parameters.timelapseBadFramePolicy === 'keep' ? 'keep' : 'exclude';
    this.workflowTimelapseBadFrameDecisions = JSON.parse(JSON.stringify(
      parameters.timelapseBadFrameDecisions ?? defaults.timelapseBadFrameDecisions ?? []
    )) as TimelapseBadFrameDecision[];
    this.workflowStackIntent = parameters.stackIntent ?? defaults.stackIntent ?? 'denoise';
    this.workflowStackMethod = parameters.stackBlendMethod ?? defaults.stackBlendMethod ?? 'average';
    this.workflowStackOutlierRejection = parameters.stackOutlierRejection ?? defaults.stackOutlierRejection ?? 60;
    this.workflowStackMotionSmoothing = parameters.stackMotionSmoothing ?? defaults.stackMotionSmoothing ?? 100;
    this.workflowStackFrameExposureSeconds = parameters.stackFrameExposureSeconds ??
      defaults.stackFrameExposureSeconds ?? 1;
    this.workflowStackObjectSensitivity = parameters.stackObjectSensitivity ?? defaults.stackObjectSensitivity ?? 70;
    this.workflowStackMotionObjectDecisions = JSON.parse(JSON.stringify(
      parameters.stackMotionObjectDecisions ?? defaults.stackMotionObjectDecisions ?? []
    )) as StackMotionObjectDecision[];
    this.workflowStackTrailGapRepairRadius = parameters.stackTrailGapRepairRadius ??
      defaults.stackTrailGapRepairRadius ?? 1;
    this.workflowPanoramaProjection = parameters.panoramaProjection ?? defaults.panoramaProjection ?? 'auto';
    this.workflowPanoramaCropToContent = parameters.panoramaCropToContent ??
      defaults.panoramaCropToContent ?? true;
    this.workflowPanoramaHorizonDegrees = parameters.panoramaHorizonDegrees ??
      defaults.panoramaHorizonDegrees ?? 0;
    this.workflowPanoramaControlPoints = JSON.parse(JSON.stringify(
      parameters.panoramaControlPoints ?? defaults.panoramaControlPoints ?? []
    )) as PanoramaControlPoint[];
    this.workflowPanoramaPairCursor = 0;
    this.workflowPanoramaSelectedControlIndex = this.workflowPanoramaControlPoints.length - 1;
    this.workflowPanoramaPrecisionExpanded = false;
  }

  private editWorkflowRecipe(job: WorkflowJob): void {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined || this.workflowInFlight) {
      this.workflowStatusMessage = this.workflowInFlight ? '已有风光任务正在处理，请稍后再调整配方' : '任务暂时无法读取';
      return;
    }
    const task = WorkflowJobService.loadTask(hostContext, job.taskId);
    if (task === undefined) {
      this.workflowStatusMessage = '原始任务配方已经丢失，无法调整';
      return;
    }
    this.clearWorkflowReview();
    this.loadWorkflowParameterState(task.workflowKind, task.parameters);
    this.workflowRecomputeSourceTaskId = task.taskId;
    this.workflowRecomputeSourceLayerId = '';
    this.workflowRevisionAssetSetId = '';
    this.workflowRecipeExpanded = true;
    this.selectedWorkflowKind = task.workflowKind;
    this.workflowStatusMessage = '修改配方后会创建新任务；原结果和原任务会完整保留';
  }

  private selectedLayerHasWorkflowRecipe(): boolean {
    const layer = this.getEditorLayer(this.editorSession.selectedLayerId);
    return layer !== undefined && (layer.workflowResult !== undefined ||
      (layer.sourceWorkflowJobId !== undefined && layer.sourceArtifactId !== undefined));
  }

  private selectedWorkflowManualTakeoverPlan(): WorkflowManualTakeoverPlan | undefined {
    const layer = this.getEditorLayer(this.editorSession.selectedLayerId);
    if (layer === undefined || layer.workflowResult === undefined) {
      return undefined;
    }
    return WorkflowManualTakeoverService.resolveFromMetadata(this.editorSession, layer.workflowResult);
  }

  private selectedWorkflowManualTakeoverTitle(): string {
    const plan = this.selectedWorkflowManualTakeoverPlan();
    return plan === undefined ? '手动接管' : plan.definition.title;
  }

  private selectedWorkflowManualTakeoverGuidance(): string {
    const plan = this.selectedWorkflowManualTakeoverPlan();
    return plan === undefined
      ? '显示诊断图，并把结果接入遮罩和像素修补。'
      : plan.definition.guidance;
  }

  private selectedWorkflowMaskActionLabel(): string {
    const plan = this.selectedWorkflowManualTakeoverPlan();
    return plan?.definition.workflowKind === 'milky-way-star-reduction' ? '编辑天空边界' : '编辑结果遮罩';
  }

  private selectedWorkflowDiagnosticsVisible(): boolean {
    const plan = this.selectedWorkflowManualTakeoverPlan();
    return plan !== undefined && WorkflowManualTakeoverService.diagnosticsVisible(this.editorSession, plan);
  }

  private async prepareSelectedWorkflowManualTakeover(): Promise<WorkflowManualTakeoverResult | undefined> {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined || this.workflowInFlight || this.layerMaskBusy || this.localRepairBusy) {
      this.editorStatusMessage = this.workflowInFlight
        ? '工作流仍在处理，完成后才能手动接管'
        : '当前像素操作尚未完成，请稍后再试';
      return undefined;
    }
    try {
      const prepared = await WorkflowManualTakeoverService.prepare(
        hostContext,
        this.editorSession,
        this.editorSession.selectedLayerId
      );
      this.updateEditorSession(prepared.session);
      this.syncSelectedLayerDraft(prepared.session);
      this.selectEditorPanel('检查器');
      this.editorStatusMessage = prepared.message;
      return prepared;
    } catch (error) {
      this.editorStatusMessage = WorkflowJobService.formatError(error as Error);
      return undefined;
    }
  }

  private toggleSelectedWorkflowDiagnostics(): void {
    const plan = this.selectedWorkflowManualTakeoverPlan();
    if (plan === undefined) {
      void this.prepareSelectedWorkflowManualTakeover();
      return;
    }
    if (plan.diagnosticLayerIds.length === 0) {
      this.editorStatusMessage = '当前结果没有可精确显示的诊断覆盖层，可直接编辑结果遮罩或像素修补';
      return;
    }
    const nextVisible = !WorkflowManualTakeoverService.diagnosticsVisible(this.editorSession, plan);
    const nextSession = WorkflowManualTakeoverService.setDiagnosticsVisible(
      this.editorSession,
      plan,
      nextVisible
    );
    this.updateEditorSession(nextSession);
    this.editorStatusMessage = nextVisible
      ? `${plan.definition.diagnosticLabel}已显示`
      : `${plan.definition.diagnosticLabel}已隐藏`;
  }

  private async editSelectedWorkflowTakeoverMask(): Promise<void> {
    const prepared = await this.prepareSelectedWorkflowManualTakeover();
    if (prepared === undefined) {
      return;
    }
    if (!prepared.maskReady) {
      this.editorStatusMessage = '诊断图已打开，但当前结果尺寸无法建立可编辑结果遮罩';
      return;
    }
    await this.openLayerMaskEditor();
  }

  private async openSelectedWorkflowPixelRepair(mode: string): Promise<void> {
    const prepared = await this.prepareSelectedWorkflowManualTakeover();
    if (prepared === undefined) {
      return;
    }
    await this.openLocalRepairEditor(mode === 'clone' ? 'clone' : 'heal');
  }

  private selectedWorkflowSupportsSourceFrameBrush(): boolean {
    const plan = this.selectedWorkflowManualTakeoverPlan();
    return plan !== undefined && (plan.definition.workflowKind === 'hdr' ||
      plan.definition.workflowKind === 'focus-stack');
  }

  private async openSelectedWorkflowSourceFrameBrush(): Promise<void> {
    if (this.sourceFrameBrushBusy) {
      return;
    }
    const takeover = await this.prepareSelectedWorkflowManualTakeover();
    if (takeover === undefined || (takeover.plan.definition.workflowKind !== 'hdr' &&
      takeover.plan.definition.workflowKind !== 'focus-stack')) {
      this.editorStatusMessage = '来源帧逐像素刷只适用于 HDR 与景深合成主结果';
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      this.editorStatusMessage = '暂时无法读取来源帧，请重新打开项目';
      return;
    }
    this.sourceFrameBrushBusy = true;
    this.sourceFrameBrushMessage = '正在核验来源素材与完成时配准数据';
    try {
      const preparation = await SourceFrameBrushDocumentService.prepare(
        hostContext, this.editorSession, takeover.plan.editLayerId
      );
      this.sourceFrameBrushManifest = preparation.manifest;
      this.sourceFrameBrushLayerId = preparation.layerId;
      this.sourceFrameBrushOriginalUri = preparation.resultUri;
      this.sourceFrameBrushStagedUri = preparation.resultUri;
      this.sourceFrameBrushImageWidth = preparation.width;
      this.sourceFrameBrushImageHeight = preparation.height;
      this.sourceFrameBrushSources = preparation.sources;
      this.sourceFrameBrushSelectedAssetId = preparation.selectedSourceAssetId;
      this.sourceFrameBrushStagedUris = [];
      this.sourceFrameBrushPoints = [];
      this.sourceFrameBrushStrokeCount = 0;
      this.sourceFrameBrushCursorVisible = false;
      this.sourceFrameBrushProgress = 0;
      this.sourceFrameBrushPhase = '';
      this.sourceFrameBrushMessage = '选择来源帧后直接在结果原始像素上涂抹；每一笔可在提交前撤销';
      this.showSourceFrameBrushDialog = true;
    } catch (error) {
      const brushError = error as SourceFrameBrushError;
      this.editorStatusMessage = brushError.message === '' ? '来源帧逐像素刷无法打开' : brushError.message;
    } finally {
      this.sourceFrameBrushBusy = false;
    }
  }

  private sourceFrameBrushSelectedSource(): SourceFrameBrushSource | undefined {
    for (let index = 0; index < this.sourceFrameBrushSources.length; index += 1) {
      if (this.sourceFrameBrushSources[index].assetId === this.sourceFrameBrushSelectedAssetId) {
        return this.sourceFrameBrushSources[index];
      }
    }
    return undefined;
  }

  private sourceFrameBrushPreviewWidth(): number {
    return Math.min(760, Math.max(440, this.viewportWidth - 390));
  }

  private sourceFrameBrushPreviewHeight(): number {
    return Math.min(650, Math.max(340, this.viewportHeight - 150));
  }

  private sourceFrameBrushScale(): number {
    return Math.min(
      this.sourceFrameBrushPreviewWidth() / Math.max(1, this.sourceFrameBrushImageWidth),
      this.sourceFrameBrushPreviewHeight() / Math.max(1, this.sourceFrameBrushImageHeight)
    );
  }

  private sourceFrameBrushImageDisplayWidth(): number {
    return this.sourceFrameBrushImageWidth * this.sourceFrameBrushScale();
  }

  private sourceFrameBrushImageDisplayHeight(): number {
    return this.sourceFrameBrushImageHeight * this.sourceFrameBrushScale();
  }

  private sourceFrameBrushOffsetX(): number {
    return (this.sourceFrameBrushPreviewWidth() - this.sourceFrameBrushImageDisplayWidth()) / 2;
  }

  private sourceFrameBrushOffsetY(): number {
    return (this.sourceFrameBrushPreviewHeight() - this.sourceFrameBrushImageDisplayHeight()) / 2;
  }

  private sourceFrameBrushPoint(touchX: number, touchY: number): PixelBrushPoint | undefined {
    const localX = touchX - this.sourceFrameBrushOffsetX();
    const localY = touchY - this.sourceFrameBrushOffsetY();
    if (localX < 0 || localY < 0 || localX > this.sourceFrameBrushImageDisplayWidth() ||
      localY > this.sourceFrameBrushImageDisplayHeight()) {
      return undefined;
    }
    return {
      x: Math.max(0, Math.min(this.sourceFrameBrushImageWidth - 1,
        localX / Math.max(1, this.sourceFrameBrushImageDisplayWidth()) * this.sourceFrameBrushImageWidth)),
      y: Math.max(0, Math.min(this.sourceFrameBrushImageHeight - 1,
        localY / Math.max(1, this.sourceFrameBrushImageDisplayHeight()) * this.sourceFrameBrushImageHeight)),
      pressure: 1
    };
  }

  private handleSourceFrameBrushTouch(event: TouchEvent): void {
    if (this.sourceFrameBrushBusy) {
      return;
    }
    if (event.type === TouchType.Cancel) {
      this.sourceFrameBrushPoints = [];
      this.sourceFrameBrushCursorVisible = false;
      return;
    }
    const touches = event.touches.length > 0 ? event.touches : event.changedTouches;
    if (touches.length === 0) {
      return;
    }
    const touch = touches[0];
    const point = this.sourceFrameBrushPoint(touch.x, touch.y);
    if (point === undefined) {
      if (event.type === TouchType.Up && this.sourceFrameBrushPoints.length > 0) {
        const outsideStroke = this.sourceFrameBrushPoints.slice();
        this.sourceFrameBrushPoints = [];
        this.sourceFrameBrushCursorVisible = false;
        void this.stageSourceFrameBrushStroke(outsideStroke);
      }
      return;
    }
    this.sourceFrameBrushCursorVisible = true;
    this.sourceFrameBrushCursorX = touch.x;
    this.sourceFrameBrushCursorY = touch.y;
    if (event.type === TouchType.Down) {
      this.sourceFrameBrushPoints = [];
    }
    point.pressure = touch.pressure === undefined || touch.pressure <= 0 ? 1 : Math.min(1, touch.pressure);
    const previous = this.sourceFrameBrushPoints.length === 0
      ? undefined : this.sourceFrameBrushPoints[this.sourceFrameBrushPoints.length - 1];
    if (previous === undefined || Math.abs(previous.x - point.x) + Math.abs(previous.y - point.y) >= 1) {
      this.sourceFrameBrushPoints.push(point);
    }
    if (event.type === TouchType.Up) {
      const stroke = this.sourceFrameBrushPoints.slice();
      this.sourceFrameBrushPoints = [];
      this.sourceFrameBrushCursorVisible = false;
      void this.stageSourceFrameBrushStroke(stroke);
    }
  }

  private sourceFrameBrushPhaseLabel(phase: string): string {
    if (phase === 'opening' || phase === 'decoding') return '读取结果与来源帧';
    if (phase === 'selection') return '计算活动选区';
    if (phase === 'painting') return '混入来源像素';
    if (phase === 'encoding') return '生成暂存结果';
    if (phase === 'verifying') return '全量校验 PNG';
    if (phase === 'committing') return '原子写入暂存';
    return phase === 'complete' ? '完成' : '处理中';
  }

  private async stageSourceFrameBrushStroke(points: PixelBrushPoint[]): Promise<void> {
    const hostContext = this.getUIContext().getHostContext();
    const manifest = this.sourceFrameBrushManifest;
    const source = this.sourceFrameBrushSelectedSource();
    if (hostContext === undefined || manifest === undefined || source === undefined || points.length === 0 ||
      this.sourceFrameBrushBusy || this.sourceFrameBrushStagedUri === '') {
      return;
    }
    const transform = SourceFrameBrushDocumentService.findTransform(manifest, source.assetId);
    if (transform === undefined) {
      this.sourceFrameBrushMessage = '所选来源帧没有完成时像素配准数据，已阻止处理';
      return;
    }
    let selection: SelectionDescriptor | undefined = undefined;
    if (this.sourceFrameBrushUseSelection && this.editorSession.document.selection !== undefined) {
      if (this.editorSession.document.selection.targetLayerId !== this.sourceFrameBrushLayerId) {
        this.sourceFrameBrushMessage = '活动选区属于另一图层，请关闭选区限制或切回结果图层';
        return;
      }
      selection = this.editorSession.document.selection;
    }
    const targetUri = this.sourceFrameBrushStagedUri;
    const token = SourceFrameBrushDocumentService.createCancelToken();
    this.sourceFrameBrushCancelToken = token;
    this.sourceFrameBrushBusy = true;
    this.sourceFrameBrushProgress = 0;
    this.sourceFrameBrushPhase = '准备处理';
    this.sourceFrameBrushMessage = `正在从“${source.displayName}”混入对齐后的源帧像素`;
    try {
      const result = await SourceFrameBrushDocumentService.paint(hostContext, {
        targetUri,
        sourceUri: source.localUri,
        sourceAssetId: source.assetId,
        stroke: {
          points,
          radius: this.sourceFrameBrushRadius,
          hardness: this.sourceFrameBrushHardness / 100,
          flow: this.sourceFrameBrushFlow / 100
        },
        manifest,
        transform,
        selection,
        outputBaseName: `${this.getEditorLayerName(this.sourceFrameBrushLayerId)}-${source.displayName}`
      }, token, (progress: SourceFrameBrushProgress): void => {
        this.sourceFrameBrushProgress = Math.round(progress.fraction * 100);
        this.sourceFrameBrushPhase = this.sourceFrameBrushPhaseLabel(progress.phase);
      });
      if (this.sourceFrameBrushStagedUri !== targetUri || this.sourceFrameBrushLayerId === '') {
        SourceFrameBrushDocumentService.discard(hostContext, [result.assetUri]);
        this.sourceFrameBrushMessage = '暂存状态已变化，本次笔触未叠加';
        return;
      }
      this.sourceFrameBrushStagedUris.push(result.assetUri);
      this.sourceFrameBrushStagedUri = result.assetUri;
      this.sourceFrameBrushStrokeCount = this.sourceFrameBrushStagedUris.length;
      this.sourceFrameBrushProgress = 100;
      this.sourceFrameBrushPhase = '完成';
      this.sourceFrameBrushMessage = `已从“${source.displayName}”混入 ${result.affectedPixelCount} 个像素；提交前仍可撤销`;
    } catch (error) {
      const brushError = error as SourceFrameBrushError;
      this.sourceFrameBrushMessage = brushError.code === 'CANCELLED'
        ? '已取消当前笔触，之前暂存的笔触仍保留'
        : (brushError.message === '' ? '来源帧像素处理失败' : brushError.message);
    } finally {
      if (this.sourceFrameBrushCancelToken === token) {
        this.sourceFrameBrushCancelToken = undefined;
      }
      this.sourceFrameBrushBusy = false;
    }
  }

  private undoSourceFrameBrushStroke(): void {
    if (this.sourceFrameBrushBusy || this.sourceFrameBrushStagedUris.length === 0) {
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    const removed = this.sourceFrameBrushStagedUris.pop();
    if (hostContext !== undefined && removed !== undefined) {
      SourceFrameBrushDocumentService.discard(hostContext, [removed]);
    }
    this.sourceFrameBrushStagedUri = this.sourceFrameBrushStagedUris.length === 0
      ? this.sourceFrameBrushOriginalUri
      : this.sourceFrameBrushStagedUris[this.sourceFrameBrushStagedUris.length - 1];
    this.sourceFrameBrushStrokeCount = this.sourceFrameBrushStagedUris.length;
    this.sourceFrameBrushMessage = this.sourceFrameBrushStrokeCount === 0
      ? '已回到打开来源刷时的结果' : `已撤销一笔，剩余 ${this.sourceFrameBrushStrokeCount} 笔`;
  }

  private cancelSourceFrameBrushTask(): void {
    if (this.sourceFrameBrushCancelToken !== undefined) {
      SourceFrameBrushDocumentService.cancel(this.sourceFrameBrushCancelToken);
      this.sourceFrameBrushMessage = '正在取消当前笔触';
    }
  }

  private closeSourceFrameBrushEditor(): void {
    if (this.sourceFrameBrushBusy) {
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext !== undefined) {
      SourceFrameBrushDocumentService.discard(hostContext, this.sourceFrameBrushStagedUris);
    }
    this.resetSourceFrameBrushEditor();
  }

  private resetSourceFrameBrushEditor(): void {
    this.showSourceFrameBrushDialog = false;
    this.sourceFrameBrushSources = [];
    this.sourceFrameBrushSelectedAssetId = '';
    this.sourceFrameBrushStagedUri = '';
    this.sourceFrameBrushManifest = undefined;
    this.sourceFrameBrushLayerId = '';
    this.sourceFrameBrushOriginalUri = '';
    this.sourceFrameBrushStagedUris = [];
    this.sourceFrameBrushPoints = [];
    this.sourceFrameBrushStrokeCount = 0;
    this.sourceFrameBrushCursorVisible = false;
    this.sourceFrameBrushProgress = 0;
    this.sourceFrameBrushPhase = '';
    this.sourceFrameBrushMessage = '';
    this.sourceFrameBrushCancelToken = undefined;
  }

  private commitSourceFrameBrushEditor(): void {
    if (this.sourceFrameBrushBusy || this.sourceFrameBrushStagedUris.length === 0) {
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      this.sourceFrameBrushMessage = '暂时无法写入项目，请重试';
      return;
    }
    const finalUri = this.sourceFrameBrushStagedUri;
    try {
      const committed = SourceFrameBrushDocumentService.commitToLayer(
        this.editorSession,
        this.sourceFrameBrushLayerId,
        this.sourceFrameBrushOriginalUri,
        finalUri
      );
      this.removeAdjustmentPreview(this.sourceFrameBrushLayerId);
      this.updateEditorSession(committed.session);
      this.requestSelectedAdjustmentPreview(0);
      SourceFrameBrushDocumentService.discard(hostContext, this.sourceFrameBrushStagedUris, finalUri);
      const count = this.sourceFrameBrushStagedUris.length;
      this.sourceFrameBrushStagedUris = [];
      this.resetSourceFrameBrushEditor();
      this.editorStatusMessage = `已提交 ${count} 笔来源帧像素，可使用项目撤销恢复`;
    } catch (error) {
      const brushError = error as SourceFrameBrushError;
      this.sourceFrameBrushMessage = brushError.message === '' ? '来源帧像素无法提交到项目' : brushError.message;
    }
  }

  private reopenSelectedWorkflowRecipe(): void {
    const hostContext = this.getUIContext().getHostContext();
    const layer = this.getEditorLayer(this.editorSession.selectedLayerId);
    if (hostContext === undefined || layer === undefined || this.workflowInFlight) {
      this.editorStatusMessage = this.workflowInFlight ? '已有风光任务正在处理，请稍后再调整配方' : '当前图层无法读取配方';
      return;
    }
    try {
      const reopened = WorkflowEditableResultService.reopenLayerRecipe(hostContext, layer);
      if (!reopened.canCreateRevision) {
        this.editorStatusMessage = reopened.message;
        return;
      }
      this.clearWorkflowReview();
      this.loadWorkflowParameterState(reopened.metadata.workflowKind, reopened.metadata.parameters);
      const assetSet = AssetSetRepositoryService.load(hostContext, reopened.metadata.assetSetId);
      if (assetSet === undefined) {
        this.editorStatusMessage = '原素材集已不存在，当前配方只能查看';
        return;
      }
      const reviewAssets = JSON.parse(JSON.stringify(assetSet.assets)) as WorkflowAsset[];
      for (let index = 0; index < reviewAssets.length; index += 1) {
        reviewAssets[index].included = reopened.metadata.selectedAssetIds.indexOf(reviewAssets[index].assetId) >= 0 &&
          reviewAssets[index].state === 'available';
      }
      this.workflowReviewAssets = reviewAssets;
      this.workflowReviewReferenceAssetId = reopened.metadata.referenceAssetId;
      this.workflowReviewRecommendedGroupId = assetSet.recommendedGroupId ?? '';
      this.workflowReviewGroupingSummary = assetSet.groupingRecommendationSummary ?? '';
      this.workflowRevisionAssetSetId = reopened.metadata.assetSetId;
      this.workflowRecomputeSourceTaskId = '';
      this.workflowRecomputeSourceLayerId = layer.id;
      this.workflowRecipeExpanded = false;
      this.selectedWorkflowKind = reopened.metadata.workflowKind;
      this.workflowStatusMessage = '已恢复完成时的素材、参考帧和参数；确认后会建立独立新版本';
    } catch (error) {
      this.editorStatusMessage = WorkflowJobService.formatError(error as Error);
    }
  }

  private async confirmWorkflowRecompute(): Promise<void> {
    if ((this.workflowRecomputeSourceTaskId === '' && this.workflowRecomputeSourceLayerId === '') ||
      this.selectedWorkflowKind === '' || this.workflowInFlight) {
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    this.workflowInFlight = true;
    this.workflowStatusMessage = '正在按修改后的配方建立新任务';
    try {
      let bundle: WorkflowTaskJobBundle;
      if (this.workflowRecomputeSourceLayerId !== '') {
        const sourceLayer = this.getEditorLayer(this.workflowRecomputeSourceLayerId);
        if (sourceLayer === undefined) {
          throw new Error('来源结果图层已不存在，请重新选择结果图层');
        }
        bundle = await WorkflowEditableResultService.createRevisionFromLayer(
          hostContext,
          sourceLayer,
          this.editorSession.document.projectId,
          this.buildWorkflowParameters(this.selectedWorkflowKind as LandscapeWorkflowKind),
          this.workflowReviewIncludedIds(),
          this.workflowReviewReferenceAssetId
        );
      } else {
        bundle = await WorkflowJobService.rerunTaskWithParameters(
          hostContext,
          this.workflowRecomputeSourceTaskId,
          this.buildWorkflowParameters(this.selectedWorkflowKind as LandscapeWorkflowKind)
        );
      }
      this.workflowRecomputeSourceTaskId = '';
      this.workflowRecomputeSourceLayerId = '';
      this.clearWorkflowReview();
      this.selectedWorkflowKind = '';
      this.refreshWorkflowJobs();
      await this.executePreparedWorkflow(bundle.job.jobId);
    } catch (error) {
      this.workflowStatusMessage = `重新计算失败：${WorkflowJobService.formatError(error as Error)}`;
    } finally {
      this.workflowInFlight = false;
      this.refreshWorkflowJobs();
    }
  }

  private getSelectedWorkflowCard(): WorkflowCardDefinition | undefined {
    const matched = WORKFLOW_CARDS.filter((item: WorkflowCardDefinition) => item.kind === this.selectedWorkflowKind);
    return matched.length === 0 ? undefined : matched[0];
  }

  private selectedWorkflowTitle(): string {
    const card = this.getSelectedWorkflowCard();
    return card === undefined ? '风光专项' : card.title;
  }

  private selectedWorkflowInput(): string {
    const card = this.getSelectedWorkflowCard();
    return card === undefined ? '' : card.input;
  }

  private selectedWorkflowResult(): string {
    const card = this.getSelectedWorkflowCard();
    if (card !== undefined && card.kind === 'timelapse') {
      return this.workflowTimelapseOutputFormat === 'mp4' ? 'H.264 MP4 延时视频' : '无损去闪 PNG 序列';
    }
    if (card !== undefined && card.kind === 'hdr') {
      return this.workflowHdrMergeMode === 'natural-fusion'
        ? '自然曝光融合 PNG'
        : '显示预览 PNG + 32F PFM 合成缓存';
    }
    return card === undefined ? '' : card.result;
  }

  private workflowStackIntentLabel(intent: StackIntent): string {
    if (intent === 'long-exposure') {
      return '模拟长曝光';
    }
    if (intent === 'remove-people') {
      return '移除运动对象';
    }
    if (intent === 'light-trails') {
      return '星轨 / 光轨';
    }
    return '多帧降噪';
  }

  private selectWorkflowStackIntent(intent: StackIntent): void {
    this.workflowStackIntent = intent;
    if (intent === 'remove-people') {
      this.workflowStackMethod = 'median';
    } else if (intent === 'light-trails') {
      this.workflowStackMethod = 'maximum';
    } else {
      // 降噪与长曝光都用线性平均，但任务语义单独持久化，方便按原配方重算和继续精修。
      this.workflowStackMethod = 'average';
    }
  }

  private workflowProjectionLabel(projection: PanoramaProjection): string {
    if (projection === 'perspective') {
      return '透视';
    }
    if (projection === 'cylindrical') {
      return '柱面';
    }
    if (projection === 'spherical') {
      return '球面';
    }
    return '自动';
  }

  private panoramaIncludedAssetName(assetId: string): string {
    for (let index = 0; index < this.workflowReviewAssets.length; index += 1) {
      if (this.workflowReviewAssets[index].assetId === assetId) {
        return this.workflowReviewAssets[index].displayName;
      }
    }
    return '原素材';
  }

  private panoramaCurrentPairIds(): string[] {
    const ids = this.workflowReviewIncludedIds();
    if (ids.length < 2) {
      return [];
    }
    const pairCount = ids.length - 1;
    const cursor = Math.max(0, Math.min(pairCount - 1, this.workflowPanoramaPairCursor));
    return [ids[cursor], ids[cursor + 1]];
  }

  private panoramaCurrentPairLabel(): string {
    const ids = this.panoramaCurrentPairIds();
    if (ids.length < 2) {
      return '先保留至少两张素材';
    }
    return `${this.panoramaIncludedAssetName(ids[0])} ↔ ${this.panoramaIncludedAssetName(ids[1])}`;
  }

  private movePanoramaPairCursor(direction: number): void {
    const pairCount = Math.max(0, this.workflowReviewIncludedIds().length - 1);
    if (pairCount <= 0) {
      this.workflowPanoramaPairCursor = 0;
      return;
    }
    this.workflowPanoramaPairCursor = Math.max(0, Math.min(
      pairCount - 1, this.workflowPanoramaPairCursor + direction
    ));
  }

  private addPanoramaControlPoint(): void {
    const ids = this.panoramaCurrentPairIds();
    if (ids.length < 2) {
      this.workflowStatusMessage = '至少保留两张素材后才能添加控制点';
      return;
    }
    let pairPointCount = 0;
    for (let index = 0; index < this.workflowPanoramaControlPoints.length; index += 1) {
      const point = this.workflowPanoramaControlPoints[index];
      if (point.referenceAssetId === ids[0] && point.currentAssetId === ids[1]) {
        pairPointCount += 1;
      }
    }
    const lowerPoint = pairPointCount % 2 === 1;
    const point: PanoramaControlPoint = {
      controlPointId: `panorama-control-${Date.now()}-${this.workflowPanoramaControlPoints.length}`,
      referenceAssetId: ids[0],
      currentAssetId: ids[1],
      referenceX: 0.72,
      referenceY: lowerPoint ? 0.68 : 0.32,
      currentX: 0.28,
      currentY: lowerPoint ? 0.68 : 0.32
    };
    const next = JSON.parse(JSON.stringify(this.workflowPanoramaControlPoints)) as PanoramaControlPoint[];
    next.push(point);
    this.workflowPanoramaControlPoints = next;
    this.workflowPanoramaSelectedControlIndex = next.length - 1;
    this.workflowStatusMessage = '已添加控制点；直接在两张预览中点击同一处细节';
  }

  private selectedPanoramaControlPoint(): PanoramaControlPoint | undefined {
    if (this.workflowPanoramaSelectedControlIndex < 0 ||
      this.workflowPanoramaSelectedControlIndex >= this.workflowPanoramaControlPoints.length) {
      return undefined;
    }
    return this.workflowPanoramaControlPoints[this.workflowPanoramaSelectedControlIndex];
  }

  private selectPanoramaControlPoint(direction: number): void {
    if (this.workflowPanoramaControlPoints.length === 0) {
      this.workflowPanoramaSelectedControlIndex = -1;
      return;
    }
    this.workflowPanoramaSelectedControlIndex = Math.max(0, Math.min(
      this.workflowPanoramaControlPoints.length - 1,
      this.workflowPanoramaSelectedControlIndex + direction
    ));
  }

  private updatePanoramaControlPoint(field: string, percent: number): void {
    const index = this.workflowPanoramaSelectedControlIndex;
    if (index < 0 || index >= this.workflowPanoramaControlPoints.length) {
      return;
    }
    const next = JSON.parse(JSON.stringify(this.workflowPanoramaControlPoints)) as PanoramaControlPoint[];
    const value = Math.max(0, Math.min(1, percent / 100));
    if (field === 'referenceX') {
      next[index].referenceX = value;
    } else if (field === 'referenceY') {
      next[index].referenceY = value;
    } else if (field === 'currentX') {
      next[index].currentX = value;
    } else {
      next[index].currentY = value;
    }
    this.workflowPanoramaControlPoints = next;
  }

  private panoramaAsset(assetId: string): WorkflowAsset | undefined {
    for (let index = 0; index < this.workflowReviewAssets.length; index += 1) {
      if (this.workflowReviewAssets[index].assetId === assetId) return this.workflowReviewAssets[index];
    }
    return undefined;
  }

  private panoramaControlAssetUri(reference: boolean): string {
    const point = this.selectedPanoramaControlPoint();
    if (point === undefined) return '';
    const assetId = reference ? point.referenceAssetId : point.currentAssetId;
    return this.panoramaAsset(assetId)?.localUri ?? '';
  }

  private updatePanoramaControlPointFromTouch(reference: boolean, event: TouchEvent): void {
    if (event.type !== TouchType.Up || this.selectedPanoramaControlPoint() === undefined) return;
    const touches = event.changedTouches.length > 0 ? event.changedTouches : event.touches;
    if (touches.length === 0) return;
    const x = Math.max(0, Math.min(1, touches[0].x / 220));
    const y = Math.max(0, Math.min(1, touches[0].y / 140));
    this.updatePanoramaControlPoint(reference ? 'referenceX' : 'currentX', x * 100);
    this.updatePanoramaControlPoint(reference ? 'referenceY' : 'currentY', y * 100);
    this.workflowStatusMessage = reference ? '已设置参考图控制点' : '已设置当前图控制点';
  }

  private panoramaControlMarkerX(reference: boolean): number {
    const point = this.selectedPanoramaControlPoint();
    if (point === undefined) return 0;
    return Math.max(0, Math.min(208, (reference ? point.referenceX : point.currentX) * 220 - 6));
  }

  private panoramaControlMarkerY(reference: boolean): number {
    const point = this.selectedPanoramaControlPoint();
    if (point === undefined) return 0;
    return Math.max(0, Math.min(128, (reference ? point.referenceY : point.currentY) * 140 - 6));
  }

  private removeSelectedPanoramaControlPoint(): void {
    const index = this.workflowPanoramaSelectedControlIndex;
    if (index < 0 || index >= this.workflowPanoramaControlPoints.length) {
      return;
    }
    const next: PanoramaControlPoint[] = [];
    for (let pointIndex = 0; pointIndex < this.workflowPanoramaControlPoints.length; pointIndex += 1) {
      if (pointIndex !== index) {
        next.push(this.workflowPanoramaControlPoints[pointIndex]);
      }
    }
    this.workflowPanoramaControlPoints = JSON.parse(JSON.stringify(next)) as PanoramaControlPoint[];
    this.workflowPanoramaSelectedControlIndex = Math.min(index, next.length - 1);
  }

  private buildWorkflowParameters(kind: LandscapeWorkflowKind): WorkflowParameters {
    const parameters = WorkflowCatalogService.createDefaultParameters(kind);
    parameters.outputColorProfile = this.workflowOutputColorProfile;
    if (kind === 'hdr') {
      parameters.hdrMergeMode = this.workflowHdrMergeMode;
      parameters.hdrDeghostStrength = this.workflowHdrDeghostStrength;
      parameters.hdrToneCompression = this.workflowHdrToneCompression;
    } else if (kind === 'focus-stack') {
      parameters.focusDepthSmoothing = this.workflowFocusSmoothing;
    } else if (kind === 'stack') {
      parameters.stackBlendMethod = this.workflowStackMethod;
      parameters.stackIntent = this.workflowStackIntent;
      parameters.stackOutlierRejection = this.workflowStackOutlierRejection;
      parameters.stackMotionSmoothing = this.workflowStackMotionSmoothing;
      parameters.stackFrameExposureSeconds = this.workflowStackFrameExposureSeconds;
      parameters.stackObjectSensitivity = this.workflowStackObjectSensitivity;
      parameters.stackMotionObjectDecisions = JSON.parse(JSON.stringify(
        this.workflowStackMotionObjectDecisions
      )) as StackMotionObjectDecision[];
      parameters.stackTrailGapRepairRadius = this.workflowStackTrailGapRepairRadius;
    } else if (kind === 'panorama') {
      parameters.panoramaProjection = this.workflowPanoramaProjection;
      parameters.panoramaCropToContent = this.workflowPanoramaCropToContent;
      parameters.panoramaHorizonDegrees = this.workflowPanoramaHorizonDegrees;
      const includedIds = this.workflowReviewIncludedIds();
      parameters.panoramaControlPoints = JSON.parse(JSON.stringify(includedIds.length === 0
        ? this.workflowPanoramaControlPoints
        : this.workflowPanoramaControlPoints.filter((point: PanoramaControlPoint): boolean =>
          includedIds.indexOf(point.referenceAssetId) >= 0 && includedIds.indexOf(point.currentAssetId) >= 0)
      )) as PanoramaControlPoint[];
    } else if (kind === 'milky-way-star-reduction') {
      parameters.starReductionRadius = this.workflowStarRadius;
      parameters.starReductionStrength = this.workflowStarStrength;
      parameters.milkyWayTransientSensitivity = this.workflowMilkyWayTransientSensitivity;
      parameters.milkyWayTransientDecisions = JSON.parse(JSON.stringify(
        this.workflowMilkyWayTransientDecisions
      )) as MilkyWayTransientDecision[];
    } else if (kind === 'timelapse') {
      parameters.timelapseFramesPerSecond = this.workflowTimelapseFps;
      parameters.timelapseOutputFormat = this.workflowTimelapseOutputFormat === 'image-sequence'
        ? 'image-sequence' : 'mp4';
      parameters.timelapseDeflickerStrength = this.workflowTimelapseDeflickerStrength;
      parameters.timelapseEndExposureEv = this.workflowTimelapseEndExposureEv;
      parameters.timelapseKeyframes = copyTimelapseKeyframes(this.workflowTimelapseKeyframes);
      parameters.timelapseStabilizationStrength = this.workflowTimelapseStabilizationStrength;
      parameters.timelapseLuminanceRoiPercent = this.workflowTimelapseLuminanceRoiPercent;
      parameters.timelapseBadFramePolicy = this.workflowTimelapseBadFramePolicy;
      parameters.timelapseBadFrameDecisions = JSON.parse(JSON.stringify(
        this.workflowTimelapseBadFrameDecisions
      )) as TimelapseBadFrameDecision[];
    }
    return parameters;
  }

  private timelapseKeyframeLabel(keyframe: TimelapseKeyframe): string {
    if (keyframe.position <= 0.0001) {
      return '起点';
    }
    if (keyframe.position >= 0.9999) {
      return '终点';
    }
    return `${Math.round(keyframe.position * 100)}%`;
  }

  private timelapseSafeCropEstimate(): string {
    const retained = Math.round(100 - Math.max(0, Math.min(100,
      this.workflowTimelapseStabilizationStrength
    )) * 0.1);
    return `安全裁切预计保留约 ${retained}–100% 画面；实际尺寸与宽高比会写入结果清单`;
  }

  private selectedTimelapseKeyframe(): TimelapseKeyframe {
    const index = Math.max(0, Math.min(
      this.workflowTimelapseKeyframes.length - 1,
      this.workflowTimelapseSelectedKeyframeIndex
    ));
    return this.workflowTimelapseKeyframes[index];
  }

  private updateTimelapseKeyframe(index: number, field: string, value: number): void {
    if (index < 0 || index >= this.workflowTimelapseKeyframes.length) {
      return;
    }
    const next = copyTimelapseKeyframes(this.workflowTimelapseKeyframes);
    if (field === 'exposure') {
      next[index].exposureEv = Math.max(-5, Math.min(5, value));
    } else if (field === 'temperature') {
      next[index].temperature = Math.max(-100, Math.min(100, value));
    } else if (field === 'tint') {
      next[index].tint = Math.max(-100, Math.min(100, value));
    } else if (field === 'contrast') {
      next[index].contrast = Math.max(-100, Math.min(100, value));
    } else if (field === 'saturation') {
      next[index].saturation = Math.max(-100, Math.min(100, value));
    } else if (field === 'highlights') {
      next[index].highlights = Math.max(-100, Math.min(100, value));
    } else if (field === 'shadows') {
      next[index].shadows = Math.max(-100, Math.min(100, value));
    } else if (field === 'blueSaturation') {
      next[index].blueSaturation = Math.max(-100, Math.min(100, value));
    } else if (field === 'skyExposure') {
      next[index].skyExposureEv = Math.max(-3, Math.min(3, value));
    }
    this.workflowTimelapseKeyframes = next;
    if (next[index].position >= 0.9999) {
      this.workflowTimelapseEndExposureEv = next[index].exposureEv;
    }
  }

  private addTimelapseKeyframe(): void {
    const position = Math.max(0.01, Math.min(0.99, this.workflowTimelapseNewKeyframePosition / 100));
    const next = copyTimelapseKeyframes(this.workflowTimelapseKeyframes);
    next.push(interpolateTimelapseKeyframe(next, position));
    this.workflowTimelapseKeyframes = normalizeTimelapseKeyframes(next, this.workflowTimelapseEndExposureEv);
    for (let index = 0; index < this.workflowTimelapseKeyframes.length; index += 1) {
      if (Math.abs(this.workflowTimelapseKeyframes[index].position - position) < 0.0001) {
        this.workflowTimelapseSelectedKeyframeIndex = index;
        break;
      }
    }
  }

  private removeTimelapseKeyframe(index: number): void {
    if (index < 0 || index >= this.workflowTimelapseKeyframes.length ||
      this.workflowTimelapseKeyframes[index].position <= 0.0001 ||
      this.workflowTimelapseKeyframes[index].position >= 0.9999) {
      return;
    }
    const next: TimelapseKeyframe[] = [];
    for (let itemIndex = 0; itemIndex < this.workflowTimelapseKeyframes.length; itemIndex += 1) {
      if (itemIndex !== index) {
        next.push(this.workflowTimelapseKeyframes[itemIndex]);
      }
    }
    this.workflowTimelapseKeyframes = copyTimelapseKeyframes(next);
    this.workflowTimelapseSelectedKeyframeIndex = Math.max(0, Math.min(
      this.workflowTimelapseKeyframes.length - 1,
      index - 1
    ));
  }

  private clearWorkflowReview(): void {
    const pendingId = this.workflowPendingAssetSetId;
    if (pendingId !== '') {
      const hostContext = this.getUIContext().getHostContext();
      if (hostContext !== undefined) {
        try {
          AssetSetRepositoryService.discardPendingReview(hostContext, pendingId);
        } catch (_error) {
        }
      }
    }
    this.workflowPendingAssetSetId = '';
    this.workflowRevisionAssetSetId = '';
    this.workflowReviewAssets = [];
    this.workflowReviewReferenceAssetId = '';
    this.workflowReviewRecommendedGroupId = '';
    this.workflowReviewGroupingSummary = '';
  }

  private workflowReviewIncludedIds(): string[] {
    const ids: string[] = [];
    for (let index = 0; index < this.workflowReviewAssets.length; index += 1) {
      if (this.workflowReviewAssets[index].included && this.workflowReviewAssets[index].state === 'available') {
        ids.push(this.workflowReviewAssets[index].assetId);
      }
    }
    return ids;
  }

  private workflowReviewIncludedCount(): number {
    return this.workflowReviewIncludedIds().length;
  }

  private workflowReviewRecommendedGroupSize(): number {
    if (this.workflowReviewRecommendedGroupId === '') {
      return 0;
    }
    let count = 0;
    for (let index = 0; index < this.workflowReviewAssets.length; index += 1) {
      if (this.workflowReviewAssets[index].state === 'available' &&
        this.workflowReviewAssets[index].groupingRecommendation?.groupId === this.workflowReviewRecommendedGroupId) {
        count += 1;
      }
    }
    return count;
  }

  private workflowReviewCanApplyRecommendedGroup(): boolean {
    if (this.workflowReviewRecommendedGroupId === '' || this.selectedWorkflowKind === '') {
      return false;
    }
    try {
      const contract = WorkflowCatalogService.getContract(this.selectedWorkflowKind as LandscapeWorkflowKind);
      const count = this.workflowReviewRecommendedGroupSize();
      return count >= contract.minimumAssetCount && count <= contract.maximumAssetCount;
    } catch (_error) {
      return false;
    }
  }

  private applyWorkflowRecommendedGroup(): void {
    if (!this.workflowReviewCanApplyRecommendedGroup()) {
      this.workflowStatusMessage = '建议组素材数量不足，请保留当前手动选择';
      return;
    }
    const items = JSON.parse(JSON.stringify(this.workflowReviewAssets)) as WorkflowAsset[];
    let bestId = '';
    let bestScore = -1;
    for (let index = 0; index < items.length; index += 1) {
      const recommended = items[index].state === 'available' &&
        items[index].groupingRecommendation?.groupId === this.workflowReviewRecommendedGroupId;
      items[index].included = recommended;
      if (recommended) {
        const analysis = items[index].qualityAnalysis;
        const score = analysis === undefined || analysis.status !== 'analyzed' ? 0 : analysis.qualityScore;
        if (score > bestScore) {
          bestScore = score;
          bestId = items[index].assetId;
        }
      }
    }
    this.workflowReviewAssets = items;
    this.workflowReviewReferenceAssetId = bestId;
    this.workflowStatusMessage = `已采用建议组，共 ${this.workflowReviewRecommendedGroupSize()} 张；仍可逐张增减`;
  }

  private workflowReviewQualityLabel(asset: WorkflowAsset): string {
    const facts: string[] = [];
    if (asset.groupingRecommendation !== undefined) {
      facts.push(`建议组 ${asset.groupingRecommendation.groupNumber}`);
    }
    const metadata = asset.captureMetadata;
    if (metadata?.capturedAtMs !== undefined) {
      const captured = new Date(metadata.capturedAtMs);
      const hours = captured.getHours().toString().padStart(2, '0');
      const minutes = captured.getMinutes().toString().padStart(2, '0');
      const seconds = captured.getSeconds().toString().padStart(2, '0');
      facts.push(`${hours}:${minutes}:${seconds}`);
    }
    if (metadata?.exposureSeconds !== undefined) {
      facts.push(metadata.exposureSeconds >= 1
        ? `${metadata.exposureSeconds.toFixed(1)}s`
        : `1/${Math.max(1, Math.round(1 / metadata.exposureSeconds))}s`);
    }
    if (metadata?.focalLengthMm !== undefined) {
      facts.push(`${Math.round(metadata.focalLengthMm)}mm`);
    }
    const factPrefix = facts.length === 0 ? '' : `${facts.join(' · ')} · `;
    const analysis = asset.qualityAnalysis;
    if (analysis === undefined || analysis.status !== 'analyzed') {
      return `${factPrefix}质量分析不可用，可手动决定是否参与`;
    }
    const score = Math.round(analysis.qualityScore);
    const sharpness = Math.round(analysis.sharpness * 100);
    const clipped = Math.round((analysis.shadowClippingRatio + analysis.highlightClippingRatio) * 100);
    const noise = Math.round((analysis.noiseLevel ?? 0) * 100);
    const reasons: string[] = [];
    const reasonCodes = analysis.reasonCodes ?? [];
    if (reasonCodes.indexOf('low-sharpness') >= 0) {
      reasons.push('清晰度偏低');
    }
    if (reasonCodes.indexOf('high-noise') >= 0) {
      reasons.push('噪声偏高');
    }
    if (reasonCodes.indexOf('underexposed') >= 0 || reasonCodes.indexOf('overexposed') >= 0) {
      reasons.push('曝光偏离');
    }
    if (reasonCodes.indexOf('shadow-clipping') >= 0 || reasonCodes.indexOf('highlight-clipping') >= 0) {
      reasons.push('存在剪切');
    }
    return `${factPrefix}评分 ${score} · 清晰度 ${sharpness} · 噪声 ${noise}% · 剪切 ${clipped}%${
      reasons.length === 0 ? '' : ` · ${reasons.slice(0, 2).join('、')}`}`;
  }

  private toggleWorkflowReviewAsset(assetId: string): void {
    const items = JSON.parse(JSON.stringify(this.workflowReviewAssets)) as WorkflowAsset[];
    let excludedReference = false;
    for (let index = 0; index < items.length; index += 1) {
      if (items[index].assetId === assetId && items[index].state === 'available') {
        items[index].included = !items[index].included;
        excludedReference = !items[index].included && assetId === this.workflowReviewReferenceAssetId;
        break;
      }
    }
    if (excludedReference) {
      let bestId = '';
      let bestScore = -1;
      for (let index = 0; index < items.length; index += 1) {
        if (!items[index].included) {
          continue;
        }
        const analysis = items[index].qualityAnalysis;
        const score = analysis === undefined || analysis.status !== 'analyzed' ? 0 : analysis.qualityScore;
        if (score > bestScore) {
          bestScore = score;
          bestId = items[index].assetId;
        }
      }
      this.workflowReviewReferenceAssetId = bestId;
    }
    this.workflowReviewAssets = items;
  }

  private chooseWorkflowReference(assetId: string): void {
    const items = JSON.parse(JSON.stringify(this.workflowReviewAssets)) as WorkflowAsset[];
    for (let index = 0; index < this.workflowReviewAssets.length; index += 1) {
      if (this.workflowReviewAssets[index].assetId === assetId && this.workflowReviewAssets[index].included) {
        if (this.selectedWorkflowKind === 'milky-way-star-reduction') {
          items[index].milkyWayRole = 'both';
          this.workflowReviewAssets = items;
        }
        this.workflowReviewReferenceAssetId = assetId;
        return;
      }
    }
  }

  private workflowMilkyWayRoleLabel(asset: WorkflowAsset): string {
    if (asset.milkyWayRole === 'sky') {
      return '星空';
    }
    if (asset.milkyWayRole === 'ground') {
      return '地景';
    }
    return '天地';
  }

  /** 参考帧固定为共同构图，其余素材可只参与天空或地景坐标。 */
  private cycleWorkflowMilkyWayRole(assetId: string): void {
    if (assetId === this.workflowReviewReferenceAssetId) {
      this.workflowStatusMessage = '参考帧需要同时包含星空与地景；可先选择另一张参考帧';
      return;
    }
    const items = JSON.parse(JSON.stringify(this.workflowReviewAssets)) as WorkflowAsset[];
    for (let index = 0; index < items.length; index += 1) {
      if (items[index].assetId !== assetId || !items[index].included) {
        continue;
      }
      items[index].milkyWayRole = items[index].milkyWayRole === 'sky' ? 'ground' :
        (items[index].milkyWayRole === 'ground' ? 'both' : 'sky');
      this.workflowStatusMessage = `${items[index].displayName} 参与${
        this.workflowMilkyWayRoleLabel(items[index])}坐标`;
      break;
    }
    this.workflowReviewAssets = items;
  }

  private moveWorkflowReviewAsset(assetId: string, direction: number): void {
    const items = JSON.parse(JSON.stringify(this.workflowReviewAssets)) as WorkflowAsset[];
    let sourceIndex = -1;
    for (let index = 0; index < items.length; index += 1) {
      if (items[index].assetId === assetId) {
        sourceIndex = index;
        break;
      }
    }
    const targetIndex = sourceIndex + (direction < 0 ? -1 : 1);
    if (sourceIndex < 0 || targetIndex < 0 || targetIndex >= items.length) {
      return;
    }
    const moving = items[sourceIndex];
    items.splice(sourceIndex, 1);
    items.splice(targetIndex, 0, moving);
    this.workflowReviewAssets = items;
    this.workflowStatusMessage = `已调整顺序：${moving.displayName}`;
  }

  private workflowReviewCanStart(): boolean {
    if ((this.workflowPendingAssetSetId === '' && this.workflowRevisionAssetSetId === '') ||
      this.workflowReviewReferenceAssetId === '') {
      return false;
    }
    const ids = this.workflowReviewIncludedIds();
    if (ids.indexOf(this.workflowReviewReferenceAssetId) < 0) {
      return false;
    }
    if (this.selectedWorkflowKind === 'milky-way-star-reduction') {
      let hasSky = false;
      let hasGround = false;
      let referenceIsBoth = false;
      for (let index = 0; index < this.workflowReviewAssets.length; index += 1) {
        const asset = this.workflowReviewAssets[index];
        if (!asset.included || asset.state !== 'available') {
          continue;
        }
        const role = asset.milkyWayRole === 'sky' || asset.milkyWayRole === 'ground'
          ? asset.milkyWayRole : 'both';
        hasSky = hasSky || role === 'sky' || role === 'both';
        hasGround = hasGround || role === 'ground' || role === 'both';
        if (asset.assetId === this.workflowReviewReferenceAssetId) {
          referenceIsBoth = role === 'both';
        }
      }
      if (!hasSky || !hasGround || !referenceIsBoth) {
        return false;
      }
    }
    try {
      const contract = WorkflowCatalogService.getContract(this.selectedWorkflowKind as LandscapeWorkflowKind);
      return ids.length >= contract.minimumAssetCount && ids.length <= contract.maximumAssetCount;
    } catch (_error) {
      return false;
    }
  }

  private async startSelectedWorkflow(): Promise<void> {
    if (this.selectedWorkflowKind === '' || this.workflowInFlight) {
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      this.workflowStatusMessage = '暂时无法创建任务，请重新打开应用后再试';
      return;
    }
    const kind = this.selectedWorkflowKind as LandscapeWorkflowKind;
    this.workflowInFlight = true;
    this.workflowStatusMessage = '正在打开系统文件选择器';
    try {
      const assetSet: AssetSet | undefined = await AssetSetRepositoryService.pickAndCreate(hostContext, kind);
      if (assetSet === undefined) {
        this.workflowStatusMessage = '已取消选择素材';
        return;
      }
      if (assetSet.state !== 'valid') {
        const message = assetSet.diagnostics.length === 0 ? '所选素材不符合工作流要求' : assetSet.diagnostics[0].message;
        this.workflowStatusMessage = message;
        return;
      }
      const availableAssets = assetSet.assets.filter((item) => item.state === 'available');
      if (availableAssets.length === 0) {
        this.workflowStatusMessage = '没有可处理的本地素材';
        return;
      }

      this.workflowPendingAssetSetId = assetSet.assetSetId;
      this.workflowReviewAssets = JSON.parse(JSON.stringify(assetSet.assets)) as WorkflowAsset[];
      this.workflowReviewRecommendedGroupId = assetSet.recommendedGroupId ?? '';
      this.workflowReviewGroupingSummary = assetSet.groupingRecommendationSummary ?? '';
      this.workflowRecipeExpanded = false;
      this.workflowReviewReferenceAssetId = assetSet.recommendedReferenceAssetId === ''
        ? availableAssets[0].assetId : assetSet.recommendedReferenceAssetId;
      const reference = availableAssets.filter((item: WorkflowAsset): boolean =>
        item.assetId === this.workflowReviewReferenceAssetId);
      this.workflowStatusMessage = reference.length === 0
        ? `已检查 ${availableAssets.length} 张素材，请确认参与项`
        : `已检查 ${availableAssets.length} 张素材，建议以 ${reference[0].displayName} 为参考`;
      if (this.workflowReviewGroupingSummary !== '') {
        this.workflowStatusMessage += `；${this.workflowReviewGroupingSummary}`;
      }
    } catch (error) {
      this.workflowStatusMessage = `素材准备失败：${WorkflowJobService.formatError(error as Error)}`;
    } finally {
      this.workflowInFlight = false;
    }
  }

  private async confirmSelectedWorkflow(): Promise<void> {
    if (!this.presentGateDecision(FeatureGateService.fullWorkflow(this.remoteAccessState))) {
      return;
    }
    if (this.selectedWorkflowKind === '' || this.workflowPendingAssetSetId === '' || this.workflowInFlight) {
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      this.workflowStatusMessage = '暂时无法创建任务，请重新打开应用后再试';
      return;
    }
    const kind = this.selectedWorkflowKind as LandscapeWorkflowKind;
    const includedIds = this.workflowReviewIncludedIds();
    this.workflowInFlight = true;
    this.workflowStatusMessage = '正在建立可恢复任务';
    try {
      const assetSet = AssetSetRepositoryService.updateReview(
        hostContext,
        this.workflowPendingAssetSetId,
        includedIds,
        this.workflowReviewReferenceAssetId,
        this.workflowReviewAssets
      );
      let first: WorkflowAsset | undefined = undefined;
      for (let index = 0; index < assetSet.assets.length; index += 1) {
        if (assetSet.assets[index].assetId === this.workflowReviewReferenceAssetId) {
          first = assetSet.assets[index];
          break;
        }
      }
      if (first === undefined) {
        throw new Error('参考帧已经不可用');
      }
      const reuseOpenProject = this.currentView === 'editor' && this.hasLocalProject &&
        this.editorSession.document.projectId.trim() !== '';
      let targetProjectId: string;
      let createdHomeSession: EditorSession | undefined = undefined;
      let imported: ImportedAsset | undefined = undefined;
      if (reuseOpenProject) {
        if (this.editorSession.dirty) {
          await this.saveSessionToFile(true);
          if (this.editorSession.dirty) {
            throw new Error('当前项目尚未保存，不能安全建立合成任务');
          }
        }
        targetProjectId = this.editorSession.document.projectId;
      } else {
        imported = {
          source: '文件',
          originalUri: first.sourceUri,
          uri: first.localUri,
          fileName: first.displayName,
          extension: first.extension,
          isRawCandidate: first.isRaw,
          sizeText: this.formatByteSize(first.sizeBytes),
          sizeBytes: first.sizeBytes,
          modifiedTimeText: first.modifiedTimeSeconds > 0
            ? new Date(first.modifiedTimeSeconds * 1000).toLocaleString()
            : '暂未读取',
          isOriginalPhoto: true,
          pixelWidth: first.pixelWidth,
          pixelHeight: first.pixelHeight
        };
        const createdSession = EditorSessionService.createSessionFromAsset(imported);
        createdSession.document.projectName = assetSet.name;
        createdHomeSession = EditorSessionService.markSaved(createdSession);
        ProjectRepositoryService.saveProject(hostContext, createdHomeSession);
        targetProjectId = createdHomeSession.document.projectId;
      }
      const bundle: WorkflowTaskJobBundle = await WorkflowJobService.createTask(
        hostContext,
        targetProjectId,
        assetSet.assetSetId,
        kind,
        this.buildWorkflowParameters(kind),
        includedIds,
        this.workflowReviewReferenceAssetId
      );

      if (createdHomeSession !== undefined && imported !== undefined) {
        this.updateEditorSession(createdHomeSession, false);
        this.resetHistory(createdHomeSession);
        this.importedAsset = imported;
        this.hasImportedAsset = true;
      }
      this.hasLocalProject = true;
      this.clearWorkflowReview();
      this.selectedWorkflowKind = '';
      this.refreshProjectLibrary();
      this.refreshWorkflowJobs();
      this.workflowStatusMessage = `${WorkflowCatalogService.getContract(kind).displayName}已创建，正在本机处理`;
      await this.executePreparedWorkflow(bundle.job.jobId);
    } catch (error) {
      this.workflowStatusMessage = `任务创建失败：${WorkflowJobService.formatError(error as Error)}`;
    } finally {
      this.workflowInFlight = false;
      this.refreshWorkflowJobs();
    }
  }

  private beginWorkflowPolling(): void {
    if (this.workflowPollTimer >= 0) {
      clearInterval(this.workflowPollTimer);
    }
    this.workflowPollTimer = setInterval(() => {
      this.refreshWorkflowJobs();
    }, 250);
  }

  private endWorkflowPolling(): void {
    if (this.workflowPollTimer >= 0) {
      clearInterval(this.workflowPollTimer);
      this.workflowPollTimer = -1;
    }
    this.refreshWorkflowJobs();
  }

  private primaryWorkflowImage(job: WorkflowJob): WorkflowOutputArtifact | undefined {
    for (let index = 0; index < job.outputs.length; index += 1) {
      const output = job.outputs[index];
      if (output.mimeType === 'image/png' && output.sizeBytes > 0 && output.role.endsWith('-result')) {
        return output;
      }
    }
    return undefined;
  }

  private primaryWorkflowVideo(job: WorkflowJob): WorkflowOutputArtifact | undefined {
    for (let index = 0; index < job.outputs.length; index += 1) {
      const output = job.outputs[index];
      if (output.mimeType === 'video/mp4' && output.role === 'timelapse-video') {
        return output;
      }
    }
    return undefined;
  }

  private primaryWorkflowRadiance(job: WorkflowJob): WorkflowOutputArtifact | undefined {
    for (let index = 0; index < job.outputs.length; index += 1) {
      const output = job.outputs[index];
      if (output.role === 'hdr-radiance-32f' && output.mimeType === 'image/x-portable-floatmap') {
        return output;
      }
    }
    return undefined;
  }

  private hasWorkflowImageSequence(job: WorkflowJob): boolean {
    for (let index = 0; index < job.outputs.length; index += 1) {
      if (job.outputs[index].mimeType === 'image/png' && job.outputs[index].role.startsWith('timelapse-frame-')) {
        return true;
      }
    }
    return false;
  }

  private async writeWorkflowResultToProject(hostContext: common.Context, job: WorkflowJob): Promise<void> {
    const task: WorkflowTask | undefined = WorkflowJobService.loadTask(hostContext, job.taskId);
    if (task === undefined) {
      throw new Error('处理结果已生成，但关联项目无法读取');
    }
    // 避免后台结果使用旧磁盘快照覆盖当前尚未自动保存的编辑。
    if (this.editorSession.document.projectId === task.projectId && this.editorSession.dirty) {
      await this.saveSessionToFile(true);
      if (this.editorSession.dirty) {
        throw new Error('当前项目尚未保存，合成结果已保留在任务中，请保存项目后重试交付');
      }
    }
    const delivery = await WorkflowResultDeliveryService.ensureWorkflowOutputAttached(hostContext, job.jobId);
    const savedSession = ProjectRepositoryService.loadProject(hostContext, task.projectId);
    if (savedSession === undefined) {
      throw new Error('结果交付完成，但关联项目无法重新读取');
    }
    const existingHistory = ProjectHistoryRepositoryService.load(hostContext, task.projectId);
    const snapshots: EditorSession[] = [];
    if (existingHistory !== undefined) {
      const retainedCount = Math.min(existingHistory.cursor + 1, existingHistory.snapshots.length);
      for (let index = 0; index < retainedCount; index += 1) {
        snapshots.push(EditorSessionService.cloneSession(existingHistory.snapshots[index]));
      }
    }
    const latestSignature = snapshots.length === 0 ? '' : this.documentPreviewSignature(snapshots[snapshots.length - 1]);
    if (latestSignature !== this.documentPreviewSignature(savedSession)) {
      snapshots.push(EditorSessionService.cloneSession(savedSession));
    }
    while (snapshots.length > MAX_EDITOR_HISTORY_STEPS) {
      snapshots.shift();
    }
    if (snapshots.length > 0) {
      ProjectHistoryRepositoryService.save(hostContext, task.projectId, snapshots, snapshots.length - 1);
    }

    if (this.editorSession.document.projectId === task.projectId) {
      this.updateEditorSession(savedSession, false);
      this.editorHistory = snapshots.length === 0
        ? [EditorSessionService.cloneSession(savedSession)] : snapshots;
      this.editorHistoryCursor = this.editorHistory.length - 1;
      this.updateHistoryState();
      this.syncSelectedLayerDraft(savedSession);
      this.hasImportedAsset = true;
      this.hasLocalProject = true;
      this.importMessage = delivery.status === 'attached'
        ? `已加入合成结果：${this.workflowJobTitle(job)}`
        : `合成结果已在项目中：${this.workflowJobTitle(job)}`;
    }
    this.refreshProjectLibrary();
  }

  private async retryWorkflowResultDelivery(job: WorkflowJob): Promise<void> {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined || this.workflowDeliveryBusyJobId !== '') {
      return;
    }
    if (job.status !== 'succeeded' || this.primaryWorkflowImage(job) === undefined) {
      this.workflowStatusMessage = '这个任务没有可加入项目的最终图像';
      return;
    }
    this.workflowDeliveryBusyJobId = job.jobId;
    this.workflowStatusMessage = '正在核对并加入合成结果';
    try {
      await this.writeWorkflowResultToProject(hostContext, job);
      this.workflowStatusMessage = '合成结果已经安全加入项目';
    } catch (error) {
      this.workflowStatusMessage = `结果交付失败：${WorkflowJobService.formatError(error as Error)}`;
      this.trackDeliveryFailure(job, 'image', error as Error);
    } finally {
      this.workflowDeliveryBusyJobId = '';
      this.refreshWorkflowJobs();
    }
  }

  private async executePreparedWorkflow(jobId: string): Promise<void> {
    if (!this.presentGateDecision(FeatureGateService.fullWorkflow(this.remoteAccessState))) {
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      this.workflowStatusMessage = '无法访问本地任务目录';
      return;
    }
    const startingJob = WorkflowJobService.loadJob(hostContext, jobId);
    const trackingTask = startingJob === undefined ? undefined : WorkflowJobService.loadTask(hostContext, startingJob.taskId);
    const trackingStartedAt = Date.now();
    if (startingJob !== undefined) {
      const properties: Record<string, AnalyticsPropertyValue> = {};
      properties['workflowKind'] = startingJob.workflowKind;
      properties['stage'] = 'preflight';
      properties['sourceCount'] = Math.max(1, trackingTask?.selectedAssetIds.length ?? 1);
      properties['outputKind'] = this.analyticsWorkflowOutputKind(startingJob.workflowKind, trackingTask?.parameters);
      this.trackAnalytics('workflow_start', properties);
    }
    this.beginWorkflowPolling();
    try {
      const result = await WorkflowExecutionService.executeJob(hostContext, jobId);
      if (result.status === 'succeeded') {
        const videoOutput = this.primaryWorkflowVideo(result);
        if (videoOutput !== undefined) {
          this.workflowStatusMessage = '延时视频已完成，可在任务列表保存 MP4';
        } else if (this.hasWorkflowImageSequence(result)) {
          this.workflowStatusMessage = '延时 PNG 序列已完成，可在任务列表保存全部帧';
        } else {
          await this.writeWorkflowResultToProject(hostContext, result);
          this.workflowStatusMessage = `${this.workflowJobTitle(result)}已完成，结果已作为新图层加入原项目`;
        }
        const properties: Record<string, AnalyticsPropertyValue> = {};
        properties['workflowKind'] = result.workflowKind;
        properties['stage'] = this.analyticsWorkflowStage(result.progress.phase);
        properties['sourceCount'] = Math.max(1, trackingTask?.selectedAssetIds.length ?? 1);
        properties['durationMs'] = Math.max(0, Date.now() - trackingStartedAt);
        properties['outputKind'] = this.analyticsWorkflowOutputKind(result.workflowKind, trackingTask?.parameters);
        this.trackAnalytics('workflow_success', properties);
      } else if (result.status === 'failed') {
        this.workflowStatusMessage = result.failure === undefined
          ? '本机处理失败，请检查素材'
          : `处理失败：${result.failure.message}`;
        const properties: Record<string, AnalyticsPropertyValue> = {};
        properties['workflowKind'] = result.workflowKind;
        properties['stage'] = this.analyticsWorkflowStage(result.failure?.phase ?? result.progress.phase);
        properties['failureCategory'] = this.analyticsFailureCategoryFromCode(result.failure?.code ?? '');
        properties['sourceCount'] = Math.max(1, trackingTask?.selectedAssetIds.length ?? 1);
        properties['durationMs'] = Math.max(0, Date.now() - trackingStartedAt);
        properties['outputKind'] = this.analyticsWorkflowOutputKind(result.workflowKind, trackingTask?.parameters);
        this.trackAnalytics('workflow_failed', properties);
      } else if (result.status === 'paused') {
        this.workflowStatusMessage = '任务已安全暂停，可稍后继续处理';
      } else if (result.status === 'cancelled') {
        this.workflowStatusMessage = '任务已停止';
      } else {
        this.workflowStatusMessage = result.progress.message;
      }
    } catch (error) {
      this.workflowStatusMessage = `处理失败：${WorkflowJobService.formatError(error as Error)}`;
      if (startingJob !== undefined) {
        const currentJob = WorkflowJobService.loadJob(hostContext, jobId);
        if (currentJob?.status === 'succeeded') {
          const successProperties: Record<string, AnalyticsPropertyValue> = {};
          successProperties['workflowKind'] = currentJob.workflowKind;
          successProperties['stage'] = this.analyticsWorkflowStage(currentJob.progress.phase);
          successProperties['sourceCount'] = Math.max(1, trackingTask?.selectedAssetIds.length ?? 1);
          successProperties['durationMs'] = Math.max(0, Date.now() - trackingStartedAt);
          successProperties['outputKind'] = this.analyticsWorkflowOutputKind(currentJob.workflowKind, trackingTask?.parameters);
          this.trackAnalytics('workflow_success', successProperties);
          const deliveryProperties: Record<string, AnalyticsPropertyValue> = {};
          deliveryProperties['workflowKind'] = currentJob.workflowKind;
          deliveryProperties['outputKind'] = this.analyticsWorkflowOutputKind(currentJob.workflowKind, trackingTask?.parameters);
          deliveryProperties['stage'] = 'deliver';
          deliveryProperties['failureCategory'] = this.analyticsFailureCategory(error as Error);
          this.trackAnalytics('delivery_failed', deliveryProperties);
        } else {
          const failureProperties: Record<string, AnalyticsPropertyValue> = {};
          failureProperties['workflowKind'] = startingJob.workflowKind;
          failureProperties['stage'] = 'runtime';
          failureProperties['failureCategory'] = this.analyticsFailureCategory(error as Error);
          failureProperties['sourceCount'] = Math.max(1, trackingTask?.selectedAssetIds.length ?? 1);
          failureProperties['durationMs'] = Math.max(0, Date.now() - trackingStartedAt);
          failureProperties['outputKind'] = this.analyticsWorkflowOutputKind(startingJob.workflowKind, trackingTask?.parameters);
          this.trackAnalytics('workflow_failed', failureProperties);
        }
      }
    } finally {
      this.endWorkflowPolling();
    }
  }

  private async resumeWorkflow(jobId: string): Promise<void> {
    if (!this.presentGateDecision(FeatureGateService.fullWorkflow(this.remoteAccessState))) {
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    if (this.workflowInFlight) {
      this.workflowStatusMessage = '已有风光任务正在处理，请等待完成或先暂停';
      return;
    }
    this.workflowInFlight = true;
    try {
      const current = WorkflowJobService.loadJob(hostContext, jobId);
      if (current === undefined) {
        throw new Error('任务文件不存在');
      }
      if (current.status !== 'ready') {
        await WorkflowJobService.resumeJob(hostContext, jobId);
      }
      await this.executePreparedWorkflow(jobId);
    } catch (error) {
      this.workflowStatusMessage = `任务恢复失败：${WorkflowJobService.formatError(error as Error)}`;
    } finally {
      this.workflowInFlight = false;
      this.refreshWorkflowJobs();
    }
  }

  private async rerunWorkflow(job: WorkflowJob): Promise<void> {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    if (this.workflowInFlight) {
      this.workflowStatusMessage = '已有风光任务正在处理，请等待完成或先暂停';
      return;
    }
    this.workflowInFlight = true;
    this.workflowStatusMessage = '正在按已保存的素材、参考帧与参数重新处理';
    try {
      const bundle = await WorkflowJobService.rerunTask(hostContext, job.taskId);
      this.refreshWorkflowJobs();
      await this.executePreparedWorkflow(bundle.job.jobId);
    } catch (error) {
      this.workflowStatusMessage = `重新处理失败：${WorkflowJobService.formatError(error as Error)}`;
    } finally {
      this.workflowInFlight = false;
      this.refreshWorkflowJobs();
    }
  }

  private hasTemporalCandidateManifest(job: WorkflowJob): boolean {
    for (let index = 0; index < job.outputs.length; index += 1) {
      if (job.outputs[index].role === 'milky-way-transient-candidate-manifest' ||
        job.outputs[index].role === 'stack-motion-candidate-manifest') {
        return true;
      }
    }
    return false;
  }

  private temporalCandidateKind(job: WorkflowJob): string {
    if (job.workflowKind === 'milky-way-star-reduction') {
      return '星空轨迹';
    }
    if (job.workflowKind !== 'stack') {
      return '';
    }
    const hostContext = this.getUIContext().getHostContext();
    const task = hostContext === undefined ? undefined : WorkflowJobService.loadTask(hostContext, job.taskId);
    if (task === undefined) {
      return this.hasTemporalCandidateManifest(job) ? '运动区域' : '';
    }
    const legacyRemovePeople = task.parameters.stackIntent === undefined &&
      task.parameters.stackBlendMethod === 'median';
    return task.parameters.stackIntent === 'remove-people' || legacyRemovePeople ? '运动区域' : '';
  }

  private openTemporalCandidateDialog(job: WorkflowJob): void {
    if (this.workflowInFlight) {
      this.workflowStatusMessage = '已有风光任务正在处理，请稍后再调整候选';
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      this.workflowStatusMessage = '暂时无法读取候选清单';
      return;
    }
    const manifest = TemporalCandidateDecisionService.loadForJob(hostContext, job.jobId);
    if (manifest === undefined) {
      this.workflowStatusMessage = '候选清单不存在或校验失败，请按原配方重新分析';
      return;
    }
    let overlayUri = '';
    let baseUri = '';
    for (let index = 0; index < job.outputs.length; index += 1) {
      if (job.outputs[index].role === 'milky-way-transient-candidate-overlay' ||
        job.outputs[index].role === 'stack-motion-candidate-overlay') {
        overlayUri = job.outputs[index].uri;
        break;
      }
    }
    for (let index = 0; index < job.outputs.length; index += 1) {
      if (job.outputs[index].role === 'stack-result' || job.outputs[index].role === 'star-reduction-result') {
        baseUri = job.outputs[index].uri;
        break;
      }
    }
    this.temporalCandidateJobId = job.jobId;
    this.temporalCandidateManifest = manifest;
    this.temporalCandidateDraft = JSON.parse(JSON.stringify(manifest.candidates)) as TemporalCandidateManifestItem[];
    this.temporalCandidateBaseUri = baseUri;
    this.temporalCandidateOverlayUri = overlayUri;
    this.temporalCandidateMessage = manifest.candidates.length === 0
      ? manifest.analysisNote
      : `已读取 ${manifest.candidates.length} 个候选；选择会作为新配方持久化，原结果保持不变。`;
    this.showTemporalCandidateDialog = true;
  }

  private resetTemporalCandidateDialog(): void {
    this.showTemporalCandidateDialog = false;
    this.temporalCandidateJobId = '';
    this.temporalCandidateManifest = undefined;
    this.temporalCandidateDraft = [];
    this.temporalCandidateBaseUri = '';
    this.temporalCandidateOverlayUri = '';
    this.temporalCandidateMessage = '';
  }

  private setTemporalCandidateDecision(candidateId: string, action: TemporalCandidateManifestAction): void {
    if (this.temporalCandidateBusy) {
      return;
    }
    const next = JSON.parse(JSON.stringify(this.temporalCandidateDraft)) as TemporalCandidateManifestItem[];
    for (let index = 0; index < next.length; index += 1) {
      if (next[index].candidateId === candidateId) {
        next[index].decision = action;
        this.temporalCandidateDraft = next;
        return;
      }
    }
  }

  private async applyTemporalCandidateDecisions(): Promise<void> {
    if (this.temporalCandidateManifest === undefined || this.temporalCandidateJobId === '' ||
      this.temporalCandidateDraft.length === 0 || this.temporalCandidateBusy || this.workflowInFlight) {
      return;
    }
    if (!this.presentGateDecision(FeatureGateService.fullWorkflow(this.remoteAccessState))) {
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      this.temporalCandidateMessage = '暂时无法创建重算任务';
      return;
    }
    this.temporalCandidateBusy = true;
    this.workflowInFlight = true;
    this.temporalCandidateMessage = '正在保存逐项决定并建立独立重算任务';
    try {
      let bundle: WorkflowTaskJobBundle;
      if (this.temporalCandidateManifest.workflowKind === 'milky-way-star-reduction') {
        const decisions: MilkyWayTransientDecision[] = [];
        for (let index = 0; index < this.temporalCandidateDraft.length; index += 1) {
          const item = this.temporalCandidateDraft[index];
          if (item.decision !== 'delete' && item.decision !== 'keep' && item.decision !== 'separate-output') {
            throw new Error('轨迹候选决定无效');
          }
          decisions.push({ candidateId: item.candidateId, action: item.decision });
        }
        bundle = await TemporalCandidateDecisionService.rerunGalaxy(
          hostContext, this.temporalCandidateJobId, decisions
        );
      } else {
        const decisions: StackMotionObjectDecision[] = [];
        for (let index = 0; index < this.temporalCandidateDraft.length; index += 1) {
          const item = this.temporalCandidateDraft[index];
          if (item.decision !== 'delete' && item.decision !== 'keep') {
            throw new Error('运动区域候选决定无效');
          }
          decisions.push({ candidateId: item.candidateId, action: item.decision });
        }
        bundle = await TemporalCandidateDecisionService.rerunRemovePeople(
          hostContext, this.temporalCandidateJobId, decisions
        );
      }
      this.resetTemporalCandidateDialog();
      this.workflowStatusMessage = '逐项候选决定已保存，正在按当前素材重新处理';
      this.refreshWorkflowJobs();
      await this.executePreparedWorkflow(bundle.job.jobId);
    } catch (error) {
      this.temporalCandidateMessage = `候选重算失败：${WorkflowJobService.formatError(error as Error)}`;
      this.workflowStatusMessage = this.temporalCandidateMessage;
    } finally {
      this.temporalCandidateBusy = false;
      this.workflowInFlight = false;
      this.refreshWorkflowJobs();
    }
  }

  private hasTimelapseReviewManifest(job: WorkflowJob): boolean {
    if (job.status !== 'succeeded' || job.workflowKind !== 'timelapse') {
      return false;
    }
    for (let index = 0; index < job.outputs.length; index += 1) {
      if (job.outputs[index].role === 'timelapse-manifest' &&
        job.outputs[index].mimeType === 'application/json') {
        return true;
      }
    }
    return false;
  }

  private openTimelapseReviewDialog(job: WorkflowJob): void {
    if (this.workflowInFlight) {
      this.workflowStatusMessage = '已有风光任务正在处理，请稍后再检查延时序列';
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      this.workflowStatusMessage = '暂时无法读取延时分析清单';
      return;
    }
    const manifest = TimelapseReviewService.loadForJob(hostContext, job.jobId);
    if (manifest === undefined) {
      this.workflowStatusMessage = '延时分析清单不存在或校验失败，请按原配方重新处理';
      return;
    }
    this.timelapseReviewJobId = job.jobId;
    this.timelapseReviewManifest = manifest;
    this.timelapseReviewDraft = JSON.parse(JSON.stringify(manifest.badFrameAnalysis)) as TimelapseReviewFrame[];
    this.timelapseReviewMessage = `已读取 ${manifest.sourceFrameCount} 帧分析；改选会建立独立新版本。`;
    this.showTimelapseReviewDialog = true;
  }

  private resetTimelapseReviewDialog(): void {
    this.showTimelapseReviewDialog = false;
    this.timelapseReviewJobId = '';
    this.timelapseReviewManifest = undefined;
    this.timelapseReviewDraft = [];
    this.timelapseReviewMessage = '';
  }

  private timelapseReviewIncludedCount(): number {
    let count = 0;
    for (let index = 0; index < this.timelapseReviewDraft.length; index += 1) {
      if (this.timelapseReviewDraft[index].included) count += 1;
    }
    return count;
  }

  private setTimelapseFrameIncluded(assetId: string, included: boolean): void {
    if (this.timelapseReviewBusy) return;
    const next = JSON.parse(JSON.stringify(this.timelapseReviewDraft)) as TimelapseReviewFrame[];
    for (let index = 0; index < next.length; index += 1) {
      if (next[index].assetId === assetId) {
        next[index].included = included;
        this.timelapseReviewDraft = next;
        return;
      }
    }
  }

  private timelapseFrameReasonLabel(frame: TimelapseReviewFrame): string {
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

  private timelapseBrightnessPreviewPoints(): TimelapseReviewBrightnessPoint[] {
    const source = this.timelapseReviewManifest?.brightnessTrend ?? [];
    if (source.length <= 80) return source;
    const output: TimelapseReviewBrightnessPoint[] = [];
    const step = source.length / 80;
    for (let index = 0; index < 80; index += 1) {
      output.push(source[Math.min(source.length - 1, Math.floor(index * step))]);
    }
    return output;
  }

  private timelapseBrightnessBarHeight(point: TimelapseReviewBrightnessPoint, smoothed: boolean): number {
    const points = this.timelapseReviewManifest?.brightnessTrend ?? [];
    let maximum = 0.0001;
    for (let index = 0; index < points.length; index += 1) {
      maximum = Math.max(maximum, points[index].luminance, points[index].smoothedLuminance);
    }
    const value = smoothed ? point.smoothedLuminance : point.luminance;
    return Math.max(4, Math.min(58, value / maximum * 58));
  }

  private async applyTimelapseFrameDecisions(): Promise<void> {
    if (this.timelapseReviewManifest === undefined || this.timelapseReviewJobId === '' ||
      this.timelapseReviewBusy || this.workflowInFlight || this.timelapseReviewIncludedCount() < 2) {
      this.timelapseReviewMessage = this.timelapseReviewIncludedCount() < 2
        ? '延时输出至少需要保留两帧' : this.timelapseReviewMessage;
      return;
    }
    if (!this.presentGateDecision(FeatureGateService.fullWorkflow(this.remoteAccessState))) return;
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      this.timelapseReviewMessage = '暂时无法建立延时重算任务';
      return;
    }
    const decisions: TimelapseBadFrameDecision[] = [];
    for (let index = 0; index < this.timelapseReviewDraft.length; index += 1) {
      decisions.push({
        assetId: this.timelapseReviewDraft[index].assetId,
        included: this.timelapseReviewDraft[index].included
      });
    }
    this.timelapseReviewBusy = true;
    this.workflowInFlight = true;
    this.timelapseReviewMessage = '正在保存逐帧决定并建立独立重算任务';
    try {
      const bundle = await TimelapseReviewService.rerun(hostContext, this.timelapseReviewJobId, decisions);
      this.resetTimelapseReviewDialog();
      this.workflowStatusMessage = '逐帧决定已保存，正在重新渲染延时序列';
      this.refreshWorkflowJobs();
      await this.executePreparedWorkflow(bundle.job.jobId);
    } catch (error) {
      this.timelapseReviewMessage = `延时重算失败：${WorkflowJobService.formatError(error as Error)}`;
      this.workflowStatusMessage = this.timelapseReviewMessage;
    } finally {
      this.timelapseReviewBusy = false;
      this.workflowInFlight = false;
      this.refreshWorkflowJobs();
    }
  }

  private cancelWorkflow(jobId: string): void {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    try {
      WorkflowJobService.requestCancel(hostContext, jobId);
      this.workflowStatusMessage = '已请求停止任务';
      this.refreshWorkflowJobs();
    } catch (error) {
      this.workflowStatusMessage = `无法停止任务：${WorkflowJobService.formatError(error as Error)}`;
    }
  }

  private pauseWorkflow(jobId: string): void {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    try {
      WorkflowJobService.requestPause(hostContext, jobId);
      this.workflowStatusMessage = '将在当前安全检查点暂停';
      this.refreshWorkflowJobs();
    } catch (error) {
      this.workflowStatusMessage = `无法暂停任务：${WorkflowJobService.formatError(error as Error)}`;
    }
  }

  private workflowStatusLabel(status: string): string {
    if (status === 'queued' || status === 'validating') {
      return '正在检查素材';
    }
    if (status === 'ready') {
      return '可以开始';
    }
    if (status === 'running' || status === 'pause-requested' || status === 'cancel-requested') {
      return '处理中';
    }
    if (status === 'paused') {
      return '已暂停';
    }
    if (status === 'succeeded') {
      return '已完成';
    }
    if (status === 'cancelled') {
      return '已取消';
    }
    return '需要处理';
  }

  private workflowCanResume(job: WorkflowJob): boolean {
    return job.status === 'ready' || job.status === 'paused' ||
      (job.status === 'failed' && job.failure !== undefined && job.failure.recoverable);
  }

  private workflowCanCancel(status: string): boolean {
    return status === 'queued' || status === 'validating' || status === 'ready' || status === 'running' ||
      status === 'paused' || status === 'pause-requested';
  }

  private refreshBatchExportQueues(): void {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    try {
      this.batchExportQueues = BatchExportService.listQueues(hostContext);
    } catch (error) {
      this.batchExportMessage = BatchExportService.formatError(error as Error);
    }
  }

  private openBatchExport(): void {
    if (!this.presentGateDecision(FeatureGateService.batchExport(this.remoteAccessState))) {
      return;
    }
    this.refreshProjectLibrary();
    this.refreshBatchExportQueues();
    this.batchExportMessage = '';
    const selected: string[] = [];
    const currentId = this.editorSession.document.projectId;
    for (let index = 0; index < this.projectSummaries.length; index += 1) {
      if (this.projectSummaries[index].projectId === currentId) {
        selected.push(currentId);
        break;
      }
    }
    this.batchExportSelectedProjectIds = selected;
    this.showBatchExportDialog = true;
  }

  private batchProjectSelected(projectId: string): boolean {
    return this.batchExportSelectedProjectIds.indexOf(projectId) >= 0;
  }

  private toggleBatchProject(projectId: string): void {
    const selected: string[] = [];
    let removed = false;
    for (let index = 0; index < this.batchExportSelectedProjectIds.length; index += 1) {
      if (this.batchExportSelectedProjectIds[index] === projectId) {
        removed = true;
      } else {
        selected.push(this.batchExportSelectedProjectIds[index]);
      }
    }
    if (!removed) {
      if (selected.length >= 100) {
        this.batchExportMessage = '一次最多导出 100 个项目';
        return;
      }
      selected.push(projectId);
    }
    this.batchExportSelectedProjectIds = selected;
  }

  private selectedBatchProjects(): ProjectMetadata[] {
    const selected: ProjectMetadata[] = [];
    for (let index = 0; index < this.projectSummaries.length; index += 1) {
      if (this.batchProjectSelected(this.projectSummaries[index].projectId)) {
        selected.push(this.projectSummaries[index]);
      }
    }
    return selected;
  }

  private batchRequestedNames(projects: ProjectMetadata[]): string[] {
    const extension = this.batchExportFormat === 'PNG' ? 'png' : this.batchExportFormat === 'TIFF' ? 'tif' : 'jpg';
    const names: string[] = [];
    for (let index = 0; index < projects.length; index += 1) {
      const safe = projects[index].name.trim().replace(/[\\/:*?"<>|]/g, '-').substring(0, 48) || 'Lumen-照片';
      names.push(`${safe}-${index + 1}.${extension}`);
    }
    return names;
  }

  private async startBatchExport(): Promise<void> {
    if (!this.presentGateDecision(FeatureGateService.batchExport(this.remoteAccessState))) {
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined || this.batchExportBusy) {
      return;
    }
    const projects = this.selectedBatchProjects();
    if (projects.length === 0) {
      this.batchExportMessage = '请至少选择一个已保存项目';
      return;
    }
    if (this.editorSession.dirty && this.batchProjectSelected(this.editorSession.document.projectId)) {
      await this.saveSessionToFile(true);
      if (this.editorSession.dirty) {
        this.batchExportMessage = '当前项目尚未成功保存，不能加入批量导出';
        return;
      }
    }
    this.batchExportBusy = true;
    this.batchExportMessage = '请选择批量输出位置';
    try {
      const projectNames: string[] = [];
      const projectIds: string[] = [];
      for (let index = 0; index < projects.length; index += 1) {
        projectNames.push(projects[index].name);
        projectIds.push(projects[index].projectId);
      }
      const destinationUris = await ImportService.pickBatchExportDestinations(
        hostContext, projectNames, this.batchExportFormat
      );
      if (destinationUris === undefined) {
        this.batchExportMessage = '已取消批量导出';
        return;
      }
      const settings: CanvasExportSettings = {
        format: this.batchExportFormat,
        quality: this.batchExportQuality,
        transparentBackground: this.batchExportFormat !== 'JPEG' && this.exportTransparentBackground,
        metadataPolicy: this.exportKeepMetadata ? '保留基础信息' : '移除全部信息',
        colorProfile: this.batchExportFormat === 'TIFF' ? 'sRGB' : this.exportColorProfile,
        outputSharpening: this.exportOutputSharpening
      };
      const queue = BatchExportService.createQueueForProjectIds(
        hostContext,
        projectIds,
        destinationUris,
        settings,
        this.batchRequestedNames(projects)
      );
      this.refreshBatchExportQueues();
      this.batchExportBusy = false;
      await this.runBatchExportQueue(queue.queueId, false);
    } catch (error) {
      this.batchExportMessage = BatchExportService.formatError(error as Error);
    } finally {
      this.batchExportBusy = false;
      this.refreshBatchExportQueues();
    }
  }

  private publishBatchQueueProgress(progress: BatchExportProgressUpdate): void {
    this.batchExportMessage = progress.message;
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    const queue = BatchExportService.loadQueue(hostContext, progress.queueId);
    if (queue === undefined) {
      return;
    }
    const updated: BatchExportQueue[] = [];
    let replaced = false;
    for (let index = 0; index < this.batchExportQueues.length; index += 1) {
      if (this.batchExportQueues[index].queueId === queue.queueId) {
        updated.push(queue);
        replaced = true;
      } else {
        updated.push(this.batchExportQueues[index]);
      }
    }
    if (!replaced) {
      updated.unshift(queue);
    }
    this.batchExportQueues = updated;
  }

  private async runBatchExportQueue(queueId: string, resume: boolean): Promise<void> {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    if (this.batchExportRunningQueueId !== '') {
      this.batchExportMessage = '已有批量队列正在执行，请等待完成或先暂停；同一时间只处理一个队列';
      return;
    }
    this.batchExportRunningQueueId = queueId;
    this.batchExportBusy = true;
    try {
      const finished = resume
        ? await BatchExportService.resumeQueue(hostContext, queueId, (progress: BatchExportProgressUpdate) => {
          this.publishBatchQueueProgress(progress);
        })
        : await BatchExportService.executeQueue(hostContext, queueId, (progress: BatchExportProgressUpdate) => {
          this.publishBatchQueueProgress(progress);
        });
      this.batchExportMessage = finished.progress.message;
    } catch (error) {
      this.batchExportMessage = BatchExportService.formatError(error as Error);
    } finally {
      this.batchExportRunningQueueId = '';
      this.batchExportBusy = false;
      this.refreshBatchExportQueues();
    }
  }

  private pauseBatchExport(queueId: string): void {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    try {
      const queue = BatchExportService.requestPause(hostContext, queueId);
      this.batchExportMessage = `${queue.progress.message}；当前大文件完成后暂停`;
      this.refreshBatchExportQueues();
    } catch (error) {
      this.batchExportMessage = BatchExportService.formatError(error as Error);
    }
  }

  private cancelBatchExport(queueId: string): void {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    try {
      const queue = BatchExportService.requestCancel(hostContext, queueId);
      this.batchExportMessage = `${queue.progress.message}；当前大文件完成后停止`;
      this.refreshBatchExportQueues();
    } catch (error) {
      this.batchExportMessage = BatchExportService.formatError(error as Error);
    }
  }

  private retryBatchExport(queueId: string): void {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined || this.batchExportBusy) {
      return;
    }
    try {
      BatchExportService.retryIncomplete(hostContext, queueId);
      void this.runBatchExportQueue(queueId, false);
    } catch (error) {
      this.batchExportMessage = BatchExportService.formatError(error as Error);
    }
  }

  private deleteBatchExportQueue(queueId: string): void {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined || this.batchExportBusy) {
      return;
    }
    try {
      BatchExportService.deleteQueue(hostContext, queueId);
      this.refreshBatchExportQueues();
      this.batchExportMessage = '批量记录已删除，已生成的照片不会被删除';
    } catch (error) {
      this.batchExportMessage = BatchExportService.formatError(error as Error);
    }
  }

  private batchQueueStatusLabel(status: string): string {
    if (status === 'queued') {
      return '等待开始';
    }
    if (status === 'running' || status === 'pause-requested' || status === 'cancel-requested') {
      return '处理中';
    }
    if (status === 'paused') {
      return '已暂停';
    }
    if (status === 'succeeded') {
      return '已完成';
    }
    if (status === 'cancelled') {
      return '已取消';
    }
    return '有失败项';
  }

  private batchQueueFailures(queue: BatchExportQueue): BatchExportItem[] {
    const failures: BatchExportItem[] = [];
    for (let index = 0; index < queue.items.length; index += 1) {
      if (queue.items[index].status === 'failed') {
        failures.push(queue.items[index]);
      }
    }
    return failures;
  }

  private reportBatchQueueFailures(queue: BatchExportQueue): void {
    const failures = this.batchQueueFailures(queue);
    let description = `批量导出：${failures.length} 项失败`;
    for (let index = 0; index < failures.length; index += 1) {
      const item = failures[index];
      const reason = item.failure === undefined ? '导出未完成' : item.failure.message;
      description += `\n${item.sourceProjectName}：${reason}`;
    }
    this.openIssueFeedback('批量导出失败', description, 'importExport');
  }

  private parseExportDimension(value: string): number | undefined {
    const trimmed = value.trim();
    if (trimmed === '' || trimmed === '0') {
      return undefined;
    }
    const parsed = Number(trimmed);
    if (!Number.isInteger(parsed) || parsed < 1 || parsed > 100_000) {
      throw new Error('导出宽高必须是 1 到 100000 的整数；0 表示沿用原尺寸或按另一边等比计算');
    }
    return parsed;
  }

  private async exportCurrentCanvas(): Promise<void> {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      this.editorStatusMessage = '导出失败：暂时无法访问系统导出服务';
      this.openContextualFailure(
        '成片导出失败',
        `项目：${this.editorSession.document.projectName}\n格式：${this.exportFormat}\n问题：${this.editorStatusMessage}`,
        'importExport'
      );
      return;
    }
    let requestedWidth: number | undefined = undefined;
    let requestedHeight: number | undefined = undefined;
    try {
      requestedWidth = this.parseExportDimension(this.exportWidthText);
      requestedHeight = this.parseExportDimension(this.exportHeightText);
    } catch (error) {
      this.editorStatusMessage = `导出失败：${(error as Error).message}`;
      return;
    }
    const sourceWidth = Math.max(1, this.editorSession.document.width);
    const sourceHeight = Math.max(1, this.editorSession.document.height);
    const gateWidth = requestedWidth ?? (requestedHeight === undefined
      ? sourceWidth : Math.max(1, Math.round(requestedHeight * sourceWidth / sourceHeight)));
    const gateHeight = requestedHeight ?? (requestedWidth === undefined
      ? sourceHeight : Math.max(1, Math.round(requestedWidth * sourceHeight / sourceWidth)));
    if (!this.presentGateDecision(FeatureGateService.exportCanvas(this.remoteAccessState, {
      format: this.exportFormat,
      width: gateWidth,
      height: gateHeight
    }))) {
      return;
    }

    let exportStartedAt = Date.now();
    try {
      const destinationUri = await ImportService.pickExportDestination(
        hostContext,
        this.editorSession.document.projectName,
        this.exportFormat
      );
      if (destinationUri === undefined) {
        this.editorStatusMessage = '已取消导出';
        return;
      }
      const settings: CanvasExportSettings = {
        format: this.exportFormat,
        quality: this.exportQuality,
        width: requestedWidth,
        height: requestedHeight,
        transparentBackground: this.exportFormat !== 'JPEG' && this.exportTransparentBackground,
        metadataPolicy: this.exportKeepMetadata ? '保留基础信息' : '移除全部信息',
        colorProfile: this.exportFormat === 'TIFF' ? 'sRGB' : this.exportColorProfile,
        outputSharpening: this.exportOutputSharpening
      };
      this.isExporting = true;
      exportStartedAt = Date.now();
      const result: CanvasExportResult = await CanvasExportService.renderCanvas(
        this.editorSession,
        destinationUri,
        settings,
        (progress: CanvasExportProgress) => {
          this.editorStatusMessage = progress.message;
        }
      );
      this.editorStatusMessage = `已导出 ${result.format} · ${result.width}×${result.height} · ${result.colorProfile} · ${
        this.formatByteSize(result.bytesWritten)}`;
      this.lastExportPath = result.path;
      this.lastExportFormat = result.format;
      this.exportDeliveryFailed = false;
      this.exportDeliveryMessage = result.containerBitsPerChannel === result.effectiveBitsPerChannel
        ? `${result.effectiveBitsPerChannel} 位/通道 · ${result.colorProfile} · ${this.formatByteSize(result.bytesWritten)}`
        : `${result.containerBitsPerChannel} 位容器 · 当前有效精度 ${result.effectiveBitsPerChannel} 位/通道 · ${
          result.colorProfile} · ${this.formatByteSize(result.bytesWritten)}`;
      this.showExportDeliveryDialog = true;
      const properties: Record<string, AnalyticsPropertyValue> = {};
      properties['format'] = this.analyticsMediaFormat(result.format);
      properties['width'] = result.width;
      properties['height'] = result.height;
      properties['colorProfile'] = result.colorProfile;
      properties['effectiveBits'] = result.effectiveBitsPerChannel;
      properties['stage'] = 'encode';
      properties['durationMs'] = Math.max(0, Date.now() - exportStartedAt);
      this.trackAnalytics('export_success', properties);
    } catch (error) {
      this.editorStatusMessage = CanvasExportService.formatError(error as Error);
      this.openContextualFailure(
        '成片导出失败',
        `项目：${this.editorSession.document.projectName}\n格式：${this.exportFormat}\n尺寸：${gateWidth} × ${gateHeight}\n问题：${this.editorStatusMessage}`,
        'importExport'
      );
      const properties: Record<string, AnalyticsPropertyValue> = {};
      properties['format'] = this.analyticsMediaFormat(this.exportFormat);
      properties['width'] = gateWidth;
      properties['height'] = gateHeight;
      properties['colorProfile'] = this.exportFormat === 'TIFF' ? 'sRGB' : this.exportColorProfile;
      properties['stage'] = 'encode';
      properties['failureCategory'] = this.analyticsFailureCategory(error as Error);
      properties['durationMs'] = Math.max(0, Date.now() - exportStartedAt);
      this.trackAnalytics('export_failed', properties);
    } finally {
      this.isExporting = false;
    }
  }

  private formatByteSize(bytes: number): string {
    if (bytes < 1024 * 1024) {
      return `${(bytes / 1024).toFixed(1)} KB`;
    }
    return `${(bytes / 1024 / 1024).toFixed(1)} MB`;
  }

  private confirmExport(): void {
    if (this.isExporting) {
      return;
    }
    this.showExportDialog = false;
    void this.exportCurrentCanvas();
  }

  private async shareLastExport(): Promise<void> {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined || this.exportDeliveryBusy || this.lastExportPath === '') {
      return;
    }
    this.exportDeliveryBusy = true;
    this.exportDeliveryFailed = false;
    this.exportDeliveryMessage = '正在打开系统分享';
    try {
      const result = await ExportDeliveryService.shareImage(
        hostContext as common.UIAbilityContext,
        this.lastExportPath,
        this.lastExportFormat,
        this.editorSession.document.projectName
      );
      this.exportDeliveryMessage = result.message;
    } catch (error) {
      this.exportDeliveryMessage = (error as Error).message;
      this.exportDeliveryFailed = true;
    } finally {
      this.exportDeliveryBusy = false;
    }
  }

  private async saveLastExportToGallery(): Promise<void> {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined || this.exportDeliveryBusy || this.lastExportPath === '') {
      return;
    }
    this.exportDeliveryBusy = true;
    this.exportDeliveryFailed = false;
    this.exportDeliveryMessage = '正在请求保存到图库';
    try {
      const result = await ExportDeliveryService.saveImageToGallery(
        hostContext as common.UIAbilityContext,
        this.lastExportPath,
        this.lastExportFormat,
        this.editorSession.document.projectName
      );
      this.exportDeliveryMessage = result.message;
    } catch (error) {
      this.exportDeliveryMessage = (error as Error).message;
      this.exportDeliveryFailed = true;
    } finally {
      this.exportDeliveryBusy = false;
    }
  }

  build() {
    Stack() {
      Stack() {
        if (this.currentView === 'editor') {
          this.editorShell()
        } else {
          this.homeShell()
        }
      }
      .id('lumen-feedback-capture')
      .width('100%')
      .height('100%')

      if (this.showNewCanvasDialog) {
        this.newCanvasDialog()
      }

      if (this.showRawDevelopmentDialog) {
        this.rawDevelopmentDialog()
      }

      if (this.showLeaveProjectDialog) {
        this.leaveProjectDialog()
      }

      if (this.pendingDeleteProjectId !== '') {
        this.deleteProjectDialog()
      }

      if (this.selectedWorkflowKind !== '') {
        this.workflowStartDialog()
      }

      if (this.showDeepSpaceInfo) {
        this.deepSpaceInfoDialog()
      }

      if (this.showTemporalCandidateDialog) {
        this.temporalCandidateDialog()
      }

      if (this.showTimelapseReviewDialog) {
        this.timelapseReviewDialog()
      }

      if (this.generalLayerDialogMode !== '') {
        this.generalLayerDialog()
      }

      if (this.showExportDeliveryDialog) {
        this.exportDeliveryDialog()
      }

      if (this.showAdjustmentPresetDialog) {
        this.adjustmentPresetDialog()
      }

      if (this.showLutDialog) {
        this.lutLibraryDialog()
      }

      if (this.showParameterSyncDialog) {
        this.parameterSyncDialog()
      }

      if (this.showSelectionBrushDialog) {
        this.selectionBrushDialog()
      }

      if (this.showLayerMaskDialog) {
        this.layerMaskDialog()
      }

      if (this.showLocalRepairDialog) {
        this.localRepairDialog()
      }

      if (this.showSourceFrameBrushDialog) {
        this.sourceFrameBrushDialog()
      }

      if (this.showBatchExportDialog) {
        this.batchExportDialog()
      }

      if (this.showServiceStatusDialog) {
        this.serviceStatusDialog()
      }

      if (this.showOnboardingGuide) {
        OnboardingGuide({
          isDarkMode: this.isDarkMode,
          onFinish: () => this.completeOnboardingGuide()
        })
      }

      // 失败说明和反馈表单始终位于业务弹层之上，避免从任务/导出现场进入后被原弹层遮住。
      if (this.showContextualFailureDialog) {
        this.contextualFailureDialog()
      }

      if (this.showFeedbackDialog) {
        this.feedbackDialog()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.themeTokens().background)
    .focusable(true)
    .defaultFocus(true)
    .onKeyEvent((event: KeyEvent): boolean => this.handleEditorKeyEvent(event))
    .onAppear(() => {
      this.onFirstAppear();
    })
    .onAreaChange((_oldValue: Area, newValue: Area) => {
      this.viewportWidth = Number(newValue.width);
      this.viewportHeight = Number(newValue.height);
    })
  }

  @Builder
  private appHeader(subtitle: string) {
    Row() {
      Row({ space: LUMEN_METRICS.spaceMd }) {
        Text('Lumen')
          .fontSize(24)
          .fontWeight(FontWeight.Bold)
          .fontStyle(FontStyle.Italic)
          .fontColor(this.themeTokens().textPrimary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })

        Text(subtitle)
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.themeTokens().textTertiary)
          .maxLines(1)
      }

      Blank()

      Text('本地项目')
        .fontSize(LUMEN_METRICS.fontSm)
        .fontColor(this.themeTokens().iconActive)
        .padding({ left: 12, right: 12, top: 7, bottom: 7 })
        .borderRadius(LUMEN_METRICS.radiusSm)
        .backgroundColor(this.themeTokens().panelStrong)
    }
    .width('100%')
    .height(58)
    .padding({ left: LUMEN_METRICS.spaceXl, right: LUMEN_METRICS.spaceXl })
    .backgroundColor(this.themeTokens().topBar)
    .border({ width: { bottom: 1 }, color: this.themeTokens().divider })
  }

  @Builder
  private homeShell() {
    Column() {
      this.appHeader('风光摄影与专业影像编辑')

      Row() {
        this.homeNavigationRail()

        Column({ space: LUMEN_METRICS.spaceLg }) {
          Row() {
            Column({ space: 3 }) {
              Text('全部项目')
                .fontSize(LUMEN_METRICS.fontTitle)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.themeTokens().textPrimary)

              Text(this.importMessage)
                .fontSize(LUMEN_METRICS.fontSm)
                .fontColor(this.themeTokens().textTertiary)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }

            Blank()

            TextInput({ placeholder: '搜索项目', text: this.projectSearchQuery })
              .width(220)
              .height(40)
              .fontSize(LUMEN_METRICS.fontSm)
              .fontColor(this.themeTokens().textPrimary)
              .backgroundColor(this.themeTokens().control)
              .borderRadius(LUMEN_METRICS.radiusMd)
              .onChange((value: string) => {
                this.projectSearchQuery = value;
              })

            this.primaryButton('打开文件', this.activeImportAction === '', () => {
              void this.importFromPrimaryEntry();
            })
          }
          .width('100%')

          Scroll() {
            Column({ space: LUMEN_METRICS.spaceLg }) {
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(this.visibleProjectSummaries(), (project: ProjectMetadata) => {
                  this.homeProjectTile(project)
                }, (project: ProjectMetadata) => project.projectId)
                this.homeActionTile('导入照片或 RAW', 'folder', '系统文件选择器', () => {
                  void this.importFromPrimaryEntry();
                })
                this.homeActionTile('从图库选择', 'plus', '系统照片选择器', () => {
                  void this.importFromPhotoLibrary();
                })
                this.homeActionTile('从剪贴板粘贴', 'copy', '读取本机图片', () => {
                  void this.importFromClipboard();
                })
                this.homeActionTile('新建空白画布', 'plus', '6000 × 4000 · sRGB', () => {
                  this.openNewCanvasDialog();
                })
              }
              .width('100%')

              Row() {
                Column({ space: 3 }) {
                  Text('风光专项')
                    .fontSize(LUMEN_METRICS.fontLg)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.themeTokens().textPrimary)
                  Text(this.workflowStatusMessage === '' ? '选择拍摄目标，自动完成可以省略的步骤。' : this.workflowStatusMessage)
                    .fontSize(LUMEN_METRICS.fontXs)
                    .fontColor(this.workflowStatusMessage === '' ? this.themeTokens().textTertiary : this.themeTokens().iconActive)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .alignItems(HorizontalAlign.Start)
                Blank()
              }
              .width('100%')

              Scroll() {
                Row({ space: 12 }) {
                  ForEach(WORKFLOW_CARDS, (item: WorkflowCardDefinition) => {
                    this.homeWorkflowCard(item)
                  }, (item: WorkflowCardDefinition) => item.kind)
                }
              }
              .width('100%')
              .height(154)
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)

              if (this.workflowJobs.length > 0) {
                Text('处理任务')
                  .fontSize(LUMEN_METRICS.fontLg)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.themeTokens().textPrimary)
                  .width('100%')
                Column({ space: 8 }) {
                  ForEach(this.workflowJobs, (job: WorkflowJob) => {
                    this.homeWorkflowJobRow(job)
                  }, (job: WorkflowJob) => `${job.jobId}-${job.status}-${job.progress.fraction}`)
                }
                .width('100%')
              }
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')
          .layoutWeight(1)
          .scrollBar(BarState.Off)
        }
        .layoutWeight(1)
        .height('100%')
        .padding(LUMEN_METRICS.spaceXl)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private homeNavigationRail() {
    Column({ space: 3 }) {
      this.homeNavItem('layers', '全部项目', true, () => {})
      this.homeNavItem('reset', '最近编辑', false, () => {
        this.openEditor();
      })

      Text('项目操作')
        .fontSize(LUMEN_METRICS.fontXs)
        .fontColor(this.themeTokens().textDisabled)
        .width('100%')
        .margin({ top: 18, bottom: 6 })

      this.homeNavItem('folder', '导入素材', false, () => {
        void this.importFromPrimaryEntry();
      })
      this.homeNavItem('copy', '粘贴图片', false, () => {
        void this.importFromClipboard();
      })
      this.homeNavItem('plus', '新建画布', false, () => {
        this.openNewCanvasDialog();
      })
      this.homeNavItem('export', '批量导出', false, () => {
        this.openBatchExport();
      })

      Blank()

      // 未配置正式服务端时产品按完整本机模式运行，不向演示用户暴露无法完成的账号/购买死路。
      // 配置部署地址后才显示真实服务器权益状态；购买与登录必须由正式账号/IAP 接入提供。
      if (BackendService.isConfigured()) {
        this.homeNavItem('slider', '服务与权益', false, () => {
          this.remoteAccessGateMessage = '';
          this.showServiceStatusDialog = true;
        })
      }
      this.homeNavItem('help', '产品反馈', false, () => {
        this.showFeedbackDialog = true;
      })
    }
    .width(184)
    .height('100%')
    .padding({ left: 10, right: 10, top: 16, bottom: 16 })
    .backgroundColor(this.themeTokens().panel)
    .border({ width: { right: 1 }, color: this.themeTokens().divider })
  }

  @Builder
  private homeNavItem(iconName: string, label: string, active: boolean, action: () => void) {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Row({ space: 12 }) {
        LumenIcon({ name: iconName, iconSize: LUMEN_METRICS.iconSm, color: active ? this.themeTokens().iconActive : this.themeTokens().icon })
        Text(label)
          .fontSize(LUMEN_METRICS.fontMd)
          .fontWeight(active ? FontWeight.Medium : FontWeight.Regular)
          .fontColor(active ? this.themeTokens().iconActive : this.themeTokens().textSecondary)
      }
      .width('100%')
      .height('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .height(48)
    .padding({ left: 12, right: 12 })
    .borderRadius(LUMEN_METRICS.radiusSm)
    .backgroundColor(active ? this.themeTokens().layerRowActive : Color.Transparent)
    .onClick(() => action())
  }

  @Builder
  private homeProjectTile(project: ProjectMetadata) {
    Column() {
      Stack({ alignContent: Alignment.Center }) {
        if (project.coverAssetUri !== '') {
          Image(this.displayImageUri(project.coverAssetUri))
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Cover)
        } else {
          LumenIcon({ name: 'layers', iconSize: 34, color: this.themeTokens().iconActive })
        }

        Text(project.isRaw ? 'RAW' : '项目')
          .fontSize(10)
          .fontColor(this.themeTokens().iconActive)
          .padding({ left: 7, right: 7, top: 3, bottom: 3 })
          .borderRadius(4)
          .backgroundColor(this.themeTokens().overlayBg)
          .position({ x: 10, y: 10 })

        Button('•••')
          .fontSize(16)
          .fontColor(this.themeTokens().textPrimary)
          .width(38)
          .height(34)
          .padding(0)
          .borderRadius(LUMEN_METRICS.radiusSm)
          .backgroundColor(this.themeTokens().overlayBg)
          .position({ x: 200, y: 8 })
          .bindMenu(this.projectMenu(project.projectId), { placement: Placement.BottomRight })
      }
      .width('100%')
      .height(128)
      .backgroundColor(this.themeTokens().panelMuted)

      Column({ space: 4 }) {
        Text(project.name)
          .fontSize(LUMEN_METRICS.fontMd)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.themeTokens().textPrimary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(`${project.layerCount} 个图层 · ${this.formatProjectDate(project.updatedAt)}`)
          .fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.themeTokens().textTertiary)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding(LUMEN_METRICS.spaceMd)
    }
    .width(250)
    .borderRadius(LUMEN_METRICS.radiusMd)
    .backgroundColor(this.themeTokens().panelStrong)
    .border({ width: 1, color: this.themeTokens().divider })
    .clip(true)
    .margin({ right: LUMEN_METRICS.spaceLg, bottom: LUMEN_METRICS.spaceLg })
    .onClick(() => {
      this.openProject(project.projectId);
    })
  }

  @Builder
  private homeActionTile(title: string, iconName: string, detail: string, action: () => void) {
    Column({ space: 10 }) {
      LumenIcon({ name: iconName, iconSize: 30, color: this.themeTokens().iconActive })
      Text(title)
        .fontSize(LUMEN_METRICS.fontMd)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.themeTokens().textPrimary)
      Text(detail)
        .fontSize(LUMEN_METRICS.fontXs)
        .fontColor(this.themeTokens().textTertiary)
        .maxLines(1)
    }
    .width(210)
    .height(186)
    .justifyContent(FlexAlign.Center)
    .borderRadius(LUMEN_METRICS.radiusMd)
    .backgroundColor(this.themeTokens().panel)
    .border({ width: 1, color: this.themeTokens().divider, style: BorderStyle.Dashed })
    .margin({ right: LUMEN_METRICS.spaceLg, bottom: LUMEN_METRICS.spaceLg })
    .onClick(() => action())
  }

  @Builder
  private homeWorkflowCard(item: WorkflowCardDefinition) {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Column({ space: 7 }) {
        Row() {
          LumenIcon({ name: item.icon, iconSize: 24, color: this.themeTokens().iconActive })
          Blank()
          if (item.kind === 'deep-space-info') {
            Text('路线')
              .fontSize(10)
              .fontColor(this.themeTokens().textTertiary)
          }
        }
        .width('100%')

        Text(item.title)
          .width('100%')
          .fontSize(LUMEN_METRICS.fontMd)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.themeTokens().textPrimary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(item.input)
          .width('100%')
          .fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.themeTokens().textTertiary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(item.result)
          .width('100%')
          .fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.themeTokens().textSecondary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
    .width(218)
    .height(140)
    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
    .borderRadius(LUMEN_METRICS.radiusMd)
    .backgroundColor(this.themeTokens().panel)
    .border({ width: 1, color: this.themeTokens().divider })
    .onClick(() => {
      this.selectWorkflow(item.kind);
    })
  }

  private workflowJobTitle(job: WorkflowJob): string {
    try {
      return WorkflowCatalogService.getContract(job.workflowKind).displayName;
    } catch (_error) {
      return '风光任务';
    }
  }

  private openWorkflowProject(job: WorkflowJob): void {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    const task = WorkflowJobService.loadTask(hostContext, job.taskId);
    if (task !== undefined) {
      this.openProject(task.projectId);
    }
  }

  private workflowJobMenu(job: WorkflowJob): MenuElement[] {
    const items: MenuElement[] = [
      { value: '打开项目', action: () => this.openWorkflowProject(job) }
    ];
    const temporalKind = this.temporalCandidateKind(job);
    if (job.status === 'succeeded' && this.hasTemporalCandidateManifest(job)) {
      items.push({ value: `逐项处理${temporalKind}候选`, action: () => {
        this.openTemporalCandidateDialog(job);
      } });
    } else if (job.status === 'succeeded' && temporalKind !== '') {
      // 旧引擎结果没有候选清单；按原素材和配方重算后由当前真实时序分析补齐。
      items.push({ value: `重新分析${temporalKind}候选`, action: () => {
        void this.rerunWorkflow(job);
      } });
    }
    if (this.hasTimelapseReviewManifest(job)) {
      items.push({ value: '检查坏帧与亮度曲线', action: () => {
        this.openTimelapseReviewDialog(job);
      } });
    }
    if (this.workflowCanResume(job)) {
      items.push({ value: job.status === 'paused' ? '继续处理' : '重试任务', action: () => {
        void this.resumeWorkflow(job.jobId);
      } });
    }
    items.push({ value: '按原配方重新处理', action: () => {
      void this.rerunWorkflow(job);
    } });
    items.push({ value: '调整配方后重新计算', action: () => {
      this.editWorkflowRecipe(job);
    } });
    if (job.status === 'succeeded' && this.primaryWorkflowImage(job) !== undefined) {
      items.push({ value: '保存成片', action: () => {
        void this.saveWorkflowImage(job);
      } });
      items.push({ value: '核对并重新加入项目', action: () => {
        void this.retryWorkflowResultDelivery(job);
      } });
    }
    if (job.status === 'succeeded' && this.primaryWorkflowRadiance(job) !== undefined) {
      items.push({ value: '保存 32F HDR', action: () => {
        void this.saveWorkflowRadiance(job);
      } });
    }
    if (job.failure !== undefined) {
      items.push({ value: '查看错误原因', action: () => {
        this.workflowStatusMessage = `处理失败：${job.failure?.message ?? '请检查素材后重试'}`;
      } });
      items.push({ value: '反馈此问题', action: () => {
        const failure = job.failure?.message ?? '处理失败，请检查素材后重试';
        this.openIssueFeedback(
          `${this.workflowJobTitle(job)}处理失败`,
          `任务：${this.workflowJobTitle(job)}\n问题：${failure}`
        );
      } });
    }
    return items;
  }

  private async saveWorkflowImage(job: WorkflowJob): Promise<void> {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined || this.workflowDeliveryBusyJobId !== '') {
      return;
    }
    const output = this.primaryWorkflowImage(job);
    if (job.status !== 'succeeded' || output === undefined) {
      this.workflowStatusMessage = '这个任务没有可保存的 PNG 成片';
      return;
    }
    this.workflowDeliveryBusyJobId = job.jobId;
    this.workflowStatusMessage = '请选择原尺寸 PNG 成片的保存位置';
    try {
      const result = await WorkflowArtifactDeliveryService.pickAndSavePng(
        hostContext as common.UIAbilityContext,
        output.uri,
        `${this.workflowJobTitle(job)}-${job.jobId.slice(-6)}.png`,
        output.sizeBytes
      );
      this.workflowStatusMessage = result.message;
      if (result.status === '失败') {
        this.trackDeliveryFailureCode(job, 'image', result.errorCode);
      }
    } catch (error) {
      this.workflowStatusMessage = `PNG 成片保存失败：${WorkflowJobService.formatError(error as Error)}`;
      this.trackDeliveryFailure(job, 'image', error as Error);
    } finally {
      this.workflowDeliveryBusyJobId = '';
    }
  }

  private async saveWorkflowVideo(job: WorkflowJob): Promise<void> {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined || this.workflowDeliveryBusyJobId !== '') {
      return;
    }
    const output = this.primaryWorkflowVideo(job);
    if (output === undefined) {
      this.workflowStatusMessage = '这个任务没有可保存的视频';
      return;
    }
    this.workflowDeliveryBusyJobId = job.jobId;
    this.workflowStatusMessage = '请选择延时视频的保存位置';
    try {
      const result = await TimelapseVideoDeliveryService.pickAndSave(
        hostContext as common.UIAbilityContext,
        output.uri,
        `${this.workflowJobTitle(job)}-${job.jobId.slice(-6)}.mp4`
      );
      this.workflowStatusMessage = result.message;
    } catch (error) {
      this.workflowStatusMessage = `视频保存失败：${WorkflowJobService.formatError(error as Error)}`;
      this.trackDeliveryFailure(job, 'video', error as Error);
    } finally {
      this.workflowDeliveryBusyJobId = '';
    }
  }

  private async saveWorkflowRadiance(job: WorkflowJob): Promise<void> {
    const hostContext = this.getUIContext().getHostContext();
    const output = this.primaryWorkflowRadiance(job);
    if (hostContext === undefined || output === undefined || this.workflowDeliveryBusyJobId !== '') {
      return;
    }
    this.workflowDeliveryBusyJobId = job.jobId;
    this.workflowStatusMessage = '请选择 32F HDR 合成缓存的保存位置';
    try {
      const result = await WorkflowArtifactDeliveryService.pickAndSavePfm(
        hostContext as common.UIAbilityContext,
        output.uri,
        `${this.workflowJobTitle(job)}-${job.jobId.slice(-6)}-32F.pfm`
      );
      this.workflowStatusMessage = result.message;
    } catch (error) {
      const message = (error as Error).message;
      this.workflowStatusMessage = message === '' ? '32F HDR 保存失败' : `32F HDR 保存失败：${message}`;
      this.trackDeliveryFailure(job, 'image', error as Error);
    } finally {
      this.workflowDeliveryBusyJobId = '';
    }
  }

  private async saveWorkflowSequence(job: WorkflowJob): Promise<void> {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined || this.workflowDeliveryBusyJobId !== '') {
      return;
    }
    if (!this.hasWorkflowImageSequence(job)) {
      this.workflowStatusMessage = '这个任务没有可保存的 PNG 序列';
      return;
    }
    this.workflowDeliveryBusyJobId = job.jobId;
    this.workflowStatusMessage = '请选择全部延时帧的保存位置';
    try {
      const result = await TimelapseSequenceDeliveryService.pickAndSave(
        hostContext as common.UIAbilityContext,
        job,
        `${this.workflowJobTitle(job)}-${job.jobId.slice(-6)}`
      );
      this.workflowStatusMessage = result.message;
    } catch (error) {
      this.workflowStatusMessage = `序列保存失败：${WorkflowJobService.formatError(error as Error)}`;
      this.trackDeliveryFailure(job, 'image_sequence', error as Error);
    } finally {
      this.workflowDeliveryBusyJobId = '';
    }
  }

  @Builder
  private homeWorkflowJobRow(job: WorkflowJob) {
    Row({ space: 12 }) {
      Column({ space: 5 }) {
        Row() {
          Text(this.workflowJobTitle(job))
            .fontSize(LUMEN_METRICS.fontSm)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.themeTokens().textPrimary)
          Blank()
          Text(this.workflowStatusLabel(job.status))
            .fontSize(LUMEN_METRICS.fontXs)
            .fontColor(job.status === 'failed' ? this.themeTokens().danger : this.themeTokens().iconActive)
        }
        .width('100%')

        Progress({ value: Math.max(0, Math.min(100, job.progress.fraction * 100)), total: 100, type: ProgressType.Linear })
          .width('100%')
          .height(3)
          .color(job.status === 'failed' ? this.themeTokens().danger : this.themeTokens().accent)

        Text(job.failure === undefined ? job.progress.message : job.failure.message)
          .width('100%')
          .fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.themeTokens().textTertiary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      if (job.status === 'succeeded') {
        if (this.hasTemporalCandidateManifest(job)) {
          Button('检查候选')
            .height(34)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.themeTokens().textPrimary)
            .backgroundColor(this.themeTokens().control)
            .borderRadius(LUMEN_METRICS.radiusSm)
            .onClick(() => this.openTemporalCandidateDialog(job))
        }
        if (this.primaryWorkflowVideo(job) !== undefined) {
          Button(this.workflowDeliveryBusyJobId === job.jobId ? '保存中' : '保存视频')
            .height(34)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.themeTokens().accentText)
            .backgroundColor(this.themeTokens().accent)
            .borderRadius(LUMEN_METRICS.radiusSm)
            .enabled(this.workflowDeliveryBusyJobId === '')
            .onClick(() => {
              void this.saveWorkflowVideo(job);
            })
        } else if (this.hasWorkflowImageSequence(job)) {
          Button(this.workflowDeliveryBusyJobId === job.jobId ? '保存中' : '保存序列')
            .height(34)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.themeTokens().accentText)
            .backgroundColor(this.themeTokens().accent)
            .borderRadius(LUMEN_METRICS.radiusSm)
            .enabled(this.workflowDeliveryBusyJobId === '')
            .onClick(() => {
              void this.saveWorkflowSequence(job);
            })
        } else if (this.primaryWorkflowImage(job) !== undefined) {
          Button(this.workflowDeliveryBusyJobId === job.jobId ? '保存中' : '保存成片')
            .height(34)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.themeTokens().accentText)
            .backgroundColor(this.themeTokens().accent)
            .borderRadius(LUMEN_METRICS.radiusSm)
            .enabled(this.workflowDeliveryBusyJobId === '')
            .onClick(() => {
              void this.saveWorkflowImage(job);
            })
        } else {
          Button('打开')
            .height(34)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.themeTokens().accentText)
            .backgroundColor(this.themeTokens().accent)
            .borderRadius(LUMEN_METRICS.radiusSm)
            .onClick(() => this.openWorkflowProject(job))
        }
        Button('•••')
          .width(34)
          .height(34)
          .padding(0)
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.themeTokens().textSecondary)
          .backgroundColor(this.themeTokens().control)
          .borderRadius(LUMEN_METRICS.radiusSm)
          .bindMenu(this.workflowJobMenu(job), { placement: Placement.BottomRight })
      } else if (this.workflowCanResume(job)) {
        Button('继续')
          .height(34)
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.themeTokens().textPrimary)
          .backgroundColor(this.themeTokens().control)
          .borderRadius(LUMEN_METRICS.radiusSm)
          .onClick(() => {
            void this.resumeWorkflow(job.jobId);
          })
      }
      if (job.status === 'running') {
        Button('暂停')
          .height(34)
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.themeTokens().textPrimary)
          .backgroundColor(this.themeTokens().control)
          .borderRadius(LUMEN_METRICS.radiusSm)
          .onClick(() => this.pauseWorkflow(job.jobId))
      }
      if (this.workflowCanCancel(job.status)) {
        Button('停止')
          .height(34)
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.themeTokens().danger)
          .backgroundColor(this.themeTokens().control)
          .borderRadius(LUMEN_METRICS.radiusSm)
          .onClick(() => this.cancelWorkflow(job.jobId))
      }
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 10, bottom: 10 })
    .borderRadius(LUMEN_METRICS.radiusMd)
    .backgroundColor(this.themeTokens().panel)
    .border({ width: 1, color: this.themeTokens().divider })
  }

  @Builder
  private temporalCandidateDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.themeTokens().shadow)
        .onClick(() => {
          if (!this.temporalCandidateBusy) {
            this.resetTemporalCandidateDialog();
          }
        })

      Column() {
        Row() {
          Column({ space: 4 }) {
            Text(this.temporalCandidateManifest?.workflowKind === 'milky-way-star-reduction'
              ? '星空轨迹候选' : '运动区域候选')
              .fontSize(LUMEN_METRICS.fontXl)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.themeTokens().textPrimary)
            Text('逐项选择后会建立独立新版本；原任务、原结果和来源素材保持不变。')
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.themeTokens().textTertiary)
              .maxLines(2)
          }
          .alignItems(HorizontalAlign.Start)
          Blank()
          this.ghostButton(this.temporalCandidateBusy ? '处理中' : '关闭', () => {
            if (!this.temporalCandidateBusy) {
              this.resetTemporalCandidateDialog();
            }
          })
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 16, bottom: 14 })
        .border({ width: { bottom: 1 }, color: this.themeTokens().divider })

        Scroll() {
          Column({ space: 14 }) {
            if (this.temporalCandidateBaseUri !== '' && this.temporalCandidateOverlayUri !== '') {
              Stack({ alignContent: Alignment.Center }) {
                Image(this.displayImageUri(this.temporalCandidateBaseUri))
                  .width('100%')
                  .height(220)
                  .objectFit(ImageFit.Contain)
                Image(this.displayImageUri(this.temporalCandidateOverlayUri))
                  .width('100%')
                  .height(220)
                  .objectFit(ImageFit.Contain)
                  .opacity(0.82)
              }
              .width('100%')
              .height(220)
              .borderRadius(12)
              .backgroundColor('#111418')
              .clip(true)
              .border({ width: 1, color: this.themeTokens().borderStrong })
            }

            if (this.temporalCandidateManifest !== undefined) {
              Text(this.temporalCandidateManifest!.analysisNote)
                .width('100%')
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.themeTokens().textTertiary)
                .maxLines(3)
            }

            if (this.temporalCandidateDraft.length === 0) {
              Column({ space: 8 }) {
                LumenIcon({ name: 'mask', iconSize: 28, color: this.themeTokens().icon })
                Text('没有需要逐项处理的候选')
                  .fontSize(LUMEN_METRICS.fontMd)
                  .fontColor(this.themeTokens().textSecondary)
                Text('当前序列没有达到灵敏度阈值的候选；可返回调整灵敏度后重新分析。')
                  .fontSize(LUMEN_METRICS.fontXs)
                  .fontColor(this.themeTokens().textTertiary)
              }
              .width('100%')
              .padding(28)
              .borderRadius(12)
              .backgroundColor(this.themeTokens().panelMuted)
            } else {
              Column({ space: 8 }) {
                ForEach(this.temporalCandidateDraft, (item: TemporalCandidateManifestItem, index: number) => {
                  Column({ space: 8 }) {
                    Row() {
                      Column({ space: 3 }) {
                        Text(item.label)
                          .fontSize(LUMEN_METRICS.fontSm)
                          .fontWeight(FontWeight.Medium)
                          .fontColor(this.themeTokens().textPrimary)
                        Text(`来源帧 ${item.sourceFrameIndex + 1} · 置信度 ${Math.round(item.confidence * 100)}% · ` +
                          `范围 ${Math.round(item.normalizedBounds.width * 100)}% × ` +
                          `${Math.round(item.normalizedBounds.height * 100)}%`)
                          .fontSize(LUMEN_METRICS.fontXs)
                          .fontColor(this.themeTokens().textTertiary)
                          .maxLines(1)
                      }
                      .layoutWeight(1)
                      .alignItems(HorizontalAlign.Start)
                      Text(`${index + 1} / ${this.temporalCandidateDraft.length}`)
                        .fontSize(10)
                        .fontColor(this.themeTokens().textDisabled)
                    }
                    .width('100%')

                    Row({ space: 8 }) {
                      this.workflowChoiceButton('删除', item.decision === 'delete', () => {
                        this.setTemporalCandidateDecision(item.candidateId, 'delete');
                      })
                      this.workflowChoiceButton('保留', item.decision === 'keep', () => {
                        this.setTemporalCandidateDecision(item.candidateId, 'keep');
                      })
                      if (this.temporalCandidateManifest?.workflowKind === 'milky-way-star-reduction') {
                        this.workflowChoiceButton('单独输出', item.decision === 'separate-output', () => {
                          this.setTemporalCandidateDecision(item.candidateId, 'separate-output');
                        })
                      }
                    }
                    .width('100%')
                  }
                  .width('100%')
                  .padding(12)
                  .borderRadius(10)
                  .backgroundColor(this.themeTokens().panelMuted)
                  .border({ width: 1, color: this.themeTokens().divider })
                }, (item: TemporalCandidateManifestItem) => `${item.candidateId}-${item.decision}`)
              }
              .width('100%')
            }

            if (this.temporalCandidateMessage !== '') {
              Text(this.temporalCandidateMessage)
                .width('100%')
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.temporalCandidateMessage.includes('失败') ||
                  this.temporalCandidateMessage.includes('无法')
                  ? this.themeTokens().danger : this.themeTokens().textSecondary)
                .maxLines(3)
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding(20)
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Auto)

        Row({ space: LUMEN_METRICS.spaceSm }) {
          Text(this.temporalCandidateManifest?.workflowKind === 'milky-way-star-reduction'
            ? '删除：主结果去除 · 保留：来源帧覆盖 · 单独输出：透明 PNG'
            : '删除：多帧中值背景 · 保留：候选主导来源帧')
            .fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.themeTokens().textTertiary)
            .layoutWeight(1)
            .maxLines(2)
          this.primaryButton(
            this.temporalCandidateBusy ? '正在建立新版本' : '应用并重新处理',
            !this.temporalCandidateBusy && this.temporalCandidateDraft.length > 0,
            () => {
              void this.applyTemporalCandidateDecisions();
            }
          )
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 12, bottom: 14 })
        .border({ width: { top: 1 }, color: this.themeTokens().divider })
      }
      .width(this.responsiveModalWidth(900, 48))
      .height(this.responsiveModalHeight(640, 32))
      .borderRadius(14)
      .backgroundColor(this.themeTokens().panelElevated)
      .border({ width: 1, color: this.themeTokens().borderStrong })
      .clip(true)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private timelapseReviewDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.themeTokens().shadow)
        .onClick(() => {
          if (!this.timelapseReviewBusy) this.resetTimelapseReviewDialog();
        })

      Column() {
        Row() {
          Column({ space: 4 }) {
            Text('延时序列检查')
              .fontSize(LUMEN_METRICS.fontXl)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.themeTokens().textPrimary)
            Text('亮度、清晰度和配准判断均来自本次序列；逐帧改选会建立新版本。')
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.themeTokens().textTertiary)
              .maxLines(2)
          }
          .alignItems(HorizontalAlign.Start)
          Blank()
          this.ghostButton(this.timelapseReviewBusy ? '处理中' : '关闭', () => {
            if (!this.timelapseReviewBusy) this.resetTimelapseReviewDialog();
          })
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 16, bottom: 14 })
        .border({ width: { bottom: 1 }, color: this.themeTokens().divider })

        Scroll() {
          Column({ space: 14 }) {
            if (this.timelapseReviewManifest !== undefined) {
              Row({ space: 16 }) {
                Column({ space: 3 }) {
                  Text(`${this.timelapseReviewIncludedCount()} / ${this.timelapseReviewManifest!.sourceFrameCount}`)
                    .fontSize(LUMEN_METRICS.fontLg)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.themeTokens().textPrimary)
                  Text('当前输出帧')
                    .fontSize(LUMEN_METRICS.fontXs)
                    .fontColor(this.themeTokens().textTertiary)
                }
                .alignItems(HorizontalAlign.Start)
                Column({ space: 3 }) {
                  Text(`${this.timelapseReviewManifest!.framesPerSecond} fps`)
                    .fontSize(LUMEN_METRICS.fontLg)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.themeTokens().textPrimary)
                  Text(`${this.timelapseReviewManifest!.width} × ${this.timelapseReviewManifest!.height}`)
                    .fontSize(LUMEN_METRICS.fontXs)
                    .fontColor(this.themeTokens().textTertiary)
                }
                .alignItems(HorizontalAlign.Start)
                Column({ space: 3 }) {
                  Text(`${Math.round(this.timelapseReviewManifest!.safeCrop.retainedAreaRatio * 100)}%`)
                    .fontSize(LUMEN_METRICS.fontLg)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.themeTokens().textPrimary)
                  Text('稳定安全裁切面积')
                    .fontSize(LUMEN_METRICS.fontXs)
                    .fontColor(this.themeTokens().textTertiary)
                }
                .alignItems(HorizontalAlign.Start)
              }
              .width('100%')
              .padding(14)
              .borderRadius(12)
              .backgroundColor(this.themeTokens().panelMuted)

              Column({ space: 8 }) {
                Row() {
                  Text('亮度趋势')
                    .fontSize(LUMEN_METRICS.fontSm)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.themeTokens().textPrimary)
                  Blank()
                  Text('灰：实测 · 蓝：稳健趋势')
                    .fontSize(LUMEN_METRICS.fontXs)
                    .fontColor(this.themeTokens().textTertiary)
                }
                .width('100%')
                Scroll() {
                  Row({ space: 3 }) {
                    ForEach(this.timelapseBrightnessPreviewPoints(),
                      (point: TimelapseReviewBrightnessPoint) => {
                        Stack({ alignContent: Alignment.Bottom }) {
                          Column()
                            .width(7)
                            .height(this.timelapseBrightnessBarHeight(point, false))
                            .borderRadius(3)
                            .backgroundColor(this.themeTokens().borderStrong)
                          Column()
                            .width(3)
                            .height(this.timelapseBrightnessBarHeight(point, true))
                            .borderRadius(2)
                            .backgroundColor(this.themeTokens().accent)
                        }
                        .width(8)
                        .height(62)
                      },
                      (point: TimelapseReviewBrightnessPoint) => `${point.assetId}-${point.sourceIndex}`)
                  }
                  .height(64)
                  .alignItems(VerticalAlign.Bottom)
                }
                .width('100%')
                .scrollable(ScrollDirection.Horizontal)
                .scrollBar(BarState.Off)
              }
              .width('100%')
              .padding(14)
              .borderRadius(12)
              .backgroundColor(this.themeTokens().panelMuted)
            }

            Column({ space: 8 }) {
              ForEach(this.timelapseReviewDraft, (frame: TimelapseReviewFrame) => {
                Row({ space: 12 }) {
                  Column({ space: 3 }) {
                    Row({ space: 7 }) {
                      Text(`${frame.sourceIndex}. ${frame.sourceName}`)
                        .fontSize(LUMEN_METRICS.fontSm)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(this.themeTokens().textPrimary)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      if (frame.badFrame) {
                        Text('需检查')
                          .fontSize(10)
                          .fontColor(this.themeTokens().danger)
                          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                          .borderRadius(6)
                          .backgroundColor(this.themeTokens().dangerBg)
                      }
                    }
                    .width('100%')
                    Text(`${this.timelapseFrameReasonLabel(frame)} · 曝光偏差 ${frame.exposureDeltaEv.toFixed(2)} EV · ` +
                      `清晰度 ${Math.round(frame.relativeSharpness * 100)}% · ` +
                      `配准 ${Math.round(frame.alignmentConfidence * 100)}%`)
                      .fontSize(LUMEN_METRICS.fontXs)
                      .fontColor(this.themeTokens().textTertiary)
                      .maxLines(2)
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)
                  Row({ space: 7 }) {
                    this.workflowChoiceButton('输出', frame.included, () => {
                      this.setTimelapseFrameIncluded(frame.assetId, true);
                    })
                    this.workflowChoiceButton('剔除', !frame.included, () => {
                      this.setTimelapseFrameIncluded(frame.assetId, false);
                    })
                  }
                }
                .width('100%')
                .padding(12)
                .borderRadius(10)
                .backgroundColor(this.themeTokens().panelMuted)
                .border({ width: 1, color: frame.badFrame
                  ? this.themeTokens().borderStrong : this.themeTokens().divider })
              }, (frame: TimelapseReviewFrame) => `${frame.assetId}-${frame.included}`)
            }
            .width('100%')

            if (this.timelapseReviewMessage !== '') {
              Text(this.timelapseReviewMessage)
                .width('100%')
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.timelapseReviewMessage.includes('失败') ||
                  this.timelapseReviewMessage.includes('至少')
                  ? this.themeTokens().danger : this.themeTokens().textSecondary)
                .maxLines(3)
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding(20)
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Auto)

        Row({ space: LUMEN_METRICS.spaceSm }) {
          Text(`当前保留 ${this.timelapseReviewIncludedCount()} 帧；原任务、原视频/序列和分析清单不会被覆盖。`)
            .fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.themeTokens().textTertiary)
            .layoutWeight(1)
            .maxLines(2)
          this.primaryButton(
            this.timelapseReviewBusy ? '正在建立新版本' : '应用并重新渲染',
            !this.timelapseReviewBusy && this.timelapseReviewIncludedCount() >= 2,
            () => { void this.applyTimelapseFrameDecisions(); }
          )
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 12, bottom: 14 })
        .border({ width: { top: 1 }, color: this.themeTokens().divider })
      }
      .width(this.responsiveModalWidth(980, 48))
      .height(this.responsiveModalHeight(720, 32))
      .borderRadius(14)
      .backgroundColor(this.themeTokens().panelElevated)
      .border({ width: 1, color: this.themeTokens().borderStrong })
      .clip(true)
    }
    .width('100%')
    .height('100%')
  }

  // 通用强调按钮：实心强调色，用于主操作。
  @Builder
  private primaryButton(label: string, enabled: boolean, action: () => void) {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Text(label)
        .fontSize(LUMEN_METRICS.fontMd)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.themeTokens().accentText)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: 176 })
    }
      .enabled(enabled)
      .backgroundColor(this.themeTokens().accent)
      .height(40)
      .padding({ left: LUMEN_METRICS.spaceLg, right: LUMEN_METRICS.spaceLg })
      .borderRadius(LUMEN_METRICS.radiusMd)
      .constraintSize({ maxWidth: 220 })
      .onClick(() => action())
  }

  // 通用次级按钮：浅底，用于辅助操作。
  @Builder
  private ghostButton(label: string, action: () => void) {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Text(label)
        .fontSize(LUMEN_METRICS.fontMd)
        .fontColor(this.themeTokens().textPrimary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: 156 })
    }
      .backgroundColor(this.themeTokens().control)
      .height(40)
      .padding({ left: LUMEN_METRICS.spaceLg, right: LUMEN_METRICS.spaceLg })
      .borderRadius(LUMEN_METRICS.radiusMd)
      .constraintSize({ maxWidth: 200 })
      .onClick(() => action())
  }

  // 通用图标按钮：透明底图标，用于工具栏操作行。
  @Builder
  private iconButton(iconName: string, action: () => void, enabled: boolean) {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      LumenIcon({ name: iconName, iconSize: LUMEN_METRICS.iconMd, color: enabled ? this.themeTokens().icon : this.themeTokens().textDisabled })
    }
    .enabled(enabled)
    .width(44)
    .height(44)
    .borderRadius(LUMEN_METRICS.radiusSm)
    .backgroundColor(Color.Transparent)
    .onClick(() => action())
  }

  // 顶部栏操作统一使用图标和文字，避免仅靠小图标造成含义不清与视觉基线错位。
  @Builder
  private toolbarActionButton(iconName: string, label: string, primary: boolean, action: () => void) {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Row({ space: 7 }) {
        LumenIcon({
          name: iconName,
          iconSize: 22,
          color: primary ? this.themeTokens().accentText : this.themeTokens().icon
        })
        Text(label)
          .fontSize(LUMEN_METRICS.fontMd)
          .fontWeight(FontWeight.Medium)
          .fontColor(primary ? this.themeTokens().accentText : this.themeTokens().textPrimary)
      }
      .alignItems(VerticalAlign.Center)
    }
    .height(44)
    .padding({ left: 14, right: 14 })
    .borderRadius(LUMEN_METRICS.radiusSm)
    .backgroundColor(primary ? this.themeTokens().accent : this.themeTokens().control)
    .onClick(() => action())
  }

  @Builder
  private editorShell() {
    // 横屏沉浸式编辑：画布铺满窗口，顶部栏默认隐藏，检查器固定从右上向下展开。
    Stack({ alignContent: Alignment.TopStart }) {
      this.editorCanvasPanel()

      if (this.editorChromeVisible) {
        this.editorTopBar()
      } else {
        Button({ type: ButtonType.Normal, stateEffect: false }) {
          Column() {
            Row()
              .width(112)
              .height(4)
              .borderRadius(2)
              .backgroundColor(this.themeTokens().textSecondary)
              .opacity(0.55)
          }
          .width('100%')
          .height('100%')
          .alignItems(HorizontalAlign.Center)
          .justifyContent(FlexAlign.Start)
          .padding({ top: 7 })
        }
        .width('100%')
        .height(52)
        .backgroundColor(Color.Transparent)
        .position({ x: 0, y: 0 })
        .onClick(() => {
          this.editorChromeVisible = true;
        })
        .gesture(
          PanGesture({ fingers: 1, direction: PanDirection.Vertical })
            .onActionEnd((event: GestureEvent) => {
              if (event.offsetY > 12) {
                this.editorChromeVisible = true;
              }
            })
        )
      }

      if (this.editorInspectorVisible) {
        this.editorFloatingInspector()
      }

      this.editorBottomDock()

      if (this.editorChromeVisible || this.desktopInputHintVisible) {
        this.editorFloatingStatus()
      }

      if (this.showExportDialog) {
        this.editorExportDialog()
      }

      if (this.showCommandPalette) {
        this.editorCommandPalette()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.themeTokens().canvas)
  }

  private commandMatches(label: string, keywords: string): boolean {
    const query = this.commandSearchQuery.trim().toLowerCase();
    return query === '' || label.toLowerCase().indexOf(query) >= 0 || keywords.toLowerCase().indexOf(query) >= 0;
  }

  @Builder
  private commandPaletteItem(label: string, shortcut: string, keywords: string, action: () => void) {
    if (this.commandMatches(label, keywords)) {
      Button({ type: ButtonType.Normal, stateEffect: true }) {
        Row() {
          Text(label)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.themeTokens().textPrimary)
          Blank()
          Text(shortcut)
            .fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.themeTokens().textTertiary)
        }
        .width('100%')
      }
      .width('100%')
      .height(40)
      .padding({ left: 12, right: 12 })
      .borderRadius(LUMEN_METRICS.radiusSm)
      .backgroundColor(this.themeTokens().panelMuted)
      .onClick(() => {
        this.showCommandPalette = false;
        this.commandSearchQuery = '';
        action();
      })
    }
  }

  @Builder
  private editorCommandPalette() {
    Stack({ alignContent: Alignment.Top }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.themeTokens().shadow)
        .onClick(() => {
          this.showCommandPalette = false;
          this.commandSearchQuery = '';
        })

      Column({ space: 8 }) {
        Row({ space: 8 }) {
          LumenIcon({ name: 'spot', iconSize: 18, color: this.themeTokens().icon })
          TextInput({ placeholder: '搜索操作或风光专项', text: this.commandSearchQuery })
            .layoutWeight(1)
            .height(40)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.themeTokens().textPrimary)
            .backgroundColor(Color.Transparent)
            .defaultFocus(true)
            .onChange((value: string) => {
              this.commandSearchQuery = value;
            })
        }
        .width('100%')
        .padding({ left: 12, right: 12 })
        .borderRadius(LUMEN_METRICS.radiusSm)
        .backgroundColor(this.themeTokens().control)

        Scroll() {
          Column({ space: 6 }) {
            this.commandPaletteItem('导入素材', 'Ctrl/⌘ O', '打开 图片 raw 文件', () => {
              void this.importFromPrimaryEntry();
            })
            this.commandPaletteItem('保存项目', 'Ctrl/⌘ S', '保存 工程', () => {
              void this.saveSessionToFile();
            })
            this.commandPaletteItem('导出成品', 'Ctrl/⌘ E', '导出 jpeg png tiff', () => {
              this.showExportDialog = true;
            })
            this.commandPaletteItem('适合画布', 'Ctrl/⌘ 0', '缩放 重置', () => this.resetEditorCanvas())
            this.commandPaletteItem(this.editorInspectorVisible ? '隐藏检查器' : '显示检查器', 'Tab',
              '侧栏 面板', () => {
                this.editorInspectorVisible = !this.editorInspectorVisible;
              })
            this.commandPaletteItem('新建像素图层', '', '图层 空白', () => {
              void this.createBlankLayer();
            })
            this.commandPaletteItem('HDR / 曝光融合', '', '风光 包围曝光', () => this.selectWorkflow('hdr'))
            this.commandPaletteItem('全景拼接', '', '风光 panorama', () => this.selectWorkflow('panorama'))
            this.commandPaletteItem('银河堆栈与缩星', '', '星空 星野', () => this.selectWorkflow('milky-way-star-reduction'))
            this.commandPaletteItem('延时摄影', '', '去闪 稳定 视频', () => this.selectWorkflow('timelapse'))
          }
          .width('100%')
        }
        .width('100%')
        .height(360)
        .scrollBar(BarState.Auto)

        Text('Ctrl/⌘ K 关闭')
          .fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.themeTokens().textTertiary)
          .width('100%')
          .textAlign(TextAlign.Center)
      }
      .width(this.responsiveModalWidth(480))
      .padding(12)
      .margin({ top: 72 })
      .borderRadius(14)
      .backgroundColor(this.themeTokens().panelElevated)
      .border({ width: 1, color: this.themeTokens().border })
      .shadow({ radius: 12, color: this.themeTokens().shadow, offsetX: 0, offsetY: 5 })
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private editorFloatingInspector() {
    Column() {
      this.editorSidePanel()
    }
    .width(this.inspectorWidth())
    .height(Math.max(420, this.viewportHeight - (this.editorChromeVisible ? 88 : 40)))
    .borderRadius(14)
    .backgroundColor(this.themeTokens().panelElevated)
    .border({ width: 1, color: this.themeTokens().border })
    .shadow({ radius: 10, color: this.themeTokens().shadow, offsetX: 0, offsetY: 4 })
    .clip(true)
    .position({ x: Math.max(12, this.viewportWidth - this.inspectorWidth() - 12), y: this.editorChromeVisible ? 72 : 12 })
    .gesture(
      PanGesture({ fingers: 1, direction: PanDirection.Horizontal })
        .onActionEnd((event: GestureEvent) => {
          if (event.offsetX > 54) {
            this.editorInspectorVisible = false;
          }
        })
    )
  }

  @Builder
  private editorBottomDock() {
    Column({ space: 8 }) {
      if (this.editorDockExpanded) {
        Scroll() {
          Row({ space: 8 }) {
            if (this.editorDockGroup === 'specialty') {
              this.dockAction('slider', 'HDR', () => this.selectWorkflow('hdr'))
              this.dockAction('layers', '景深', () => this.selectWorkflow('focus-stack'))
              this.dockAction('copy', '堆栈', () => this.selectWorkflow('stack'))
              this.dockAction('move', '全景', () => this.selectWorkflow('panorama'))
              this.dockAction('magic', '缩星', () => this.selectWorkflow('milky-way-star-reduction'))
              this.dockAction('redo', '延时', () => this.selectWorkflow('timelapse'))
            } else if (this.editorDockGroup === 'color') {
              this.dockAction('slider', '光线与色彩', () => this.activateEditorAdjustmentSection('tone'))
              this.dockAction('magic', '风光光效', () => this.activateEditorAdjustmentSection('effects'))
              this.dockAction('layers', '3D LUT', () => this.openLutLibrary())
              this.dockAction('copy', '同步本组', () => this.openParameterSync())
              if (this.hasRawSourceForDevelopment()) {
                this.dockAction('layers', 'RAW 显影', () => this.openRawDevelopmentDialog())
              }
            } else if (this.editorDockGroup === 'local') {
              this.dockAction('mask', '选区与画笔', () => {
                void this.openSelectionBrushEditor('rectangle');
              })
              this.dockAction('heal', '修复', () => {
                void this.openLocalRepairEditor('heal');
              })
              this.dockAction('stamp', '克隆', () => {
                void this.openLocalRepairEditor('clone');
              })
              this.dockAction('pen', '蒙版画笔', () => {
                void this.openLayerMaskEditor();
              })
              this.dockAction('mask', '线性渐变', () => {
                void this.createLinearLayerMask();
              })
              this.dockAction('spot', '径向渐变', () => {
                void this.createRadialLayerMask();
              })
              if (this.selectedLayerSupportsPixelRangeMask()) {
                this.dockAction('magic', '天空蒙版', () => {
                  void this.createSemanticLayerMask('sky');
                })
                this.dockAction('layers', '地景蒙版', () => {
                  void this.createSemanticLayerMask('ground');
                })
                this.dockAction('spot', '星点蒙版', () => {
                  void this.createSemanticLayerMask('stars');
                })
              }
              this.dockAction('slider', '亮度范围', () => {
                void this.openLayerMaskEditor();
              })
              if (this.selectedLayerHasMask()) {
                this.dockAction('eye', this.selectedLayerMaskEnabled() ? '停用蒙版' : '启用蒙版', () => {
                  this.toggleSelectedLayerMaskEnabled();
                })
                this.dockAction('reset', '反相', () => this.toggleSelectedLayerMaskInverted())
                this.dockAction('trash', '移除蒙版', () => this.removeSelectedLayerMask())
              }
            } else if (this.editorDockGroup === 'geometry') {
              this.dockAction('crop', '裁剪与变换', () => this.activateEditorAdjustmentSection('geometry'))
              this.dockAction('rotateLeft', '左转 90°', () => this.rotateSelectedLayerBy(-90))
              this.dockAction('rotateRight', '右转 90°', () => this.rotateSelectedLayerBy(90))
              this.dockAction('reset', '适合画布', () => this.resetEditorCanvas())
            } else if (this.editorDockGroup === 'organize') {
              this.dockAction('plus', '空白层', () => {
                void this.createBlankLayer();
              })
              this.dockAction('folder', '图片层', () => {
                void this.importFromPrimaryEntry();
              })
              this.dockAction('copy', '粘贴', () => {
                void this.importFromClipboard();
              })
              this.dockAction('text', '文字', () => this.openTextLayerDialog(false))
              this.dockAction('mask', '形状', () => this.openShapeLayerDialog(false))
              if (this.selectedEditorLayerCount() > 1) {
                this.dockAction('move', '左对齐', () => this.alignEditorSelection('left', '左对齐'))
                this.dockAction('move', '水平居中', () => this.alignEditorSelection('center-horizontal', '水平居中'))
                this.dockAction('move', '右对齐', () => this.alignEditorSelection('right', '右对齐'))
                this.dockAction('move', '顶对齐', () => this.alignEditorSelection('top', '顶部对齐'))
                this.dockAction('move', '垂直居中', () => this.alignEditorSelection('center-vertical', '垂直居中'))
                this.dockAction('move', '底对齐', () => this.alignEditorSelection('bottom', '底部对齐'))
              }
              if (this.selectedEditorLayerCount() > 2) {
                this.dockAction('move', '水平分布', () => this.distributeEditorSelection('horizontal', '水平分布'))
                this.dockAction('move', '垂直分布', () => this.distributeEditorSelection('vertical', '垂直分布'))
              }
              this.dockAction('undo', '撤销', () => this.undo())
              this.dockAction('redo', '重做', () => this.redo())
              this.dockAction('export', '批量导出', () => this.openBatchExport())
            }
          }
          .height(54)
          .padding({ left: 8, right: 8 })
        }
        .width('100%')
        .height(54)
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .borderRadius(16)
        .backgroundColor(this.themeTokens().panelElevated)
        .border({ width: 1, color: this.themeTokens().border })
      }

      Row({ space: 2 }) {
        this.dockGroup('magic', '专项', 'specialty')
        this.dockGroup('slider', '调色', 'color')
        this.dockGroup('mask', '局部', 'local')
        this.dockGroup('crop', '几何', 'geometry')
        this.dockGroup('layers', '组织', 'organize')
        Divider()
          .vertical(true)
          .height(28)
          .color(this.themeTokens().divider)
          .margin({ left: 6, right: 6 })
        this.dockIcon('menu', () => {
          this.editorInspectorVisible = !this.editorInspectorVisible;
        })
      }
      .height(64)
      .width('100%')
      .padding({ left: 8, right: 8 })
      .borderRadius(22)
      .backgroundColor(this.themeTokens().panelElevated)
      .border({ width: 1, color: this.themeTokens().border })
      .shadow({ radius: 8, color: this.themeTokens().shadow, offsetX: 0, offsetY: 4 })
    }
    .width(this.editorDockWidth())
    .alignItems(HorizontalAlign.Center)
    .position({ x: Math.max(12, (this.viewportWidth - this.editorDockWidth()) / 2), y: Math.max(12, this.viewportHeight - (this.editorDockExpanded ? 144 : 80)) })
  }

  @Builder
  private dockGroup(iconName: string, label: string, group: string) {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Column({ space: 2 }) {
        LumenIcon({ name: iconName, iconSize: 21, color: this.editorDockGroup === group ? this.themeTokens().iconActive : this.themeTokens().icon })
        Text(label)
          .fontSize(10)
          .fontColor(this.editorDockGroup === group ? this.themeTokens().iconActive : this.themeTokens().textTertiary)
      }
    }
    .width(66)
    .height(52)
    .borderRadius(16)
    .backgroundColor(this.editorDockGroup === group ? this.themeTokens().layerRowActive : Color.Transparent)
    .onClick(() => {
      const wasActive = this.editorDockGroup === group;
      this.editorDockGroup = group;
      this.editorDockExpanded = wasActive ? !this.editorDockExpanded : true;
      this.editorInspectorVisible = true;
      this.selectEditorPanel(group === 'organize' ? '图层' : '检查器');
    })
  }

  @Builder
  private dockAction(iconName: string, label: string, action: () => void) {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Row({ space: 7 }) {
        LumenIcon({ name: iconName, iconSize: 18, color: this.themeTokens().icon })
        Text(label)
          .fontSize(11)
          .fontColor(this.themeTokens().textPrimary)
      }
    }
    .height(40)
    .padding({ left: 12, right: 12 })
    .borderRadius(12)
    .backgroundColor(this.themeTokens().control)
    .onClick(() => action())
  }

  @Builder
  private dockIcon(iconName: string, action: () => void) {
    Button({ type: ButtonType.Circle, stateEffect: true }) {
      LumenIcon({ name: iconName, iconSize: 22, color: this.themeTokens().icon })
    }
    .width(44)
    .height(44)
    .backgroundColor(Color.Transparent)
    .onClick(() => action())
  }

  @Builder
  private editorFloatingStatus() {
    Text(this.editorStatusMessage)
      .fontSize(11)
      .fontColor(this.themeTokens().textSecondary)
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
      .padding({ left: 12, right: 12, top: 7, bottom: 7 })
      .borderRadius(15)
      .backgroundColor(this.themeTokens().overlayBg)
      .position({ x: 16, y: Math.max(16, this.viewportHeight - 48) })
  }

  @Builder
  private editorTopBar() {
    Row() {
      // 左：返回 + 项目名 + 保存状态。
      Row({ space: LUMEN_METRICS.spaceSm }) {
        this.iconButton('back', () => {
          this.openHome();
        }, true)

        Column({ space: 2 }) {
          Text(this.editorSession.document.projectName === '' ? '未命名项目' : this.editorSession.document.projectName)
            .fontSize(LUMEN_METRICS.fontMd)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.themeTokens().textPrimary)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .constraintSize({ maxWidth: 240 })
          Text(this.editorSession.dirty ? '有未保存修改' : '已保存到本地')
            .fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.editorSession.dirty ? this.themeTokens().warning : this.themeTokens().textTertiary)
        }
        .alignItems(HorizontalAlign.Start)
      }
      .alignItems(VerticalAlign.Center)

      Blank()

      // 中：撤销、缩放和适配窗口归为一个稳定的工具组，避免图标散落在顶栏。
      Row({ space: LUMEN_METRICS.spaceXs }) {
        this.iconButton('undo', () => {
          this.undo();
        }, this.canUndo)
        this.iconButton('redo', () => {
          this.redo();
        }, this.canRedo)
        this.iconButton('minus', () => {
          this.zoomEditorCanvas(-0.1);
        }, true)
        Text(`${Math.round(this.editorSession.viewport.zoom * 100)}%`)
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.themeTokens().textTertiary)
          .width(42)
          .textAlign(TextAlign.Center)
        this.iconButton('plus', () => {
          this.zoomEditorCanvas(0.1);
        }, true)
        this.iconButton('reset', () => {
          this.resetEditorCanvas();
        }, true)
      }
      .height(48)
      .padding({ left: 4, right: 4 })
      .alignItems(VerticalAlign.Center)
      .borderRadius(LUMEN_METRICS.radiusSm)
      .backgroundColor(this.themeTokens().panelMuted)

      Blank()

      // 右：三个文件操作使用相同高度、图标尺寸和文字基线。
      Row({ space: LUMEN_METRICS.spaceSm }) {
        this.toolbarActionButton('folder', '导入', false, () => {
          void this.importFromPrimaryEntry();
        })
        this.toolbarActionButton('save', '保存', false, () => {
          void this.saveSessionToFile();
        })
        this.toolbarActionButton('export', '导出', true, () => {
          this.showExportDialog = true;
        })
        this.iconButton('up', () => {
          this.editorChromeVisible = false;
        }, true)
      }
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .height(LUMEN_METRICS.topBarHeight)
    .padding({ left: LUMEN_METRICS.spaceLg, right: LUMEN_METRICS.spaceLg })
    .alignItems(VerticalAlign.Center)
    .backgroundColor(this.themeTokens().topBar)
    .border({ width: { bottom: 1 }, color: this.themeTokens().divider })
    .gesture(
      PanGesture({ fingers: 1, direction: PanDirection.Vertical })
        .onActionEnd((event: GestureEvent) => {
          if (event.offsetY < -18) {
            this.editorChromeVisible = false;
          }
        })
    )
  }

  @Builder
  private editorCanvasContextMenu() {
    Menu() {
      MenuItem({ content: '适合画布', labelInfo: 'Ctrl + 0' })
        .onClick(() => this.resetEditorCanvas())
      MenuItem({ content: '放大画布', labelInfo: 'Ctrl + +' })
        .onClick(() => this.zoomEditorCanvas(0.1))
      MenuItem({ content: '缩小画布', labelInfo: 'Ctrl + -' })
        .onClick(() => this.zoomEditorCanvas(-0.1))
      MenuItem({
        content: this.editorInspectorVisible ? '隐藏检查器' : '显示检查器',
        labelInfo: 'Tab'
      })
        .onClick(() => {
          this.editorInspectorVisible = !this.editorInspectorVisible;
        })
      MenuItem({
        content: this.editorChromeVisible ? '隐藏顶部栏' : '显示顶部栏',
        labelInfo: 'Ctrl + Shift + F'
      })
        .onClick(() => {
          this.editorChromeVisible = !this.editorChromeVisible;
        })
      if (this.hasSelectedEditorLayer()) {
        MenuItem({ content: '打开所选图层检查器', labelInfo: '双击图层' })
          .onClick(() => this.inspectLayerFromGesture(this.editorSession.selectedLayerId))
        if (this.selectedLayerHasWorkflowRecipe()) {
          MenuItem({ content: '进入手动接管' })
            .onClick(() => {
              void this.prepareSelectedWorkflowManualTakeover();
            })
          MenuItem({ content: '重新打开合成配方' })
            .onClick(() => this.reopenSelectedWorkflowRecipe())
        }
        MenuItem({ content: '复制所选图层', labelInfo: 'Ctrl + D' })
          .onClick(() => this.duplicateLayer(this.editorSession.selectedLayerId))
        MenuItem({ content: '删除所选图层', labelInfo: 'Delete' })
          .enabled(!this.isEditorLayerLocked(this.editorSession.selectedLayerId) &&
            this.editorSession.document.layers.length > 1)
          .onClick(() => this.deleteLayer(this.editorSession.selectedLayerId))
      }
      MenuItem({ content: '滚轮平移 · Ctrl + 滚轮缩放', labelInfo: '空格 + 拖拽平移' })
        .enabled(false)
    }
  }

  @Builder
  private editorCanvasPanel() {
    // 画布工作区只承载画布和手势。旧的顶部浮层会与文档竞争布局，因此不再覆盖画面。
    Stack({ alignContent: Alignment.Center }) {
      this.editorCanvasContent()
    }
    .width('100%')
    .layoutWeight(1)
    .height('100%')
    .backgroundColor(this.themeTokens().canvas)
    .onClick(() => {
      this.editorChromeVisible = !this.editorChromeVisible;
    })
    .onTouch((event: TouchEvent) => {
      this.updatePanInputModeFromEvent(event);
    })
    .onMouse((event: MouseEvent) => {
      this.handleEditorCanvasMouse(event);
    })
    .onAxisEvent((event: AxisEvent) => {
      this.handleEditorCanvasAxis(event);
    })
    .bindContextMenu(this.editorCanvasContextMenu, ResponseType.RightClick)
    .gesture(
      GestureGroup(GestureMode.Parallel,
        PanGesture({ fingers: 2, direction: PanDirection.All })
          .onActionStart((event: GestureEvent) => {
            this.updatePanInputModeFromEvent(event);
            this.resetPanOffsets();
          })
          .onActionUpdate((event: GestureEvent) => {
            // 两指拖动画布；一指拖动始终留给图层直接操作。
            const isStylusPan = this.activePanInputType === 'stylus';
            const deltaX = this.calculatePanStep(event.offsetX - this.editorLastPanOffsetX, isStylusPan);
            const deltaY = this.calculatePanStep(event.offsetY - this.editorLastPanOffsetY, isStylusPan);
            const scaledDeltaX = this.editorSession.viewport.zoom <= 0 ? deltaX : deltaX / this.editorSession.viewport.zoom;
            const scaledDeltaY = this.editorSession.viewport.zoom <= 0 ? deltaY : deltaY / this.editorSession.viewport.zoom;
            this.updateEditorSession(EditorSessionService.updateViewport(this.editorSession, {
              zoom: this.editorSession.viewport.zoom,
              offsetX: this.editorSession.viewport.offsetX + scaledDeltaX,
              offsetY: this.editorSession.viewport.offsetY + scaledDeltaY,
              rotation: this.editorSession.viewport.rotation
            }), false);
            this.editorLastPanOffsetX = event.offsetX;
            this.editorLastPanOffsetY = event.offsetY;
          })
          .onActionEnd(() => {
            this.editorStatusMessage = '画布位置已更新';
            this.resetPanOffsets();
          })
          .onActionCancel(() => {
            this.resetPanOffsets();
          }),
        PinchGesture({ fingers: 2, distance: 5 })
          .onActionStart(() => {
            this.startCanvasPinch();
          })
          .onActionUpdate((event: GestureEvent) => {
            this.updateCanvasPinch(event);
          })
          .onActionEnd(() => {
            this.finishCanvasPinch();
          }),
        TapGesture({ fingers: 1, count: 2 })
          .onAction(() => {
            this.resetEditorCanvas();
          })
      )
    )
  }

  @Builder
  private editorCanvasContent() {
    // 900×600 与默认 6000×4000 文档保持同一宽高比，并尽量铺满目标平板的编辑区。
    // 保留少量工作区边缘用于缩放和平移反馈，避免上一版画布只占中央一小块。
    Stack({ alignContent: Alignment.TopStart }) {
      Stack() {
        if (this.canvasCompositePreviewUri !== '' && !this.previewUnadjustedColor &&
          (!this.canvasCompositePreviewStale || this.sessionHasStructuredLayers(this.editorSession))) {
          Image(this.displayImageUri(this.canvasCompositePreviewUri))
            .width(900)
            .height(600)
            .objectFit(ImageFit.Fill)

          if (this.canvasCompositePreviewStale) {
            Row({ space: 6 }) {
              LoadingProgress()
                .width(13)
                .height(13)
                .color('#FFFFFF')
              Text('正在更新合成')
                .fontSize(10)
                .fontColor('#FFFFFF')
            }
            .padding({ left: 9, right: 9, top: 6, bottom: 6 })
            .borderRadius(10)
            .backgroundColor('#99000000')
            .position({ x: 12, y: 12 })
          }

          // 完整合成预览负责显示像素；透明热区继续保留画布上的点按、拖移、双指缩放与长按。
          ForEach(this.editorVisibleCanvasLayers(), (layer: EditorLayer) => {
            if (layer.type !== '背景') {
              this.renderEditorLayerGestureOverlay(layer)
            }
          }, (layer: EditorLayer) => `hit-${layer.id}-${layer.x}-${layer.y}-${layer.width}-${layer.height}-${layer.scaleX}-${layer.scaleY}-${layer.rotation}`)
        } else if (this.sessionHasStructuredLayers(this.editorSession) && !this.previewUnadjustedColor) {
          Column({ space: 10 }) {
            LoadingProgress()
              .width(28)
              .height(28)
              .color(this.themeTokens().accent)
            Text('正在生成完整合成预览')
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.themeTokens().textSecondary)
          }
          .width(900)
          .height(600)
          .justifyContent(FlexAlign.Center)
        } else {
          ForEach(this.editorVisibleCanvasLayers(), (layer: EditorLayer) => {
            this.renderEditorLayer(layer)
          }, (layer: EditorLayer) => `${layer.id}-${layer.visible}-${layer.opacity}-${layer.x}-${layer.y}-${layer.width}-${layer.height}-${layer.scaleX}-${layer.scaleY}-${layer.rotation}-${layer.exposure}-${layer.temperature}-${layer.tint}-${layer.brightness}-${layer.contrast}-${layer.saturation}-${layer.glow}-${layer.highlightBloom}-${layer.gradientSmoothing}-${layer.cropPercent}-${layer.parentGroupId}`)
        }

        if (!this.editorSession.document.hasImportedAsset) {
          this.renderEmptyCanvasHint()
        }
      }
      .width(900)
      .height(600)
      .backgroundColor(this.themeTokens().canvas)
      .scale({
        x: this.fitCanvasScale() * this.editorSession.viewport.zoom,
        y: this.fitCanvasScale() * this.editorSession.viewport.zoom
      })
      .translate({ x: this.editorSession.viewport.offsetX, y: this.editorSession.viewport.offsetY })
    }
    .width(900)
    .height(600)
  }

  @Builder
  private renderEditorLayerGestureOverlay(layer: EditorLayer) {
    Stack()
      .width(layer.width)
      .height(layer.height)
      // 极低 Alpha 仅用于保证透明像素区域仍可命中，不产生肉眼可见的遮罩。
      .backgroundColor('#01000000')
      .scale({ x: layer.scaleX, y: layer.scaleY })
      .rotate({ x: 0, y: 0, z: 1, angle: layer.rotation })
      .border({
        width: this.isEditorLayerSelected(layer.id) ? 1 : 0,
        color: this.isEditorLayerSelected(layer.id) ? this.themeTokens().selectionStroke : Color.Transparent
      })
      .position({ x: layer.x, y: layer.y })
      .onMouse((event: MouseEvent) => {
        this.selectLayerFromDesktopContext(layer.id, event);
      })
      .onClick(() => {
        this.selectEditorLayer(layer.id);
      })
      .priorityGesture(
        GestureGroup(GestureMode.Parallel,
          PanGesture({ fingers: 1, direction: PanDirection.All })
            .onActionStart((event: GestureEvent) => {
              this.startLayerMove(layer, event);
            })
            .onActionUpdate((event: GestureEvent) => {
              this.updateLayerMove(layer, event);
            })
            .onActionEnd(() => {
              this.finishLayerMove(layer);
            })
            .onActionCancel(() => {
              this.finishLayerMove(layer);
            }),
          PinchGesture({ fingers: 2, distance: 5 })
            .onActionStart(() => {
              this.startLayerPinch(layer);
            })
            .onActionUpdate((event: GestureEvent) => {
              this.updateLayerPinch(layer, event);
            })
            .onActionEnd(() => {
              this.finishLayerPinch(layer);
            }),
          TapGesture({ fingers: 1, count: 2 })
            .onAction(() => {
              this.inspectLayerFromGesture(layer.id);
            }),
          LongPressGesture({ fingers: 1, repeat: false, duration: 420 })
            .onAction(() => {
              this.focusLayerFromLongPress(layer.id);
            })
        )
      )
  }

  @Builder
  private renderEmptyCanvasHint() {
    Column({ space: LUMEN_METRICS.spaceSm }) {
      Text('新建画布')
        .fontSize(LUMEN_METRICS.fontXl)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.themeTokens().textSecondary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      Text(`${this.editorSession.document.width} x ${this.editorSession.document.height} · ${this.editorSession.document.colorProfile}`)
        .fontSize(LUMEN_METRICS.fontMd)
        .fontColor(this.themeTokens().textSecondary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      Text('从“导入”开始，或添加空白图层组织画面。')
        .fontSize(LUMEN_METRICS.fontSm)
        .fontColor(this.themeTokens().textTertiary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .justifyContent(FlexAlign.Center)
    .width('100%')
    .height('100%')
  }

  @Builder
  private renderEditorLayer(layer: EditorLayer) {
    // 背景层只提供文档底色，不应显示选中边框或开发期标签。
    if (layer.type === '背景') {
      Column()
        .width(layer.width)
        .height(layer.height)
        .backgroundColor(layer.color)
        .position({ x: layer.x, y: layer.y })
    } else if (layer.assetUri === '') {
      // 没有素材引用的空白图层只保留透明或纯色内容，不显示开发期标签。
      Stack() {
        if (layer.type !== '空白图层') {
          Text(layer.name)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.themeTokens().accentText)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .padding({ left: 8, right: 8, top: 4, bottom: 4 })
            .backgroundColor(this.themeTokens().selectedTagBg)
            .borderRadius(LUMEN_METRICS.radiusSm)
            .position({ x: 8, y: 8 })
        }

      }
      .width(layer.width)
      .height(layer.height)
      .backgroundColor(layer.color)
      .opacity(layer.opacity)
      .scale({ x: layer.scaleX, y: layer.scaleY })
      .rotate({ x: 0, y: 0, z: 1, angle: layer.rotation })
      .blendMode(this.getLayerBlendModeValue(layer))
      .border({
        width: this.isEditorLayerSelected(layer.id) ? 1 : 0,
        color: this.isEditorLayerSelected(layer.id) ? this.themeTokens().selectionStroke : Color.Transparent
      })
      .position({ x: layer.x, y: layer.y })
      .onMouse((event: MouseEvent) => {
        this.selectLayerFromDesktopContext(layer.id, event);
      })
      .onClick(() => {
        this.selectEditorLayer(layer.id);
      })
      .priorityGesture(
        GestureGroup(GestureMode.Parallel,
          PanGesture({ fingers: 1, direction: PanDirection.All })
            .onActionStart((event: GestureEvent) => {
              this.startLayerMove(layer, event);
            })
            .onActionUpdate((event: GestureEvent) => {
              this.updateLayerMove(layer, event);
            })
            .onActionEnd(() => {
              this.finishLayerMove(layer);
            })
            .onActionCancel(() => {
              this.finishLayerMove(layer);
            }),
          PinchGesture({ fingers: 2, distance: 5 })
            .onActionStart(() => {
              this.startLayerPinch(layer);
            })
            .onActionUpdate((event: GestureEvent) => {
              this.updateLayerPinch(layer, event);
            })
            .onActionEnd(() => {
              this.finishLayerPinch(layer);
            }),
          TapGesture({ fingers: 1, count: 2 })
            .onAction(() => {
              this.inspectLayerFromGesture(layer.id);
            }),
          LongPressGesture({ fingers: 1, repeat: false, duration: 420 })
            .onAction(() => {
              this.focusLayerFromLongPress(layer.id);
            })
        )
      )
    } else {
      Stack({ alignContent: Alignment.TopStart }) {
        Image(this.layerPreviewUri(layer))
          .width(900)
          .height(600)
          .objectFit(ImageFit.Contain)
          .contrast(this.layerContrastFactor(layer))
          .saturate(this.layerSaturationFactor(layer))
          .colorFilter(this.layerColorFilter(layer))
          .position({ x: -(900 - layer.width) / 2, y: -(600 - layer.height) / 2 })

        if (this.layerGlowValue(layer) > 0) {
          Image(this.layerPreviewUri(layer))
            .width(900)
            .height(600)
            .objectFit(ImageFit.Contain)
            .contrast(this.layerContrastFactor(layer))
            .saturate(this.layerSaturationFactor(layer))
            .colorFilter(this.layerColorFilter(layer))
            .blur(1 + this.layerGlowValue(layer) * 0.1)
            .opacity(Math.min(0.42, this.layerGlowValue(layer) / 240))
            .blendMode(BlendMode.SCREEN)
            .position({ x: -(900 - layer.width) / 2, y: -(600 - layer.height) / 2 })
        }
      }
      .width(layer.width)
      .height(layer.height)
      .clip(true)
      .opacity(layer.opacity)
      .scale({ x: layer.scaleX, y: layer.scaleY })
      .rotate({ x: 0, y: 0, z: 1, angle: layer.rotation })
      .blendMode(this.getLayerBlendModeValue(layer))
      .border({
        width: this.isEditorLayerSelected(layer.id) ? 1 : 0,
        color: this.isEditorLayerSelected(layer.id) ? this.themeTokens().selectionStroke : Color.Transparent
      })
      .position({ x: layer.x, y: layer.y })
      .onMouse((event: MouseEvent) => {
        this.selectLayerFromDesktopContext(layer.id, event);
      })
      .onClick(() => {
        this.selectEditorLayer(layer.id);
      })
      .priorityGesture(
        GestureGroup(GestureMode.Parallel,
          PanGesture({ fingers: 1, direction: PanDirection.All })
            .onActionStart((event: GestureEvent) => {
              this.startLayerMove(layer, event);
            })
            .onActionUpdate((event: GestureEvent) => {
              this.updateLayerMove(layer, event);
            })
            .onActionEnd(() => {
              this.finishLayerMove(layer);
            })
            .onActionCancel(() => {
              this.finishLayerMove(layer);
            }),
          PinchGesture({ fingers: 2, distance: 5 })
            .onActionStart(() => {
              this.startLayerPinch(layer);
            })
            .onActionUpdate((event: GestureEvent) => {
              this.updateLayerPinch(layer, event);
            })
            .onActionEnd(() => {
              this.finishLayerPinch(layer);
            }),
          TapGesture({ fingers: 1, count: 2 })
            .onAction(() => {
              this.inspectLayerFromGesture(layer.id);
            }),
          LongPressGesture({ fingers: 1, repeat: false, duration: 420 })
            .onAction(() => {
              this.focusLayerFromLongPress(layer.id);
            })
        )
      )
    }
  }

  // 侧边栏分段 Tab：图标 + 文字，选中态高亮，对标专业编辑器侧栏分段控件。
  @Builder
  private panelTab(label: string, panelName: string) {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Text(label)
        .fontSize(LUMEN_METRICS.fontMd)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.editorSession.activePanel === panelName ? this.themeTokens().iconActive : this.themeTokens().textTertiary)
        .maxLines(1)
    }
    .layoutWeight(1)
    .height(36)
    .margin({ left: 3, right: 3 })
    .borderRadius(12)
    .backgroundColor(this.editorSession.activePanel === panelName ? this.themeTokens().layerRowActive : Color.Transparent)
    .onClick(() => {
      this.selectEditorPanel(panelName);
    })
  }

  @Builder
  private editorSidePanel() {
    Column() {
      Row() {
        this.panelTab('精调', '检查器')
        this.panelTab('图层', '图层')
        this.panelTab('信息', '帮助')
      }
      .width('100%')
      .height(50)
      .padding({ left: 7, right: 7, top: 7, bottom: 7 })
      .border({ width: { bottom: 1 }, color: this.themeTokens().divider })

      // 面板内容区可滚动，避免内容超出面板高度。
      Scroll() {
        Column() {
          if (this.editorSession.activePanel === '检查器') {
            this.editorPropertiesPanel()
          } else if (this.editorSession.activePanel === '帮助') {
            this.helpPanel()
          } else {
            this.editorLayersPanel()
          }
        }
        .width('100%')
        .constraintSize({ minHeight: '100%' })
        .alignItems(HorizontalAlign.Start)
        .justifyContent(FlexAlign.Start)
      }
      .width('100%')
      .layoutWeight(1)
      .align(Alignment.TopStart)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Transparent)
  }

  @Builder
  private feedbackTypeOptions() {
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach(FEEDBACK_TYPE_OPTIONS, (item: FeedbackTypeOption) => {
        Button(item.label)
          .height(32)
          .padding({ left: LUMEN_METRICS.spaceMd, right: LUMEN_METRICS.spaceMd })
          .fontSize(LUMEN_METRICS.fontSm)
          .backgroundColor(this.feedbackType === item.value ? this.themeTokens().controlActive : this.themeTokens().control)
          .fontColor(this.feedbackType === item.value ? this.themeTokens().accentText : this.themeTokens().textPrimary)
          .borderRadius(LUMEN_METRICS.radiusPill)
          .margin({ right: LUMEN_METRICS.spaceXs, bottom: LUMEN_METRICS.spaceXs })
          .onClick(() => {
            this.switchFeedbackType(item.value);
          })
      }, (item: FeedbackTypeOption) => item.value)
    }
    .width('100%')
  }

  private appendLayerDisplayItems(nodes: LayerTreeNode[], depth: number, result: LayerDisplayItem[]): void {
    for (let index = nodes.length - 1; index >= 0; index -= 1) {
      const node = nodes[index];
      const layer = this.editorSession.document.layers[node.layerIndex];
      result.push({ layer, depth });
      if (layer.type === GROUP_LAYER_TYPE && layer.groupCollapsed !== true) {
        this.appendLayerDisplayItems(node.children, depth + 1, result);
      }
    }
  }

  private editorLayerDisplayItems(): LayerDisplayItem[] {
    const hierarchy = buildLayerHierarchy(this.editorSession.document.layers);
    if (!hierarchy.valid) {
      const fallback: LayerDisplayItem[] = [];
      const layers = this.editorSession.document.layers;
      for (let index = layers.length - 1; index >= 0; index -= 1) {
        fallback.push({ layer: layers[index], depth: 0 });
      }
      return fallback;
    }
    const result: LayerDisplayItem[] = [];
    this.appendLayerDisplayItems(hierarchy.roots, 0, result);
    return result;
  }

  private editorLayersForDisplay(): EditorLayer[] {
    const items = this.editorLayerDisplayItems();
    const layers: EditorLayer[] = [];
    for (let index = 0; index < items.length; index += 1) {
      layers.push(items[index].layer);
    }
    return layers;
  }

  private editorLayerDepth(layerId: string): number {
    const items = this.editorLayerDisplayItems();
    for (let index = 0; index < items.length; index += 1) {
      if (items[index].layer.id === layerId) {
        return items[index].depth;
      }
    }
    return 0;
  }

  private editorLayerChildCount(layerId: string): number {
    let count = 0;
    const layers = this.editorSession.document.layers;
    for (let index = 0; index < layers.length; index += 1) {
      if (layers[index].parentGroupId === layerId) {
        count += 1;
      }
    }
    return count;
  }

  private editorLayerSummary(layer: EditorLayer): string {
    if (layer.type === GROUP_LAYER_TYPE) {
      return `${this.editorLayerChildCount(layer.id)} 项 · ${Math.round(layer.opacity * 100)}%`;
    }
    if (layer.type === ADJUSTMENT_LAYER_TYPE) {
      return `作用于下方 · ${Math.round(layer.opacity * 100)}%`;
    }
    return `${layer.clipToBelow === true ? '剪贴 · ' : ''}${Math.round(layer.opacity * 100)}% · ${
      this.getBlendModeLabel(layer.blendMode)}`;
  }

  private editorVisibleCanvasLayers(): EditorLayer[] {
    const hierarchy = buildLayerHierarchy(this.editorSession.document.layers);
    if (!hierarchy.valid) {
      return this.editorSession.document.layers.filter((layer: EditorLayer) => layer.visible);
    }
    const indexes = collectEffectivelyVisibleLayerIndexes(this.editorSession.document.layers, hierarchy);
    const result: EditorLayer[] = [];
    for (let index = 0; index < indexes.length; index += 1) {
      const layer = this.editorSession.document.layers[indexes[index]];
      if (layer.type !== GROUP_LAYER_TYPE && layer.type !== ADJUSTMENT_LAYER_TYPE) {
        result.push(layer);
      }
    }
    return result;
  }

  @Builder
  private editorLayersPanel() {
    Column({ space: LUMEN_METRICS.spaceSm }) {
      Row() {
        Text('图层')
          .fontSize(LUMEN_METRICS.fontLg)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.themeTokens().textPrimary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })

        Blank()

        Text(`${this.editorSession.document.layers.length}`)
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.themeTokens().textTertiary)

        this.iconButton('plus', () => {
          this.layerAddMenuExpanded = !this.layerAddMenuExpanded;
        }, true)
      }
      .width('100%')

      if (this.layerAddMenuExpanded) {
        Flex({ wrap: FlexWrap.Wrap }) {
          Button('像素')
            .height(34)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.themeTokens().textPrimary)
            .backgroundColor(this.themeTokens().control)
            .borderRadius(LUMEN_METRICS.radiusPill)
            .margin({ right: 6, bottom: 6 })
            .onClick(() => {
              void this.createBlankLayer();
              this.layerAddMenuExpanded = false;
            })
          Button('文字')
            .height(34)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.themeTokens().textPrimary)
            .backgroundColor(this.themeTokens().control)
            .borderRadius(LUMEN_METRICS.radiusPill)
            .margin({ right: 6, bottom: 6 })
            .onClick(() => {
              this.openTextLayerDialog();
              this.layerAddMenuExpanded = false;
            })
          Button('形状')
            .height(34)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.themeTokens().textPrimary)
            .backgroundColor(this.themeTokens().control)
            .borderRadius(LUMEN_METRICS.radiusPill)
            .margin({ right: 6, bottom: 6 })
            .onClick(() => {
              this.openShapeLayerDialog();
              this.layerAddMenuExpanded = false;
            })
          Button('调整')
            .height(34)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.themeTokens().textPrimary)
            .backgroundColor(this.themeTokens().control)
            .borderRadius(LUMEN_METRICS.radiusPill)
            .margin({ right: 6, bottom: 6 })
            .onClick(() => {
              this.createAdjustmentLayer();
            })
          Button('图层组')
            .height(34)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.themeTokens().textPrimary)
            .backgroundColor(this.themeTokens().control)
            .borderRadius(LUMEN_METRICS.radiusPill)
            .margin({ right: 6, bottom: 6 })
            .onClick(() => {
              this.createLayerGroup();
            })
        }
        .width('100%')
      }

      // 图层行支持点按选择、纵向拖动重排、向左滑动露出删除。
      ForEach(this.editorLayersForDisplay(), (layer: EditorLayer) => {
        Stack({ alignContent: Alignment.End }) {
          Button({ type: ButtonType.Normal, stateEffect: true }) {
            Column({ space: 2 }) {
              LumenIcon({ name: 'trash', iconSize: 20, color: '#FFFFFF' })
              Text('删除')
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(Color.White)
            }
          }
          .width(72)
          .height(56)
          .borderRadius(0)
          .backgroundColor(this.themeTokens().danger)
          .enabled(!this.isEditorLayerLocked(layer.id) && this.editorSession.document.layers.length > 1)
          .onClick(() => {
            this.deleteLayer(layer.id);
            this.swipedLayerId = '';
          })

          Row({ space: LUMEN_METRICS.spaceSm }) {
            if (layer.type === GROUP_LAYER_TYPE) {
              this.iconButton(layer.groupCollapsed === true ? 'down' : 'up', () => {
                this.toggleLayerGroupCollapsed(layer.id);
              }, true)
            }
            Stack() {
              if (layer.type === GROUP_LAYER_TYPE) {
                LumenIcon({ name: 'layers', iconSize: 20, color: this.themeTokens().iconActive })
              } else if (layer.type === ADJUSTMENT_LAYER_TYPE) {
                LumenIcon({ name: 'slider', iconSize: 20, color: this.themeTokens().iconActive })
              } else if (layer.assetUri === '') {
                Column()
                  .width('100%')
                  .height('100%')
                  .backgroundColor(layer.color)
              } else {
                Image(this.displayImageUri(layer.assetUri))
                  .width('100%')
                  .height('100%')
                  .objectFit(ImageFit.Cover)
              }
            }
            .width(38)
            .height(38)
            .borderRadius(LUMEN_METRICS.radiusSm)
            .backgroundColor(this.themeTokens().layerThumb)
            .border({ width: 1, color: this.themeTokens().divider })
            .opacity(layer.visible ? 1 : 0.4)

            Column({ space: 2 }) {
              Text(layer.name)
                .fontSize(LUMEN_METRICS.fontSm)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.themeTokens().textPrimary)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })

              Text(this.editorLayerSummary(layer))
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.themeTokens().textTertiary)
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)

            this.iconButton(layer.visible ? 'eye' : 'eyeOff', () => {
              this.toggleEditorLayerVisibility(layer.id);
            }, !layer.locked)
            this.iconButton(layer.locked ? 'lock' : 'unlock', () => {
              this.toggleEditorLayerLock(layer.id);
            }, true)
          }
          .width('100%')
          .height(56)
          .padding({ left: LUMEN_METRICS.spaceSm + this.editorLayerDepth(layer.id) * 18, right: LUMEN_METRICS.spaceSm })
          .border({ width: this.isEditorLayerSelected(layer.id) ? 1 : 0, color: this.themeTokens().selectionStroke })
          .backgroundColor(this.isEditorLayerSelected(layer.id) ? this.themeTokens().layerRowActive : this.themeTokens().sideBar)
          .translate({ x: this.swipedLayerId === layer.id ? -72 : 0, y: 0 })
          .onClick(() => {
            if (this.swipedLayerId === layer.id) {
              this.swipedLayerId = '';
              return;
            }
            this.swipedLayerId = '';
            this.selectEditorLayer(layer.id);
          })
          .gesture(
            PanGesture({ fingers: 1, direction: PanDirection.All })
              .onActionEnd((event: GestureEvent) => {
                this.finishLayerRowPan(layer, event.offsetX, event.offsetY);
              })
              .onActionCancel(() => {
                this.swipedLayerId = '';
              })
          )
        }
        .width('100%')
        .height(56)
        .borderRadius(LUMEN_METRICS.radiusSm)
        .backgroundColor(this.themeTokens().dangerBg)
        .clip(true)
      }, (layer: EditorLayer) => `${layer.id}-${EditorSessionService.getSelectedLayerIds(this.editorSession).join(',')}-${layer.visible}-${layer.locked}-${layer.opacity}-${layer.blendMode}-${layer.clipToBelow}-${layer.parentGroupId}-${layer.groupCollapsed}`)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .justifyContent(FlexAlign.Start)
    .padding({
      left: LUMEN_METRICS.spaceLg,
      right: LUMEN_METRICS.spaceLg,
      top: LUMEN_METRICS.spaceLg,
      bottom: LUMEN_METRICS.spaceLg
    })
  }

  @Builder
  private layerOpacityControl() {
    Column({ space: 6 }) {
      Row() {
        Text('透明度')
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.themeTokens().textSecondary)
        Blank()
        Text(this.getSelectedEditorLayerOpacityText())
          .fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.themeTokens().textPrimary)
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .borderRadius(4)
          .backgroundColor(this.themeTokens().control)
      }
      .width('100%')

      Slider({ value: this.getSelectedEditorLayerOpacityValue(), min: 0, max: 100, step: 1 })
        .enabled(!this.isEditorLayerLocked(this.editorSession.selectedLayerId))
        .selectedColor(this.themeTokens().accent)
        .trackColor(this.themeTokens().control)
        .blockColor(this.themeTokens().textPrimary)
        .onChange((value: number, mode: SliderChangeMode) => {
          this.setEditorLayerOpacity(this.editorSession.selectedLayerId, value);
          if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
            this.pushHistory(this.editorSession);
          }
        })
    }
    .width('100%')
  }

  @Builder
  private adjustSectionTab(label: string, section: string) {
    Button(label)
      .layoutWeight(1)
      .height(34)
      .fontSize(LUMEN_METRICS.fontSm)
      .fontColor(this.editorAdjustSection === section ? this.themeTokens().iconActive : this.themeTokens().textTertiary)
      .borderRadius(10)
      .backgroundColor(this.editorAdjustSection === section ? this.themeTokens().layerRowActive : Color.Transparent)
      .onClick(() => {
        this.editorAdjustSection = section;
      })
  }

  @Builder
  private hslChannelButton(label: string, channel: string) {
    Button(label)
      .height(30)
      .padding({ left: 10, right: 10 })
      .fontSize(LUMEN_METRICS.fontXs)
      .fontColor(this.editorHslChannel === channel ? this.themeTokens().accentText : this.themeTokens().textSecondary)
      .borderRadius(10)
      .backgroundColor(this.editorHslChannel === channel ? this.themeTokens().accent : this.themeTokens().control)
      .onClick(() => {
        this.editorHslChannel = channel;
      })
  }

  @Builder
  private curveChannelButton(label: string, channel: string) {
    Button(label)
      .layoutWeight(1)
      .height(30)
      .fontSize(LUMEN_METRICS.fontXs)
      .fontColor(this.editorCurveChannel === channel ? this.themeTokens().accentText : this.themeTokens().textSecondary)
      .borderRadius(9)
      .backgroundColor(this.editorCurveChannel === channel ? this.themeTokens().accent : this.themeTokens().control)
      .onClick(() => {
        this.editorCurveChannel = channel;
      })
  }

  @Builder
  private colorGradingZoneButton(label: string, zone: string) {
    Button(label)
      .layoutWeight(1)
      .height(30)
      .fontSize(LUMEN_METRICS.fontXs)
      .fontColor(this.editorColorGradingZone === zone
        ? this.themeTokens().accentText : this.themeTokens().textSecondary)
      .borderRadius(9)
      .backgroundColor(this.editorColorGradingZone === zone
        ? this.themeTokens().accent : this.themeTokens().control)
      .onClick(() => {
        this.editorColorGradingZone = zone;
      })
  }

  @Builder
  private editorPropertiesPanel() {
    Column({ space: LUMEN_METRICS.spaceMd }) {
      Row({ space: 8 }) {
        Text(this.selectedInspectorTitle())
          .fontSize(LUMEN_METRICS.fontLg)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.themeTokens().textPrimary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Blank()
        if (!this.isSelectedLayerGroup()) {
          Button('预设')
            .height(32)
            .fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.themeTokens().textSecondary)
            .borderRadius(10)
            .backgroundColor(this.themeTokens().control)
            .onClick(() => {
              this.openAdjustmentPresets();
            })
          Button('同步')
            .height(32)
            .fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.themeTokens().textSecondary)
            .borderRadius(10)
            .backgroundColor(this.themeTokens().control)
            .onClick(() => {
              this.openParameterSync();
            })
          Button('重置本组')
            .height(32)
            .fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.themeTokens().textSecondary)
            .borderRadius(10)
            .backgroundColor(this.themeTokens().control)
            .onClick(() => {
              this.resetSelectedAdjustmentSection();
            })
        }
      }
      .width('100%')

      if (this.editorSession.selectedLayerId !== '') {
        this.importInfoRow('图层', this.getEditorLayerName(this.editorSession.selectedLayerId))

        if (this.isEditingLayerName) {
          TextInput({ placeholder: '输入图层名称', text: this.layerNameDraft })
            .fontSize(LUMEN_METRICS.fontSm)
            .backgroundColor(this.themeTokens().panelStrong)
            .borderRadius(LUMEN_METRICS.radiusSm)
            .onChange((value: string) => {
              this.layerNameDraft = value;
            })

          Row({ space: LUMEN_METRICS.spaceSm }) {
            this.primaryButton('确定', true, () => {
              this.applyLayerRename();
            })
            this.ghostButton('取消', () => {
              this.cancelLayerRename();
            })
          }
        } else {
          this.ghostButton('重命名', () => {
            this.enterLayerRenameMode();
          })
        }

        if (this.isSelectedLayerType('文字')) {
          this.ghostButton('编辑文字内容', () => {
            this.openTextLayerDialog(true);
          })
        } else if (this.isSelectedLayerType('形状')) {
          this.ghostButton('编辑形状内容', () => {
            this.openShapeLayerDialog(true);
          })
        }

        if (this.selectedLayerHasWorkflowRecipe()) {
          Column({ space: 8 }) {
            Row({ space: 8 }) {
              Text(this.selectedWorkflowManualTakeoverTitle())
                .layoutWeight(1)
                .fontSize(LUMEN_METRICS.fontSm)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.themeTokens().textPrimary)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Button('进入')
                .height(30)
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.themeTokens().accentText)
                .backgroundColor(this.themeTokens().controlActive)
                .borderRadius(9)
                .onClick(() => {
                  void this.prepareSelectedWorkflowManualTakeover();
                })
            }
            .width('100%')

            Text(this.selectedWorkflowManualTakeoverGuidance())
              .width('100%')
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.themeTokens().textSecondary)
              .maxLines(3)
              .textOverflow({ overflow: TextOverflow.Ellipsis })

            Row({ space: 6 }) {
              Button(this.selectedWorkflowDiagnosticsVisible() ? '隐藏诊断' : '显示诊断')
                .layoutWeight(1)
                .height(32)
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.themeTokens().textPrimary)
                .backgroundColor(this.themeTokens().control)
                .borderRadius(9)
                .onClick(() => this.toggleSelectedWorkflowDiagnostics())
              Button(this.selectedWorkflowMaskActionLabel())
                .layoutWeight(1)
                .height(32)
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.themeTokens().textPrimary)
                .backgroundColor(this.themeTokens().control)
                .borderRadius(9)
                .onClick(() => {
                  void this.editSelectedWorkflowTakeoverMask();
                })
              Button('像素修补')
                .layoutWeight(1)
                .height(32)
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.themeTokens().textPrimary)
                .backgroundColor(this.themeTokens().control)
                .borderRadius(9)
                .onClick(() => {
                  void this.openSelectedWorkflowPixelRepair('heal');
                })
            }
            .width('100%')

            Row({ space: 6 }) {
              Button('取样克隆')
                .layoutWeight(1)
                .height(32)
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.themeTokens().textPrimary)
                .backgroundColor(this.themeTokens().control)
                .borderRadius(9)
                .onClick(() => {
                  void this.openSelectedWorkflowPixelRepair('clone');
                })
              Button('调整素材与参考帧')
                .layoutWeight(2)
                .height(32)
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.themeTokens().textPrimary)
                .backgroundColor(this.themeTokens().control)
                .borderRadius(9)
                .onClick(() => this.reopenSelectedWorkflowRecipe())
            }
            .width('100%')

            if (this.selectedWorkflowSupportsSourceFrameBrush()) {
              Button('从指定来源帧刷入像素')
                .width('100%')
                .height(36)
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.themeTokens().accentText)
                .backgroundColor(this.themeTokens().accent)
                .borderRadius(9)
                .onClick(() => {
                  void this.openSelectedWorkflowSourceFrameBrush();
                })
            }
          }
          .width('100%')
          .padding(10)
          .borderRadius(12)
          .backgroundColor(this.themeTokens().layerRowActive)
        }

        if (this.selectedLayerHasMask()) {
          Row({ space: 8 }) {
            Text(`蒙版 · ${this.layerMaskKindLabel()} · ${this.selectedLayerMaskEnabled() ? '启用' : '停用'}`)
              .layoutWeight(1)
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.themeTokens().textSecondary)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Button('编辑')
              .height(30)
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.themeTokens().textPrimary)
              .borderRadius(9)
              .backgroundColor(this.themeTokens().control)
              .onClick(() => {
                void this.openLayerMaskEditor();
              })
          }
          .width('100%')
          .padding({ left: 10, right: 8, top: 7, bottom: 7 })
          .borderRadius(10)
          .backgroundColor(this.themeTokens().layerRowActive)
        }

        if (this.isSelectedLayerGroup()) {
          Text('组内图层会先在透明缓冲区合成，再统一应用显隐、透明度、混合模式与蒙版。')
            .fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.themeTokens().textSecondary)
            .width('100%')
          this.importInfoRow('直接子项', `${this.editorLayerChildCount(this.editorSession.selectedLayerId)} 个`)
          this.layerOpacityControl()
          Button(`混合模式 · ${this.getBlendModeLabel(this.getEditorLayerBlendMode(this.editorSession.selectedLayerId))}`)
            .width('100%')
            .height(42)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.themeTokens().textPrimary)
            .backgroundColor(this.themeTokens().control)
            .borderRadius(10)
            .onClick(() => {
              this.cycleEditorLayerBlendMode(this.editorSession.selectedLayerId);
            })
          Button(this.getEditorLayer(this.editorSession.selectedLayerId)?.groupCollapsed === true ? '展开组内容' : '收起组内容')
            .width('100%')
            .height(42)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.themeTokens().textPrimary)
            .backgroundColor(this.themeTokens().control)
            .borderRadius(10)
            .onClick(() => {
              this.toggleLayerGroupCollapsed(this.editorSession.selectedLayerId);
            })
        } else if (this.hasSelectedEditorLayer()) {
          Row() {
            this.adjustSectionTab('光线', 'tone')
            this.adjustSectionTab('色彩', 'color')
            this.adjustSectionTab('细节', 'effects')
            if (!this.isSelectedAdjustmentLayer()) {
              this.adjustSectionTab('几何', 'geometry')
            }
          }
            .width('100%')
            .height(38)
            .padding(2)
            .borderRadius(12)
            .backgroundColor(this.themeTokens().control)

          if (this.editorAdjustSection === 'tone') {
            Button('按住看未调色')
              .width('100%')
              .height(38)
              .fontSize(LUMEN_METRICS.fontSm)
              .fontColor(this.previewUnadjustedColor ? this.themeTokens().iconActive : this.themeTokens().textSecondary)
              .borderRadius(10)
              .backgroundColor(this.previewUnadjustedColor ? this.themeTokens().layerRowActive : this.themeTokens().control)
              .onTouch((event: TouchEvent) => {
                this.previewUnadjustedColor = event.type === TouchType.Down;
              })
            this.precisionSlider('曝光', (): number => this.getSelectedEditorLayerExposure(), -3, 3, (value: number) => {
              this.setLayerExposure(this.editorSession.selectedLayerId, value);
            }, ' EV', 0.1, 1, 0, false)
            this.precisionSlider('亮度', (): number => this.getSelectedEditorLayerBrightness(), -100, 100, (value: number) => {
              this.setLayerBrightness(this.editorSession.selectedLayerId, value);
            }, '', 1, 0, 0, false)
            this.precisionSlider('对比度', (): number => this.getSelectedEditorLayerContrast(), -80, 100, (value: number) => {
              this.setLayerContrast(this.editorSession.selectedLayerId, value);
            }, '', 1, 0, 0, false)
            this.precisionSlider('高光', (): number => this.selectedAdvancedAdjustment('highlights'), -100, 100, (value: number) => {
              this.setAdvancedAdjustment('highlights', value, '高光');
            })
            this.precisionSlider('阴影', (): number => this.selectedAdvancedAdjustment('shadows'), -100, 100, (value: number) => {
              this.setAdvancedAdjustment('shadows', value, '阴影');
            })
            this.precisionSlider('白色色阶', (): number => this.selectedAdvancedAdjustment('whites'), -100, 100, (value: number) => {
              this.setAdvancedAdjustment('whites', value, '白色色阶');
            })
            this.precisionSlider('黑色色阶', (): number => this.selectedAdvancedAdjustment('blacks'), -100, 100, (value: number) => {
              this.setAdvancedAdjustment('blacks', value, '黑色色阶');
            })
            Text('主曲线 / RGB 通道曲线')
              .width('100%')
              .fontSize(LUMEN_METRICS.fontSm)
              .fontColor(this.themeTokens().textSecondary)
            Row({ space: 6 }) {
              this.curveChannelButton('主', 'master')
              this.curveChannelButton('R', 'red')
              this.curveChannelButton('G', 'green')
              this.curveChannelButton('B', 'blue')
            }
            .width('100%')
            this.precisionSlider('暗部', (): number => this.curveOutputAt(0.25) * 100, 0, 100, (value: number) => {
              this.setToneCurveControl(0.25, value);
            }, '%', 1, 0, 25)
            this.precisionSlider('中间调', (): number => this.curveOutputAt(0.5) * 100, 0, 100, (value: number) => {
              this.setToneCurveControl(0.5, value);
            }, '%', 1, 0, 50)
            this.precisionSlider('亮部', (): number => this.curveOutputAt(0.75) * 100, 0, 100, (value: number) => {
              this.setToneCurveControl(0.75, value);
            }, '%', 1, 0, 75)
          } else if (this.editorAdjustSection === 'color') {
            this.precisionSlider('色温', (): number => this.getSelectedEditorLayerTemperature(), -100, 100, (value: number) => {
              this.setLayerTemperature(this.editorSession.selectedLayerId, value);
            }, '', 1, 0, 0, false)
            this.precisionSlider('色调', (): number => this.getSelectedEditorLayerTint(), -100, 100, (value: number) => {
              this.setLayerTint(this.editorSession.selectedLayerId, value);
            }, '', 1, 0, 0, false)
            this.precisionSlider('自然饱和度', (): number => this.selectedAdvancedAdjustment('vibrance'), -100, 100, (value: number) => {
              this.setAdvancedAdjustment('vibrance', value, '自然饱和度');
            })
            this.precisionSlider('饱和度', (): number => this.getSelectedEditorLayerSaturation(), -100, 100, (value: number) => {
              this.setLayerSaturation(this.editorSession.selectedLayerId, value);
            }, '', 1, 0, 0, false)
            Row({ space: 8 }) {
              Column({ space: 2 }) {
                Text('3D LUT')
                  .fontSize(LUMEN_METRICS.fontSm)
                  .fontColor(this.themeTokens().textSecondary)
                Text(this.selectedLayerLut() === undefined ? '未应用' : (this.selectedLayerLut() as LayerLutSettings).name)
                  .fontSize(LUMEN_METRICS.fontXs)
                  .fontColor(this.themeTokens().textPrimary)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)
              Button(this.selectedLayerLut() === undefined ? '选择' : '更换')
                .height(32)
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.themeTokens().textPrimary)
                .borderRadius(10)
                .backgroundColor(this.themeTokens().control)
                .onClick(() => this.openLutLibrary())
              if (this.selectedLayerLut() !== undefined) {
                Button('移除')
                  .height(32)
                  .fontSize(LUMEN_METRICS.fontXs)
                  .fontColor(this.themeTokens().danger)
                  .borderRadius(10)
                  .backgroundColor(this.themeTokens().dangerBg)
                  .onClick(() => this.clearSelectedLayerLut())
              }
            }
            .width('100%')
            if (this.selectedLayerLut() !== undefined) {
              this.precisionSlider('LUT 强度', (): number => (this.selectedLayerLut() as LayerLutSettings).strength * 100,
                0, 100, (value: number) => {
                  this.setSelectedLayerLutStrength(value);
                }, '%', 1, 0, 100)
            }
            Text('HSL 色段')
              .width('100%')
              .fontSize(LUMEN_METRICS.fontSm)
              .fontColor(this.themeTokens().textSecondary)
            Scroll() {
              Row({ space: 6 }) {
                this.hslChannelButton('红', 'red')
                this.hslChannelButton('橙', 'orange')
                this.hslChannelButton('黄', 'yellow')
                this.hslChannelButton('绿', 'green')
                this.hslChannelButton('青', 'aqua')
                this.hslChannelButton('蓝', 'blue')
                this.hslChannelButton('紫', 'purple')
                this.hslChannelButton('洋红', 'magenta')
              }
            }
            .width('100%')
            .height(34)
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            this.precisionSlider('色相', (): number => this.selectedHslAdjustment().hue, -180, 180, (value: number) => {
              this.setHslChannelAdjustment('hue', value);
            }, '°')
            this.precisionSlider('色段饱和度', (): number => this.selectedHslAdjustment().saturation, -100, 100, (value: number) => {
              this.setHslChannelAdjustment('saturation', value);
            })
            this.precisionSlider('色段明度', (): number => this.selectedHslAdjustment().luminance, -100, 100, (value: number) => {
              this.setHslChannelAdjustment('luminance', value);
            })
            Text('三向色彩分级')
              .width('100%')
              .fontSize(LUMEN_METRICS.fontSm)
              .fontColor(this.themeTokens().textSecondary)
              .margin({ top: 6 })
            Row({ space: 6 }) {
              this.colorGradingZoneButton('阴影', 'shadows')
              this.colorGradingZoneButton('中间调', 'midtones')
              this.colorGradingZoneButton('高光', 'highlights')
            }
            .width('100%')
            this.precisionSlider('分级色相', (): number => this.selectedColorGradingAdjustment().hue, 0, 360,
              (value: number) => {
                this.setColorGradingAdjustment('hue', value);
              }, '°', 1, 0, 0)
            this.precisionSlider('分级饱和度', (): number => this.selectedColorGradingAdjustment().saturation, 0, 100,
              (value: number) => {
                this.setColorGradingAdjustment('saturation', value);
              }, '', 1, 0, 0)
            this.precisionSlider('分级明度', (): number => this.selectedColorGradingAdjustment().luminance, -100, 100,
              (value: number) => {
                this.setColorGradingAdjustment('luminance', value);
              }, '', 1, 0, 0)
            this.precisionSlider('区域平衡', (): number => this.selectedLayerAdjustments().colorGrading.balance, -100, 100,
              (value: number) => {
                this.setColorGradingAdjustment('balance', value);
              })
            this.precisionSlider('区域混合', (): number => this.selectedLayerAdjustments().colorGrading.blending, 0, 100,
              (value: number) => {
                this.setColorGradingAdjustment('blending', value);
              }, '%', 1, 0, 50)
          } else if (this.editorAdjustSection === 'effects') {
            this.precisionSlider('纹理', (): number => this.selectedAdvancedAdjustment('texture'), -100, 100, (value: number) => {
              this.setAdvancedAdjustment('texture', value, '纹理');
            })
            this.precisionSlider('清晰度', (): number => this.selectedAdvancedAdjustment('clarity'), -100, 100, (value: number) => {
              this.setAdvancedAdjustment('clarity', value, '清晰度');
            })
            this.precisionSlider('去朦胧', (): number => this.selectedAdvancedAdjustment('dehaze'), -100, 100, (value: number) => {
              this.setAdvancedAdjustment('dehaze', value, '去朦胧');
            })
            this.precisionSlider('锐化', (): number => this.selectedAdvancedAdjustment('sharpening'), 0, 100, (value: number) => {
              this.setAdvancedAdjustment('sharpening', value, '锐化');
            })
            this.precisionSlider('降噪', (): number => this.selectedAdvancedAdjustment('noiseReduction'), 0, 100, (value: number) => {
              this.setAdvancedAdjustment('noiseReduction', value, '降噪');
            })
            this.precisionSlider('暗角', (): number => this.selectedAdvancedAdjustment('vignette'), -100, 100, (value: number) => {
              this.setAdvancedAdjustment('vignette', value, '暗角');
            })
            Text('风光光效')
              .width('100%')
              .fontSize(LUMEN_METRICS.fontSm)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.themeTokens().textPrimary)
              .margin({ top: 6 })
            this.precisionSlider('Orton 柔光', (): number => this.getSelectedEditorLayerGlow(), 0, 100, (value: number) => {
              this.setLayerGlow(this.editorSession.selectedLayerId, value);
            }, '%')
            this.precisionSlider('高光扩散', (): number => this.getSelectedEditorLayerHighlightBloom(), 0, 100,
              (value: number) => {
                this.setLayerHighlightBloom(this.editorSession.selectedLayerId, value);
              }, '%')
            this.precisionSlider('天空 / 雾气渐变平滑', (): number => this.getSelectedEditorLayerGradientSmoothing(), 0, 100,
              (value: number) => {
                this.setLayerGradientSmoothing(this.editorSession.selectedLayerId, value);
              }, '%')
            Button(this.selectedLayerClipToBelowEnabled()
              ? `✓ 剪贴到下方 · ${this.selectedLayerClippingBaseName()}`
              : `剪贴到下方 · ${this.selectedLayerClippingBaseName()}`)
              .width('100%')
              .height(42)
              .fontSize(LUMEN_METRICS.fontSm)
              .fontColor(this.selectedLayerClipToBelowEnabled()
                ? this.themeTokens().accentText : this.themeTokens().textPrimary)
              .backgroundColor(this.selectedLayerClipToBelowEnabled()
                ? this.themeTokens().accent : this.themeTokens().control)
              .borderRadius(10)
              .enabled(this.canSelectedLayerClipToBelow() || this.selectedLayerClipToBelowEnabled())
              .onClick(() => {
                this.toggleSelectedLayerClipToBelow();
              })
            this.layerOpacityControl()
            Button(`混合模式 · ${this.getBlendModeLabel(this.getEditorLayerBlendMode(this.editorSession.selectedLayerId))}`)
              .width('100%')
              .height(42)
              .fontSize(LUMEN_METRICS.fontSm)
              .fontColor(this.themeTokens().textPrimary)
              .backgroundColor(this.themeTokens().control)
              .borderRadius(10)
              .onClick(() => {
                this.cycleEditorLayerBlendMode(this.editorSession.selectedLayerId);
              })
          } else {
            Text('镜头校正')
              .width('100%')
              .fontSize(LUMEN_METRICS.fontSm)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.themeTokens().textPrimary)
            this.precisionSlider('桶形 / 枕形 k1', (): number => this.selectedGeometry().k1, -1, 1, (value: number) => {
              this.setSelectedGeometryValue('k1', value, '主畸变');
            }, '', 0.01, 2)
            this.precisionSlider('高阶畸变 k2', (): number => this.selectedGeometry().k2, -1, 1, (value: number) => {
              this.setSelectedGeometryValue('k2', value, '高阶畸变');
            }, '', 0.01, 2)
            this.precisionSlider('高阶畸变 k3', (): number => this.selectedGeometry().k3, -0.5, 0.5, (value: number) => {
              this.setSelectedGeometryValue('k3', value, '高阶畸变');
            }, '', 0.01, 2)
            this.precisionSlider('切向畸变 p1', (): number => this.selectedGeometry().p1, -0.2, 0.2, (value: number) => {
              this.setSelectedGeometryValue('p1', value, '切向畸变');
            }, '', 0.005, 3)
            this.precisionSlider('切向畸变 p2', (): number => this.selectedGeometry().p2, -0.2, 0.2, (value: number) => {
              this.setSelectedGeometryValue('p2', value, '切向畸变');
            }, '', 0.005, 3)
            this.precisionSlider('红色差比例', (): number => this.selectedGeometry().redScale, 0.95, 1.05, (value: number) => {
              this.setSelectedGeometryValue('redScale', value, '红色差');
            }, '', 0.001, 3, 1)
            this.precisionSlider('蓝色差比例', (): number => this.selectedGeometry().blueScale, 0.95, 1.05, (value: number) => {
              this.setSelectedGeometryValue('blueScale', value, '蓝色差');
            }, '', 0.001, 3, 1)
            this.precisionSlider('镜头暗角补偿', (): number => this.selectedGeometry().vignetteAmount, 0, 3, (value: number) => {
              this.setSelectedGeometryValue('vignetteAmount', value, '暗角补偿');
            }, '', 0.05, 2)
            this.precisionSlider('暗角衰减', (): number => this.selectedGeometry().vignetteFalloff, 0.25, 8, (value: number) => {
              this.setSelectedGeometryValue('vignetteFalloff', value, '暗角衰减');
            }, '', 0.05, 2, 2)

            Text('透视与拉平')
              .width('100%')
              .fontSize(LUMEN_METRICS.fontSm)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.themeTokens().textPrimary)
              .padding({ top: 8 })
            this.precisionSlider('地平线', (): number => this.selectedGeometry().horizonDegrees, -45, 45, (value: number) => {
              this.setSelectedGeometryValue('horizonDegrees', value, '地平线');
            }, '°', 0.1, 1)
            this.precisionSlider('垂直透视', (): number => this.selectedGeometry().verticalPerspective * 100, -75, 75, (value: number) => {
              this.setSelectedGeometryValue('verticalPerspective', value / 100, '垂直透视');
            }, '%', 1)
            this.precisionSlider('水平透视', (): number => this.selectedGeometry().horizontalPerspective * 100, -75, 75, (value: number) => {
              this.setSelectedGeometryValue('horizontalPerspective', value / 100, '水平透视');
            }, '%', 1)
            this.precisionSlider('校正缩放', (): number => this.selectedGeometry().scale * 100, 50, 200, (value: number) => {
              this.setSelectedGeometryValue('scale', value / 100, '校正缩放');
            }, '%', 1, 0, 100)
            this.precisionSlider('对称裁切', (): number => this.selectedGeometry().cropLeft * 100, 0, 40, (value: number) => {
              this.setSelectedGeometryValue('crop', value / 100, '对称裁切');
            }, '%', 1)

            Text('图层变换')
              .width('100%')
              .fontSize(LUMEN_METRICS.fontSm)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.themeTokens().textPrimary)
              .padding({ top: 8 })
            this.precisionSlider('图层边缘裁剪', (): number => this.getSelectedEditorLayerCropPercent(), 0, 40, (value: number) => {
              this.setLayerCropPercent(this.editorSession.selectedLayerId, value);
            }, '%')
            this.precisionSlider('水平位置', (): number => this.getSelectedEditorLayerX(), -900, 900, (value: number) => {
              this.setLayerPosition(this.editorSession.selectedLayerId, value, this.getSelectedEditorLayerY());
            })
            this.precisionSlider('垂直位置', (): number => this.getSelectedEditorLayerY(), -600, 600, (value: number) => {
              this.setLayerPosition(this.editorSession.selectedLayerId, this.getSelectedEditorLayerX(), value);
            })
            this.precisionSlider('缩放', (): number => this.getSelectedEditorLayerScalePercent(), 20, 300, (value: number) => {
              this.setLayerScale(this.editorSession.selectedLayerId, value);
            }, '%', 1, 0, 100)
            this.precisionSlider('旋转', (): number => this.getSelectedEditorLayerRotation(), -180, 180, (value: number) => {
              this.setLayerRotation(this.editorSession.selectedLayerId, value);
            }, '°')
          }
        }
      } else {
        Text('在画布或图层列表中选择一个图层。')
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.themeTokens().textTertiary)
          .padding({ top: 16, bottom: 16 })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .justifyContent(FlexAlign.Start)
    .padding({
      left: LUMEN_METRICS.spaceLg,
      right: LUMEN_METRICS.spaceLg,
      top: LUMEN_METRICS.spaceLg,
      bottom: LUMEN_METRICS.spaceLg
    })
  }

  @Builder
  private precisionSlider(
    label: string,
    value: () => number,
    min: number,
    max: number,
    action: (value: number) => void,
    suffix: string = '',
    step: number = 1,
    decimals: number = 0,
    resetValue: number = 0,
    rasterPreviewOnCommit: boolean = true
  ) {
    Column({ space: 6 }) {
      Row() {
        Text(label)
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.themeTokens().textSecondary)
        Blank()
        Text(`${value().toFixed(decimals)}${suffix}`)
          .fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.themeTokens().textPrimary)
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .borderRadius(4)
          .backgroundColor(this.themeTokens().control)
          .gesture(
            TapGesture({ fingers: 1, count: 2 })
              .onAction(() => {
                if (!this.isEditorLayerLocked(this.editorSession.selectedLayerId)) {
                  action(resetValue);
                  this.pushHistory(this.editorSession);
                  if (rasterPreviewOnCommit || this.selectedLayerNeedsRasterAdjustmentPreview()) {
                    this.requestSelectedAdjustmentPreview(0);
                  }
                }
              })
          )
      }
      .width('100%')

      Slider({ value: value(), min, max, step })
        .enabled(!this.isEditorLayerLocked(this.editorSession.selectedLayerId))
        .selectedColor(this.themeTokens().accent)
        .trackColor(this.themeTokens().control)
        .blockColor(this.themeTokens().textPrimary)
        .onChange((nextValue: number, mode: SliderChangeMode) => {
          action(nextValue);
          if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
            this.pushHistory(this.editorSession);
            if (rasterPreviewOnCommit || this.selectedLayerNeedsRasterAdjustmentPreview()) {
              this.requestSelectedAdjustmentPreview();
            }
          }
        })
    }
    .width('100%')
  }

  @Builder
  private helpPanel() {
    Column({ space: LUMEN_METRICS.spaceMd }) {
      Text('项目与照片信息')
        .fontSize(LUMEN_METRICS.fontLg)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.themeTokens().textPrimary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      Column({ space: LUMEN_METRICS.spaceSm }) {
        this.importInfoRow('项目', this.editorSession.document.projectName)
        this.importInfoRow('画布', this.getDocumentSizeText())
        this.importInfoRow('色彩空间', this.editorSession.document.colorProfile)
        this.importInfoRow('图层', `${this.editorSession.document.layers.length} 个`)
      }
      .width('100%')
      .padding(LUMEN_METRICS.spaceMd)
      .borderRadius(LUMEN_METRICS.radiusMd)
      .backgroundColor(this.themeTokens().panelStrong)

      Text('照片信息')
        .fontSize(LUMEN_METRICS.fontMd)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.themeTokens().textPrimary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      Column({ space: LUMEN_METRICS.spaceSm }) {
        Button(this.hasImportedAsset ? '读取照片信息' : '导入素材后可读取')
          .width('100%')
          .height(42)
          .fontSize(LUMEN_METRICS.fontSm)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.hasImportedAsset ? this.themeTokens().accentText : this.themeTokens().textDisabled)
          .borderRadius(LUMEN_METRICS.radiusSm)
          .backgroundColor(this.hasImportedAsset ? this.themeTokens().accent : this.themeTokens().control)
          .enabled(this.hasImportedAsset && this.activeImportAction === '')
          .onClick(() => {
          if (!this.hasImportedAsset) {
            this.rawProbeMessage = '请先导入素材后再读取照片信息';
            return;
          }
          void this.runRawProbe();
        })

        if (this.hasRawSourceForDevelopment()) {
          Button('显影 / 重新显影 RAW')
            .width('100%')
            .height(42)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.themeTokens().textPrimary)
            .borderRadius(LUMEN_METRICS.radiusSm)
            .backgroundColor(this.themeTokens().control)
            .onClick(() => {
              this.openRawDevelopmentDialog();
            })
        }

        Text(this.rawProbeMessage)
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.rawProbeResult.exifItems.length > 0 ? this.themeTokens().success : this.themeTokens().textTertiary)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)

      this.importInfoRow('图像信息', this.rawProbeResult.imageInfo)
      this.importInfoRow('预览状态', this.rawProbeResult.previewStatus)
      this.importInfoRow('最近导入', this.hasImportedAsset ? this.importedAsset.fileName : '尚未导入素材')

      if (this.rawProbeResult.exifItems.length > 0) {
        Scroll() {
          Column({ space: LUMEN_METRICS.spaceSm }) {
            ForEach(this.rawProbeResult.exifItems, (item: RawExifItem) => {
              this.importInfoRow(item.label, item.value)
            }, (item: RawExifItem) => `${item.label}-${item.value}-${this.rawProbeRevision}`)
          }
          .width('100%')
        }
        .width('100%')
        .height(160)
        .backgroundColor(this.themeTokens().panel)
        .padding(LUMEN_METRICS.spaceSm)
        .borderRadius(LUMEN_METRICS.radiusMd)
      } else {
        Text('导入素材后可读取基础信息。')
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.themeTokens().textTertiary)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }

      Button('重新查看快速入门')
        .width('100%')
        .height(42)
        .fontSize(LUMEN_METRICS.fontSm)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.themeTokens().textPrimary)
        .borderRadius(LUMEN_METRICS.radiusSm)
        .backgroundColor(this.themeTokens().control)
        .onClick(() => {
          this.openOnboardingGuide();
        })

    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .justifyContent(FlexAlign.Start)
    .padding({
      left: LUMEN_METRICS.spaceLg,
      right: LUMEN_METRICS.spaceLg,
      top: LUMEN_METRICS.spaceLg,
      bottom: LUMEN_METRICS.spaceLg
    })
  }

  @Builder
  private serviceStatusRow(label: string, value: string) {
    Row() {
      Text(label)
        .fontSize(LUMEN_METRICS.fontSm)
        .fontColor(this.themeTokens().textTertiary)
      Blank()
      Text(value)
        .fontSize(LUMEN_METRICS.fontSm)
        .fontColor(this.themeTokens().textPrimary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .height(36)
  }

  @Builder
  private serviceStatusDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.themeTokens().shadow)
        .onClick(() => {
          if (!this.remoteAccessRefreshing) {
            this.showServiceStatusDialog = false;
            this.remoteAccessGateMessage = '';
          }
        })

      Column() {
        Row() {
          Column({ space: 3 }) {
            Text('服务与权益')
              .fontSize(LUMEN_METRICS.fontXl)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.themeTokens().textPrimary)
            Text('查看当前方案、同步状态和隐私选项')
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.themeTokens().textTertiary)
          }
          .alignItems(HorizontalAlign.Start)
          Blank()
          Button('关闭')
            .height(36)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.themeTokens().textSecondary)
            .borderRadius(LUMEN_METRICS.radiusSm)
            .backgroundColor(this.themeTokens().control)
            .enabled(!this.remoteAccessRefreshing)
            .onClick(() => {
              this.showServiceStatusDialog = false;
              this.remoteAccessGateMessage = '';
            })
        }
        .width('100%')
        .padding({ left: 22, right: 22, top: 18, bottom: 16 })
        .border({ width: { bottom: 1 }, color: this.themeTokens().divider })

        Column({ space: 14 }) {
          Row({ space: 10 }) {
            Text(this.remoteAccessPlanLabel())
              .fontSize(LUMEN_METRICS.fontMd)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.themeTokens().iconActive)
              .padding({ left: 12, right: 12, top: 7, bottom: 7 })
              .borderRadius(10)
              .backgroundColor(this.themeTokens().layerRowActive)
            Text(this.remoteAccessStatusLabel())
              .fontSize(LUMEN_METRICS.fontSm)
              .fontColor(this.remoteAccessState.status === 'online'
                ? this.themeTokens().success
                : (this.remoteAccessState.status === 'partial'
                  ? this.themeTokens().warning
                  : this.themeTokens().textSecondary))
          }
          .width('100%')

          Column({ space: 2 }) {
            this.serviceStatusRow('权益来源', this.remoteAccessSourceLabel(this.remoteAccessState.entitlementSource))
            this.serviceStatusRow('权益有效期', this.remoteAccessExpiryLabel())
            this.serviceStatusRow('远程配置', this.remoteAccessConfigLabel())
            this.serviceStatusRow('最近刷新', this.remoteAccessTimestampLabel(this.remoteAccessState.lastRefreshAt))
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 8, bottom: 8 })
          .borderRadius(LUMEN_METRICS.radiusMd)
          .backgroundColor(this.themeTokens().panelStrong)

          Row({ space: 12 }) {
            Column({ space: 3 }) {
              Text('匿名产品事件')
                .fontSize(LUMEN_METRICS.fontSm)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.themeTokens().textPrimary)
              Text('只统计受控功能阶段与结果；不采集照片、文件名、路径、项目内容或错误正文')
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.themeTokens().textTertiary)
                .maxLines(2)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.analyticsCollectionEnabled })
              .selectedColor(this.themeTokens().accent)
              .onChange((enabled: boolean) => {
                this.setAnalyticsCollectionEnabled(enabled);
              })
          }
          .width('100%')
          .padding(14)
          .borderRadius(LUMEN_METRICS.radiusMd)
          .backgroundColor(this.themeTokens().panelStrong)

          if (this.remoteAccessDetailMessage() !== '') {
            Text(this.remoteAccessDetailMessage())
              .width('100%')
              .fontSize(LUMEN_METRICS.fontSm)
              .fontColor(this.remoteAccessGateMessage === ''
                ? this.themeTokens().textSecondary
                : this.themeTokens().warning)
              .padding(12)
              .borderRadius(LUMEN_METRICS.radiusSm)
              .backgroundColor(this.remoteAccessGateMessage === ''
                ? this.themeTokens().panel
                : this.themeTokens().warningBg)
              .maxLines(3)
          }

          Text('网络不可用时会使用尚未过期的上次同步权益。订阅购买、恢复和设备管理需要登录账号。')
            .width('100%')
            .fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.themeTokens().textTertiary)
            .maxLines(3)

          Button(this.remoteAccessRefreshing ? '正在刷新' : '刷新状态')
            .width('100%')
            .height(42)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.themeTokens().accentText)
            .borderRadius(LUMEN_METRICS.radiusSm)
            .backgroundColor(this.themeTokens().accent)
            .enabled(!this.remoteAccessRefreshing)
            .onClick(() => {
              void this.refreshRemoteAccess();
            })
        }
        .width('100%')
        .padding(22)
        .alignItems(HorizontalAlign.Start)
      }
      .width(this.responsiveModalWidth(600))
      .borderRadius(LUMEN_METRICS.radiusMd)
      .backgroundColor(this.themeTokens().panelElevated)
      .border({ width: 1, color: this.themeTokens().borderStrong })
      .clip(true)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private contextualFailureDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.themeTokens().shadow)

      Column({ space: 18 }) {
        Column({ space: 7 }) {
          Text(this.contextualFailureTitle)
            .width('100%')
            .fontSize(LUMEN_METRICS.fontXl)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.themeTokens().textPrimary)
          Text(this.contextualFailureDescription)
            .width('100%')
            .fontSize(LUMEN_METRICS.fontSm)
            .lineHeight(21)
            .fontColor(this.themeTokens().textSecondary)
            .maxLines(8)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        Text('这次失败不会改写原片；你可以关闭后重试，或附带诊断摘要提交反馈。')
          .width('100%')
          .fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.themeTokens().textTertiary)

        Row({ space: LUMEN_METRICS.spaceSm }) {
          Blank()
          this.ghostButton('稍后处理', () => {
            this.showContextualFailureDialog = false;
          })
          this.primaryButton(this.contextualFailureFeedbackLabel, true, () => {
            this.reportContextualFailure();
          })
        }
        .width('100%')
      }
      .width(this.responsiveModalWidth(520))
      .padding(22)
      .borderRadius(LUMEN_METRICS.radiusMd)
      .backgroundColor(this.themeTokens().panelElevated)
      .border({ width: 1, color: this.themeTokens().borderStrong })
    }
    .width('100%')
    .height('100%')
  }

  // 产品反馈属于全局能力，不依赖当前是否打开项目，因此统一使用模态弹窗承载。
  @Builder
  private feedbackDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.themeTokens().shadow)
        .onClick(() => {
          this.showFeedbackDialog = false;
        })

      Column() {
        Row() {
          Column({ space: 3 }) {
            Text('产品反馈')
              .fontSize(LUMEN_METRICS.fontXl)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.themeTokens().textPrimary)

            if (this.feedbackSubmitMessage !== '') {
              Text(this.feedbackSubmitMessage)
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.feedbackSubmitMessage.includes('失败') || this.feedbackSubmitMessage.includes('无法')
                  ? this.themeTokens().danger : this.themeTokens().textTertiary)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }
          .alignItems(HorizontalAlign.Start)

          Blank()

          Button('关闭')
            .height(36)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.themeTokens().textSecondary)
            .borderRadius(LUMEN_METRICS.radiusSm)
            .backgroundColor(this.themeTokens().control)
            .onClick(() => {
              this.showFeedbackDialog = false;
            })
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 18, bottom: 16 })
        .border({ width: { bottom: 1 }, color: this.themeTokens().divider })

        Column({ space: LUMEN_METRICS.spaceMd }) {
          this.feedbackTypeOptions()

          TextInput({ placeholder: '反馈标题', text: this.feedbackTitleText })
            .height(42)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.themeTokens().textPrimary)
            .backgroundColor(this.themeTokens().control)
            .borderRadius(LUMEN_METRICS.radiusSm)
            .onChange((value: string) => {
              this.feedbackTitleText = value;
            })

          TextArea({ placeholder: '请描述遇到的问题或产品建议', text: this.feedbackDescriptionText })
            .height(104)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.themeTokens().textPrimary)
            .backgroundColor(this.themeTokens().control)
            .borderRadius(LUMEN_METRICS.radiusSm)
            .onChange((value: string) => {
              this.feedbackDescriptionText = value;
            })

          TextInput({ placeholder: '联系方式（可选）', text: this.feedbackContactText })
            .height(42)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.themeTokens().textPrimary)
            .backgroundColor(this.themeTokens().control)
            .borderRadius(LUMEN_METRICS.radiusSm)
            .onChange((value: string) => {
              this.feedbackContactText = value;
            })

          Row({ space: 8 }) {
            Button(this.feedbackIncludeDiagnostics ? '✓ 附加诊断摘要' : '附加诊断摘要')
              .height(34)
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.feedbackIncludeDiagnostics ? this.themeTokens().accentText : this.themeTokens().textSecondary)
              .backgroundColor(this.feedbackIncludeDiagnostics ? this.themeTokens().accent : this.themeTokens().control)
              .borderRadius(LUMEN_METRICS.radiusSm)
              .onClick(() => {
                this.feedbackIncludeDiagnostics = !this.feedbackIncludeDiagnostics;
              })
            Button(this.feedbackAttachmentBusy ? '处理中' : '截取当前界面')
              .height(34)
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.themeTokens().textSecondary)
              .backgroundColor(this.themeTokens().control)
              .borderRadius(LUMEN_METRICS.radiusSm)
              .enabled(!this.feedbackAttachmentBusy)
              .onClick(() => {
                void this.captureFeedbackScreenshot();
              })
            Button('选择图片')
              .height(34)
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.themeTokens().textSecondary)
              .backgroundColor(this.themeTokens().control)
              .borderRadius(LUMEN_METRICS.radiusSm)
              .enabled(!this.feedbackAttachmentBusy)
              .onClick(() => {
                void this.pickFeedbackImages();
              })
          }
          .width('100%')

          if (this.feedbackAttachments.length > 0) {
            Column({ space: 6 }) {
              ForEach(this.feedbackAttachments, (attachment: FeedbackAttachmentUpload) => {
                Row({ space: 8 }) {
                  Column({ space: 2 }) {
                    Text(`${this.feedbackAttachmentKindLabel(attachment)} · ${attachment.fileName}`)
                      .width('100%')
                      .fontSize(LUMEN_METRICS.fontXs)
                      .fontColor(this.themeTokens().textSecondary)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(this.formatByteSize(attachment.byteLength))
                      .fontSize(LUMEN_METRICS.fontXs)
                      .fontColor(this.themeTokens().textTertiary)
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)

                  Button('删除')
                    .height(30)
                    .fontSize(LUMEN_METRICS.fontXs)
                    .fontColor(this.themeTokens().danger)
                    .backgroundColor(this.themeTokens().control)
                    .borderRadius(LUMEN_METRICS.radiusSm)
                    .onClick(() => {
                      this.removeFeedbackAttachment(attachment.clientAttachmentId);
                    })
                }
                .width('100%')
                .padding({ left: 10, right: 8, top: 6, bottom: 6 })
                .borderRadius(LUMEN_METRICS.radiusSm)
                .backgroundColor(this.themeTokens().panelStrong)
              }, (attachment: FeedbackAttachmentUpload) => attachment.clientAttachmentId)
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }

          if (this.feedbackPendingCount > 0) {
            Row({ space: 8 }) {
              Text(`${this.feedbackPendingCount} 条反馈保存在本机，联网后会自动重发`)
                .layoutWeight(1)
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.themeTokens().textTertiary)
              Button(this.feedbackOutboxBusy ? '重发中' : '立即重发')
                .height(32)
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.themeTokens().textPrimary)
                .backgroundColor(this.themeTokens().control)
                .borderRadius(LUMEN_METRICS.radiusSm)
                .enabled(!this.feedbackOutboxBusy)
                .onClick(() => {
                  void this.flushFeedbackOutbox(true);
                })
            }
            .width('100%')
          }
        }
        .width('100%')
        .padding(20)

        Row({ space: LUMEN_METRICS.spaceSm }) {
          Blank()
          this.ghostButton('取消', () => {
            this.showFeedbackDialog = false;
          })
          this.primaryButton(
            '提交反馈',
            this.feedbackSubmitMessage !== '提交中' && this.feedbackTitleText.trim() !== '' && this.feedbackDescriptionText.trim() !== '',
            () => {
            void this.submitFeedback();
            }
          )
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 14, bottom: 14 })
        .border({ width: { top: 1 }, color: this.themeTokens().divider })
      }
      .width(Math.min(540, Math.max(320, this.viewportWidth - 32)))
      .borderRadius(LUMEN_METRICS.radiusMd)
      .backgroundColor(this.themeTokens().panelElevated)
      .border({ width: 1, color: this.themeTokens().borderStrong })
      .clip(true)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private rawDevelopmentParameterSlider(label: string, value: number, minimum: number, maximum: number,
    step: number, suffix: string, decimals: number, action: (value: number) => void) {
    Column({ space: 6 }) {
      Row() {
        Text(label)
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.themeTokens().textSecondary)
        Blank()
        Text(`${value.toFixed(decimals)}${suffix}`)
          .fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.themeTokens().textPrimary)
      }
      .width('100%')
      Slider({ value, min: minimum, max: maximum, step })
        .width('100%')
        .enabled(!this.rawDevelopmentBusy)
        .selectedColor(this.themeTokens().accent)
        .trackColor(this.themeTokens().control)
        .blockColor(this.themeTokens().textPrimary)
        .onChange((nextValue: number) => action(nextValue))
    }
    .width('100%')
  }

  @Builder
  private rawDevelopmentDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.themeTokens().shadow)
        .onClick(() => {
          if (!this.rawDevelopmentBusy) {
            this.closeRawDevelopmentDialog();
          }
        })

      Column() {
        Column({ space: 5 }) {
          Text('RAW 显影')
            .fontSize(LUMEN_METRICS.fontXl)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.themeTokens().textPrimary)
          Text(this.rawDevelopmentSourceFileName)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.themeTokens().textTertiary)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ left: 22, right: 22, top: 20, bottom: 16 })
        .border({ width: { bottom: 1 }, color: this.themeTokens().divider })

        Row({ space: 18 }) {
          Column({ space: 9 }) {
            Stack({ alignContent: Alignment.Center }) {
              if (this.rawDevelopmentPreviewUri() !== '') {
                Image(this.displayImageUri(this.rawDevelopmentPreviewUri()))
                  .width('100%')
                  .height('100%')
                  .objectFit(ImageFit.Contain)
              } else {
                Column({ space: 8 }) {
                  LoadingProgress()
                    .width(26)
                    .height(26)
                    .color(this.themeTokens().accent)
                  Text('正在读取 RAW 预览')
                    .fontSize(LUMEN_METRICS.fontXs)
                    .fontColor('#FFFFFF')
                }
                .width('100%')
                .height('100%')
                .justifyContent(FlexAlign.Center)
              }
              if (this.rawDevelopmentBusy) {
                Column({ space: 8 }) {
                  LoadingProgress()
                    .width(28)
                    .height(28)
                    .color('#FFFFFF')
                  Text('正在生成全分辨率显影')
                    .fontSize(LUMEN_METRICS.fontXs)
                    .fontColor('#FFFFFF')
                }
                .width('100%')
                .height('100%')
                .justifyContent(FlexAlign.Center)
                .backgroundColor('#66000000')
              } else if (this.rawDevelopmentPreviewBusy && this.rawDevelopmentPreviewUri() !== '') {
                Row({ space: 8 }) {
                  LoadingProgress()
                    .width(18)
                    .height(18)
                    .color('#FFFFFF')
                  Text('更新预览')
                    .fontSize(LUMEN_METRICS.fontXs)
                    .fontColor('#FFFFFF')
                }
                .padding({ left: 10, right: 10, top: 7, bottom: 7 })
                .borderRadius(14)
                .backgroundColor('#66000000')
              }
            }
            .width(430)
            .height(286)
            .borderRadius(12)
            .backgroundColor('#111418')
            .border({ width: 1, color: this.themeTokens().borderStrong })
            .clip(true)
            .onTouch((event: TouchEvent) => {
              this.rawDevelopmentPreviewOriginal = this.rawDevelopmentNeutralPreviewUri !== '' &&
                event.type !== TouchType.Up && event.type !== TouchType.Cancel;
            })
            Row() {
              Text(this.rawDevelopmentPreviewOriginal ? '未调整预览' : '当前显影预览')
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.rawDevelopmentPreviewOriginal
                  ? this.themeTokens().accent : this.themeTokens().textSecondary)
              Blank()
              Text('按住查看未调整')
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.themeTokens().textTertiary)
            }
            .width('100%')
            Text('已显影图层显示当前结果；最终保存会重新执行全分辨率设备解码与调整。')
              .width('100%')
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.themeTokens().textTertiary)
              .maxLines(2)
            if (this.rawDevelopmentNeutralPreviewUri !== '') {
              Text(this.rawDevelopmentPreviewClippingText())
                .width('100%')
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.rawDevelopmentPreviewHighlightClip > 0.02
                  ? this.themeTokens().warning : this.themeTokens().textTertiary)
                .maxLines(1)
            }
          }
          .width(430)
          .alignItems(HorizontalAlign.Start)

          Column({ space: 13 }) {
          this.rawDevelopmentParameterSlider('曝光', this.rawDevelopmentExposure, -5, 5, 0.1, ' EV', 1,
            (value: number) => {
              this.rawDevelopmentExposure = value;
              this.scheduleRawDevelopmentPreview();
            })
          this.rawDevelopmentParameterSlider('色温', this.rawDevelopmentTemperature, 2000, 15000, 50, ' K', 0,
            (value: number) => {
              this.rawDevelopmentTemperature = value;
              this.scheduleRawDevelopmentPreview();
            })
          this.rawDevelopmentParameterSlider('色调', this.rawDevelopmentTint, -150, 150, 1, '', 0,
            (value: number) => {
              this.rawDevelopmentTint = value;
              this.scheduleRawDevelopmentPreview();
            })
          this.rawDevelopmentParameterSlider('高光保护', this.rawDevelopmentHighlightProtection, 0, 100, 1, '%', 0,
            (value: number) => {
              this.rawDevelopmentHighlightProtection = value;
              this.scheduleRawDevelopmentPreview();
            })

          Row({ space: 8 }) {
            this.workflowChoiceButton('PNG', this.rawDevelopmentOutputFormat === 'PNG', () => {
              if (!this.rawDevelopmentBusy) {
                this.rawDevelopmentOutputFormat = 'PNG';
              }
            })
            if (RawDevelopmentService.capability().supportsTiffOutput) {
              this.workflowChoiceButton('TIFF', this.rawDevelopmentOutputFormat === 'TIFF', () => {
                if (!this.rawDevelopmentBusy) {
                  this.rawDevelopmentOutputFormat = 'TIFF';
                }
              })
            }
          }
          .width('100%')

          if (this.rawDevelopmentBusy || this.rawDevelopmentProgress > 0) {
            Progress({ value: Math.round(this.rawDevelopmentProgress * 100), total: 100, type: ProgressType.Linear })
              .width('100%')
              .height(4)
              .color(this.themeTokens().accent)
          } else if (this.rawDevelopmentPreviewBusy) {
            Progress({ value: Math.round(this.rawDevelopmentPreviewProgress * 100), total: 100,
              type: ProgressType.Linear })
              .width('100%')
              .height(4)
              .color(this.themeTokens().accent)
          }
          Text(this.rawDevelopmentMessage)
            .width('100%')
            .fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.themeTokens().textTertiary)
            .maxLines(3)
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
        .padding(22)

        Row({ space: LUMEN_METRICS.spaceSm }) {
          Blank()
          this.ghostButton(this.rawDevelopmentBusy ? '停止' : '取消', () => {
            this.cancelRawDevelopment();
          })
          this.primaryButton(this.rawDevelopmentBusy ? '正在显影' : '开始显影', !this.rawDevelopmentBusy, () => {
            void this.confirmRawDevelopment();
          })
        }
        .width('100%')
        .padding({ left: 22, right: 22, top: 14, bottom: 14 })
        .border({ width: { top: 1 }, color: this.themeTokens().divider })
      }
      .width(this.responsiveModalWidth(940, 56))
      .borderRadius(14)
      .backgroundColor(this.themeTokens().panelElevated)
      .border({ width: 1, color: this.themeTokens().border })
      .clip(true)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private newCanvasDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.themeTokens().shadow)
        .onClick(() => {
          this.showNewCanvasDialog = false;
        })

      Column() {
        Column({ space: 5 }) {
          Text('新建画布')
            .fontSize(LUMEN_METRICS.fontXl)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.themeTokens().textPrimary)
          Text('横屏工作区会自动适合画布显示，导出保留这里设置的像素尺寸。')
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.themeTokens().textTertiary)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ left: 22, right: 22, top: 20, bottom: 16 })
        .border({ width: { bottom: 1 }, color: this.themeTokens().divider })

        Column({ space: 14 }) {
          Row({ space: 8 }) {
            this.workflowChoiceButton('3:2 照片', this.newCanvasWidth === 6000 && this.newCanvasHeight === 4000, () => {
              this.newCanvasWidth = 6000;
              this.newCanvasHeight = 4000;
            })
            this.workflowChoiceButton('4K 横屏', this.newCanvasWidth === 4096 && this.newCanvasHeight === 2304, () => {
              this.newCanvasWidth = 4096;
              this.newCanvasHeight = 2304;
            })
            this.workflowChoiceButton('正方形', this.newCanvasWidth === 3000 && this.newCanvasHeight === 3000, () => {
              this.newCanvasWidth = 3000;
              this.newCanvasHeight = 3000;
            })
          }
          .width('100%')

          Row({ space: 12 }) {
            Column({ space: 5 }) {
              Text('宽度（像素）')
                .width('100%')
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.themeTokens().textTertiary)
              TextInput({ text: `${Math.round(this.newCanvasWidth)}` })
                .width('100%')
                .height(42)
                .type(InputType.Number)
                .fontSize(LUMEN_METRICS.fontSm)
                .fontColor(this.themeTokens().textPrimary)
                .backgroundColor(this.themeTokens().control)
                .borderRadius(LUMEN_METRICS.radiusSm)
                .onChange((value: string) => {
                  this.newCanvasWidth = Number(value);
                })
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)

            Column({ space: 5 }) {
              Text('高度（像素）')
                .width('100%')
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.themeTokens().textTertiary)
              TextInput({ text: `${Math.round(this.newCanvasHeight)}` })
                .width('100%')
                .height(42)
                .type(InputType.Number)
                .fontSize(LUMEN_METRICS.fontSm)
                .fontColor(this.themeTokens().textPrimary)
                .backgroundColor(this.themeTokens().control)
                .borderRadius(LUMEN_METRICS.radiusSm)
                .onChange((value: string) => {
                  this.newCanvasHeight = Number(value);
                })
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')

          this.importInfoRow('色彩空间', this.newCanvasProfile)
          Text(this.newCanvasMessage === '' ? '支持 64–30000 像素；默认采用风光常用 3:2 比例。' : this.newCanvasMessage)
            .width('100%')
            .fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.newCanvasMessage === '' ? this.themeTokens().textTertiary : this.themeTokens().danger)
            .maxLines(2)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding(22)

        Row({ space: LUMEN_METRICS.spaceSm }) {
          Blank()
          this.ghostButton('取消', () => {
            this.showNewCanvasDialog = false;
          })
          this.primaryButton('创建', true, () => {
            this.createBlankEditorProject();
          })
        }
        .width('100%')
        .padding({ left: 22, right: 22, top: 14, bottom: 14 })
        .border({ width: { top: 1 }, color: this.themeTokens().divider })
      }
      .width(this.responsiveModalWidth(520))
      .borderRadius(14)
      .backgroundColor(this.themeTokens().panelElevated)
      .border({ width: 1, color: this.themeTokens().border })
      .clip(true)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private generalLayerDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.themeTokens().shadow)
        .onClick(() => {
          if (!this.generalLayerBusy) {
            this.generalLayerDialogMode = '';
            this.generalLayerEditingId = '';
          }
        })

      Column() {
        Column({ space: 5 }) {
          Text(this.generalLayerEditingId === ''
            ? (this.generalLayerDialogMode === 'text' ? '添加文字图层' : '添加形状图层')
            : (this.generalLayerDialogMode === 'text' ? '编辑文字图层' : '编辑形状图层'))
            .fontSize(LUMEN_METRICS.fontXl)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.themeTokens().textPrimary)
          Text('确认后会创建透明图层，可继续移动、缩放、混合并参与导出。')
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.themeTokens().textTertiary)
            .maxLines(2)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ left: 22, right: 22, top: 20, bottom: 16 })
        .border({ width: { bottom: 1 }, color: this.themeTokens().divider })

        Scroll() {
          Column({ space: 14 }) {
            if (this.generalLayerDialogMode === 'text') {
            TextArea({ placeholder: '输入文字，最多 16 行', text: this.textLayerContent })
              .width('100%')
              .height(110)
              .fontSize(LUMEN_METRICS.fontMd)
              .fontColor(this.themeTokens().textPrimary)
              .backgroundColor(this.themeTokens().control)
              .borderRadius(LUMEN_METRICS.radiusSm)
              .onChange((value: string) => {
                this.textLayerContent = value;
              })

            this.workflowParameterSlider('字号', this.textLayerFontSize, 8, 240, (value: number) => {
              this.textLayerFontSize = Math.round(value);
            })

            Row() {
              Text('字体')
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.themeTokens().textTertiary)
              Blank()
              Text(this.textLayerFontFamily)
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.themeTokens().textSecondary)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .width('100%')

            Scroll() {
              Row({ space: 8 }) {
                ForEach(this.textLayerFontChoices, (choice: FontChoice) => {
                  Button(choice.label)
                    .height(34)
                    .padding({ left: 12, right: 12 })
                    .fontSize(LUMEN_METRICS.fontSm)
                    .fontFamily(choice.family)
                    .fontColor(this.isTextFontSelected(choice)
                      ? this.themeTokens().accentText : this.themeTokens().textPrimary)
                    .backgroundColor(this.isTextFontSelected(choice)
                      ? this.themeTokens().accent : this.themeTokens().control)
                    .borderRadius(LUMEN_METRICS.radiusPill)
                    .onClick(() => this.selectTextFont(choice))
                }, (choice: FontChoice) => choice.id)
              }
              .height(40)
            }
            .width('100%')
            .height(40)
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)

            Row({ space: 10 }) {
              Button(this.textLayerFontImportBusy ? '正在导入字体' : '导入 TTF / OTF')
                .height(36)
                .padding({ left: 12, right: 12 })
                .fontSize(LUMEN_METRICS.fontSm)
                .fontColor(this.themeTokens().textPrimary)
                .backgroundColor(this.themeTokens().control)
                .borderRadius(LUMEN_METRICS.radiusSm)
                .enabled(!this.textLayerFontImportBusy && !this.generalLayerBusy)
                .onClick(() => {
                  void this.importTextFont();
                })

              Text(this.textLayerContent.trim() === '' ? '山河日月 Lumen' : this.textLayerContent)
                .layoutWeight(1)
                .height(36)
                .fontSize(18)
                .fontFamily(this.textLayerFontFamily)
                .fontColor(this.textLayerColor)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .padding({ left: 10, right: 10 })
                .borderRadius(LUMEN_METRICS.radiusSm)
                .backgroundColor(this.themeTokens().canvas)
            }
            .width('100%')

            Row({ space: 8 }) {
              this.workflowChoiceButton('常规', this.textLayerFontWeight === 'regular', () => {
                this.textLayerFontWeight = 'regular';
              })
              this.workflowChoiceButton('中等', this.textLayerFontWeight === 'medium', () => {
                this.textLayerFontWeight = 'medium';
              })
              this.workflowChoiceButton('粗体', this.textLayerFontWeight === 'bold', () => {
                this.textLayerFontWeight = 'bold';
              })
            }
            .width('100%')

            Row({ space: 8 }) {
              this.workflowChoiceButton('左对齐', this.textLayerAlignment === 'left', () => {
                this.textLayerAlignment = 'left';
              })
              this.workflowChoiceButton('居中', this.textLayerAlignment === 'center', () => {
                this.textLayerAlignment = 'center';
              })
              this.workflowChoiceButton('右对齐', this.textLayerAlignment === 'right', () => {
                this.textLayerAlignment = 'right';
              })
            }
            .width('100%')

            this.workflowParameterSlider('字距', this.textLayerLetterSpacing, -10, 40, (value: number) => {
              this.textLayerLetterSpacing = Math.round(value * 10) / 10;
            })
            this.workflowParameterSlider('行距', this.textLayerLineHeight * 100, 80, 250, (value: number) => {
              this.textLayerLineHeight = Math.round(value) / 100;
            })

            Text('文字颜色')
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.themeTokens().textTertiary)
            TextInput({ placeholder: '#RRGGBB 或 #AARRGGBB', text: this.textLayerColor })
              .width('100%')
              .height(42)
              .fontSize(LUMEN_METRICS.fontSm)
              .fontColor(this.themeTokens().textPrimary)
              .backgroundColor(this.themeTokens().control)
              .borderRadius(LUMEN_METRICS.radiusSm)
              .onChange((value: string) => {
                this.textLayerColor = value;
              })

            Row({ space: 8 }) {
              this.workflowChoiceButton('无阴影', !this.textLayerShadowEnabled, () => {
                this.textLayerShadowEnabled = false;
              })
              this.workflowChoiceButton('开启阴影', this.textLayerShadowEnabled, () => {
                this.textLayerShadowEnabled = true;
              })
            }
            .width('100%')

            if (this.textLayerShadowEnabled) {
              Text('阴影颜色')
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.themeTokens().textTertiary)
              TextInput({ placeholder: '#RRGGBB 或 #AARRGGBB', text: this.textLayerShadowColor })
                .width('100%')
                .height(42)
                .fontSize(LUMEN_METRICS.fontSm)
                .fontColor(this.themeTokens().textPrimary)
                .backgroundColor(this.themeTokens().control)
                .borderRadius(LUMEN_METRICS.radiusSm)
                .onChange((value: string) => {
                  this.textLayerShadowColor = value;
                })
              this.workflowParameterSlider('阴影模糊', this.textLayerShadowBlur, 0, 40, (value: number) => {
                this.textLayerShadowBlur = Math.round(value);
              })
              this.workflowParameterSlider('阴影横向', this.textLayerShadowOffsetX, -50, 50, (value: number) => {
                this.textLayerShadowOffsetX = Math.round(value);
              })
              this.workflowParameterSlider('阴影纵向', this.textLayerShadowOffsetY, -50, 50, (value: number) => {
                this.textLayerShadowOffsetY = Math.round(value);
              })
            }
            } else {
            Row({ space: 8 }) {
              this.workflowChoiceButton('矩形', this.shapeLayerType === 'rectangle', () => {
                this.shapeLayerType = 'rectangle';
              })
              this.workflowChoiceButton('圆形 / 椭圆', this.shapeLayerType === 'circle', () => {
                this.shapeLayerType = 'circle';
              })
            }
            .width('100%')

            Row({ space: 8 }) {
              this.workflowChoiceButton('直线', this.shapeLayerType === 'line', () => {
                this.shapeLayerType = 'line';
                if (this.shapeLayerStrokeWidth <= 0) this.shapeLayerStrokeWidth = 8;
              })
              this.workflowChoiceButton('箭头', this.shapeLayerType === 'arrow', () => {
                this.shapeLayerType = 'arrow';
                if (this.shapeLayerStrokeWidth <= 0) this.shapeLayerStrokeWidth = 8;
              })
            }
            .width('100%')

            this.workflowParameterSlider('宽度', this.shapeLayerWidth, 16, 1600, (value: number) => {
              this.shapeLayerWidth = Math.round(value);
            })
            this.workflowParameterSlider('高度', this.shapeLayerHeight, 16, 1200, (value: number) => {
              this.shapeLayerHeight = Math.round(value);
            })

            if (this.shapeLayerType === 'rectangle' || this.shapeLayerType === 'circle') {
              Text('填充颜色')
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.themeTokens().textTertiary)
              TextInput({ placeholder: '#RRGGBB 或 #AARRGGBB', text: this.shapeLayerFillColor })
                .width('100%')
                .height(42)
                .fontSize(LUMEN_METRICS.fontSm)
                .fontColor(this.themeTokens().textPrimary)
                .backgroundColor(this.themeTokens().control)
                .borderRadius(LUMEN_METRICS.radiusSm)
                .onChange((value: string) => {
                  this.shapeLayerFillColor = value;
                })
            }

            Text('描边颜色')
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.themeTokens().textTertiary)
            TextInput({ placeholder: '#RRGGBB 或 #AARRGGBB', text: this.shapeLayerStrokeColor })
              .width('100%')
              .height(42)
              .fontSize(LUMEN_METRICS.fontSm)
              .fontColor(this.themeTokens().textPrimary)
              .backgroundColor(this.themeTokens().control)
              .borderRadius(LUMEN_METRICS.radiusSm)
              .onChange((value: string) => {
                this.shapeLayerStrokeColor = value;
              })
            this.workflowParameterSlider('描边宽度', this.shapeLayerStrokeWidth, 0, 128, (value: number) => {
              this.shapeLayerStrokeWidth = Math.round(value);
            })
            }

            Text(this.generalLayerMessage === '' ? '颜色支持透明度，例如 #80FFFFFF。每次确认都会生成新的 PNG，撤销可恢复旧版本。' : this.generalLayerMessage)
            .width('100%')
            .fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.generalLayerMessage === '' ? this.themeTokens().textTertiary : this.themeTokens().danger)
            .maxLines(2)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding(22)
        }
        .width('100%')
        .height(500)
        .scrollBar(BarState.Auto)

        Row({ space: LUMEN_METRICS.spaceSm }) {
          Blank()
          this.ghostButton('取消', () => {
            if (!this.generalLayerBusy) {
              this.generalLayerDialogMode = '';
              this.generalLayerEditingId = '';
            }
          })
          this.primaryButton(this.generalLayerBusy ? '正在生成' : '确认', !this.generalLayerBusy, () => {
            void this.confirmGeneralLayer();
          })
        }
        .width('100%')
        .padding({ left: 22, right: 22, top: 14, bottom: 14 })
        .border({ width: { top: 1 }, color: this.themeTokens().divider })
      }
      .width(this.responsiveModalWidth(640))
      .borderRadius(14)
      .backgroundColor(this.themeTokens().panelElevated)
      .border({ width: 1, color: this.themeTokens().border })
      .clip(true)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private leaveProjectDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.themeTokens().shadow)

      Column({ space: 18 }) {
        Column({ space: 6 }) {
          Text('保存当前修改？')
            .fontSize(LUMEN_METRICS.fontXl)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.themeTokens().textPrimary)
          Text('返回项目页前，可以先保存本次调整。')
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.themeTokens().textTertiary)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        Row({ space: LUMEN_METRICS.spaceSm }) {
          this.ghostButton('继续编辑', () => {
            this.showLeaveProjectDialog = false;
          })
          Blank()
          Button('不保存')
            .height(40)
            .fontSize(LUMEN_METRICS.fontMd)
            .fontColor(this.themeTokens().danger)
            .backgroundColor(this.themeTokens().control)
            .borderRadius(LUMEN_METRICS.radiusMd)
            .onClick(() => {
              this.discardAndOpenHome();
            })
          this.primaryButton('保存并返回', true, () => {
            void this.saveAndOpenHome();
          })
        }
        .width('100%')
      }
      .width(this.responsiveModalWidth(520))
      .padding(22)
      .borderRadius(14)
      .backgroundColor(this.themeTokens().panelElevated)
      .border({ width: 1, color: this.themeTokens().border })
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private workflowChoiceButton(label: string, selected: boolean, action: () => void) {
    Button(label)
      .height(34)
      .padding({ left: 12, right: 12 })
      .fontSize(LUMEN_METRICS.fontSm)
      .fontColor(selected ? this.themeTokens().accentText : this.themeTokens().textPrimary)
      .backgroundColor(selected ? this.themeTokens().accent : this.themeTokens().control)
      .borderRadius(LUMEN_METRICS.radiusSm)
      .onClick(() => action())
  }

  @Builder
  private panoramaControlTouchPreview(reference: boolean) {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.selectedPanoramaControlPoint() !== undefined) {
        Image(this.displayImageUri(this.panoramaControlAssetUri(reference)))
          .width(220)
          .height(140)
          .objectFit(ImageFit.Fill)
        Column()
          .width(12)
          .height(12)
          .borderRadius(6)
          .backgroundColor(this.themeTokens().accent)
          .border({ width: 2, color: '#FFFFFF' })
          .position({
            x: this.panoramaControlMarkerX(reference),
            y: this.panoramaControlMarkerY(reference)
          })
        Text(reference ? '参考图 · 点击定位' : '当前图 · 点击同一细节')
          .fontSize(10)
          .fontColor('#FFFFFF')
          .padding({ left: 7, right: 7, top: 4, bottom: 4 })
          .borderRadius(7)
          .backgroundColor('#77000000')
          .position({ x: 7, y: 109 })
      }
    }
    .width(220)
    .height(140)
    .borderRadius(10)
    .backgroundColor('#111418')
    .border({ width: 1, color: this.themeTokens().borderStrong })
    .clip(true)
    .onTouch((event: TouchEvent) => this.updatePanoramaControlPointFromTouch(reference, event))
  }

  @Builder
  private workflowAssetReviewRow(asset: WorkflowAsset) {
    Row({ space: 10 }) {
      Button(asset.included ? '✓' : '')
        .width(34)
        .height(34)
        .padding(0)
        .fontSize(LUMEN_METRICS.fontSm)
        .fontColor(asset.included ? this.themeTokens().accentText : this.themeTokens().textTertiary)
        .backgroundColor(asset.included ? this.themeTokens().accent : this.themeTokens().control)
        .borderRadius(LUMEN_METRICS.radiusSm)
        .enabled(asset.state === 'available')
        .onClick(() => this.toggleWorkflowReviewAsset(asset.assetId))

      Stack() {
        if (asset.state === 'available' && asset.localUri.trim() !== '') {
          Image(this.displayImageUri(asset.localUri))
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Cover)
        } else {
          LumenIcon({ name: 'layers', iconSize: 20, color: this.themeTokens().icon })
        }
      }
      .width(46)
      .height(34)
      .borderRadius(7)
      .backgroundColor(this.themeTokens().layerThumb)
      .clip(true)

      Column({ space: 3 }) {
        Text(asset.displayName)
          .fontSize(LUMEN_METRICS.fontSm)
          .fontWeight(FontWeight.Medium)
          .fontColor(asset.included ? this.themeTokens().textPrimary : this.themeTokens().textTertiary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.workflowReviewQualityLabel(asset))
          .fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.themeTokens().textTertiary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      if (asset.included) {
        if (this.selectedWorkflowKind === 'milky-way-star-reduction') {
          Button(this.workflowMilkyWayRoleLabel(asset))
            .height(32)
            .padding({ left: 10, right: 10 })
            .fontSize(LUMEN_METRICS.fontXs)
            .fontColor(asset.assetId === this.workflowReviewReferenceAssetId
              ? this.themeTokens().textTertiary : this.themeTokens().textSecondary)
            .backgroundColor(this.themeTokens().control)
            .borderRadius(LUMEN_METRICS.radiusSm)
            .onClick(() => this.cycleWorkflowMilkyWayRole(asset.assetId))
        }
        Button(this.workflowReviewReferenceAssetId === asset.assetId ? '参考帧' : '设为参考')
          .height(32)
          .padding({ left: 10, right: 10 })
          .fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.workflowReviewReferenceAssetId === asset.assetId
            ? this.themeTokens().accentText : this.themeTokens().textSecondary)
          .backgroundColor(this.workflowReviewReferenceAssetId === asset.assetId
            ? this.themeTokens().accent : this.themeTokens().control)
          .borderRadius(LUMEN_METRICS.radiusSm)
          .onClick(() => this.chooseWorkflowReference(asset.assetId))
      }
      LumenIcon({ name: 'menu', iconSize: 17, color: this.themeTokens().textTertiary })
    }
    .width('100%')
    .padding({ left: 10, right: 10, top: 8, bottom: 8 })
    .borderRadius(LUMEN_METRICS.radiusSm)
    .backgroundColor(this.themeTokens().panelMuted)
    .gesture(
      PanGesture({ fingers: 1, direction: PanDirection.Vertical })
        .onActionEnd((event: GestureEvent) => {
          if (Math.abs(event.offsetY) > 24) {
            this.moveWorkflowReviewAsset(asset.assetId, event.offsetY < 0 ? -1 : 1);
          }
        })
    )
  }

  private workflowRecipeSummary(): string {
    if (this.selectedWorkflowKind === 'hdr') {
      return `${this.workflowHdrMergeMode === 'natural-fusion' ? '自然曝光融合' : '32F 浮点合成'} · 去鬼影 ${
        Math.round(this.workflowHdrDeghostStrength)}`;
    }
    if (this.selectedWorkflowKind === 'focus-stack') {
      return `边缘过渡 ${Math.round(this.workflowFocusSmoothing)}`;
    }
    if (this.selectedWorkflowKind === 'stack') {
      return this.workflowStackIntentLabel(this.workflowStackIntent);
    }
    if (this.selectedWorkflowKind === 'panorama') {
      return `${this.workflowProjectionLabel(this.workflowPanoramaProjection)} · ${
        this.workflowPanoramaCropToContent ? '自动裁切' : '保留完整画布'} · ` +
        `地平线 ${this.workflowPanoramaHorizonDegrees.toFixed(1)}° · ` +
        `${this.workflowPanoramaControlPoints.length} 个控制点`;
    }
    if (this.selectedWorkflowKind === 'milky-way-star-reduction') {
      return `半径 ${this.workflowStarRadius.toFixed(1)} · 强度 ${Math.round(this.workflowStarStrength)}`;
    }
    if (this.selectedWorkflowKind === 'timelapse') {
      return `${Math.round(this.workflowTimelapseFps)} fps · ${
        this.workflowTimelapseOutputFormat === 'mp4' ? 'H.264 MP4' : 'PNG 序列'}`;
    }
    return '智能默认';
  }

  @Builder
  private workflowRecipeControls() {
    Column({ space: 12 }) {
      if (this.selectedWorkflowKind === 'hdr') {
        Text('合成模式')
          .fontSize(LUMEN_METRICS.fontSm)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.themeTokens().textPrimary)
          .width('100%')
        Row({ space: 8 }) {
          this.workflowChoiceButton('自然曝光融合', this.workflowHdrMergeMode === 'natural-fusion', () => {
            this.workflowHdrMergeMode = 'natural-fusion';
          })
          this.workflowChoiceButton('32F HDR', this.workflowHdrMergeMode === 'radiance-32f', () => {
            this.workflowHdrMergeMode = 'radiance-32f';
          })
        }
        .width('100%')
        this.workflowParameterSlider('自然度', this.workflowHdrToneCompression, 0, 100, (value: number) => {
          this.workflowHdrToneCompression = value;
        })
        this.workflowParameterSlider('运动去鬼影', this.workflowHdrDeghostStrength, 0, 100, (value: number) => {
          this.workflowHdrDeghostStrength = value;
        })
        Text(this.workflowHdrMergeMode === 'natural-fusion'
          ? '直接融合适曝区域，交付自然观感 PNG。'
          : '同时交付显示预览 PNG 与 RGB Float32 PFM 合成缓存；当前输入精度取决于系统图像解码结果。')
          .fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.themeTokens().textTertiary)
          .width('100%')
      } else if (this.selectedWorkflowKind === 'focus-stack') {
        this.workflowParameterSlider('边缘过渡', this.workflowFocusSmoothing, 0, 100, (value: number) => {
          this.workflowFocusSmoothing = value;
        })
      } else if (this.selectedWorkflowKind === 'milky-way-star-reduction') {
        this.workflowParameterSlider('缩星半径', this.workflowStarRadius, 0.5, 8, (value: number) => {
          this.workflowStarRadius = Math.round(value * 10) / 10;
        }, 0.1)
        this.workflowParameterSlider('缩星强度', this.workflowStarStrength, 0, 100, (value: number) => {
          this.workflowStarStrength = value;
        })
        this.workflowParameterSlider('轨迹候选灵敏度', this.workflowMilkyWayTransientSensitivity, 0, 100,
          (value: number) => {
            this.workflowMilkyWayTransientSensitivity = Math.round(value);
          })
        Text('3 张以上星空帧会按星空坐标配准后检测时序离群的细长轨迹；结果只称“轨迹候选”，不猜测飞机、卫星或流星。')
          .fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.themeTokens().textTertiary)
          .width('100%')
          .maxLines(3)
      } else if (this.selectedWorkflowKind === 'timelapse') {
        this.workflowParameterSlider('帧率', this.workflowTimelapseFps, 12, 60, (value: number) => {
          this.workflowTimelapseFps = Math.round(value);
        })
        this.workflowParameterSlider('去闪强度', this.workflowTimelapseDeflickerStrength, 0, 100,
          (value: number) => {
            this.workflowTimelapseDeflickerStrength = Math.round(value);
          })
        this.workflowParameterSlider('稳定强度', this.workflowTimelapseStabilizationStrength, 0, 100,
          (value: number) => {
            this.workflowTimelapseStabilizationStrength = Math.round(value);
          })
        Text('序列分析')
          .fontSize(LUMEN_METRICS.fontSm)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.themeTokens().textPrimary)
          .width('100%')
        this.workflowParameterSlider('中央测光范围 · %', this.workflowTimelapseLuminanceRoiPercent, 10, 100,
          (value: number) => {
            this.workflowTimelapseLuminanceRoiPercent = Math.round(value);
          })
        Row({ space: 8 }) {
          this.workflowChoiceButton('自动剔除坏帧', this.workflowTimelapseBadFramePolicy === 'exclude', () => {
            this.workflowTimelapseBadFramePolicy = 'exclude';
          })
          this.workflowChoiceButton('保留并记录', this.workflowTimelapseBadFramePolicy === 'keep', () => {
            this.workflowTimelapseBadFramePolicy = 'keep';
          })
        }
        .width('100%')
        Text(this.timelapseSafeCropEstimate())
          .fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.themeTokens().textTertiary)
          .width('100%')
        Text('调色关键帧')
          .fontSize(LUMEN_METRICS.fontSm)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.themeTokens().textPrimary)
          .width('100%')
        Scroll() {
          Row({ space: 8 }) {
            ForEach(this.workflowTimelapseKeyframes,
              (keyframe: TimelapseKeyframe, index: number) => {
                this.workflowChoiceButton(
                  this.timelapseKeyframeLabel(keyframe),
                  this.workflowTimelapseSelectedKeyframeIndex === index,
                  () => {
                    this.workflowTimelapseSelectedKeyframeIndex = index;
                  }
                )
              },
              (keyframe: TimelapseKeyframe, index: number) => `${keyframe.position}-${index}`)
          }
        }
        .width('100%')
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)

        this.workflowParameterSlider('曝光 · EV', this.selectedTimelapseKeyframe().exposureEv, -5, 5,
          (value: number) => {
            this.updateTimelapseKeyframe(
              this.workflowTimelapseSelectedKeyframeIndex, 'exposure', Math.round(value * 10) / 10
            );
          }, 0.1)
        this.workflowParameterSlider('色温', this.selectedTimelapseKeyframe().temperature, -100, 100,
          (value: number) => {
            this.updateTimelapseKeyframe(this.workflowTimelapseSelectedKeyframeIndex, 'temperature', Math.round(value));
          })
        this.workflowParameterSlider('色调', this.selectedTimelapseKeyframe().tint, -100, 100,
          (value: number) => {
            this.updateTimelapseKeyframe(this.workflowTimelapseSelectedKeyframeIndex, 'tint', Math.round(value));
          })
        this.ghostButton(this.workflowTimelapseGradeAdvancedExpanded ? '收起局部与明暗' : '局部与明暗 · 6 项', () => {
          this.workflowTimelapseGradeAdvancedExpanded = !this.workflowTimelapseGradeAdvancedExpanded;
        })
        if (this.workflowTimelapseGradeAdvancedExpanded) {
          this.workflowParameterSlider('对比度', this.selectedTimelapseKeyframe().contrast, -100, 100,
            (value: number) => {
              this.updateTimelapseKeyframe(this.workflowTimelapseSelectedKeyframeIndex, 'contrast', Math.round(value));
            })
          this.workflowParameterSlider('整体饱和度', this.selectedTimelapseKeyframe().saturation, -100, 100,
            (value: number) => {
              this.updateTimelapseKeyframe(this.workflowTimelapseSelectedKeyframeIndex, 'saturation', Math.round(value));
            })
          this.workflowParameterSlider('高光', this.selectedTimelapseKeyframe().highlights, -100, 100,
            (value: number) => {
              this.updateTimelapseKeyframe(this.workflowTimelapseSelectedKeyframeIndex, 'highlights', Math.round(value));
            })
          this.workflowParameterSlider('阴影', this.selectedTimelapseKeyframe().shadows, -100, 100,
            (value: number) => {
              this.updateTimelapseKeyframe(this.workflowTimelapseSelectedKeyframeIndex, 'shadows', Math.round(value));
            })
          this.workflowParameterSlider('蓝色 HSL 饱和度', this.selectedTimelapseKeyframe().blueSaturation, -100, 100,
            (value: number) => {
              this.updateTimelapseKeyframe(this.workflowTimelapseSelectedKeyframeIndex, 'blueSaturation',
                Math.round(value));
            })
          this.workflowParameterSlider('天空局部曝光 · EV', this.selectedTimelapseKeyframe().skyExposureEv, -3, 3,
            (value: number) => {
              this.updateTimelapseKeyframe(this.workflowTimelapseSelectedKeyframeIndex, 'skyExposure',
                Math.round(value * 10) / 10);
            }, 0.1)
        }

        this.workflowParameterSlider('新增位置 · %', this.workflowTimelapseNewKeyframePosition, 1, 99,
          (value: number) => {
            this.workflowTimelapseNewKeyframePosition = Math.round(value);
          })
        Row({ space: 8 }) {
          this.primaryButton('添加关键帧', this.workflowTimelapseKeyframes.length < 24, () => {
            this.addTimelapseKeyframe();
          })
          if (this.selectedTimelapseKeyframe().position > 0.0001 &&
            this.selectedTimelapseKeyframe().position < 0.9999) {
            this.ghostButton('删除当前', () => {
              this.removeTimelapseKeyframe(this.workflowTimelapseSelectedKeyframeIndex);
            })
          }
        }
        .width('100%')
        Text('输出')
          .fontSize(LUMEN_METRICS.fontSm)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.themeTokens().textPrimary)
          .width('100%')
        Row({ space: 8 }) {
          this.workflowChoiceButton('H.264 MP4', this.workflowTimelapseOutputFormat === 'mp4', () => {
            this.workflowTimelapseOutputFormat = 'mp4';
            this.workflowOutputColorProfile = 'sRGB';
          })
          this.workflowChoiceButton('PNG 序列', this.workflowTimelapseOutputFormat === 'image-sequence', () => {
            this.workflowTimelapseOutputFormat = 'image-sequence';
          })
        }
        .width('100%')
        Text(this.workflowTimelapseOutputFormat === 'mp4'
          ? '完成去闪与稳定后，在本机编码为标准 H.264 MP4。'
          : '保留每一帧无损 PNG 与帧清单，便于继续精细处理。')
          .fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.themeTokens().textTertiary)
          .width('100%')
      } else if (this.selectedWorkflowKind === 'stack') {
        Text(`目标 · ${this.workflowStackIntentLabel(this.workflowStackIntent)}`)
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.themeTokens().textSecondary)
          .width('100%')
        Row({ space: 7 }) {
          this.workflowChoiceButton('降噪', this.workflowStackIntent === 'denoise', () => {
            this.selectWorkflowStackIntent('denoise');
          })
          this.workflowChoiceButton('长曝光', this.workflowStackIntent === 'long-exposure', () => {
            this.selectWorkflowStackIntent('long-exposure');
          })
        }
        .width('100%')
        Row({ space: 7 }) {
          this.workflowChoiceButton('移除运动对象', this.workflowStackIntent === 'remove-people', () => {
            this.selectWorkflowStackIntent('remove-people');
          })
          this.workflowChoiceButton('星轨 / 光轨', this.workflowStackIntent === 'light-trails', () => {
            this.selectWorkflowStackIntent('light-trails');
          })
        }
        .width('100%')
        if (this.workflowStackIntent === 'denoise') {
          this.workflowParameterSlider('离群值剔除', this.workflowStackOutlierRejection, 0, 100, (value: number) => {
            this.workflowStackOutlierRejection = value;
          })
          Text('围绕中位数剔除热像素、飞鸟和偶发运动，再对保留样本平均。')
            .fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.themeTokens().textTertiary)
            .width('100%')
        } else if (this.workflowStackIntent === 'long-exposure') {
          this.workflowParameterSlider('运动平滑', this.workflowStackMotionSmoothing, 0, 100, (value: number) => {
            this.workflowStackMotionSmoothing = value;
          })
          this.workflowParameterSlider('单帧曝光（秒）', this.workflowStackFrameExposureSeconds, 0.1, 60,
            (value: number) => {
              this.workflowStackFrameExposureSeconds = value;
            }, 0.1)
          Text(`当前选择约等效 ${(
            this.workflowStackFrameExposureSeconds * Math.max(1, this.workflowReviewIncludedCount())
          ).toFixed(1)} 秒曝光`)
            .fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.themeTokens().textTertiary)
            .width('100%')
        } else if (this.workflowStackIntent === 'remove-people') {
          this.workflowParameterSlider('移动对象灵敏度', this.workflowStackObjectSensitivity, 0, 100,
            (value: number) => {
              this.workflowStackObjectSensitivity = value;
            })
          Text('先从已配准序列识别运动区域；默认用中位背景移除，完成后可逐项改为保留并重新计算。')
            .fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.themeTokens().textTertiary)
            .width('100%')
        } else {
          this.workflowParameterSlider('轨迹断点修补', this.workflowStackTrailGapRepairRadius, 0, 3,
            (value: number) => {
              this.workflowStackTrailGapRepairRadius = value;
            })
          Text('最大值轨迹合成后，仅在双侧轨迹端点成立时修补小断点。')
            .fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.themeTokens().textTertiary)
            .width('100%')
        }
      } else if (this.selectedWorkflowKind === 'panorama') {
        Text(`投影 · ${this.workflowProjectionLabel(this.workflowPanoramaProjection)}`)
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.themeTokens().textSecondary)
          .width('100%')
        Row({ space: 7 }) {
          this.workflowChoiceButton('自动', this.workflowPanoramaProjection === 'auto', () => {
            this.workflowPanoramaProjection = 'auto';
          })
          this.workflowChoiceButton('透视', this.workflowPanoramaProjection === 'perspective', () => {
            this.workflowPanoramaProjection = 'perspective';
          })
          this.workflowChoiceButton('柱面', this.workflowPanoramaProjection === 'cylindrical', () => {
            this.workflowPanoramaProjection = 'cylindrical';
          })
          this.workflowChoiceButton('球面', this.workflowPanoramaProjection === 'spherical', () => {
            this.workflowPanoramaProjection = 'spherical';
          })
        }
        .width('100%')
        Row({ space: 7 }) {
          this.workflowChoiceButton('自动裁切', this.workflowPanoramaCropToContent, () => {
            this.workflowPanoramaCropToContent = true;
          })
          this.workflowChoiceButton('保留完整画布', !this.workflowPanoramaCropToContent, () => {
            this.workflowPanoramaCropToContent = false;
          })
        }
        .width('100%')
        this.workflowParameterSlider('地平线 · °', this.workflowPanoramaHorizonDegrees, -15, 15,
          (value: number) => {
            this.workflowPanoramaHorizonDegrees = Math.round(value * 10) / 10;
          }, 0.1)
        Text('控制点 · 自动匹配失败或近景视差时使用')
          .fontSize(LUMEN_METRICS.fontSm)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.themeTokens().textPrimary)
          .width('100%')
        Text(this.panoramaCurrentPairLabel())
          .fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.themeTokens().textSecondary)
          .width('100%')
          .maxLines(1)
        Row({ space: 7 }) {
          this.ghostButton('上一素材对', () => {
            this.movePanoramaPairCursor(-1);
          })
          this.ghostButton('下一素材对', () => {
            this.movePanoramaPairCursor(1);
          })
          this.ghostButton('添加控制点', () => {
            this.addPanoramaControlPoint();
          })
        }
        .width('100%')
        if (this.selectedPanoramaControlPoint() !== undefined) {
          Text(`控制点 ${this.workflowPanoramaSelectedControlIndex + 1} / ` +
            `${this.workflowPanoramaControlPoints.length}`)
            .fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.themeTokens().textSecondary)
            .width('100%')
          Row({ space: 7 }) {
            this.ghostButton('上一个点', () => {
              this.selectPanoramaControlPoint(-1);
            })
            this.ghostButton('下一个点', () => {
              this.selectPanoramaControlPoint(1);
            })
            this.ghostButton('删除当前', () => {
              this.removeSelectedPanoramaControlPoint();
            })
          }
          .width('100%')
          Scroll() {
            Row({ space: 10 }) {
              this.panoramaControlTouchPreview(true)
              this.panoramaControlTouchPreview(false)
            }
          }
          .width('100%')
          .height(140)
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          Row() {
            Text('直接点击两张预览中的同一处细节')
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.themeTokens().textTertiary)
              .layoutWeight(1)
              .maxLines(1)
            this.ghostButton(this.workflowPanoramaPrecisionExpanded ? '收起精确坐标' : '精确坐标', () => {
              this.workflowPanoramaPrecisionExpanded = !this.workflowPanoramaPrecisionExpanded;
            })
          }
          .width('100%')
          if (this.workflowPanoramaPrecisionExpanded) {
            this.workflowParameterSlider(
              `${this.panoramaIncludedAssetName(
                (this.selectedPanoramaControlPoint() as PanoramaControlPoint).referenceAssetId
              )} · X`,
              (this.selectedPanoramaControlPoint() as PanoramaControlPoint).referenceX * 100,
              0, 100, (value: number) => this.updatePanoramaControlPoint('referenceX', value)
            )
            this.workflowParameterSlider('参考图 · Y',
              (this.selectedPanoramaControlPoint() as PanoramaControlPoint).referenceY * 100,
              0, 100, (value: number) => this.updatePanoramaControlPoint('referenceY', value))
            this.workflowParameterSlider(
              `${this.panoramaIncludedAssetName(
                (this.selectedPanoramaControlPoint() as PanoramaControlPoint).currentAssetId
              )} · X`,
              (this.selectedPanoramaControlPoint() as PanoramaControlPoint).currentX * 100,
              0, 100, (value: number) => this.updatePanoramaControlPoint('currentX', value)
            )
            this.workflowParameterSlider('当前图 · Y',
              (this.selectedPanoramaControlPoint() as PanoramaControlPoint).currentY * 100,
              0, 100, (value: number) => this.updatePanoramaControlPoint('currentY', value))
          }
          Text('同一素材对至少添加两处相距较远的细节；需要时再展开精确坐标微调。')
            .fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.themeTokens().textTertiary)
            .width('100%')
        }
      }
      Text('输出色彩空间')
        .fontSize(LUMEN_METRICS.fontSm)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.themeTokens().textPrimary)
        .width('100%')
      if (this.selectedWorkflowKind === 'timelapse' && this.workflowTimelapseOutputFormat === 'mp4') {
        Row({ space: 7 }) {
          this.workflowChoiceButton('sRGB', true, () => {
            this.workflowOutputColorProfile = 'sRGB';
          })
          Text('H.264 MP4 当前只安全交付 sRGB')
            .fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.themeTokens().textTertiary)
        }
        .width('100%')
      } else {
        Row({ space: 7 }) {
          this.workflowChoiceButton('sRGB', this.workflowOutputColorProfile === 'sRGB', () => {
            this.workflowOutputColorProfile = 'sRGB';
          })
          this.workflowChoiceButton('Display P3', this.workflowOutputColorProfile === 'Display P3', () => {
            this.workflowOutputColorProfile = 'Display P3';
          })
          this.workflowChoiceButton('Adobe RGB', this.workflowOutputColorProfile === 'Adobe RGB (1998)', () => {
            this.workflowOutputColorProfile = 'Adobe RGB (1998)';
          })
        }
        .width('100%')
        Text(this.workflowOutputColorProfile === 'sRGB'
          ? 'sRGB 支持超大成片的条带输出。'
          : 'Display P3 与 Adobe RGB 适用于不超过 1200 万像素的成片；更大的结果请改用 sRGB。')
          .fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.themeTokens().textTertiary)
          .width('100%')
          .maxLines(2)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private workflowRecipeSection() {
    Column({ space: 12 }) {
      Row({ space: 10 }) {
        Column({ space: 2 }) {
          Text('处理配方')
            .fontSize(LUMEN_METRICS.fontSm)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.themeTokens().textPrimary)
          Text(this.workflowRecipeSummary())
            .fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.themeTokens().textTertiary)
            .maxLines(1)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        LumenIcon({
          name: this.workflowRecipeExpanded ? 'up' : 'down',
          iconSize: 18,
          color: this.themeTokens().icon
        })
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 10, bottom: 10 })
      .borderRadius(LUMEN_METRICS.radiusSm)
      .backgroundColor(this.themeTokens().panelMuted)
      .onClick(() => {
        this.workflowRecipeExpanded = !this.workflowRecipeExpanded;
      })

      if (this.workflowRecipeExpanded) {
        this.workflowRecipeControls()
      }
    }
    .width('100%')
  }

  @Builder
  private workflowStartDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.themeTokens().shadow)
        .onClick(() => {
          if (!this.workflowInFlight) {
            this.clearWorkflowReview();
            this.workflowRecomputeSourceTaskId = '';
            this.workflowRecomputeSourceLayerId = '';
            this.selectedWorkflowKind = '';
          }
        })

      Column() {
        Column({ space: 5 }) {
          Text(this.selectedWorkflowTitle())
            .fontSize(LUMEN_METRICS.fontXl)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.themeTokens().textPrimary)
          Text((this.workflowRecomputeSourceTaskId !== '' || this.workflowRecomputeSourceLayerId !== '')
            ? (this.workflowRecomputeSourceLayerId !== ''
              ? '可调整参与素材、参考帧和参数；原任务、原结果与项目历史不会被覆盖。'
              : '修改参数并重新计算；原任务、原结果和项目历史不会被覆盖。')
            : (this.workflowPendingAssetSetId === ''
              ? '选择素材后会先检查清晰度与曝光，再建立可继续精修的本地项目。'
              : '确认参与素材与参考帧；其余步骤会按当前配方自动完成。'))
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.themeTokens().textTertiary)
            .maxLines(2)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ left: 22, right: 22, top: 20, bottom: 16 })
        .border({ width: { bottom: 1 }, color: this.themeTokens().divider })

        Column({ space: 14 }) {
          this.importInfoRow('需要', this.selectedWorkflowInput())
          this.importInfoRow('得到', this.selectedWorkflowResult())
          this.workflowRecipeSection()

          if (this.workflowPendingAssetSetId !== '' || this.workflowRevisionAssetSetId !== '') {
            Row() {
              Text(`素材检查 · ${this.workflowReviewIncludedCount()}/${this.workflowReviewAssets.length} 张参与`)
                .fontSize(LUMEN_METRICS.fontSm)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.themeTokens().textPrimary)
              Blank()
              Text('轻触勾选 · 上下拖动排序')
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.themeTokens().textTertiary)
            }
            .width('100%')

            if (this.workflowReviewGroupingSummary !== '') {
              Row({ space: 8 }) {
                Text(this.workflowReviewGroupingSummary)
                  .layoutWeight(1)
                  .fontSize(LUMEN_METRICS.fontXs)
                  .fontColor(this.themeTokens().textSecondary)
                  .maxLines(2)
                if (this.workflowReviewCanApplyRecommendedGroup()) {
                  Button('采用建议组')
                    .height(32)
                    .padding({ left: 11, right: 11 })
                    .fontSize(LUMEN_METRICS.fontXs)
                    .fontColor(this.themeTokens().accentText)
                    .borderRadius(9)
                    .backgroundColor(this.themeTokens().accent)
                    .onClick(() => this.applyWorkflowRecommendedGroup())
                }
              }
              .width('100%')
              .padding({ left: 10, right: 10, top: 8, bottom: 8 })
              .borderRadius(LUMEN_METRICS.radiusSm)
              .backgroundColor(this.themeTokens().panelMuted)
            }

            Scroll() {
              Column({ space: 6 }) {
                ForEach(this.workflowReviewAssets, (asset: WorkflowAsset) => {
                  this.workflowAssetReviewRow(asset)
                }, (asset: WorkflowAsset): string => asset.assetId)
              }
              .width('100%')
            }
            .width('100%')
            .height(260)
            .scrollBar(BarState.Auto)
          }

          if (this.workflowStatusMessage !== '') {
            Text(this.workflowStatusMessage)
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.themeTokens().textTertiary)
              .width('100%')
              .maxLines(2)
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding(22)

        Row({ space: LUMEN_METRICS.spaceSm }) {
          Blank()
          this.ghostButton('取消', () => {
            if (!this.workflowInFlight) {
              this.clearWorkflowReview();
              this.workflowRecomputeSourceTaskId = '';
              this.workflowRecomputeSourceLayerId = '';
              this.selectedWorkflowKind = '';
            }
          })
          this.primaryButton(this.workflowInFlight ? '正在准备' :
            ((this.workflowRecomputeSourceTaskId !== '' || this.workflowRecomputeSourceLayerId !== '') ? '按新配方重新计算' :
              (this.workflowPendingAssetSetId === '' ? '选择素材' : '开始处理')),
          !this.workflowInFlight && (
            this.workflowRecomputeSourceTaskId !== '' ||
            (this.workflowRecomputeSourceLayerId !== '' && this.workflowReviewCanStart()) ||
            (this.workflowRecomputeSourceTaskId === '' && this.workflowRecomputeSourceLayerId === '' &&
              (this.workflowPendingAssetSetId === '' || this.workflowReviewCanStart()))
          ), () => {
            if (this.workflowRecomputeSourceTaskId !== '' || this.workflowRecomputeSourceLayerId !== '') {
              void this.confirmWorkflowRecompute();
            } else if (this.workflowPendingAssetSetId === '') {
              void this.startSelectedWorkflow();
            } else {
              void this.confirmSelectedWorkflow();
            }
          })
        }
        .width('100%')
        .padding({ left: 22, right: 22, top: 14, bottom: 14 })
        .border({ width: { top: 1 }, color: this.themeTokens().divider })
      }
      .width(this.responsiveModalWidth(580))
      .borderRadius(14)
      .backgroundColor(this.themeTokens().panelElevated)
      .border({ width: 1, color: this.themeTokens().border })
      .clip(true)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private workflowParameterSlider(label: string, value: number, minimum: number, maximum: number,
    action: (value: number) => void, step: number = 1) {
    Column({ space: 6 }) {
      Row() {
        Text(label)
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.themeTokens().textSecondary)
        Blank()
        Text(step < 1 ? value.toFixed(1) : `${Math.round(value)}`)
          .fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.themeTokens().textPrimary)
      }
      .width('100%')
      Slider({ value, min: minimum, max: maximum, step })
        .width('100%')
        .selectedColor(this.themeTokens().accent)
        .onChange((nextValue: number) => action(nextValue))
    }
    .width('100%')
  }

  @Builder
  private deepSpaceInfoDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.themeTokens().shadow)
        .onClick(() => {
          this.showDeepSpaceInfo = false;
        })

      Column({ space: 16 }) {
        Column({ space: 6 }) {
          Text('深空摄影路线')
            .fontSize(LUMEN_METRICS.fontXl)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.themeTokens().textPrimary)
          Text('深空需要校准帧、星点配准、拒绝图和高位深积分，是独立专业工作台。')
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.themeTokens().textSecondary)
            .maxLines(3)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        Text('路线包含 Light / Dark / Flat / Bias 分类、FITS 与相机 RAW、星点评分、积分、Drizzle、背景梯度和窄带组合。当前版本仅提供路线说明，不会创建处理任务。')
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.themeTokens().textTertiary)
          .lineHeight(22)

        Row() {
          Blank()
          this.primaryButton('知道了', true, () => {
            this.showDeepSpaceInfo = false;
          })
        }
        .width('100%')
      }
      .width(this.responsiveModalWidth(560))
      .padding(22)
      .borderRadius(14)
      .backgroundColor(this.themeTokens().panelElevated)
      .border({ width: 1, color: this.themeTokens().border })
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private deleteProjectDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.themeTokens().shadow)

      Column({ space: 18 }) {
        Column({ space: 6 }) {
          Text('删除这个项目？')
            .fontSize(LUMEN_METRICS.fontXl)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.themeTokens().textPrimary)
          Text('项目、撤销历史、专属任务、素材副本与输出会一并清理；仍被其他项目引用的文件会保留。')
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.themeTokens().textTertiary)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        Row({ space: LUMEN_METRICS.spaceSm }) {
          Blank()
          this.ghostButton('取消', () => {
            if (!this.projectDeleteBusy) {
              this.pendingDeleteProjectId = '';
            }
          })
          Button(this.projectDeleteBusy ? '正在删除' : '删除')
            .height(40)
            .fontSize(LUMEN_METRICS.fontMd)
            .fontColor(Color.White)
            .backgroundColor(this.themeTokens().danger)
            .borderRadius(LUMEN_METRICS.radiusMd)
            .enabled(!this.projectDeleteBusy)
            .onClick(() => {
              this.confirmDeleteProject();
            })
        }
        .width('100%')
      }
      .width(this.responsiveModalWidth(460))
      .padding(22)
      .borderRadius(14)
      .backgroundColor(this.themeTokens().panelElevated)
      .border({ width: 1, color: this.themeTokens().border })
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private exportDeliveryDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.themeTokens().shadow)
        .onClick(() => {
          if (!this.exportDeliveryBusy) {
            this.showExportDeliveryDialog = false;
          }
        })

      Column({ space: 18 }) {
        Column({ space: 5 }) {
          Text('成片已导出')
            .fontSize(LUMEN_METRICS.fontXl)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.themeTokens().textPrimary)
          Text(`${this.lastExportFormat} · ${this.exportDeliveryMessage}`)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.themeTokens().textTertiary)
            .maxLines(2)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        Row({ space: 10 }) {
          Button('保存到图库')
            .layoutWeight(1)
            .height(44)
            .fontSize(LUMEN_METRICS.fontMd)
            .fontColor(this.themeTokens().textPrimary)
            .borderRadius(LUMEN_METRICS.radiusMd)
            .backgroundColor(this.themeTokens().control)
            .enabled(!this.exportDeliveryBusy)
            .onClick(() => {
              void this.saveLastExportToGallery();
            })
          Button('系统分享')
            .layoutWeight(1)
            .height(44)
            .fontSize(LUMEN_METRICS.fontMd)
            .fontColor(this.themeTokens().accentText)
            .borderRadius(LUMEN_METRICS.radiusMd)
            .backgroundColor(this.themeTokens().accent)
            .enabled(!this.exportDeliveryBusy)
            .onClick(() => {
              void this.shareLastExport();
            })
        }
        .width('100%')

        if (this.exportDeliveryFailed) {
          Button('反馈此问题')
            .width('100%')
            .height(40)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.themeTokens().danger)
            .borderRadius(LUMEN_METRICS.radiusMd)
            .backgroundColor(this.themeTokens().dangerBg)
            .onClick(() => {
              this.openIssueFeedback(
                '成片交付失败',
                `项目：${this.editorSession.document.projectName}\n格式：${this.lastExportFormat}\n问题：${this.exportDeliveryMessage}`,
                'importExport'
              );
            })
        }

        Button('完成')
          .width('100%')
          .height(40)
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.themeTokens().textSecondary)
          .borderRadius(LUMEN_METRICS.radiusMd)
          .backgroundColor(this.themeTokens().control)
          .enabled(!this.exportDeliveryBusy)
          .onClick(() => {
            this.showExportDeliveryDialog = false;
          })
      }
      .width(this.responsiveModalWidth(470))
      .padding(22)
      .borderRadius(14)
      .backgroundColor(this.themeTokens().panelElevated)
      .border({ width: 1, color: this.themeTokens().border })
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private editorExportDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.themeTokens().shadow)

      Column() {
        Row() {
          Column({ space: 3 }) {
            Text('导出设置')
              .fontSize(LUMEN_METRICS.fontXl)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.themeTokens().textPrimary)
            Text(`全部可见图层 · ${this.getDocumentSizeText()}`)
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.themeTokens().textTertiary)
          }
          .alignItems(HorizontalAlign.Start)
          Blank()
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 18, bottom: 16 })
        .border({ width: { bottom: 1 }, color: this.themeTokens().divider })

        Row({ space: 18 }) {
          Stack({ alignContent: Alignment.Center }) {
            if (this.hasRenderableImage() && this.getExportPreviewUri() !== '') {
              Image(this.displayImageUri(this.getExportPreviewUri()))
                .width('100%')
                .height('100%')
                .objectFit(ImageFit.Cover)
            } else if (this.hasRenderableImage()) {
              Column({ space: 6 }) {
                LoadingProgress()
                  .width(22)
                  .height(22)
                  .color(this.themeTokens().accent)
                Text('正在生成预览')
                  .fontSize(10)
                  .fontColor(this.themeTokens().textTertiary)
              }
            } else {
              LumenIcon({ name: 'layers', iconSize: 30, color: this.themeTokens().icon })
            }
          }
          .width(160)
          .height(112)
          .borderRadius(LUMEN_METRICS.radiusSm)
          .backgroundColor(this.themeTokens().workspace)
          .clip(true)

          Column({ space: 12 }) {
            Text('文件格式')
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.themeTokens().textTertiary)
              .width('100%')

            Row({ space: 8 }) {
              Button('JPEG')
                .layoutWeight(1)
                .height(36)
                .fontSize(LUMEN_METRICS.fontSm)
                .fontColor(this.exportFormat === 'JPEG' ? this.themeTokens().accentText : this.themeTokens().textPrimary)
                .borderRadius(LUMEN_METRICS.radiusSm)
                .backgroundColor(this.exportFormat === 'JPEG' ? this.themeTokens().accent : this.themeTokens().control)
                .onClick(() => {
                  this.exportFormat = 'JPEG';
                })
              Button('PNG')
                .layoutWeight(1)
                .height(36)
                .fontSize(LUMEN_METRICS.fontSm)
                .fontColor(this.exportFormat === 'PNG' ? this.themeTokens().accentText : this.themeTokens().textPrimary)
                .borderRadius(LUMEN_METRICS.radiusSm)
                .backgroundColor(this.exportFormat === 'PNG' ? this.themeTokens().accent : this.themeTokens().control)
                .onClick(() => {
                  this.exportFormat = 'PNG';
                })
              Button('TIFF')
                .layoutWeight(1)
                .height(36)
                .fontSize(LUMEN_METRICS.fontSm)
                .fontColor(this.exportFormat === 'TIFF' ? this.themeTokens().accentText : this.themeTokens().textPrimary)
                .borderRadius(LUMEN_METRICS.radiusSm)
                .backgroundColor(this.exportFormat === 'TIFF' ? this.themeTokens().accent : this.themeTokens().control)
                .onClick(() => {
                  this.exportFormat = 'TIFF';
                  this.exportColorProfile = 'sRGB';
                })
            }
            .width('100%')

            Text('输出尺寸 · 0 表示原尺寸 / 保持比例')
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.themeTokens().textTertiary)
              .width('100%')
            Row({ space: 8 }) {
              Column({ space: 3 }) {
                Text('宽')
                  .fontSize(10)
                  .fontColor(this.themeTokens().textTertiary)
                  .width('100%')
                TextInput({ text: this.exportWidthText, placeholder: '0' })
                  .height(34)
                  .type(InputType.Number)
                  .fontSize(LUMEN_METRICS.fontXs)
                  .backgroundColor(this.themeTokens().control)
                  .borderRadius(LUMEN_METRICS.radiusSm)
                  .onChange((value: string) => {
                    this.exportWidthText = value;
                  })
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)
              Column({ space: 3 }) {
                Text('高')
                  .fontSize(10)
                  .fontColor(this.themeTokens().textTertiary)
                  .width('100%')
                TextInput({ text: this.exportHeightText, placeholder: '0' })
                  .height(34)
                  .type(InputType.Number)
                  .fontSize(LUMEN_METRICS.fontXs)
                  .backgroundColor(this.themeTokens().control)
                  .borderRadius(LUMEN_METRICS.radiusSm)
                  .onChange((value: string) => {
                    this.exportHeightText = value;
                  })
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)
            }
            .width('100%')

            if (this.exportFormat === 'JPEG') {
              Column({ space: 5 }) {
                this.importInfoRow('质量', `${Math.round(this.exportQuality)}%`)
                Slider({ value: this.exportQuality, min: 50, max: 100, step: 1 })
                  .width('100%')
                  .selectedColor(this.themeTokens().accent)
                  .onChange((value: number) => {
                    this.exportQuality = value;
                  })
              }
              .width('100%')
            } else {
              Button(this.exportTransparentBackground ? '透明背景 · 开' : '透明背景 · 关')
                .width('100%')
                .height(36)
                .fontSize(LUMEN_METRICS.fontSm)
                .fontColor(this.themeTokens().textPrimary)
                .borderRadius(LUMEN_METRICS.radiusSm)
                .backgroundColor(this.exportTransparentBackground ? this.themeTokens().controlActive : this.themeTokens().control)
                .onClick(() => {
                  this.exportTransparentBackground = !this.exportTransparentBackground;
                })
            }

            this.importInfoRow('位深', this.exportFormat === 'TIFF'
              ? '16 位容器 · 当前画布有效精度 8 位/通道' : '8 位/通道')
            if (this.exportFormat === 'TIFF') {
              Text('TIFF 以 16 位整数容器写入，便于继续后期；文件容器位深不会提升原始素材的有效精度。')
                .width('100%')
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.themeTokens().textTertiary)
                .maxLines(3)
            }
            Text('输出色彩空间')
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.themeTokens().textTertiary)
              .width('100%')
            if (this.exportFormat === 'TIFF') {
              this.importInfoRow('Profile', 'sRGB ICC（已内嵌）')
            } else {
              Row({ space: 6 }) {
                this.workflowChoiceButton('sRGB', this.exportColorProfile === 'sRGB', () => {
                  this.exportColorProfile = 'sRGB';
                })
                this.workflowChoiceButton('Display P3', this.exportColorProfile === 'Display P3', () => {
                  this.exportColorProfile = 'Display P3';
                })
                this.workflowChoiceButton('Adobe RGB', this.exportColorProfile === 'Adobe RGB (1998)', () => {
                  this.exportColorProfile = 'Adobe RGB (1998)';
                })
              }
              .width('100%')
            }
            this.workflowParameterSlider(
              '输出锐化', this.exportOutputSharpening, 0, 100, (value: number) => {
                this.exportOutputSharpening = Math.round(value);
              }
            )
            Button(this.exportKeepMetadata ? '拍摄信息 · 保留' : '拍摄信息 · 移除')
              .width('100%')
              .height(36)
              .fontSize(LUMEN_METRICS.fontSm)
              .fontColor(this.themeTokens().textPrimary)
              .borderRadius(LUMEN_METRICS.radiusSm)
              .backgroundColor(this.themeTokens().control)
              .onClick(() => {
                this.exportKeepMetadata = !this.exportKeepMetadata;
              })
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .padding(20)

        Row({ space: LUMEN_METRICS.spaceSm }) {
          Blank()
          this.ghostButton('取消', () => {
            this.showExportDialog = false;
          })
          this.primaryButton('选择位置并导出', this.hasRenderableImage() && !this.isExporting, () => {
            this.confirmExport();
          })
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 14, bottom: 14 })
        .border({ width: { top: 1 }, color: this.themeTokens().divider })
      }
      .width(this.responsiveModalWidth(620))
      .borderRadius(LUMEN_METRICS.radiusMd)
      .backgroundColor(this.themeTokens().panelElevated)
      .border({ width: 1, color: this.themeTokens().borderStrong })
      .clip(true)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private adjustmentPresetDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.themeTokens().shadow)

      Column() {
        Row() {
          Column({ space: 3 }) {
            Text('精调预设')
              .fontSize(LUMEN_METRICS.fontXl)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.themeTokens().textPrimary)
            Text('只保存调色与细节参数，不包含裁剪、位置或蒙版。')
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.themeTokens().textTertiary)
          }
          .alignItems(HorizontalAlign.Start)
          Blank()
          this.ghostButton('关闭', () => {
            this.showAdjustmentPresetDialog = false;
          })
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 18, bottom: 16 })
        .border({ width: { bottom: 1 }, color: this.themeTokens().divider })

        Column({ space: 10 }) {
          TextInput({ placeholder: '输入新预设名称', text: this.adjustmentPresetName })
            .width('100%')
            .height(40)
            .fontSize(LUMEN_METRICS.fontSm)
            .fontColor(this.themeTokens().textPrimary)
            .backgroundColor(this.themeTokens().control)
            .borderRadius(LUMEN_METRICS.radiusSm)
            .onChange((value: string) => {
              this.adjustmentPresetName = value;
            })
          Row({ space: 8 }) {
            this.primaryButton('保存当前参数', !this.adjustmentPresetBusy && this.adjustmentPresetName.trim() !== '', () => {
              this.saveCurrentAdjustmentPreset();
            })
            this.ghostButton('导入预设', () => {
              void this.importAdjustmentPreset();
            })
          }
          .width('100%')
        }
        .width('100%')
        .padding(20)
        .border({ width: { bottom: 1 }, color: this.themeTokens().divider })

        Scroll() {
          Column({ space: 8 }) {
            if (this.adjustmentPresets.length === 0) {
              Text('还没有预设。调整照片后，在上方保存当前参数。')
                .width('100%')
                .fontSize(LUMEN_METRICS.fontSm)
                .fontColor(this.themeTokens().textTertiary)
                .padding({ top: 24, bottom: 24 })
                .textAlign(TextAlign.Center)
            }
            ForEach(this.adjustmentPresets, (preset: AdjustmentPreset) => {
              Row({ space: 8 }) {
                Column({ space: 2 }) {
                  Text(preset.name)
                    .fontSize(LUMEN_METRICS.fontSm)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.themeTokens().textPrimary)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(new Date(preset.updatedAt).toLocaleDateString())
                    .fontSize(LUMEN_METRICS.fontXs)
                    .fontColor(this.themeTokens().textTertiary)
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
                Button('应用')
                  .height(32)
                  .fontSize(LUMEN_METRICS.fontXs)
                  .fontColor(this.themeTokens().accentText)
                  .borderRadius(9)
                  .backgroundColor(this.themeTokens().accent)
                  .onClick(() => this.applyAdjustmentPreset(preset.id))
                Button('导出')
                  .height(32)
                  .fontSize(LUMEN_METRICS.fontXs)
                  .fontColor(this.themeTokens().textSecondary)
                  .borderRadius(9)
                  .backgroundColor(this.themeTokens().control)
                  .onClick(() => {
                    void this.exportAdjustmentPreset(preset.id);
                  })
                Button('删除')
                  .height(32)
                  .fontSize(LUMEN_METRICS.fontXs)
                  .fontColor(this.themeTokens().danger)
                  .borderRadius(9)
                  .backgroundColor(this.themeTokens().dangerBg)
                  .onClick(() => this.deleteAdjustmentPreset(preset.id))
              }
              .width('100%')
              .height(50)
              .padding({ left: 12, right: 12 })
              .borderRadius(LUMEN_METRICS.radiusSm)
              .backgroundColor(this.themeTokens().panelStrong)
            }, (preset: AdjustmentPreset) => `${preset.id}-${preset.updatedAt}`)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding(20)
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)

        if (this.adjustmentPresetMessage !== '') {
          Text(this.adjustmentPresetMessage)
            .width('100%')
            .fontSize(LUMEN_METRICS.fontXs)
            .fontColor(this.themeTokens().textSecondary)
            .padding({ left: 20, right: 20, top: 10, bottom: 14 })
        }
      }
      .width(this.responsiveModalWidth(560))
      .height(this.responsiveModalHeight(660, 48))
      .borderRadius(14)
      .backgroundColor(this.themeTokens().panelElevated)
      .border({ width: 1, color: this.themeTokens().borderStrong })
      .clip(true)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private lutLibraryDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.themeTokens().shadow)
        .onClick(() => {
          if (!this.lutBusy) {
            this.showLutDialog = false;
          }
        })

      Column() {
        Row() {
          Column({ space: 3 }) {
            Text('3D LUT')
              .fontSize(LUMEN_METRICS.fontXl)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.themeTokens().textPrimary)
            Text('导入标准 .cube 文件；预览与全分辨率导出使用同一套三线性渲染。')
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.themeTokens().textTertiary)
          }
          .alignItems(HorizontalAlign.Start)
          Blank()
          this.ghostButton('关闭', () => {
            if (!this.lutBusy) {
              this.showLutDialog = false;
            }
          })
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 16, bottom: 14 })
        .border({ width: { bottom: 1 }, color: this.themeTokens().divider })

        Column({ space: 12 }) {
          this.primaryButton(this.lutBusy ? '正在校验 LUT' : '导入 .cube', !this.lutBusy, () => {
            void this.importCubeLut();
          })

          if (this.cubeLuts.length === 0) {
            Column({ space: 8 }) {
              LumenIcon({ name: 'magic', iconSize: 28, color: this.themeTokens().icon })
              Text('本地还没有 LUT')
                .fontSize(LUMEN_METRICS.fontSm)
                .fontColor(this.themeTokens().textSecondary)
              Text('导入后会保存在本机，并可用于任意项目。')
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.themeTokens().textTertiary)
            }
            .justifyContent(FlexAlign.Center)
            .width('100%')
            .height(180)
          } else {
            Scroll() {
              Column({ space: 8 }) {
                ForEach(this.cubeLuts, (lut: CubeLutDescriptor) => {
                  Row({ space: 12 }) {
                    Stack() {
                      Column()
                        .width(38)
                        .height(38)
                        .linearGradient({
                          angle: 135,
                          colors: [['#2C8CFF', 0], ['#A855F7', 0.5], ['#FFB15A', 1]]
                        })
                      LumenIcon({ name: 'magic', iconSize: 18, color: '#FFFFFF' })
                    }
                    .width(38)
                    .height(38)
                    .borderRadius(10)
                    .clip(true)
                    Column({ space: 2 }) {
                      Text(lut.name)
                        .fontSize(LUMEN_METRICS.fontSm)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(this.themeTokens().textPrimary)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text(`${lut.size}³ · ${lut.inputColorSpace} · ${lut.sourceFileName}`)
                        .fontSize(LUMEN_METRICS.fontXs)
                        .fontColor(this.themeTokens().textTertiary)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                    .layoutWeight(1)
                    .alignItems(HorizontalAlign.Start)
                    if (this.selectedLayerLut()?.lutId === lut.id) {
                      Text('当前')
                        .fontSize(LUMEN_METRICS.fontXs)
                        .fontColor(this.themeTokens().accentText)
                        .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                        .borderRadius(8)
                        .backgroundColor(this.themeTokens().accent)
                    } else {
                      Button('应用')
                        .height(32)
                        .fontSize(LUMEN_METRICS.fontXs)
                        .fontColor(this.themeTokens().textPrimary)
                        .borderRadius(10)
                        .backgroundColor(this.themeTokens().control)
                        .onClick(() => this.applyCubeLut(lut))
                    }
                  }
                  .width('100%')
                  .height(58)
                  .padding({ left: 10, right: 10 })
                  .borderRadius(12)
                  .backgroundColor(this.themeTokens().panelStrong)
                }, (lut: CubeLutDescriptor) => `${lut.id}-${this.selectedLayerLut()?.lutId}`)
              }
              .width('100%')
            }
            .width('100%')
            .height(300)
            .scrollable(ScrollDirection.Vertical)
            .scrollBar(BarState.Auto)
          }

          if (this.lutMessage !== '') {
            Text(this.lutMessage)
              .width('100%')
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.lutMessage.includes('失败') || this.lutMessage.includes('无效')
                ? this.themeTokens().danger : this.themeTokens().textSecondary)
              .maxLines(3)
          }
        }
        .width('100%')
        .padding(20)
        .alignItems(HorizontalAlign.Start)
      }
      .width(this.responsiveModalWidth(580))
      .borderRadius(14)
      .backgroundColor(this.themeTokens().panelElevated)
      .border({ width: 1, color: this.themeTokens().borderStrong })
      .clip(true)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private parameterSyncCategory(label: string, name: string, selected: boolean) {
    Button(label)
      .height(34)
      .padding({ left: 12, right: 12 })
      .fontSize(LUMEN_METRICS.fontXs)
      .fontColor(selected ? this.themeTokens().accentText : this.themeTokens().textSecondary)
      .borderRadius(10)
      .backgroundColor(selected ? this.themeTokens().accent : this.themeTokens().control)
      .margin({ right: 7, bottom: 7 })
      .onClick(() => this.toggleParameterSyncCategory(name))
  }

  @Builder
  private parameterSyncDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.themeTokens().shadow)
        .onClick(() => {
          this.showParameterSyncDialog = false;
        })

      Column() {
        Row() {
          Column({ space: 3 }) {
            Text('同步同组参数')
              .fontSize(LUMEN_METRICS.fontXl)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.themeTokens().textPrimary)
            Text(`以“${this.getEditorLayerName(this.editorSession.selectedLayerId)}”为源，同步到同一组内的可编辑照片。`)
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.themeTokens().textTertiary)
              .maxLines(2)
          }
          .alignItems(HorizontalAlign.Start)
          Blank()
          this.ghostButton('关闭', () => this.showParameterSyncDialog = false)
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 16, bottom: 14 })
        .border({ width: { bottom: 1 }, color: this.themeTokens().divider })

        Column({ space: 12 }) {
          Text('同步范围')
            .width('100%')
            .fontSize(LUMEN_METRICS.fontSm)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.themeTokens().textPrimary)
          Flex({ wrap: FlexWrap.Wrap }) {
            this.parameterSyncCategory('曝光', 'exposure', this.parameterSyncSelection.exposure)
            this.parameterSyncCategory('白平衡', 'whiteBalance', this.parameterSyncSelection.whiteBalance)
            this.parameterSyncCategory('明暗', 'tone', this.parameterSyncSelection.tone)
            this.parameterSyncCategory('色彩', 'color', this.parameterSyncSelection.color)
            this.parameterSyncCategory('曲线', 'toneCurve', this.parameterSyncSelection.toneCurve)
            this.parameterSyncCategory('HSL', 'hsl', this.parameterSyncSelection.hsl)
            this.parameterSyncCategory('风光细节', 'landscapeDetail', this.parameterSyncSelection.landscapeDetail)
            this.parameterSyncCategory('3D LUT', 'lut', this.parameterSyncSelection.lut)
            this.parameterSyncCategory('镜头校正', 'lens', this.parameterSyncSelection.lens)
            this.parameterSyncCategory('透视', 'perspective', this.parameterSyncSelection.perspective)
            this.parameterSyncCategory('裁剪', 'crop', this.parameterSyncSelection.crop)
            this.parameterSyncCategory('蒙版', 'localAdjustments', this.parameterSyncSelection.localAdjustments)
          }
          .width('100%')

          if (this.parameterSyncSelection.crop || this.parameterSyncSelection.localAdjustments) {
            Text('裁剪和蒙版通常需要逐张确认；当前已主动勾选，应用后仍可单独调整。')
              .width('100%')
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.themeTokens().warning)
              .padding(10)
              .borderRadius(10)
              .backgroundColor(this.themeTokens().warningBg)
          }

          this.primaryButton('同步到同组照片', true, () => this.applyParameterSync())
          if (this.parameterSyncMessage !== '') {
            Text(this.parameterSyncMessage)
              .width('100%')
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.parameterSyncMessage.includes('失败') || this.parameterSyncMessage.includes('没有找到')
                ? this.themeTokens().danger : this.themeTokens().textSecondary)
              .maxLines(3)
          }
        }
        .width('100%')
        .padding(20)
        .alignItems(HorizontalAlign.Start)
      }
      .width(this.responsiveModalWidth(600))
      .borderRadius(14)
      .backgroundColor(this.themeTokens().panelElevated)
      .border({ width: 1, color: this.themeTokens().borderStrong })
      .clip(true)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private selectionToolButton(label: string, tool: string) {
    Button(label)
      .layoutWeight(1)
      .height(34)
      .fontSize(LUMEN_METRICS.fontXs)
      .fontColor(this.selectionBrushTool === tool ? this.themeTokens().accentText : this.themeTokens().textSecondary)
      .borderRadius(10)
      .backgroundColor(this.selectionBrushTool === tool ? this.themeTokens().accent : this.themeTokens().control)
      .onClick(() => {
        this.selectionBrushTool = tool;
        this.selectionPolygonPreviewPoints = [];
        this.selectionPixelStrokePoints = [];
        this.selectionShapeActive = false;
        this.selectionBrushMessage = tool === 'polygon' ? '逐点轻触照片，至少 3 点后完成' : '直接在照片上操作';
      })
  }

  @Builder
  private selectionCombineButton(label: string, mode: SelectionCombineMode) {
    Button(label)
      .layoutWeight(1)
      .height(32)
      .fontSize(LUMEN_METRICS.fontXs)
      .fontColor(this.selectionCombineMode === mode ? this.themeTokens().accentText : this.themeTokens().textSecondary)
      .borderRadius(9)
      .backgroundColor(this.selectionCombineMode === mode ? this.themeTokens().accent : this.themeTokens().control)
      .onClick(() => {
        this.selectionCombineMode = mode;
      })
  }

  @Builder
  private pixelColorSwatch(color: string, red: number, green: number, blue: number) {
    Button({ type: ButtonType.Circle })
      .width(30)
      .height(30)
      .backgroundColor(color)
      .border({
        width: this.selectionBrushRed === red && this.selectionBrushGreen === green && this.selectionBrushBlue === blue
          ? 3 : 1,
        color: this.selectionBrushRed === red && this.selectionBrushGreen === green && this.selectionBrushBlue === blue
          ? this.themeTokens().accent : this.themeTokens().borderStrong
      })
      .onClick(() => {
        this.selectionBrushRed = red;
        this.selectionBrushGreen = green;
        this.selectionBrushBlue = blue;
      })
  }

  @Builder
  private selectionBrushDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.themeTokens().shadow)
        .onClick(() => this.closeSelectionBrushEditor())

      Column() {
        Row() {
          Column({ space: 3 }) {
            Text('选区与像素画笔')
              .fontSize(LUMEN_METRICS.fontXl)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.themeTokens().textPrimary)
            Text('拖动或轻触建立选区；画笔和橡皮直接响应手指与 M-Pencil 压感。')
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.themeTokens().textTertiary)
          }
          .alignItems(HorizontalAlign.Start)
          Blank()
          if (this.selectionBrushBusy && this.selectionBrushCancelToken !== undefined) {
            this.ghostButton('取消处理', () => this.cancelSelectionBrushTask())
          } else {
            this.ghostButton('关闭', () => this.closeSelectionBrushEditor())
          }
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 16, bottom: 14 })
        .border({ width: { bottom: 1 }, color: this.themeTokens().divider })

        Row({ space: 16 }) {
          Column({ space: 8 }) {
            Stack({ alignContent: Alignment.TopStart }) {
              Image(this.displayImageUri(this.selectedLayerAssetUri()))
                .width(this.selectionEditorImageWidth())
                .height(this.selectionEditorImageHeight())
                .objectFit(ImageFit.Fill)
                .position({ x: this.selectionEditorOffsetX(), y: this.selectionEditorOffsetY() })

              if (this.selectionShapeActive &&
                (this.selectionBrushTool === 'rectangle' || this.selectionBrushTool === 'ellipse')) {
                Column()
                  .width(Math.max(1, this.selectionShapePreviewWidth()))
                  .height(Math.max(1, this.selectionShapePreviewHeight()))
                  .border({ width: 2, color: this.themeTokens().accent })
                  .borderRadius(this.selectionBrushTool === 'ellipse' ? 999 : 2)
                  .backgroundColor('#142C8CFF')
                  .position({ x: this.selectionShapePreviewLeft(), y: this.selectionShapePreviewTop() })
              }

              ForEach(this.selectionPolygonPreviewPoints, (point: SelectionPoint) => {
                Circle()
                  .width(10)
                  .height(10)
                  .backgroundColor(this.themeTokens().accent)
                  .border({ width: 2, color: '#FFFFFF' })
                  .position({
                    x: this.selectionPointPreviewX(point) - 5,
                    y: this.selectionPointPreviewY(point) - 5
                  })
              }, (point: SelectionPoint) => `${point.x}-${point.y}`)

              if (this.selectionBrushCursorVisible) {
                Circle()
                  .width(Math.max(8, this.selectionBrushRadius * 2 * this.selectionEditorScale()))
                  .height(Math.max(8, this.selectionBrushRadius * 2 * this.selectionEditorScale()))
                  .backgroundColor(Color.Transparent)
                  .border({ width: 1, color: '#FFFFFF' })
                  .position({
                    x: this.selectionBrushCursorX - Math.max(8, this.selectionBrushRadius * 2 * this.selectionEditorScale()) / 2,
                    y: this.selectionBrushCursorY - Math.max(8, this.selectionBrushRadius * 2 * this.selectionEditorScale()) / 2
                  })
              }

              Column()
                .width(this.selectionEditorPreviewWidth())
                .height(this.selectionEditorPreviewHeight())
                .backgroundColor(Color.Transparent)
                .onTouch((event: TouchEvent) => this.handleSelectionBrushTouch(event))

              if (this.selectionBrushBusy) {
                Column({ space: 10 }) {
                  Progress({ value: this.selectionBrushProgress, total: 100, type: ProgressType.Linear })
                    .width(240)
                    .height(4)
                    .color(this.themeTokens().accent)
                  Text(`${this.selectionBrushPhase === '' ? '处理中' : this.selectionBrushPhase} · ${this.selectionBrushProgress}%`)
                    .fontSize(LUMEN_METRICS.fontXs)
                    .fontColor('#FFFFFF')
                }
                .justifyContent(FlexAlign.Center)
                .width(this.selectionEditorPreviewWidth())
                .height(this.selectionEditorPreviewHeight())
                .backgroundColor('#66000000')
              }
            }
            .width(this.selectionEditorPreviewWidth())
            .height(this.selectionEditorPreviewHeight())
            .borderRadius(12)
            .clip(true)
            .backgroundColor('#111418')
            .border({ width: 1, color: this.themeTokens().borderStrong })

            Row() {
              Text(this.editorSession.document.selection === undefined ? '无活动选区' :
                `活动选区 · ${this.editorSession.document.selection.operations.length} 步`)
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.editorSession.document.selection === undefined
                  ? this.themeTokens().textTertiary : this.themeTokens().accent)
              Blank()
              Text(`${this.selectionBrushImageWidth} × ${this.selectionBrushImageHeight}`)
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.themeTokens().textTertiary)
            }
            .width('100%')
          }
          .width(this.selectionEditorPreviewWidth())
          .alignItems(HorizontalAlign.Start)

          Scroll() {
            Column({ space: 12 }) {
              Text('工具')
                .width('100%')
                .fontSize(LUMEN_METRICS.fontSm)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.themeTokens().textPrimary)
              Row({ space: 6 }) {
                this.selectionToolButton('矩形', 'rectangle')
                this.selectionToolButton('椭圆', 'ellipse')
                this.selectionToolButton('多边形', 'polygon')
              }
              .width('100%')
              Row({ space: 6 }) {
                this.selectionToolButton('画笔', 'brush')
                this.selectionToolButton('橡皮', 'eraser')
              }
              .width('100%')

              if (this.selectionBrushTool === 'rectangle' || this.selectionBrushTool === 'ellipse' ||
                this.selectionBrushTool === 'polygon') {
                Text('组合方式')
                  .width('100%')
                  .fontSize(LUMEN_METRICS.fontXs)
                  .fontColor(this.themeTokens().textSecondary)
                Row({ space: 5 }) {
                  this.selectionCombineButton('新建', 'replace')
                  this.selectionCombineButton('添加', 'add')
                  this.selectionCombineButton('减去', 'subtract')
                  this.selectionCombineButton('相交', 'intersect')
                }
                .width('100%')
                this.workflowParameterSlider('羽化', this.selectionFeather, 0,
                  Math.max(10, Math.min(500, Math.round(Math.min(this.selectionBrushImageWidth,
                    this.selectionBrushImageHeight) / 10))), (value: number) => {
                    this.selectionFeather = value;
                  })
                if (this.selectionBrushTool === 'polygon') {
                  Row({ space: 8 }) {
                    this.primaryButton('完成多边形', this.selectionPolygonPreviewPoints.length >= 3, () => {
                      this.finishPolygonSelection();
                    })
                    this.ghostButton('撤销顶点', () => {
                      const next = this.selectionPolygonPreviewPoints.slice();
                      next.pop();
                      this.selectionPolygonPreviewPoints = next;
                    })
                  }
                  .width('100%')
                }
                Row({ space: 8 }) {
                  this.ghostButton('反选', () => this.invertActiveSelection())
                  this.ghostButton('清除选区', () => this.clearActiveSelection())
                }
                .width('100%')
              } else {
                this.workflowParameterSlider('直径', this.selectionBrushRadius * 2, 4, 500, (value: number) => {
                  this.selectionBrushRadius = value / 2;
                })
                this.workflowParameterSlider('硬度', this.selectionBrushHardness, 0, 100, (value: number) => {
                  this.selectionBrushHardness = value;
                })
                this.workflowParameterSlider('流量', this.selectionBrushFlow, 1, 100, (value: number) => {
                  this.selectionBrushFlow = value;
                })
                if (this.selectionBrushTool === 'brush') {
                  Text('颜色')
                    .width('100%')
                    .fontSize(LUMEN_METRICS.fontXs)
                    .fontColor(this.themeTokens().textSecondary)
                  Row({ space: 8 }) {
                    this.pixelColorSwatch('#FFFFFF', 255, 255, 255)
                    this.pixelColorSwatch('#111111', 17, 17, 17)
                    this.pixelColorSwatch('#E85D5D', 232, 93, 93)
                    this.pixelColorSwatch('#F2B35D', 242, 179, 93)
                    this.pixelColorSwatch('#4F8FEA', 79, 143, 234)
                    this.pixelColorSwatch('#5EBB83', 94, 187, 131)
                  }
                }
                Button(this.selectionBrushUseSelection ? '活动选区限制：开' : '活动选区限制：关')
                  .width('100%')
                  .height(36)
                  .fontSize(LUMEN_METRICS.fontXs)
                  .fontColor(this.selectionBrushUseSelection ? this.themeTokens().accentText : this.themeTokens().textSecondary)
                  .borderRadius(10)
                  .backgroundColor(this.selectionBrushUseSelection ? this.themeTokens().accent : this.themeTokens().control)
                  .onClick(() => {
                    this.selectionBrushUseSelection = !this.selectionBrushUseSelection;
                  })
              }

              if (this.selectionBrushMessage !== '') {
                Text(this.selectionBrushMessage)
                  .width('100%')
                  .fontSize(LUMEN_METRICS.fontXs)
                  .fontColor(this.selectionBrushMessage.includes('失败') || this.selectionBrushMessage.includes('无效')
                    ? this.themeTokens().danger : this.themeTokens().textSecondary)
                  .maxLines(4)
              }
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            .padding({ right: 4 })
          }
          .width(310)
          .height(this.selectionEditorPreviewHeight())
          .scrollable(ScrollDirection.Vertical)
          .scrollBar(BarState.Auto)
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
        .padding(18)
      }
      .width(Math.min(1100, this.selectionEditorPreviewWidth() + 362))
      .borderRadius(14)
      .backgroundColor(this.themeTokens().panelElevated)
      .border({ width: 1, color: this.themeTokens().borderStrong })
      .clip(true)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private localRepairDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.themeTokens().shadow)
        .onClick(() => {
          this.closeLocalRepairEditor();
        })

      Column() {
        Row() {
          Column({ space: 3 }) {
            Text(this.localRepairMode === 'clone' ? '克隆像素' : '局部修复')
              .fontSize(LUMEN_METRICS.fontXl)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.themeTokens().textPrimary)
            Text('直接触摸照片完成取样与涂抹；每次笔触都会生成可撤销的新像素资产。')
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.themeTokens().textTertiary)
              .maxLines(2)
          }
          .alignItems(HorizontalAlign.Start)
          Blank()
          if (this.localRepairBusy && this.localRepairCancelToken !== undefined) {
            this.ghostButton('取消处理', () => {
              this.cancelLocalRepairTask();
            })
          } else {
            this.ghostButton('关闭', () => {
              this.closeLocalRepairEditor();
            })
          }
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 16, bottom: 14 })
        .border({ width: { bottom: 1 }, color: this.themeTokens().divider })

        Row({ space: 16 }) {
          Column({ space: 10 }) {
            Stack({ alignContent: Alignment.TopStart }) {
              Image(this.displayImageUri(this.selectedLayerAssetUri()))
                .width(this.localRepairRenderedWidth())
                .height(this.localRepairRenderedHeight())
                .objectFit(ImageFit.Fill)
                .position({ x: this.localRepairImageOffsetX(), y: this.localRepairImageOffsetY() })

              if (this.localRepairSourceReady) {
                Circle()
                  .width(18)
                  .height(18)
                  .backgroundColor(Color.Transparent)
                  .border({ width: 2, color: '#FFD166' })
                  .position({
                    x: this.localRepairSourcePreviewX() - 9,
                    y: this.localRepairSourcePreviewY() - 9
                  })
              }

              if (this.localRepairCursorVisible) {
                Circle()
                  .width(this.localRepairBrushPreviewDiameter())
                  .height(this.localRepairBrushPreviewDiameter())
                  .backgroundColor(Color.Transparent)
                  .border({ width: 1, color: '#FFFFFF' })
                  .position({
                    x: this.localRepairCursorX - this.localRepairBrushPreviewDiameter() / 2,
                    y: this.localRepairCursorY - this.localRepairBrushPreviewDiameter() / 2
                  })
              }

              Column()
                .width(this.localRepairPreviewWidth())
                .height(this.localRepairPreviewHeight())
                .backgroundColor(Color.Transparent)
                .onTouch((event: TouchEvent) => {
                  this.handleLocalRepairTouch(event);
                })

              if (this.localRepairBusy) {
                Column({ space: 10 }) {
                  Progress({ value: this.localRepairProgress, total: 100, type: ProgressType.Linear })
                    .width(240)
                    .height(4)
                    .color(this.themeTokens().accent)
                  Text(`${this.localRepairPhase === '' ? '处理中' : this.localRepairPhase} · ${this.localRepairProgress}%`)
                    .fontSize(LUMEN_METRICS.fontXs)
                    .fontColor('#FFFFFF')
                }
                .justifyContent(FlexAlign.Center)
                .width(this.localRepairPreviewWidth())
                .height(this.localRepairPreviewHeight())
                .backgroundColor('#66000000')
              }
            }
            .width(this.localRepairPreviewWidth())
            .height(this.localRepairPreviewHeight())
            .borderRadius(12)
            .clip(true)
            .backgroundColor('#111418')
            .border({ width: 1, color: this.themeTokens().borderStrong })

            Row() {
              Text(this.localRepairPickingSource
                ? '轻点照片设置取样点'
                : (this.localRepairMode === 'clone' ? '固定取样偏移' : '邻近区域自动取样'))
                .fontSize(LUMEN_METRICS.fontSm)
                .fontColor(this.localRepairPickingSource ? this.themeTokens().accent : this.themeTokens().textSecondary)
              Blank()
              Text(`${this.localRepairImageWidth} × ${this.localRepairImageHeight}`)
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.themeTokens().textTertiary)
            }
            .width('100%')

            if (this.localRepairMessage !== '') {
              Text(this.localRepairMessage)
                .width('100%')
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.localRepairMessage.includes('失败') || this.localRepairMessage.includes('无法')
                  ? this.themeTokens().danger : this.themeTokens().textSecondary)
                .maxLines(2)
            }
          }
          .width(this.localRepairPreviewWidth())
          .alignItems(HorizontalAlign.Start)

          Scroll() {
            Column({ space: 12 }) {
              Text('工具')
                .width('100%')
                .fontSize(LUMEN_METRICS.fontSm)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.themeTokens().textPrimary)
              Row({ space: 8 }) {
                this.workflowChoiceButton('修复', this.localRepairMode === 'heal', () => {
                  this.setLocalRepairMode('heal');
                })
                this.workflowChoiceButton('克隆', this.localRepairMode === 'clone', () => {
                  this.setLocalRepairMode('clone');
                })
              }
              .width('100%')

              if (this.localRepairMode === 'clone') {
                this.primaryButton(this.localRepairPickingSource ? '请在照片上轻点' : '重新设置取样点',
                  !this.localRepairBusy && !this.localRepairPickingSource, () => {
                    this.beginLocalRepairSourcePick();
                  })
                if (this.localRepairSourceReady) {
                  Text(`取样 · ${Math.round(this.localRepairSourceX)}, ${Math.round(this.localRepairSourceY)}`)
                    .width('100%')
                    .fontSize(LUMEN_METRICS.fontXs)
                    .fontColor(this.themeTokens().textTertiary)
                }
              }

              Divider().color(this.themeTokens().divider)
              Text('笔刷')
                .width('100%')
                .fontSize(LUMEN_METRICS.fontSm)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.themeTokens().textPrimary)
              this.workflowParameterSlider('直径', this.localRepairBrushRadius * 2, 4, 400, (value: number) => {
                this.localRepairBrushRadius = value / 2;
              })
              this.workflowParameterSlider('硬度', this.localRepairBrushHardness, 0, 100, (value: number) => {
                this.localRepairBrushHardness = value;
              })
              this.workflowParameterSlider('不透明度', this.localRepairBrushOpacity, 1, 100, (value: number) => {
                this.localRepairBrushOpacity = value;
              })

              Divider().color(this.themeTokens().divider)
              Text(this.localRepairMode === 'clone'
                ? '克隆会保持取样点与笔触起点的相对距离，适合移除重复物体或复制纹理。'
                : '修复会自动选择邻近纹理并融合亮度与颜色，适合传感器灰尘、飞鸟和小型杂物。')
                .width('100%')
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.themeTokens().textTertiary)
                .maxLines(5)
              Text('处理发生在图层原始像素上，现有调色、蒙版、几何与混合参数会完整保留。')
                .width('100%')
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.themeTokens().textTertiary)
                .maxLines(4)
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            .padding({ right: 4 })
          }
          .width(280)
          .height(this.localRepairPreviewHeight())
          .scrollable(ScrollDirection.Vertical)
          .scrollBar(BarState.Auto)
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
        .padding(18)
      }
      .width(Math.min(1060, this.localRepairPreviewWidth() + 332))
      .borderRadius(14)
      .backgroundColor(this.themeTokens().panelElevated)
      .border({ width: 1, color: this.themeTokens().border })
      .clip(true)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private sourceFrameBrushDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.themeTokens().shadow)
        .onClick(() => this.closeSourceFrameBrushEditor())

      Column() {
        Row() {
          Column({ space: 3 }) {
            Text('来源帧逐像素刷')
              .fontSize(LUMEN_METRICS.fontXl)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.themeTokens().textPrimary)
            Text('HDR / 景深结果原始像素坐标 · 手指与 M-Pencil 压感 · 调色、几何和图层蒙版保持不变')
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.themeTokens().textTertiary)
              .maxLines(2)
          }
          .alignItems(HorizontalAlign.Start)
          Blank()
          if (this.sourceFrameBrushBusy && this.sourceFrameBrushCancelToken !== undefined) {
            this.ghostButton('停止当前笔触', () => this.cancelSourceFrameBrushTask())
          } else {
            this.ghostButton('取消并关闭', () => this.closeSourceFrameBrushEditor())
          }
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 16, bottom: 14 })
        .border({ width: { bottom: 1 }, color: this.themeTokens().divider })

        Row({ space: 16 }) {
          Column({ space: 9 }) {
            Stack({ alignContent: Alignment.TopStart }) {
              Image(this.displayImageUri(this.sourceFrameBrushStagedUri))
                .width(this.sourceFrameBrushImageDisplayWidth())
                .height(this.sourceFrameBrushImageDisplayHeight())
                .objectFit(ImageFit.Fill)
                .position({ x: this.sourceFrameBrushOffsetX(), y: this.sourceFrameBrushOffsetY() })

              if (this.sourceFrameBrushCursorVisible) {
                Circle()
                  .width(Math.max(8, this.sourceFrameBrushRadius * 2 * this.sourceFrameBrushScale()))
                  .height(Math.max(8, this.sourceFrameBrushRadius * 2 * this.sourceFrameBrushScale()))
                  .backgroundColor(Color.Transparent)
                  .border({ width: 1, color: '#FFFFFF' })
                  .position({
                    x: this.sourceFrameBrushCursorX -
                      Math.max(8, this.sourceFrameBrushRadius * 2 * this.sourceFrameBrushScale()) / 2,
                    y: this.sourceFrameBrushCursorY -
                      Math.max(8, this.sourceFrameBrushRadius * 2 * this.sourceFrameBrushScale()) / 2
                  })
              }

              Column()
                .width(this.sourceFrameBrushPreviewWidth())
                .height(this.sourceFrameBrushPreviewHeight())
                .backgroundColor(Color.Transparent)
                .onTouch((event: TouchEvent) => this.handleSourceFrameBrushTouch(event))

              if (this.sourceFrameBrushBusy) {
                Column({ space: 10 }) {
                  Progress({ value: this.sourceFrameBrushProgress, total: 100, type: ProgressType.Linear })
                    .width(260)
                    .height(4)
                    .color(this.themeTokens().accent)
                  Text(`${this.sourceFrameBrushPhase === '' ? '处理中' : this.sourceFrameBrushPhase} · ` +
                    `${this.sourceFrameBrushProgress}%`)
                    .fontSize(LUMEN_METRICS.fontXs)
                    .fontColor('#FFFFFF')
                }
                .justifyContent(FlexAlign.Center)
                .width(this.sourceFrameBrushPreviewWidth())
                .height(this.sourceFrameBrushPreviewHeight())
                .backgroundColor('#66000000')
              }
            }
            .width(this.sourceFrameBrushPreviewWidth())
            .height(this.sourceFrameBrushPreviewHeight())
            .borderRadius(12)
            .clip(true)
            .backgroundColor('#111418')
            .border({ width: 1, color: this.themeTokens().borderStrong })

            Row() {
              Text(`暂存 ${this.sourceFrameBrushStrokeCount} 笔 · 尚未写入项目`)
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.sourceFrameBrushStrokeCount > 0
                  ? this.themeTokens().accent : this.themeTokens().textTertiary)
              Blank()
              Text(`${this.sourceFrameBrushImageWidth} × ${this.sourceFrameBrushImageHeight}`)
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.themeTokens().textTertiary)
            }
            .width('100%')

            if (this.sourceFrameBrushMessage !== '') {
              Text(this.sourceFrameBrushMessage)
                .width('100%')
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.sourceFrameBrushMessage.includes('失败') ||
                  this.sourceFrameBrushMessage.includes('无法') ||
                  this.sourceFrameBrushMessage.includes('阻止') ||
                  this.sourceFrameBrushMessage.includes('变化')
                  ? this.themeTokens().danger : this.themeTokens().textSecondary)
                .maxLines(2)
            }
          }
          .width(this.sourceFrameBrushPreviewWidth())
          .alignItems(HorizontalAlign.Start)

          Scroll() {
            Column({ space: 12 }) {
              Text('指定来源帧')
                .width('100%')
                .fontSize(LUMEN_METRICS.fontSm)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.themeTokens().textPrimary)

              Column({ space: 6 }) {
                ForEach(this.sourceFrameBrushSources, (source: SourceFrameBrushSource) => {
                  Row({ space: 8 }) {
                    LumenIcon({
                      name: source.assetId === this.sourceFrameBrushSelectedAssetId ? 'mask' : 'image',
                      iconSize: 16,
                      color: source.assetId === this.sourceFrameBrushSelectedAssetId
                        ? this.themeTokens().iconActive : this.themeTokens().icon
                    })
                    Column({ space: 2 }) {
                      Text(source.displayName)
                        .width('100%')
                        .fontSize(LUMEN_METRICS.fontXs)
                        .fontColor(this.themeTokens().textPrimary)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      if (source.isReference) {
                        Text('合成参考帧')
                          .fontSize(10)
                          .fontColor(this.themeTokens().accent)
                      }
                    }
                    .layoutWeight(1)
                    .alignItems(HorizontalAlign.Start)
                  }
                  .width('100%')
                  .height(source.isReference ? 48 : 42)
                  .padding({ left: 10, right: 10 })
                  .borderRadius(9)
                  .backgroundColor(source.assetId === this.sourceFrameBrushSelectedAssetId
                    ? this.themeTokens().layerRowActive : this.themeTokens().panelStrong)
                  .border({
                    width: source.assetId === this.sourceFrameBrushSelectedAssetId ? 1 : 0,
                    color: this.themeTokens().accent
                  })
                  .onClick(() => {
                    if (!this.sourceFrameBrushBusy) {
                      this.sourceFrameBrushSelectedAssetId = source.assetId;
                      this.sourceFrameBrushMessage = `已选择“${source.displayName}”，下一笔将使用对齐后的源帧像素`;
                    }
                  })
                }, (source: SourceFrameBrushSource) =>
                  `${source.assetId}-${this.sourceFrameBrushSelectedAssetId}`)
              }
              .width('100%')

              Divider().color(this.themeTokens().divider)
              Text('画笔')
                .width('100%')
                .fontSize(LUMEN_METRICS.fontSm)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.themeTokens().textPrimary)
              this.workflowParameterSlider('直径', this.sourceFrameBrushRadius * 2, 4, 500, (value: number) => {
                this.sourceFrameBrushRadius = value / 2;
              })
              this.workflowParameterSlider('硬度', this.sourceFrameBrushHardness, 0, 100, (value: number) => {
                this.sourceFrameBrushHardness = value;
              })
              this.workflowParameterSlider('流量', this.sourceFrameBrushFlow, 1, 100, (value: number) => {
                this.sourceFrameBrushFlow = value;
              })

              Button(this.sourceFrameBrushUseSelection ? '活动选区限制 · 开' : '活动选区限制 · 关')
                .width('100%')
                .height(36)
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.sourceFrameBrushUseSelection
                  ? this.themeTokens().accentText : this.themeTokens().textSecondary)
                .borderRadius(10)
                .backgroundColor(this.sourceFrameBrushUseSelection
                  ? this.themeTokens().accent : this.themeTokens().control)
                .onClick(() => {
                  this.sourceFrameBrushUseSelection = !this.sourceFrameBrushUseSelection;
                })

              Text('每次落笔都会保存可撤销的暂存结果；取消不会改动原图，提交后才更新结果图层。')
                .width('100%')
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.themeTokens().textTertiary)
                .maxLines(5)

              Divider().color(this.themeTokens().divider)
              Row({ space: 8 }) {
                this.ghostButton('撤销一笔', () => this.undoSourceFrameBrushStroke())
                this.ghostButton('取消全部', () => this.closeSourceFrameBrushEditor())
              }
              .width('100%')
              this.primaryButton(
                this.sourceFrameBrushStrokeCount === 0 ? '先在照片上涂抹' :
                  `提交 ${this.sourceFrameBrushStrokeCount} 笔到项目`,
                !this.sourceFrameBrushBusy && this.sourceFrameBrushStrokeCount > 0,
                () => this.commitSourceFrameBrushEditor()
              )
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            .padding({ right: 4, bottom: 10 })
          }
          .width(300)
          .height(this.sourceFrameBrushPreviewHeight())
          .scrollBar(BarState.Auto)
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
        .padding(18)
      }
      .width(Math.min(1120, this.sourceFrameBrushPreviewWidth() + 352))
      .borderRadius(14)
      .backgroundColor(this.themeTokens().panelElevated)
      .border({ width: 1, color: this.themeTokens().borderStrong })
      .clip(true)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private layerMaskDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.themeTokens().shadow)
        .onClick(() => {
          if (!this.layerMaskBusy) {
            this.showLayerMaskDialog = false;
            this.layerMaskBrushPoints = [];
          }
        })

      Column() {
        Row() {
          Column({ space: 3 }) {
            Text('图层蒙版')
              .fontSize(LUMEN_METRICS.fontXl)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.themeTokens().textPrimary)
            Text(this.selectedLayerMaskUsesCanvasPreview()
              ? '直接在合成画布上用手指或 M-Pencil 绘制；蒙版会作用于整个组或调整。'
              : '直接在照片上用手指或 M-Pencil 绘制；每次笔触都可以撤销。')
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.themeTokens().textTertiary)
              .maxLines(2)
          }
          .alignItems(HorizontalAlign.Start)
          Blank()
          this.ghostButton(this.layerMaskSemanticCancelToken === undefined ? '关闭' : '停止', () => {
            if (this.layerMaskSemanticCancelToken !== undefined) {
              this.cancelSemanticLayerMask();
            } else if (!this.layerMaskBusy) {
              this.showLayerMaskDialog = false;
              this.layerMaskBrushPoints = [];
            }
          })
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 16, bottom: 14 })
        .border({ width: { bottom: 1 }, color: this.themeTokens().divider })

        Row({ space: 16 }) {
          Column({ space: 10 }) {
            Stack({ alignContent: Alignment.TopStart }) {
              if (this.selectedLayerMaskPreviewUri() !== '') {
                Image(this.displayImageUri(this.selectedLayerMaskPreviewUri()))
                  .width(this.maskEditorPreviewWidth())
                  .height(this.maskEditorPreviewHeight())
                  .objectFit(ImageFit.Fill)
              } else {
                Column({ space: 8 }) {
                  LumenIcon({ name: 'layers', iconSize: 28, color: this.themeTokens().icon })
                  Text('正在生成合成预览')
                    .fontSize(LUMEN_METRICS.fontXs)
                    .fontColor(this.themeTokens().textTertiary)
                }
                .justifyContent(FlexAlign.Center)
                .width(this.maskEditorPreviewWidth())
                .height(this.maskEditorPreviewHeight())
              }

              if (this.layerMaskOverlayVisible && this.selectedLayerHasMask()) {
                Image(this.displayImageUri(this.selectedLayerMaskUri()))
                  .width(this.maskEditorPreviewWidth())
                  .height(this.maskEditorPreviewHeight())
                  .objectFit(ImageFit.Fill)
                  .opacity(0.46 * this.selectedLayerMaskDensity() / 100)
                  .colorFilter(new ColorFilter([
                    1, 0, 0, 0, 0,
                    0, 0, 0, 0, 0,
                    0, 0, 0, 0, 0,
                    0, 0, 0, 1, 0
                  ]))
              }

              Column()
                .width(this.maskEditorPreviewWidth())
                .height(this.maskEditorPreviewHeight())
                .backgroundColor(Color.Transparent)
                .onTouch((event: TouchEvent) => {
                  this.handleLayerMaskTouch(event);
                })
            }
            .width(this.maskEditorPreviewWidth())
            .height(this.maskEditorPreviewHeight())
            .borderRadius(12)
            .clip(true)
            .backgroundColor('#111418')
            .border({ width: 1, color: this.themeTokens().borderStrong })

            Row() {
              Text(this.layerMaskPaintMode === 'erase' ? '擦除蒙版区域' : '添加蒙版区域')
                .fontSize(LUMEN_METRICS.fontSm)
                .fontColor(this.themeTokens().textSecondary)
              Blank()
              Text(this.layerMaskBusy ? '处理中…' : `蒙版：${this.layerMaskKindLabel()}`)
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.layerMaskBusy ? this.themeTokens().accent : this.themeTokens().textTertiary)
            }
            .width('100%')

            if (this.layerMaskMessage !== '') {
              Text(this.layerMaskMessage)
                .width('100%')
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.layerMaskMessage.includes('失败') || this.layerMaskMessage.includes('无法')
                  ? this.themeTokens().danger : this.themeTokens().textSecondary)
                .maxLines(2)
            }
          }
          .alignItems(HorizontalAlign.Start)

          Scroll() {
            Column({ space: 12 }) {
              Text('画笔')
                .width('100%')
                .fontSize(LUMEN_METRICS.fontSm)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.themeTokens().textPrimary)
              Row({ space: 8 }) {
                this.workflowChoiceButton('添加', this.layerMaskPaintMode === 'add', () => {
                  this.layerMaskPaintMode = 'add';
                })
                this.workflowChoiceButton('擦除', this.layerMaskPaintMode === 'erase', () => {
                  this.layerMaskPaintMode = 'erase';
                })
              }
              .width('100%')
              this.workflowParameterSlider('直径', this.layerMaskBrushRadius * 2, 4, 320, (value: number) => {
                this.layerMaskBrushRadius = value / 2;
              })
              this.workflowParameterSlider('硬度', this.layerMaskBrushHardness, 0, 100, (value: number) => {
                this.layerMaskBrushHardness = value;
              })
              this.workflowParameterSlider('流量', this.layerMaskBrushFlow, 1, 100, (value: number) => {
                this.layerMaskBrushFlow = value;
              })

              Divider().color(this.themeTokens().divider)
              Text('新范围如何作用')
                .width('100%')
                .fontSize(LUMEN_METRICS.fontSm)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.themeTokens().textPrimary)
              Row({ space: 6 }) {
                this.workflowChoiceButton('替换', this.layerMaskCombineMode === 'replace', () => {
                  this.layerMaskCombineMode = 'replace';
                })
                this.workflowChoiceButton('并入', this.layerMaskCombineMode === 'union', () => {
                  this.layerMaskCombineMode = 'union';
                })
                this.workflowChoiceButton('相交', this.layerMaskCombineMode === 'intersection', () => {
                  this.layerMaskCombineMode = 'intersection';
                })
                this.workflowChoiceButton('减去', this.layerMaskCombineMode === 'subtract', () => {
                  this.layerMaskCombineMode = 'subtract';
                })
              }
              .width('100%')
              Text('线性、径向、亮度、颜色和风光识别都按此方式与当前蒙版组合。')
                .width('100%')
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.themeTokens().textTertiary)
                .maxLines(2)

              Divider().color(this.themeTokens().divider)
              Text('快速形状')
                .width('100%')
                .fontSize(LUMEN_METRICS.fontSm)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.themeTokens().textPrimary)
              Row({ space: 8 }) {
                this.ghostButton('全显', () => {
                  void this.createSolidLayerMask(true);
                })
                this.ghostButton('全隐', () => {
                  void this.createSolidLayerMask(false);
                })
              }
              .width('100%')
              Row({ space: 8 }) {
                this.ghostButton('线性', () => {
                  void this.createLinearLayerMask();
                })
                this.ghostButton('径向', () => {
                  void this.createRadialLayerMask();
                })
              }
              .width('100%')

              Divider().color(this.themeTokens().divider)
              if (this.selectedLayerSupportsPixelRangeMask()) {
                Text('风光识别')
                  .width('100%')
                  .fontSize(LUMEN_METRICS.fontSm)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.themeTokens().textPrimary)
                Text('在本机分析当前照片；复杂树枝、薄雾和灯光边界可继续用画笔修整。')
                  .width('100%')
                  .fontSize(LUMEN_METRICS.fontXs)
                  .fontColor(this.themeTokens().textTertiary)
                  .maxLines(3)
                Row({ space: 8 }) {
                  this.ghostButton('天空', () => {
                    void this.createSemanticLayerMask('sky');
                  })
                  this.ghostButton('地景', () => {
                    void this.createSemanticLayerMask('ground');
                  })
                  this.ghostButton('星点', () => {
                    void this.createSemanticLayerMask('stars');
                  })
                }
                .width('100%')
                if (this.layerMaskSemanticCancelToken !== undefined) {
                  Progress({ value: Math.round(this.layerMaskSemanticProgress * 100), total: 100,
                    type: ProgressType.Linear })
                    .width('100%')
                    .height(4)
                    .color(this.themeTokens().accent)
                }
                Button(this.layerMaskSemanticSettingsExpanded ? '收起识别设置' : '识别设置')
                  .width('100%')
                  .height(34)
                  .fontSize(LUMEN_METRICS.fontXs)
                  .fontColor(this.themeTokens().textSecondary)
                  .borderRadius(10)
                  .backgroundColor(this.themeTokens().control)
                  .onClick(() => {
                    this.layerMaskSemanticSettingsExpanded = !this.layerMaskSemanticSettingsExpanded;
                  })
                if (this.layerMaskSemanticSettingsExpanded) {
                  this.workflowParameterSlider('天空灵敏度', this.layerMaskSkySensitivity, 0, 100,
                    (value: number) => {
                      this.layerMaskSkySensitivity = value;
                    })
                  this.workflowParameterSlider('天空边缘羽化', this.layerMaskSkyFeather, 0, 64,
                    (value: number) => {
                      this.layerMaskSkyFeather = value;
                    })
                  this.workflowParameterSlider('复杂边缘保护', this.layerMaskSkyEdgeProtection, 0, 100,
                    (value: number) => {
                      this.layerMaskSkyEdgeProtection = value;
                    })
                  this.workflowParameterSlider('星点灵敏度', this.layerMaskStarSensitivity, 0, 100,
                    (value: number) => {
                      this.layerMaskStarSensitivity = value;
                    })
                  this.workflowParameterSlider('星点半径', this.layerMaskStarRadius, 0, 8,
                    (value: number) => {
                      this.layerMaskStarRadius = Math.round(value * 10) / 10;
                    }, 0.1)
                  this.workflowParameterSlider('最低亮度', this.layerMaskStarMinimumBrightness, 0, 255,
                    (value: number) => {
                      this.layerMaskStarMinimumBrightness = value;
                    })
                }

                Divider().color(this.themeTokens().divider)
                Text('亮度范围')
                  .width('100%')
                  .fontSize(LUMEN_METRICS.fontSm)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.themeTokens().textPrimary)
                this.workflowParameterSlider('下限', this.layerMaskLuminanceMinimum, 0, 255, (value: number) => {
                  this.layerMaskLuminanceMinimum = value;
                })
                this.workflowParameterSlider('上限', this.layerMaskLuminanceMaximum, 0, 255, (value: number) => {
                  this.layerMaskLuminanceMaximum = value;
                })
                this.workflowParameterSlider('羽化', this.layerMaskLuminanceFeather, 0, 255, (value: number) => {
                  this.layerMaskLuminanceFeather = value;
                })
                this.primaryButton('按原图生成亮度蒙版', !this.layerMaskBusy, () => {
                  void this.createLuminanceLayerMask();
                })

                Divider().color(this.themeTokens().divider)
                Text('颜色范围 · RGB')
                  .width('100%')
                  .fontSize(LUMEN_METRICS.fontSm)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.themeTokens().textPrimary)
                this.workflowParameterSlider('红', this.layerMaskTargetRed, 0, 255, (value: number) => {
                  this.layerMaskTargetRed = value;
                })
                this.workflowParameterSlider('绿', this.layerMaskTargetGreen, 0, 255, (value: number) => {
                  this.layerMaskTargetGreen = value;
                })
                this.workflowParameterSlider('蓝', this.layerMaskTargetBlue, 0, 255, (value: number) => {
                  this.layerMaskTargetBlue = value;
                })
                this.workflowParameterSlider('容差', this.layerMaskColorTolerance, 0, 220, (value: number) => {
                  this.layerMaskColorTolerance = value;
                })
                this.workflowParameterSlider('羽化', this.layerMaskColorFeather, 0, 220, (value: number) => {
                  this.layerMaskColorFeather = value;
                })
                this.primaryButton('按原图生成颜色蒙版', !this.layerMaskBusy, () => {
                  void this.createColorLayerMask();
                })
              } else {
                Text('亮度与颜色范围需要直接读取像素图层。当前层可使用画笔、全显/全隐、线性与径向蒙版。')
                  .width('100%')
                  .fontSize(LUMEN_METRICS.fontXs)
                  .fontColor(this.themeTokens().textTertiary)
                  .maxLines(4)
              }

              Divider().color(this.themeTokens().divider)
              this.precisionSlider('蒙版密度', (): number => this.selectedLayerMaskDensity(), 0, 100, (value: number) => {
                this.setSelectedLayerMaskDensity(value);
              }, '%', 1, 0, 100)
              Row({ space: 8 }) {
                this.ghostButton('复制蒙版', () => {
                  void this.copySelectedLayerMask();
                })
                Button(this.hasCopiedLayerMask ? '粘贴蒙版' : '暂无复制蒙版')
                  .layoutWeight(1)
                  .height(36)
                  .fontSize(LUMEN_METRICS.fontXs)
                  .fontColor(this.themeTokens().textPrimary)
                  .borderRadius(10)
                  .backgroundColor(this.themeTokens().control)
                  .enabled(this.hasCopiedLayerMask && !this.layerMaskBusy)
                  .onClick(() => {
                    void this.pasteLayerMaskToSelectedLayer();
                  })
              }
              .width('100%')
              Button(this.layerMaskOverlayVisible ? '红色叠加 · 开' : '红色叠加 · 关')
                .width('100%')
                .height(36)
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.themeTokens().textPrimary)
                .borderRadius(10)
                .backgroundColor(this.themeTokens().control)
                .onClick(() => {
                  this.layerMaskOverlayVisible = !this.layerMaskOverlayVisible;
                })
              Row({ space: 8 }) {
                this.ghostButton(this.selectedLayerMaskEnabled() ? '停用' : '启用', () => {
                  this.toggleSelectedLayerMaskEnabled();
                })
                this.ghostButton('反相', () => this.toggleSelectedLayerMaskInverted())
                Button('移除')
                  .layoutWeight(1)
                  .height(36)
                  .fontSize(LUMEN_METRICS.fontXs)
                  .fontColor(this.themeTokens().danger)
                  .borderRadius(10)
                  .backgroundColor(this.themeTokens().dangerBg)
                  .onClick(() => this.removeSelectedLayerMask())
              }
              .width('100%')
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            .padding({ right: 4, bottom: 18 })
          }
          .width(270)
          .height(Math.min(540, Math.max(420, this.viewportHeight - 170)))
          .scrollBar(BarState.Off)
        }
        .width('100%')
        .padding(18)
        .alignItems(VerticalAlign.Top)
      }
      .width(this.responsiveModalWidth(940))
      .height(this.responsiveModalHeight(660))
      .borderRadius(14)
      .backgroundColor(this.themeTokens().panelElevated)
      .border({ width: 1, color: this.themeTokens().borderStrong })
      .clip(true)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private batchExportDialog() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.themeTokens().shadow)

      Column() {
        Row() {
          Column({ space: 3 }) {
            Text('批量导出')
              .fontSize(LUMEN_METRICS.fontXl)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.themeTokens().textPrimary)
            Text('选择已保存项目后一次指定输出文件；队列可在应用重启后继续。')
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.themeTokens().textTertiary)
          }
          .alignItems(HorizontalAlign.Start)
          Blank()
          this.ghostButton('关闭', () => {
            if (!this.batchExportBusy) {
              this.showBatchExportDialog = false;
            }
          })
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 16, bottom: 14 })
        .border({ width: { bottom: 1 }, color: this.themeTokens().divider })

        Row({ space: 18 }) {
          Column({ space: 10 }) {
            Row() {
              Text(`选择项目 · ${this.batchExportSelectedProjectIds.length}`)
                .fontSize(LUMEN_METRICS.fontSm)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.themeTokens().textPrimary)
              Blank()
              Button('全选')
                .height(30)
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.themeTokens().textSecondary)
                .borderRadius(9)
                .backgroundColor(this.themeTokens().control)
                .onClick(() => {
                  const ids: string[] = [];
                  for (let index = 0; index < this.projectSummaries.length && index < 100; index += 1) {
                    ids.push(this.projectSummaries[index].projectId);
                  }
                  this.batchExportSelectedProjectIds = ids;
                })
            }
            .width('100%')

            Scroll() {
              Column({ space: 7 }) {
                if (this.projectSummaries.length === 0) {
                  Text('还没有可导出的已保存项目。')
                    .width('100%')
                    .fontSize(LUMEN_METRICS.fontSm)
                    .fontColor(this.themeTokens().textTertiary)
                    .padding({ top: 30, bottom: 30 })
                    .textAlign(TextAlign.Center)
                }
                ForEach(this.projectSummaries, (project: ProjectMetadata) => {
                  Row({ space: 10 }) {
                    LumenIcon({
                      name: this.batchProjectSelected(project.projectId) ? 'mask' : 'layers',
                      iconSize: 18,
                      color: this.batchProjectSelected(project.projectId)
                        ? this.themeTokens().iconActive : this.themeTokens().icon
                    })
                    Column({ space: 2 }) {
                      Text(project.name)
                        .fontSize(LUMEN_METRICS.fontSm)
                        .fontColor(this.themeTokens().textPrimary)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text(`${project.layerCount} 个图层 · ${project.isRaw ? '含 RAW' : '图像项目'}`)
                        .fontSize(LUMEN_METRICS.fontXs)
                        .fontColor(this.themeTokens().textTertiary)
                    }
                    .layoutWeight(1)
                    .alignItems(HorizontalAlign.Start)
                  }
                  .width('100%')
                  .height(52)
                  .padding({ left: 12, right: 12 })
                  .borderRadius(10)
                  .backgroundColor(this.batchProjectSelected(project.projectId)
                    ? this.themeTokens().layerRowActive : this.themeTokens().panelStrong)
                  .onClick(() => this.toggleBatchProject(project.projectId))
                }, (project: ProjectMetadata) => `${project.projectId}-${this.batchProjectSelected(project.projectId)}`)
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            }
            .width('100%')
            .height(230)
            .scrollBar(BarState.Off)

            Text('输出设置')
              .width('100%')
              .fontSize(LUMEN_METRICS.fontSm)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.themeTokens().textPrimary)
            Row({ space: 8 }) {
              this.workflowChoiceButton('JPEG', this.batchExportFormat === 'JPEG', () => {
                this.batchExportFormat = 'JPEG';
              })
              this.workflowChoiceButton('PNG', this.batchExportFormat === 'PNG', () => {
                this.batchExportFormat = 'PNG';
              })
              this.workflowChoiceButton('TIFF', this.batchExportFormat === 'TIFF', () => {
                this.batchExportFormat = 'TIFF';
              })
            }
            .width('100%')
            if (this.batchExportFormat === 'JPEG') {
              this.workflowParameterSlider('JPEG 质量', this.batchExportQuality, 50, 100, (value: number) => {
                this.batchExportQuality = value;
              })
            } else {
              Button(this.exportTransparentBackground ? '透明背景 · 开' : '透明背景 · 关')
                .width('100%')
                .height(34)
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.themeTokens().textPrimary)
                .borderRadius(10)
                .backgroundColor(this.themeTokens().control)
                .onClick(() => {
                  this.exportTransparentBackground = !this.exportTransparentBackground;
                })
            }
            Button(this.exportKeepMetadata ? '拍摄信息 · 保留' : '拍摄信息 · 移除')
              .width('100%')
              .height(34)
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.themeTokens().textPrimary)
              .borderRadius(10)
              .backgroundColor(this.themeTokens().control)
              .onClick(() => {
                this.exportKeepMetadata = !this.exportKeepMetadata;
              })
            this.primaryButton(
              this.batchExportBusy ? '正在导出' : '选择位置并开始',
              !this.batchExportBusy && this.batchExportSelectedProjectIds.length > 0,
              () => {
                void this.startBatchExport();
              }
            )
          }
          .width(330)
          .alignItems(HorizontalAlign.Start)

          Column({ space: 10 }) {
            Row() {
              Text('导出队列')
                .fontSize(LUMEN_METRICS.fontSm)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.themeTokens().textPrimary)
              Blank()
              Button('刷新')
                .height(30)
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.themeTokens().textSecondary)
                .borderRadius(9)
                .backgroundColor(this.themeTokens().control)
                .onClick(() => this.refreshBatchExportQueues())
            }
            .width('100%')

            Scroll() {
              Column({ space: 8 }) {
                if (this.batchExportQueues.length === 0) {
                  Text('暂无批量导出记录。')
                    .width('100%')
                    .fontSize(LUMEN_METRICS.fontSm)
                    .fontColor(this.themeTokens().textTertiary)
                    .padding({ top: 36, bottom: 36 })
                    .textAlign(TextAlign.Center)
                }
                ForEach(this.batchExportQueues, (queue: BatchExportQueue) => {
                  Column({ space: 8 }) {
                    Row() {
                      Column({ space: 2 }) {
                        Text(`${this.batchQueueStatusLabel(queue.status)} · ${queue.items.length} 项`)
                          .fontSize(LUMEN_METRICS.fontSm)
                          .fontWeight(FontWeight.Medium)
                          .fontColor(this.themeTokens().textPrimary)
                        Text(queue.progress.message)
                          .fontSize(LUMEN_METRICS.fontXs)
                          .fontColor(this.themeTokens().textTertiary)
                          .maxLines(2)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                      }
                      .layoutWeight(1)
                      .alignItems(HorizontalAlign.Start)
                      Text(`${Math.round(queue.progress.fraction * 100)}%`)
                        .fontSize(LUMEN_METRICS.fontSm)
                        .fontColor(this.themeTokens().iconActive)
                    }
                    .width('100%')
                    Progress({ value: queue.progress.fraction * 100, total: 100, type: ProgressType.Linear })
                      .width('100%')
                      .height(4)
                      .color(this.themeTokens().accent)
                      .backgroundColor(this.themeTokens().control)
                    if (this.batchQueueFailures(queue).length > 0) {
                      Column({ space: 5 }) {
                        ForEach(this.batchQueueFailures(queue), (item: BatchExportItem) => {
                          Row({ space: 6 }) {
                            LumenIcon({ name: 'help', iconSize: 14, color: this.themeTokens().danger })
                            Text(`${item.sourceProjectName}：${item.failure === undefined ? '导出失败' : item.failure.message}`)
                              .layoutWeight(1)
                              .fontSize(10)
                              .fontColor(this.themeTokens().danger)
                              .maxLines(2)
                              .textOverflow({ overflow: TextOverflow.Ellipsis })
                          }
                          .width('100%')
                        }, (item: BatchExportItem) => `${item.itemId}-${item.updatedAt}`)
                        Button('反馈失败项')
                          .height(32)
                          .fontSize(LUMEN_METRICS.fontXs)
                          .fontColor(this.themeTokens().danger)
                          .borderRadius(9)
                          .backgroundColor(this.themeTokens().control)
                          .onClick(() => this.reportBatchQueueFailures(queue))
                      }
                      .width('100%')
                      .padding(8)
                      .borderRadius(9)
                      .backgroundColor(this.themeTokens().dangerBg)
                    }
                    Row({ space: 7 }) {
                      if (queue.status === 'queued') {
                        this.ghostButton('开始', () => {
                          void this.runBatchExportQueue(queue.queueId, false);
                        })
                      } else if (queue.status === 'paused') {
                        this.ghostButton('继续', () => {
                          void this.runBatchExportQueue(queue.queueId, true);
                        })
                      } else if (queue.status === 'running' || queue.status === 'pause-requested') {
                        this.ghostButton('暂停', () => this.pauseBatchExport(queue.queueId))
                      } else if (queue.status === 'failed' || queue.status === 'cancelled') {
                        this.ghostButton('重试未完成项', () => this.retryBatchExport(queue.queueId))
                      }
                      if (queue.status !== 'succeeded' && queue.status !== 'cancelled') {
                        this.ghostButton('取消', () => this.cancelBatchExport(queue.queueId))
                      }
                      if (queue.status === 'succeeded' || queue.status === 'failed' || queue.status === 'cancelled') {
                        Button('删除记录')
                          .height(34)
                          .fontSize(LUMEN_METRICS.fontXs)
                          .fontColor(this.themeTokens().danger)
                          .borderRadius(9)
                          .backgroundColor(this.themeTokens().dangerBg)
                          .onClick(() => this.deleteBatchExportQueue(queue.queueId))
                      }
                    }
                    .width('100%')
                  }
                  .width('100%')
                  .padding(12)
                  .borderRadius(12)
                  .backgroundColor(this.themeTokens().panelStrong)
                }, (queue: BatchExportQueue) => `${queue.queueId}-${queue.status}-${queue.progress.updatedAt}`)
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            }
            .width('100%')
            .layoutWeight(1)
            .scrollBar(BarState.Off)

            if (this.batchExportMessage !== '') {
              Text(this.batchExportMessage)
                .width('100%')
                .fontSize(LUMEN_METRICS.fontXs)
                .fontColor(this.batchExportMessage.includes('失败')
                  ? this.themeTokens().danger : this.themeTokens().textSecondary)
                .maxLines(2)
            }
          }
          .layoutWeight(1)
          .height('100%')
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .layoutWeight(1)
        .padding(18)
        .alignItems(VerticalAlign.Top)
      }
      .width(this.responsiveModalWidth(900, 40))
      .height(this.responsiveModalHeight(650, 40))
      .borderRadius(14)
      .backgroundColor(this.themeTokens().panelElevated)
      .border({ width: 1, color: this.themeTokens().borderStrong })
      .clip(true)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private importInfoRow(label: string, value: string) {
    Row({ space: LUMEN_METRICS.spaceSm }) {
      Text(label)
        .width(72)
        .fontSize(LUMEN_METRICS.fontSm)
        .fontColor(this.themeTokens().textTertiary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      Text(value)
        .fontSize(LUMEN_METRICS.fontSm)
        .fontColor(this.themeTokens().textSecondary)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
    }
    .width('100%')
    .constraintSize({ minHeight: 30 })
    .alignItems(VerticalAlign.Center)
  }
}
