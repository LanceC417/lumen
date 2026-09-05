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
export class FocusStackWorkflowExecutor {
  static async execute(context: common.Context, envelope: WorkflowExecutionEnvelope,
    state: EngineCheckpointState): Promise<WorkflowExecutionResult> {
    const prepared = await WorkflowRasterService.prepareCommonRaster(context, envelope, state);
    const offsets = await WorkflowRasterService.prepareTranslations(context, envelope, prepared, state, 'align');
    const crop = WorkflowRasterService.commonCrop(prepared.descriptors, offsets);
    WorkflowRasterService.assertPixelCount(crop.width, crop.height, MAX_SINGLE_IMAGE_PIXELS, '景深合成');
    WorkflowRasterService.assertStripedDecodeBudget(crop.width, crop.height, '景深合成');
    state.width = crop.width;
    state.height = crop.height;
    const smoothing = (envelope.task.parameters.focusDepthSmoothing === undefined
      ? 35 : envelope.task.parameters.focusDepthSmoothing) / 100;
    const scratchPaths: string[] = [];
    try {
      const stores = await WorkflowRasterService.spoolAlignedFrames(
        context, envelope, prepared, offsets, crop, state, 'focus', scratchPaths
      );
      const rawOutput = WorkflowExecutionRuntimeService.scratchPath(state, 'focus-result', 'rgba');
      scratchPaths.push(rawOutput);
      const focusMapRaw = WorkflowExecutionRuntimeService.scratchPath(state, 'focus-source-map', 'rgba');
      scratchPaths.push(focusMapRaw);
      await FocusStackWorkflowExecutor.focusStackStriped(
        context, envelope, stores, rawOutput, focusMapRaw, smoothing, state
      );
      await WorkflowExecutionRuntimeService.report(
        context, envelope, 'blend', 1, 1, '清晰区域已按条带完成边缘平滑融合',
        WorkflowRasterService.assetIds(envelope), [], state
      );
      const outputPath = `${state.outputDirectory}/focus-stack-${envelope.job.jobId}.png`;
      await WorkflowRasterService.writeStripedPng(
        context, envelope, rawOutput, outputPath, crop.width, crop.height, state
      );
      const focusMapPath = `${state.outputDirectory}/focus-source-map-${envelope.job.jobId}.png`;
      await WorkflowRasterService.writeStripedPng(
        context, envelope, focusMapRaw, focusMapPath, crop.width, crop.height, state
      );
      const alignmentManifestPath = WorkflowAlignmentManifestService.writeSourceFrameAlignmentManifest(
        envelope, prepared, offsets, crop, state, 'focus-stack'
      );
      await WorkflowExecutionRuntimeService.report(
        context, envelope, 'write', 1, 1, '景深合成结果已按条带写入本地文件',
        WorkflowRasterService.assetIds(envelope), [outputPath, focusMapPath, alignmentManifestPath], state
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
      WorkflowExecutionRuntimeService.removeScratchFiles(scratchPaths);
    }
  }

  static async focusStackStriped(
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
          const frame = WorkflowExecutionRuntimeService.readRawRows(stores[frameIndex], haloStart, haloRows);
          for (let localY = 0; localY < rowCount; localY += 1) {
            const haloY = startRow + localY - haloStart;
            for (let x = 0; x < width; x += 1) {
              const pixel = localY * width + x;
              const sourceOffset = (haloY * width + x) * 4;
              const targetOffset = pixel * 4;
              const score = FocusStackWorkflowExecutor.alignedFocusScore(frame, width, haloRows, x, haloY);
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
          await WorkflowExecutionRuntimeService.cooperate(context, envelope.job.jobId, state.outputDirectory);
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
            output[offset + channel] = WorkflowRasterService.byte(
              bestPixels[offset + channel] * bestWeight + secondPixels[offset + channel] * (1 - bestWeight)
            );
          }
          const mapOffset = pixel * 4;
          const sourceIndex = bestSourceIndex[pixel];
          const hue = stores.length <= 1 ? 0 : sourceIndex / Math.max(1, stores.length - 1);
          const color = FocusStackWorkflowExecutor.focusSourceColor(hue);
          focusMap[mapOffset] = color[0];
          focusMap[mapOffset + 1] = color[1];
          focusMap[mapOffset + 2] = color[2];
          focusMap[mapOffset + 3] = bestPixels[mapOffset + 3] === 0 ? 0 : 255;
        }
        WorkflowRasterService.normalizeAlphaStripe(output);
        WorkflowExecutionRuntimeService.writeAllBytes(target.fd, output);
        WorkflowExecutionRuntimeService.writeAllBytes(focusTarget.fd, focusMap);
        completedStripes += 1;
        await WorkflowExecutionRuntimeService.report(
          context, envelope, 'focus-map', completedStripes, stripeCount,
          `已计算并融合 ${completedStripes} / ${stripeCount} 个景深条带`,
          WorkflowRasterService.assetIds(envelope), [], state
        );
      }
      fileIo.fsyncSync(target.fd);
      fileIo.closeSync(target);
      target = undefined;
      fileIo.fsyncSync(focusTarget.fd);
      fileIo.closeSync(focusTarget);
      focusTarget = undefined;
      WorkflowExecutionRuntimeService.assertRawSize(rawOutput, width, height, 4);
      WorkflowExecutionRuntimeService.assertRawSize(focusMapRawOutput, width, height, 4);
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

  static focusSourceColor(position: number): number[] {
    const clamped = Math.max(0, Math.min(1, position));
    if (clamped < 1 / 3) {
      const local = clamped * 3;
      return [0, WorkflowRasterService.byte(local * 255), 255];
    }
    if (clamped < 2 / 3) {
      const local = (clamped - 1 / 3) * 3;
      return [WorkflowRasterService.byte(local * 255), 255, WorkflowRasterService.byte((1 - local) * 255)];
    }
    const local = (clamped - 2 / 3) * 3;
    return [255, WorkflowRasterService.byte((1 - local) * 255), 0];
  }

  /**
   * 清晰度评分必须先确认中心样本被观测到。对齐后的透明缺口不是“更清晰的黑色细节”：
   * 直接把 alpha=0 的零值与不透明邻居相减会产生极大的梯度/拉普拉斯响应，使缺口
   * 以最高置信度胜出，最终把真实像素替换成空洞。返回 0 表示该帧在此处没有观测，
   * 任何有效候选（最小分 0.0001）都能胜过它。
   */
  static alignedFocusScore(
    pixels: Uint8Array,
    width: number,
    height: number,
    x: number,
    y: number
  ): number {
    if (!FocusStackWorkflowExecutor.alignedCovered(pixels, width, height, x, y)) return 0;
    const center = FocusStackWorkflowExecutor.alignedLuma(pixels, width, height, x, y, 0);
    // 无效邻居用中心值代入，等价于有效域边界的复制式外推；这样有效域边缘
    // 不会被当成真实强边缘，而真实纹理边缘仍然正常计分。
    const left = FocusStackWorkflowExecutor.alignedLuma(pixels, width, height, Math.max(0, x - 1), y, center);
    const right = FocusStackWorkflowExecutor.alignedLuma(
      pixels, width, height, Math.min(width - 1, x + 1), y, center);
    const up = FocusStackWorkflowExecutor.alignedLuma(pixels, width, height, x, Math.max(0, y - 1), center);
    const down = FocusStackWorkflowExecutor.alignedLuma(
      pixels, width, height, x, Math.min(height - 1, y + 1), center);
    return Math.abs(right - left) + Math.abs(down - up) +
      Math.abs(4 * center - left - right - up - down) * 1.5 + 0.0001;
  }

  static alignedCovered(
    pixels: Uint8Array,
    width: number,
    height: number,
    x: number,
    y: number
  ): boolean {
    const clampedX = Math.max(0, Math.min(width - 1, x));
    const clampedY = Math.max(0, Math.min(height - 1, y));
    return pixels[(clampedY * width + clampedX) * 4 + 3] > 0;
  }

  static alignedLuma(
    pixels: Uint8Array,
    width: number,
    height: number,
    x: number,
    y: number,
    fallback: number = 0
  ): number {
    const clampedX = Math.max(0, Math.min(width - 1, x));
    const clampedY = Math.max(0, Math.min(height - 1, y));
    const offset = (clampedY * width + clampedX) * 4;
    if (pixels[offset + 3] === 0) return fallback;
    return WorkflowRasterService.luma(pixels[offset], pixels[offset + 1], pixels[offset + 2]);
  }
}
