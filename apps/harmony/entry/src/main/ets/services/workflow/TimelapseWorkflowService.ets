import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import {
  TimelapseBadFramePolicy,
  TimelapseKeyframe,
  WorkflowExecutionEnvelope,
  WorkflowOutputCandidate
} from '../../models/LandscapeWorkflow';
import {
  TimelapseVideoCancelToken,
  TimelapseVideoError,
  TimelapseVideoExportResult,
  TimelapseVideoFrame,
  TimelapseVideoProgress
} from '../../models/TimelapseVideoContracts';
import { createSkyMaskCoverage } from '../editor/SemanticMaskMath';
import { WorkflowExecutionResult } from './WorkflowExecutionContracts';
import {
  TimelapseBadFrameManifestRecord,
  TimelapseBrightnessManifestPoint,
  TimelapseFrameRecord,
  TimelapseManifest
} from './WorkflowExecutionManifests';
import {
  EngineCheckpointState,
  WorkflowExecutionError,
  WorkflowExecutionRuntimeService
} from './WorkflowExecutionRuntimeService';
import { alignmentSimilarityOverlapRatio } from './MultiScaleAlignmentMath';
import {
  analyzeTimelapseFrames,
  createTimelapseBrightnessTrend,
  describeTimelapseSafeCrop,
  measureTimelapseSharpness,
  TimelapseAnalysisInput
} from './TimelapseAnalysisMath';
import { resolveTimelapseFrameInclusion } from './TimelapseDecisionMath';
import {
  interpolateTimelapseKeyframe,
  normalizeTimelapseKeyframes
} from './TimelapseKeyframeMath';
import { TimelapseVideoExportService } from './TimelapseVideoExportService';
import {
  CropRect,
  RasterDescriptor,
  RasterFrame,
  TranslationOffset,
  WorkflowRasterService
} from './WorkflowRasterService';
import { WorkflowJobService } from './WorkflowJobService';
import { WORKFLOW_MAX_SOURCE_PIXELS } from './WorkflowStripeMath';
import { timelapseExposureCorrection, timelapseVideoProgressWatermark } from './TimelapseRenderMath';

const MAX_SINGLE_IMAGE_PIXELS: number = WORKFLOW_MAX_SOURCE_PIXELS;
// 调色和天空蒙版按行协作，确保长序列渲染期间暂停、取消与触控仍能被及时处理。
const ROWS_PER_YIELD: number = 16;

/**
 * 延时摄影专项执行器。
 *
 * 负责配准稳定、坏帧判定、去闪烁、关键帧调色、PNG 序列和 MP4 编码。
 * 共享的解码、公共裁切、像素采样与文件写入由 WorkflowRasterService 提供；
 * 作业状态仍统一交给 WorkflowJobService，避免形成第二套生命周期。
 */
export class TimelapseWorkflowService {
  static async executeTimelapse(context: common.Context, envelope: WorkflowExecutionEnvelope,
    state: EngineCheckpointState): Promise<WorkflowExecutionResult> {
    const wantsMp4 = envelope.task.parameters.timelapseOutputFormat === 'mp4';
    const framesPerSecond = envelope.task.parameters.timelapseFramesPerSecond === undefined
      ? 25 : envelope.task.parameters.timelapseFramesPerSecond;
    const prepared = await WorkflowRasterService.prepareCommonRaster(context, envelope, state);
    const measuredOffsets = await WorkflowRasterService.prepareTranslations(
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
      if (thumbnail.linearRoiMean === undefined) {
        throw new WorkflowExecutionError(
          'TIMELAPSE_LINEAR_METERING_MISSING', '延时线性测光数据缺失，请重新读取素材', true
        );
      }
      luminances.push(Math.max(0.0001, thumbnail.linearRoiMean));
      sharpness.push(measureTimelapseSharpness(thumbnail.pixels, thumbnail.width, thumbnail.height));
      await WorkflowExecutionRuntimeService.report(
        context, envelope, 'analyze', prepared.thumbnails.length + index + 1, prepared.thumbnails.length * 2,
        `已分析 ${index + 1} / ${prepared.thumbnails.length} 帧中央亮度、清晰度与配准置信`,
        WorkflowRasterService.assetIds(envelope), [], state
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
      renderOffsets.push(lowAlignment ? WorkflowRasterService.zeroOffsets(1)[0] : offsets[sourceIndex]);
    }
    const crop = WorkflowRasterService.commonCrop(renderDescriptors, renderOffsets);
    WorkflowRasterService.assertPixelCount(crop.width, crop.height, MAX_SINGLE_IMAGE_PIXELS, '延时序列');
    WorkflowRasterService.assertWorkingBytes(
      crop.width * crop.height * 9 + WorkflowRasterService.thumbnailBytes(prepared), '延时序列渲染'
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
      const grade = interpolateTimelapseKeyframe(keyframes, fraction);
      grades.push(grade);
      corrections.push(timelapseExposureCorrection(
        selectedBrightnessTrend[outputIndex].correction, deflickerStrength, grade.exposureEv
      ));
    }
    await WorkflowExecutionRuntimeService.report(
      context, envelope, 'deflicker', corrections.length, corrections.length,
      `已应用 ${Math.round(deflickerStrength * 100)}% 去闪、${Math.round(stabilizationStrength * 100)}% 稳定和 ${
        keyframes.length} 个调色关键帧；${prepared.descriptors.length - renderSourceIndices.length} 帧按策略剔除`,
      WorkflowRasterService.assetIds(envelope), [], state
    );

    const records: TimelapseFrameRecord[] = [];
    const candidates: WorkflowOutputCandidate[] = [];
    const temporaryUris: string[] = [];
    for (let index = 0; index < renderSourceIndices.length; index += 1) {
      await WorkflowExecutionRuntimeService.cooperate(context, envelope.job.jobId, state.outputDirectory);
      const framePath = `${state.outputDirectory}/frame-${WorkflowRasterService.padNumber(index + 1, 6)}.png`;
      const sourceIndex = renderSourceIndices[index];
      const descriptor = prepared.descriptors[sourceIndex];
      const needsRender = !WorkflowRasterService.canReuseCompletedPng(framePath, crop.width, crop.height);
      if (needsRender) {
        const frame = await WorkflowRasterService.decodeRaster(descriptor, descriptor.width, descriptor.height);
        const corrected = await TimelapseWorkflowService.renderDeflickeredFrame(
          context, envelope.job.jobId, frame, renderOffsets[index], crop, corrections[index], grades[index],
          state.outputDirectory
        );
        await WorkflowRasterService.writePng(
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
          role: `timelapse-frame-${WorkflowRasterService.padNumber(index + 1, 6)}`,
          uri: framePath,
          mimeType: 'image/png'
        });
      }
      await WorkflowExecutionRuntimeService.report(
        context, envelope, 'render', index + 1, renderSourceIndices.length,
        `已渲染 ${index + 1} / ${renderSourceIndices.length} 帧去闪序列`,
        WorkflowRasterService.assetIds(envelope), temporaryUris, state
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
    WorkflowExecutionRuntimeService.atomicWriteText(manifestPath, JSON.stringify(manifest, null, 2));
    temporaryUris.push(manifestPath);
    candidates.unshift({ role: 'timelapse-manifest', uri: manifestPath, mimeType: 'application/json' });
    if (!wantsMp4) {
      await WorkflowExecutionRuntimeService.report(
        context, envelope, 'write', 1, 1, '延时 PNG 序列与帧清单已写入本地文件',
        WorkflowRasterService.assetIds(envelope), temporaryUris, state
      );
      return { candidates };
    }

    const cancelToken: TimelapseVideoCancelToken = { cancelled: false };
    let progressFailureMessage = '';
    const totalVideoUnits = records.length * 3 + 2;
    const currentCheckpoint = WorkflowJobService.loadJob(context, envelope.job.jobId)?.checkpoint;
    let lastReportedProgress = timelapseVideoProgressWatermark(
      currentCheckpoint?.phase ?? '', currentCheckpoint?.completedUnits ?? 0, totalVideoUnits
    );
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
      const bitrate = TimelapseWorkflowService.resolveTimelapseBitrate(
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
        const completed = TimelapseWorkflowService.resolveTimelapseVideoProgress(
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
            completedAssetIds: WorkflowRasterService.assetIds(envelope),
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
      await WorkflowExecutionRuntimeService.cooperate(context, envelope.job.jobId, state.outputDirectory);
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
    await WorkflowExecutionRuntimeService.report(
      context, envelope, 'write', totalVideoUnits, totalVideoUnits,
      `延时 MP4 已完成：${videoResult.frameCount} 帧，${videoResult.width} × ${videoResult.height}，` +
      `${videoResult.frameRate} fps`,
      WorkflowRasterService.assetIds(envelope), temporaryUris, state
    );
    return { candidates };
  }


  static resolveTimelapseBitrate(width: number, height: number, framesPerSecond: number): number {
    const evenWidth = width - width % 2;
    const evenHeight = height - height % 2;
    const contentAdaptiveEstimate = Math.round(evenWidth * evenHeight * framesPerSecond * 0.1);
    return Math.max(2_000_000, Math.min(80_000_000, contentAdaptiveEstimate));
  }


  static resolveTimelapseVideoProgress(progress: TimelapseVideoProgress, frameCount: number): number {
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


  static async renderDeflickeredFrame(context: common.Context, jobId: string,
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
    const affine = WorkflowRasterService.alignmentAffineForSize(frame.width, frame.height, offset);
    for (let y = 0; y < crop.height; y += 1) {
      const referenceY = y + crop.y;
      for (let x = 0; x < crop.width; x += 1) {
        const referenceX = x + crop.x;
        const sourceX = affine.a * referenceX + affine.b * referenceY + affine.tx;
        const sourceY = affine.c * referenceX + affine.d * referenceY + affine.ty;
        const target = (y * crop.width + x) * 4;
        if (!WorkflowRasterService.sampleRgbaBilinear(
          frame.pixels, frame.width, frame.height, sourceX, sourceY, sample
        )) {
          continue;
        }
        let red = WorkflowRasterService.linearToSrgb(
          WorkflowRasterService.srgbToLinear(sample[0] / 255) * correction * redGain
        );
        let green = WorkflowRasterService.linearToSrgb(
          WorkflowRasterService.srgbToLinear(sample[1] / 255) * correction * greenGain
        );
        let blue = WorkflowRasterService.linearToSrgb(
          WorkflowRasterService.srgbToLinear(sample[2] / 255) * correction * blueGain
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
        const blueHueWeight = WorkflowRasterService.blueHslHueWeight(red, green, blue);
        const blueFactor = Math.max(0, 1 + blueSaturation * blueHueWeight);
        red = luma + (red - luma) * blueFactor;
        green = luma + (green - luma) * blueFactor;
        blue = luma + (blue - luma) * blueFactor;
        output[target] = WorkflowRasterService.byte(red * 255);
        output[target + 1] = WorkflowRasterService.byte(green * 255);
        output[target + 2] = WorkflowRasterService.byte(blue * 255);
        output[target + 3] = WorkflowRasterService.byte(sample[3]);
      }
      if (y % ROWS_PER_YIELD === 0) {
        await WorkflowExecutionRuntimeService.cooperate(context, jobId, outputDirectory);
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
            const linear = WorkflowRasterService.srgbToLinear(output[offset + channel] / 255) * gain;
            output[offset + channel] = WorkflowRasterService.byte(
              WorkflowRasterService.linearToSrgb(linear) * 255
            );
          }
        }
        if (y % ROWS_PER_YIELD === 0) {
          await WorkflowExecutionRuntimeService.cooperate(context, jobId, outputDirectory);
        }
      }
    }
    return output;
  }


}
