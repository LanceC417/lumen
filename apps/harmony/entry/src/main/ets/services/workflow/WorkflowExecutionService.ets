import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { util } from '@kit.ArkTS';
import {
  MilkyWayTransientDecision,
  LandscapeWorkflowKind,
  PanoramaControlPoint,
  StackBlendMethod,
  StackIntent,
  TimelapseBadFramePolicy,
  TimelapseKeyframe,
  WorkflowAsset,
  WorkflowExecutionEnvelope,
  WorkflowJob,
  WorkflowOutputCandidate
} from '../../models/LandscapeWorkflow';
import {
  TEMPORAL_CANDIDATE_MANIFEST_KIND,
  TemporalCandidateManifest,
  TemporalCandidateManifestItem
} from '../../models/TemporalCandidateContracts';
import {
  SourceFrameAlignmentManifest,
  SourceFrameAlignmentTransform
} from '../../models/SourceFrameBrushContracts';
import {
  TimelapseVideoCancelToken,
  TimelapseVideoError,
  TimelapseVideoExportResult,
  TimelapseVideoFrame,
  TimelapseVideoProgress
} from '../../models/TimelapseVideoContracts';
import { WorkflowJobService } from './WorkflowJobService';
import { TimelapseVideoExportService } from './TimelapseVideoExportService';
import {
  WorkflowContinuousTaskService
} from './WorkflowContinuousTaskService';
import {
  AlignmentEstimate,
  alignmentSimilarityOverlapRatio,
  sampleAlignmentBilinear
} from './MultiScaleAlignmentMath';
import {
  WorkflowTaskPoolError,
  WorkflowTaskPoolService
} from './WorkflowTaskPoolService';
import {
  calculateWorkflowPanoramaBounds,
  classifyWorkflowPanoramaAxis,
  estimateStripedDecodePeakBytes,
  planWorkflowStripe,
  WORKFLOW_MAX_PANORAMA_OUTPUT_PIXELS,
  WORKFLOW_MAX_SOURCE_PIXELS,
  WORKFLOW_MEMORY_BUDGET_BYTES,
  WorkflowPanoramaBounds,
  WorkflowRasterPlacement
} from './WorkflowStripeMath';
import { WorkflowStripedPngEncoder } from './WorkflowStripedPngEncoder';
import {
  applyLongExposureSmoothing,
  removeMovingObjectsStripe,
  repairTrailGapsStripe,
  robustDenoiseStripe,
  StackModeOptions
} from './StackModeMath';
import {
  ImageColorProfileService,
  WORKFLOW_WIDE_GAMUT_MAX_PIXELS
} from '../render/ImageColorProfileService';
import {
  interpolateTimelapseKeyframe,
  normalizeTimelapseKeyframes
} from './TimelapseKeyframeMath';
import {
  analyzeTimelapseFrames,
  createTimelapseBrightnessTrend,
  describeTimelapseSafeCrop,
  measureCentralLuminance,
  measureTimelapseSharpness,
  TimelapseAnalysisInput,
  TimelapseBadFrameAnalysis,
  TimelapseBrightnessTrendPoint,
  TimelapseSafeCropInfo
} from './TimelapseAnalysisMath';
import { resolveTimelapseFrameInclusion } from './TimelapseDecisionMath';
import {
  buildPanoramaSeamPath,
  calculatePanoramaTransformBounds,
  estimatePanoramaPreparedPair,
  invertPanoramaTransform,
  panoramaPhotometricGains,
  panoramaSeamCurrentWeight,
  panoramaTransformPoint,
  preparePanoramaFeatures,
  rotatePanoramaPoses,
  scalePanoramaPose,
  solvePanoramaGraph,
  PanoramaChannelStatistics,
  PanoramaGraphEdge,
  PanoramaGraphSolution,
  PanoramaPairEstimate,
  PanoramaPoint,
  PanoramaPointMatch,
  PanoramaPreparedFeatures,
  PanoramaSeamPath,
  PanoramaSimilarityTransform,
  PanoramaTransformBounds
} from './PanoramaAlignmentMath';
import {
  createSkyMaskCoverage,
  createStarMaskCoverage,
  RasterSkyMaskOptions,
  RasterStarMaskOptions
} from '../editor/SemanticMaskMath';
import {
  composeMotionObjectStripe,
  composeTransientAwareGalaxyStripe,
  detectMotionObjectCandidates,
  detectTransientTrailCandidates,
  MotionObjectDetection,
  resolveMotionObjectDecision,
  resolveTransientDecision,
  TemporalRegionCandidate,
  TransientTrailDetection
} from './TemporalCandidateMath';

const OUTPUT_DIRECTORY_NAME: string = 'lumen-workflow-outputs';
const MAX_WORKING_BYTES: number = WORKFLOW_MEMORY_BUDGET_BYTES;
const MAX_SINGLE_IMAGE_PIXELS: number = WORKFLOW_MAX_SOURCE_PIXELS;
const MAX_PANORAMA_PIXELS: number = WORKFLOW_MAX_PANORAMA_OUTPUT_PIXELS;
const ALIGNMENT_LONG_EDGE_LARGE_SET: number = 320;
const ALIGNMENT_LONG_EDGE_MEDIUM_SET: number = 512;
const ALIGNMENT_LONG_EDGE_SMALL_SET: number = 768;
const ALIGNMENT_LONG_EDGE_VERY_LARGE_SET: number = 192;
const PANORAMA_THUMBNAIL_HEIGHT_SMALL_SET: number = 192;
const PANORAMA_THUMBNAIL_HEIGHT_MEDIUM_SET: number = 128;
const PANORAMA_THUMBNAIL_HEIGHT_LARGE_SET: number = 96;
const ROWS_PER_YIELD: number = 16;
const LOCAL_RASTER_CHECKPOINT_VERSION: string = 'local-raster-v4-similarity-striped-24mp';

interface RasterSize {
  width: number;
  height: number;
}

interface RasterDescriptor {
  asset: WorkflowAsset;
  rawWidth: number;
  rawHeight: number;
  width: number;
  height: number;
  orientation: number;
}

interface RasterFrame {
  assetId: string;
  displayName: string;
  pixels: Uint8Array;
  width: number;
  height: number;
}

interface LumaThumbnail {
  pixels: Float32Array;
  width: number;
  height: number;
  mean: number;
}

interface PreparedRaster {
  descriptors: RasterDescriptor[];
  thumbnails: LumaThumbnail[];
}

interface PreparedGalaxyRaster extends PreparedRaster {
  skyThumbnails: LumaThumbnail[];
  groundThumbnails: LumaThumbnail[];
}

interface TranslationOffset {
  x: number;
  y: number;
  rotationRadians: number;
  scale: number;
  score: number;
  confidence: number;
  overlapRatio: number;
  peakMargin: number;
}

interface AlignmentAffine {
  a: number;
  b: number;
  c: number;
  d: number;
  tx: number;
  ty: number;
}

interface AlignmentCropBounds {
  left: number;
  top: number;
  right: number;
  bottom: number;
}

interface CropRect {
  x: number;
  y: number;
  width: number;
  height: number;
}

interface EngineCheckpointState {
  outputDirectory: string;
  algorithm: string;
  width: number;
  height: number;
  detail: string;
  /** false 表示系统未授予 taskKeeping，本次只能在前台持续执行。 */
  continuousBackgroundAvailable?: boolean;
}

interface WorkflowExecutionResult {
  candidates: WorkflowOutputCandidate[];
}

interface SourceHandle {
  source: image.ImageSource;
  file: fileIo.File;
}

interface ImageInfoSize {
  width: number;
  height: number;
}

interface ImageInfoValue {
  size: ImageInfoSize;
}

interface PanoramaPlacement {
  x: number;
  y: number;
  score: number;
}

interface PanoramaCanvas {
  pixels: Uint8Array;
  width: number;
  height: number;
  lastX: number;
  lastY: number;
  seams: PanoramaSeam[];
}

interface PanoramaSeam {
  /** vertical 表示左右画面之间的竖向接缝；horizontal 表示多排画面之间的横向接缝。 */
  axis: 'vertical' | 'horizontal';
  position: number;
}

interface PanoramaStitchResult {
  canvas: PanoramaCanvas;
  seam?: PanoramaSeam;
}

interface RawRasterStore {
  path: string;
  width: number;
  height: number;
}

interface TemporalLumaProxy {
  frames: Uint8Array[];
  width: number;
  height: number;
}

interface PanoramaRawPlacement extends WorkflowRasterPlacement {
  store: RawRasterStore;
  deltaX: number;
  deltaY: number;
}

interface PanoramaGraphAttempt {
  referenceIndex: number;
  currentIndex: number;
  estimate: PanoramaPairEstimate;
}

interface PanoramaWarpStore {
  frameIndex: number;
  store: RawRasterStore;
  pose: PanoramaSimilarityTransform;
  inversePose: PanoramaSimilarityTransform;
  bounds: PanoramaTransformBounds;
  gains: PanoramaChannelStatistics;
  seam?: PanoramaSeamPath;
}

interface PanoramaRawCrop {
  x: number;
  y: number;
  width: number;
  height: number;
}

interface PanoramaManifestSource {
  assetId: string;
  displayName: string;
  sourceWidth: number;
  sourceHeight: number;
  transform: PanoramaSimilarityTransform;
  exposureWhiteBalanceGain: PanoramaChannelStatistics;
}

interface PanoramaManifestPair {
  referenceAssetId: string;
  currentAssetId: string;
  matchCount: number;
  inlierCount: number;
  confidence: number;
  overlapRatio: number;
  medianReprojectionResidualPixels: number | null;
  p95ReprojectionResidualPixels: number | null;
  graphResidualPixels: number | null;
  excludedByGlobalSolve: boolean;
  rejectedReason: string;
}

interface PanoramaManifestOverlap {
  minimumX: number;
  minimumY: number;
  maximumX: number;
  maximumY: number;
}

interface PanoramaManifestSeam {
  assetId: string;
  axis: string;
  sampleCount: number;
  overlap: PanoramaManifestOverlap;
  meanNormalizedEnergy: number;
}

interface PanoramaAlignmentManifest {
  kind: string;
  version: number;
  jobId: string;
  taskId: string;
  assetSetId: string;
  referenceAssetId: string;
  model: string;
  projection: string;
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

interface StarPoint {
  x: number;
  y: number;
  background: number;
  peak: number;
}

interface StarReductionBuffers {
  pixels: Uint8Array;
  mask: Uint8Array;
}

interface TimelapseFrameRecord {
  index: number;
  sourceIndex: number;
  assetId: string;
  sourceName: string;
  uri: string;
  sourceLuminance: number;
  correction: number;
  grade: TimelapseKeyframe;
}

interface TimelapseBrightnessManifestPoint extends TimelapseBrightnessTrendPoint {
  sourceIndex: number;
  assetId: string;
}

interface TimelapseBadFrameManifestRecord extends TimelapseBadFrameAnalysis {
  sourceIndex: number;
  assetId: string;
  sourceName: string;
}

interface TimelapseLuminanceRoiManifest {
  centerX: number;
  centerY: number;
  widthRatio: number;
  heightRatio: number;
  percent: number;
}

interface TimelapseManifest {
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

class WorkflowExecutionError extends Error {
  code: string;
  recoverable: boolean;

  constructor(code: string, message: string, recoverable: boolean = true) {
    super(message);
    this.name = 'WorkflowExecutionError';
    this.code = code;
    this.recoverable = recoverable;
  }
}

class WorkflowStopSignal extends Error {
  job: WorkflowJob;

  constructor(job: WorkflowJob) {
    super(job.status === 'paused' ? '任务已暂停' : '任务已取消');
    this.name = 'WorkflowStopSignal';
    this.job = job;
  }
}

/**
 * Pad 端本地 raster 工作流引擎。
 *
 * 所有入口都必须先通过 WorkflowJobService 领取 ready 作业。进度来自已完成的
 * 解码、像素计算和落盘工作；最终文件经 completeJob 再次 stat 后才会成功。
 * 本实现不把输入文件复制成输出，也不会在算法不可求解时伪造结果。
 */
export class WorkflowExecutionService {
  static async executeJob(context: common.Context, jobId: string): Promise<WorkflowJob> {
    const envelope = WorkflowJobService.claimJob(context, jobId);
    const state = WorkflowExecutionService.restoreOrCreateState(context, envelope);
    const continuousTask = await WorkflowContinuousTaskService.acquire(context);
    state.continuousBackgroundAvailable = continuousTask.active;
    try {
      let result: WorkflowExecutionResult;
      switch (envelope.task.workflowKind) {
        case 'stack':
          result = await WorkflowExecutionService.executeStack(context, envelope, state);
          break;
        case 'hdr':
          result = await WorkflowExecutionService.executeHdr(context, envelope, state);
          break;
        case 'focus-stack':
          result = await WorkflowExecutionService.executeFocusStack(context, envelope, state);
          break;
        case 'panorama':
          result = await WorkflowExecutionService.executePanorama(context, envelope, state);
          break;
        case 'milky-way-star-reduction':
          result = await WorkflowExecutionService.executeStarReduction(context, envelope, state);
          break;
        case 'timelapse':
          result = await WorkflowExecutionService.executeTimelapse(context, envelope, state);
          break;
        default:
          throw new WorkflowExecutionError('WORKFLOW_NOT_SUPPORTED', '当前工作流没有可执行的本地引擎', false);
      }
      return WorkflowJobService.completeJob(context, jobId, result.candidates);
    } catch (error) {
      const stopSignal = error as WorkflowStopSignal;
      if (stopSignal.name === 'WorkflowStopSignal') {
        return stopSignal.job;
      }
      const current = WorkflowJobService.loadJob(context, jobId);
      if (current === undefined) {
        throw new Error((error as Error).message);
      }
      if (current.status === 'cancel-requested') {
        WorkflowExecutionService.cleanupDirectory(state.outputDirectory);
        return WorkflowJobService.acknowledgeCancelled(context, jobId);
      }
      if (current.status === 'pause-requested') {
        return WorkflowJobService.acknowledgePaused(context, jobId);
      }
      if (current.status === 'running') {
        const executionError = error as WorkflowExecutionError;
        const code = executionError.code === undefined ? 'WORKFLOW_EXECUTION_FAILED' : executionError.code;
        const message = executionError.message === '' ? '本地处理失败，请检查素材和剩余空间' : executionError.message;
        const recoverable = executionError.recoverable === undefined ? true : executionError.recoverable;
        return WorkflowJobService.failJob(context, jobId, code, message, recoverable);
      }
      return current;
    } finally {
      await WorkflowContinuousTaskService.release(context, continuousTask);
    }
  }

  /** 兼容简写入口；页面层优先使用语义更明确的 executeJob。 */
  static async execute(context: common.Context, jobId: string): Promise<WorkflowJob> {
    return WorkflowExecutionService.executeJob(context, jobId);
  }

  static async executeNextReady(context: common.Context,
    workflowKind?: LandscapeWorkflowKind): Promise<WorkflowJob | undefined> {
    const envelope = WorkflowJobService.claimNextReadyJob(context, workflowKind);
    if (envelope === undefined) {
      return undefined;
    }
    // claimNextReadyJob 已完成领取，不能再调用 execute 二次领取，因此从信封直接执行。
    const state = WorkflowExecutionService.restoreOrCreateState(context, envelope);
    const continuousTask = await WorkflowContinuousTaskService.acquire(context);
    state.continuousBackgroundAvailable = continuousTask.active;
    try {
      let result: WorkflowExecutionResult;
      switch (envelope.task.workflowKind) {
        case 'stack':
          result = await WorkflowExecutionService.executeStack(context, envelope, state);
          break;
        case 'hdr':
          result = await WorkflowExecutionService.executeHdr(context, envelope, state);
          break;
        case 'focus-stack':
          result = await WorkflowExecutionService.executeFocusStack(context, envelope, state);
          break;
        case 'panorama':
          result = await WorkflowExecutionService.executePanorama(context, envelope, state);
          break;
        case 'milky-way-star-reduction':
          result = await WorkflowExecutionService.executeStarReduction(context, envelope, state);
          break;
        case 'timelapse':
          result = await WorkflowExecutionService.executeTimelapse(context, envelope, state);
          break;
        default:
          throw new WorkflowExecutionError('WORKFLOW_NOT_SUPPORTED', '当前工作流没有可执行的本地引擎', false);
      }
      return WorkflowJobService.completeJob(context, envelope.job.jobId, result.candidates);
    } catch (error) {
      const stopSignal = error as WorkflowStopSignal;
      if (stopSignal.name === 'WorkflowStopSignal') {
        return stopSignal.job;
      }
      const current = WorkflowJobService.loadJob(context, envelope.job.jobId);
      if (current === undefined) {
        throw new Error((error as Error).message);
      }
      if (current.status === 'cancel-requested') {
        WorkflowExecutionService.cleanupDirectory(state.outputDirectory);
        return WorkflowJobService.acknowledgeCancelled(context, current.jobId);
      }
      if (current.status === 'pause-requested') {
        return WorkflowJobService.acknowledgePaused(context, current.jobId);
      }
      if (current.status === 'running') {
        const executionError = error as WorkflowExecutionError;
        // 条带原始文件、辐照度缓存以及尚未登记成功的最终 PNG 都属于本次 attempt。
        // 失败时整目录清理；恢复会从持久化配方重新创建目录并重算，不复用半成品。
        WorkflowExecutionService.cleanupDirectory(state.outputDirectory);
        return WorkflowJobService.failJob(
          context,
          current.jobId,
          executionError.code === undefined ? 'WORKFLOW_EXECUTION_FAILED' : executionError.code,
          executionError.message === '' ? '本地处理失败，请检查素材和剩余空间' : executionError.message,
          executionError.recoverable === undefined ? true : executionError.recoverable
        );
      }
      return current;
    } finally {
      await WorkflowContinuousTaskService.release(context, continuousTask);
    }
  }

  private static async executeStack(context: common.Context, envelope: WorkflowExecutionEnvelope,
    state: EngineCheckpointState): Promise<WorkflowExecutionResult> {
    const prepared = await WorkflowExecutionService.prepareCommonRaster(context, envelope, state);
    const offsets = await WorkflowExecutionService.prepareTranslations(context, envelope, prepared, state, 'align');
    const crop = WorkflowExecutionService.commonCrop(prepared.descriptors, offsets);
    WorkflowExecutionService.assertPixelCount(crop.width, crop.height, MAX_SINGLE_IMAGE_PIXELS, '堆栈');
    state.width = crop.width;
    state.height = crop.height;
    const method = envelope.task.parameters.stackBlendMethod === undefined
      ? 'average' : envelope.task.parameters.stackBlendMethod;
    const persistedIntent = envelope.task.parameters.stackIntent;
    const intent: StackIntent = persistedIntent === undefined
      ? (method === 'median' ? 'remove-people' : (method === 'maximum' ? 'light-trails' : 'denoise'))
      : persistedIntent;
    const frameExposureSeconds = envelope.task.parameters.stackFrameExposureSeconds === undefined
      ? 1 : envelope.task.parameters.stackFrameExposureSeconds;
    const intentLabel = intent === 'long-exposure'
      ? `长曝光平滑（约等效 ${(frameExposureSeconds * prepared.descriptors.length).toFixed(1)} 秒）`
      : (intent === 'remove-people' ? '运动对象候选检测与背景重建' :
        (intent === 'light-trails' ? '星轨 / 光轨保留与断点修补' : '离群值抑制多帧降噪'));
    const effectiveMethod: StackBlendMethod = intent === 'remove-people' ? 'median' :
      (intent === 'light-trails' ? 'maximum' : 'average');
    const stackOptions: StackModeOptions = {
      outlierRejection: envelope.task.parameters.stackOutlierRejection === undefined
        ? 60 : envelope.task.parameters.stackOutlierRejection,
      motionSmoothing: envelope.task.parameters.stackMotionSmoothing === undefined
        ? 100 : envelope.task.parameters.stackMotionSmoothing,
      objectSensitivity: envelope.task.parameters.stackObjectSensitivity === undefined
        ? 70 : envelope.task.parameters.stackObjectSensitivity,
      trailGapRepairRadius: envelope.task.parameters.stackTrailGapRepairRadius === undefined
        ? 1 : envelope.task.parameters.stackTrailGapRepairRadius
    };
    const scratchPaths: string[] = [];
    try {
      const stores = await WorkflowExecutionService.spoolAlignedFrames(
        context, envelope, prepared, offsets, crop, state, 'stack', scratchPaths
      );
      let motionDetection: MotionObjectDetection | undefined = undefined;
      if (intent === 'remove-people') {
        const sourceAssetIds: string[] = [];
        for (let index = 0; index < prepared.descriptors.length; index += 1) {
          sourceAssetIds.push(prepared.descriptors[index].asset.assetId);
        }
        const proxy = await WorkflowExecutionService.createTemporalLumaProxy(
          context, envelope, stores, state, WorkflowExecutionService.temporalProxyLongEdge(stores.length, false)
        );
        motionDetection = detectMotionObjectCandidates(
          proxy.frames, proxy.width, proxy.height, sourceAssetIds, stackOptions.objectSensitivity
        );
        await WorkflowExecutionService.report(
          context, envelope, 'accumulate', 1, 1,
          motionDetection.candidates.length === 0
            ? '未发现达到阈值且可逐项确认的运动区域候选'
            : `检测到 ${motionDetection.candidates.length} 个运动区域候选，已应用逐项保留/删除决定`,
          WorkflowExecutionService.assetIds(envelope), [], state
        );
      }
      const rawOutput = WorkflowExecutionService.scratchPath(state, 'stack-result', 'rgba');
      scratchPaths.push(rawOutput);
      await WorkflowExecutionService.stackStriped(
        context, envelope, stores, rawOutput, effectiveMethod, state, intent,
        WorkflowExecutionService.referenceIndex(envelope, prepared), stackOptions, motionDetection
      );
      await WorkflowExecutionService.report(
        context, envelope, 'normalize', 1, 1, `${intentLabel}像素已规范为非预乘 RGBA 输出`,
        WorkflowExecutionService.assetIds(envelope), [], state
      );
      const outputPath = `${state.outputDirectory}/stack-${envelope.job.jobId}.png`;
      await WorkflowExecutionService.writeStripedPng(
        context, envelope, rawOutput, outputPath, crop.width, crop.height, state
      );
      const outputCandidates: WorkflowOutputCandidate[] = [
        { role: 'stack-result', uri: outputPath, mimeType: 'image/png' }
      ];
      const writtenPaths: string[] = [outputPath];
      if (motionDetection !== undefined) {
        const manifestPath = WorkflowExecutionService.writeMotionCandidateManifest(
          envelope, state, motionDetection, crop.width, crop.height
        );
        const overlayRaw = WorkflowExecutionService.scratchPath(state, 'stack-motion-candidates', 'rgba');
        scratchPaths.push(overlayRaw);
        const overlayPath = `${state.outputDirectory}/stack-motion-candidates-${envelope.job.jobId}.png`;
        await WorkflowExecutionService.writeMotionCandidateOverlayRaw(
          context, envelope, motionDetection, overlayRaw, crop.width, crop.height, state
        );
        await WorkflowExecutionService.writeStripedPng(
          context, envelope, overlayRaw, overlayPath, crop.width, crop.height, state
        );
        outputCandidates.push(
          { role: 'stack-motion-candidate-manifest', uri: manifestPath, mimeType: 'application/json' },
          { role: 'stack-motion-candidate-overlay', uri: overlayPath, mimeType: 'image/png' }
        );
        writtenPaths.push(manifestPath, overlayPath);
      }
      await WorkflowExecutionService.report(
        context, envelope, 'write', 1, 1, `${intentLabel}结果已按条带写入本地文件`,
        WorkflowExecutionService.assetIds(envelope), writtenPaths, state
      );
      return { candidates: outputCandidates };
    } finally {
      WorkflowExecutionService.removeScratchFiles(scratchPaths);
    }
  }

  private static async executeHdr(context: common.Context, envelope: WorkflowExecutionEnvelope,
    state: EngineCheckpointState): Promise<WorkflowExecutionResult> {
    const prepared = await WorkflowExecutionService.prepareCommonRaster(context, envelope, state);
    const offsets = await WorkflowExecutionService.prepareTranslations(context, envelope, prepared, state, 'align');
    const crop = WorkflowExecutionService.commonCrop(prepared.descriptors, offsets);
    WorkflowExecutionService.assertPixelCount(crop.width, crop.height, MAX_SINGLE_IMAGE_PIXELS, 'HDR');
    WorkflowExecutionService.assertStripedDecodeBudget(crop.width, crop.height, 'HDR');
    state.width = crop.width;
    state.height = crop.height;
    const referenceIndex = WorkflowExecutionService.referenceIndex(envelope, prepared);
    const referenceMean = Math.max(0.01, prepared.thumbnails[referenceIndex].mean);
    const deghost = (envelope.task.parameters.hdrDeghostStrength === undefined
      ? 50 : envelope.task.parameters.hdrDeghostStrength) / 100;
    const compression = (envelope.task.parameters.hdrToneCompression === undefined
      ? 50 : envelope.task.parameters.hdrToneCompression) / 100;
    // 旧任务没有该字段时保持原有辐照度合成行为；新任务由 Catalog 默认选择自然曝光融合。
    const mergeMode = envelope.task.parameters.hdrMergeMode === 'natural-fusion'
      ? 'natural-fusion' : 'radiance-32f';
    const scratchPaths: string[] = [];
    try {
      const stores = await WorkflowExecutionService.spoolAlignedFrames(
        context, envelope, prepared, offsets, crop, state, 'hdr', scratchPaths
      );
      const rawOutput = WorkflowExecutionService.scratchPath(state, 'hdr-result', 'rgba');
      scratchPaths.push(rawOutput);
      const deghostMapRaw = WorkflowExecutionService.scratchPath(state, 'hdr-deghost-map', 'rgba');
      scratchPaths.push(deghostMapRaw);
      let radianceOutputPath = '';
      if (mergeMode === 'natural-fusion') {
        await WorkflowExecutionService.mergeNaturalExposureFusionStriped(
          context, envelope, stores, referenceIndex, deghost, compression, rawOutput, deghostMapRaw, state
        );
      } else {
        const radiancePath = WorkflowExecutionService.scratchPath(state, 'hdr-radiance', 'f32');
        scratchPaths.push(radiancePath);
        const logAverage = await WorkflowExecutionService.mergeHdrStriped(
          context, envelope, stores, referenceIndex, prepared, referenceMean,
          deghost, radiancePath, deghostMapRaw, state
        );
        await WorkflowExecutionService.toneMapHdrStriped(
          context, envelope, radiancePath, rawOutput, crop.width, crop.height,
          logAverage, compression, state
        );
        radianceOutputPath = `${state.outputDirectory}/hdr-radiance-${envelope.job.jobId}.pfm`;
        WorkflowExecutionService.writePfm32FromRaw(
          radiancePath, radianceOutputPath, crop.width, crop.height
        );
      }
      await WorkflowExecutionService.report(
        context, envelope, 'tone-map', 1, 1, mergeMode === 'natural-fusion'
          ? '自然曝光融合已完成亮度、饱和度与运动区域权重合成'
          : '32F 浮点合成缓存已生成，并完成显示预览色调压缩',
        WorkflowExecutionService.assetIds(envelope), [], state
      );
      const outputPath = `${state.outputDirectory}/hdr-${envelope.job.jobId}.png`;
      await WorkflowExecutionService.writeStripedPng(
        context, envelope, rawOutput, outputPath, crop.width, crop.height, state
      );
      const deghostMapPath = `${state.outputDirectory}/hdr-deghost-map-${envelope.job.jobId}.png`;
      await WorkflowExecutionService.writeStripedPng(
        context, envelope, deghostMapRaw, deghostMapPath, crop.width, crop.height, state
      );
      const alignmentManifestPath = WorkflowExecutionService.writeSourceFrameAlignmentManifest(
        envelope, prepared, offsets, crop, state, 'hdr'
      );
      await WorkflowExecutionService.report(
        context, envelope, 'write', 1, 1, mergeMode === 'natural-fusion'
          ? '自然曝光融合结果已按条带写入本地文件'
          : 'HDR 显示预览与 32F PFM 合成缓存已写入本地',
        WorkflowExecutionService.assetIds(envelope), radianceOutputPath === ''
          ? [outputPath, deghostMapPath, alignmentManifestPath]
          : [outputPath, radianceOutputPath, deghostMapPath, alignmentManifestPath], state
      );
      const candidates: WorkflowOutputCandidate[] = [
        { role: 'hdr-result', uri: outputPath, mimeType: 'image/png' },
        { role: 'hdr-deghost-map', uri: deghostMapPath, mimeType: 'image/png' },
        {
          role: 'source-frame-alignment-manifest',
          uri: alignmentManifestPath,
          mimeType: 'application/json'
        }
      ];
      if (radianceOutputPath !== '') {
        candidates.push({
          role: 'hdr-radiance-32f',
          uri: radianceOutputPath,
          mimeType: 'image/x-portable-floatmap'
        });
      }
      return { candidates };
    } finally {
      WorkflowExecutionService.removeScratchFiles(scratchPaths);
    }
  }

  private static async executeFocusStack(context: common.Context, envelope: WorkflowExecutionEnvelope,
    state: EngineCheckpointState): Promise<WorkflowExecutionResult> {
    const prepared = await WorkflowExecutionService.prepareCommonRaster(context, envelope, state);
    const offsets = await WorkflowExecutionService.prepareTranslations(context, envelope, prepared, state, 'align');
    const crop = WorkflowExecutionService.commonCrop(prepared.descriptors, offsets);
    WorkflowExecutionService.assertPixelCount(crop.width, crop.height, MAX_SINGLE_IMAGE_PIXELS, '景深合成');
    WorkflowExecutionService.assertStripedDecodeBudget(crop.width, crop.height, '景深合成');
    state.width = crop.width;
    state.height = crop.height;
    const smoothing = (envelope.task.parameters.focusDepthSmoothing === undefined
      ? 35 : envelope.task.parameters.focusDepthSmoothing) / 100;
    const scratchPaths: string[] = [];
    try {
      const stores = await WorkflowExecutionService.spoolAlignedFrames(
        context, envelope, prepared, offsets, crop, state, 'focus', scratchPaths
      );
      const rawOutput = WorkflowExecutionService.scratchPath(state, 'focus-result', 'rgba');
      scratchPaths.push(rawOutput);
      const focusMapRaw = WorkflowExecutionService.scratchPath(state, 'focus-source-map', 'rgba');
      scratchPaths.push(focusMapRaw);
      await WorkflowExecutionService.focusStackStriped(
        context, envelope, stores, rawOutput, focusMapRaw, smoothing, state
      );
      await WorkflowExecutionService.report(
        context, envelope, 'blend', 1, 1, '清晰区域已按条带完成边缘平滑融合',
        WorkflowExecutionService.assetIds(envelope), [], state
      );
      const outputPath = `${state.outputDirectory}/focus-stack-${envelope.job.jobId}.png`;
      await WorkflowExecutionService.writeStripedPng(
        context, envelope, rawOutput, outputPath, crop.width, crop.height, state
      );
      const focusMapPath = `${state.outputDirectory}/focus-source-map-${envelope.job.jobId}.png`;
      await WorkflowExecutionService.writeStripedPng(
        context, envelope, focusMapRaw, focusMapPath, crop.width, crop.height, state
      );
      const alignmentManifestPath = WorkflowExecutionService.writeSourceFrameAlignmentManifest(
        envelope, prepared, offsets, crop, state, 'focus-stack'
      );
      await WorkflowExecutionService.report(
        context, envelope, 'write', 1, 1, '景深合成结果已按条带写入本地文件',
        WorkflowExecutionService.assetIds(envelope), [outputPath, focusMapPath, alignmentManifestPath], state
      );
      return { candidates: [
        { role: 'focus-stack-result', uri: outputPath, mimeType: 'image/png' },
        { role: 'focus-source-map', uri: focusMapPath, mimeType: 'image/png' },
        {
          role: 'source-frame-alignment-manifest',
          uri: alignmentManifestPath,
          mimeType: 'application/json'
        }
      ] };
    } finally {
      WorkflowExecutionService.removeScratchFiles(scratchPaths);
    }
  }

  private static async executePanorama(context: common.Context, envelope: WorkflowExecutionEnvelope,
    state: EngineCheckpointState): Promise<WorkflowExecutionResult> {
    return WorkflowExecutionService.executePanoramaGraphStriped(context, envelope, state);
  }

  /**
   * 新全景执行路径：特征/RANSAC 只在有界缩略图上建图，所有原图先独立落 scratch，随后
   * 在全局相似姿态中逐条带逆向采样。输出尺寸可以超过内存上限，但任一时刻不常驻整张全景。
   */
  private static async executePanoramaGraphStriped(
    context: common.Context,
    envelope: WorkflowExecutionEnvelope,
    state: EngineCheckpointState
  ): Promise<WorkflowExecutionResult> {
    const prepared = await WorkflowExecutionService.preparePanoramaRaster(context, envelope, state);
    const referenceIndex = WorkflowExecutionService.referenceIndex(envelope, prepared);
    const attempts: PanoramaGraphAttempt[] = [];
    const edges: PanoramaGraphEdge[] = [];
    const featureSets: PanoramaPreparedFeatures[] = [];
    for (let featureIndex = 0; featureIndex < prepared.thumbnails.length; featureIndex += 1) {
      featureSets.push(preparePanoramaFeatures(prepared.thumbnails[featureIndex]));
      await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
    }
    const pairIndices = WorkflowExecutionService.panoramaCandidatePairs(prepared, envelope.task.parameters.panoramaControlPoints);
    for (let pairIndex = 0; pairIndex < pairIndices.length; pairIndex += 1) {
      await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
      const referenceFrameIndex = pairIndices[pairIndex][0];
      const currentFrameIndex = pairIndices[pairIndex][1];
      const manualMatches = WorkflowExecutionService.panoramaManualMatches(
        prepared, envelope.task.parameters.panoramaControlPoints,
        referenceFrameIndex, currentFrameIndex
      );
      const estimate = estimatePanoramaPreparedPair(
        featureSets[referenceFrameIndex], featureSets[currentFrameIndex], manualMatches
      );
      attempts.push({ referenceIndex: referenceFrameIndex, currentIndex: currentFrameIndex, estimate });
      if (estimate.rejectedReason === '') {
        edges.push({
          referenceIndex: referenceFrameIndex,
          currentIndex: currentFrameIndex,
          transform: estimate.transform,
          score: estimate.score,
          confidence: estimate.confidence,
          overlapRatio: estimate.overlapRatio,
          matchCount: estimate.matchCount,
          inlierCount: estimate.inlierCount,
          medianResidual: estimate.medianResidual,
          p95Residual: estimate.p95Residual,
          textureScore: estimate.textureScore,
          rejectedReason: estimate.rejectedReason,
          inliers: estimate.inliers
        });
      }
      await WorkflowExecutionService.report(
        context, envelope, 'features', pairIndex + 1, pairIndices.length,
        `已检查 ${pairIndex + 1} / ${pairIndices.length} 组候选重叠`,
        WorkflowExecutionService.assetIds(envelope), [], state
      );
    }
    if (edges.length < prepared.descriptors.length - 1) {
      throw new WorkflowExecutionError(
        'PANORAMA_OVERLAP_GRAPH_DISCONNECTED',
        `只找到 ${edges.length} 组可靠重叠，${prepared.descriptors.length} 张素材无法连成完整全景；` +
        '请移除低纹理/重复纹理画面，或在配方中添加至少两对有效控制点',
        true
      );
    }
    let solution: PanoramaGraphSolution;
    try {
      solution = solvePanoramaGraph(
        prepared.descriptors.length, edges, referenceIndex,
        prepared.thumbnails.map((item: LumaThumbnail): number => item.width),
        prepared.thumbnails.map((item: LumaThumbnail): number => item.height)
      );
    } catch (error) {
      throw new WorkflowExecutionError(
        'PANORAMA_GLOBAL_SOLVE_FAILED',
        `全景重叠图无法完成全局求解：${(error as Error).message}。` +
        '请检查素材顺序、近景视差和重复纹理，必要时添加控制点',
        true
      );
    }
    const horizonDegrees = envelope.task.parameters.panoramaHorizonDegrees ?? 0;
    const thumbnailPoses = rotatePanoramaPoses(solution.poses, horizonDegrees * Math.PI / 180);
    const targetHeight = prepared.descriptors[referenceIndex].height;
    const coordinateScale = targetHeight / prepared.thumbnails[referenceIndex].height;
    const fullPoses = thumbnailPoses.map((pose: PanoramaSimilarityTransform): PanoramaSimilarityTransform =>
      scalePanoramaPose(pose, coordinateScale));
    const fullWidths = prepared.descriptors.map((descriptor: RasterDescriptor): number =>
      Math.max(1, Math.round(descriptor.width * targetHeight / descriptor.height)));
    const fullHeights = prepared.descriptors.map((_descriptor: RasterDescriptor): number => targetHeight);
    const bounds = calculatePanoramaTransformBounds(fullPoses, fullWidths, fullHeights);
    WorkflowExecutionService.assertPixelCount(bounds.width, bounds.height, MAX_PANORAMA_PIXELS, '全景输出');
    await WorkflowExecutionService.report(
      context, envelope, 'solve', 1, 1,
      `全局求解完成：${edges.length} 条约束，剔除 ${solution.excludedEdgeCount} 条异常边，` +
      `缩略图中位残差 ${WorkflowExecutionService.finiteFixed(solution.medianResidual, 2)} px`,
      WorkflowExecutionService.assetIds(envelope), [], state
    );

    const scratchPaths: string[] = [];
    const storesByFrame: (RawRasterStore | undefined)[] = new Array(prepared.descriptors.length);
    const statisticsByFrame: (PanoramaChannelStatistics | undefined)[] = new Array(prepared.descriptors.length);
    try {
      for (let orderIndex = 0; orderIndex < solution.renderOrder.length; orderIndex += 1) {
        const frameIndex = solution.renderOrder[orderIndex];
        await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
        const frame = await WorkflowExecutionService.decodePanoramaFrame(prepared.descriptors[frameIndex], targetHeight);
        WorkflowExecutionService.assertStripedDecodeBudget(frame.width, frame.height, '全景单帧');
        const path = WorkflowExecutionService.scratchPath(state, `panorama-warp-source-${frameIndex}`, 'rgba');
        scratchPaths.push(path);
        WorkflowExecutionService.writeRasterFrame(path, frame);
        storesByFrame[frameIndex] = { path, width: frame.width, height: frame.height };
        statisticsByFrame[frameIndex] = WorkflowExecutionService.panoramaFrameStatistics(frame);
        await WorkflowExecutionService.report(
          context, envelope, 'warp', orderIndex + 1, solution.renderOrder.length,
          `已准备 ${orderIndex + 1} / ${solution.renderOrder.length} 张全分辨率 warp 来源`,
          WorkflowExecutionService.firstAssetIds(envelope, orderIndex + 1), [], state
        );
      }
      const referenceStatistics = statisticsByFrame[referenceIndex] as PanoramaChannelStatistics;
      const warpStores: PanoramaWarpStore[] = [];
      for (let orderIndex = 0; orderIndex < solution.renderOrder.length; orderIndex += 1) {
        const frameIndex = solution.renderOrder[orderIndex];
        const parentIndex = solution.parentIndices[frameIndex];
        const seam = parentIndex < 0 ? undefined : buildPanoramaSeamPath(
          prepared.thumbnails[parentIndex], prepared.thumbnails[frameIndex],
          thumbnailPoses[parentIndex], thumbnailPoses[frameIndex]
        );
        const pose = fullPoses[frameIndex];
        warpStores.push({
          frameIndex,
          store: storesByFrame[frameIndex] as RawRasterStore,
          pose,
          inversePose: invertPanoramaTransform(pose),
          bounds: calculatePanoramaTransformBounds([pose], [fullWidths[frameIndex]], [fullHeights[frameIndex]]),
          gains: panoramaPhotometricGains(
            referenceStatistics, statisticsByFrame[frameIndex] as PanoramaChannelStatistics
          ),
          seam: seam === undefined ? undefined : WorkflowExecutionService.scalePanoramaSeam(seam, coordinateScale)
        });
      }
      const rawOutput = WorkflowExecutionService.scratchPath(state, 'panorama-graph-result', 'rgba');
      const seamRawOutput = WorkflowExecutionService.scratchPath(state, 'panorama-graph-seams', 'rgba');
      scratchPaths.push(rawOutput, seamRawOutput);
      const requestedProjection = envelope.task.parameters.panoramaProjection ?? 'auto';
      const effectiveProjection = requestedProjection === 'auto'
        ? (prepared.descriptors.length > 2 ? 'cylindrical' : 'perspective') : requestedProjection;
      await WorkflowExecutionService.composePanoramaGraphStriped(
        context, envelope, warpStores, rawOutput, seamRawOutput, bounds,
        effectiveProjection, state
      );
      let deliveredRaw = rawOutput;
      let deliveredSeamRaw = seamRawOutput;
      let crop: PanoramaRawCrop = { x: 0, y: 0, width: bounds.width, height: bounds.height };
      if (envelope.task.parameters.panoramaCropToContent !== false) {
        crop = await WorkflowExecutionService.findPanoramaRawContent(
          context, envelope, rawOutput, bounds.width, bounds.height, state
        );
        if (crop.x !== 0 || crop.y !== 0 || crop.width !== bounds.width || crop.height !== bounds.height) {
          deliveredRaw = WorkflowExecutionService.scratchPath(state, 'panorama-cropped-result', 'rgba');
          deliveredSeamRaw = WorkflowExecutionService.scratchPath(state, 'panorama-cropped-seams', 'rgba');
          scratchPaths.push(deliveredRaw, deliveredSeamRaw);
          await WorkflowExecutionService.copyPanoramaRawCrop(
            context, envelope, rawOutput, deliveredRaw, bounds.width, bounds.height, crop, state
          );
          await WorkflowExecutionService.copyPanoramaRawCrop(
            context, envelope, seamRawOutput, deliveredSeamRaw, bounds.width, bounds.height, crop, state
          );
        }
      }
      state.width = crop.width;
      state.height = crop.height;
      const outputPath = `${state.outputDirectory}/panorama-${envelope.job.jobId}.png`;
      const seamOutputPath = `${state.outputDirectory}/panorama-seam-map-${envelope.job.jobId}.png`;
      await WorkflowExecutionService.writeStripedPng(
        context, envelope, deliveredRaw, outputPath, crop.width, crop.height, state
      );
      await WorkflowExecutionService.writeStripedPng(
        context, envelope, deliveredSeamRaw, seamOutputPath, crop.width, crop.height, state
      );
      const manifestPath = WorkflowExecutionService.writePanoramaAlignmentManifest(
        envelope, prepared, attempts, solution, fullPoses, warpStores, bounds, crop,
        effectiveProjection, coordinateScale, state
      );
      await WorkflowExecutionService.report(
        context, envelope, 'seam', 1, 1,
        '已完成内容差异驱动接缝、宽低频羽化与曝光/白平衡补偿',
        WorkflowExecutionService.assetIds(envelope), [outputPath, seamOutputPath, manifestPath], state
      );
      await WorkflowExecutionService.report(
        context, envelope, 'write', 1, 1,
        `${crop.width} × ${crop.height} 全景已按磁盘条带写入`,
        WorkflowExecutionService.assetIds(envelope), [outputPath, seamOutputPath, manifestPath], state
      );
      return { candidates: [
        { role: 'panorama-result', uri: outputPath, mimeType: 'image/png' },
        { role: 'panorama-seam-map', uri: seamOutputPath, mimeType: 'image/png' },
        { role: 'panorama-alignment-manifest', uri: manifestPath, mimeType: 'application/json' }
      ] };
    } finally {
      WorkflowExecutionService.removeScratchFiles(scratchPaths);
    }
  }

  private static panoramaCandidatePairs(prepared: PreparedRaster,
    controls?: PanoramaControlPoint[]): number[][] {
    const pairs: number[][] = [];
    const count = prepared.descriptors.length;
    for (let referenceIndex = 0; referenceIndex < count - 1; referenceIndex += 1) {
      for (let currentIndex = referenceIndex + 1; currentIndex < count; currentIndex += 1) {
        let hasManual = false;
        if (controls !== undefined) {
          const referenceId = prepared.descriptors[referenceIndex].asset.assetId;
          const currentId = prepared.descriptors[currentIndex].asset.assetId;
          for (let controlIndex = 0; controlIndex < controls.length; controlIndex += 1) {
            const control = controls[controlIndex];
            if ((control.referenceAssetId === referenceId && control.currentAssetId === currentId) ||
              (control.referenceAssetId === currentId && control.currentAssetId === referenceId)) {
              hasManual = true;
              break;
            }
          }
        }
        const distance = currentIndex - referenceIndex;
        const longLoopCandidate = referenceIndex % 2 === 0 &&
          (distance === 8 || distance === 12 || distance === 16 || distance === 20 ||
            distance === 24 || distance === 32);
        // 小组全连接；大组保留局部边及跨排闭环候选，避免 100 张素材退化为 O(n²)。
        if (count <= 24 || distance <= 4 || longLoopCandidate || hasManual) {
          pairs.push([referenceIndex, currentIndex]);
        }
      }
    }
    return pairs;
  }

  private static panoramaManualMatches(prepared: PreparedRaster, controls: PanoramaControlPoint[] | undefined,
    referenceIndex: number, currentIndex: number): PanoramaPointMatch[] {
    const result: PanoramaPointMatch[] = [];
    if (controls === undefined) {
      return result;
    }
    const referenceAssetId = prepared.descriptors[referenceIndex].asset.assetId;
    const currentAssetId = prepared.descriptors[currentIndex].asset.assetId;
    const reference = prepared.thumbnails[referenceIndex];
    const current = prepared.thumbnails[currentIndex];
    for (let index = 0; index < controls.length; index += 1) {
      const control = controls[index];
      if (control.referenceAssetId === referenceAssetId && control.currentAssetId === currentAssetId) {
        result.push({
          source: { x: control.currentX * (current.width - 1), y: control.currentY * (current.height - 1) },
          target: {
            x: control.referenceX * (reference.width - 1),
            y: control.referenceY * (reference.height - 1)
          },
          descriptorDistance: 0,
          manual: true
        });
      } else if (control.referenceAssetId === currentAssetId && control.currentAssetId === referenceAssetId) {
        result.push({
          source: {
            x: control.referenceX * (current.width - 1),
            y: control.referenceY * (current.height - 1)
          },
          target: {
            x: control.currentX * (reference.width - 1),
            y: control.currentY * (reference.height - 1)
          },
          descriptorDistance: 0,
          manual: true
        });
      }
    }
    return result;
  }

  private static panoramaFrameStatistics(frame: RasterFrame): PanoramaChannelStatistics {
    const step = Math.max(1, Math.ceil(Math.sqrt(frame.width * frame.height / 120_000)));
    let red = 0;
    let green = 0;
    let blue = 0;
    let count = 0;
    for (let y = 0; y < frame.height; y += step) {
      for (let x = 0; x < frame.width; x += step) {
        const offset = (y * frame.width + x) * 4;
        if (frame.pixels[offset + 3] < 220) {
          continue;
        }
        const luma = WorkflowExecutionService.luma(
          frame.pixels[offset], frame.pixels[offset + 1], frame.pixels[offset + 2]
        );
        if (luma < 16 || luma > 242) {
          continue;
        }
        red += frame.pixels[offset];
        green += frame.pixels[offset + 1];
        blue += frame.pixels[offset + 2];
        count += 1;
      }
    }
    if (count === 0) {
      return { red: 128, green: 128, blue: 128 };
    }
    return { red: red / count, green: green / count, blue: blue / count };
  }

  private static scalePanoramaSeam(seam: PanoramaSeamPath, scale: number): PanoramaSeamPath {
    return {
      axis: seam.axis,
      start: seam.start * scale,
      values: seam.values.map((value: number): number => value * scale),
      overlapMinimumX: seam.overlapMinimumX * scale,
      overlapMinimumY: seam.overlapMinimumY * scale,
      overlapMaximumX: seam.overlapMaximumX * scale,
      overlapMaximumY: seam.overlapMaximumY * scale,
      currentOnPositiveSide: seam.currentOnPositiveSide,
      meanEnergy: seam.meanEnergy
    };
  }

  private static finiteFixed(value: number, fractionDigits: number): string {
    return Number.isFinite(value) ? value.toFixed(fractionDigits) : '不可用';
  }

  private static panoramaProjectionPoint(x: number, y: number, width: number, height: number,
    bounds: PanoramaTransformBounds, projection: string, frameCount: number): PanoramaPoint {
    if (projection === 'perspective') {
      return { x: bounds.minimumX + x, y: bounds.minimumY + y };
    }
    const centerX = (width - 1) * 0.5;
    const centerY = (height - 1) * 0.5;
    const focal = Math.max(height * 0.75, width / Math.max(2.5, frameCount));
    const maximumAngle = Math.atan(centerX / focal);
    const angle = ((x - centerX) / Math.max(1, centerX)) * maximumAngle;
    const sourceX = centerX + Math.tan(angle) * focal;
    const verticalScale = projection === 'spherical'
      ? Math.cos(angle) * Math.cos(((y - centerY) / Math.max(1, centerY)) * 0.35)
      : Math.cos(angle);
    const sourceY = centerY + (y - centerY) / Math.max(0.35, verticalScale);
    return { x: bounds.minimumX + sourceX, y: bounds.minimumY + sourceY };
  }

  private static panoramaProjectedOutputX(globalX: number, width: number, height: number,
    bounds: PanoramaTransformBounds, projection: string, frameCount: number): number {
    const perspectiveX = globalX - bounds.minimumX;
    if (projection === 'perspective') {
      return perspectiveX;
    }
    const centerX = (width - 1) * 0.5;
    const focal = Math.max(height * 0.75, width / Math.max(2.5, frameCount));
    const maximumAngle = Math.atan(centerX / focal);
    const angle = Math.atan((perspectiveX - centerX) / focal);
    return centerX + angle / Math.max(0.000001, maximumAngle) * centerX;
  }

  private static panoramaSourceRowRange(store: PanoramaWarpStore, startRow: number, rowCount: number,
    outputStartX: number, outputEndX: number, outputWidth: number, outputHeight: number,
    bounds: PanoramaTransformBounds, projection: string, frameCount: number): number[] {
    let minimumY = Number.POSITIVE_INFINITY;
    let maximumY = Number.NEGATIVE_INFINITY;
    const endRow = Math.min(outputHeight - 1, startRow + rowCount - 1);
    const sampleXs = [
      outputStartX,
      outputStartX + (outputEndX - outputStartX) * 0.25,
      outputStartX + (outputEndX - outputStartX) * 0.5,
      outputStartX + (outputEndX - outputStartX) * 0.75,
      outputEndX
    ];
    for (let rowIndex = 0; rowIndex < 2; rowIndex += 1) {
      const y = rowIndex === 0 ? startRow : endRow;
      for (let xIndex = 0; xIndex < sampleXs.length; xIndex += 1) {
        const global = WorkflowExecutionService.panoramaProjectionPoint(
          sampleXs[xIndex], y, outputWidth, outputHeight, bounds, projection, frameCount
        );
        const source = panoramaTransformPoint(store.inversePose, global);
        minimumY = Math.min(minimumY, source.y);
        maximumY = Math.max(maximumY, source.y);
      }
    }
    const start = Math.max(0, Math.floor(minimumY) - 2);
    const end = Math.min(store.store.height, Math.ceil(maximumY) + 3);
    return [start, end];
  }

  private static samplePanoramaRawRows(source: Uint8Array, width: number, startRow: number,
    rowCount: number, x: number, y: number, target: Float32Array): boolean {
    if (x < 0 || y < startRow || x > width - 1 || y > startRow + rowCount - 1) {
      return false;
    }
    const localY = y - startRow;
    const x0 = Math.floor(x);
    const y0 = Math.floor(localY);
    const x1 = Math.min(width - 1, x0 + 1);
    const y1 = Math.min(rowCount - 1, y0 + 1);
    const fx = x - x0;
    const fy = localY - y0;
    const topLeft = (y0 * width + x0) * 4;
    const topRight = (y0 * width + x1) * 4;
    const bottomLeft = (y1 * width + x0) * 4;
    const bottomRight = (y1 * width + x1) * 4;
    for (let channel = 0; channel < 4; channel += 1) {
      const top = source[topLeft + channel] * (1 - fx) + source[topRight + channel] * fx;
      const bottom = source[bottomLeft + channel] * (1 - fx) + source[bottomRight + channel] * fx;
      target[channel] = top * (1 - fy) + bottom * fy;
    }
    return target[3] > 0.5;
  }

  private static panoramaEdgeWeight(x: number, y: number, width: number, height: number): number {
    const distance = Math.min(x, y, width - 1 - x, height - 1 - y);
    return Math.max(0.03, Math.min(1, distance / Math.max(12, Math.min(72, Math.min(width, height) * 0.04))));
  }

  /**
   * 高频差异决定接缝归属，宽羽化承载低频亮度过渡；它是有界内存的两尺度近似，
   * 不宣称完整拉普拉斯金字塔。每帧均通过逆相似变换双线性 warp 后才进入融合。
   */
  private static async composePanoramaGraphStriped(
    context: common.Context,
    envelope: WorkflowExecutionEnvelope,
    stores: PanoramaWarpStore[],
    rawOutput: string,
    seamRawOutput: string,
    bounds: PanoramaTransformBounds,
    projection: string,
    state: EngineCheckpointState
  ): Promise<void> {
    const plan = planWorkflowStripe(bounds.width, bounds.height, 24);
    const stripeCount = Math.ceil(bounds.height / plan.rows);
    let target: fileIo.File | undefined = undefined;
    let seamTarget: fileIo.File | undefined = undefined;
    try {
      target = fileIo.openSync(
        rawOutput, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      seamTarget = fileIo.openSync(
        seamRawOutput, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      let completedStripes = 0;
      for (let startRow = 0; startRow < bounds.height; startRow += plan.rows) {
        const rowCount = Math.min(plan.rows, bounds.height - startRow);
        const pixelCount = bounds.width * rowCount;
        const accumR = new Float32Array(pixelCount);
        const accumG = new Float32Array(pixelCount);
        const accumB = new Float32Array(pixelCount);
        const accumWeight = new Float32Array(pixelCount);
        const seamEvidence = new Float32Array(pixelCount);
        for (let storeIndex = 0; storeIndex < stores.length; storeIndex += 1) {
          const store = stores[storeIndex];
          let startX = Math.floor(WorkflowExecutionService.panoramaProjectedOutputX(
            store.bounds.minimumX, bounds.width, bounds.height, bounds, projection, stores.length
          )) - 3;
          let endX = Math.ceil(WorkflowExecutionService.panoramaProjectedOutputX(
            store.bounds.maximumX, bounds.width, bounds.height, bounds, projection, stores.length
          )) + 3;
          if (startX > endX) {
            const swap = startX;
            startX = endX;
            endX = swap;
          }
          startX = Math.max(0, startX);
          endX = Math.min(bounds.width - 1, endX);
          if (endX < startX) {
            continue;
          }
          const sourceRows = WorkflowExecutionService.panoramaSourceRowRange(
            store, startRow, rowCount, startX, endX, bounds.width, bounds.height,
            bounds, projection, stores.length
          );
          if (sourceRows[1] <= sourceRows[0]) {
            continue;
          }
          const source = WorkflowExecutionService.readRawRows(
            store.store, sourceRows[0], sourceRows[1] - sourceRows[0]
          );
          WorkflowExecutionService.assertWorkingBytes(
            source.byteLength + pixelCount * 24, '全景 warp 条带'
          );
          const sample = new Float32Array(4);
          for (let localY = 0; localY < rowCount; localY += 1) {
            const outputY = startRow + localY;
            for (let outputX = startX; outputX <= endX; outputX += 1) {
              const global = WorkflowExecutionService.panoramaProjectionPoint(
                outputX, outputY, bounds.width, bounds.height, bounds, projection, stores.length
              );
              if (global.x < store.bounds.minimumX - 1 || global.x > store.bounds.maximumX + 1 ||
                global.y < store.bounds.minimumY - 1 || global.y > store.bounds.maximumY + 1) {
                continue;
              }
              const sourcePoint = panoramaTransformPoint(store.inversePose, global);
              if (!WorkflowExecutionService.samplePanoramaRawRows(
                source, store.store.width, sourceRows[0], sourceRows[1] - sourceRows[0],
                sourcePoint.x, sourcePoint.y, sample
              )) {
                continue;
              }
              const pixel = localY * bounds.width + outputX;
              const red = Math.max(0, Math.min(255, sample[0] * store.gains.red));
              const green = Math.max(0, Math.min(255, sample[1] * store.gains.green));
              const blue = Math.max(0, Math.min(255, sample[2] * store.gains.blue));
              let weight = WorkflowExecutionService.panoramaEdgeWeight(
                sourcePoint.x, sourcePoint.y, store.store.width, store.store.height
              );
              const seamWeight = panoramaSeamCurrentWeight(store.seam, global.x, global.y, 42);
              weight *= 0.04 + seamWeight * 0.96;
              const existingWeight = accumWeight[pixel];
              if (existingWeight > 0.0001) {
                const existingRed = WorkflowExecutionService.linearToSrgb(accumR[pixel] / existingWeight) * 255;
                const existingGreen = WorkflowExecutionService.linearToSrgb(accumG[pixel] / existingWeight) * 255;
                const existingBlue = WorkflowExecutionService.linearToSrgb(accumB[pixel] / existingWeight) * 255;
                const difference = (Math.abs(existingRed - red) + Math.abs(existingGreen - green) +
                  Math.abs(existingBlue - blue)) / 3;
                // 动态物体/近景视差处优先沿最小能量接缝单侧取样，静态低差异处宽羽化。
                const agreement = 1 / (1 + difference * difference / (46 * 46));
                weight *= 0.28 + agreement * 0.72;
                if (store.seam !== undefined && seamWeight > 0.35 && seamWeight < 0.65) {
                  seamEvidence[pixel] = Math.max(seamEvidence[pixel], 1 - Math.abs(seamWeight - 0.5) * 6.6);
                }
              }
              accumR[pixel] += WorkflowExecutionService.srgbToLinear(red / 255) * weight;
              accumG[pixel] += WorkflowExecutionService.srgbToLinear(green / 255) * weight;
              accumB[pixel] += WorkflowExecutionService.srgbToLinear(blue / 255) * weight;
              accumWeight[pixel] += weight;
            }
            if (localY % ROWS_PER_YIELD === 0) {
              await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
            }
          }
        }
        const output = new Uint8Array(pixelCount * 4);
        const seamOutput = new Uint8Array(pixelCount * 4);
        for (let pixel = 0; pixel < pixelCount; pixel += 1) {
          if (accumWeight[pixel] <= 0.0001) {
            continue;
          }
          const offset = pixel * 4;
          output[offset] = WorkflowExecutionService.byte(
            WorkflowExecutionService.linearToSrgb(accumR[pixel] / accumWeight[pixel]) * 255
          );
          output[offset + 1] = WorkflowExecutionService.byte(
            WorkflowExecutionService.linearToSrgb(accumG[pixel] / accumWeight[pixel]) * 255
          );
          output[offset + 2] = WorkflowExecutionService.byte(
            WorkflowExecutionService.linearToSrgb(accumB[pixel] / accumWeight[pixel]) * 255
          );
          output[offset + 3] = 255;
          if (seamEvidence[pixel] > 0) {
            seamOutput[offset] = 20;
            seamOutput[offset + 1] = 220;
            seamOutput[offset + 2] = 255;
            seamOutput[offset + 3] = WorkflowExecutionService.byte(seamEvidence[pixel] * 235);
          }
        }
        WorkflowExecutionService.writeAllBytes(target.fd, output);
        WorkflowExecutionService.writeAllBytes(seamTarget.fd, seamOutput);
        completedStripes += 1;
        await WorkflowExecutionService.report(
          context, envelope, 'seam', completedStripes, stripeCount,
          `已完成 ${completedStripes} / ${stripeCount} 个全景 warp 与接缝条带`,
          WorkflowExecutionService.assetIds(envelope), [], state
        );
      }
      fileIo.fsyncSync(target.fd);
      fileIo.closeSync(target);
      target = undefined;
      fileIo.fsyncSync(seamTarget.fd);
      fileIo.closeSync(seamTarget);
      seamTarget = undefined;
      WorkflowExecutionService.assertRawSize(rawOutput, bounds.width, bounds.height, 4);
      WorkflowExecutionService.assertRawSize(seamRawOutput, bounds.width, bounds.height, 4);
    } finally {
      if (target !== undefined) {
        try { fileIo.closeSync(target); } catch (_error) {}
      }
      if (seamTarget !== undefined) {
        try { fileIo.closeSync(seamTarget); } catch (_error) {}
      }
    }
  }

  private static async findPanoramaRawContent(context: common.Context, envelope: WorkflowExecutionEnvelope,
    path: string, width: number, height: number, state: EngineCheckpointState): Promise<PanoramaRawCrop> {
    let minimumX = width;
    let minimumY = height;
    let maximumX = -1;
    let maximumY = -1;
    const store: RawRasterStore = { path, width, height };
    const plan = planWorkflowStripe(width, height, 4);
    for (let startRow = 0; startRow < height; startRow += plan.rows) {
      const rowCount = Math.min(plan.rows, height - startRow);
      const rows = WorkflowExecutionService.readRawRows(store, startRow, rowCount);
      for (let localY = 0; localY < rowCount; localY += 1) {
        for (let x = 0; x < width; x += 1) {
          if (rows[(localY * width + x) * 4 + 3] === 0) {
            continue;
          }
          minimumX = Math.min(minimumX, x);
          minimumY = Math.min(minimumY, startRow + localY);
          maximumX = Math.max(maximumX, x);
          maximumY = Math.max(maximumY, startRow + localY);
        }
      }
      await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
    }
    if (maximumX < minimumX || maximumY < minimumY) {
      throw new WorkflowExecutionError('PANORAMA_EMPTY_AFTER_WARP', '全景 warp 后没有有效像素', true);
    }
    return {
      x: minimumX,
      y: minimumY,
      width: maximumX - minimumX + 1,
      height: maximumY - minimumY + 1
    };
  }

  private static async copyPanoramaRawCrop(context: common.Context, envelope: WorkflowExecutionEnvelope,
    sourcePath: string, targetPath: string, sourceWidth: number, sourceHeight: number,
    crop: PanoramaRawCrop, state: EngineCheckpointState): Promise<void> {
    if (crop.x < 0 || crop.y < 0 || crop.width <= 0 || crop.height <= 0 ||
      crop.x + crop.width > sourceWidth || crop.y + crop.height > sourceHeight) {
      throw new WorkflowExecutionError('PANORAMA_CROP_INVALID', '全景自动裁切范围无效', false);
    }
    const sourceStore: RawRasterStore = { path: sourcePath, width: sourceWidth, height: sourceHeight };
    let target: fileIo.File | undefined = undefined;
    try {
      target = fileIo.openSync(
        targetPath, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      const plan = planWorkflowStripe(crop.width, crop.height, 4);
      for (let localStart = 0; localStart < crop.height; localStart += plan.rows) {
        const rowCount = Math.min(plan.rows, crop.height - localStart);
        const sourceRows = WorkflowExecutionService.readRawRows(sourceStore, crop.y + localStart, rowCount);
        const output = new Uint8Array(crop.width * rowCount * 4);
        for (let row = 0; row < rowCount; row += 1) {
          const sourceOffset = (row * sourceWidth + crop.x) * 4;
          output.set(
            sourceRows.subarray(sourceOffset, sourceOffset + crop.width * 4),
            row * crop.width * 4
          );
        }
        WorkflowExecutionService.writeAllBytes(target.fd, output);
        await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
      }
      fileIo.fsyncSync(target.fd);
      fileIo.closeSync(target);
      target = undefined;
      WorkflowExecutionService.assertRawSize(targetPath, crop.width, crop.height, 4);
    } finally {
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
        } catch (_error) {
        }
      }
    }
  }

  private static writePanoramaAlignmentManifest(
    envelope: WorkflowExecutionEnvelope,
    prepared: PreparedRaster,
    attempts: PanoramaGraphAttempt[],
    solution: PanoramaGraphSolution,
    poses: PanoramaSimilarityTransform[],
    stores: PanoramaWarpStore[],
    bounds: PanoramaTransformBounds,
    crop: PanoramaRawCrop,
    projection: string,
    coordinateScale: number,
    state: EngineCheckpointState
  ): string {
    const sourceRecords: PanoramaManifestSource[] = [];
    for (let index = 0; index < prepared.descriptors.length; index += 1) {
      const pose = poses[index];
      let gains: PanoramaChannelStatistics = { red: 1, green: 1, blue: 1 };
      for (let storeIndex = 0; storeIndex < stores.length; storeIndex += 1) {
        if (stores[storeIndex].frameIndex === index) {
          gains = stores[storeIndex].gains;
          break;
        }
      }
      sourceRecords.push({
        assetId: prepared.descriptors[index].asset.assetId,
        displayName: prepared.descriptors[index].asset.displayName,
        sourceWidth: prepared.descriptors[index].width,
        sourceHeight: prepared.descriptors[index].height,
        transform: { a: pose.a, b: pose.b, tx: pose.tx, ty: pose.ty },
        exposureWhiteBalanceGain: gains
      });
    }
    const pairRecords: PanoramaManifestPair[] = [];
    for (let index = 0; index < attempts.length; index += 1) {
      const attempt = attempts[index];
      let graphResidual = Number.NaN;
      let graphExcluded = false;
      for (let diagnosticIndex = 0; diagnosticIndex < solution.diagnostics.length; diagnosticIndex += 1) {
        const diagnostic = solution.diagnostics[diagnosticIndex];
        if (diagnostic.referenceIndex === attempt.referenceIndex &&
          diagnostic.currentIndex === attempt.currentIndex) {
          graphResidual = diagnostic.graphResidual * coordinateScale;
          graphExcluded = diagnostic.excluded;
          break;
        }
      }
      pairRecords.push({
        referenceAssetId: prepared.descriptors[attempt.referenceIndex].asset.assetId,
        currentAssetId: prepared.descriptors[attempt.currentIndex].asset.assetId,
        matchCount: attempt.estimate.matchCount,
        inlierCount: attempt.estimate.inlierCount,
        confidence: attempt.estimate.confidence,
        overlapRatio: attempt.estimate.overlapRatio,
        medianReprojectionResidualPixels: Number.isFinite(attempt.estimate.medianResidual)
          ? attempt.estimate.medianResidual * coordinateScale : null,
        p95ReprojectionResidualPixels: Number.isFinite(attempt.estimate.p95Residual)
          ? attempt.estimate.p95Residual * coordinateScale : null,
        graphResidualPixels: Number.isFinite(graphResidual) ? graphResidual : null,
        excludedByGlobalSolve: graphExcluded,
        rejectedReason: attempt.estimate.rejectedReason
      });
    }
    const seamRecords: PanoramaManifestSeam[] = [];
    for (let index = 0; index < stores.length; index += 1) {
      const seam = stores[index].seam;
      if (seam !== undefined) {
        seamRecords.push({
          assetId: prepared.descriptors[stores[index].frameIndex].asset.assetId,
          axis: seam.axis,
          sampleCount: seam.values.length,
          overlap: {
            minimumX: seam.overlapMinimumX,
            minimumY: seam.overlapMinimumY,
            maximumX: seam.overlapMaximumX,
            maximumY: seam.overlapMaximumY
          },
          meanNormalizedEnergy: seam.meanEnergy
        });
      }
    }
    const manifest: PanoramaAlignmentManifest = {
      kind: 'lumen-panorama-alignment',
      version: 1,
      jobId: envelope.job.jobId,
      taskId: envelope.task.taskId,
      assetSetId: envelope.assetSet.assetSetId,
      referenceAssetId: envelope.task.referenceAssetId,
      model: 'global-similarity-pose-graph',
      projection,
      outputWidth: crop.width,
      outputHeight: crop.height,
      uncroppedBounds: bounds,
      crop,
      globalMedianResidualPixels: solution.medianResidual * coordinateScale,
      globalP95ResidualPixels: solution.p95Residual * coordinateScale,
      excludedEdgeCount: solution.excludedEdgeCount,
      manualControlPoints: envelope.task.parameters.panoramaControlPoints ?? [],
      horizonDegrees: envelope.task.parameters.panoramaHorizonDegrees ?? 0,
      sources: sourceRecords,
      pairDiagnostics: pairRecords,
      seams: seamRecords,
      limitations: [
        '近景视差没有可靠的单一相似模型，需用接缝蒙版或控制点手动接管',
        '当前采用全局相似姿态图，不宣称单应性、镜头联合标定或完整 bundle adjustment',
        '融合为线性光宽羽化加高频内容差异抑制，不宣称完整拉普拉斯金字塔'
      ],
      createdAt: new Date().toISOString()
    };
    const path = `${state.outputDirectory}/panorama-alignment-${envelope.job.jobId}.json`;
    WorkflowExecutionService.atomicWriteText(path, JSON.stringify(manifest, null, 2));
    return path;
  }

  /** 旧版逐帧平移拼接保留为恢复旧 checkpoint 的代码参考，新任务不再调用。 */
  private static async executePanoramaLegacy(context: common.Context, envelope: WorkflowExecutionEnvelope,
    state: EngineCheckpointState): Promise<WorkflowExecutionResult> {
    const prepared = await WorkflowExecutionService.preparePanoramaRaster(context, envelope, state);
    const placements: PanoramaPlacement[] = [{ x: 0, y: 0, score: 1 }];
    let horizontalDirection = 0;
    let verticalDirection = 0;
    let previousAxis = '';
    let axisTransitionSinceHorizontal = false;
    let axisTransitionSinceVertical = false;
    let multiRowLayout = false;
    for (let index = 1; index < prepared.thumbnails.length; index += 1) {
      await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
      const placement = WorkflowExecutionService.estimatePanoramaPlacement(
        prepared.thumbnails[index - 1], prepared.thumbnails[index]
      );
      if (placement.score < 0.24) {
        throw new WorkflowExecutionError(
          'PANORAMA_OVERLAP_UNRESOLVED',
          `无法确认“${prepared.descriptors[index - 1].asset.displayName}”与“` +
          `${prepared.descriptors[index].asset.displayName}”的重叠区域，请按拍摄顺序选择且保留至少约 20% 重叠`,
          true
        );
      }
      const currentAxis = classifyWorkflowPanoramaAxis(
        placement.x, placement.y,
        prepared.thumbnails[index - 1].width,
        prepared.thumbnails[index - 1].height
      );
      const currentDirection = currentAxis === 'horizontal'
        ? (placement.x >= 0 ? 1 : -1)
        : (placement.y >= 0 ? 1 : -1);
      if (previousAxis !== '' && previousAxis !== currentAxis) {
        multiRowLayout = true;
        axisTransitionSinceHorizontal = true;
        axisTransitionSinceVertical = true;
      }
      const previousDirection = currentAxis === 'horizontal' ? horizontalDirection : verticalDirection;
      const canReverseAfterRowTurn = currentAxis === 'horizontal'
        ? axisTransitionSinceHorizontal : axisTransitionSinceVertical;
      if (previousDirection !== 0 && previousDirection !== currentDirection && !canReverseAfterRowTurn) {
        throw new WorkflowExecutionError(
          'PANORAMA_DIRECTION_INCONSISTENT',
          '同一排素材顺序出现往返，请按连续拍摄路径重新选择；多排蛇形拍摄可在换排后反向',
          true
        );
      }
      if (currentAxis === 'horizontal') {
        horizontalDirection = currentDirection;
        axisTransitionSinceHorizontal = false;
      } else {
        verticalDirection = currentDirection;
        axisTransitionSinceVertical = false;
      }
      previousAxis = currentAxis;
      placements.push(placement);
      await WorkflowExecutionService.report(
        context, envelope, 'features', index, prepared.thumbnails.length - 1,
        `已匹配 ${index} / ${prepared.thumbnails.length - 1} 组相邻画面`,
        WorkflowExecutionService.firstAssetIds(envelope, index + 1), [], state
      );
    }
    let solvedX = 0;
    let solvedY = 0;
    let minimumSolvedX = 0;
    let maximumSolvedX = prepared.thumbnails[0].width;
    let minimumSolvedY = 0;
    let maximumSolvedY = prepared.thumbnails[0].height;
    for (let index = 1; index < placements.length; index += 1) {
      solvedX += placements[index].x;
      solvedY += placements[index].y;
      minimumSolvedX = Math.min(minimumSolvedX, solvedX);
      maximumSolvedX = Math.max(maximumSolvedX, solvedX + prepared.thumbnails[index].width);
      minimumSolvedY = Math.min(minimumSolvedY, solvedY);
      maximumSolvedY = Math.max(maximumSolvedY, solvedY + prepared.thumbnails[index].height);
      const invalidSpan = maximumSolvedX - minimumSolvedX > prepared.thumbnails[0].width * 40 ||
        maximumSolvedY - minimumSolvedY > prepared.thumbnails[0].height * 40;
      if (invalidSpan) {
        throw new WorkflowExecutionError(
          'PANORAMA_CAMERA_PATH_INVALID',
          '相机路径跨度异常，请移除错序素材或减少一次拼接的画面数量后重试',
          true
        );
      }
      await WorkflowExecutionService.report(
        context, envelope, 'solve', index, placements.length - 1,
        `已求解 ${index} / ${placements.length - 1} 个相机位移`,
        WorkflowExecutionService.firstAssetIds(envelope, index + 1), [], state
      );
    }

    const targetHeight = prepared.descriptors[0].height;
    WorkflowExecutionService.assertPixelCount(
      prepared.descriptors[0].width, targetHeight, MAX_SINGLE_IMAGE_PIXELS, '全景单帧'
    );
    const fullPlacements: WorkflowRasterPlacement[] = [];
    let absoluteX = 0;
    let absoluteY = 0;
    for (let index = 0; index < prepared.descriptors.length; index += 1) {
      if (index > 0) {
        const scale = targetHeight / prepared.thumbnails[index - 1].height;
        absoluteX += Math.round(placements[index].x * scale);
        absoluteY += Math.round(placements[index].y * scale);
      }
      const descriptor = prepared.descriptors[index];
      const frameWidth = Math.max(1, Math.round(descriptor.width * targetHeight / descriptor.height));
      fullPlacements.push({ x: absoluteX, y: absoluteY, width: frameWidth, height: targetHeight });
    }
    const predictedBounds = calculateWorkflowPanoramaBounds(fullPlacements);
    WorkflowExecutionService.assertPixelCount(
      predictedBounds.width, predictedBounds.height, MAX_PANORAMA_PIXELS, '全景输出'
    );
    const requestedProjection = envelope.task.parameters.panoramaProjection === undefined
      ? 'auto' : envelope.task.parameters.panoramaProjection;
    if (prepared.descriptors.length === 2 &&
      (requestedProjection === 'auto' || requestedProjection === 'perspective')) {
      return WorkflowExecutionService.executePanoramaPairStriped(
        context, envelope, prepared, fullPlacements, predictedBounds, targetHeight, state
      );
    }
    const firstFrame = await WorkflowExecutionService.decodePanoramaFrame(prepared.descriptors[0], targetHeight);
    let canvas: PanoramaCanvas = {
      pixels: firstFrame.pixels,
      width: firstFrame.width,
      height: firstFrame.height,
      lastX: 0,
      lastY: 0,
      seams: []
    };
    let previousFrame = firstFrame;
    for (let index = 1; index < prepared.descriptors.length; index += 1) {
      await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
      const nextFrame = await WorkflowExecutionService.decodePanoramaFrame(prepared.descriptors[index], targetHeight);
      const fullPlacement: PanoramaPlacement = {
        x: Math.round(placements[index].x * targetHeight / prepared.thumbnails[index - 1].height),
        y: Math.round(placements[index].y * targetHeight / prepared.thumbnails[index - 1].height),
        score: placements[index].score
      };
      const stitched = await WorkflowExecutionService.stitchPanoramaFrame(
        context, envelope.job.jobId, canvas, previousFrame, nextFrame, fullPlacement, state.outputDirectory
      );
      canvas = stitched.canvas;
      if (stitched.seam !== undefined) {
        canvas.seams.push(stitched.seam);
      }
      previousFrame = nextFrame;
      await WorkflowExecutionService.report(
        context, envelope, 'warp', index, prepared.descriptors.length - 1,
        `已投影拼接 ${index + 1} / ${prepared.descriptors.length} 张画面`,
        WorkflowExecutionService.firstAssetIds(envelope, index + 1), [], state
      );
    }
    const appliedProjection = multiRowLayout && requestedProjection === 'auto'
      ? 'perspective' : requestedProjection;
    canvas.pixels = await WorkflowExecutionService.applyPanoramaProjection(
      context, envelope.job.jobId, canvas.pixels, canvas.width, canvas.height,
      appliedProjection,
      prepared.descriptors.length, state.outputDirectory
    );
    if (envelope.task.parameters.panoramaCropToContent !== false) {
      canvas = await WorkflowExecutionService.cropPanoramaToContent(
        context, envelope.job.jobId, canvas, state.outputDirectory
      );
    }
    await WorkflowExecutionService.smoothPanoramaSeams(
      context, envelope.job.jobId, canvas, state.outputDirectory
    );
    await WorkflowExecutionService.report(
      context, envelope, 'seam', 1, 1,
      multiRowLayout ? '多排全景的横纵接缝已完成方向感知羽化' : '全景接缝已完成羽化与局部平滑',
      WorkflowExecutionService.assetIds(envelope), [], state
    );
    WorkflowExecutionService.assertPixelCount(canvas.width, canvas.height, MAX_PANORAMA_PIXELS, '全景输出');
    state.width = canvas.width;
    state.height = canvas.height;
    const outputPath = `${state.outputDirectory}/panorama-${envelope.job.jobId}.png`;
    await WorkflowExecutionService.writePng(
      outputPath, canvas.pixels, canvas.width, canvas.height, envelope.task.parameters.outputColorProfile
    );
    const candidates: WorkflowOutputCandidate[] = [
      { role: 'panorama-result', uri: outputPath, mimeType: 'image/png' }
    ];
    const diagnosticProjectionIsIdentity = appliedProjection === 'perspective' ||
      (appliedProjection === 'auto' && prepared.descriptors.length <= 2);
    let seamOutputPath = '';
    if (diagnosticProjectionIsIdentity && canvas.seams.length > 0) {
      const seamRawPath = WorkflowExecutionService.scratchPath(state, 'panorama-seam-map', 'rgba');
      seamOutputPath = `${state.outputDirectory}/panorama-seam-map-${envelope.job.jobId}.png`;
      try {
        await WorkflowExecutionService.writePanoramaSeamOverlayRaw(
          context, envelope, canvas.seams, seamRawPath, canvas.width, canvas.height, state
        );
        await WorkflowExecutionService.writeStripedPng(
          context, envelope, seamRawPath, seamOutputPath, canvas.width, canvas.height, state
        );
      } finally {
        WorkflowExecutionService.removeScratchFiles([seamRawPath]);
      }
      candidates.push({ role: 'panorama-seam-map', uri: seamOutputPath, mimeType: 'image/png' });
    }
    await WorkflowExecutionService.report(
      context, envelope, 'write', 1, 1, '全景结果已写入本地文件',
      WorkflowExecutionService.assetIds(envelope), seamOutputPath === ''
        ? [outputPath] : [outputPath, seamOutputPath], state
    );
    return { candidates };
  }

  /** 两张常见 24MP 画面的横向或纵向拼接走磁盘条带，不构造“旧画布 + 新帧 + 新画布”三份整图。 */
  private static async executePanoramaPairStriped(
    context: common.Context,
    envelope: WorkflowExecutionEnvelope,
    prepared: PreparedRaster,
    fullPlacements: WorkflowRasterPlacement[],
    bounds: WorkflowPanoramaBounds,
    targetHeight: number,
    state: EngineCheckpointState
  ): Promise<WorkflowExecutionResult> {
    WorkflowExecutionService.assertPixelCount(bounds.width, bounds.height, MAX_PANORAMA_PIXELS, '全景输出');
    state.width = bounds.width;
    state.height = bounds.height;
    const scratchPaths: string[] = [];
    try {
      const placedStores: PanoramaRawPlacement[] = [];
      for (let index = 0; index < 2; index += 1) {
        await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
        const frame = await WorkflowExecutionService.decodePanoramaFrame(prepared.descriptors[index], targetHeight);
        WorkflowExecutionService.assertStripedDecodeBudget(frame.width, frame.height, '全景单帧');
        const path = WorkflowExecutionService.scratchPath(state, `panorama-frame-${index}`, 'rgba');
        scratchPaths.push(path);
        WorkflowExecutionService.writeRasterFrame(path, frame);
        const placement = fullPlacements[index];
        placedStores.push({
          store: { path, width: frame.width, height: frame.height },
          width: frame.width,
          height: frame.height,
          x: placement.x - bounds.minimumX,
          y: placement.y - bounds.minimumY,
          deltaX: index === 0 ? 0 : placement.x - fullPlacements[index - 1].x,
          deltaY: index === 0 ? 0 : placement.y - fullPlacements[index - 1].y
        });
      }
      const rawOutput = WorkflowExecutionService.scratchPath(state, 'panorama-result', 'rgba');
      scratchPaths.push(rawOutput);
      await WorkflowExecutionService.composePanoramaPairStriped(
        context, envelope, placedStores, rawOutput, bounds.width, bounds.height, state
      );
      const seam = WorkflowExecutionService.panoramaPairSeam(placedStores);
      await WorkflowExecutionService.report(
        context, envelope, 'seam', 1, 1, '全景接缝已在条带内完成方向感知羽化',
        WorkflowExecutionService.assetIds(envelope), [], state
      );
      const outputPath = `${state.outputDirectory}/panorama-${envelope.job.jobId}.png`;
      await WorkflowExecutionService.writeStripedPng(
        context, envelope, rawOutput, outputPath, bounds.width, bounds.height, state
      );
      const seamRawPath = WorkflowExecutionService.scratchPath(state, 'panorama-seam-map', 'rgba');
      scratchPaths.push(seamRawPath);
      const seamOutputPath = `${state.outputDirectory}/panorama-seam-map-${envelope.job.jobId}.png`;
      await WorkflowExecutionService.writePanoramaSeamOverlayRaw(
        context, envelope, [seam], seamRawPath, bounds.width, bounds.height, state
      );
      await WorkflowExecutionService.writeStripedPng(
        context, envelope, seamRawPath, seamOutputPath, bounds.width, bounds.height, state
      );
      await WorkflowExecutionService.report(
        context, envelope, 'write', 1, 1, '两帧 24MP 全景已按条带写入本地文件',
        WorkflowExecutionService.assetIds(envelope), [outputPath, seamOutputPath], state
      );
      return { candidates: [
        { role: 'panorama-result', uri: outputPath, mimeType: 'image/png' },
        { role: 'panorama-seam-map', uri: seamOutputPath, mimeType: 'image/png' }
      ] };
    } finally {
      WorkflowExecutionService.removeScratchFiles(scratchPaths);
    }
  }

  private static async composePanoramaPairStriped(
    context: common.Context,
    envelope: WorkflowExecutionEnvelope,
    placements: PanoramaRawPlacement[],
    rawOutput: string,
    outputWidth: number,
    outputHeight: number,
    state: EngineCheckpointState
  ): Promise<void> {
    const plan = planWorkflowStripe(outputWidth, outputHeight, 12);
    const stripeCount = Math.ceil(outputHeight / plan.rows);
    const first = placements[0];
    const second = placements[1];
    const axis = classifyWorkflowPanoramaAxis(
      second.deltaX, second.deltaY, first.width, first.height
    );
    const overlapStartX = Math.max(first.x, second.x);
    const overlapEndX = Math.min(first.x + first.width, second.x + second.width);
    const overlapStartY = Math.max(first.y, second.y);
    const overlapEndY = Math.min(first.y + first.height, second.y + second.height);
    const overlapWidth = Math.max(1, overlapEndX - overlapStartX);
    const overlapHeight = Math.max(1, overlapEndY - overlapStartY);
    let target: fileIo.File | undefined = undefined;
    try {
      target = fileIo.openSync(
        rawOutput, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      let completedStripes = 0;
      for (let startRow = 0; startRow < outputHeight; startRow += plan.rows) {
        const rowCount = Math.min(plan.rows, outputHeight - startRow);
        const output = new Uint8Array(outputWidth * rowCount * 4);
        for (let frameIndex = 0; frameIndex < placements.length; frameIndex += 1) {
          const placement = placements[frameIndex];
          const sourceStartRow = Math.max(0, startRow - placement.y);
          const sourceEndRow = Math.min(placement.height, startRow + rowCount - placement.y);
          if (sourceEndRow <= sourceStartRow) {
            continue;
          }
          const sourceRows = WorkflowExecutionService.readRawRows(
            placement.store, sourceStartRow, sourceEndRow - sourceStartRow
          );
          for (let sourceY = sourceStartRow; sourceY < sourceEndRow; sourceY += 1) {
            const targetY = placement.y + sourceY - startRow;
            const sourceLocalY = sourceY - sourceStartRow;
            for (let sourceX = 0; sourceX < placement.width; sourceX += 1) {
              const targetX = placement.x + sourceX;
              if (targetX < 0 || targetX >= outputWidth || targetY < 0 || targetY >= rowCount) {
                continue;
              }
              const sourceOffset = (sourceLocalY * placement.width + sourceX) * 4;
              const targetOffset = (targetY * outputWidth + targetX) * 4;
              const nextAlpha = sourceRows[sourceOffset + 3] / 255;
              if (nextAlpha <= 0) {
                continue;
              }
              const existingAlpha = output[targetOffset + 3] / 255;
              if (frameIndex === 0 || existingAlpha <= 0) {
                output[targetOffset] = sourceRows[sourceOffset];
                output[targetOffset + 1] = sourceRows[sourceOffset + 1];
                output[targetOffset + 2] = sourceRows[sourceOffset + 2];
                output[targetOffset + 3] = sourceRows[sourceOffset + 3];
                continue;
              }
              let nextWeight: number;
              if (axis === 'horizontal' && second.deltaX >= 0) {
                nextWeight = (targetX - overlapStartX + 0.5) / overlapWidth;
              } else if (axis === 'horizontal') {
                nextWeight = (overlapEndX - targetX - 0.5) / overlapWidth;
              } else if (second.deltaY >= 0) {
                nextWeight = (startRow + targetY - overlapStartY + 0.5) / overlapHeight;
              } else {
                nextWeight = (overlapEndY - (startRow + targetY) - 0.5) / overlapHeight;
              }
              nextWeight = Math.max(0, Math.min(1, nextWeight));
              const existingWeight = 1 - nextWeight;
              output[targetOffset] = WorkflowExecutionService.byte(
                output[targetOffset] * existingWeight + sourceRows[sourceOffset] * nextWeight
              );
              output[targetOffset + 1] = WorkflowExecutionService.byte(
                output[targetOffset + 1] * existingWeight + sourceRows[sourceOffset + 1] * nextWeight
              );
              output[targetOffset + 2] = WorkflowExecutionService.byte(
                output[targetOffset + 2] * existingWeight + sourceRows[sourceOffset + 2] * nextWeight
              );
              output[targetOffset + 3] = 255;
            }
          }
          await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
        }
        WorkflowExecutionService.normalizeAlphaStripe(output);
        WorkflowExecutionService.writeAllBytes(target.fd, output);
        completedStripes += 1;
        await WorkflowExecutionService.report(
          context, envelope, 'warp', completedStripes, stripeCount,
          `已拼接 ${completedStripes} / ${stripeCount} 个全景条带`,
          WorkflowExecutionService.assetIds(envelope), [], state
        );
      }
      fileIo.fsyncSync(target.fd);
      fileIo.closeSync(target);
      target = undefined;
      WorkflowExecutionService.assertRawSize(rawOutput, outputWidth, outputHeight, 4);
    } finally {
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
        } catch (_error) {
        }
      }
    }
  }

  private static panoramaPairSeam(placements: PanoramaRawPlacement[]): PanoramaSeam {
    const first = placements[0];
    const second = placements[1];
    const axis = classifyWorkflowPanoramaAxis(second.deltaX, second.deltaY, first.width, first.height);
    if (axis === 'horizontal') {
      const overlapStart = Math.max(first.x, second.x);
      const overlapEnd = Math.min(first.x + first.width, second.x + second.width);
      return { axis: 'vertical', position: Math.round((overlapStart + overlapEnd) / 2) };
    }
    const overlapStart = Math.max(first.y, second.y);
    const overlapEnd = Math.min(first.y + first.height, second.y + second.height);
    return { axis: 'horizontal', position: Math.round((overlapStart + overlapEnd) / 2) };
  }

  /**
   * 把实际羽化中心写成透明青色诊断层。投影会弯曲接缝时调用方不生成该层，
   * 避免用近似直线冒充真实来源分区。
   */
  private static async writePanoramaSeamOverlayRaw(
    context: common.Context,
    envelope: WorkflowExecutionEnvelope,
    seams: PanoramaSeam[],
    rawOutput: string,
    width: number,
    height: number,
    state: EngineCheckpointState
  ): Promise<void> {
    const plan = planWorkflowStripe(width, height, 4);
    let target: fileIo.File | undefined = undefined;
    try {
      target = fileIo.openSync(
        rawOutput, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      for (let startRow = 0; startRow < height; startRow += plan.rows) {
        const rowCount = Math.min(plan.rows, height - startRow);
        const output = new Uint8Array(width * rowCount * 4);
        for (let localY = 0; localY < rowCount; localY += 1) {
          const y = startRow + localY;
          for (let x = 0; x < width; x += 1) {
            let evidence = 0;
            for (let seamIndex = 0; seamIndex < seams.length; seamIndex += 1) {
              const seam = seams[seamIndex];
              const distance = seam.axis === 'vertical'
                ? Math.abs(x - seam.position) : Math.abs(y - seam.position);
              if (distance <= 5) {
                evidence = Math.max(evidence, 1 - distance / 6);
              }
            }
            if (evidence <= 0) {
              continue;
            }
            const offset = (localY * width + x) * 4;
            output[offset] = 20;
            output[offset + 1] = 220;
            output[offset + 2] = 255;
            output[offset + 3] = WorkflowExecutionService.byte(evidence * 235);
          }
        }
        WorkflowExecutionService.writeAllBytes(target.fd, output);
        await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
      }
      fileIo.fsyncSync(target.fd);
      fileIo.closeSync(target);
      target = undefined;
      WorkflowExecutionService.assertRawSize(rawOutput, width, height, 4);
    } finally {
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
        } catch (_error) {
        }
      }
    }
  }

  private static writeRasterFrame(path: string, frame: RasterFrame): void {
    let target: fileIo.File | undefined = undefined;
    try {
      target = fileIo.openSync(
        path, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      const chunkBytes = 4 * 1024 * 1024;
      for (let offset = 0; offset < frame.pixels.length; offset += chunkBytes) {
        WorkflowExecutionService.writeAllBytes(
          target.fd, frame.pixels.subarray(offset, Math.min(frame.pixels.length, offset + chunkBytes))
        );
      }
      fileIo.fsyncSync(target.fd);
      fileIo.closeSync(target);
      target = undefined;
      WorkflowExecutionService.assertRawSize(path, frame.width, frame.height, 4);
    } finally {
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
        } catch (_error) {
        }
      }
    }
  }

  private static async executeStarReduction(context: common.Context, envelope: WorkflowExecutionEnvelope,
    state: EngineCheckpointState): Promise<WorkflowExecutionResult> {
    const prepared = await WorkflowExecutionService.prepareGalaxyRaster(context, envelope, state);
    const referenceIndex = WorkflowExecutionService.referenceIndex(envelope, prepared);
    const descriptor = prepared.descriptors[referenceIndex];
    let frame: RasterFrame;
    let skyCoverage: Uint8Array;
    const coordinateCandidates: WorkflowOutputCandidate[] = [];
    const scratchPaths: string[] = [];
    if (prepared.descriptors.length > 1) {
      const skyPrepared = WorkflowExecutionService.galaxySubset(prepared, 'sky');
      const groundPrepared = WorkflowExecutionService.galaxySubset(prepared, 'ground');
      const skyOffsets = await WorkflowExecutionService.prepareTranslations(
        context, envelope, skyPrepared, state, 'align'
      );
      const groundOffsets = await WorkflowExecutionService.prepareTranslations(
        context, envelope, groundPrepared, state, 'align'
      );
      const crop = WorkflowExecutionService.commonGalaxyCrop(
        skyPrepared.descriptors, skyOffsets, groundPrepared.descriptors, groundOffsets
      );
      WorkflowExecutionService.assertPixelCount(crop.width, crop.height, MAX_SINGLE_IMAGE_PIXELS, '银河双坐标堆栈');
      state.width = crop.width;
      state.height = crop.height;
      try {
        const skyStores = await WorkflowExecutionService.spoolAlignedFrames(
          context, envelope, skyPrepared, skyOffsets, crop, state, 'galaxy-sky', scratchPaths
        );
        const skyRaw = WorkflowExecutionService.scratchPath(state, 'galaxy-sky-stack', 'rgba');
        scratchPaths.push(skyRaw);
        const skyAssetIds: string[] = [];
        for (let index = 0; index < skyPrepared.descriptors.length; index += 1) {
          skyAssetIds.push(skyPrepared.descriptors[index].asset.assetId);
        }
        const transientSensitivity = envelope.task.parameters.milkyWayTransientSensitivity === undefined
          ? 65 : envelope.task.parameters.milkyWayTransientSensitivity;
        const transientProxy = await WorkflowExecutionService.createTemporalLumaProxy(
          context, envelope, skyStores, state,
          WorkflowExecutionService.temporalProxyLongEdge(skyStores.length, true)
        );
        const transientDetection = detectTransientTrailCandidates(
          transientProxy.frames, transientProxy.width, transientProxy.height, skyAssetIds, transientSensitivity
        );
        await WorkflowExecutionService.report(
          context, envelope, 'accumulate', 1, 2,
          skyStores.length < 3
            ? '少于 3 张星空帧，无法可靠区分瞬态轨迹与固定星点，未生成候选'
            : (transientDetection.candidates.length === 0
              ? '未发现达到时序离群与细长形态阈值的星空轨迹候选'
              : `检测到 ${transientDetection.candidates.length} 个星空轨迹候选，已应用逐项决定`),
          skyAssetIds, [], state
        );
        const transientSeparateRaw = WorkflowExecutionService.scratchPath(
          state, 'galaxy-transient-separate', 'rgba'
        );
        scratchPaths.push(transientSeparateRaw);
        await WorkflowExecutionService.stackTransientGalaxyStriped(
          context, envelope, skyStores, skyRaw, transientSeparateRaw, transientDetection, state
        );

        const groundStores = await WorkflowExecutionService.spoolAlignedFrames(
          context, envelope, groundPrepared, groundOffsets, crop, state, 'galaxy-ground', scratchPaths
        );
        const groundRaw = WorkflowExecutionService.scratchPath(state, 'galaxy-ground-stack', 'rgba');
        scratchPaths.push(groundRaw);
        await WorkflowExecutionService.stackStriped(context, envelope, groundStores, groundRaw, 'average', state);

        skyCoverage = await WorkflowExecutionService.createGalaxySkyCoverage(
          context, envelope, descriptor, crop, state
        );
        const compositeRaw = WorkflowExecutionService.scratchPath(state, 'galaxy-composite', 'rgba');
        scratchPaths.push(compositeRaw);
        await WorkflowExecutionService.compositeGalaxyStriped(
          context, envelope, skyRaw, groundRaw, compositeRaw, skyCoverage, crop.width, crop.height, state
        );

        const skyPath = `${state.outputDirectory}/milky-way-sky-stack-${envelope.job.jobId}.png`;
        const groundPath = `${state.outputDirectory}/milky-way-ground-stack-${envelope.job.jobId}.png`;
        await WorkflowExecutionService.writeStripedPng(
          context, envelope, skyRaw, skyPath, crop.width, crop.height, state
        );
        await WorkflowExecutionService.writeStripedPng(
          context, envelope, groundRaw, groundPath, crop.width, crop.height, state
        );
        const transientManifestPath = WorkflowExecutionService.writeTransientCandidateManifest(
          envelope, state, transientDetection, crop.width, crop.height
        );
        coordinateCandidates.push(
          { role: 'milky-way-sky-stack', uri: skyPath, mimeType: 'image/png' },
          { role: 'milky-way-ground-stack', uri: groundPath, mimeType: 'image/png' },
          { role: 'milky-way-transient-candidate-manifest', uri: transientManifestPath,
            mimeType: 'application/json' }
        );
        if (transientDetection.candidates.length > 0) {
          const transientOverlayRaw = WorkflowExecutionService.scratchPath(
            state, 'galaxy-transient-candidates', 'rgba'
          );
          scratchPaths.push(transientOverlayRaw);
          const transientOverlayPath =
            `${state.outputDirectory}/milky-way-transient-candidates-${envelope.job.jobId}.png`;
          await WorkflowExecutionService.writeTransientCandidateOverlayRaw(
            context, envelope, transientDetection, transientOverlayRaw, crop.width, crop.height, state
          );
          await WorkflowExecutionService.writeStripedPng(
            context, envelope, transientOverlayRaw, transientOverlayPath, crop.width, crop.height, state
          );
          coordinateCandidates.push({
            role: 'milky-way-transient-candidate-overlay',
            uri: transientOverlayPath,
            mimeType: 'image/png'
          });
        }
        if (WorkflowExecutionService.hasSeparateTransientOutput(
          transientDetection, envelope.task.parameters.milkyWayTransientDecisions
        )) {
          const transientSeparatePath =
            `${state.outputDirectory}/milky-way-transient-separate-${envelope.job.jobId}.png`;
          await WorkflowExecutionService.writeStripedPng(
            context, envelope, transientSeparateRaw, transientSeparatePath, crop.width, crop.height, state
          );
          coordinateCandidates.push({
            role: 'milky-way-transient-separate-result',
            uri: transientSeparatePath,
            mimeType: 'image/png'
          });
        }
        frame = {
          assetId: descriptor.asset.assetId,
          displayName: `${skyPrepared.descriptors.length} 张星空 + ${groundPrepared.descriptors.length} 张地景`,
          pixels: WorkflowExecutionService.readRawRows(
            { path: compositeRaw, width: crop.width, height: crop.height }, 0, crop.height
          ),
          width: crop.width,
          height: crop.height
        };
      } finally {
        WorkflowExecutionService.removeScratchFiles(scratchPaths);
      }
      await WorkflowExecutionService.report(
        context, envelope, 'accumulate', 2, 2,
        `星空与地景已分别配准、堆栈，并通过天空边界重新合成`,
        WorkflowExecutionService.assetIds(envelope), [], state
      );
    } else {
      WorkflowExecutionService.assertPixelCount(
        descriptor.width, descriptor.height, MAX_SINGLE_IMAGE_PIXELS, '银河缩星'
      );
      frame = await WorkflowExecutionService.decodeRaster(descriptor, descriptor.width, descriptor.height);
      state.width = frame.width;
      state.height = frame.height;
      skyCoverage = await WorkflowExecutionService.createGalaxySkyCoverage(
        context, envelope, descriptor, { x: 0, y: 0, width: frame.width, height: frame.height }, state
      );
    }
    WorkflowExecutionService.assertWorkingBytes(
      frame.width * frame.height * 14 + WorkflowExecutionService.thumbnailBytes(prepared) * 3, '银河缩星'
    );
    state.width = frame.width;
    state.height = frame.height;
    const boundaryRawPath = WorkflowExecutionService.scratchPath(state, 'milky-way-sky-boundary', 'rgba');
    const boundaryOutputPath = `${state.outputDirectory}/milky-way-sky-boundary-${envelope.job.jobId}.png`;
    try {
      await WorkflowExecutionService.writeCoverageMaskRaw(
        context, envelope, skyCoverage, boundaryRawPath, frame.width, frame.height, state
      );
      await WorkflowExecutionService.writeStripedPng(
        context, envelope, boundaryRawPath, boundaryOutputPath, frame.width, frame.height, state
      );
    } finally {
      WorkflowExecutionService.removeScratchFiles([boundaryRawPath]);
    }
    coordinateCandidates.push({
      role: 'milky-way-sky-boundary-mask', uri: boundaryOutputPath, mimeType: 'image/png'
    });
    const radius = envelope.task.parameters.starReductionRadius === undefined
      ? 2 : envelope.task.parameters.starReductionRadius;
    const stars = await WorkflowExecutionService.detectStars(
      context, envelope.job.jobId, frame, radius, state.outputDirectory, skyCoverage
    );
    if (stars.length === 0) {
      throw new WorkflowExecutionError(
        'NO_STARS_DETECTED',
        '画面中没有检测到满足亮度与局部对比条件的星点，未对背景或高光区域做替代处理',
        true
      );
    }
    await WorkflowExecutionService.report(
      context, envelope, 'detect-stars', stars.length, stars.length,
      `检测到 ${stars.length} 个可缩减星点`, WorkflowExecutionService.assetIds(envelope), [], state
    );
    const strength = (envelope.task.parameters.starReductionStrength === undefined
      ? 45 : envelope.task.parameters.starReductionStrength) / 100;
    const reduced = await WorkflowExecutionService.reduceStars(
      context, envelope.job.jobId, frame, stars, radius, strength, state.outputDirectory
    );
    await WorkflowExecutionService.report(
      context, envelope, 'reduce-stars', stars.length, stars.length,
      `已局部缩减 ${stars.length} 个星点`, WorkflowExecutionService.assetIds(envelope), [], state
    );
    const reconstructed = await WorkflowExecutionService.reconstructStarBackground(
      context, envelope.job.jobId, frame.pixels, reduced.pixels, reduced.mask,
      frame.width, frame.height, state.outputDirectory
    );
    await WorkflowExecutionService.report(
      context, envelope, 'reconstruct', 1, 1, '星点边缘已与原始背景平滑重建',
      WorkflowExecutionService.assetIds(envelope), [], state
    );
    const outputPath = `${state.outputDirectory}/star-reduction-${envelope.job.jobId}.png`;
    await WorkflowExecutionService.writePng(
      outputPath, reconstructed, frame.width, frame.height, envelope.task.parameters.outputColorProfile
    );
    const maskRawPath = WorkflowExecutionService.scratchPath(state, 'star-reduction-mask', 'rgba');
    const maskOutputPath = `${state.outputDirectory}/star-reduction-mask-${envelope.job.jobId}.png`;
    try {
      await WorkflowExecutionService.writeMaskOverlayRaw(
        context, envelope, reduced.mask, maskRawPath, frame.width, frame.height, state
      );
      await WorkflowExecutionService.writeStripedPng(
        context, envelope, maskRawPath, maskOutputPath, frame.width, frame.height, state
      );
    } finally {
      WorkflowExecutionService.removeScratchFiles([maskRawPath]);
    }
    await WorkflowExecutionService.report(
      context, envelope, 'write', 1, 1, '缩星结果已写入本地文件',
      WorkflowExecutionService.assetIds(envelope), [outputPath, maskOutputPath], state
    );
    const candidates: WorkflowOutputCandidate[] = [
      { role: 'star-reduction-result', uri: outputPath, mimeType: 'image/png' },
      { role: 'star-reduction-mask', uri: maskOutputPath, mimeType: 'image/png' }
    ];
    for (let index = 0; index < coordinateCandidates.length; index += 1) {
      candidates.push(coordinateCandidates[index]);
    }
    return { candidates };
  }

  /**
   * 银河素材在低分辨率阶段同时建立星点特征与地景特征，避免同一套全图相关结果
   * 把星空运动或固定山脊中的一方错误锁死。
   */
  private static async prepareGalaxyRaster(context: common.Context, envelope: WorkflowExecutionEnvelope,
    state: EngineCheckpointState): Promise<PreparedGalaxyRaster> {
    const descriptors: RasterDescriptor[] = [];
    const thumbnails: LumaThumbnail[] = [];
    const skyThumbnails: LumaThumbnail[] = [];
    const groundThumbnails: LumaThumbnail[] = [];
    const skyOptions: RasterSkyMaskOptions = { sensitivity: 0.58, featherRadius: 3, edgeProtection: 0.72 };
    const starOptions: RasterStarMaskOptions = {
      sensitivity: 0.66,
      radius: 1.4,
      minimumBrightness: 36,
      colorProtection: 0.14
    };
    const alignmentLongEdge = WorkflowExecutionService.alignmentLongEdge(envelope.assetSet.assets.length);
    for (let index = 0; index < envelope.assetSet.assets.length; index += 1) {
      await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
      const descriptor = await WorkflowExecutionService.inspectRaster(envelope.assetSet.assets[index]);
      if (index > 0 && (descriptor.width !== descriptors[0].width ||
        descriptor.height !== descriptors[0].height)) {
        throw new WorkflowExecutionError(
          'DIMENSIONS_MISMATCH',
          `${descriptor.asset.displayName} 的尺寸与银河参考帧不一致，无法建立共享星地边界`,
          true
        );
      }
      WorkflowExecutionService.assertPixelCount(
        descriptor.width, descriptor.height, MAX_SINGLE_IMAGE_PIXELS, descriptor.asset.displayName
      );
      const thumbSize = WorkflowExecutionService.fitLongEdge(
        descriptor.width, descriptor.height, alignmentLongEdge
      );
      const frame = await WorkflowExecutionService.decodeRaster(descriptor, thumbSize.width, thumbSize.height);
      const skyCoverage = createSkyMaskCoverage(
        frame.pixels, frame.width, frame.height, skyOptions
      );
      const starCoverage = createStarMaskCoverage(
        frame.pixels, frame.width, frame.height, starOptions
      );
      const groundCoverage = new Uint8Array(skyCoverage.length);
      const skyStarCoverage = new Uint8Array(skyCoverage.length);
      for (let pixel = 0; pixel < skyCoverage.length; pixel += 1) {
        const alpha = frame.pixels[pixel * 4 + 3];
        groundCoverage[pixel] = Math.max(0, alpha - skyCoverage[pixel]);
        skyStarCoverage[pixel] = WorkflowExecutionService.byte(
          starCoverage[pixel] * skyCoverage[pixel] / 255
        );
      }
      descriptors.push(descriptor);
      thumbnails.push(WorkflowExecutionService.toLumaThumbnail(frame));
      skyThumbnails.push(WorkflowExecutionService.toMaskedLumaThumbnail(frame, skyStarCoverage));
      groundThumbnails.push(WorkflowExecutionService.toMaskedLumaThumbnail(frame, groundCoverage));
      await WorkflowExecutionService.report(
        context, envelope, 'decode', index + 1, envelope.assetSet.assets.length,
        `已分析 ${index + 1} / ${envelope.assetSet.assets.length} 张素材的星点与地景结构`,
        WorkflowExecutionService.firstAssetIds(envelope, index + 1), [], state
      );
    }
    return { descriptors, thumbnails, skyThumbnails, groundThumbnails };
  }

  private static toMaskedLumaThumbnail(frame: RasterFrame, coverage: Uint8Array): LumaThumbnail {
    if (coverage.length !== frame.width * frame.height) {
      throw new WorkflowExecutionError('GALAXY_MASK_INVALID', '银河配准特征与缩略图尺寸不一致', false);
    }
    const pixels = new Float32Array(coverage.length);
    let sum = 0;
    let weightSum = 0;
    for (let index = 0; index < coverage.length; index += 1) {
      const offset = index * 4;
      const weight = coverage[index] / 255;
      const luma = (frame.pixels[offset] * 0.2126 + frame.pixels[offset + 1] * 0.7152 +
        frame.pixels[offset + 2] * 0.0722) / 255;
      pixels[index] = luma * weight;
      sum += luma * weight;
      weightSum += weight;
    }
    return {
      pixels,
      width: frame.width,
      height: frame.height,
      mean: sum / Math.max(1, weightSum)
    };
  }

  private static galaxySubset(prepared: PreparedGalaxyRaster, coordinate: 'sky' | 'ground'): PreparedRaster {
    const descriptors: RasterDescriptor[] = [];
    const thumbnails: LumaThumbnail[] = [];
    const sourceThumbnails = coordinate === 'sky' ? prepared.skyThumbnails : prepared.groundThumbnails;
    for (let index = 0; index < prepared.descriptors.length; index += 1) {
      const role = prepared.descriptors[index].asset.milkyWayRole;
      if (role === 'both' || role === undefined || role === coordinate) {
        descriptors.push(prepared.descriptors[index]);
        thumbnails.push(sourceThumbnails[index]);
      }
    }
    if (descriptors.length === 0) {
      throw new WorkflowExecutionError(
        'GALAXY_COORDINATE_SOURCE_MISSING',
        coordinate === 'sky' ? '没有参与星空坐标的素材' : '没有参与地景坐标的素材',
        true
      );
    }
    return { descriptors, thumbnails };
  }

  private static commonGalaxyCrop(skyDescriptors: RasterDescriptor[], skyOffsets: TranslationOffset[],
    groundDescriptors: RasterDescriptor[], groundOffsets: TranslationOffset[]): CropRect {
    return WorkflowExecutionService.commonCropForGroups(
      [skyDescriptors, groundDescriptors],
      [skyOffsets, groundOffsets],
      'GALAXY_COMMON_CROP_EMPTY',
      '星空与地景两套相似变换配准后的共同画面过小，无法安全重组'
    );
  }

  private static async createGalaxySkyCoverage(context: common.Context, envelope: WorkflowExecutionEnvelope,
    descriptor: RasterDescriptor, crop: CropRect, state: EngineCheckpointState): Promise<Uint8Array> {
    const reference = await WorkflowExecutionService.decodeRaster(
      descriptor, descriptor.width, descriptor.height
    );
    const options: RasterSkyMaskOptions = { sensitivity: 0.58, featherRadius: 8, edgeProtection: 0.74 };
    const full = createSkyMaskCoverage(reference.pixels, reference.width, reference.height, options);
    const cropped = new Uint8Array(crop.width * crop.height);
    let coverageSum = 0;
    for (let y = 0; y < crop.height; y += 1) {
      const sourceStart = (y + crop.y) * reference.width + crop.x;
      const targetStart = y * crop.width;
      cropped.set(full.subarray(sourceStart, sourceStart + crop.width), targetStart);
      for (let x = 0; x < crop.width; x += 1) {
        coverageSum += cropped[targetStart + x];
      }
      if (y % ROWS_PER_YIELD === 0) {
        await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
      }
    }
    const averageCoverage = coverageSum / Math.max(1, cropped.length * 255);
    if (averageCoverage < 0.01 || averageCoverage > 0.99) {
      throw new WorkflowExecutionError(
        'GALAXY_SKY_BOUNDARY_UNRELIABLE',
        '没有得到同时包含天空与地景的可靠边界；请把参考帧设为完整星野构图或调整素材分组',
        true
      );
    }
    await WorkflowExecutionService.report(
      context, envelope, 'accumulate', 1, 1,
      `已从参考帧生成可检查的天空边界（天空覆盖 ${Math.round(averageCoverage * 100)}%）`,
      WorkflowExecutionService.assetIds(envelope), [], state
    );
    return cropped;
  }

  private static async compositeGalaxyStriped(context: common.Context, envelope: WorkflowExecutionEnvelope,
    skyRaw: string, groundRaw: string, outputRaw: string, skyCoverage: Uint8Array,
    width: number, height: number, state: EngineCheckpointState): Promise<void> {
    if (skyCoverage.length !== width * height) {
      throw new WorkflowExecutionError('GALAXY_MASK_INVALID', '天空边界与双坐标结果尺寸不一致', false);
    }
    const skyStore: RawRasterStore = { path: skyRaw, width, height };
    const groundStore: RawRasterStore = { path: groundRaw, width, height };
    const plan = planWorkflowStripe(width, height, 13);
    let target: fileIo.File | undefined = undefined;
    try {
      target = fileIo.openSync(
        outputRaw, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      for (let startRow = 0; startRow < height; startRow += plan.rows) {
        const rowCount = Math.min(plan.rows, height - startRow);
        const sky = WorkflowExecutionService.readRawRows(skyStore, startRow, rowCount);
        const ground = WorkflowExecutionService.readRawRows(groundStore, startRow, rowCount);
        const output = new Uint8Array(sky.length);
        const coverageStart = startRow * width;
        for (let pixel = 0; pixel < width * rowCount; pixel += 1) {
          const weight = skyCoverage[coverageStart + pixel] / 255;
          const offset = pixel * 4;
          output[offset] = WorkflowExecutionService.byte(sky[offset] * weight + ground[offset] * (1 - weight));
          output[offset + 1] = WorkflowExecutionService.byte(
            sky[offset + 1] * weight + ground[offset + 1] * (1 - weight)
          );
          output[offset + 2] = WorkflowExecutionService.byte(
            sky[offset + 2] * weight + ground[offset + 2] * (1 - weight)
          );
          output[offset + 3] = 255;
        }
        WorkflowExecutionService.writeAllBytes(target.fd, output);
        await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
      }
      fileIo.fsyncSync(target.fd);
      fileIo.closeSync(target);
      target = undefined;
      WorkflowExecutionService.assertRawSize(outputRaw, width, height, 4);
    } finally {
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
        } catch (_error) {
        }
      }
    }
  }

  /** 将天空覆盖率写成标准灰度 Alpha PNG 的原始像素，供边界检查和后续修边。 */
  private static async writeCoverageMaskRaw(context: common.Context, envelope: WorkflowExecutionEnvelope,
    coverage: Uint8Array, rawOutput: string, width: number, height: number,
    state: EngineCheckpointState): Promise<void> {
    if (coverage.length !== width * height) {
      throw new WorkflowExecutionError('GALAXY_MASK_INVALID', '天空边界覆盖率尺寸无效', false);
    }
    const plan = planWorkflowStripe(width, height, 4);
    let target: fileIo.File | undefined = undefined;
    try {
      target = fileIo.openSync(
        rawOutput, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      for (let startRow = 0; startRow < height; startRow += plan.rows) {
        const rowCount = Math.min(plan.rows, height - startRow);
        const output = new Uint8Array(width * rowCount * 4);
        const sourceStart = startRow * width;
        for (let pixel = 0; pixel < width * rowCount; pixel += 1) {
          const value = coverage[sourceStart + pixel];
          const offset = pixel * 4;
          output[offset] = value;
          output[offset + 1] = value;
          output[offset + 2] = value;
          output[offset + 3] = value;
        }
        WorkflowExecutionService.writeAllBytes(target.fd, output);
        await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
      }
      fileIo.fsyncSync(target.fd);
      fileIo.closeSync(target);
      target = undefined;
      WorkflowExecutionService.assertRawSize(rawOutput, width, height, 4);
    } finally {
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
        } catch (_error) {
        }
      }
    }
  }

  /** 把实际参与缩星重建的单通道权重写成透明橙色叠加层，保持条带内存上限。 */
  private static async writeMaskOverlayRaw(
    context: common.Context,
    envelope: WorkflowExecutionEnvelope,
    mask: Uint8Array,
    rawOutput: string,
    width: number,
    height: number,
    state: EngineCheckpointState
  ): Promise<void> {
    if (mask.length !== width * height) {
      throw new WorkflowExecutionError('DIAGNOSTIC_MASK_INVALID', '缩星诊断范围与结果尺寸不一致', false);
    }
    const plan = planWorkflowStripe(width, height, 4);
    let target: fileIo.File | undefined = undefined;
    try {
      target = fileIo.openSync(
        rawOutput, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      for (let startRow = 0; startRow < height; startRow += plan.rows) {
        const rowCount = Math.min(plan.rows, height - startRow);
        const output = new Uint8Array(width * rowCount * 4);
        const sourceStart = startRow * width;
        for (let pixel = 0; pixel < width * rowCount; pixel += 1) {
          const weight = mask[sourceStart + pixel];
          const offset = pixel * 4;
          output[offset] = 255;
          output[offset + 1] = 132;
          output[offset + 2] = 24;
          output[offset + 3] = weight;
        }
        WorkflowExecutionService.writeAllBytes(target.fd, output);
        await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
      }
      fileIo.fsyncSync(target.fd);
      fileIo.closeSync(target);
      target = undefined;
      WorkflowExecutionService.assertRawSize(rawOutput, width, height, 4);
    } finally {
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
        } catch (_error) {
        }
      }
    }
  }

  private static async executeTimelapse(context: common.Context, envelope: WorkflowExecutionEnvelope,
    state: EngineCheckpointState): Promise<WorkflowExecutionResult> {
    const wantsMp4 = envelope.task.parameters.timelapseOutputFormat === 'mp4';
    const framesPerSecond = envelope.task.parameters.timelapseFramesPerSecond === undefined
      ? 25 : envelope.task.parameters.timelapseFramesPerSecond;
    const prepared = await WorkflowExecutionService.prepareCommonRaster(context, envelope, state);
    const measuredOffsets = await WorkflowExecutionService.prepareTranslations(
      context, envelope, prepared, state, 'analyze', false
    );
    const stabilizationStrength = Math.max(0, Math.min(100,
      envelope.task.parameters.timelapseStabilizationStrength === undefined
        ? 100 : envelope.task.parameters.timelapseStabilizationStrength
    )) / 100;
    const offsets: TranslationOffset[] = [];
    for (let index = 0; index < measuredOffsets.length; index += 1) {
      const measured = measuredOffsets[index];
      offsets.push({
        x: measured.x * stabilizationStrength,
        y: measured.y * stabilizationStrength,
        rotationRadians: measured.rotationRadians * stabilizationStrength,
        scale: 1 + (measured.scale - 1) * stabilizationStrength,
        score: measured.score,
        confidence: measured.confidence,
        overlapRatio: alignmentSimilarityOverlapRatio(
          prepared.descriptors[index].width,
          prepared.descriptors[index].height,
          measured.x * stabilizationStrength,
          measured.y * stabilizationStrength,
          measured.rotationRadians * stabilizationStrength,
          1 + (measured.scale - 1) * stabilizationStrength
        ),
        peakMargin: measured.peakMargin
      });
    }
    const luminanceRoiPercent = Math.max(10, Math.min(100,
      envelope.task.parameters.timelapseLuminanceRoiPercent === undefined
        ? 60 : envelope.task.parameters.timelapseLuminanceRoiPercent
    ));
    const badFramePolicy: TimelapseBadFramePolicy =
      envelope.task.parameters.timelapseBadFramePolicy === 'keep' ? 'keep' : 'exclude';
    const luminances: number[] = [];
    const sharpness: number[] = [];
    for (let index = 0; index < prepared.thumbnails.length; index += 1) {
      const thumbnail = prepared.thumbnails[index];
      luminances.push(Math.max(0.001, measureCentralLuminance(
        thumbnail.pixels, thumbnail.width, thumbnail.height, luminanceRoiPercent
      )));
      sharpness.push(measureTimelapseSharpness(thumbnail.pixels, thumbnail.width, thumbnail.height));
      await WorkflowExecutionService.report(
        context, envelope, 'analyze', prepared.thumbnails.length + index + 1, prepared.thumbnails.length * 2,
        `已分析 ${index + 1} / ${prepared.thumbnails.length} 帧中央亮度、清晰度与配准置信`,
        WorkflowExecutionService.assetIds(envelope), [], state
      );
    }
    const analysisInputs: TimelapseAnalysisInput[] = [];
    for (let index = 0; index < prepared.descriptors.length; index += 1) {
      analysisInputs.push({
        luminance: luminances[index],
        sharpness: sharpness[index],
        alignment: {
          score: measuredOffsets[index].score,
          confidence: measuredOffsets[index].confidence,
          overlapRatio: measuredOffsets[index].overlapRatio
        }
      });
    }
    const badFrameAnalysis = analyzeTimelapseFrames(analysisInputs, badFramePolicy);
    for (let index = 0; index < badFrameAnalysis.length; index += 1) {
      badFrameAnalysis[index].included = resolveTimelapseFrameInclusion(
        prepared.descriptors[index].asset.assetId,
        badFrameAnalysis[index].included,
        envelope.task.parameters.timelapseBadFrameDecisions
      );
    }
    const renderSourceIndices: number[] = [];
    for (let index = 0; index < badFrameAnalysis.length; index += 1) {
      if (badFrameAnalysis[index].included) {
        renderSourceIndices.push(index);
      }
    }
    if (renderSourceIndices.length < 2) {
      throw new WorkflowExecutionError(
        'TIMELAPSE_TOO_MANY_BAD_FRAMES',
        `自动检测后仅剩 ${renderSourceIndices.length} 帧可用；请检查素材，或把坏帧策略改为“保留并记录”后重试`,
        true
      );
    }
    const renderDescriptors: RasterDescriptor[] = [];
    const renderOffsets: TranslationOffset[] = [];
    for (let outputIndex = 0; outputIndex < renderSourceIndices.length; outputIndex += 1) {
      const sourceIndex = renderSourceIndices[outputIndex];
      renderDescriptors.push(prepared.descriptors[sourceIndex]);
      const lowAlignment = badFrameAnalysis[sourceIndex].reasons.indexOf('low-alignment-confidence') >= 0;
      renderOffsets.push(lowAlignment ? WorkflowExecutionService.zeroOffsets(1)[0] : offsets[sourceIndex]);
    }
    const crop = WorkflowExecutionService.commonCrop(renderDescriptors, renderOffsets);
    WorkflowExecutionService.assertPixelCount(crop.width, crop.height, MAX_SINGLE_IMAGE_PIXELS, '延时序列');
    WorkflowExecutionService.assertWorkingBytes(
      crop.width * crop.height * 9 + WorkflowExecutionService.thumbnailBytes(prepared), '延时序列渲染'
    );
    state.width = crop.width;
    state.height = crop.height;
    const referenceDescriptor = renderDescriptors[0];
    const safeCrop = describeTimelapseSafeCrop(
      crop.x, crop.y, crop.width, crop.height, referenceDescriptor.width, referenceDescriptor.height
    );
    const allBrightnessTrend = createTimelapseBrightnessTrend(luminances);
    const selectedLuminances: number[] = [];
    for (let index = 0; index < renderSourceIndices.length; index += 1) {
      selectedLuminances.push(luminances[renderSourceIndices[index]]);
    }
    const selectedBrightnessTrend = createTimelapseBrightnessTrend(selectedLuminances);
    const deflickerStrength = Math.max(0, Math.min(100,
      envelope.task.parameters.timelapseDeflickerStrength === undefined
        ? 80 : envelope.task.parameters.timelapseDeflickerStrength
    )) / 100;
    const endingExposureEv = Math.max(-5, Math.min(5,
      envelope.task.parameters.timelapseEndExposureEv === undefined
        ? 0 : envelope.task.parameters.timelapseEndExposureEv
    ));
    const keyframes = normalizeTimelapseKeyframes(
      envelope.task.parameters.timelapseKeyframes,
      endingExposureEv
    );
    const corrections: number[] = [];
    const grades: TimelapseKeyframe[] = [];
    for (let outputIndex = 0; outputIndex < renderSourceIndices.length; outputIndex += 1) {
      const sourceIndex = renderSourceIndices[outputIndex];
      const fraction = prepared.descriptors.length <= 1 ? 0 : sourceIndex / (prepared.descriptors.length - 1);
      const deflicker = 1 + (selectedBrightnessTrend[outputIndex].correction - 1) * deflickerStrength;
      const grade = interpolateTimelapseKeyframe(keyframes, fraction);
      grades.push(grade);
      const keyframeTrend = Math.pow(2, grade.exposureEv);
      corrections.push(Math.max(0.25, Math.min(4, deflicker * keyframeTrend)));
    }
    await WorkflowExecutionService.report(
      context, envelope, 'deflicker', corrections.length, corrections.length,
      `已应用 ${Math.round(deflickerStrength * 100)}% 去闪、${Math.round(stabilizationStrength * 100)}% 稳定和 ${
        keyframes.length} 个调色关键帧；${prepared.descriptors.length - renderSourceIndices.length} 帧按策略剔除`,
      WorkflowExecutionService.assetIds(envelope), [], state
    );

    const records: TimelapseFrameRecord[] = [];
    const candidates: WorkflowOutputCandidate[] = [];
    const temporaryUris: string[] = [];
    for (let index = 0; index < renderSourceIndices.length; index += 1) {
      await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
      const framePath = `${state.outputDirectory}/frame-${WorkflowExecutionService.padNumber(index + 1, 6)}.png`;
      const sourceIndex = renderSourceIndices[index];
      const descriptor = prepared.descriptors[sourceIndex];
      let needsRender = true;
      if (fileIo.accessSync(framePath)) {
        try {
          needsRender = fileIo.statSync(framePath).size <= 0;
        } catch (_error) {
          needsRender = true;
        }
      }
      if (needsRender) {
        const frame = await WorkflowExecutionService.decodeRaster(descriptor, descriptor.width, descriptor.height);
        const corrected = await WorkflowExecutionService.renderDeflickeredFrame(
          context, envelope.job.jobId, frame, renderOffsets[index], crop, corrections[index], grades[index],
          state.outputDirectory
        );
        await WorkflowExecutionService.writePng(
          framePath, corrected, crop.width, crop.height, envelope.task.parameters.outputColorProfile
        );
      }
      temporaryUris.push(framePath);
      records.push({
        index: index + 1,
        sourceIndex: sourceIndex + 1,
        assetId: descriptor.asset.assetId,
        sourceName: descriptor.asset.displayName,
        uri: framePath,
        sourceLuminance: luminances[sourceIndex],
        correction: corrections[index],
        grade: grades[index]
      });
      if (!wantsMp4) {
        candidates.push({
          role: `timelapse-frame-${WorkflowExecutionService.padNumber(index + 1, 6)}`,
          uri: framePath,
          mimeType: 'image/png'
        });
      }
      await WorkflowExecutionService.report(
        context, envelope, 'render', index + 1, renderSourceIndices.length,
        `已渲染 ${index + 1} / ${renderSourceIndices.length} 帧去闪序列`,
        WorkflowExecutionService.assetIds(envelope), temporaryUris, state
      );
    }

    const brightnessTrendManifest: TimelapseBrightnessManifestPoint[] = [];
    const badFrameManifest: TimelapseBadFrameManifestRecord[] = [];
    for (let index = 0; index < prepared.descriptors.length; index += 1) {
      brightnessTrendManifest.push({
        sourceIndex: index + 1,
        assetId: prepared.descriptors[index].asset.assetId,
        luminance: allBrightnessTrend[index].luminance,
        smoothedLuminance: allBrightnessTrend[index].smoothedLuminance,
        correction: allBrightnessTrend[index].correction
      });
      const analysis = badFrameAnalysis[index];
      badFrameManifest.push({
        sourceIndex: index + 1,
        assetId: prepared.descriptors[index].asset.assetId,
        sourceName: prepared.descriptors[index].asset.displayName,
        luminance: analysis.luminance,
        expectedLuminance: analysis.expectedLuminance,
        exposureDeltaEv: analysis.exposureDeltaEv,
        sharpness: analysis.sharpness,
        relativeSharpness: analysis.relativeSharpness,
        alignmentScore: analysis.alignmentScore,
        alignmentConfidence: analysis.alignmentConfidence,
        overlapRatio: analysis.overlapRatio,
        badFrame: analysis.badFrame,
        reasons: analysis.reasons,
        included: analysis.included
      });
    }

    const manifestPath = `${state.outputDirectory}/timelapse-${envelope.job.jobId}.json`;
    const manifest: TimelapseManifest = {
      kind: 'lumen-timelapse-image-sequence',
      version: 2,
      jobId: envelope.job.jobId,
      createdAt: new Date().toISOString(),
      framesPerSecond,
      format: 'image/png',
      width: crop.width,
      height: crop.height,
      frameCount: records.length,
      sourceFrameCount: prepared.descriptors.length,
      excludedFrameCount: prepared.descriptors.length - records.length,
      deflickerStrength: deflickerStrength * 100,
      stabilizationStrength: stabilizationStrength * 100,
      startExposureEv: 0,
      endExposureEv: endingExposureEv,
      keyframes,
      luminanceRoi: {
        centerX: 0.5,
        centerY: 0.5,
        widthRatio: luminanceRoiPercent / 100,
        heightRatio: luminanceRoiPercent / 100,
        percent: luminanceRoiPercent
      },
      brightnessTrend: brightnessTrendManifest,
      badFramePolicy,
      badFrameAnalysis: badFrameManifest,
      safeCrop,
      frames: records
    };
    WorkflowExecutionService.atomicWriteText(manifestPath, JSON.stringify(manifest, null, 2));
    temporaryUris.push(manifestPath);
    candidates.unshift({ role: 'timelapse-manifest', uri: manifestPath, mimeType: 'application/json' });
    if (!wantsMp4) {
      await WorkflowExecutionService.report(
        context, envelope, 'write', 1, 1, '延时 PNG 序列与帧清单已写入本地文件',
        WorkflowExecutionService.assetIds(envelope), temporaryUris, state
      );
      return { candidates };
    }

    const cancelToken: TimelapseVideoCancelToken = { cancelled: false };
    let progressFailureMessage = '';
    let lastReportedProgress = -1;
    const totalVideoUnits = records.length * 3 + 2;
    const reportStride = Math.max(1, Math.floor(totalVideoUnits / 25));
    const stopPollTimer = setInterval(() => {
      try {
        const currentJob = WorkflowJobService.loadJob(context, envelope.job.jobId);
        if (currentJob === undefined || currentJob.status === 'pause-requested' ||
          currentJob.status === 'cancel-requested') {
          cancelToken.cancelled = true;
        }
      } catch (_error) {
        cancelToken.cancelled = true;
      }
    }, 200);
    let videoResult: TimelapseVideoExportResult;
    try {
      const bitrate = WorkflowExecutionService.resolveTimelapseBitrate(
        crop.width, crop.height, framesPerSecond
      );
      videoResult = await TimelapseVideoExportService.export(context, {
        frames: records.map((record: TimelapseFrameRecord): TimelapseVideoFrame => {
          return {
            uri: record.uri,
            displayName: record.sourceName,
            sequence: record.index
          };
        }),
        frameRate: framesPerSecond,
        bitrate,
        sortMode: 'SEQUENCE',
        outputBaseName: `timelapse-${envelope.job.jobId}`,
        outputDirectory: state.outputDirectory,
        background: { red: 0, green: 0, blue: 0 },
        cancelToken
      }, (progress: TimelapseVideoProgress): void => {
        const completed = WorkflowExecutionService.resolveTimelapseVideoProgress(
          progress, records.length
        );
        if (progressFailureMessage !== '' || completed < lastReportedProgress ||
          (completed < totalVideoUnits && completed - lastReportedProgress < reportStride)) {
          return;
        }
        try {
          WorkflowJobService.reportProgress(context, envelope.job.jobId, {
            phase: 'write',
            completedUnits: completed,
            totalUnits: totalVideoUnits,
            message: progress.message,
            completedAssetIds: WorkflowExecutionService.assetIds(envelope),
            temporaryOutputUris: temporaryUris,
            engineStateJson: JSON.stringify(state)
          });
          lastReportedProgress = completed;
        } catch (error) {
          progressFailureMessage = (error as Error).message;
          cancelToken.cancelled = true;
        }
      });
    } catch (error) {
      if (progressFailureMessage !== '') {
        throw new WorkflowExecutionError(
          'TIMELAPSE_PROGRESS_PERSIST_FAILED', progressFailureMessage, true
        );
      }
      const videoError = error as TimelapseVideoError;
      throw new WorkflowExecutionError(
        videoError.code === undefined ? 'TIMELAPSE_VIDEO_EXPORT_FAILED' : `TIMELAPSE_${videoError.code}`,
        videoError.message === '' ? '延时 MP4 编码失败' : videoError.message,
        videoError.recoverable === undefined ? true : videoError.recoverable
      );
    } finally {
      clearInterval(stopPollTimer);
    }

    try {
      await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
    } catch (error) {
      if (fileIo.accessSync(videoResult.outputPath)) {
        try {
          fileIo.unlinkSync(videoResult.outputPath);
        } catch (_unlinkError) {
        }
      }
      throw error as Error;
    }
    temporaryUris.push(videoResult.outputPath);
    candidates.push({ role: 'timelapse-video', uri: videoResult.outputPath, mimeType: 'video/mp4' });
    await WorkflowExecutionService.report(
      context, envelope, 'write', totalVideoUnits, totalVideoUnits,
      `延时 MP4 已完成：${videoResult.frameCount} 帧，${videoResult.width} × ${videoResult.height}，` +
      `${videoResult.frameRate} fps`,
      WorkflowExecutionService.assetIds(envelope), temporaryUris, state
    );
    return { candidates };
  }

  private static resolveTimelapseBitrate(width: number, height: number, framesPerSecond: number): number {
    const evenWidth = width - width % 2;
    const evenHeight = height - height % 2;
    const contentAdaptiveEstimate = Math.round(evenWidth * evenHeight * framesPerSecond * 0.1);
    return Math.max(2_000_000, Math.min(80_000_000, contentAdaptiveEstimate));
  }

  private static resolveTimelapseVideoProgress(progress: TimelapseVideoProgress, frameCount: number): number {
    const total = frameCount * 3 + 2;
    let completed = 0;
    if (progress.stage === '校验素材') {
      completed = progress.completed;
    } else if (progress.stage === '解码帧' || progress.stage === '编码帧') {
      completed = frameCount + progress.completed * 2;
    } else if (progress.stage === '封装 MP4') {
      completed = frameCount * 3 + progress.completed;
    } else {
      completed = frameCount * 3 + 1 + progress.completed;
    }
    return Math.max(0, Math.min(total, completed));
  }

  private static alignmentLongEdge(assetCount: number): number {
    if (assetCount <= 16) {
      return ALIGNMENT_LONG_EDGE_SMALL_SET;
    }
    if (assetCount <= 64) {
      return ALIGNMENT_LONG_EDGE_MEDIUM_SET;
    }
    if (assetCount <= 160) {
      return ALIGNMENT_LONG_EDGE_LARGE_SET;
    }
    // 500 帧延时的缩略图若仍保留 512 px，会在开始解码第一张全分辨率帧前耗尽 Pad 内存。
    return ALIGNMENT_LONG_EDGE_VERY_LARGE_SET;
  }

  private static thumbnailBytes(prepared: PreparedRaster): number {
    let bytes = 0;
    for (let index = 0; index < prepared.thumbnails.length; index += 1) {
      bytes += prepared.thumbnails[index].pixels.byteLength;
    }
    return bytes;
  }

  private static panoramaThumbnailHeight(assetCount: number): number {
    if (assetCount <= 16) {
      return PANORAMA_THUMBNAIL_HEIGHT_SMALL_SET;
    }
    if (assetCount <= 48) {
      return PANORAMA_THUMBNAIL_HEIGHT_MEDIUM_SET;
    }
    return PANORAMA_THUMBNAIL_HEIGHT_LARGE_SET;
  }

  private static referenceIndex(envelope: WorkflowExecutionEnvelope, prepared: PreparedRaster): number {
    const taskReferenceId = envelope.task.referenceAssetId;
    const planReferenceId = envelope.task.executionPlan.referenceAssetId;
    if (taskReferenceId === '' || planReferenceId === '' || taskReferenceId !== planReferenceId) {
      throw new WorkflowExecutionError(
        'EXECUTION_PLAN_REFERENCE_STALE',
        '任务参考帧与持久化执行配方不一致；未使用临时首帧替代，请重新保存素材选择后重算',
        true
      );
    }
    for (let index = 0; index < prepared.descriptors.length; index += 1) {
      if (prepared.descriptors[index].asset.assetId === planReferenceId) {
        return index;
      }
    }
    throw new WorkflowExecutionError(
      'REFERENCE_ASSET_MISSING',
      '持久化参考帧不在本次执行素材中；未使用首帧替代，请重新选择参考帧后重算',
      true
    );
  }

  private static async prepareCommonRaster(context: common.Context, envelope: WorkflowExecutionEnvelope,
    state: EngineCheckpointState): Promise<PreparedRaster> {
    const descriptors: RasterDescriptor[] = [];
    const thumbnails: LumaThumbnail[] = [];
    const alignmentLongEdge = WorkflowExecutionService.alignmentLongEdge(envelope.assetSet.assets.length);
    for (let index = 0; index < envelope.assetSet.assets.length; index += 1) {
      await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
      const descriptor = await WorkflowExecutionService.inspectRaster(envelope.assetSet.assets[index]);
      if (descriptor.width <= 0 || descriptor.height <= 0) {
        throw new WorkflowExecutionError(
          'DECODE_DIMENSIONS_INVALID', `${descriptor.asset.displayName} 没有可用的像素尺寸`, true
        );
      }
      if (index > 0 && (descriptor.width !== descriptors[0].width || descriptor.height !== descriptors[0].height)) {
        throw new WorkflowExecutionError(
          'DIMENSIONS_MISMATCH',
          `${descriptor.asset.displayName} 的尺寸为 ${descriptor.width} × ${descriptor.height}，` +
          `与首张 ${descriptors[0].width} × ${descriptors[0].height} 不一致`,
          true
        );
      }
      WorkflowExecutionService.assertPixelCount(
        descriptor.width, descriptor.height, MAX_SINGLE_IMAGE_PIXELS, descriptor.asset.displayName
      );
      const thumbSize = WorkflowExecutionService.fitLongEdge(
        descriptor.width, descriptor.height, alignmentLongEdge
      );
      const thumbFrame = await WorkflowExecutionService.decodeRaster(descriptor, thumbSize.width, thumbSize.height);
      descriptors.push(descriptor);
      thumbnails.push(WorkflowExecutionService.toLumaThumbnail(thumbFrame));
      await WorkflowExecutionService.report(
        context, envelope, 'decode', index + 1, envelope.assetSet.assets.length,
        `已解码校验 ${index + 1} / ${envelope.assetSet.assets.length} 张素材`,
        WorkflowExecutionService.firstAssetIds(envelope, index + 1), [], state
      );
    }
    return { descriptors, thumbnails };
  }

  private static async preparePanoramaRaster(context: common.Context, envelope: WorkflowExecutionEnvelope,
    state: EngineCheckpointState): Promise<PreparedRaster> {
    const descriptors: RasterDescriptor[] = [];
    const thumbnails: LumaThumbnail[] = [];
    let baseAspect = 0;
    const thumbHeight = WorkflowExecutionService.panoramaThumbnailHeight(envelope.assetSet.assets.length);
    for (let index = 0; index < envelope.assetSet.assets.length; index += 1) {
      await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
      const descriptor = await WorkflowExecutionService.inspectRaster(envelope.assetSet.assets[index]);
      const aspect = descriptor.width / descriptor.height;
      if (index === 0) {
        baseAspect = aspect;
      } else if (Math.abs(aspect - baseAspect) / Math.max(0.01, baseAspect) > 0.2) {
        throw new WorkflowExecutionError(
          'PANORAMA_ASPECT_MISMATCH',
          `${descriptor.asset.displayName} 的画幅比例与首张差异超过 20%，无法进行稳定的横向拼接`,
          true
        );
      }
      const thumbWidth = Math.max(24, Math.round(thumbHeight * aspect));
      const thumbFrame = await WorkflowExecutionService.decodeRaster(descriptor, thumbWidth, thumbHeight);
      descriptors.push(descriptor);
      thumbnails.push(WorkflowExecutionService.toLumaThumbnail(thumbFrame));
      await WorkflowExecutionService.report(
        context, envelope, 'decode', index + 1, envelope.assetSet.assets.length,
        `已解码校验 ${index + 1} / ${envelope.assetSet.assets.length} 张全景素材`,
        WorkflowExecutionService.firstAssetIds(envelope, index + 1), [], state
      );
    }
    return { descriptors, thumbnails };
  }

  private static async prepareTranslations(context: common.Context, envelope: WorkflowExecutionEnvelope,
    prepared: PreparedRaster, state: EngineCheckpointState, phase: string,
    strictValidation: boolean = true): Promise<TranslationOffset[]> {
    const referenceIndex = WorkflowExecutionService.referenceIndex(envelope, prepared);
    if (envelope.task.parameters.alignImages) {
      return WorkflowExecutionService.estimateAllTranslations(
        context, envelope, prepared, referenceIndex, phase, state, strictValidation
      );
    }
    const offsets = WorkflowExecutionService.zeroOffsets(prepared.descriptors.length);
    for (let index = 0; index < offsets.length; index += 1) {
      await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
      await WorkflowExecutionService.report(
        context, envelope, phase, index + 1, offsets.length,
        `已确认 ${index + 1} / ${offsets.length} 张画面不执行自动对齐`,
        WorkflowExecutionService.firstAssetIds(envelope, index + 1), [], state
      );
    }
    return offsets;
  }

  private static async estimateAllTranslations(context: common.Context, envelope: WorkflowExecutionEnvelope,
    prepared: PreparedRaster, referenceIndex: number, phase: string,
    state: EngineCheckpointState, strictValidation: boolean = true): Promise<TranslationOffset[]> {
    const offsets = WorkflowExecutionService.zeroOffsets(prepared.descriptors.length);
    const reference = prepared.thumbnails[referenceIndex];
    for (let index = 0; index < prepared.thumbnails.length; index += 1) {
      if (index !== referenceIndex) {
        await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
        let result: AlignmentEstimate;
        const taskToken = WorkflowTaskPoolService.createCancelToken();
        try {
          result = await WorkflowTaskPoolService.estimateAlignment(
            reference,
            prepared.thumbnails[index],
            taskToken,
            (): void => {
              if (WorkflowJobService.shouldStop(context, envelope.job.jobId)) {
                WorkflowTaskPoolService.cancel(taskToken);
              }
            }
          );
        } catch (error) {
          if ((error as WorkflowTaskPoolError).code === 'WORKFLOW_TASKPOOL_CANCELLED') {
            await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
          }
          throw error as Error;
        }
        await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
        const scaleX = prepared.descriptors[index].width / prepared.thumbnails[index].width;
        const scaleY = prepared.descriptors[index].height / prepared.thumbnails[index].height;
        offsets[index] = {
          x: result.dx * scaleX,
          y: result.dy * scaleY,
          rotationRadians: result.rotationRadians,
          scale: result.scale,
          score: result.score,
          confidence: result.confidence,
          overlapRatio: result.overlapRatio,
          peakMargin: result.peakMargin
        };
        if (strictValidation) {
          WorkflowExecutionService.validateAlignmentOffset(prepared, index, offsets[index]);
        }
      }
      const offset = offsets[index];
      await WorkflowExecutionService.report(
        context, envelope, phase, index + 1, offsets.length,
        index === referenceIndex
          ? `已使用 ${prepared.descriptors[index].asset.displayName} 作为持久化参考帧`
          : `已配准 ${index + 1} / ${offsets.length} 张：位移 ` +
            `${offset.x.toFixed(2)}, ${offset.y.toFixed(2)} px，旋转 ` +
            `${(offset.rotationRadians * 180 / Math.PI).toFixed(2)}°，尺度 ${offset.scale.toFixed(4)}，` +
            `置信 ${Math.round(offset.confidence * 100)}%，` +
            `重叠 ${Math.round(offset.overlapRatio * 100)}%`,
        WorkflowExecutionService.firstAssetIds(envelope, index + 1), [], state
      );
    }
    return offsets;
  }

  private static validateAlignmentOffset(prepared: PreparedRaster, index: number,
    offset: TranslationOffset): void {
    if (offset.overlapRatio < 0.68) {
      throw new WorkflowExecutionError(
        'ALIGNMENT_OVERLAP_TOO_LOW',
        `${prepared.descriptors[index].asset.displayName} 与参考帧只剩 ` +
        `${Math.round(offset.overlapRatio * 100)}% 共同画面，无法安全合成；请移除位移过大的素材或关闭自动对齐`,
        true
      );
    }
    if (offset.score < 0.08 || offset.confidence < 0.18) {
      throw new WorkflowExecutionError(
        'ALIGNMENT_LOW_CONFIDENCE',
        `${prepared.descriptors[index].asset.displayName} 与参考帧的结构配准置信度仅 ` +
        `${Math.round(offset.confidence * 100)}%（相关 ${offset.score.toFixed(2)}）；` +
        '未继续静默合成，请移除模糊/内容差异过大的素材或关闭自动对齐',
        true
      );
    }
  }

  private static zeroOffsets(count: number): TranslationOffset[] {
    const offsets: TranslationOffset[] = [];
    for (let index = 0; index < count; index += 1) {
      offsets.push({
        x: 0,
        y: 0,
        rotationRadians: 0,
        scale: 1,
        score: 1,
        confidence: 1,
        overlapRatio: 1,
        peakMargin: 1
      });
    }
    return offsets;
  }

  private static commonCrop(descriptors: RasterDescriptor[], offsets: TranslationOffset[]): CropRect {
    return WorkflowExecutionService.commonCropForGroups(
      [descriptors], [offsets],
      'ALIGNMENT_CROP_EMPTY', '相似变换自动对齐后的共同画面区域过小，无法生成有效输出'
    );
  }

  private static commonCropForGroups(descriptorGroups: RasterDescriptor[][],
    offsetGroups: TranslationOffset[][], errorCode: string, errorMessage: string): CropRect {
    if (descriptorGroups.length === 0 || descriptorGroups[0].length === 0 ||
      descriptorGroups.length !== offsetGroups.length) {
      throw new WorkflowExecutionError(errorCode, errorMessage, true);
    }
    const base = descriptorGroups[0][0];
    const bounds: AlignmentCropBounds = {
      left: 0,
      top: 0,
      right: base.width - 1,
      bottom: base.height - 1
    };
    for (let groupIndex = 0; groupIndex < descriptorGroups.length; groupIndex += 1) {
      const descriptors = descriptorGroups[groupIndex];
      const offsets = offsetGroups[groupIndex];
      if (descriptors.length !== offsets.length) {
        throw new WorkflowExecutionError(errorCode, errorMessage, true);
      }
      for (let index = 0; index < descriptors.length; index += 1) {
        WorkflowExecutionService.shrinkAlignmentCropBounds(
          bounds, descriptors[index], offsets[index]
        );
      }
    }
    const x = Math.ceil(bounds.left);
    const y = Math.ceil(bounds.top);
    const endX = Math.floor(bounds.right);
    const endY = Math.floor(bounds.bottom);
    const width = endX - x + 1;
    const height = endY - y + 1;
    if (width < 32 || height < 32) {
      throw new WorkflowExecutionError(errorCode, errorMessage, true);
    }
    return { x, y, width, height };
  }

  /**
   * 相似变换后的源图合法域是参考坐标中的旋转矩形。这里直接把四条仿射半平面
   * 约束投影到 axis-aligned 裁切边界，得到其真实内接公共矩形，而不是使用会含
   * 黑角的旋转包围盒。
   */
  private static shrinkAlignmentCropBounds(bounds: AlignmentCropBounds,
    descriptor: RasterDescriptor, offset: TranslationOffset): void {
    const affine = WorkflowExecutionService.alignmentAffine(descriptor, offset);
    WorkflowExecutionService.shrinkCropForMinimum(bounds, affine.a, affine.b, affine.tx, 0);
    WorkflowExecutionService.shrinkCropForMaximum(
      bounds, affine.a, affine.b, affine.tx, descriptor.width - 1
    );
    WorkflowExecutionService.shrinkCropForMinimum(bounds, affine.c, affine.d, affine.ty, 0);
    WorkflowExecutionService.shrinkCropForMaximum(
      bounds, affine.c, affine.d, affine.ty, descriptor.height - 1
    );
  }

  private static shrinkCropForMinimum(bounds: AlignmentCropBounds,
    coefficientX: number, coefficientY: number, constant: number, minimum: number): void {
    const selectedX = coefficientX >= 0 ? bounds.left : bounds.right;
    const selectedY = coefficientY >= 0 ? bounds.top : bounds.bottom;
    const value = coefficientX * selectedX + coefficientY * selectedY + constant;
    const deficit = minimum - value;
    if (deficit <= 0) {
      return;
    }
    const denominator = coefficientX * coefficientX + coefficientY * coefficientY;
    if (denominator <= 0.0000001) {
      bounds.left = bounds.right + 1;
      return;
    }
    const changeX = deficit * Math.abs(coefficientX) / denominator;
    const changeY = deficit * Math.abs(coefficientY) / denominator;
    if (coefficientX >= 0) {
      bounds.left += changeX;
    } else {
      bounds.right -= changeX;
    }
    if (coefficientY >= 0) {
      bounds.top += changeY;
    } else {
      bounds.bottom -= changeY;
    }
  }

  private static shrinkCropForMaximum(bounds: AlignmentCropBounds,
    coefficientX: number, coefficientY: number, constant: number, maximum: number): void {
    const selectedX = coefficientX >= 0 ? bounds.right : bounds.left;
    const selectedY = coefficientY >= 0 ? bounds.bottom : bounds.top;
    const value = coefficientX * selectedX + coefficientY * selectedY + constant;
    const excess = value - maximum;
    if (excess <= 0) {
      return;
    }
    const denominator = coefficientX * coefficientX + coefficientY * coefficientY;
    if (denominator <= 0.0000001) {
      bounds.left = bounds.right + 1;
      return;
    }
    const changeX = excess * Math.abs(coefficientX) / denominator;
    const changeY = excess * Math.abs(coefficientY) / denominator;
    if (coefficientX >= 0) {
      bounds.right -= changeX;
    } else {
      bounds.left += changeX;
    }
    if (coefficientY >= 0) {
      bounds.bottom -= changeY;
    } else {
      bounds.top += changeY;
    }
  }

  private static alignmentAffine(descriptor: RasterDescriptor, offset: TranslationOffset): AlignmentAffine {
    return WorkflowExecutionService.alignmentAffineForSize(descriptor.width, descriptor.height, offset);
  }

  private static alignmentAffineForSize(width: number, height: number,
    offset: TranslationOffset): AlignmentAffine {
    const centerX = (width - 1) * 0.5;
    const centerY = (height - 1) * 0.5;
    const cosine = Math.cos(offset.rotationRadians) * offset.scale;
    const sine = Math.sin(offset.rotationRadians) * offset.scale;
    return {
      a: cosine,
      b: -sine,
      c: sine,
      d: cosine,
      tx: centerX + offset.x - cosine * centerX + sine * centerY,
      ty: centerY + offset.y - sine * centerX - cosine * centerY
    };
  }

  private static async inspectRaster(asset: WorkflowAsset): Promise<RasterDescriptor> {
    const handle = WorkflowExecutionService.openSource(asset);
    try {
      const info = await handle.source.getImageInfo(0) as ImageInfoValue;
      const orientation = WorkflowExecutionService.parseOrientation(
        await WorkflowExecutionService.readOrientation(handle.source)
      );
      const swapsAxes = orientation >= 5 && orientation <= 8;
      return {
        asset,
        rawWidth: Math.max(1, info.size.width),
        rawHeight: Math.max(1, info.size.height),
        width: swapsAxes ? Math.max(1, info.size.height) : Math.max(1, info.size.width),
        height: swapsAxes ? Math.max(1, info.size.width) : Math.max(1, info.size.height),
        orientation
      };
    } catch (error) {
      const message = (error as Error).message;
      throw new WorkflowExecutionError(
        'DECODE_INFO_FAILED',
        `无法读取 ${asset.displayName} 的图像信息${message === '' ? '' : `：${message}`}`,
        true
      );
    } finally {
      await WorkflowExecutionService.closeSource(handle);
    }
  }

  private static async decodeRaster(descriptor: RasterDescriptor,
    orientedTargetWidth: number, orientedTargetHeight: number): Promise<RasterFrame> {
    const handle = WorkflowExecutionService.openSource(descriptor.asset);
    let pixelMap: image.PixelMap | undefined = undefined;
    try {
      const swapsAxes = descriptor.orientation >= 5 && descriptor.orientation <= 8;
      const rawTargetWidth = swapsAxes ? orientedTargetHeight : orientedTargetWidth;
      const rawTargetHeight = swapsAxes ? orientedTargetWidth : orientedTargetHeight;
      pixelMap = await handle.source.createPixelMap({
        desiredSize: { width: rawTargetWidth, height: rawTargetHeight },
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
        desiredColorSpace: ImageColorProfileService.workingSrgb(),
        editable: true
      });
      ImageColorProfileService.assertPixelMapProfile(pixelMap, 'sRGB');
      await WorkflowExecutionService.applyOrientation(pixelMap, descriptor.orientation);
      const info = await pixelMap.getImageInfo() as ImageInfoValue;
      const pixelCount = info.size.width * info.size.height;
      WorkflowExecutionService.assertWorkingBytes(pixelCount * 4, `解码 ${descriptor.asset.displayName}`);
      const buffer = new ArrayBuffer(pixelCount * 4);
      await pixelMap.readPixelsToBuffer(buffer);
      return {
        assetId: descriptor.asset.assetId,
        displayName: descriptor.asset.displayName,
        pixels: new Uint8Array(buffer),
        width: info.size.width,
        height: info.size.height
      };
    } catch (error) {
      const message = (error as Error).message;
      throw new WorkflowExecutionError(
        descriptor.asset.isRaw ? 'RAW_DECODE_UNAVAILABLE' : 'RASTER_DECODE_FAILED',
        descriptor.asset.isRaw
          ? `${descriptor.asset.displayName} 无法由当前 ImageKit 解码；该 RAW 不会被当作普通图片跳过处理`
          : `无法解码 ${descriptor.asset.displayName}${message === '' ? '' : `：${message}`}`,
        true
      );
    } finally {
      if (pixelMap !== undefined) {
        try {
          await pixelMap.release();
        } catch (_error) {
        }
      }
      await WorkflowExecutionService.closeSource(handle);
    }
  }

  private static async decodePanoramaFrame(descriptor: RasterDescriptor, targetHeight: number): Promise<RasterFrame> {
    const targetWidth = Math.max(1, Math.round(descriptor.width * targetHeight / descriptor.height));
    return WorkflowExecutionService.decodeRaster(descriptor, targetWidth, targetHeight);
  }

  private static openSource(asset: WorkflowAsset): SourceHandle {
    if (asset.localUri === '' || !fileIo.accessSync(asset.localUri)) {
      throw new WorkflowExecutionError('INPUT_MISSING', `${asset.displayName} 的本地素材文件不存在`, true);
    }
    let opened: fileIo.File | undefined = undefined;
    try {
      opened = fileIo.openSync(asset.localUri, fileIo.OpenMode.READ_ONLY);
      const source = image.createImageSource(opened.fd);
      if (source === undefined) {
        throw new Error('系统没有返回图像解码器');
      }
      return { source, file: opened };
    } catch (error) {
      if (opened !== undefined) {
        try {
          fileIo.closeSync(opened);
        } catch (_error) {
        }
      }
      const message = (error as Error).message;
      throw new WorkflowExecutionError(
        'INPUT_OPEN_FAILED', `无法打开 ${asset.displayName}${message === '' ? '' : `：${message}`}`, true
      );
    }
  }

  private static async closeSource(handle: SourceHandle): Promise<void> {
    try {
      await handle.source.release();
    } catch (_error) {
    }
    try {
      fileIo.closeSync(handle.file);
    } catch (_error) {
    }
  }

  private static async readOrientation(source: image.ImageSource): Promise<string> {
    try {
      return await source.getImageProperty(image.PropertyKey.ORIENTATION);
    } catch (_error) {
      return '1';
    }
  }

  private static parseOrientation(value: string): number {
    const normalized = value.trim().toLowerCase();
    if (normalized === '2' || normalized.indexOf('top-right') >= 0) {
      return 2;
    }
    if (normalized === '3' || normalized.indexOf('bottom-right') >= 0) {
      return 3;
    }
    if (normalized === '4' || normalized.indexOf('bottom-left') >= 0) {
      return 4;
    }
    if (normalized === '5' || normalized.indexOf('left-top') >= 0) {
      return 5;
    }
    if (normalized === '6' || normalized.indexOf('right-top') >= 0) {
      return 6;
    }
    if (normalized === '7' || normalized.indexOf('right-bottom') >= 0) {
      return 7;
    }
    if (normalized === '8' || normalized.indexOf('left-bottom') >= 0) {
      return 8;
    }
    return 1;
  }

  private static async applyOrientation(pixelMap: image.PixelMap, orientation: number): Promise<void> {
    if (orientation === 2) {
      await pixelMap.flip(true, false);
    } else if (orientation === 3) {
      await pixelMap.rotate(180);
    } else if (orientation === 4) {
      await pixelMap.flip(false, true);
    } else if (orientation === 5) {
      await pixelMap.flip(true, false);
      await pixelMap.rotate(270);
    } else if (orientation === 6) {
      await pixelMap.rotate(90);
    } else if (orientation === 7) {
      await pixelMap.flip(true, false);
      await pixelMap.rotate(90);
    } else if (orientation === 8) {
      await pixelMap.rotate(270);
    }
  }

  private static toLumaThumbnail(frame: RasterFrame): LumaThumbnail {
    const pixels = new Float32Array(frame.width * frame.height);
    let sum = 0;
    for (let index = 0; index < pixels.length; index += 1) {
      const sourceIndex = index * 4;
      const value = WorkflowExecutionService.luma(
        frame.pixels[sourceIndex], frame.pixels[sourceIndex + 1], frame.pixels[sourceIndex + 2]
      ) / 255;
      pixels[index] = value;
      sum += value;
    }
    return {
      pixels,
      width: frame.width,
      height: frame.height,
      mean: pixels.length === 0 ? 0 : sum / pixels.length
    };
  }

  private static fitLongEdge(width: number, height: number, longEdge: number): RasterSize {
    if (width >= height) {
      return { width: longEdge, height: Math.max(1, Math.round(height * longEdge / width)) };
    }
    return { width: Math.max(1, Math.round(width * longEdge / height)), height: longEdge };
  }

  private static async writePng(path: string, pixels: Uint8Array, width: number, height: number,
    requestedProfile: string): Promise<void> {
    if (pixels.byteLength !== width * height * 4) {
      throw new WorkflowExecutionError('OUTPUT_PIXEL_SIZE_INVALID', '输出像素缓冲区尺寸与画布不一致', false);
    }
    let pixelMap: image.PixelMap | undefined = undefined;
    let packer: image.ImagePacker | undefined = undefined;
    let target: fileIo.File | undefined = undefined;
    try {
      const outputProfile = ImageColorProfileService.requireProfile(requestedProfile);
      if (outputProfile !== 'sRGB' && width * height > WORKFLOW_WIDE_GAMUT_MAX_PIXELS) {
        throw new Error(
          `${outputProfile} 工作流 PNG 需要整图色彩转换；当前安全上限为 1200 万像素，` +
          `本次输出为 ${width} × ${height}。请选择 sRGB 或降低输出尺寸。`
        );
      }
      pixelMap = await image.createPixelMap(pixels.buffer, {
        size: { width, height },
        srcPixelFormat: image.PixelMapFormat.RGBA_8888,
        pixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: true,
        alphaType: image.AlphaType.UNPREMUL
      });
      await ImageColorProfileService.convertWorkingSrgbPixelMap(pixelMap, outputProfile);
      target = fileIo.openSync(path, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      packer = image.createImagePacker();
      await packer.packToFile(pixelMap, target.fd, { format: 'image/png', quality: 100 });
      fileIo.fsyncSync(target.fd);
      const stat = fileIo.statSync(target.fd);
      if (stat.size <= 0) {
        throw new Error('编码器写出了空文件');
      }
      fileIo.closeSync(target);
      target = undefined;
      await ImageColorProfileService.verifyEncodedFile(path, outputProfile);
    } catch (error) {
      if (fileIo.accessSync(path)) {
        try {
          fileIo.unlinkSync(path);
        } catch (_cleanupError) {
        }
      }
      const message = (error as Error).message;
      throw new WorkflowExecutionError(
        'OUTPUT_ENCODE_FAILED', `无法写入 PNG 输出${message === '' ? '' : `：${message}`}`, true
      );
    } finally {
      if (packer !== undefined) {
        try {
          await packer.release();
        } catch (_error) {
        }
      }
      if (pixelMap !== undefined) {
        try {
          await pixelMap.release();
        } catch (_error) {
        }
      }
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
        } catch (_error) {
        }
      }
    }
  }

  /**
   * 将每帧一次性解码后，按共同裁切坐标重采样到磁盘 RGBA。后续算法只读取窄条带，
   * 不再同时保留整帧、整图累计量和整图输出。
   */
  private static async spoolAlignedFrames(
    context: common.Context,
    envelope: WorkflowExecutionEnvelope,
    prepared: PreparedRaster,
    offsets: TranslationOffset[],
    crop: CropRect,
    state: EngineCheckpointState,
    label: string,
    scratchPaths: string[]
  ): Promise<RawRasterStore[]> {
    WorkflowExecutionService.assertStripedDecodeBudget(
      prepared.descriptors[0].width, prepared.descriptors[0].height, label
    );
    const plan = planWorkflowStripe(crop.width, crop.height, 4);
    const stores: RawRasterStore[] = [];
    for (let frameIndex = 0; frameIndex < prepared.descriptors.length; frameIndex += 1) {
      await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
      const descriptor = prepared.descriptors[frameIndex];
      const frame = await WorkflowExecutionService.decodeRaster(
        descriptor, descriptor.width, descriptor.height
      );
      const affine = WorkflowExecutionService.alignmentAffine(descriptor, offsets[frameIndex]);
      const path = WorkflowExecutionService.scratchPath(state, `${label}-aligned-${frameIndex}`, 'rgba');
      scratchPaths.push(path);
      let target: fileIo.File | undefined = undefined;
      try {
        target = fileIo.openSync(
          path, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
        );
        const sample = new Float32Array(4);
        for (let startRow = 0; startRow < crop.height; startRow += plan.rows) {
          const rowCount = Math.min(plan.rows, crop.height - startRow);
          const stripe = new Uint8Array(crop.width * rowCount * 4);
          for (let localY = 0; localY < rowCount; localY += 1) {
            const outputY = startRow + localY;
            const referenceY = outputY + crop.y;
            for (let x = 0; x < crop.width; x += 1) {
              const referenceX = x + crop.x;
              const sourceX = affine.a * referenceX + affine.b * referenceY + affine.tx;
              const sourceY = affine.c * referenceX + affine.d * referenceY + affine.ty;
              const targetIndex = (localY * crop.width + x) * 4;
              if (WorkflowExecutionService.sampleRgbaBilinear(
                frame.pixels, frame.width, frame.height, sourceX, sourceY, sample
              )) {
                stripe[targetIndex] = WorkflowExecutionService.byte(sample[0]);
                stripe[targetIndex + 1] = WorkflowExecutionService.byte(sample[1]);
                stripe[targetIndex + 2] = WorkflowExecutionService.byte(sample[2]);
                stripe[targetIndex + 3] = WorkflowExecutionService.byte(sample[3]);
              }
            }
          }
          WorkflowExecutionService.writeAllBytes(target.fd, stripe);
          await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
        }
        fileIo.fsyncSync(target.fd);
        fileIo.closeSync(target);
        target = undefined;
        if (fileIo.statSync(path).size !== crop.width * crop.height * 4) {
          throw new WorkflowExecutionError('SCRATCH_WRITE_FAILED', '对齐条带写入长度不完整', true);
        }
        stores.push({ path, width: crop.width, height: crop.height });
      } finally {
        if (target !== undefined) {
          try {
            fileIo.closeSync(target);
          } catch (_error) {
          }
        }
      }
    }
    return stores;
  }

  private static temporalProxyLongEdge(frameCount: number, galaxy: boolean): number {
    if (galaxy) {
      return frameCount <= 20 ? 384 : (frameCount <= 60 ? 256 : 192);
    }
    return frameCount <= 20 ? 384 : (frameCount <= 100 ? 256 : (frameCount <= 300 ? 160 : 128));
  }

  /** 直接从已配准的条带缓存抽取灰度代理；不复用未配准缩略图，也不把全分辨率序列同时载入内存。 */
  private static async createTemporalLumaProxy(context: common.Context, envelope: WorkflowExecutionEnvelope,
    stores: RawRasterStore[], state: EngineCheckpointState, requestedLongEdge: number): Promise<TemporalLumaProxy> {
    if (stores.length === 0) {
      throw new WorkflowExecutionError('TEMPORAL_PROXY_EMPTY', '没有可用于时序候选分析的已配准帧', false);
    }
    const sourceWidth = stores[0].width;
    const sourceHeight = stores[0].height;
    for (let index = 1; index < stores.length; index += 1) {
      if (stores[index].width !== sourceWidth || stores[index].height !== sourceHeight) {
        throw new WorkflowExecutionError('TEMPORAL_PROXY_DIMENSIONS', '时序候选分析帧尺寸不一致', false);
      }
    }
    const scale = Math.min(1, Math.max(64, requestedLongEdge) / Math.max(sourceWidth, sourceHeight));
    const width = Math.max(1, Math.round(sourceWidth * scale));
    const height = Math.max(1, Math.round(sourceHeight * scale));
    const frames: Uint8Array[] = [];
    for (let frameIndex = 0; frameIndex < stores.length; frameIndex += 1) {
      let source: fileIo.File | undefined = undefined;
      try {
        source = fileIo.openSync(stores[frameIndex].path, fileIo.OpenMode.READ_ONLY);
        const proxy = new Uint8Array(width * height);
        for (let targetY = 0; targetY < height; targetY += 1) {
          const sourceY = Math.max(0, Math.min(
            sourceHeight - 1, Math.floor((targetY + 0.5) * sourceHeight / height)
          ));
          fileIo.lseek(source.fd, sourceY * sourceWidth * 4, fileIo.WhenceType.SEEK_SET);
          const row = new Uint8Array(sourceWidth * 4);
          let completed = 0;
          while (completed < row.length) {
            const buffer = new ArrayBuffer(row.length - completed);
            const read = fileIo.readSync(source.fd, buffer, { offset: 0, length: buffer.byteLength });
            if (read <= 0) {
              throw new WorkflowExecutionError(
                'TEMPORAL_PROXY_READ_FAILED', '时序候选代理读取到不完整的已配准帧', true
              );
            }
            row.set(new Uint8Array(buffer, 0, read), completed);
            completed += read;
          }
          for (let targetX = 0; targetX < width; targetX += 1) {
            const sourceX = Math.max(0, Math.min(
              sourceWidth - 1, Math.floor((targetX + 0.5) * sourceWidth / width)
            ));
            const offset = sourceX * 4;
            proxy[targetY * width + targetX] = WorkflowExecutionService.byte(
              WorkflowExecutionService.luma(row[offset], row[offset + 1], row[offset + 2])
            );
          }
        }
        fileIo.closeSync(source);
        source = undefined;
        frames.push(proxy);
      } finally {
        if (source !== undefined) {
          try {
            fileIo.closeSync(source);
          } catch (_error) {
          }
        }
      }
      await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
    }
    return { frames, width, height };
  }

  private static async stackTransientGalaxyStriped(context: common.Context,
    envelope: WorkflowExecutionEnvelope, stores: RawRasterStore[], rawOutput: string,
    separateRawOutput: string, detection: TransientTrailDetection,
    state: EngineCheckpointState): Promise<void> {
    const width = stores[0].width;
    const height = stores[0].height;
    const plan = planWorkflowStripe(width, height, stores.length * 4 + 16);
    const stripeCount = Math.ceil(height / plan.rows);
    let target: fileIo.File | undefined = undefined;
    let separateTarget: fileIo.File | undefined = undefined;
    try {
      target = fileIo.openSync(
        rawOutput, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      separateTarget = fileIo.openSync(
        separateRawOutput, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      let completedStripes = 0;
      for (let startRow = 0; startRow < height; startRow += plan.rows) {
        const rowCount = Math.min(plan.rows, height - startRow);
        const samples: Uint8Array[] = [];
        for (let frameIndex = 0; frameIndex < stores.length; frameIndex += 1) {
          samples.push(WorkflowExecutionService.readRawRows(stores[frameIndex], startRow, rowCount));
          await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
        }
        const output = new Uint8Array(width * rowCount * 4);
        const separate = new Uint8Array(output.length);
        composeTransientAwareGalaxyStripe(
          samples, output, separate, width, startRow, width, height, detection,
          envelope.task.parameters.milkyWayTransientDecisions
        );
        WorkflowExecutionService.normalizeAlphaStripe(output);
        WorkflowExecutionService.writeAllBytes(target.fd, output);
        // separate 保留真实透明度，不调用会把半透明像素强制变为不透明的 normalizeAlphaStripe。
        WorkflowExecutionService.writeAllBytes(separateTarget.fd, separate);
        completedStripes += 1;
        await WorkflowExecutionService.report(
          context, envelope, 'accumulate', completedStripes, stripeCount,
          `已完成 ${completedStripes} / ${stripeCount} 个轨迹决定感知的星空堆栈条带`,
          WorkflowExecutionService.assetIds(envelope), [], state
        );
      }
      fileIo.fsyncSync(target.fd);
      fileIo.fsyncSync(separateTarget.fd);
      fileIo.closeSync(target);
      fileIo.closeSync(separateTarget);
      target = undefined;
      separateTarget = undefined;
      WorkflowExecutionService.assertRawSize(rawOutput, width, height, 4);
      WorkflowExecutionService.assertRawSize(separateRawOutput, width, height, 4);
    } finally {
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
        } catch (_error) {
        }
      }
      if (separateTarget !== undefined) {
        try {
          fileIo.closeSync(separateTarget);
        } catch (_error) {
        }
      }
    }
  }

  private static temporalManifestItem(candidate: TemporalRegionCandidate, label: string,
    decision: 'delete' | 'keep' | 'separate-output'): TemporalCandidateManifestItem {
    return {
      candidateId: candidate.candidateId,
      label,
      sourceAssetId: candidate.sourceAssetId,
      sourceFrameIndex: candidate.sourceFrameIndex,
      normalizedBounds: {
        x: candidate.normalizedX,
        y: candidate.normalizedY,
        width: candidate.normalizedWidth,
        height: candidate.normalizedHeight
      },
      proxyArea: candidate.area,
      peakTemporalDifference: candidate.peakScore,
      elongation: candidate.elongation,
      confidence: candidate.confidence,
      decision
    };
  }

  private static writeMotionCandidateManifest(envelope: WorkflowExecutionEnvelope,
    state: EngineCheckpointState, detection: MotionObjectDetection,
    outputWidth: number, outputHeight: number): string {
    const candidates: TemporalCandidateManifestItem[] = [];
    for (let index = 0; index < detection.candidates.length; index += 1) {
      candidates.push(WorkflowExecutionService.temporalManifestItem(
        detection.candidates[index], `运动区域候选 ${index + 1}`,
        resolveMotionObjectDecision(
          detection.candidates[index].candidateId,
          envelope.task.parameters.stackMotionObjectDecisions
        )
      ));
    }
    const manifest: TemporalCandidateManifest = {
      kind: TEMPORAL_CANDIDATE_MANIFEST_KIND,
      version: 1,
      workflowKind: 'stack-remove-people',
      jobId: envelope.job.jobId,
      taskId: envelope.task.taskId,
      assetSetId: envelope.assetSet.assetSetId,
      outputWidth,
      outputHeight,
      proxyWidth: detection.proxyWidth,
      proxyHeight: detection.proxyHeight,
      algorithm: 'registered-temporal-range-connected-regions-v1',
      analysisAvailable: true,
      analysisNote: '候选来自已配准帧的时序亮度极差与连通区域，不包含人物或物体语义识别。',
      defaultDecision: 'delete',
      keepSourcePolicy: 'keep 使用候选时序差异最大的真实来源帧像素；delete 使用多帧中值背景。',
      candidates,
      createdAt: new Date().toISOString()
    };
    const path = `${state.outputDirectory}/stack-motion-candidates-${envelope.job.jobId}.json`;
    WorkflowExecutionService.atomicWriteText(path, JSON.stringify(manifest, null, 2));
    return path;
  }

  private static writeTransientCandidateManifest(envelope: WorkflowExecutionEnvelope,
    state: EngineCheckpointState, detection: TransientTrailDetection,
    outputWidth: number, outputHeight: number): string {
    const candidates: TemporalCandidateManifestItem[] = [];
    for (let index = 0; index < detection.candidates.length; index += 1) {
      candidates.push(WorkflowExecutionService.temporalManifestItem(
        detection.candidates[index], `星空轨迹候选 ${index + 1}`,
        resolveTransientDecision(
          detection.candidates[index].candidateId,
          envelope.task.parameters.milkyWayTransientDecisions
        )
      ));
    }
    const available = detection.candidateMaps.length >= 3;
    const manifest: TemporalCandidateManifest = {
      kind: TEMPORAL_CANDIDATE_MANIFEST_KIND,
      version: 1,
      workflowKind: 'milky-way-star-reduction',
      jobId: envelope.job.jobId,
      taskId: envelope.task.taskId,
      assetSetId: envelope.assetSet.assetSetId,
      outputWidth,
      outputHeight,
      proxyWidth: detection.proxyWidth,
      proxyHeight: detection.proxyHeight,
      algorithm: 'registered-temporal-positive-outlier-elongated-region-v1',
      analysisAvailable: available,
      analysisNote: available
        ? '候选来自星空坐标配准后的时序正亮度离群与细长形态，不对飞机、卫星或流星作语义分类。'
        : '可靠时序轨迹分析至少需要 3 张参与星空坐标的帧。',
      defaultDecision: 'delete',
      keepSourcePolicy: 'keep 使用候选真实来源帧；separate-output 从主结果移除并交付透明轨迹 PNG。',
      candidates,
      createdAt: new Date().toISOString()
    };
    const path = `${state.outputDirectory}/milky-way-transient-candidates-${envelope.job.jobId}.json`;
    WorkflowExecutionService.atomicWriteText(path, JSON.stringify(manifest, null, 2));
    return path;
  }

  private static hasSeparateTransientOutput(detection: TransientTrailDetection,
    decisions: MilkyWayTransientDecision[] | undefined): boolean {
    for (let index = 0; index < detection.candidates.length; index += 1) {
      if (resolveTransientDecision(detection.candidates[index].candidateId, decisions) === 'separate-output') {
        return true;
      }
    }
    return false;
  }

  private static async writeMotionCandidateOverlayRaw(context: common.Context,
    envelope: WorkflowExecutionEnvelope, detection: MotionObjectDetection, rawOutput: string,
    width: number, height: number, state: EngineCheckpointState): Promise<void> {
    const plan = planWorkflowStripe(width, height, 4);
    let target: fileIo.File | undefined = undefined;
    try {
      target = fileIo.openSync(
        rawOutput, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      for (let startRow = 0; startRow < height; startRow += plan.rows) {
        const rowCount = Math.min(plan.rows, height - startRow);
        const output = new Uint8Array(width * rowCount * 4);
        for (let localY = 0; localY < rowCount; localY += 1) {
          const y = startRow + localY;
          const proxyY = Math.max(0, Math.min(
            detection.proxyHeight - 1, Math.floor((y + 0.5) * detection.proxyHeight / height)
          ));
          for (let x = 0; x < width; x += 1) {
            const proxyX = Math.max(0, Math.min(
              detection.proxyWidth - 1, Math.floor((x + 0.5) * detection.proxyWidth / width)
            ));
            const label = detection.candidateMap[proxyY * detection.proxyWidth + proxyX];
            if (label === 0 || label > detection.candidates.length) {
              continue;
            }
            const action = resolveMotionObjectDecision(
              detection.candidates[label - 1].candidateId,
              envelope.task.parameters.stackMotionObjectDecisions
            );
            const offset = (localY * width + x) * 4;
            output[offset] = action === 'keep' ? 34 : 255;
            output[offset + 1] = action === 'keep' ? 197 : 126;
            output[offset + 2] = action === 'keep' ? 94 : 40;
            output[offset + 3] = 150;
          }
        }
        WorkflowExecutionService.writeAllBytes(target.fd, output);
        await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
      }
      fileIo.fsyncSync(target.fd);
      fileIo.closeSync(target);
      target = undefined;
      WorkflowExecutionService.assertRawSize(rawOutput, width, height, 4);
    } finally {
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
        } catch (_error) {
        }
      }
    }
  }

  private static async writeTransientCandidateOverlayRaw(context: common.Context,
    envelope: WorkflowExecutionEnvelope, detection: TransientTrailDetection, rawOutput: string,
    width: number, height: number, state: EngineCheckpointState): Promise<void> {
    const plan = planWorkflowStripe(width, height, 4);
    let target: fileIo.File | undefined = undefined;
    try {
      target = fileIo.openSync(
        rawOutput, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      for (let startRow = 0; startRow < height; startRow += plan.rows) {
        const rowCount = Math.min(plan.rows, height - startRow);
        const output = new Uint8Array(width * rowCount * 4);
        for (let localY = 0; localY < rowCount; localY += 1) {
          const y = startRow + localY;
          const proxyY = Math.max(0, Math.min(
            detection.proxyHeight - 1, Math.floor((y + 0.5) * detection.proxyHeight / height)
          ));
          for (let x = 0; x < width; x += 1) {
            const proxyX = Math.max(0, Math.min(
              detection.proxyWidth - 1, Math.floor((x + 0.5) * detection.proxyWidth / width)
            ));
            let chosenLabel = 0;
            for (let frameIndex = 0; frameIndex < detection.candidateMaps.length; frameIndex += 1) {
              const label = detection.candidateMaps[frameIndex][proxyY * detection.proxyWidth + proxyX];
              if (label > 0 && label <= detection.candidates.length) {
                chosenLabel = label;
                const action = resolveTransientDecision(
                  detection.candidates[label - 1].candidateId,
                  envelope.task.parameters.milkyWayTransientDecisions
                );
                if (action === 'separate-output') {
                  break;
                }
              }
            }
            if (chosenLabel === 0) {
              continue;
            }
            const action = resolveTransientDecision(
              detection.candidates[chosenLabel - 1].candidateId,
              envelope.task.parameters.milkyWayTransientDecisions
            );
            const offset = (localY * width + x) * 4;
            output[offset] = action === 'keep' ? 34 : (action === 'separate-output' ? 26 : 255);
            output[offset + 1] = action === 'keep' ? 197 : (action === 'separate-output' ? 178 : 88);
            output[offset + 2] = action === 'keep' ? 94 : (action === 'separate-output' ? 255 : 48);
            output[offset + 3] = 165;
          }
        }
        WorkflowExecutionService.writeAllBytes(target.fd, output);
        await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
      }
      fileIo.fsyncSync(target.fd);
      fileIo.closeSync(target);
      target = undefined;
      WorkflowExecutionService.assertRawSize(rawOutput, width, height, 4);
    } finally {
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
        } catch (_error) {
        }
      }
    }
  }

  private static async stackStriped(
    context: common.Context,
    envelope: WorkflowExecutionEnvelope,
    stores: RawRasterStore[],
    rawOutput: string,
    method: StackBlendMethod,
    state: EngineCheckpointState,
    intent: StackIntent = 'denoise',
    referenceIndex: number = 0,
    options: StackModeOptions = {
      outlierRejection: 60,
      motionSmoothing: 100,
      objectSensitivity: 70,
      trailGapRepairRadius: 1
    },
    motionDetection?: MotionObjectDetection
  ): Promise<void> {
    const width = stores[0].width;
    const height = stores[0].height;
    const sampleBased = intent === 'denoise' || intent === 'remove-people' || method === 'median';
    // TaskPool 需要在一个条带内同时持有所有来源缓冲区。常见 2..24 帧走真实工作线程；
    // 更大的序列继续使用原有逐帧有界内存路径，避免为了并发而破坏内存上限。
    const taskPoolEligible = motionDetection === undefined && stores.length <= 24;
    const baseWorkingBytesPerPixel = sampleBased ? stores.length * 4 + 20 :
      (method === 'average' ? 26 : 12);
    const workingBytesPerPixel = taskPoolEligible
      ? Math.max(baseWorkingBytesPerPixel, stores.length * 4 + 20)
      : baseWorkingBytesPerPixel;
    const plan = planWorkflowStripe(width, height, workingBytesPerPixel);
    const stripeCount = Math.ceil(height / plan.rows);
    let target: fileIo.File | undefined = undefined;
    try {
      target = fileIo.openSync(
        rawOutput, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      let completedStripes = 0;
      for (let startRow = 0; startRow < height; startRow += plan.rows) {
        const rowCount = Math.min(plan.rows, height - startRow);
        const pixelCount = width * rowCount;
        let output: Uint8Array;
        if (taskPoolEligible) {
          const samples: Uint8Array[] = [];
          for (let frameIndex = 0; frameIndex < stores.length; frameIndex += 1) {
            samples.push(WorkflowExecutionService.readRawRows(stores[frameIndex], startRow, rowCount));
            await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
          }
          output = await WorkflowExecutionService.fuseStackStripeInTaskPool(
            context, envelope, samples, width, rowCount, method, intent, referenceIndex, options, state
          );
        } else if (sampleBased) {
          output = new Uint8Array(pixelCount * 4);
          const samples: Uint8Array[] = [];
          for (let frameIndex = 0; frameIndex < stores.length; frameIndex += 1) {
            samples.push(WorkflowExecutionService.readRawRows(stores[frameIndex], startRow, rowCount));
            await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
          }
          if (intent === 'denoise') {
            robustDenoiseStripe(samples, output, pixelCount, options.outlierRejection);
          } else if (intent === 'remove-people') {
            if (motionDetection === undefined) {
              // 兼容只调用底层条带方法的旧任务；正常执行会先建立可逐项确认的候选清单。
              removeMovingObjectsStripe(samples, output, pixelCount, options.objectSensitivity);
            } else {
              composeMotionObjectStripe(
                samples, output, width, startRow, width, height, motionDetection,
                envelope.task.parameters.stackMotionObjectDecisions, options.objectSensitivity
              );
            }
          } else {
            WorkflowExecutionService.medianStripe(samples, output, pixelCount);
          }
        } else {
          output = new Uint8Array(pixelCount * 4);
          const counts = new Uint16Array(pixelCount);
          const sums = method === 'average' ? new Float32Array(pixelCount * 4) : undefined;
          let referenceStripe: Uint8Array | undefined = undefined;
          if (method === 'minimum') {
            output.fill(255);
          }
          for (let frameIndex = 0; frameIndex < stores.length; frameIndex += 1) {
            const sample = WorkflowExecutionService.readRawRows(stores[frameIndex], startRow, rowCount);
            if (frameIndex === referenceIndex) {
              referenceStripe = sample;
            }
            for (let pixel = 0; pixel < pixelCount; pixel += 1) {
              const offset = pixel * 4;
              if (sums !== undefined) {
                sums[offset] += sample[offset];
                sums[offset + 1] += sample[offset + 1];
                sums[offset + 2] += sample[offset + 2];
                sums[offset + 3] += sample[offset + 3];
              } else if (counts[pixel] === 0) {
                output[offset] = sample[offset];
                output[offset + 1] = sample[offset + 1];
                output[offset + 2] = sample[offset + 2];
                output[offset + 3] = sample[offset + 3];
              } else if (method === 'maximum') {
                output[offset] = Math.max(output[offset], sample[offset]);
                output[offset + 1] = Math.max(output[offset + 1], sample[offset + 1]);
                output[offset + 2] = Math.max(output[offset + 2], sample[offset + 2]);
                output[offset + 3] = Math.max(output[offset + 3], sample[offset + 3]);
              } else {
                output[offset] = Math.min(output[offset], sample[offset]);
                output[offset + 1] = Math.min(output[offset + 1], sample[offset + 1]);
                output[offset + 2] = Math.min(output[offset + 2], sample[offset + 2]);
                output[offset + 3] = Math.min(output[offset + 3], sample[offset + 3]);
              }
              counts[pixel] += 1;
            }
            await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
          }
          if (sums !== undefined) {
            for (let pixel = 0; pixel < pixelCount; pixel += 1) {
              const count = Math.max(1, counts[pixel]);
              const offset = pixel * 4;
              output[offset] = WorkflowExecutionService.byte(sums[offset] / count);
              output[offset + 1] = WorkflowExecutionService.byte(sums[offset + 1] / count);
              output[offset + 2] = WorkflowExecutionService.byte(sums[offset + 2] / count);
              output[offset + 3] = WorkflowExecutionService.byte(sums[offset + 3] / count);
            }
          }
          if (intent === 'long-exposure' && referenceStripe !== undefined) {
            applyLongExposureSmoothing(output, referenceStripe, options.motionSmoothing);
          } else if (intent === 'light-trails') {
            repairTrailGapsStripe(output, width, rowCount, options.trailGapRepairRadius);
          }
        }
        if (!taskPoolEligible) {
          WorkflowExecutionService.normalizeAlphaStripe(output);
        }
        WorkflowExecutionService.writeAllBytes(target.fd, output);
        completedStripes += 1;
        await WorkflowExecutionService.report(
          context, envelope, 'accumulate', completedStripes, stripeCount,
          `已完成 ${completedStripes} / ${stripeCount} 个有界内存堆栈条带`,
          WorkflowExecutionService.assetIds(envelope), [], state
        );
      }
      fileIo.fsyncSync(target.fd);
      fileIo.closeSync(target);
      target = undefined;
      WorkflowExecutionService.assertRawSize(rawOutput, width, height, 4);
    } finally {
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
        } catch (_error) {
        }
      }
    }
  }

  private static async fuseStackStripeInTaskPool(
    context: common.Context,
    envelope: WorkflowExecutionEnvelope,
    samples: Uint8Array[],
    width: number,
    height: number,
    method: StackBlendMethod,
    intent: StackIntent,
    referenceIndex: number,
    options: StackModeOptions,
    state: EngineCheckpointState
  ): Promise<Uint8Array> {
    const taskToken = WorkflowTaskPoolService.createCancelToken();
    try {
      const output = await WorkflowTaskPoolService.fuseStackStripe(
        samples,
        width,
        height,
        {
          method,
          intent,
          referenceIndex,
          outlierRejection: options.outlierRejection,
          motionSmoothing: options.motionSmoothing,
          objectSensitivity: options.objectSensitivity,
          trailGapRepairRadius: options.trailGapRepairRadius
        },
        taskToken,
        (): void => {
          if (WorkflowJobService.shouldStop(context, envelope.job.jobId)) {
            WorkflowTaskPoolService.cancel(taskToken);
          }
        }
      );
      await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
      return output;
    } catch (error) {
      if ((error as WorkflowTaskPoolError).code === 'WORKFLOW_TASKPOOL_CANCELLED') {
        await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
      }
      throw error as Error;
    }
  }

  private static medianStripe(samples: Uint8Array[], output: Uint8Array, pixelCount: number): void {
    const values: number[] = [];
    for (let pixel = 0; pixel < pixelCount; pixel += 1) {
      const offset = pixel * 4;
      for (let channel = 0; channel < 4; channel += 1) {
        values.length = 0;
        for (let frameIndex = 0; frameIndex < samples.length; frameIndex += 1) {
          values.push(samples[frameIndex][offset + channel]);
        }
        WorkflowExecutionService.insertionSort(values);
        output[offset + channel] = WorkflowExecutionService.median(values);
      }
    }
  }

  private static async mergeHdrStriped(
    context: common.Context,
    envelope: WorkflowExecutionEnvelope,
    stores: RawRasterStore[],
    referenceIndex: number,
    prepared: PreparedRaster,
    referenceMean: number,
    deghost: number,
    radiancePath: string,
    deghostMapRawOutput: string,
    state: EngineCheckpointState
  ): Promise<number> {
    const width = stores[0].width;
    const height = stores[0].height;
    const plan = planWorkflowStripe(width, height, 44);
    const stripeCount = Math.ceil(height / plan.rows);
    let logLuminanceSum = 0;
    let target: fileIo.File | undefined = undefined;
    let deghostTarget: fileIo.File | undefined = undefined;
    try {
      target = fileIo.openSync(
        radiancePath, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      deghostTarget = fileIo.openSync(
        deghostMapRawOutput, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      let completedStripes = 0;
      for (let startRow = 0; startRow < height; startRow += plan.rows) {
        const rowCount = Math.min(plan.rows, height - startRow);
        const pixelCount = width * rowCount;
        const accumR = new Float32Array(pixelCount);
        const accumG = new Float32Array(pixelCount);
        const accumB = new Float32Array(pixelCount);
        const accumWeight = new Float32Array(pixelCount);
        const suppressionEvidence = new Float32Array(pixelCount);
        const reference = WorkflowExecutionService.readRawRows(stores[referenceIndex], startRow, rowCount);
        for (let frameIndex = 0; frameIndex < stores.length; frameIndex += 1) {
          const frame = frameIndex === referenceIndex
            ? reference
            : WorkflowExecutionService.readRawRows(stores[frameIndex], startRow, rowCount);
          const exposureScale = Math.max(0.08, prepared.thumbnails[frameIndex].mean / referenceMean);
          for (let pixel = 0; pixel < pixelCount; pixel += 1) {
            const offset = pixel * 4;
            const r = frame[offset] / 255;
            const g = frame[offset + 1] / 255;
            const b = frame[offset + 2] / 255;
            const luma = 0.2126 * r + 0.7152 * g + 0.0722 * b;
            const centered = luma - 0.5;
            let weight = Math.exp(-(centered * centered) / 0.08) + 0.001;
            if (frameIndex !== referenceIndex) {
              const referenceLuma = WorkflowExecutionService.luma(
                reference[offset], reference[offset + 1], reference[offset + 2]
              ) / 255;
              const difference = Math.abs(referenceLuma - luma);
              const remainingWeight = 1 / (1 + difference * difference * 24 * deghost);
              weight *= remainingWeight;
              suppressionEvidence[pixel] = Math.max(suppressionEvidence[pixel], 1 - remainingWeight);
            }
            accumR[pixel] += WorkflowExecutionService.srgbToLinear(r) / exposureScale * weight;
            accumG[pixel] += WorkflowExecutionService.srgbToLinear(g) / exposureScale * weight;
            accumB[pixel] += WorkflowExecutionService.srgbToLinear(b) / exposureScale * weight;
            accumWeight[pixel] += weight;
          }
          await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
        }
        const radiance = new Float32Array(pixelCount * 3);
        for (let pixel = 0; pixel < pixelCount; pixel += 1) {
          const weight = Math.max(0.0001, accumWeight[pixel]);
          const targetOffset = pixel * 3;
          const r = accumR[pixel] / weight;
          const g = accumG[pixel] / weight;
          const b = accumB[pixel] / weight;
          radiance[targetOffset] = r;
          radiance[targetOffset + 1] = g;
          radiance[targetOffset + 2] = b;
          logLuminanceSum += Math.log(0.0001 + 0.2126 * r + 0.7152 * g + 0.0722 * b);
        }
        WorkflowExecutionService.writeAllBytes(target.fd, new Uint8Array(radiance.buffer));
        WorkflowExecutionService.writeAllBytes(
          deghostTarget.fd, WorkflowExecutionService.deghostDiagnosticStripe(suppressionEvidence)
        );
        completedStripes += 1;
        await WorkflowExecutionService.report(
          context, envelope, 'merge', completedStripes, stripeCount,
          `已融合 ${completedStripes} / ${stripeCount} 个 HDR 条带`,
          WorkflowExecutionService.assetIds(envelope), [], state
        );
      }
      fileIo.fsyncSync(target.fd);
      fileIo.closeSync(target);
      target = undefined;
      fileIo.fsyncSync(deghostTarget.fd);
      fileIo.closeSync(deghostTarget);
      deghostTarget = undefined;
      const expectedBytes = width * height * 3 * 4;
      if (fileIo.statSync(radiancePath).size !== expectedBytes) {
        throw new WorkflowExecutionError('SCRATCH_WRITE_FAILED', 'HDR 浮点合成条带写入不完整', true);
      }
      WorkflowExecutionService.assertRawSize(deghostMapRawOutput, width, height, 4);
      return Math.exp(logLuminanceSum / Math.max(1, width * height));
    } finally {
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
        } catch (_error) {
        }
      }
      if (deghostTarget !== undefined) {
        try {
          fileIo.closeSync(deghostTarget);
        } catch (_error) {
        }
      }
    }
  }

  /**
   * Mertens 风格的自然曝光融合：直接在共同裁切域中按适曝度、色彩信息和运动一致性加权，
   * 不先求场景辐照度，也不会把显示成片伪装成 32F HDR。输出仍是有界内存 RGBA 条带。
   */
  private static async mergeNaturalExposureFusionStriped(
    context: common.Context,
    envelope: WorkflowExecutionEnvelope,
    stores: RawRasterStore[],
    referenceIndex: number,
    deghost: number,
    naturalness: number,
    rawOutput: string,
    deghostMapRawOutput: string,
    state: EngineCheckpointState
  ): Promise<void> {
    const width = stores[0].width;
    const height = stores[0].height;
    const plan = planWorkflowStripe(width, height, 36);
    const stripeCount = Math.ceil(height / plan.rows);
    let target: fileIo.File | undefined = undefined;
    let deghostTarget: fileIo.File | undefined = undefined;
    try {
      target = fileIo.openSync(
        rawOutput, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      deghostTarget = fileIo.openSync(
        deghostMapRawOutput, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      let completedStripes = 0;
      for (let startRow = 0; startRow < height; startRow += plan.rows) {
        const rowCount = Math.min(plan.rows, height - startRow);
        const pixelCount = width * rowCount;
        const accumR = new Float32Array(pixelCount);
        const accumG = new Float32Array(pixelCount);
        const accumB = new Float32Array(pixelCount);
        const accumWeight = new Float32Array(pixelCount);
        const suppressionEvidence = new Float32Array(pixelCount);
        const reference = WorkflowExecutionService.readRawRows(stores[referenceIndex], startRow, rowCount);
        for (let frameIndex = 0; frameIndex < stores.length; frameIndex += 1) {
          const frame = frameIndex === referenceIndex
            ? reference
            : WorkflowExecutionService.readRawRows(stores[frameIndex], startRow, rowCount);
          for (let pixel = 0; pixel < pixelCount; pixel += 1) {
            const offset = pixel * 4;
            if (frame[offset + 3] === 0) {
              continue;
            }
            const r = frame[offset] / 255;
            const g = frame[offset + 1] / 255;
            const b = frame[offset + 2] / 255;
            const luma = 0.2126 * r + 0.7152 * g + 0.0722 * b;
            const centered = luma - 0.5;
            const wellExposed = Math.exp(-(centered * centered) / 0.08) + 0.002;
            const mean = (r + g + b) / 3;
            const saturation = Math.sqrt(
              ((r - mean) * (r - mean) + (g - mean) * (g - mean) + (b - mean) * (b - mean)) / 3
            );
            let weight = wellExposed * (0.3 + Math.min(1, saturation * 4));
            if (frameIndex === referenceIndex) {
              // 自然度越高，越多保留参考帧的中间调和局部反差；0 仍是完整多帧融合。
              weight *= 1 + Math.max(0, Math.min(1, naturalness)) * 1.5;
            }
            if (frameIndex !== referenceIndex) {
              const referenceLuma = WorkflowExecutionService.luma(
                reference[offset], reference[offset + 1], reference[offset + 2]
              ) / 255;
              const difference = Math.abs(referenceLuma - luma);
              const remainingWeight = 1 / (1 + difference * difference * 24 * deghost);
              weight *= remainingWeight;
              suppressionEvidence[pixel] = Math.max(suppressionEvidence[pixel], 1 - remainingWeight);
            }
            accumR[pixel] += WorkflowExecutionService.srgbToLinear(r) * weight;
            accumG[pixel] += WorkflowExecutionService.srgbToLinear(g) * weight;
            accumB[pixel] += WorkflowExecutionService.srgbToLinear(b) * weight;
            accumWeight[pixel] += weight;
          }
          await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
        }
        const output = new Uint8Array(pixelCount * 4);
        for (let pixel = 0; pixel < pixelCount; pixel += 1) {
          const weight = Math.max(0.0001, accumWeight[pixel]);
          const offset = pixel * 4;
          output[offset] = WorkflowExecutionService.byte(
            WorkflowExecutionService.linearToSrgb(accumR[pixel] / weight) * 255
          );
          output[offset + 1] = WorkflowExecutionService.byte(
            WorkflowExecutionService.linearToSrgb(accumG[pixel] / weight) * 255
          );
          output[offset + 2] = WorkflowExecutionService.byte(
            WorkflowExecutionService.linearToSrgb(accumB[pixel] / weight) * 255
          );
          output[offset + 3] = accumWeight[pixel] > 0 ? 255 : 0;
        }
        WorkflowExecutionService.writeAllBytes(target.fd, output);
        WorkflowExecutionService.writeAllBytes(
          deghostTarget.fd, WorkflowExecutionService.deghostDiagnosticStripe(suppressionEvidence)
        );
        completedStripes += 1;
        await WorkflowExecutionService.report(
          context, envelope, 'merge', completedStripes, stripeCount,
          `已完成 ${completedStripes} / ${stripeCount} 个自然曝光融合条带`,
          WorkflowExecutionService.assetIds(envelope), [], state
        );
      }
      fileIo.fsyncSync(target.fd);
      fileIo.closeSync(target);
      target = undefined;
      fileIo.fsyncSync(deghostTarget.fd);
      fileIo.closeSync(deghostTarget);
      deghostTarget = undefined;
      WorkflowExecutionService.assertRawSize(rawOutput, width, height, 4);
      WorkflowExecutionService.assertRawSize(deghostMapRawOutput, width, height, 4);
    } finally {
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
        } catch (_error) {
        }
      }
      if (deghostTarget !== undefined) {
        try {
          fileIo.closeSync(deghostTarget);
        } catch (_error) {
        }
      }
    }
  }

  /** 红—黄透明热图准确表达当前去重影权重实际压低的区域。 */
  private static deghostDiagnosticStripe(suppression: Float32Array): Uint8Array {
    const output = new Uint8Array(suppression.length * 4);
    for (let pixel = 0; pixel < suppression.length; pixel += 1) {
      const evidence = Math.max(0, Math.min(1, suppression[pixel]));
      const offset = pixel * 4;
      output[offset] = 255;
      output[offset + 1] = WorkflowExecutionService.byte((1 - evidence) * 196);
      output[offset + 2] = 0;
      output[offset + 3] = WorkflowExecutionService.byte(evidence * 230);
    }
    return output;
  }

  /** 把内部逐行 RGB Float32 辐照度写成标准 PFM；负比例声明小端，像素行按规范自下而上。 */
  private static writePfm32FromRaw(rawPath: string, outputPath: string, width: number, height: number): void {
    const header = new util.TextEncoder('utf-8').encodeInto(`PF\n${width} ${height}\n-1.0\n`);
    const temporaryPath = `${outputPath}.tmp-${util.generateRandomUUID()}`;
    let target: fileIo.File | undefined = undefined;
    try {
      target = fileIo.openSync(
        temporaryPath, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      WorkflowExecutionService.writeAllBytes(target.fd, header);
      const rowBytes = width * 3 * 4;
      for (let row = height - 1; row >= 0; row -= 1) {
        WorkflowExecutionService.writeAllBytes(
          target.fd, WorkflowExecutionService.readExactBytes(rawPath, row * rowBytes, rowBytes)
        );
      }
      fileIo.fsyncSync(target.fd);
      fileIo.closeSync(target);
      target = undefined;
      fileIo.moveFileSync(temporaryPath, outputPath, 0);
      const expected = header.byteLength + width * height * 3 * 4;
      if (!fileIo.accessSync(outputPath) || fileIo.statSync(outputPath).size !== expected) {
        throw new Error('PFM 文件长度校验失败');
      }
    } catch (error) {
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
        } catch (_closeError) {
        }
      }
      if (fileIo.accessSync(temporaryPath)) {
        try {
          fileIo.unlinkSync(temporaryPath);
        } catch (_cleanupError) {
        }
      }
      throw new WorkflowExecutionError(
        'HDR_RADIANCE_WRITE_FAILED', `无法写入 32F HDR 合成缓存：${(error as Error).message}`, true
      );
    }
  }

  private static async toneMapHdrStriped(
    context: common.Context,
    envelope: WorkflowExecutionEnvelope,
    radiancePath: string,
    rawOutput: string,
    width: number,
    height: number,
    logAverage: number,
    compression: number,
    state: EngineCheckpointState
  ): Promise<void> {
    const plan = planWorkflowStripe(width, height, 20);
    const stripeCount = Math.ceil(height / plan.rows);
    const key = 0.18 + (1 - compression) * 0.18;
    const shoulder = 0.8 + compression * 3.2;
    const scale = key / Math.max(0.0001, logAverage);
    let target: fileIo.File | undefined = undefined;
    try {
      target = fileIo.openSync(
        rawOutput, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      let completedStripes = 0;
      for (let startRow = 0; startRow < height; startRow += plan.rows) {
        const rowCount = Math.min(plan.rows, height - startRow);
        const pixelCount = width * rowCount;
        const sourceBytes = WorkflowExecutionService.readExactBytes(
          radiancePath, startRow * width * 3 * 4, pixelCount * 3 * 4
        );
        const radiance = new Float32Array(
          sourceBytes.buffer, sourceBytes.byteOffset, sourceBytes.byteLength / 4
        );
        const output = new Uint8Array(pixelCount * 4);
        for (let pixel = 0; pixel < pixelCount; pixel += 1) {
          const sourceOffset = pixel * 3;
          const r = radiance[sourceOffset] * scale;
          const g = radiance[sourceOffset + 1] * scale;
          const b = radiance[sourceOffset + 2] * scale;
          const targetOffset = pixel * 4;
          output[targetOffset] = WorkflowExecutionService.byte(
            WorkflowExecutionService.linearToSrgb(r / (1 + r * shoulder)) * 255
          );
          output[targetOffset + 1] = WorkflowExecutionService.byte(
            WorkflowExecutionService.linearToSrgb(g / (1 + g * shoulder)) * 255
          );
          output[targetOffset + 2] = WorkflowExecutionService.byte(
            WorkflowExecutionService.linearToSrgb(b / (1 + b * shoulder)) * 255
          );
          output[targetOffset + 3] = 255;
        }
        WorkflowExecutionService.writeAllBytes(target.fd, output);
        completedStripes += 1;
        await WorkflowExecutionService.report(
          context, envelope, 'tone-map', completedStripes, stripeCount,
          `已映射 ${completedStripes} / ${stripeCount} 个 HDR 条带`,
          WorkflowExecutionService.assetIds(envelope), [], state
        );
      }
      fileIo.fsyncSync(target.fd);
      fileIo.closeSync(target);
      target = undefined;
      WorkflowExecutionService.assertRawSize(rawOutput, width, height, 4);
    } finally {
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
        } catch (_error) {
        }
      }
    }
  }

  private static async focusStackStriped(
    context: common.Context,
    envelope: WorkflowExecutionEnvelope,
    stores: RawRasterStore[],
    rawOutput: string,
    focusMapRawOutput: string,
    smoothing: number,
    state: EngineCheckpointState
  ): Promise<void> {
    const width = stores[0].width;
    const height = stores[0].height;
    const plan = planWorkflowStripe(width, height, 34);
    const stripeCount = Math.ceil(height / plan.rows);
    const transitionWidth = 0.04 + smoothing * 0.5;
    let target: fileIo.File | undefined = undefined;
    let focusTarget: fileIo.File | undefined = undefined;
    try {
      target = fileIo.openSync(
        rawOutput, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      focusTarget = fileIo.openSync(
        focusMapRawOutput, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      let completedStripes = 0;
      for (let startRow = 0; startRow < height; startRow += plan.rows) {
        const rowCount = Math.min(plan.rows, height - startRow);
        const pixelCount = width * rowCount;
        const bestScore = new Float32Array(pixelCount);
        const secondScore = new Float32Array(pixelCount);
        const bestPixels = new Uint8Array(pixelCount * 4);
        const secondPixels = new Uint8Array(pixelCount * 4);
        const bestSourceIndex = new Uint16Array(pixelCount);
        const haloStart = Math.max(0, startRow - 1);
        const haloEnd = Math.min(height, startRow + rowCount + 1);
        const haloRows = haloEnd - haloStart;
        for (let frameIndex = 0; frameIndex < stores.length; frameIndex += 1) {
          const frame = WorkflowExecutionService.readRawRows(stores[frameIndex], haloStart, haloRows);
          for (let localY = 0; localY < rowCount; localY += 1) {
            const haloY = startRow + localY - haloStart;
            for (let x = 0; x < width; x += 1) {
              const pixel = localY * width + x;
              const sourceOffset = (haloY * width + x) * 4;
              const targetOffset = pixel * 4;
              const score = WorkflowExecutionService.alignedFocusScore(frame, width, haloRows, x, haloY);
              if (score > bestScore[pixel]) {
                secondScore[pixel] = bestScore[pixel];
                secondPixels[targetOffset] = bestPixels[targetOffset];
                secondPixels[targetOffset + 1] = bestPixels[targetOffset + 1];
                secondPixels[targetOffset + 2] = bestPixels[targetOffset + 2];
                secondPixels[targetOffset + 3] = bestPixels[targetOffset + 3];
                bestScore[pixel] = score;
                bestSourceIndex[pixel] = frameIndex;
                bestPixels[targetOffset] = frame[sourceOffset];
                bestPixels[targetOffset + 1] = frame[sourceOffset + 1];
                bestPixels[targetOffset + 2] = frame[sourceOffset + 2];
                bestPixels[targetOffset + 3] = frame[sourceOffset + 3];
              } else if (score > secondScore[pixel]) {
                secondScore[pixel] = score;
                secondPixels[targetOffset] = frame[sourceOffset];
                secondPixels[targetOffset + 1] = frame[sourceOffset + 1];
                secondPixels[targetOffset + 2] = frame[sourceOffset + 2];
                secondPixels[targetOffset + 3] = frame[sourceOffset + 3];
              }
            }
          }
          await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
        }
        const output = new Uint8Array(pixelCount * 4);
        const focusMap = new Uint8Array(pixelCount * 4);
        for (let pixel = 0; pixel < pixelCount; pixel += 1) {
          const best = bestScore[pixel];
          const second = secondScore[pixel];
          const confidence = best <= 0 ? 1 : Math.max(0, Math.min(1, (best - second) / best));
          const bestWeight = second <= 0 ? 1 : 0.5 + 0.5 * Math.min(1, confidence / transitionWidth);
          const offset = pixel * 4;
          for (let channel = 0; channel < 4; channel += 1) {
            output[offset + channel] = WorkflowExecutionService.byte(
              bestPixels[offset + channel] * bestWeight + secondPixels[offset + channel] * (1 - bestWeight)
            );
          }
          const mapOffset = pixel * 4;
          const sourceIndex = bestSourceIndex[pixel];
          const hue = stores.length <= 1 ? 0 : sourceIndex / Math.max(1, stores.length - 1);
          const color = WorkflowExecutionService.focusSourceColor(hue);
          focusMap[mapOffset] = color[0];
          focusMap[mapOffset + 1] = color[1];
          focusMap[mapOffset + 2] = color[2];
          focusMap[mapOffset + 3] = bestPixels[mapOffset + 3] === 0 ? 0 : 255;
        }
        WorkflowExecutionService.normalizeAlphaStripe(output);
        WorkflowExecutionService.writeAllBytes(target.fd, output);
        WorkflowExecutionService.writeAllBytes(focusTarget.fd, focusMap);
        completedStripes += 1;
        await WorkflowExecutionService.report(
          context, envelope, 'focus-map', completedStripes, stripeCount,
          `已计算并融合 ${completedStripes} / ${stripeCount} 个景深条带`,
          WorkflowExecutionService.assetIds(envelope), [], state
        );
      }
      fileIo.fsyncSync(target.fd);
      fileIo.closeSync(target);
      target = undefined;
      fileIo.fsyncSync(focusTarget.fd);
      fileIo.closeSync(focusTarget);
      focusTarget = undefined;
      WorkflowExecutionService.assertRawSize(rawOutput, width, height, 4);
      WorkflowExecutionService.assertRawSize(focusMapRawOutput, width, height, 4);
    } finally {
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
        } catch (_error) {
        }
      }
      if (focusTarget !== undefined) {
        try {
          fileIo.closeSync(focusTarget);
        } catch (_error) {
        }
      }
    }
  }

  /** 以蓝—青—黄—红编码胜出来源帧位置；它是诊断图，不是可编辑来源刷。 */
  private static focusSourceColor(position: number): number[] {
    const clamped = Math.max(0, Math.min(1, position));
    if (clamped < 1 / 3) {
      const local = clamped * 3;
      return [0, WorkflowExecutionService.byte(local * 255), 255];
    }
    if (clamped < 2 / 3) {
      const local = (clamped - 1 / 3) * 3;
      return [WorkflowExecutionService.byte(local * 255), 255, WorkflowExecutionService.byte((1 - local) * 255)];
    }
    const local = (clamped - 2 / 3) * 3;
    return [255, WorkflowExecutionService.byte((1 - local) * 255), 0];
  }

  private static alignedFocusScore(
    pixels: Uint8Array,
    width: number,
    height: number,
    x: number,
    y: number
  ): number {
    const left = WorkflowExecutionService.alignedLuma(pixels, width, height, Math.max(0, x - 1), y);
    const right = WorkflowExecutionService.alignedLuma(pixels, width, height, Math.min(width - 1, x + 1), y);
    const up = WorkflowExecutionService.alignedLuma(pixels, width, height, x, Math.max(0, y - 1));
    const down = WorkflowExecutionService.alignedLuma(pixels, width, height, x, Math.min(height - 1, y + 1));
    const center = WorkflowExecutionService.alignedLuma(pixels, width, height, x, y);
    return Math.abs(right - left) + Math.abs(down - up) +
      Math.abs(4 * center - left - right - up - down) * 1.5 + 0.0001;
  }

  private static alignedLuma(
    pixels: Uint8Array,
    width: number,
    height: number,
    x: number,
    y: number
  ): number {
    const clampedX = Math.max(0, Math.min(width - 1, x));
    const clampedY = Math.max(0, Math.min(height - 1, y));
    const offset = (clampedY * width + clampedX) * 4;
    return WorkflowExecutionService.luma(pixels[offset], pixels[offset + 1], pixels[offset + 2]);
  }

  private static normalizeAlphaStripe(pixels: Uint8Array): void {
    for (let offset = 0; offset < pixels.length; offset += 4) {
      const alpha = pixels[offset + 3];
      if (alpha === 0 || alpha === 255) {
        continue;
      }
      const scale = 255 / alpha;
      pixels[offset] = WorkflowExecutionService.byte(pixels[offset] * scale);
      pixels[offset + 1] = WorkflowExecutionService.byte(pixels[offset + 1] * scale);
      pixels[offset + 2] = WorkflowExecutionService.byte(pixels[offset + 2] * scale);
      pixels[offset + 3] = 255;
    }
  }

  private static async writeStripedPng(
    context: common.Context,
    envelope: WorkflowExecutionEnvelope,
    rawPath: string,
    outputPath: string,
    width: number,
    height: number,
    state: EngineCheckpointState
  ): Promise<void> {
    try {
      await WorkflowStripedPngEncoder.encode(
        rawPath,
        outputPath,
        width,
        height,
        (): void => WorkflowExecutionService.assertJobRunning(context, envelope.job.jobId),
        undefined
      );
      const outputProfile = ImageColorProfileService.requireProfile(envelope.task.parameters.outputColorProfile);
      await ImageColorProfileService.convertWorkflowPngInPlace(
        outputPath, outputProfile, width, height
      );
    } catch (error) {
      if ((error as WorkflowExecutionError).code !== undefined) {
        throw error as WorkflowExecutionError;
      }
      throw new WorkflowExecutionError(
        'OUTPUT_ENCODE_FAILED',
        `条带 PNG 写入失败：${(error as Error).message}`,
        true
      );
    }
    await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
  }

  private static assertJobRunning(context: common.Context, jobId: string): void {
    const job = WorkflowJobService.loadJob(context, jobId);
    if (job === undefined || job.status !== 'running') {
      throw new WorkflowExecutionError(
        job === undefined ? 'JOB_STATE_MISSING' : 'JOB_STOP_REQUESTED',
        job === undefined ? '处理作业状态文件不存在' : '处理作业正在停止',
        job !== undefined
      );
    }
  }

  private static assertStripedDecodeBudget(width: number, height: number, label: string): void {
    WorkflowExecutionService.assertWorkingBytes(estimateStripedDecodePeakBytes(width, height), `${label}条带解码`);
  }

  private static scratchPath(state: EngineCheckpointState, label: string, extension: string): string {
    return `${state.outputDirectory}/.${label}-${util.generateRandomUUID()}.${extension}`;
  }

  private static readRawRows(store: RawRasterStore, startRow: number, rowCount: number): Uint8Array {
    if (startRow < 0 || rowCount <= 0 || startRow + rowCount > store.height) {
      throw new WorkflowExecutionError('SCRATCH_READ_FAILED', '请求的原始条带超出边界', false);
    }
    return WorkflowExecutionService.readExactBytes(
      store.path,
      startRow * store.width * 4,
      rowCount * store.width * 4
    );
  }

  private static readExactBytes(path: string, position: number, length: number): Uint8Array {
    let source: fileIo.File | undefined = undefined;
    try {
      source = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      fileIo.lseek(source.fd, position, fileIo.WhenceType.SEEK_SET);
      const output = new Uint8Array(length);
      let completed = 0;
      while (completed < length) {
        const buffer = new ArrayBuffer(length - completed);
        const read = fileIo.readSync(source.fd, buffer, { offset: 0, length: buffer.byteLength });
        if (read <= 0) {
          throw new WorkflowExecutionError('SCRATCH_READ_FAILED', '原始条带文件提前结束', true);
        }
        output.set(new Uint8Array(buffer, 0, read), completed);
        completed += read;
      }
      return output;
    } catch (error) {
      if ((error as WorkflowExecutionError).code !== undefined) {
        throw error as WorkflowExecutionError;
      }
      throw new WorkflowExecutionError(
        'SCRATCH_READ_FAILED', `无法读取原始条带：${(error as Error).message}`, true
      );
    } finally {
      if (source !== undefined) {
        try {
          fileIo.closeSync(source);
        } catch (_error) {
        }
      }
    }
  }

  private static writeAllBytes(fd: number, bytes: Uint8Array): void {
    let completed = 0;
    while (completed < bytes.length) {
      const remaining = bytes.subarray(completed);
      const buffer = remaining.byteOffset === 0 && remaining.byteLength === remaining.buffer.byteLength
        ? remaining.buffer
        : remaining.buffer.slice(remaining.byteOffset, remaining.byteOffset + remaining.byteLength);
      const written = fileIo.writeSync(fd, buffer);
      if (written <= 0) {
        throw new WorkflowExecutionError('SCRATCH_WRITE_FAILED', '原始条带写入中断', true);
      }
      completed += written;
    }
  }

  private static assertRawSize(path: string, width: number, height: number, bytesPerPixel: number): void {
    const expected = width * height * bytesPerPixel;
    if (!fileIo.accessSync(path) || fileIo.statSync(path).size !== expected) {
      throw new WorkflowExecutionError('SCRATCH_WRITE_FAILED', '原始条带输出长度不完整', true);
    }
  }

  private static removeScratchFiles(paths: string[]): void {
    for (let index = 0; index < paths.length; index += 1) {
      try {
        if (fileIo.accessSync(paths[index])) {
          fileIo.unlinkSync(paths[index]);
        }
      } catch (_error) {
      }
    }
  }

  private static async stackStreaming(context: common.Context, envelope: WorkflowExecutionEnvelope,
    prepared: PreparedRaster, offsets: TranslationOffset[], crop: CropRect, state: EngineCheckpointState,
    method: StackBlendMethod): Promise<Uint8Array> {
    const pixelCount = crop.width * crop.height;
    const output = new Uint8Array(pixelCount * 4);
    const sampleCounts = new Uint16Array(pixelCount);
    let sums: Float32Array | undefined = undefined;
    if (method === 'average') {
      WorkflowExecutionService.assertWorkingBytes(
        pixelCount * 26 + WorkflowExecutionService.thumbnailBytes(prepared), '平均堆栈'
      );
      sums = new Float32Array(pixelCount * 4);
    } else {
      WorkflowExecutionService.assertWorkingBytes(
        pixelCount * 12 + WorkflowExecutionService.thumbnailBytes(prepared), '最大值或最小值堆栈'
      );
      if (method === 'minimum') {
        output.fill(255);
      }
    }
    for (let frameIndex = 0; frameIndex < prepared.descriptors.length; frameIndex += 1) {
      await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
      const descriptor = prepared.descriptors[frameIndex];
      const frame = await WorkflowExecutionService.decodeRaster(descriptor, descriptor.width, descriptor.height);
      const offset = offsets[frameIndex];
      const affine = WorkflowExecutionService.alignmentAffine(descriptor, offset);
      const sample = new Float32Array(4);
      for (let y = 0; y < crop.height; y += 1) {
        const referenceY = y + crop.y;
        for (let x = 0; x < crop.width; x += 1) {
          const referenceX = x + crop.x;
          const sourceX = affine.a * referenceX + affine.b * referenceY + affine.tx;
          const sourceY = affine.c * referenceX + affine.d * referenceY + affine.ty;
          if (!WorkflowExecutionService.sampleRgbaBilinear(
            frame.pixels, frame.width, frame.height, sourceX, sourceY, sample
          )) {
            continue;
          }
          const targetPixel = y * crop.width + x;
          const targetIndex = targetPixel * 4;
          if (sums !== undefined) {
            sums[targetIndex] += sample[0];
            sums[targetIndex + 1] += sample[1];
            sums[targetIndex + 2] += sample[2];
            sums[targetIndex + 3] += sample[3];
          } else if (sampleCounts[targetPixel] === 0) {
            output[targetIndex] = WorkflowExecutionService.byte(sample[0]);
            output[targetIndex + 1] = WorkflowExecutionService.byte(sample[1]);
            output[targetIndex + 2] = WorkflowExecutionService.byte(sample[2]);
            output[targetIndex + 3] = WorkflowExecutionService.byte(sample[3]);
          } else if (method === 'maximum') {
            output[targetIndex] = WorkflowExecutionService.byte(Math.max(output[targetIndex], sample[0]));
            output[targetIndex + 1] = WorkflowExecutionService.byte(Math.max(output[targetIndex + 1], sample[1]));
            output[targetIndex + 2] = WorkflowExecutionService.byte(Math.max(output[targetIndex + 2], sample[2]));
            output[targetIndex + 3] = WorkflowExecutionService.byte(Math.max(output[targetIndex + 3], sample[3]));
          } else {
            output[targetIndex] = WorkflowExecutionService.byte(Math.min(output[targetIndex], sample[0]));
            output[targetIndex + 1] = WorkflowExecutionService.byte(Math.min(output[targetIndex + 1], sample[1]));
            output[targetIndex + 2] = WorkflowExecutionService.byte(Math.min(output[targetIndex + 2], sample[2]));
            output[targetIndex + 3] = WorkflowExecutionService.byte(Math.min(output[targetIndex + 3], sample[3]));
          }
          sampleCounts[targetPixel] += 1;
        }
        if (y % ROWS_PER_YIELD === 0) {
          await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
        }
      }
      await WorkflowExecutionService.report(
        context, envelope, 'accumulate', frameIndex + 1, prepared.descriptors.length,
        `已计算 ${frameIndex + 1} / ${prepared.descriptors.length} 张堆栈素材`,
        WorkflowExecutionService.firstAssetIds(envelope, frameIndex + 1), [], state
      );
    }
    if (sums !== undefined) {
      for (let y = 0; y < crop.height; y += 1) {
        for (let x = 0; x < crop.width; x += 1) {
          const pixelIndex = y * crop.width + x;
          const count = Math.max(1, sampleCounts[pixelIndex]);
          const targetIndex = pixelIndex * 4;
          output[targetIndex] = WorkflowExecutionService.byte(sums[targetIndex] / count);
          output[targetIndex + 1] = WorkflowExecutionService.byte(sums[targetIndex + 1] / count);
          output[targetIndex + 2] = WorkflowExecutionService.byte(sums[targetIndex + 2] / count);
          output[targetIndex + 3] = WorkflowExecutionService.byte(sums[targetIndex + 3] / count);
        }
        if (y % ROWS_PER_YIELD === 0) {
          await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
        }
      }
    }
    return output;
  }

  private static async stackMedian(context: common.Context, envelope: WorkflowExecutionEnvelope,
    prepared: PreparedRaster, offsets: TranslationOffset[], crop: CropRect,
    state: EngineCheckpointState): Promise<Uint8Array> {
    const fullPixelCount = prepared.descriptors[0].width * prepared.descriptors[0].height;
    const requiredBytes = fullPixelCount * prepared.descriptors.length * 4 + crop.width * crop.height * 4 +
      WorkflowExecutionService.thumbnailBytes(prepared);
    WorkflowExecutionService.assertWorkingBytes(requiredBytes, '中值堆栈');
    const frames: RasterFrame[] = [];
    for (let index = 0; index < prepared.descriptors.length; index += 1) {
      await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
      const descriptor = prepared.descriptors[index];
      frames.push(await WorkflowExecutionService.decodeRaster(descriptor, descriptor.width, descriptor.height));
      await WorkflowExecutionService.report(
        context, envelope, 'accumulate', index + 1, prepared.descriptors.length,
        `已载入 ${index + 1} / ${prepared.descriptors.length} 张中值样本`,
        WorkflowExecutionService.firstAssetIds(envelope, index + 1), [], state
      );
    }
    const output = new Uint8Array(crop.width * crop.height * 4);
    const valuesR: number[] = [];
    const valuesG: number[] = [];
    const valuesB: number[] = [];
    const valuesA: number[] = [];
    const sample = new Float32Array(4);
    const affines: AlignmentAffine[] = [];
    for (let index = 0; index < prepared.descriptors.length; index += 1) {
      affines.push(WorkflowExecutionService.alignmentAffine(prepared.descriptors[index], offsets[index]));
    }
    for (let y = 0; y < crop.height; y += 1) {
      for (let x = 0; x < crop.width; x += 1) {
        valuesR.length = 0;
        valuesG.length = 0;
        valuesB.length = 0;
        valuesA.length = 0;
        for (let frameIndex = 0; frameIndex < frames.length; frameIndex += 1) {
          const frame = frames[frameIndex];
          const affine = affines[frameIndex];
          const referenceX = x + crop.x;
          const referenceY = y + crop.y;
          const sourceX = affine.a * referenceX + affine.b * referenceY + affine.tx;
          const sourceY = affine.c * referenceX + affine.d * referenceY + affine.ty;
          if (!WorkflowExecutionService.sampleRgbaBilinear(
            frame.pixels, frame.width, frame.height, sourceX, sourceY, sample
          )) {
            continue;
          }
          valuesR.push(sample[0]);
          valuesG.push(sample[1]);
          valuesB.push(sample[2]);
          valuesA.push(sample[3]);
        }
        WorkflowExecutionService.insertionSort(valuesR);
        WorkflowExecutionService.insertionSort(valuesG);
        WorkflowExecutionService.insertionSort(valuesB);
        WorkflowExecutionService.insertionSort(valuesA);
        const targetIndex = (y * crop.width + x) * 4;
        output[targetIndex] = WorkflowExecutionService.median(valuesR);
        output[targetIndex + 1] = WorkflowExecutionService.median(valuesG);
        output[targetIndex + 2] = WorkflowExecutionService.median(valuesB);
        output[targetIndex + 3] = WorkflowExecutionService.median(valuesA);
      }
      if (y % ROWS_PER_YIELD === 0) {
        await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
      }
    }
    return output;
  }

  private static async normalizeStackAlpha(context: common.Context, jobId: string,
    pixels: Uint8Array, width: number, height: number, outputDirectory: string): Promise<void> {
    for (let y = 0; y < height; y += 1) {
      for (let x = 0; x < width; x += 1) {
        const index = (y * width + x) * 4;
        const alpha = pixels[index + 3];
        if (alpha === 0 || alpha === 255) {
          continue;
        }
        const scale = 255 / alpha;
        pixels[index] = WorkflowExecutionService.byte(pixels[index] * scale);
        pixels[index + 1] = WorkflowExecutionService.byte(pixels[index + 1] * scale);
        pixels[index + 2] = WorkflowExecutionService.byte(pixels[index + 2] * scale);
        pixels[index + 3] = 255;
      }
      if (y % ROWS_PER_YIELD === 0) {
        await WorkflowExecutionService.cooperate(context, jobId, outputDirectory);
      }
    }
  }

  private static async accumulateHdrFrame(context: common.Context, jobId: string, frame: RasterFrame,
    referenceFrame: RasterFrame | undefined, offset: TranslationOffset, referenceOffset: TranslationOffset,
    crop: CropRect, exposureScale: number, deghost: number, accumR: Float32Array,
    accumG: Float32Array, accumB: Float32Array, accumWeight: Float32Array,
    outputDirectory: string): Promise<void> {
    const sample = new Float32Array(4);
    const referenceSample = new Float32Array(4);
    const affine = WorkflowExecutionService.alignmentAffineForSize(frame.width, frame.height, offset);
    const referenceAffine = referenceFrame === undefined
      ? undefined
      : WorkflowExecutionService.alignmentAffineForSize(
        referenceFrame.width, referenceFrame.height, referenceOffset
      );
    for (let y = 0; y < crop.height; y += 1) {
      const referenceY = y + crop.y;
      for (let x = 0; x < crop.width; x += 1) {
        const referenceX = x + crop.x;
        const sourceX = affine.a * referenceX + affine.b * referenceY + affine.tx;
        const sourceY = affine.c * referenceX + affine.d * referenceY + affine.ty;
        if (!WorkflowExecutionService.sampleRgbaBilinear(
          frame.pixels, frame.width, frame.height, sourceX, sourceY, sample
        )) {
          continue;
        }
        const r = sample[0] / 255;
        const g = sample[1] / 255;
        const b = sample[2] / 255;
        const luma = (0.2126 * r + 0.7152 * g + 0.0722 * b);
        const centered = luma - 0.5;
        let weight = Math.exp(-(centered * centered) / 0.08) + 0.001;
        if (referenceFrame !== undefined && referenceAffine !== undefined &&
          referenceFrame.assetId !== frame.assetId) {
          const referenceSourceX = referenceAffine.a * referenceX + referenceAffine.b * referenceY +
            referenceAffine.tx;
          const referenceSourceY = referenceAffine.c * referenceX + referenceAffine.d * referenceY +
            referenceAffine.ty;
          if (WorkflowExecutionService.sampleRgbaBilinear(
            referenceFrame.pixels, referenceFrame.width, referenceFrame.height,
            referenceSourceX, referenceSourceY, referenceSample
          )) {
            const referenceLuma = WorkflowExecutionService.luma(
              referenceSample[0], referenceSample[1], referenceSample[2]
            ) / 255;
            const difference = Math.abs(referenceLuma - luma);
            weight *= 1 / (1 + difference * difference * 24 * deghost);
          }
        }
        const target = y * crop.width + x;
        accumR[target] += WorkflowExecutionService.srgbToLinear(r) / exposureScale * weight;
        accumG[target] += WorkflowExecutionService.srgbToLinear(g) / exposureScale * weight;
        accumB[target] += WorkflowExecutionService.srgbToLinear(b) / exposureScale * weight;
        accumWeight[target] += weight;
      }
      if (y % ROWS_PER_YIELD === 0) {
        await WorkflowExecutionService.cooperate(context, jobId, outputDirectory);
      }
    }
  }

  private static async toneMapHdr(context: common.Context, jobId: string,
    accumR: Float32Array, accumG: Float32Array, accumB: Float32Array, accumWeight: Float32Array,
    output: Uint8Array, width: number, height: number, compression: number,
    outputDirectory: string): Promise<void> {
    let logLuminanceSum = 0;
    for (let index = 0; index < accumWeight.length; index += 1) {
      const weight = Math.max(0.0001, accumWeight[index]);
      const r = accumR[index] / weight;
      const g = accumG[index] / weight;
      const b = accumB[index] / weight;
      logLuminanceSum += Math.log(0.0001 + 0.2126 * r + 0.7152 * g + 0.0722 * b);
    }
    const logAverage = Math.exp(logLuminanceSum / Math.max(1, accumWeight.length));
    const key = 0.18 + (1 - compression) * 0.18;
    const shoulder = 0.8 + compression * 3.2;
    for (let y = 0; y < height; y += 1) {
      for (let x = 0; x < width; x += 1) {
        const index = y * width + x;
        const weight = Math.max(0.0001, accumWeight[index]);
        const scale = key / Math.max(0.0001, logAverage);
        const r = accumR[index] / weight * scale;
        const g = accumG[index] / weight * scale;
        const b = accumB[index] / weight * scale;
        const mappedR = r / (1 + r * shoulder);
        const mappedG = g / (1 + g * shoulder);
        const mappedB = b / (1 + b * shoulder);
        const target = index * 4;
        output[target] = WorkflowExecutionService.byte(WorkflowExecutionService.linearToSrgb(mappedR) * 255);
        output[target + 1] = WorkflowExecutionService.byte(WorkflowExecutionService.linearToSrgb(mappedG) * 255);
        output[target + 2] = WorkflowExecutionService.byte(WorkflowExecutionService.linearToSrgb(mappedB) * 255);
        output[target + 3] = 255;
      }
      if (y % ROWS_PER_YIELD === 0) {
        await WorkflowExecutionService.cooperate(context, jobId, outputDirectory);
      }
    }
  }

  private static async updateFocusMap(context: common.Context, jobId: string, frame: RasterFrame,
    offset: TranslationOffset, crop: CropRect, bestScore: Float32Array, secondScore: Float32Array,
    bestPixels: Uint8Array, secondPixels: Uint8Array, outputDirectory: string): Promise<void> {
    const sample = new Float32Array(4);
    const affine = WorkflowExecutionService.alignmentAffineForSize(frame.width, frame.height, offset);
    for (let y = 0; y < crop.height; y += 1) {
      const referenceY = y + crop.y;
      for (let x = 0; x < crop.width; x += 1) {
        const referenceX = x + crop.x;
        const sourceX = affine.a * referenceX + affine.b * referenceY + affine.tx;
        const sourceY = affine.c * referenceX + affine.d * referenceY + affine.ty;
        const score = WorkflowExecutionService.localFocusScore(frame, sourceX, sourceY);
        const targetPixel = y * crop.width + x;
        const targetIndex = targetPixel * 4;
        if (!WorkflowExecutionService.sampleRgbaBilinear(
          frame.pixels, frame.width, frame.height, sourceX, sourceY, sample
        )) {
          continue;
        }
        if (score > bestScore[targetPixel]) {
          secondScore[targetPixel] = bestScore[targetPixel];
          secondPixels[targetIndex] = bestPixels[targetIndex];
          secondPixels[targetIndex + 1] = bestPixels[targetIndex + 1];
          secondPixels[targetIndex + 2] = bestPixels[targetIndex + 2];
          secondPixels[targetIndex + 3] = bestPixels[targetIndex + 3];
          bestScore[targetPixel] = score;
          bestPixels[targetIndex] = WorkflowExecutionService.byte(sample[0]);
          bestPixels[targetIndex + 1] = WorkflowExecutionService.byte(sample[1]);
          bestPixels[targetIndex + 2] = WorkflowExecutionService.byte(sample[2]);
          bestPixels[targetIndex + 3] = WorkflowExecutionService.byte(sample[3]);
        } else if (score > secondScore[targetPixel]) {
          secondScore[targetPixel] = score;
          secondPixels[targetIndex] = WorkflowExecutionService.byte(sample[0]);
          secondPixels[targetIndex + 1] = WorkflowExecutionService.byte(sample[1]);
          secondPixels[targetIndex + 2] = WorkflowExecutionService.byte(sample[2]);
          secondPixels[targetIndex + 3] = WorkflowExecutionService.byte(sample[3]);
        }
      }
      if (y % ROWS_PER_YIELD === 0) {
        await WorkflowExecutionService.cooperate(context, jobId, outputDirectory);
      }
    }
  }

  private static localFocusScore(frame: RasterFrame, x: number, y: number): number {
    const left = WorkflowExecutionService.frameLumaBilinear(frame, Math.max(0, x - 1), y);
    const right = WorkflowExecutionService.frameLumaBilinear(frame, Math.min(frame.width - 1, x + 1), y);
    const up = WorkflowExecutionService.frameLumaBilinear(frame, x, Math.max(0, y - 1));
    const down = WorkflowExecutionService.frameLumaBilinear(frame, x, Math.min(frame.height - 1, y + 1));
    const center = WorkflowExecutionService.frameLumaBilinear(frame, x, y);
    const gradient = Math.abs(right - left) + Math.abs(down - up);
    const laplacian = Math.abs(4 * center - left - right - up - down);
    return gradient + laplacian * 1.5 + 0.0001;
  }

  private static async blendFocusMaps(context: common.Context, jobId: string,
    bestScore: Float32Array, secondScore: Float32Array, bestPixels: Uint8Array,
    secondPixels: Uint8Array, width: number, height: number, smoothing: number,
    outputDirectory: string): Promise<Uint8Array> {
    const output = new Uint8Array(bestPixels.length);
    const transitionWidth = 0.04 + smoothing * 0.5;
    for (let y = 0; y < height; y += 1) {
      for (let x = 0; x < width; x += 1) {
        const pixel = y * width + x;
        const best = bestScore[pixel];
        const second = secondScore[pixel];
        const confidence = best <= 0 ? 1 : Math.max(0, Math.min(1, (best - second) / best));
        const bestWeight = second <= 0 ? 1 : 0.5 + 0.5 * Math.min(1, confidence / transitionWidth);
        const target = pixel * 4;
        for (let channel = 0; channel < 4; channel += 1) {
          output[target + channel] = WorkflowExecutionService.byte(
            bestPixels[target + channel] * bestWeight + secondPixels[target + channel] * (1 - bestWeight)
          );
        }
      }
      if (y % ROWS_PER_YIELD === 0) {
        await WorkflowExecutionService.cooperate(context, jobId, outputDirectory);
      }
    }
    return output;
  }

  private static estimatePanoramaPlacement(previous: LumaThumbnail,
    current: LumaThumbnail): PanoramaPlacement {
    let best: PanoramaPlacement = { x: 0, y: 0, score: -2 };
    const maxVertical = Math.max(2, Math.floor(Math.min(previous.height, current.height) * 0.12));
    const coarseHorizontalStep = Math.max(2, Math.round(Math.min(previous.width, current.width) / 96));
    const coarseVerticalStep = Math.max(1, Math.round(Math.min(previous.height, current.height) / 64));
    const rightStart = Math.max(1, Math.round(previous.width * 0.12));
    const rightEnd = Math.max(rightStart, Math.round(previous.width * 0.88));
    const leftStart = -Math.max(1, Math.round(current.width * 0.88));
    const leftEnd = -Math.max(1, Math.round(current.width * 0.12));
    for (let y = -maxVertical; y <= maxVertical; y += coarseVerticalStep) {
      for (let x = rightStart; x <= rightEnd; x += coarseHorizontalStep) {
        const score = WorkflowExecutionService.panoramaShiftScore(previous, current, x, y, 3);
        if (score > best.score) {
          best = { x, y, score };
        }
      }
      for (let x = leftStart; x <= leftEnd; x += coarseHorizontalStep) {
        const score = WorkflowExecutionService.panoramaShiftScore(previous, current, x, y, 3);
        if (score > best.score) {
          best = { x, y, score };
        }
      }
    }
    const maxHorizontal = Math.max(2, Math.floor(Math.min(previous.width, current.width) * 0.12));
    const downStart = Math.max(1, Math.round(previous.height * 0.12));
    const downEnd = Math.max(downStart, Math.round(previous.height * 0.88));
    const upStart = -Math.max(1, Math.round(current.height * 0.88));
    const upEnd = -Math.max(1, Math.round(current.height * 0.12));
    for (let x = -maxHorizontal; x <= maxHorizontal; x += coarseHorizontalStep) {
      for (let y = downStart; y <= downEnd; y += coarseVerticalStep) {
        const score = WorkflowExecutionService.panoramaShiftScore(previous, current, x, y, 3);
        if (score > best.score) {
          best = { x, y, score };
        }
      }
      for (let y = upStart; y <= upEnd; y += coarseVerticalStep) {
        const score = WorkflowExecutionService.panoramaShiftScore(previous, current, x, y, 3);
        if (score > best.score) {
          best = { x, y, score };
        }
      }
    }
    const coarse = best;
    for (let y = coarse.y - coarseVerticalStep; y <= coarse.y + coarseVerticalStep; y += 1) {
      for (let x = coarse.x - coarseHorizontalStep; x <= coarse.x + coarseHorizontalStep; x += 1) {
        const score = WorkflowExecutionService.panoramaShiftScore(previous, current, x, y, 2);
        if (score > best.score) {
          best = { x, y, score };
        }
      }
    }
    const integerBest = best;
    for (let y = integerBest.y - 0.5; y <= integerBest.y + 0.5001; y += 0.5) {
      for (let x = integerBest.x - 0.5; x <= integerBest.x + 0.5001; x += 0.5) {
        const score = WorkflowExecutionService.panoramaShiftScore(previous, current, x, y, 1);
        if (score > best.score) {
          best = { x, y, score };
        }
      }
    }
    return best;
  }

  private static panoramaShiftScore(previous: LumaThumbnail, current: LumaThumbnail,
    shiftX: number, shiftY: number, sampleStep: number): number {
    const startX = Math.max(0, Math.ceil(shiftX));
    const endX = Math.min(previous.width, Math.floor(shiftX + current.width));
    const startY = Math.max(0, Math.ceil(shiftY));
    const endY = Math.min(previous.height, Math.floor(shiftY + current.height));
    const overlapWidth = endX - startX;
    const overlapHeight = endY - startY;
    const horizontalCandidate = overlapWidth >= Math.min(previous.width, current.width) * 0.12 &&
      overlapHeight >= Math.min(previous.height, current.height) * 0.7;
    const verticalCandidate = overlapHeight >= Math.min(previous.height, current.height) * 0.12 &&
      overlapWidth >= Math.min(previous.width, current.width) * 0.7;
    if (!horizontalCandidate && !verticalCandidate) {
      return -2;
    }
    let count = 0;
    let sumA = 0;
    let sumB = 0;
    let sumAA = 0;
    let sumBB = 0;
    let sumAB = 0;
    for (let y = startY; y < endY; y += sampleStep) {
      const currentY = y - shiftY;
      if (currentY < 0 || currentY >= current.height) {
        continue;
      }
      for (let x = startX; x < endX; x += sampleStep) {
        const currentX = x - shiftX;
        if (currentX < 0 || currentX >= current.width) {
          continue;
        }
        const a = previous.pixels[y * previous.width + x];
        const b = sampleAlignmentBilinear(current, currentX, currentY);
        if (!Number.isFinite(b)) {
          continue;
        }
        sumA += a;
        sumB += b;
        sumAA += a * a;
        sumBB += b * b;
        sumAB += a * b;
        count += 1;
      }
    }
    const correlation = WorkflowExecutionService.normalizedCorrelation(count, sumA, sumB, sumAA, sumBB, sumAB);
    const axis = classifyWorkflowPanoramaAxis(
      shiftX, shiftY, Math.min(previous.width, current.width), Math.min(previous.height, current.height)
    );
    const overlapRatio = axis === 'horizontal'
      ? overlapWidth / Math.min(previous.width, current.width)
      : overlapHeight / Math.min(previous.height, current.height);
    return correlation * (0.85 + Math.min(1, overlapRatio) * 0.15);
  }

  private static async stitchPanoramaFrame(context: common.Context, jobId: string,
    canvas: PanoramaCanvas, previousFrame: RasterFrame, nextFrame: RasterFrame,
    placement: PanoramaPlacement, outputDirectory: string): Promise<PanoramaStitchResult> {
    const newStartX = canvas.lastX + placement.x;
    const newStartY = canvas.lastY + placement.y;
    const minimumX = Math.min(0, newStartX);
    const minimumY = Math.min(0, newStartY);
    const maximumX = Math.max(canvas.width, newStartX + nextFrame.width);
    const maximumY = Math.max(canvas.height, newStartY + nextFrame.height);
    const outputWidth = maximumX - minimumX;
    const outputHeight = maximumY - minimumY;
    WorkflowExecutionService.assertPixelCount(outputWidth, outputHeight, MAX_PANORAMA_PIXELS, '全景拼接');
    WorkflowExecutionService.assertWorkingBytes(
      canvas.pixels.byteLength + nextFrame.pixels.byteLength + outputWidth * outputHeight * 4,
      '全景拼接'
    );
    const output = new Uint8Array(outputWidth * outputHeight * 4);
    const canvasOffsetX = -minimumX;
    const canvasOffsetY = -minimumY;
    for (let y = 0; y < canvas.height; y += 1) {
      const sourceStart = y * canvas.width * 4;
      const targetStart = ((y + canvasOffsetY) * outputWidth + canvasOffsetX) * 4;
      output.set(canvas.pixels.subarray(sourceStart, sourceStart + canvas.width * 4), targetStart);
      if (y % ROWS_PER_YIELD === 0) {
        await WorkflowExecutionService.cooperate(context, jobId, outputDirectory);
      }
    }

    const targetStartX = newStartX - minimumX;
    const targetStartY = newStartY - minimumY;
    const previousStartX = canvas.lastX - minimumX;
    const previousStartY = canvas.lastY - minimumY;
    const overlapStart = Math.max(previousStartX, targetStartX);
    const overlapEnd = Math.min(previousStartX + previousFrame.width, targetStartX + nextFrame.width);
    const overlapWidth = Math.max(1, overlapEnd - overlapStart);
    const overlapStartY = Math.max(previousStartY, targetStartY);
    const overlapEndY = Math.min(previousStartY + previousFrame.height, targetStartY + nextFrame.height);
    const overlapHeight = Math.max(1, overlapEndY - overlapStartY);
    const axis = classifyWorkflowPanoramaAxis(
      placement.x, placement.y, previousFrame.width, previousFrame.height
    );
    for (let y = 0; y < nextFrame.height; y += 1) {
      const targetY = targetStartY + y;
      if (targetY < 0 || targetY >= outputHeight) {
        continue;
      }
      for (let x = 0; x < nextFrame.width; x += 1) {
        const targetX = targetStartX + x;
        if (targetX < 0 || targetX >= outputWidth) {
          continue;
        }
        const sourceIndex = (y * nextFrame.width + x) * 4;
        const targetIndex = (targetY * outputWidth + targetX) * 4;
        const existingAlpha = output[targetIndex + 3] / 255;
        const nextAlpha = nextFrame.pixels[sourceIndex + 3] / 255;
        if (nextAlpha <= 0) {
          continue;
        }
        if (existingAlpha <= 0) {
          output[targetIndex] = nextFrame.pixels[sourceIndex];
          output[targetIndex + 1] = nextFrame.pixels[sourceIndex + 1];
          output[targetIndex + 2] = nextFrame.pixels[sourceIndex + 2];
          output[targetIndex + 3] = nextFrame.pixels[sourceIndex + 3];
          continue;
        }
        let nextWeight: number;
        if (axis === 'horizontal' && placement.x >= 0) {
          nextWeight = (targetX - overlapStart + 0.5) / overlapWidth;
        } else if (axis === 'horizontal') {
          nextWeight = (overlapEnd - targetX - 0.5) / overlapWidth;
        } else if (placement.y >= 0) {
          nextWeight = (targetY - overlapStartY + 0.5) / overlapHeight;
        } else {
          nextWeight = (overlapEndY - targetY - 0.5) / overlapHeight;
        }
        nextWeight = Math.max(0, Math.min(1, nextWeight));
        const existingWeight = 1 - nextWeight;
        output[targetIndex] = WorkflowExecutionService.byte(
          output[targetIndex] * existingWeight + nextFrame.pixels[sourceIndex] * nextWeight
        );
        output[targetIndex + 1] = WorkflowExecutionService.byte(
          output[targetIndex + 1] * existingWeight + nextFrame.pixels[sourceIndex + 1] * nextWeight
        );
        output[targetIndex + 2] = WorkflowExecutionService.byte(
          output[targetIndex + 2] * existingWeight + nextFrame.pixels[sourceIndex + 2] * nextWeight
        );
        output[targetIndex + 3] = 255;
      }
      if (y % ROWS_PER_YIELD === 0) {
        await WorkflowExecutionService.cooperate(context, jobId, outputDirectory);
      }
    }
    const seams: PanoramaSeam[] = [];
    for (let index = 0; index < canvas.seams.length; index += 1) {
      const seam = canvas.seams[index];
      seams.push({
        axis: seam.axis,
        position: seam.position + (seam.axis === 'vertical' ? canvasOffsetX : canvasOffsetY)
      });
    }
    const seam: PanoramaSeam = axis === 'horizontal'
      ? { axis: 'vertical', position: Math.round((overlapStart + overlapEnd) / 2) }
      : { axis: 'horizontal', position: Math.round((overlapStartY + overlapEndY) / 2) };
    return {
      canvas: {
        pixels: output,
        width: outputWidth,
        height: outputHeight,
        lastX: targetStartX,
        lastY: targetStartY,
        seams
      },
      seam
    };
  }

  private static async applyPanoramaProjection(context: common.Context, jobId: string,
    pixels: Uint8Array, width: number, height: number, projection: string,
    frameCount: number, outputDirectory: string): Promise<Uint8Array> {
    const effectiveProjection = projection === 'auto' && frameCount > 2 ? 'cylindrical' : projection;
    if (effectiveProjection === 'perspective' || effectiveProjection === 'auto') {
      return pixels;
    }
    const output = new Uint8Array(pixels.length);
    const centerX = (width - 1) / 2;
    const centerY = (height - 1) / 2;
    const focal = Math.max(height * 0.75, width / Math.max(2.5, frameCount));
    const maximumAngle = Math.atan(centerX / focal);
    for (let y = 0; y < height; y += 1) {
      for (let x = 0; x < width; x += 1) {
        const angle = ((x - centerX) / Math.max(1, centerX)) * maximumAngle;
        const sourceX = centerX + Math.tan(angle) * focal;
        const verticalScale = effectiveProjection === 'spherical'
          ? Math.cos(angle) * Math.cos(((y - centerY) / Math.max(1, centerY)) * 0.35)
          : Math.cos(angle);
        const sourceY = centerY + (y - centerY) / Math.max(0.35, verticalScale);
        WorkflowExecutionService.sampleBilinear(pixels, width, height, sourceX, sourceY, output, (y * width + x) * 4);
      }
      if (y % ROWS_PER_YIELD === 0) {
        await WorkflowExecutionService.cooperate(context, jobId, outputDirectory);
      }
    }
    return output;
  }

  private static async cropPanoramaToContent(context: common.Context, jobId: string,
    canvas: PanoramaCanvas, outputDirectory: string): Promise<PanoramaCanvas> {
    let minimumX = canvas.width;
    let minimumY = canvas.height;
    let maximumX = -1;
    let maximumY = -1;
    for (let y = 0; y < canvas.height; y += 1) {
      for (let x = 0; x < canvas.width; x += 1) {
        if (canvas.pixels[(y * canvas.width + x) * 4 + 3] === 0) {
          continue;
        }
        minimumX = Math.min(minimumX, x);
        minimumY = Math.min(minimumY, y);
        maximumX = Math.max(maximumX, x);
        maximumY = Math.max(maximumY, y);
      }
      if (y % ROWS_PER_YIELD === 0) {
        await WorkflowExecutionService.cooperate(context, jobId, outputDirectory);
      }
    }
    if (maximumX < minimumX || maximumY < minimumY) {
      throw new WorkflowExecutionError('PANORAMA_EMPTY_AFTER_WARP', '全景投影后没有有效像素', true);
    }
    const width = maximumX - minimumX + 1;
    const height = maximumY - minimumY + 1;
    if (width === canvas.width && height === canvas.height) {
      return canvas;
    }
    const output = new Uint8Array(width * height * 4);
    for (let y = 0; y < height; y += 1) {
      const sourceStart = ((y + minimumY) * canvas.width + minimumX) * 4;
      output.set(canvas.pixels.subarray(sourceStart, sourceStart + width * 4), y * width * 4);
      if (y % ROWS_PER_YIELD === 0) {
        await WorkflowExecutionService.cooperate(context, jobId, outputDirectory);
      }
    }
    const seams: PanoramaSeam[] = [];
    for (let index = 0; index < canvas.seams.length; index += 1) {
      const seam = canvas.seams[index];
      const adjusted = seam.position - (seam.axis === 'vertical' ? minimumX : minimumY);
      const limit = seam.axis === 'vertical' ? width : height;
      if (adjusted >= 0 && adjusted < limit) {
        seams.push({ axis: seam.axis, position: adjusted });
      }
    }
    return {
      pixels: output,
      width,
      height,
      lastX: canvas.lastX - minimumX,
      lastY: canvas.lastY - minimumY,
      seams
    };
  }

  private static async smoothPanoramaSeams(context: common.Context, jobId: string,
    canvas: PanoramaCanvas, outputDirectory: string): Promise<void> {
    if (canvas.seams.length === 0) {
      return;
    }
    const source = new Uint8Array(canvas.pixels);
    for (let seamIndex = 0; seamIndex < canvas.seams.length; seamIndex += 1) {
      const seam = canvas.seams[seamIndex];
      if (seam.axis === 'vertical') {
        const startX = Math.max(1, seam.position - 4);
        const endX = Math.min(canvas.width - 2, seam.position + 4);
        for (let y = 1; y < canvas.height - 1; y += 1) {
          for (let x = startX; x <= endX; x += 1) {
            const target = (y * canvas.width + x) * 4;
            for (let channel = 0; channel < 3; channel += 1) {
              const left = source[(y * canvas.width + x - 1) * 4 + channel];
              const center = source[target + channel];
              const right = source[(y * canvas.width + x + 1) * 4 + channel];
              canvas.pixels[target + channel] = WorkflowExecutionService.byte((left + center * 2 + right) / 4);
            }
          }
          if (y % ROWS_PER_YIELD === 0) {
            await WorkflowExecutionService.cooperate(context, jobId, outputDirectory);
          }
        }
      } else {
        const startY = Math.max(1, seam.position - 4);
        const endY = Math.min(canvas.height - 2, seam.position + 4);
        for (let y = startY; y <= endY; y += 1) {
          for (let x = 1; x < canvas.width - 1; x += 1) {
            const target = (y * canvas.width + x) * 4;
            for (let channel = 0; channel < 3; channel += 1) {
              const above = source[((y - 1) * canvas.width + x) * 4 + channel];
              const center = source[target + channel];
              const below = source[((y + 1) * canvas.width + x) * 4 + channel];
              canvas.pixels[target + channel] = WorkflowExecutionService.byte((above + center * 2 + below) / 4);
            }
          }
          if (y % ROWS_PER_YIELD === 0) {
            await WorkflowExecutionService.cooperate(context, jobId, outputDirectory);
          }
        }
      }
    }
  }

  private static async detectStars(context: common.Context, jobId: string, frame: RasterFrame,
    radius: number, outputDirectory: string, skyCoverage?: Uint8Array): Promise<StarPoint[]> {
    if (skyCoverage !== undefined && skyCoverage.length !== frame.width * frame.height) {
      throw new WorkflowExecutionError('GALAXY_MASK_INVALID', '缩星检测范围与图像尺寸不一致', false);
    }
    let sum = 0;
    let sumSquared = 0;
    let count = 0;
    const samplingStep = Math.max(1, Math.floor(Math.sqrt(frame.width * frame.height / 1_000_000)));
    for (let y = 0; y < frame.height; y += samplingStep) {
      for (let x = 0; x < frame.width; x += samplingStep) {
        if (skyCoverage !== undefined && skyCoverage[y * frame.width + x] < 96) {
          continue;
        }
        const value = WorkflowExecutionService.frameLuma(frame, x, y) / 255;
        sum += value;
        sumSquared += value * value;
        count += 1;
      }
    }
    const mean = sum / Math.max(1, count);
    const variance = Math.max(0, sumSquared / Math.max(1, count) - mean * mean);
    const threshold = Math.min(0.96, Math.max(0.55, mean + Math.sqrt(variance) * 2.2));
    const stars: StarPoint[] = [];
    const border = Math.max(3, Math.ceil(radius * 2));
    const minimumDistance = Math.max(2, Math.round(radius));
    for (let y = border; y < frame.height - border; y += 1) {
      for (let x = border; x < frame.width - border; x += 1) {
        if (skyCoverage !== undefined && skyCoverage[y * frame.width + x] < 128) {
          continue;
        }
        const peak = WorkflowExecutionService.frameLuma(frame, x, y) / 255;
        if (peak < threshold || !WorkflowExecutionService.isLocalMaximum(frame, x, y, peak)) {
          continue;
        }
        const background = WorkflowExecutionService.starRingLuma(frame, x, y, border);
        if (peak - background < 0.07) {
          continue;
        }
        let tooClose = false;
        const checkStart = Math.max(0, stars.length - 64);
        for (let index = checkStart; index < stars.length; index += 1) {
          const dx = stars[index].x - x;
          const dy = stars[index].y - y;
          if (dx * dx + dy * dy < minimumDistance * minimumDistance) {
            tooClose = true;
            break;
          }
        }
        if (!tooClose) {
          stars.push({ x, y, background, peak });
        }
        if (stars.length >= 120_000) {
          throw new WorkflowExecutionError(
            'STAR_COUNT_EXCESSIVE',
            '检测到的高亮局部峰值超过 12 万个，画面可能不是星空或参数半径过小；已停止以保护设备内存',
            true
          );
        }
      }
      if (y % ROWS_PER_YIELD === 0) {
        await WorkflowExecutionService.cooperate(context, jobId, outputDirectory);
      }
    }
    return stars;
  }

  private static isLocalMaximum(frame: RasterFrame, x: number, y: number, peak: number): boolean {
    for (let dy = -1; dy <= 1; dy += 1) {
      for (let dx = -1; dx <= 1; dx += 1) {
        if (dx === 0 && dy === 0) {
          continue;
        }
        if (WorkflowExecutionService.frameLuma(frame, x + dx, y + dy) / 255 >= peak) {
          return false;
        }
      }
    }
    return true;
  }

  private static starRingLuma(frame: RasterFrame, centerX: number, centerY: number, radius: number): number {
    let sum = 0;
    let count = 0;
    const innerSquared = Math.max(4, (radius - 1) * (radius - 1));
    const outerSquared = (radius + 1) * (radius + 1);
    for (let dy = -radius - 1; dy <= radius + 1; dy += 1) {
      for (let dx = -radius - 1; dx <= radius + 1; dx += 1) {
        const distanceSquared = dx * dx + dy * dy;
        if (distanceSquared < innerSquared || distanceSquared > outerSquared) {
          continue;
        }
        sum += WorkflowExecutionService.frameLuma(frame, centerX + dx, centerY + dy) / 255;
        count += 1;
      }
    }
    return count === 0 ? 0 : sum / count;
  }

  private static async reduceStars(context: common.Context, jobId: string, frame: RasterFrame,
    stars: StarPoint[], radius: number, strength: number,
    outputDirectory: string): Promise<StarReductionBuffers> {
    const output = new Uint8Array(frame.pixels);
    const mask = new Uint8Array(frame.width * frame.height);
    const effectiveRadius = Math.max(1, Math.ceil(radius * 1.8));
    for (let starIndex = 0; starIndex < stars.length; starIndex += 1) {
      const star = stars[starIndex];
      const contrast = Math.max(0.01, star.peak - star.background);
      const backgroundByte = star.background * 255;
      for (let dy = -effectiveRadius; dy <= effectiveRadius; dy += 1) {
        for (let dx = -effectiveRadius; dx <= effectiveRadius; dx += 1) {
          const distance = Math.sqrt(dx * dx + dy * dy);
          if (distance > effectiveRadius) {
            continue;
          }
          const x = star.x + dx;
          const y = star.y + dy;
          if (x < 0 || y < 0 || x >= frame.width || y >= frame.height) {
            continue;
          }
          const pixel = y * frame.width + x;
          const source = pixel * 4;
          const sourceLuma = WorkflowExecutionService.luma(
            frame.pixels[source], frame.pixels[source + 1], frame.pixels[source + 2]
          ) / 255;
          if (sourceLuma < star.background + contrast * 0.12) {
            continue;
          }
          const normalizedDistance = distance / effectiveRadius;
          const radialSuppression = 0.25 + 0.75 * Math.sin(normalizedDistance * Math.PI / 2);
          const localStrength = strength * radialSuppression *
            Math.min(1, (sourceLuma - star.background) / contrast);
          const maskValue = WorkflowExecutionService.byte(localStrength * 255);
          if (maskValue <= mask[pixel]) {
            continue;
          }
          mask[pixel] = maskValue;
          for (let channel = 0; channel < 3; channel += 1) {
            const sourceValue = frame.pixels[source + channel];
            output[source + channel] = WorkflowExecutionService.byte(
              sourceValue + (backgroundByte - sourceValue) * localStrength
            );
          }
        }
      }
      if (starIndex % 128 === 0) {
        await WorkflowExecutionService.cooperate(context, jobId, outputDirectory);
      }
    }
    return { pixels: output, mask };
  }

  private static async reconstructStarBackground(context: common.Context, jobId: string,
    original: Uint8Array, reduced: Uint8Array, mask: Uint8Array,
    width: number, height: number, outputDirectory: string): Promise<Uint8Array> {
    const output = new Uint8Array(original);
    for (let y = 0; y < height; y += 1) {
      for (let x = 0; x < width; x += 1) {
        let maskSum = 0;
        let samples = 0;
        for (let dy = -1; dy <= 1; dy += 1) {
          const sampleY = y + dy;
          if (sampleY < 0 || sampleY >= height) {
            continue;
          }
          for (let dx = -1; dx <= 1; dx += 1) {
            const sampleX = x + dx;
            if (sampleX < 0 || sampleX >= width) {
              continue;
            }
            maskSum += mask[sampleY * width + sampleX];
            samples += 1;
          }
        }
        const blend = maskSum / Math.max(1, samples) / 255;
        if (blend <= 0) {
          continue;
        }
        const target = (y * width + x) * 4;
        for (let channel = 0; channel < 3; channel += 1) {
          output[target + channel] = WorkflowExecutionService.byte(
            original[target + channel] * (1 - blend) + reduced[target + channel] * blend
          );
        }
      }
      if (y % ROWS_PER_YIELD === 0) {
        await WorkflowExecutionService.cooperate(context, jobId, outputDirectory);
      }
    }
    return output;
  }

  private static createDeflickerCurve(luminances: number[]): number[] {
    const smoothed: number[] = [];
    for (let index = 0; index < luminances.length; index += 1) {
      const values: number[] = [];
      const start = Math.max(0, index - 2);
      const end = Math.min(luminances.length - 1, index + 2);
      for (let sample = start; sample <= end; sample += 1) {
        values.push(luminances[sample]);
      }
      WorkflowExecutionService.insertionSort(values);
      smoothed.push(WorkflowExecutionService.medianFloat(values));
    }
    const corrections: number[] = [];
    for (let index = 0; index < luminances.length; index += 1) {
      const target = Math.max(0.001, smoothed[index]);
      const correction = target / Math.max(0.001, luminances[index]);
      corrections.push(Math.max(0.5, Math.min(2, correction)));
    }
    return corrections;
  }

  private static async renderDeflickeredFrame(context: common.Context, jobId: string,
    frame: RasterFrame, offset: TranslationOffset, crop: CropRect, correction: number,
    grade: TimelapseKeyframe,
    outputDirectory: string): Promise<Uint8Array> {
    const output = new Uint8Array(crop.width * crop.height * 4);
    const sample = new Float32Array(4);
    const temperature = Math.max(-1, Math.min(1, grade.temperature / 100));
    const tint = Math.max(-1, Math.min(1, grade.tint / 100));
    const redGain = Math.pow(2, temperature * 0.35 + tint * 0.12);
    const greenGain = Math.pow(2, -tint * 0.24);
    const blueGain = Math.pow(2, -temperature * 0.35 + tint * 0.12);
    const contrast = Math.max(0, 1 + grade.contrast / 100);
    const saturation = Math.max(0, 1 + grade.saturation / 100);
    const highlights = Math.max(-1, Math.min(1, grade.highlights / 100));
    const shadows = Math.max(-1, Math.min(1, grade.shadows / 100));
    const blueSaturation = Math.max(-1, Math.min(1, grade.blueSaturation / 100));
    const affine = WorkflowExecutionService.alignmentAffineForSize(frame.width, frame.height, offset);
    for (let y = 0; y < crop.height; y += 1) {
      const referenceY = y + crop.y;
      for (let x = 0; x < crop.width; x += 1) {
        const referenceX = x + crop.x;
        const sourceX = affine.a * referenceX + affine.b * referenceY + affine.tx;
        const sourceY = affine.c * referenceX + affine.d * referenceY + affine.ty;
        const target = (y * crop.width + x) * 4;
        if (!WorkflowExecutionService.sampleRgbaBilinear(
          frame.pixels, frame.width, frame.height, sourceX, sourceY, sample
        )) {
          continue;
        }
        let red = WorkflowExecutionService.linearToSrgb(
          WorkflowExecutionService.srgbToLinear(sample[0] / 255) * correction * redGain
        );
        let green = WorkflowExecutionService.linearToSrgb(
          WorkflowExecutionService.srgbToLinear(sample[1] / 255) * correction * greenGain
        );
        let blue = WorkflowExecutionService.linearToSrgb(
          WorkflowExecutionService.srgbToLinear(sample[2] / 255) * correction * blueGain
        );
        red = (red - 0.5) * contrast + 0.5;
        green = (green - 0.5) * contrast + 0.5;
        blue = (blue - 0.5) * contrast + 0.5;
        let luma = 0.2126 * red + 0.7152 * green + 0.0722 * blue;
        const shadowWeight = (1 - Math.max(0, Math.min(1, luma))) *
          (1 - Math.max(0, Math.min(1, luma)));
        const highlightWeight = Math.max(0, Math.min(1, luma)) * Math.max(0, Math.min(1, luma));
        const tonalGain = Math.pow(2, shadows * shadowWeight + highlights * highlightWeight);
        red *= tonalGain;
        green *= tonalGain;
        blue *= tonalGain;
        luma = 0.2126 * red + 0.7152 * green + 0.0722 * blue;
        red = luma + (red - luma) * saturation;
        green = luma + (green - luma) * saturation;
        blue = luma + (blue - luma) * saturation;
        const blueHueWeight = WorkflowExecutionService.blueHslHueWeight(red, green, blue);
        const blueFactor = Math.max(0, 1 + blueSaturation * blueHueWeight);
        red = luma + (red - luma) * blueFactor;
        green = luma + (green - luma) * blueFactor;
        blue = luma + (blue - luma) * blueFactor;
        output[target] = WorkflowExecutionService.byte(red * 255);
        output[target + 1] = WorkflowExecutionService.byte(green * 255);
        output[target + 2] = WorkflowExecutionService.byte(blue * 255);
        output[target + 3] = WorkflowExecutionService.byte(sample[3]);
      }
      if (y % ROWS_PER_YIELD === 0) {
        await WorkflowExecutionService.cooperate(context, jobId, outputDirectory);
      }
    }
    if (Math.abs(grade.skyExposureEv) >= 0.001) {
      const skyCoverage = createSkyMaskCoverage(output, crop.width, crop.height, {
        sensitivity: 0.58,
        featherRadius: Math.max(3, Math.min(16, Math.round(Math.min(crop.width, crop.height) * 0.006))),
        edgeProtection: 0.72
      }, undefined, (): void => {
        if (WorkflowJobService.shouldStop(context, jobId)) {
          throw new Error('TIMELAPSE_SKY_MASK_INTERRUPTED');
        }
      });
      for (let y = 0; y < crop.height; y += 1) {
        for (let x = 0; x < crop.width; x += 1) {
          const pixelIndex = y * crop.width + x;
          const weight = skyCoverage[pixelIndex] / 255;
          if (weight <= 0) {
            continue;
          }
          const offset = pixelIndex * 4;
          const gain = Math.pow(2, grade.skyExposureEv * weight);
          for (let channel = 0; channel < 3; channel += 1) {
            const linear = WorkflowExecutionService.srgbToLinear(output[offset + channel] / 255) * gain;
            output[offset + channel] = WorkflowExecutionService.byte(
              WorkflowExecutionService.linearToSrgb(linear) * 255
            );
          }
        }
        if (y % ROWS_PER_YIELD === 0) {
          await WorkflowExecutionService.cooperate(context, jobId, outputDirectory);
        }
      }
    }
    return output;
  }

  private static async report(context: common.Context, envelope: WorkflowExecutionEnvelope,
    phase: string, completedUnits: number, totalUnits: number, message: string,
    completedAssetIds: string[], temporaryOutputUris: string[], state: EngineCheckpointState): Promise<WorkflowJob> {
    await WorkflowExecutionService.cooperate(context, envelope.job.jobId, state.outputDirectory);
    const current = WorkflowJobService.loadJob(context, envelope.job.jobId);
    if (current === undefined) {
      throw new WorkflowExecutionError('JOB_STATE_MISSING', '处理作业状态文件不存在', false);
    }
    const currentStageIndex = WorkflowExecutionService.stageIndex(envelope, current.checkpoint.phase);
    const requestedStageIndex = WorkflowExecutionService.stageIndex(envelope, phase);
    if (requestedStageIndex < 0) {
      throw new WorkflowExecutionError('CONTRACT_STAGE_INVALID', `工作流合同不包含阶段 ${phase}`, false);
    }
    if (currentStageIndex > requestedStageIndex) {
      return current;
    }
    if (current.checkpoint.phase === phase && completedUnits < current.checkpoint.completedUnits) {
      // 恢复任务会从输入重新计算丢失的内存缓冲区；在追上持久化 checkpoint 前不写假回退进度。
      return current;
    }
    const mergedAssetIds = WorkflowExecutionService.unionStrings(
      current.checkpoint.completedAssetIds, completedAssetIds
    );
    const mergedTemporaryUris = WorkflowExecutionService.unionStrings(
      current.checkpoint.temporaryOutputUris, temporaryOutputUris
    );
    const visibleMessage = state.continuousBackgroundAvailable === false
      ? `此设备不支持退到后台继续，处理期间请保持 Lumen 在前台。${message}`
      : message;
    return WorkflowJobService.reportProgress(context, envelope.job.jobId, {
      phase,
      completedUnits,
      totalUnits,
      message: visibleMessage,
      completedAssetIds: mergedAssetIds,
      temporaryOutputUris: mergedTemporaryUris,
      engineStateJson: JSON.stringify(state)
    });
  }

  private static async cooperate(context: common.Context, jobId: string,
    outputDirectory: string): Promise<void> {
    await WorkflowExecutionService.yieldToEventLoop();
    const job = WorkflowJobService.loadJob(context, jobId);
    if (job === undefined) {
      throw new WorkflowExecutionError('JOB_STATE_MISSING', '处理作业状态文件不存在', false);
    }
    if (job.status === 'cancel-requested') {
      WorkflowExecutionService.cleanupDirectory(outputDirectory);
      throw new WorkflowStopSignal(WorkflowJobService.acknowledgeCancelled(context, jobId));
    }
    if (job.status === 'pause-requested') {
      throw new WorkflowStopSignal(WorkflowJobService.acknowledgePaused(context, jobId));
    }
    if (job.status !== 'running') {
      throw new WorkflowExecutionError('JOB_NOT_RUNNING', '处理作业已不在运行状态', false);
    }
  }

  private static restoreOrCreateState(context: common.Context,
    envelope: WorkflowExecutionEnvelope): EngineCheckpointState {
    const checkpointJson = envelope.job.checkpoint.engineStateJson;
    if (checkpointJson !== '') {
      try {
        const restored = JSON.parse(checkpointJson) as EngineCheckpointState;
        if (restored.outputDirectory !== undefined && restored.outputDirectory !== '' &&
          restored.algorithm === envelope.task.workflowKind &&
          restored.detail === LOCAL_RASTER_CHECKPOINT_VERSION &&
          restored.outputDirectory.indexOf(`${context.filesDir}/${OUTPUT_DIRECTORY_NAME}/`) === 0) {
          WorkflowExecutionService.ensureDirectory(restored.outputDirectory);
          return restored;
        }
      } catch (_error) {
      }
    }
    const root = `${context.filesDir}/${OUTPUT_DIRECTORY_NAME}`;
    WorkflowExecutionService.ensureDirectory(root);
    const outputDirectory = `${root}/${envelope.job.jobId}-attempt-${envelope.job.attemptCount}`;
    WorkflowExecutionService.ensureDirectory(outputDirectory);
    return {
      outputDirectory,
      algorithm: envelope.task.workflowKind,
      width: 0,
      height: 0,
      detail: LOCAL_RASTER_CHECKPOINT_VERSION
    };
  }

  private static ensureDirectory(path: string): void {
    if (!fileIo.accessSync(path)) {
      fileIo.mkdirSync(path);
    }
  }

  private static cleanupDirectory(path: string): void {
    if (path === '' || !fileIo.accessSync(path)) {
      return;
    }
    try {
      const names = fileIo.listFileSync(path);
      for (let index = 0; index < names.length; index += 1) {
        const child = `${path}/${names[index]}`;
        if (fileIo.accessSync(child)) {
          try {
            fileIo.unlinkSync(child);
          } catch (_error) {
          }
        }
      }
      fileIo.rmdirSync(path);
    } catch (_error) {
    }
  }

  /**
   * 来源刷必须复用本次合成真正使用的相似变换和公共裁切，不能在编辑阶段重新估计。
   * 清单与结果一起成为 job 的不可变输出；旧结果没有清单时 UI 会明确要求重新合成。
   */
  private static writeSourceFrameAlignmentManifest(
    envelope: WorkflowExecutionEnvelope,
    prepared: PreparedRaster,
    offsets: TranslationOffset[],
    crop: CropRect,
    state: EngineCheckpointState,
    workflowKind: 'hdr' | 'focus-stack'
  ): string {
    if (prepared.descriptors.length !== offsets.length || prepared.descriptors.length === 0 ||
      crop.width <= 0 || crop.height <= 0) {
      throw new WorkflowExecutionError(
        'SOURCE_FRAME_MAPPING_INVALID',
        '合成像素配准数据不完整，未生成可误导用户的来源刷清单',
        false
      );
    }
    const sources: SourceFrameAlignmentTransform[] = [];
    for (let index = 0; index < prepared.descriptors.length; index += 1) {
      const descriptor = prepared.descriptors[index];
      const offset = offsets[index];
      const affine = WorkflowExecutionService.alignmentAffine(descriptor, offset);
      sources.push({
        assetId: descriptor.asset.assetId,
        sourceWidth: descriptor.width,
        sourceHeight: descriptor.height,
        sourceSizeBytes: descriptor.asset.sizeBytes,
        a: affine.a,
        b: affine.b,
        c: affine.c,
        d: affine.d,
        tx: affine.tx,
        ty: affine.ty,
        score: offset.score,
        confidence: offset.confidence,
        overlapRatio: offset.overlapRatio
      });
    }
    const manifest: SourceFrameAlignmentManifest = {
      kind: 'lumen-source-frame-alignment',
      version: 1,
      workflowKind,
      jobId: envelope.job.jobId,
      taskId: envelope.task.taskId,
      assetSetId: envelope.assetSet.assetSetId,
      referenceAssetId: envelope.task.referenceAssetId,
      outputColorProfile: envelope.task.parameters.outputColorProfile,
      resultWidth: crop.width,
      resultHeight: crop.height,
      crop: { x: crop.x, y: crop.y, width: crop.width, height: crop.height },
      sources,
      createdAt: new Date().toISOString()
    };
    const path = `${state.outputDirectory}/source-frame-alignment-${envelope.job.jobId}.json`;
    WorkflowExecutionService.atomicWriteText(path, JSON.stringify(manifest, null, 2));
    return path;
  }

  private static atomicWriteText(path: string, content: string): void {
    const temporaryPath = `${path}.tmp-${util.generateRandomUUID()}`;
    let target: fileIo.File | undefined = undefined;
    try {
      target = fileIo.openSync(
        temporaryPath,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      const encoded = new util.TextEncoder('utf-8').encodeInto(content);
      const written = fileIo.writeSync(target.fd, encoded.buffer);
      if (written !== encoded.byteLength) {
        throw new Error(`只写入 ${written} / ${encoded.byteLength} 字节`);
      }
      fileIo.fsyncSync(target.fd);
      fileIo.closeSync(target);
      target = undefined;
      fileIo.moveFileSync(temporaryPath, path, 0);
      if (!fileIo.accessSync(path) || fileIo.statSync(path).size <= 0) {
        throw new Error('清单写入后为空');
      }
    } catch (error) {
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
        } catch (_closeError) {
        }
      }
      if (fileIo.accessSync(temporaryPath)) {
        try {
          fileIo.unlinkSync(temporaryPath);
        } catch (_cleanupError) {
        }
      }
      throw new WorkflowExecutionError(
        'MANIFEST_WRITE_FAILED', `无法写入序列清单：${(error as Error).message}`, true
      );
    }
  }

  private static sampleBilinear(source: Uint8Array, width: number, height: number,
    x: number, y: number, target: Uint8Array, targetIndex: number): void {
    if (x < 0 || y < 0 || x > width - 1 || y > height - 1) {
      target[targetIndex] = 0;
      target[targetIndex + 1] = 0;
      target[targetIndex + 2] = 0;
      target[targetIndex + 3] = 0;
      return;
    }
    const x0 = Math.floor(x);
    const y0 = Math.floor(y);
    const x1 = Math.min(width - 1, x0 + 1);
    const y1 = Math.min(height - 1, y0 + 1);
    const fx = x - x0;
    const fy = y - y0;
    const topLeft = (y0 * width + x0) * 4;
    const topRight = (y0 * width + x1) * 4;
    const bottomLeft = (y1 * width + x0) * 4;
    const bottomRight = (y1 * width + x1) * 4;
    for (let channel = 0; channel < 4; channel += 1) {
      const top = source[topLeft + channel] * (1 - fx) + source[topRight + channel] * fx;
      const bottom = source[bottomLeft + channel] * (1 - fx) + source[bottomRight + channel] * fx;
      target[targetIndex + channel] = WorkflowExecutionService.byte(top * (1 - fy) + bottom * fy);
    }
  }

  private static sampleRgbaBilinear(source: Uint8Array, width: number, height: number,
    x: number, y: number, target: Float32Array): boolean {
    if (x < 0 || y < 0 || x > width - 1 || y > height - 1) {
      return false;
    }
    const x0 = Math.floor(x);
    const y0 = Math.floor(y);
    const x1 = Math.min(width - 1, x0 + 1);
    const y1 = Math.min(height - 1, y0 + 1);
    const fractionX = x - x0;
    const fractionY = y - y0;
    const topLeft = (y0 * width + x0) * 4;
    const topRight = (y0 * width + x1) * 4;
    const bottomLeft = (y1 * width + x0) * 4;
    const bottomRight = (y1 * width + x1) * 4;
    for (let channel = 0; channel < 4; channel += 1) {
      const top = source[topLeft + channel] * (1 - fractionX) + source[topRight + channel] * fractionX;
      const bottom = source[bottomLeft + channel] * (1 - fractionX) +
        source[bottomRight + channel] * fractionX;
      target[channel] = top * (1 - fractionY) + bottom * fractionY;
    }
    return true;
  }

  private static normalizedCorrelation(count: number, sumA: number, sumB: number,
    sumAA: number, sumBB: number, sumAB: number): number {
    if (count < 32) {
      return -2;
    }
    const covariance = sumAB - sumA * sumB / count;
    const varianceA = sumAA - sumA * sumA / count;
    const varianceB = sumBB - sumB * sumB / count;
    const denominator = Math.sqrt(Math.max(0, varianceA) * Math.max(0, varianceB));
    if (denominator < 0.000001) {
      return -2;
    }
    return covariance / denominator;
  }

  private static frameLuma(frame: RasterFrame, x: number, y: number): number {
    const clampedX = Math.max(0, Math.min(frame.width - 1, x));
    const clampedY = Math.max(0, Math.min(frame.height - 1, y));
    const index = (clampedY * frame.width + clampedX) * 4;
    return WorkflowExecutionService.luma(
      frame.pixels[index], frame.pixels[index + 1], frame.pixels[index + 2]
    );
  }

  private static frameLumaBilinear(frame: RasterFrame, x: number, y: number): number {
    if (x < 0 || y < 0 || x > frame.width - 1 || y > frame.height - 1) {
      return 0;
    }
    const x0 = Math.floor(x);
    const y0 = Math.floor(y);
    const x1 = Math.min(frame.width - 1, x0 + 1);
    const y1 = Math.min(frame.height - 1, y0 + 1);
    const fractionX = x - x0;
    const fractionY = y - y0;
    const topLeft = (y0 * frame.width + x0) * 4;
    const topRight = (y0 * frame.width + x1) * 4;
    const bottomLeft = (y1 * frame.width + x0) * 4;
    const bottomRight = (y1 * frame.width + x1) * 4;
    const lumaTopLeft = WorkflowExecutionService.luma(
      frame.pixels[topLeft], frame.pixels[topLeft + 1], frame.pixels[topLeft + 2]
    );
    const lumaTopRight = WorkflowExecutionService.luma(
      frame.pixels[topRight], frame.pixels[topRight + 1], frame.pixels[topRight + 2]
    );
    const lumaBottomLeft = WorkflowExecutionService.luma(
      frame.pixels[bottomLeft], frame.pixels[bottomLeft + 1], frame.pixels[bottomLeft + 2]
    );
    const lumaBottomRight = WorkflowExecutionService.luma(
      frame.pixels[bottomRight], frame.pixels[bottomRight + 1], frame.pixels[bottomRight + 2]
    );
    const top = lumaTopLeft * (1 - fractionX) + lumaTopRight * fractionX;
    const bottom = lumaBottomLeft * (1 - fractionX) + lumaBottomRight * fractionX;
    return top * (1 - fractionY) + bottom * fractionY;
  }

  private static luma(r: number, g: number, b: number): number {
    return r * 0.2126 + g * 0.7152 + b * 0.0722;
  }

  private static srgbToLinear(value: number): number {
    if (value <= 0.04045) {
      return value / 12.92;
    }
    return Math.pow((value + 0.055) / 1.055, 2.4);
  }

  private static linearToSrgb(value: number): number {
    const clamped = Math.max(0, Math.min(1, value));
    if (clamped <= 0.0031308) {
      return clamped * 12.92;
    }
    return 1.055 * Math.pow(clamped, 1 / 2.4) - 0.055;
  }

  /** HSL 色相环中以 240° 蓝色为中心建立软选择，避免把中性灰和青绿色一并调饱和。 */
  private static blueHslHueWeight(red: number, green: number, blue: number): number {
    const clampedRed = Math.max(0, Math.min(1, red));
    const clampedGreen = Math.max(0, Math.min(1, green));
    const clampedBlue = Math.max(0, Math.min(1, blue));
    const maximum = Math.max(clampedRed, clampedGreen, clampedBlue);
    const minimum = Math.min(clampedRed, clampedGreen, clampedBlue);
    const delta = maximum - minimum;
    if (delta <= 0.000001) {
      return 0;
    }
    let hue = 0;
    if (maximum === clampedRed) {
      hue = 60 * (((clampedGreen - clampedBlue) / delta) % 6);
    } else if (maximum === clampedGreen) {
      hue = 60 * ((clampedBlue - clampedRed) / delta + 2);
    } else {
      hue = 60 * ((clampedRed - clampedGreen) / delta + 4);
    }
    if (hue < 0) {
      hue += 360;
    }
    const lightness = (maximum + minimum) * 0.5;
    const hslSaturation = delta / Math.max(0.000001, 1 - Math.abs(2 * lightness - 1));
    const directDistance = Math.abs(hue - 240);
    const hueDistance = Math.min(directDistance, 360 - directDistance);
    const hueWeight = Math.max(0, Math.min(1, (75 - hueDistance) / 45));
    return hueWeight * Math.max(0, Math.min(1, hslSaturation * 2));
  }

  private static byte(value: number): number {
    return Math.max(0, Math.min(255, Math.round(value)));
  }

  private static insertionSort(values: number[]): void {
    for (let index = 1; index < values.length; index += 1) {
      const value = values[index];
      let target = index - 1;
      while (target >= 0 && values[target] > value) {
        values[target + 1] = values[target];
        target -= 1;
      }
      values[target + 1] = value;
    }
  }

  private static median(values: number[]): number {
    if (values.length === 0) {
      return 0;
    }
    const middle = Math.floor(values.length / 2);
    if (values.length % 2 === 1) {
      return WorkflowExecutionService.byte(values[middle]);
    }
    return WorkflowExecutionService.byte((values[middle - 1] + values[middle]) / 2);
  }

  private static medianFloat(values: number[]): number {
    if (values.length === 0) {
      return 0;
    }
    const middle = Math.floor(values.length / 2);
    if (values.length % 2 === 1) {
      return values[middle];
    }
    return (values[middle - 1] + values[middle]) / 2;
  }

  private static assertPixelCount(width: number, height: number, maximum: number, label: string): void {
    const pixelCount = width * height;
    if (!Number.isFinite(pixelCount) || width <= 0 || height <= 0 || pixelCount > maximum) {
      throw new WorkflowExecutionError(
        'WORKING_SET_TOO_LARGE',
        `${label}需要处理 ${width} × ${height} 像素，超过当前 Pad 本地引擎的 ` +
        `${maximum} 像素安全上限；请缩小素材后重试`,
        true
      );
    }
  }

  private static assertWorkingBytes(bytes: number, label: string): void {
    if (!Number.isFinite(bytes) || bytes <= 0 || bytes > MAX_WORKING_BYTES) {
      const megabytes = Math.ceil(bytes / 1024 / 1024);
      throw new WorkflowExecutionError(
        'WORKING_SET_TOO_LARGE',
        `${label}预计需要约 ${megabytes} MB 像素内存，超过当前 ${MAX_WORKING_BYTES / 1024 / 1024} MB 安全上限`,
        true
      );
    }
  }

  private static stageIndex(envelope: WorkflowExecutionEnvelope, phase: string): number {
    for (let index = 0; index < envelope.contract.stages.length; index += 1) {
      if (envelope.contract.stages[index].stageId === phase) {
        return index;
      }
    }
    return phase === 'ready' ? -1 : -2;
  }

  private static unionStrings(left: string[], right: string[]): string[] {
    const result: string[] = [];
    for (let index = 0; index < left.length; index += 1) {
      if (result.indexOf(left[index]) < 0) {
        result.push(left[index]);
      }
    }
    for (let index = 0; index < right.length; index += 1) {
      if (result.indexOf(right[index]) < 0) {
        result.push(right[index]);
      }
    }
    return result;
  }

  private static assetIds(envelope: WorkflowExecutionEnvelope): string[] {
    const ids: string[] = [];
    for (let index = 0; index < envelope.assetSet.assets.length; index += 1) {
      ids.push(envelope.assetSet.assets[index].assetId);
    }
    return ids;
  }

  private static firstAssetIds(envelope: WorkflowExecutionEnvelope, count: number): string[] {
    const ids: string[] = [];
    const accepted = Math.min(count, envelope.assetSet.assets.length);
    for (let index = 0; index < accepted; index += 1) {
      ids.push(envelope.assetSet.assets[index].assetId);
    }
    return ids;
  }

  private static padNumber(value: number, width: number): string {
    let result = `${value}`;
    while (result.length < width) {
      result = `0${result}`;
    }
    return result;
  }

  private static yieldToEventLoop(): Promise<void> {
    return new Promise<void>((resolve: () => void) => {
      setTimeout(resolve, 0);
    });
  }
}
