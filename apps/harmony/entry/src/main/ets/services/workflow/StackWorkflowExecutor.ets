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
  WORKFLOW_MAX_SOURCE_PIXELS,
  WORKFLOW_STRIPE_WORKING_BUDGET_BYTES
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
export class StackWorkflowExecutor {
  static async execute(context: common.Context, envelope: WorkflowExecutionEnvelope,
    state: EngineCheckpointState): Promise<WorkflowExecutionResult> {
    const prepared = await WorkflowRasterService.prepareCommonRaster(context, envelope, state);
    const offsets = await WorkflowRasterService.prepareTranslations(context, envelope, prepared, state, 'align');
    const crop = WorkflowRasterService.commonCrop(prepared.descriptors, offsets);
    WorkflowRasterService.assertPixelCount(crop.width, crop.height, MAX_SINGLE_IMAGE_PIXELS, '堆栈');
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
      const stores = await WorkflowRasterService.spoolAlignedFrames(
        context, envelope, prepared, offsets, crop, state, 'stack', scratchPaths
      );
      let motionDetection: MotionObjectDetection | undefined = undefined;
      if (intent === 'remove-people') {
        const sourceAssetIds: string[] = [];
        for (let index = 0; index < prepared.descriptors.length; index += 1) {
          sourceAssetIds.push(prepared.descriptors[index].asset.assetId);
        }
        const proxy = await StackWorkflowExecutor.createTemporalLumaProxy(
          context, envelope, stores, state, StackWorkflowExecutor.temporalProxyLongEdge(stores.length, false)
        );
        motionDetection = detectMotionObjectCandidates(
          proxy.frames, proxy.width, proxy.height, sourceAssetIds, stackOptions.objectSensitivity
        );
        await WorkflowExecutionRuntimeService.report(
          context, envelope, 'accumulate', 1, 1,
          motionDetection.candidates.length === 0
            ? '未发现达到阈值且可逐项确认的运动区域候选'
            : `检测到 ${motionDetection.candidates.length} 个运动区域候选，已应用逐项保留/删除决定`,
          WorkflowRasterService.assetIds(envelope), [], state
        );
      }
      const rawOutput = WorkflowExecutionRuntimeService.scratchPath(state, 'stack-result', 'rgba');
      scratchPaths.push(rawOutput);
      await StackWorkflowExecutor.stackStriped(
        context, envelope, stores, rawOutput, effectiveMethod, state, intent,
        WorkflowRasterService.referenceIndex(envelope, prepared), stackOptions, motionDetection
      );
      await WorkflowExecutionRuntimeService.report(
        context, envelope, 'normalize', 1, 1, `${intentLabel}像素已规范为非预乘 RGBA 输出`,
        WorkflowRasterService.assetIds(envelope), [], state
      );
      const outputPath = `${state.outputDirectory}/stack-${envelope.job.jobId}.png`;
      await WorkflowRasterService.writeStripedPng(
        context, envelope, rawOutput, outputPath, crop.width, crop.height, state
      );
      const outputCandidates: WorkflowOutputCandidate[] = [
        { role: 'stack-result', uri: outputPath, mimeType: 'image/png' }
      ];
      const writtenPaths: string[] = [outputPath];
      if (motionDetection !== undefined) {
        const manifestPath = StackWorkflowExecutor.writeMotionCandidateManifest(
          envelope, state, motionDetection, crop.width, crop.height
        );
        const overlayRaw = WorkflowExecutionRuntimeService.scratchPath(state, 'stack-motion-candidates', 'rgba');
        scratchPaths.push(overlayRaw);
        const overlayPath = `${state.outputDirectory}/stack-motion-candidates-${envelope.job.jobId}.png`;
        await StackWorkflowExecutor.writeMotionCandidateOverlayRaw(
          context, envelope, motionDetection, overlayRaw, crop.width, crop.height, state
        );
        await WorkflowRasterService.writeStripedPng(
          context, envelope, overlayRaw, overlayPath, crop.width, crop.height, state
        );
        outputCandidates.push(
          { role: 'stack-motion-candidate-manifest', uri: manifestPath, mimeType: 'application/json' },
          { role: 'stack-motion-candidate-overlay', uri: overlayPath, mimeType: 'image/png' }
        );
        writtenPaths.push(manifestPath, overlayPath);
      }
      await WorkflowExecutionRuntimeService.report(
        context, envelope, 'write', 1, 1, `${intentLabel}结果已按条带写入本地文件`,
        WorkflowRasterService.assetIds(envelope), writtenPaths, state
      );
      return { candidates: outputCandidates };
    } finally {
      WorkflowExecutionRuntimeService.removeScratchFiles(scratchPaths);
    }
  }

  static temporalProxyLongEdge(frameCount: number, galaxy: boolean): number {
    if (galaxy) {
      return frameCount <= 20 ? 384 : (frameCount <= 60 ? 256 : 192);
    }
    return frameCount <= 20 ? 384 : (frameCount <= 100 ? 256 : (frameCount <= 300 ? 160 : 128));
  }

  static async createTemporalLumaProxy(context: common.Context, envelope: WorkflowExecutionEnvelope,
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
            const read = fileIo.readSync(source.fd, buffer, { length: buffer.byteLength });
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
            proxy[targetY * width + targetX] = WorkflowRasterService.byte(
              WorkflowRasterService.luma(row[offset], row[offset + 1], row[offset + 2])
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
      await WorkflowExecutionRuntimeService.cooperate(context, envelope.job.jobId, state.outputDirectory);
    }
    return { frames, width, height };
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

  static writeMotionCandidateManifest(envelope: WorkflowExecutionEnvelope,
    state: EngineCheckpointState, detection: MotionObjectDetection,
    outputWidth: number, outputHeight: number): string {
    const candidates: TemporalCandidateManifestItem[] = [];
    for (let index = 0; index < detection.candidates.length; index += 1) {
      candidates.push(StackWorkflowExecutor.temporalManifestItem(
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
    WorkflowExecutionRuntimeService.atomicWriteText(path, JSON.stringify(manifest, null, 2));
    return path;
  }

  static async writeMotionCandidateOverlayRaw(context: common.Context,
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

  static async stackStriped(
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
    // 工作线程提交前会创建紧凑输入副本，因此来源像素必须计两份；20 字节余量覆盖
    // 输出、补缝快照、文件读写临时副本。大序列星轨逐帧读取时也按这份保守余量规划。
    const workingBytesPerPixel = taskPoolEligible
      ? Math.max(baseWorkingBytesPerPixel, stores.length * 8 + 20)
      : (intent === 'light-trails' ? Math.max(20, baseWorkingBytesPerPixel) : baseWorkingBytesPerPixel);
    const trailRadius = Math.max(0, Math.min(3, Math.round(options.trailGapRepairRadius)));
    const haloRows = intent === 'light-trails' && width > trailRadius * 2 && height > trailRadius * 2
      ? trailRadius : 0;
    const plan = planWorkflowStripe(width, height, workingBytesPerPixel,
      WORKFLOW_STRIPE_WORKING_BUDGET_BYTES, haloRows);
    const stripeCount = Math.ceil(height / plan.rows);
    let target: fileIo.File | undefined = undefined;
    try {
      target = fileIo.openSync(
        rawOutput, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      let completedStripes = 0;
      for (let startRow = 0; startRow < height; startRow += plan.rows) {
        const rowCount = Math.min(plan.rows, height - startRow);
        // 补缝只看原始融合结果的半径邻域，不递归传播。读取两侧真实行即可得到与整图
        // 相同的邻域；图像边界截断，不伪造重复行，也不把内部条带边界当成图像边界。
        const readStartRow = Math.max(0, startRow - haloRows);
        const readEndRow = Math.min(height, startRow + rowCount + haloRows);
        const readRowCount = readEndRow - readStartRow;
        const pixelCount = width * readRowCount;
        let output: Uint8Array;
        if (taskPoolEligible) {
          const samples: Uint8Array[] = [];
          for (let frameIndex = 0; frameIndex < stores.length; frameIndex += 1) {
            samples.push(WorkflowExecutionRuntimeService.readRawRows(stores[frameIndex], readStartRow, readRowCount));
            await WorkflowExecutionRuntimeService.cooperate(context, envelope.job.jobId, state.outputDirectory);
          }
          output = await StackWorkflowExecutor.fuseStackStripeInTaskPool(
            context, envelope, samples, width, readRowCount, method, intent, referenceIndex, options, state
          );
        } else if (sampleBased) {
          output = new Uint8Array(pixelCount * 4);
          const samples: Uint8Array[] = [];
          for (let frameIndex = 0; frameIndex < stores.length; frameIndex += 1) {
            samples.push(WorkflowExecutionRuntimeService.readRawRows(stores[frameIndex], readStartRow, readRowCount));
            await WorkflowExecutionRuntimeService.cooperate(context, envelope.job.jobId, state.outputDirectory);
          }
          if (intent === 'denoise') {
            robustDenoiseStripe(samples, output, pixelCount, options.outlierRejection);
          } else if (intent === 'remove-people') {
            if (motionDetection === undefined) {
              // 兼容只调用底层条带方法的旧任务；正常执行会先建立可逐项确认的候选清单。
              removeMovingObjectsStripe(samples, output, pixelCount, options.objectSensitivity);
            } else {
              composeMotionObjectStripe(
                samples, output, width, readStartRow, width, height, motionDetection,
                envelope.task.parameters.stackMotionObjectDecisions, options.objectSensitivity
              );
            }
          } else {
            StackWorkflowExecutor.medianStripe(samples, output, pixelCount);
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
            const sample = WorkflowExecutionRuntimeService.readRawRows(stores[frameIndex], readStartRow, readRowCount);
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
            await WorkflowExecutionRuntimeService.cooperate(context, envelope.job.jobId, state.outputDirectory);
          }
          if (sums !== undefined) {
            for (let pixel = 0; pixel < pixelCount; pixel += 1) {
              const count = Math.max(1, counts[pixel]);
              const offset = pixel * 4;
              output[offset] = WorkflowRasterService.byte(sums[offset] / count);
              output[offset + 1] = WorkflowRasterService.byte(sums[offset + 1] / count);
              output[offset + 2] = WorkflowRasterService.byte(sums[offset + 2] / count);
              output[offset + 3] = WorkflowRasterService.byte(sums[offset + 3] / count);
            }
          }
          if (intent === 'long-exposure' && referenceStripe !== undefined) {
            applyLongExposureSmoothing(output, referenceStripe, options.motionSmoothing);
          } else if (intent === 'light-trails') {
            repairTrailGapsStripe(output, width, readRowCount, options.trailGapRepairRadius);
          }
        }
        if (!taskPoolEligible) {
          WorkflowRasterService.normalizeAlphaStripe(output);
        }
        // 邻域参与计算但绝不重复落盘；视图不复制像素，底层写入可能产生的紧凑副本已计入预算。
        const coreOffset = (startRow - readStartRow) * width * 4;
        WorkflowExecutionRuntimeService.writeAllBytes(target.fd,
          output.subarray(coreOffset, coreOffset + rowCount * width * 4));
        completedStripes += 1;
        await WorkflowExecutionRuntimeService.report(
          context, envelope, 'accumulate', completedStripes, stripeCount,
          `已完成 ${completedStripes} / ${stripeCount} 个有界内存堆栈条带`,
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

  static async fuseStackStripeInTaskPool(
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
      await WorkflowExecutionRuntimeService.cooperate(context, envelope.job.jobId, state.outputDirectory);
      return output;
    } catch (error) {
      if ((error as WorkflowTaskPoolError).code === 'WORKFLOW_TASKPOOL_CANCELLED') {
        await WorkflowExecutionRuntimeService.cooperate(context, envelope.job.jobId, state.outputDirectory);
      }
      throw error as Error;
    }
  }

  static medianStripe(samples: Uint8Array[], output: Uint8Array, pixelCount: number): void {
    const values: number[] = [];
    for (let pixel = 0; pixel < pixelCount; pixel += 1) {
      const offset = pixel * 4;
      for (let channel = 0; channel < 4; channel += 1) {
        values.length = 0;
        for (let frameIndex = 0; frameIndex < samples.length; frameIndex += 1) {
          values.push(samples[frameIndex][offset + channel]);
        }
        WorkflowRasterService.insertionSort(values);
        output[offset + channel] = WorkflowRasterService.median(values);
      }
    }
  }
}
