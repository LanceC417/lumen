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
import { toneMapHdrRgb } from './HdrToneMapMath';
import { hdrDeghostWeight, hdrMotionBrightness, hdrRelativeExposureScale } from './HdrExposureMath';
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

import { WorkflowAlignmentManifestService } from './WorkflowAlignmentManifestService';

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
export class HdrWorkflowExecutor {
  static async execute(context: common.Context, envelope: WorkflowExecutionEnvelope,
    state: EngineCheckpointState): Promise<WorkflowExecutionResult> {
    const prepared = await WorkflowRasterService.prepareCommonRaster(context, envelope, state);
    const offsets = await WorkflowRasterService.prepareTranslations(context, envelope, prepared, state, 'align');
    const crop = WorkflowRasterService.commonCrop(prepared.descriptors, offsets);
    WorkflowRasterService.assertPixelCount(crop.width, crop.height, MAX_SINGLE_IMAGE_PIXELS, 'HDR');
    WorkflowRasterService.assertStripedDecodeBudget(crop.width, crop.height, 'HDR');
    state.width = crop.width;
    state.height = crop.height;
    const referenceIndex = WorkflowRasterService.referenceIndex(envelope, prepared);
    const referenceMean = Math.max(0.0001, prepared.thumbnails[referenceIndex].linearMean);
    const exposureScales: number[] = prepared.thumbnails.map((thumbnail: LumaThumbnail): number =>
      hdrRelativeExposureScale(thumbnail.linearMean, referenceMean));
    const deghost = (envelope.task.parameters.hdrDeghostStrength === undefined
      ? 50 : envelope.task.parameters.hdrDeghostStrength) / 100;
    const compression = (envelope.task.parameters.hdrToneCompression === undefined
      ? 50 : envelope.task.parameters.hdrToneCompression) / 100;
    // 旧任务没有该字段时保持原有辐照度合成行为；新任务由 Catalog 默认选择加权曝光融合。
    const mergeMode = envelope.task.parameters.hdrMergeMode === 'natural-fusion'
      ? 'natural-fusion' : 'radiance-32f';
    const scratchPaths: string[] = [];
    try {
      const stores = await WorkflowRasterService.spoolAlignedFrames(
        context, envelope, prepared, offsets, crop, state, 'hdr', scratchPaths
      );
      const rawOutput = WorkflowExecutionRuntimeService.scratchPath(state, 'hdr-result', 'rgba');
      scratchPaths.push(rawOutput);
      const deghostMapRaw = WorkflowExecutionRuntimeService.scratchPath(state, 'hdr-deghost-map', 'rgba');
      scratchPaths.push(deghostMapRaw);
      let radianceOutputPath = '';
      if (mergeMode === 'natural-fusion') {
        await HdrWorkflowExecutor.mergeNaturalExposureFusionStriped(
          context, envelope, stores, referenceIndex, exposureScales,
          deghost, compression, rawOutput, deghostMapRaw, state
        );
      } else {
        const radiancePath = WorkflowExecutionRuntimeService.scratchPath(state, 'hdr-radiance', 'f32');
        scratchPaths.push(radiancePath);
        const logAverage = await HdrWorkflowExecutor.mergeHdrStriped(
          context, envelope, stores, referenceIndex, prepared, referenceMean,
          deghost, radiancePath, deghostMapRaw, state
        );
        await HdrWorkflowExecutor.toneMapHdrStriped(
          context, envelope, radiancePath, rawOutput, crop.width, crop.height,
          logAverage, compression, state
        );
        radianceOutputPath = `${state.outputDirectory}/hdr-radiance-${envelope.job.jobId}.pfm`;
        HdrWorkflowExecutor.writePfm32FromRaw(
          radiancePath, radianceOutputPath, crop.width, crop.height
        );
      }
      await WorkflowExecutionRuntimeService.report(
        context, envelope, 'tone-map', 1, 1, mergeMode === 'natural-fusion'
          ? '加权曝光融合已完成亮度、饱和度与运动区域权重合成'
          : '32F 浮点合成缓存已生成，并完成显示预览色调压缩',
        WorkflowRasterService.assetIds(envelope), [], state
      );
      const outputPath = `${state.outputDirectory}/hdr-${envelope.job.jobId}.png`;
      await WorkflowRasterService.writeStripedPng(
        context, envelope, rawOutput, outputPath, crop.width, crop.height, state
      );
      const deghostMapPath = `${state.outputDirectory}/hdr-deghost-map-${envelope.job.jobId}.png`;
      await WorkflowRasterService.writeStripedPng(
        context, envelope, deghostMapRaw, deghostMapPath, crop.width, crop.height, state
      );
      const alignmentManifestPath = WorkflowAlignmentManifestService.writeSourceFrameAlignmentManifest(
        envelope, prepared, offsets, crop, state, 'hdr'
      );
      await WorkflowExecutionRuntimeService.report(
        context, envelope, 'write', 1, 1, mergeMode === 'natural-fusion'
          ? '加权曝光融合结果已按条带写入本地文件'
          : 'HDR 显示预览与 32F PFM 合成缓存已写入本地',
        WorkflowRasterService.assetIds(envelope), radianceOutputPath === ''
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
      WorkflowExecutionRuntimeService.removeScratchFiles(scratchPaths);
    }
  }

  static async mergeHdrStriped(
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
    const plan = planWorkflowStripe(width, height, 48);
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
        const reference = WorkflowExecutionRuntimeService.readRawRows(stores[referenceIndex], startRow, rowCount);
        const referenceBrightness = HdrWorkflowExecutor.referenceMotionBrightness(reference);
        for (let frameIndex = 0; frameIndex < stores.length; frameIndex += 1) {
          const frame = frameIndex === referenceIndex
            ? reference
            : WorkflowExecutionRuntimeService.readRawRows(stores[frameIndex], startRow, rowCount);
          const exposureScale = hdrRelativeExposureScale(
            prepared.thumbnails[frameIndex].linearMean, referenceMean
          );
          for (let pixel = 0; pixel < pixelCount; pixel += 1) {
            const offset = pixel * 4;
            if (frame[offset + 3] === 0) continue;
            const r = frame[offset] / 255;
            const g = frame[offset + 1] / 255;
            const b = frame[offset + 2] / 255;
            const linearR = WorkflowRasterService.srgbToLinear(r);
            const linearG = WorkflowRasterService.srgbToLinear(g);
            const linearB = WorkflowRasterService.srgbToLinear(b);
            const luma = 0.2126 * r + 0.7152 * g + 0.0722 * b;
            const centered = luma - 0.5;
            let weight = Math.exp(-(centered * centered) / 0.08) + 0.001;
            if (frameIndex !== referenceIndex && reference[offset + 3] !== 0) {
              const remainingWeight = hdrDeghostWeight(referenceBrightness[pixel],
                0.2126 * linearR + 0.7152 * linearG + 0.0722 * linearB, exposureScale, deghost);
              weight *= remainingWeight;
              suppressionEvidence[pixel] = Math.max(suppressionEvidence[pixel], 1 - remainingWeight);
            }
            accumR[pixel] += linearR / exposureScale * weight;
            accumG[pixel] += linearG / exposureScale * weight;
            accumB[pixel] += linearB / exposureScale * weight;
            accumWeight[pixel] += weight;
          }
          await WorkflowExecutionRuntimeService.cooperate(context, envelope.job.jobId, state.outputDirectory);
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
        WorkflowExecutionRuntimeService.writeAllBytes(target.fd, new Uint8Array(radiance.buffer));
        WorkflowExecutionRuntimeService.writeAllBytes(
          deghostTarget.fd, HdrWorkflowExecutor.deghostDiagnosticStripe(suppressionEvidence)
        );
        completedStripes += 1;
        await WorkflowExecutionRuntimeService.report(
          context, envelope, 'merge', completedStripes, stripeCount,
          `已融合 ${completedStripes} / ${stripeCount} 个 HDR 条带`,
          WorkflowRasterService.assetIds(envelope), [], state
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
      WorkflowExecutionRuntimeService.assertRawSize(deghostMapRawOutput, width, height, 4);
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

  static async mergeNaturalExposureFusionStriped(
    context: common.Context,
    envelope: WorkflowExecutionEnvelope,
    stores: RawRasterStore[],
    referenceIndex: number,
    exposureScales: number[],
    deghost: number,
    naturalness: number,
    rawOutput: string,
    deghostMapRawOutput: string,
    state: EngineCheckpointState
  ): Promise<void> {
    const width = stores[0].width;
    const height = stores[0].height;
    const plan = planWorkflowStripe(width, height, 40);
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
        const reference = WorkflowExecutionRuntimeService.readRawRows(stores[referenceIndex], startRow, rowCount);
        const referenceBrightness = HdrWorkflowExecutor.referenceMotionBrightness(reference);
        for (let frameIndex = 0; frameIndex < stores.length; frameIndex += 1) {
          const frame = frameIndex === referenceIndex
            ? reference
            : WorkflowExecutionRuntimeService.readRawRows(stores[frameIndex], startRow, rowCount);
          for (let pixel = 0; pixel < pixelCount; pixel += 1) {
            const offset = pixel * 4;
            if (frame[offset + 3] === 0) {
              continue;
            }
            const r = frame[offset] / 255;
            const g = frame[offset + 1] / 255;
            const b = frame[offset + 2] / 255;
            const linearR = WorkflowRasterService.srgbToLinear(r);
            const linearG = WorkflowRasterService.srgbToLinear(g);
            const linearB = WorkflowRasterService.srgbToLinear(b);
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
            if (frameIndex !== referenceIndex && reference[offset + 3] !== 0) {
              const remainingWeight = hdrDeghostWeight(referenceBrightness[pixel],
                0.2126 * linearR + 0.7152 * linearG + 0.0722 * linearB,
                exposureScales[frameIndex], deghost);
              weight *= remainingWeight;
              suppressionEvidence[pixel] = Math.max(suppressionEvidence[pixel], 1 - remainingWeight);
            }
            accumR[pixel] += linearR * weight;
            accumG[pixel] += linearG * weight;
            accumB[pixel] += linearB * weight;
            accumWeight[pixel] += weight;
          }
          await WorkflowExecutionRuntimeService.cooperate(context, envelope.job.jobId, state.outputDirectory);
        }
        const output = new Uint8Array(pixelCount * 4);
        for (let pixel = 0; pixel < pixelCount; pixel += 1) {
          const weight = Math.max(0.0001, accumWeight[pixel]);
          const offset = pixel * 4;
          output[offset] = WorkflowRasterService.byte(
            WorkflowRasterService.linearToSrgb(accumR[pixel] / weight) * 255
          );
          output[offset + 1] = WorkflowRasterService.byte(
            WorkflowRasterService.linearToSrgb(accumG[pixel] / weight) * 255
          );
          output[offset + 2] = WorkflowRasterService.byte(
            WorkflowRasterService.linearToSrgb(accumB[pixel] / weight) * 255
          );
          output[offset + 3] = accumWeight[pixel] > 0 ? 255 : 0;
        }
        WorkflowExecutionRuntimeService.writeAllBytes(target.fd, output);
        WorkflowExecutionRuntimeService.writeAllBytes(
          deghostTarget.fd, HdrWorkflowExecutor.deghostDiagnosticStripe(suppressionEvidence)
        );
        completedStripes += 1;
        await WorkflowExecutionRuntimeService.report(
          context, envelope, 'merge', completedStripes, stripeCount,
          `已完成 ${completedStripes} / ${stripeCount} 个加权曝光融合条带`,
          WorkflowRasterService.assetIds(envelope), [], state
        );
      }
      fileIo.fsyncSync(target.fd);
      fileIo.closeSync(target);
      target = undefined;
      fileIo.fsyncSync(deghostTarget.fd);
      fileIo.closeSync(deghostTarget);
      deghostTarget = undefined;
      WorkflowExecutionRuntimeService.assertRawSize(rawOutput, width, height, 4);
      WorkflowExecutionRuntimeService.assertRawSize(deghostMapRawOutput, width, height, 4);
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

  static referenceMotionBrightness(reference: Uint8Array): Float32Array {
    // 每条带只缓存一份参考亮度；额外 4 B/像素计入两种融合模式的 48/40 B 条带预算。
    const brightness = new Float32Array(reference.length / 4);
    for (let pixel = 0; pixel < brightness.length; pixel += 1) {
      const offset = pixel * 4;
      brightness[pixel] = hdrMotionBrightness(
        0.2126 * WorkflowRasterService.srgbToLinear(reference[offset] / 255) +
        0.7152 * WorkflowRasterService.srgbToLinear(reference[offset + 1] / 255) +
        0.0722 * WorkflowRasterService.srgbToLinear(reference[offset + 2] / 255));
    }
    return brightness;
  }

  static deghostDiagnosticStripe(suppression: Float32Array): Uint8Array {
    const output = new Uint8Array(suppression.length * 4);
    for (let pixel = 0; pixel < suppression.length; pixel += 1) {
      const evidence = Math.max(0, Math.min(1, suppression[pixel]));
      const offset = pixel * 4;
      output[offset] = 255;
      output[offset + 1] = WorkflowRasterService.byte((1 - evidence) * 196);
      output[offset + 2] = 0;
      output[offset + 3] = WorkflowRasterService.byte(evidence * 230);
    }
    return output;
  }

  static writePfm32FromRaw(rawPath: string, outputPath: string, width: number, height: number): void {
    const header = new util.TextEncoder('utf-8').encodeInto(`PF\n${width} ${height}\n-1.0\n`);
    const temporaryPath = `${outputPath}.tmp-${util.generateRandomUUID()}`;
    let target: fileIo.File | undefined = undefined;
    try {
      target = fileIo.openSync(
        temporaryPath, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      WorkflowExecutionRuntimeService.writeAllBytes(target.fd, header);
      const rowBytes = width * 3 * 4;
      for (let row = height - 1; row >= 0; row -= 1) {
        WorkflowExecutionRuntimeService.writeAllBytes(
          target.fd, WorkflowExecutionRuntimeService.readExactBytes(rawPath, row * rowBytes, rowBytes)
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

  static async toneMapHdrStriped(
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
    const mapped: number[] = [0, 0, 0];
    let target: fileIo.File | undefined = undefined;
    try {
      target = fileIo.openSync(
        rawOutput, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      let completedStripes = 0;
      for (let startRow = 0; startRow < height; startRow += plan.rows) {
        const rowCount = Math.min(plan.rows, height - startRow);
        const pixelCount = width * rowCount;
        const sourceBytes = WorkflowExecutionRuntimeService.readExactBytes(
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
          toneMapHdrRgb(r, g, b, shoulder, mapped);
          const targetOffset = pixel * 4;
          output[targetOffset] = WorkflowRasterService.byte(
            WorkflowRasterService.linearToSrgb(mapped[0]) * 255
          );
          output[targetOffset + 1] = WorkflowRasterService.byte(
            WorkflowRasterService.linearToSrgb(mapped[1]) * 255
          );
          output[targetOffset + 2] = WorkflowRasterService.byte(
            WorkflowRasterService.linearToSrgb(mapped[2]) * 255
          );
          output[targetOffset + 3] = 255;
        }
        WorkflowExecutionRuntimeService.writeAllBytes(target.fd, output);
        completedStripes += 1;
        await WorkflowExecutionRuntimeService.report(
          context, envelope, 'tone-map', completedStripes, stripeCount,
          `已映射 ${completedStripes} / ${stripeCount} 个 HDR 条带`,
          WorkflowRasterService.assetIds(envelope), [], state
        );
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
