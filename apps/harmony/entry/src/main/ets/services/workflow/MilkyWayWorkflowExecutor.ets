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

import { StackWorkflowExecutor } from './StackWorkflowExecutor';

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
export class MilkyWayWorkflowExecutor {
  static async execute(context: common.Context, envelope: WorkflowExecutionEnvelope,
    state: EngineCheckpointState): Promise<WorkflowExecutionResult> {
    const prepared = await MilkyWayWorkflowExecutor.prepareGalaxyRaster(context, envelope, state);
    const referenceIndex = WorkflowRasterService.referenceIndex(envelope, prepared);
    const descriptor = prepared.descriptors[referenceIndex];
    let frame: RasterFrame;
    let skyCoverage: Uint8Array;
    const coordinateCandidates: WorkflowOutputCandidate[] = [];
    const scratchPaths: string[] = [];
    if (prepared.descriptors.length > 1) {
      const skyPrepared = MilkyWayWorkflowExecutor.galaxySubset(prepared, 'sky');
      const groundPrepared = MilkyWayWorkflowExecutor.galaxySubset(prepared, 'ground');
      const skyOffsets = await WorkflowRasterService.prepareTranslations(
        context, envelope, skyPrepared, state, 'align'
      );
      const groundOffsets = await WorkflowRasterService.prepareTranslations(
        context, envelope, groundPrepared, state, 'align'
      );
      const crop = MilkyWayWorkflowExecutor.commonGalaxyCrop(
        skyPrepared.descriptors, skyOffsets, groundPrepared.descriptors, groundOffsets
      );
      WorkflowRasterService.assertPixelCount(crop.width, crop.height, MAX_SINGLE_IMAGE_PIXELS, '银河双坐标堆栈');
      state.width = crop.width;
      state.height = crop.height;
      try {
        const skyStores = await WorkflowRasterService.spoolAlignedFrames(
          context, envelope, skyPrepared, skyOffsets, crop, state, 'galaxy-sky', scratchPaths
        );
        const skyRaw = WorkflowExecutionRuntimeService.scratchPath(state, 'galaxy-sky-stack', 'rgba');
        scratchPaths.push(skyRaw);
        const skyAssetIds: string[] = [];
        for (let index = 0; index < skyPrepared.descriptors.length; index += 1) {
          skyAssetIds.push(skyPrepared.descriptors[index].asset.assetId);
        }
        const transientSensitivity = envelope.task.parameters.milkyWayTransientSensitivity === undefined
          ? 65 : envelope.task.parameters.milkyWayTransientSensitivity;
        const transientProxy = await StackWorkflowExecutor.createTemporalLumaProxy(
          context, envelope, skyStores, state,
          StackWorkflowExecutor.temporalProxyLongEdge(skyStores.length, true)
        );
        const transientDetection = detectTransientTrailCandidates(
          transientProxy.frames, transientProxy.width, transientProxy.height, skyAssetIds, transientSensitivity
        );
        await WorkflowExecutionRuntimeService.report(
          context, envelope, 'accumulate', 1, 2,
          skyStores.length < 3
            ? '少于 3 张星空帧，无法可靠区分瞬态轨迹与固定星点，未生成候选'
            : (transientDetection.candidates.length === 0
              ? '未发现达到时序离群与细长形态阈值的星空轨迹候选'
              : `检测到 ${transientDetection.candidates.length} 个星空轨迹候选，已应用逐项决定`),
          skyAssetIds, [], state
        );
        const transientSeparateRaw = WorkflowExecutionRuntimeService.scratchPath(
          state, 'galaxy-transient-separate', 'rgba'
        );
        scratchPaths.push(transientSeparateRaw);
        await MilkyWayWorkflowExecutor.stackTransientGalaxyStriped(
          context, envelope, skyStores, skyRaw, transientSeparateRaw, transientDetection, state
        );

        const groundStores = await WorkflowRasterService.spoolAlignedFrames(
          context, envelope, groundPrepared, groundOffsets, crop, state, 'galaxy-ground', scratchPaths
        );
        const groundRaw = WorkflowExecutionRuntimeService.scratchPath(state, 'galaxy-ground-stack', 'rgba');
        scratchPaths.push(groundRaw);
        await StackWorkflowExecutor.stackStriped(context, envelope, groundStores, groundRaw, 'average', state);

        skyCoverage = await MilkyWayWorkflowExecutor.createGalaxySkyCoverage(
          context, envelope, descriptor, crop, state
        );
        const compositeRaw = WorkflowExecutionRuntimeService.scratchPath(state, 'galaxy-composite', 'rgba');
        scratchPaths.push(compositeRaw);
        await MilkyWayWorkflowExecutor.compositeGalaxyStriped(
          context, envelope, skyRaw, groundRaw, compositeRaw, skyCoverage, crop.width, crop.height, state
        );

        const skyPath = `${state.outputDirectory}/milky-way-sky-stack-${envelope.job.jobId}.png`;
        const groundPath = `${state.outputDirectory}/milky-way-ground-stack-${envelope.job.jobId}.png`;
        await WorkflowRasterService.writeStripedPng(
          context, envelope, skyRaw, skyPath, crop.width, crop.height, state
        );
        await WorkflowRasterService.writeStripedPng(
          context, envelope, groundRaw, groundPath, crop.width, crop.height, state
        );
        const transientManifestPath = MilkyWayWorkflowExecutor.writeTransientCandidateManifest(
          envelope, state, transientDetection, crop.width, crop.height
        );
        coordinateCandidates.push(
          { role: 'milky-way-sky-stack', uri: skyPath, mimeType: 'image/png' },
          { role: 'milky-way-ground-stack', uri: groundPath, mimeType: 'image/png' },
          { role: 'milky-way-transient-candidate-manifest', uri: transientManifestPath,
            mimeType: 'application/json' }
        );
        if (transientDetection.candidates.length > 0) {
          const transientOverlayRaw = WorkflowExecutionRuntimeService.scratchPath(
            state, 'galaxy-transient-candidates', 'rgba'
          );
          scratchPaths.push(transientOverlayRaw);
          const transientOverlayPath =
            `${state.outputDirectory}/milky-way-transient-candidates-${envelope.job.jobId}.png`;
          await MilkyWayWorkflowExecutor.writeTransientCandidateOverlayRaw(
            context, envelope, transientDetection, transientOverlayRaw, crop.width, crop.height, state
          );
          await WorkflowRasterService.writeStripedPng(
            context, envelope, transientOverlayRaw, transientOverlayPath, crop.width, crop.height, state
          );
          coordinateCandidates.push({
            role: 'milky-way-transient-candidate-overlay',
            uri: transientOverlayPath,
            mimeType: 'image/png'
          });
        }
        if (MilkyWayWorkflowExecutor.hasSeparateTransientOutput(
          transientDetection, envelope.task.parameters.milkyWayTransientDecisions
        )) {
          const transientSeparatePath =
            `${state.outputDirectory}/milky-way-transient-separate-${envelope.job.jobId}.png`;
          await WorkflowRasterService.writeStripedPng(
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
          pixels: WorkflowExecutionRuntimeService.readRawRows(
            { path: compositeRaw, width: crop.width, height: crop.height }, 0, crop.height
          ),
          width: crop.width,
          height: crop.height
        };
      } finally {
        WorkflowExecutionRuntimeService.removeScratchFiles(scratchPaths);
      }
      await WorkflowExecutionRuntimeService.report(
        context, envelope, 'accumulate', 2, 2,
        `星空与地景已分别配准、堆栈，并通过天空边界重新合成`,
        WorkflowRasterService.assetIds(envelope), [], state
      );
    } else {
      WorkflowRasterService.assertPixelCount(
        descriptor.width, descriptor.height, MAX_SINGLE_IMAGE_PIXELS, '银河缩星'
      );
      frame = await WorkflowRasterService.decodeRaster(descriptor, descriptor.width, descriptor.height);
      state.width = frame.width;
      state.height = frame.height;
      skyCoverage = await MilkyWayWorkflowExecutor.createGalaxySkyCoverage(
        context, envelope, descriptor, { x: 0, y: 0, width: frame.width, height: frame.height }, state
      );
    }
    WorkflowRasterService.assertWorkingBytes(
      frame.width * frame.height * 14 + WorkflowRasterService.thumbnailBytes(prepared) * 3, '银河缩星'
    );
    state.width = frame.width;
    state.height = frame.height;
    const boundaryRawPath = WorkflowExecutionRuntimeService.scratchPath(state, 'milky-way-sky-boundary', 'rgba');
    const boundaryOutputPath = `${state.outputDirectory}/milky-way-sky-boundary-${envelope.job.jobId}.png`;
    try {
      await MilkyWayWorkflowExecutor.writeCoverageMaskRaw(
        context, envelope, skyCoverage, boundaryRawPath, frame.width, frame.height, state
      );
      await WorkflowRasterService.writeStripedPng(
        context, envelope, boundaryRawPath, boundaryOutputPath, frame.width, frame.height, state
      );
    } finally {
      WorkflowExecutionRuntimeService.removeScratchFiles([boundaryRawPath]);
    }
    coordinateCandidates.push({
      role: 'milky-way-sky-boundary-mask', uri: boundaryOutputPath, mimeType: 'image/png'
    });
    const radius = envelope.task.parameters.starReductionRadius === undefined
      ? 2 : envelope.task.parameters.starReductionRadius;
    const stars = await StarReductionWorkflowService.detectStars(
      context, envelope.job.jobId, frame.pixels, frame.width, frame.height,
      radius, state.outputDirectory, skyCoverage
    );
    if (stars.length === 0) {
      throw new WorkflowExecutionError(
        'NO_STARS_DETECTED',
        '画面中没有检测到满足亮度与局部对比条件的星点，未对背景或高光区域做替代处理',
        true
      );
    }
    await WorkflowExecutionRuntimeService.report(
      context, envelope, 'detect-stars', stars.length, stars.length,
      `检测到 ${stars.length} 个可缩减星点`, WorkflowRasterService.assetIds(envelope), [], state
    );
    const strength = (envelope.task.parameters.starReductionStrength === undefined
      ? 45 : envelope.task.parameters.starReductionStrength) / 100;
    const reduced = await StarReductionWorkflowService.reduceStars(
      context, envelope.job.jobId, frame.pixels, frame.width, frame.height,
      stars, radius, strength, state.outputDirectory
    );
    await WorkflowExecutionRuntimeService.report(
      context, envelope, 'reduce-stars', stars.length, stars.length,
      `已局部缩减 ${stars.length} 个星点`, WorkflowRasterService.assetIds(envelope), [], state
    );
    const reconstructed = await StarReductionWorkflowService.reconstructBackground(
      context, envelope.job.jobId, frame.pixels, reduced.pixels, reduced.mask,
      frame.width, frame.height, state.outputDirectory
    );
    await WorkflowExecutionRuntimeService.report(
      context, envelope, 'reconstruct', 1, 1, '星点边缘已与原始背景平滑重建',
      WorkflowRasterService.assetIds(envelope), [], state
    );
    const outputPath = `${state.outputDirectory}/star-reduction-${envelope.job.jobId}.png`;
    await WorkflowRasterService.writePng(
      outputPath, reconstructed, frame.width, frame.height, envelope.task.parameters.outputColorProfile
    );
    const maskRawPath = WorkflowExecutionRuntimeService.scratchPath(state, 'star-reduction-mask', 'rgba');
    const maskOutputPath = `${state.outputDirectory}/star-reduction-mask-${envelope.job.jobId}.png`;
    try {
      await MilkyWayWorkflowExecutor.writeMaskOverlayRaw(
        context, envelope, reduced.mask, maskRawPath, frame.width, frame.height, state
      );
      await WorkflowRasterService.writeStripedPng(
        context, envelope, maskRawPath, maskOutputPath, frame.width, frame.height, state
      );
    } finally {
      WorkflowExecutionRuntimeService.removeScratchFiles([maskRawPath]);
    }
    await WorkflowExecutionRuntimeService.report(
      context, envelope, 'write', 1, 1, '缩星结果已写入本地文件',
      WorkflowRasterService.assetIds(envelope), [outputPath, maskOutputPath], state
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

  static async prepareGalaxyRaster(context: common.Context, envelope: WorkflowExecutionEnvelope,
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
    const alignmentLongEdge = WorkflowRasterService.alignmentLongEdge(envelope.assetSet.assets.length);
    for (let index = 0; index < envelope.assetSet.assets.length; index += 1) {
      await WorkflowExecutionRuntimeService.cooperate(context, envelope.job.jobId, state.outputDirectory);
      const descriptor = await WorkflowRasterService.inspectRaster(envelope.assetSet.assets[index]);
      if (index > 0 && (descriptor.width !== descriptors[0].width ||
        descriptor.height !== descriptors[0].height)) {
        throw new WorkflowExecutionError(
          'DIMENSIONS_MISMATCH',
          `${descriptor.asset.displayName} 的尺寸与银河参考帧不一致，无法建立共享星地边界`,
          true
        );
      }
      WorkflowRasterService.assertPixelCount(
        descriptor.width, descriptor.height, MAX_SINGLE_IMAGE_PIXELS, descriptor.asset.displayName
      );
      const thumbSize = WorkflowRasterService.fitLongEdge(
        descriptor.width, descriptor.height, alignmentLongEdge
      );
      const frame = await WorkflowRasterService.decodeRaster(descriptor, thumbSize.width, thumbSize.height);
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
        skyStarCoverage[pixel] = WorkflowRasterService.byte(
          starCoverage[pixel] * skyCoverage[pixel] / 255
        );
      }
      descriptors.push(descriptor);
      thumbnails.push(WorkflowRasterService.toLumaThumbnail(frame));
      skyThumbnails.push(MilkyWayWorkflowExecutor.toMaskedLumaThumbnail(frame, skyStarCoverage));
      groundThumbnails.push(MilkyWayWorkflowExecutor.toMaskedLumaThumbnail(frame, groundCoverage));
      await WorkflowExecutionRuntimeService.report(
        context, envelope, 'decode', index + 1, envelope.assetSet.assets.length,
        `已分析 ${index + 1} / ${envelope.assetSet.assets.length} 张素材的星点与地景结构`,
        WorkflowRasterService.firstAssetIds(envelope, index + 1), [], state
      );
    }
    return { descriptors, thumbnails, skyThumbnails, groundThumbnails };
  }

  static toMaskedLumaThumbnail(frame: RasterFrame, coverage: Uint8Array): LumaThumbnail {
    if (coverage.length !== frame.width * frame.height) {
      throw new WorkflowExecutionError('GALAXY_MASK_INVALID', '银河配准特征与缩略图尺寸不一致', false);
    }
    const pixels = new Float32Array(coverage.length);
    let sum = 0;
    let linearSum = 0;
    let weightSum = 0;
    for (let index = 0; index < coverage.length; index += 1) {
      const offset = index * 4;
      const weight = coverage[index] / 255;
      const luma = (frame.pixels[offset] * 0.2126 + frame.pixels[offset + 1] * 0.7152 +
        frame.pixels[offset + 2] * 0.0722) / 255;
      pixels[index] = luma * weight;
      sum += luma * weight;
      linearSum += (
        WorkflowRasterService.srgbToLinear(frame.pixels[offset] / 255) * 0.2126 +
        WorkflowRasterService.srgbToLinear(frame.pixels[offset + 1] / 255) * 0.7152 +
        WorkflowRasterService.srgbToLinear(frame.pixels[offset + 2] / 255) * 0.0722
      ) * weight;
      weightSum += weight;
    }
    return {
      pixels,
      width: frame.width,
      height: frame.height,
      mean: sum / Math.max(1, weightSum),
      linearMean: linearSum / Math.max(1, weightSum)
    };
  }

  static galaxySubset(prepared: PreparedGalaxyRaster, coordinate: 'sky' | 'ground'): PreparedRaster {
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

  static commonGalaxyCrop(skyDescriptors: RasterDescriptor[], skyOffsets: TranslationOffset[],
    groundDescriptors: RasterDescriptor[], groundOffsets: TranslationOffset[]): CropRect {
    return WorkflowRasterService.commonCropForGroups(
      [skyDescriptors, groundDescriptors],
      [skyOffsets, groundOffsets],
      'GALAXY_COMMON_CROP_EMPTY',
      '星空与地景两套相似变换配准后的共同画面过小，无法安全重组'
    );
  }

  static async createGalaxySkyCoverage(context: common.Context, envelope: WorkflowExecutionEnvelope,
    descriptor: RasterDescriptor, crop: CropRect, state: EngineCheckpointState): Promise<Uint8Array> {
    const reference = await WorkflowRasterService.decodeRaster(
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
        await WorkflowExecutionRuntimeService.cooperate(context, envelope.job.jobId, state.outputDirectory);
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
    await WorkflowExecutionRuntimeService.report(
      context, envelope, 'accumulate', 1, 1,
      `已从参考帧生成可检查的天空边界（天空覆盖 ${Math.round(averageCoverage * 100)}%）`,
      WorkflowRasterService.assetIds(envelope), [], state
    );
    return cropped;
  }

  static async compositeGalaxyStriped(context: common.Context, envelope: WorkflowExecutionEnvelope,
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
        const sky = WorkflowExecutionRuntimeService.readRawRows(skyStore, startRow, rowCount);
        const ground = WorkflowExecutionRuntimeService.readRawRows(groundStore, startRow, rowCount);
        const output = new Uint8Array(sky.length);
        const coverageStart = startRow * width;
        for (let pixel = 0; pixel < width * rowCount; pixel += 1) {
          const weight = skyCoverage[coverageStart + pixel] / 255;
          const offset = pixel * 4;
          output[offset] = WorkflowRasterService.byte(sky[offset] * weight + ground[offset] * (1 - weight));
          output[offset + 1] = WorkflowRasterService.byte(
            sky[offset + 1] * weight + ground[offset + 1] * (1 - weight)
          );
          output[offset + 2] = WorkflowRasterService.byte(
            sky[offset + 2] * weight + ground[offset + 2] * (1 - weight)
          );
          output[offset + 3] = 255;
        }
        WorkflowExecutionRuntimeService.writeAllBytes(target.fd, output);
        await WorkflowExecutionRuntimeService.cooperate(context, envelope.job.jobId, state.outputDirectory);
      }
      fileIo.fsyncSync(target.fd);
      fileIo.closeSync(target);
      target = undefined;
      WorkflowExecutionRuntimeService.assertRawSize(outputRaw, width, height, 4);
    } finally {
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
        } catch (_error) {
        }
      }
    }
  }

  static async writeCoverageMaskRaw(context: common.Context, envelope: WorkflowExecutionEnvelope,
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
        WorkflowExecutionRuntimeService.writeAllBytes(target.fd, output);
        await WorkflowExecutionRuntimeService.cooperate(context, envelope.job.jobId, state.outputDirectory);
      }
      fileIo.fsyncSync(target.fd);
      fileIo.closeSync(target);
      target = undefined;
      WorkflowExecutionRuntimeService.assertRawSize(rawOutput, width, height, 4);
    } finally {
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
        } catch (_error) {
        }
      }
    }
  }

  static async writeMaskOverlayRaw(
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
        WorkflowExecutionRuntimeService.writeAllBytes(target.fd, output);
        await WorkflowExecutionRuntimeService.cooperate(context, envelope.job.jobId, state.outputDirectory);
      }
      fileIo.fsyncSync(target.fd);
      fileIo.closeSync(target);
      target = undefined;
      WorkflowExecutionRuntimeService.assertRawSize(rawOutput, width, height, 4);
    } finally {
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
        } catch (_error) {
        }
      }
    }
  }

  static async stackTransientGalaxyStriped(context: common.Context,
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
          samples.push(WorkflowExecutionRuntimeService.readRawRows(stores[frameIndex], startRow, rowCount));
          await WorkflowExecutionRuntimeService.cooperate(context, envelope.job.jobId, state.outputDirectory);
        }
        const output = new Uint8Array(width * rowCount * 4);
        const separate = new Uint8Array(output.length);
        composeTransientAwareGalaxyStripe(
          samples, output, separate, width, startRow, width, height, detection,
          envelope.task.parameters.milkyWayTransientDecisions
        );
        WorkflowRasterService.normalizeAlphaStripe(output);
        WorkflowExecutionRuntimeService.writeAllBytes(target.fd, output);
        // separate 保留真实透明度，不调用会把半透明像素强制变为不透明的 normalizeAlphaStripe。
        WorkflowExecutionRuntimeService.writeAllBytes(separateTarget.fd, separate);
        completedStripes += 1;
        await WorkflowExecutionRuntimeService.report(
          context, envelope, 'accumulate', completedStripes, stripeCount,
          `已完成 ${completedStripes} / ${stripeCount} 个轨迹决定感知的星空堆栈条带`,
          WorkflowRasterService.assetIds(envelope), [], state
        );
      }
      fileIo.fsyncSync(target.fd);
      fileIo.fsyncSync(separateTarget.fd);
      fileIo.closeSync(target);
      fileIo.closeSync(separateTarget);
      target = undefined;
      separateTarget = undefined;
      WorkflowExecutionRuntimeService.assertRawSize(rawOutput, width, height, 4);
      WorkflowExecutionRuntimeService.assertRawSize(separateRawOutput, width, height, 4);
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

  static temporalManifestItem(candidate: TemporalRegionCandidate, label: string,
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

  static writeTransientCandidateManifest(envelope: WorkflowExecutionEnvelope,
    state: EngineCheckpointState, detection: TransientTrailDetection,
    outputWidth: number, outputHeight: number): string {
    const candidates: TemporalCandidateManifestItem[] = [];
    for (let index = 0; index < detection.candidates.length; index += 1) {
      candidates.push(MilkyWayWorkflowExecutor.temporalManifestItem(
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
    WorkflowExecutionRuntimeService.atomicWriteText(path, JSON.stringify(manifest, null, 2));
    return path;
  }

  static hasSeparateTransientOutput(detection: TransientTrailDetection,
    decisions: MilkyWayTransientDecision[] | undefined): boolean {
    for (let index = 0; index < detection.candidates.length; index += 1) {
      if (resolveTransientDecision(detection.candidates[index].candidateId, decisions) === 'separate-output') {
        return true;
      }
    }
    return false;
  }

  static async writeTransientCandidateOverlayRaw(context: common.Context,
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
        WorkflowExecutionRuntimeService.writeAllBytes(target.fd, output);
        await WorkflowExecutionRuntimeService.cooperate(context, envelope.job.jobId, state.outputDirectory);
      }
      fileIo.fsyncSync(target.fd);
      fileIo.closeSync(target);
      target = undefined;
      WorkflowExecutionRuntimeService.assertRawSize(rawOutput, width, height, 4);
    } finally {
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
        } catch (_error) {
        }
      }
    }
  }
}
