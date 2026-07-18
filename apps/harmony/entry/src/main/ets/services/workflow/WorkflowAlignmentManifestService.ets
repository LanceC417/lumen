import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import {
  MilkyWayTransientDecision,
  LandscapeWorkflowKind,
  StackBlendMethod,
  StackIntent,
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
import { WorkflowJobService } from './WorkflowJobService';
import {
  WorkflowContinuousTaskService
} from './WorkflowContinuousTaskService';
import {
  EngineCheckpointState,
  WorkflowExecutionError,
  WorkflowExecutionRuntimeService,
  WorkflowRawRasterStore as RawRasterStore,
  WorkflowStopSignal
} from './WorkflowExecutionRuntimeService';
import {
  WorkflowTaskPoolError,
  WorkflowTaskPoolService
} from './WorkflowTaskPoolService';
import {
  planWorkflowStripe,
  WORKFLOW_MAX_SOURCE_PIXELS
} from './WorkflowStripeMath';
import {
  applyLongExposureSmoothing,
  removeMovingObjectsStripe,
  repairTrailGapsStripe,
  robustDenoiseStripe,
  StackModeOptions
} from './StackModeMath';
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
import { StarReductionWorkflowService } from './StarReductionWorkflowService';
import {
  CropRect,
  LumaThumbnail,
  PreparedRaster,
  RasterDescriptor,
  RasterFrame,
  TranslationOffset,
  WorkflowRasterService
} from './WorkflowRasterService';
import { WorkflowExecutionResult } from './WorkflowExecutionContracts';
import { PanoramaWorkflowService } from './PanoramaWorkflowService';
import { TimelapseWorkflowService } from './TimelapseWorkflowService';


const MAX_SINGLE_IMAGE_PIXELS: number = WORKFLOW_MAX_SOURCE_PIXELS;
const ROWS_PER_YIELD: number = 16;

interface PreparedGalaxyRaster extends PreparedRaster {
  skyThumbnails: LumaThumbnail[];
  groundThumbnails: LumaThumbnail[];
}

export interface TemporalLumaProxy {
  frames: Uint8Array[];
  width: number;
  height: number;
}

/** 从总协调器抽离的单一工作流执行器。 */
export class WorkflowAlignmentManifestService {
  static writeSourceFrameAlignmentManifest(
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
      const affine = WorkflowRasterService.alignmentAffine(descriptor, offset);
      const record: SourceFrameAlignmentTransform = {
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
        overlapRatio: offset.overlapRatio,
        mappingModel: offset.denseFlow === undefined ? 'AFFINE' : 'PROJECTIVE_DENSE'
      };
      if (offset.denseFlow !== undefined) {
        record.projectiveH = offset.denseFlow.projective.h.slice();
        record.denseColumns = offset.denseFlow.columns;
        record.denseRows = offset.denseFlow.rows;
        record.denseSpacingX = offset.denseFlow.spacingX;
        record.denseSpacingY = offset.denseFlow.spacingY;
        record.denseNodes = offset.denseFlow.nodes.slice();
      }
      sources.push(record);
    }
    const manifest: SourceFrameAlignmentManifest = {
      kind: 'lumen-source-frame-alignment',
      version: 2,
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
    WorkflowExecutionRuntimeService.atomicWriteText(path, JSON.stringify(manifest, null, 2));
    return path;
  }
}
