import {
  PanoramaControlPoint,
  TimelapseBadFramePolicy,
  TimelapseKeyframe
} from '../../models/LandscapeWorkflow';
import {
  PanoramaChannelStatistics,
  PanoramaSimilarityTransform,
  PanoramaTransformBounds
} from './PanoramaAlignmentMath';
import { ProjectiveTransform } from './ProjectiveAlignmentMath';
import {
  TimelapseBadFrameAnalysis,
  TimelapseBrightnessTrendPoint,
  TimelapseSafeCropInfo
} from './TimelapseAnalysisMath';

/**
 * 工作流输出清单的纯数据形状。与执行器分离后，清单版本迁移、读取器和后续
 * 策略执行器可以共享这些结构，不需要依赖 6000 行的 WorkflowExecutionService。
 */
export interface PanoramaRawCrop {
  x: number;
  y: number;
  width: number;
  height: number;
}

export interface PanoramaManifestSource {
  assetId: string;
  displayName: string;
  sourceWidth: number;
  sourceHeight: number;
  transform: PanoramaSimilarityTransform;
  projectiveTransform: ProjectiveTransform;
  exposureWhiteBalanceGain: PanoramaChannelStatistics;
  photometricSampleCount?: number;
  photometricWorkingSpace?: string;
}

export interface PanoramaManifestPair {
  referenceAssetId: string;
  currentAssetId: string;
  matchCount: number;
  inlierCount: number;
  confidence: number;
  projectiveConfidence: number;
  projectiveModelUsed: boolean;
  overlapRatio: number;
  medianReprojectionResidualPixels: number | null;
  p95ReprojectionResidualPixels: number | null;
  graphResidualPixels: number | null;
  excludedByGlobalSolve: boolean;
  rejectedReason: string;
}

export interface PanoramaManifestOverlap {
  minimumX: number;
  minimumY: number;
  maximumX: number;
  maximumY: number;
}

export interface PanoramaManifestSeam {
  assetId: string;
  axis: string;
  sampleCount: number;
  overlap: PanoramaManifestOverlap;
  meanNormalizedEnergy: number;
}

export interface PanoramaAlignmentManifest {
  kind: string;
  version: number;
  jobId: string;
  taskId: string;
  assetSetId: string;
  referenceAssetId: string;
  model: string;
  projection: string;
  /** 兼容旧配方时保留原请求，projection 始终记录实际输出，不能冒充旧投影。 */
  requestedProjection?: string;
  projectionFallbackReason?: string;
  outputWidth: number;
  outputHeight: number;
  uncroppedBounds: PanoramaTransformBounds;
  crop: PanoramaRawCrop;
  globalMedianResidualPixels: number;
  globalP95ResidualPixels: number;
  excludedEdgeCount: number;
  manualControlPoints: PanoramaControlPoint[];
  horizonDegrees: number;
  sources: PanoramaManifestSource[];
  pairDiagnostics: PanoramaManifestPair[];
  seams: PanoramaManifestSeam[];
  limitations: string[];
  createdAt: string;
}

export interface TimelapseFrameRecord {
  index: number;
  sourceIndex: number;
  assetId: string;
  sourceName: string;
  uri: string;
  sourceLuminance: number;
  correction: number;
  grade: TimelapseKeyframe;
}

export interface TimelapseBrightnessManifestPoint extends TimelapseBrightnessTrendPoint {
  sourceIndex: number;
  assetId: string;
}

export interface TimelapseBadFrameManifestRecord extends TimelapseBadFrameAnalysis {
  sourceIndex: number;
  assetId: string;
  sourceName: string;
}

export interface TimelapseLuminanceRoiManifest {
  centerX: number;
  centerY: number;
  widthRatio: number;
  heightRatio: number;
  percent: number;
}

export interface TimelapseManifest {
  kind: string;
  version: number;
  jobId: string;
  createdAt: string;
  framesPerSecond: number;
  format: string;
  width: number;
  height: number;
  frameCount: number;
  sourceFrameCount: number;
  excludedFrameCount: number;
  deflickerStrength: number;
  stabilizationStrength: number;
  startExposureEv: number;
  endExposureEv: number;
  keyframes: TimelapseKeyframe[];
  luminanceRoi: TimelapseLuminanceRoiManifest;
  brightnessTrend: TimelapseBrightnessManifestPoint[];
  badFramePolicy: TimelapseBadFramePolicy;
  badFrameAnalysis: TimelapseBadFrameManifestRecord[];
  safeCrop: TimelapseSafeCropInfo;
  frames: TimelapseFrameRecord[];
}
