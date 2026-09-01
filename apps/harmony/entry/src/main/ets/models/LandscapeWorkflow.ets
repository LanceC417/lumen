/**
 * 风光摄影工作流的持久化领域模型。
 *
 * AssetSet、WorkflowTask 与 WorkflowJob 被刻意拆开：素材事实、用户意图、
 * 一次执行状态分别落盘，恢复任务时不会用 UI 临时状态猜测输入或进度。
 */

export const LUMEN_WORKFLOW_SCHEMA_VERSION: number = 1;
export const LUMEN_ASSET_SET_FILE_KIND: string = 'lumen-asset-set';
export const LUMEN_WORKFLOW_TASK_FILE_KIND: string = 'lumen-workflow-task';
export const LUMEN_WORKFLOW_JOB_FILE_KIND: string = 'lumen-workflow-job';

export type LandscapeWorkflowKind =
  'hdr' |
  'focus-stack' |
  'stack' |
  'panorama' |
  'milky-way-star-reduction' |
  'timelapse';

export type WorkflowDiagnosticSeverity = 'info' | 'warning' | 'error';
export type WorkflowDiagnosticScope = 'asset' | 'asset-set' | 'task' | 'job' | 'output' | 'storage';

export interface WorkflowDiagnostic {
  id: string;
  occurredAt: string;
  severity: WorkflowDiagnosticSeverity;
  scope: WorkflowDiagnosticScope;
  code: string;
  subjectId: string;
  message: string;
  recoverySuggestion: string;
}

export type WorkflowAssetState = 'available' | 'unsupported' | 'unreadable' | 'duplicate' | 'missing';

export type WorkflowAssetAnalysisStatus = 'analyzed' | 'unavailable';

export type WorkflowAssetQualityReason =
  'low-score' |
  'low-sharpness' |
  'high-noise' |
  'shadow-clipping' |
  'highlight-clipping' |
  'underexposed' |
  'overexposed';

/** 银河序列中素材参与的坐标域；旧任务缺失时按同时参与天空与地景迁移。 */
export type MilkyWayAssetRole = 'both' | 'sky' | 'ground';

export interface WorkflowAssetQualityAnalysis {
  analysisVersion: number;
  status: WorkflowAssetAnalysisStatus;
  meanLuminance: number;
  contrast: number;
  sharpness: number;
  /** 缩略图平坦区域的高频残差估计，0 到 1；不冒充传感器读出噪声。 */
  noiseLevel?: number;
  shadowClippingRatio: number;
  highlightClippingRatio: number;
  qualityScore: number;
  /** 可解释的筛片原因；UI 不需要从总分反推。 */
  reasonCodes?: WorkflowAssetQualityReason[];
  evaluatedAt: string;
  unavailableReason?: string;
  /** 3×3 低频明度指纹，只用于本地素材连续性判断。 */
  visualSignature?: number[];
}

export interface WorkflowCaptureMetadata {
  capturedAtMs?: number;
  exposureSeconds?: number;
  focalLengthMm?: number;
  aperture?: number;
  iso?: number;
}

export interface WorkflowAssetGroupingRecommendation {
  groupId: string;
  groupNumber: number;
  reason: string;
}

export interface WorkflowAsset {
  assetId: string;
  sourceUri: string;
  localUri: string;
  displayName: string;
  extension: string;
  sizeBytes: number;
  modifiedTimeSeconds: number;
  pixelWidth: number;
  pixelHeight: number;
  /** localUri 是否仍为未显影 RAW；新导入成功后必须为 false，旧素材迁移期间可暂为 true。 */
  isRaw: boolean;
  /** 原始选择是否为 RAW；即使 localUri 已是 TIFF/PNG，也保留来源事实。 */
  sourceWasRaw?: boolean;
  /** RAW 原片在素材集目录中的托管路径；localUri 则始终指向 ImageKit 可解码的显影中间图。 */
  rawSourceUri?: string;
  rawDevelopedFormat?: 'PNG' | 'TIFF';
  rawDevelopedBitsPerChannel?: number;
  state: WorkflowAssetState;
  included: boolean;
  /** 用户手工筛片星级，0 表示未评分；质量分析分数不能替代创作者的审美选择。 */
  userRating?: number;
  /** 仅银河工作流读取；独立地景帧可标为 ground，纯星空帧可标为 sky。 */
  milkyWayRole?: MilkyWayAssetRole;
  qualityAnalysis?: WorkflowAssetQualityAnalysis;
  captureMetadata?: WorkflowCaptureMetadata;
  groupingRecommendation?: WorkflowAssetGroupingRecommendation;
  diagnostics: WorkflowDiagnostic[];
}

export type AssetSetState = 'valid' | 'invalid';
export type AssetSetReviewState = 'pending' | 'confirmed';

export interface AssetSet {
  kind: string;
  schemaVersion: number;
  assetSetId: string;
  workflowKind: LandscapeWorkflowKind;
  name: string;
  createdAt: string;
  updatedAt: string;
  state: AssetSetState;
  /** pending 素材集尚未挂接任务，退出审阅时可以安全整组清理。旧项目缺失时按 confirmed 迁移。 */
  reviewState?: AssetSetReviewState;
  assets: WorkflowAsset[];
  analysisVersion: number;
  recommendedReferenceAssetId: string;
  /** 自动分组仅提供建议；最终 included 仍由用户确认。 */
  recommendedGroupId?: string;
  groupingRecommendationSummary?: string;
  diagnostics: WorkflowDiagnostic[];
}

export interface WorkflowStageContract {
  stageId: string;
  displayName: string;
  checkpointRequired: boolean;
}

/**
 * 引擎和 UI 共同消费的稳定合同。engineId 是真实处理引擎接入点，
 * 不是“已实现”标记；任务只有写入真实输出并通过校验后才能 succeeded。
 */
export interface WorkflowContract {
  contractId: string;
  contractVersion: number;
  workflowKind: LandscapeWorkflowKind;
  displayName: string;
  engineId: string;
  minimumAssetCount: number;
  maximumAssetCount: number;
  recommendedAssetCount: number;
  acceptedExtensions: string[];
  allowMixedDimensions: boolean;
  stages: WorkflowStageContract[];
}

export type StackBlendMethod = 'average' | 'median' | 'maximum' | 'minimum';
export type StackIntent = 'denoise' | 'long-exposure' | 'remove-people' | 'light-trails';
/** 银河时序轨迹候选的处理决定；separate-output 会从主结果移除并交付透明 PNG。 */
export type MilkyWayTransientDecisionAction = 'delete' | 'keep' | 'separate-output';
/** 堆栈运动区域候选的处理决定；keep 明确保留参考帧中的对应区域。 */
export type StackMotionObjectDecisionAction = 'delete' | 'keep';

export interface MilkyWayTransientDecision {
  candidateId: string;
  action: MilkyWayTransientDecisionAction;
}

export interface StackMotionObjectDecision {
  candidateId: string;
  action: StackMotionObjectDecisionAction;
}
export type HdrMergeMode = 'natural-fusion' | 'radiance-32f';
export type PanoramaProjection = 'auto' | 'perspective' | 'cylindrical' | 'spherical';
export type TimelapseOutputFormat = 'mp4' | 'image-sequence';

/**
 * 持久化手工控制点使用各自素材的归一化坐标，原图或代理图尺寸变化后仍可重算。
 * referenceAssetId 是目标坐标，currentAssetId 是被映射的来源坐标。
 */
export interface PanoramaControlPoint {
  controlPointId: string;
  referenceAssetId: string;
  currentAssetId: string;
  referenceX: number;
  referenceY: number;
  currentX: number;
  currentY: number;
}

export interface TimelapseKeyframe {
  /** 归一化时间位置，0 为首帧，1 为末帧；素材数量变化后仍可复用。 */
  position: number;
  exposureEv: number;
  /** 相对色温偏移，-100 冷到 +100 暖。 */
  temperature: number;
  tint: number;
  contrast: number;
  saturation: number;
  /** 高光区亮度恢复，-100 到 100。 */
  highlights: number;
  /** 阴影区亮度恢复，-100 到 100。 */
  shadows: number;
  /** 仅蓝色 HSL 通道的饱和度，-100 到 100。 */
  blueSaturation: number;
  /** 语义天空局部曝光，-3 到 3 EV。 */
  skyExposureEv: number;
}

export type TimelapseBadFramePolicy = 'keep' | 'exclude';

/** 延时结果复核后的逐帧决定；assetId 绑定原素材，不依赖输出序号。 */
export interface TimelapseBadFrameDecision {
  assetId: string;
  included: boolean;
}

/**
 * V1 合同中的参数全集。每种工作流只读取与自身相关的字段，Catalog 会校验
 * 必填项和数值范围，避免把任意 JSON 当作可执行参数。
 */
export interface WorkflowParameters {
  alignImages: boolean;
  outputColorProfile: string;
  /** 加权曝光融合直接交付自然观感 PNG；32F 模式同时交付可继续计算的 RGB Float32 PFM 合成缓存。 */
  hdrMergeMode?: HdrMergeMode;
  hdrDeghostStrength?: number;
  hdrToneCompression?: number;
  focusDepthSmoothing?: number;
  stackBlendMethod?: StackBlendMethod;
  /** 用户选择的题材目标；与底层混合方式分开保存，重开任务后不会退化为算法名。 */
  stackIntent?: StackIntent;
  /** 降噪模式的离群值剔除强度，0–100。 */
  stackOutlierRejection?: number;
  /** 长曝光模式从参考帧到完整时间平均的平滑强度，0–100。 */
  stackMotionSmoothing?: number;
  /** 单帧曝光秒数，仅用于持久化/显示等效总曝光，不猜测 EXIF。 */
  stackFrameExposureSeconds?: number;
  /** 去人模式的运动对象检测灵敏度，0–100。 */
  stackObjectSensitivity?: number;
  /** 已由真实时序分析产生的运动区域候选决定；旧任务缺失时全部按 delete 处理。 */
  stackMotionObjectDecisions?: StackMotionObjectDecision[];
  /** 星轨/光轨双端点断点修补半径，0–3 像素。 */
  stackTrailGapRepairRadius?: number;
  panoramaProjection?: PanoramaProjection;
  panoramaCropToContent?: boolean;
  /** 用户确认的归一化控制点，作为 RANSAC 后的高权重真实几何约束。 */
  panoramaControlPoints?: PanoramaControlPoint[];
  /** 数值地平线校正；正值为顺时针，执行时并入全局相机姿态。 */
  panoramaHorizonDegrees?: number;
  starReductionRadius?: number;
  starReductionStrength?: number;
  /** 多帧星空配准后，时序亮度离群轨迹的检测灵敏度，0–100。 */
  milkyWayTransientSensitivity?: number;
  /** 轨迹候选逐项决定；未知 candidateId 会被忽略，便于素材变化后安全重算。 */
  milkyWayTransientDecisions?: MilkyWayTransientDecision[];
  timelapseFramesPerSecond?: number;
  timelapseOutputFormat?: TimelapseOutputFormat;
  /** 去闪曲线应用强度，0 保留实测曝光，100 完全应用稳健平滑曲线。 */
  timelapseDeflickerStrength?: number;
  /** 两端关键帧的结束曝光目标；首帧固定为 0 EV，中间帧线性插值。 */
  timelapseEndExposureEv?: number;
  /** 任意位置关键帧；旧任务缺失时由 timelapseEndExposureEv 迁移为首尾两点。 */
  timelapseKeyframes?: TimelapseKeyframe[];
  /** 相似变换稳定强度，0 不稳定，100 完全应用位移、旋转与尺度校正。 */
  timelapseStabilizationStrength?: number;
  /** 中央亮度测光 ROI 的宽高百分比，10 到 100。 */
  timelapseLuminanceRoiPercent?: number;
  /** 自动检测到坏帧后保留原序列，或从输出中剔除并在清单保留诊断。 */
  timelapseBadFramePolicy?: TimelapseBadFramePolicy;
  /** 用户复核坏帧清单后的逐帧覆盖；未列出的帧继续遵循自动策略。 */
  timelapseBadFrameDecisions?: TimelapseBadFrameDecision[];
}

export interface WorkflowTask {
  kind: string;
  schemaVersion: number;
  taskId: string;
  projectId: string;
  assetSetId: string;
  workflowKind: LandscapeWorkflowKind;
  contractId: string;
  contractVersion: number;
  selectedAssetIds: string[];
  referenceAssetId: string;
  executionPlan: WorkflowExecutionPlan;
  parameters: WorkflowParameters;
  createdAt: string;
  updatedAt: string;
  diagnostics: WorkflowDiagnostic[];
}

/** 持久化的可重算配方，避免重新打开后依赖临时 UI 状态猜测来源与算法。 */
export interface WorkflowExecutionPlan {
  planVersion: number;
  engineId: string;
  engineVersion: string;
  algorithmVersion: string;
  sourceAssetIds: string[];
  referenceAssetId: string;
  parameters: WorkflowParameters;
  createdAt: string;
}

export type WorkflowJobStatus =
  'queued' |
  'validating' |
  'ready' |
  'running' |
  'pause-requested' |
  'paused' |
  'cancel-requested' |
  'cancelled' |
  'failed' |
  'succeeded';

export interface WorkflowProgress {
  phase: string;
  completedUnits: number;
  totalUnits: number;
  fraction: number;
  message: string;
  updatedAt: string;
}

export interface WorkflowCheckpoint {
  checkpointVersion: number;
  phase: string;
  completedUnits: number;
  totalUnits: number;
  completedAssetIds: string[];
  temporaryOutputUris: string[];
  engineStateJson: string;
  updatedAt: string;
}

export interface WorkflowFailure {
  code: string;
  message: string;
  phase: string;
  recoverable: boolean;
  occurredAt: string;
}

export interface WorkflowOutputArtifact {
  artifactId: string;
  role: string;
  uri: string;
  mimeType: string;
  sizeBytes: number;
  createdAt: string;
}

export interface WorkflowJob {
  kind: string;
  schemaVersion: number;
  jobId: string;
  taskId: string;
  workflowKind: LandscapeWorkflowKind;
  status: WorkflowJobStatus;
  progress: WorkflowProgress;
  checkpoint: WorkflowCheckpoint;
  cancelRequested: boolean;
  pauseRequested: boolean;
  attemptCount: number;
  createdAt: string;
  updatedAt: string;
  startedAt: string;
  finishedAt: string;
  failure?: WorkflowFailure;
  outputs: WorkflowOutputArtifact[];
  diagnostics: WorkflowDiagnostic[];
}

export interface WorkflowTaskJobBundle {
  task: WorkflowTask;
  job: WorkflowJob;
}

/** 引擎领取任务后拿到的完整、已校验执行信封。 */
export interface WorkflowExecutionEnvelope {
  contract: WorkflowContract;
  assetSet: AssetSet;
  task: WorkflowTask;
  job: WorkflowJob;
}

/** 引擎汇报一次真实进展时使用，fraction 始终由服务端本地推导。 */
export interface WorkflowProgressUpdate {
  phase: string;
  completedUnits: number;
  totalUnits: number;
  message: string;
  completedAssetIds: string[];
  temporaryOutputUris: string[];
  engineStateJson: string;
}

/** completeJob 只接受候选路径，服务会重新 stat 后生成正式 artifact。 */
export interface WorkflowOutputCandidate {
  role: string;
  uri: string;
  mimeType: string;
}
