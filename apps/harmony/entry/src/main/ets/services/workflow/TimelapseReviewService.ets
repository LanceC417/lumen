import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import {
  TimelapseBadFrameDecision,
  WorkflowJob,
  WorkflowParameters,
  WorkflowTaskJobBundle
} from '../../models/LandscapeWorkflow';
import {
  TIMELAPSE_MANIFEST_KIND,
  TimelapseReviewBrightnessPoint,
  TimelapseReviewFrame,
  TimelapseReviewManifest
} from '../../models/TimelapseReviewContracts';
import { WorkflowJobService } from './WorkflowJobService';

/**
 * 从已完成作业读取真实延时分析清单，并以“旧任务不可变 + 新任务重算”保存逐帧决定。
 */
export class TimelapseReviewService {
  static loadForJob(context: common.Context, jobId: string): TimelapseReviewManifest | undefined {
    const job = WorkflowJobService.loadJob(context, jobId);
    if (job === undefined || job.status !== 'succeeded' || job.workflowKind !== 'timelapse') {
      return undefined;
    }
    let path = '';
    for (let index = 0; index < job.outputs.length; index += 1) {
      if (job.outputs[index].role === 'timelapse-manifest' &&
        job.outputs[index].mimeType === 'application/json') {
        path = job.outputs[index].uri;
        break;
      }
    }
    if (path === '' || !fileIo.accessSync(path)) {
      return undefined;
    }
    try {
      const manifest = JSON.parse(fileIo.readTextSync(path)) as TimelapseReviewManifest;
      TimelapseReviewService.validateManifest(manifest, job);
      return JSON.parse(JSON.stringify(manifest)) as TimelapseReviewManifest;
    } catch (_error) {
      return undefined;
    }
  }

  static async rerun(context: common.Context, jobId: string,
    decisions: TimelapseBadFrameDecision[]): Promise<WorkflowTaskJobBundle> {
    const job = WorkflowJobService.loadJob(context, jobId);
    const manifest = TimelapseReviewService.loadForJob(context, jobId);
    if (job === undefined || job.status !== 'succeeded' || job.workflowKind !== 'timelapse' ||
      manifest === undefined) {
      throw new Error('只有清单完整的已完成延时任务可以逐帧调整');
    }
    TimelapseReviewService.validateDecisions(manifest, decisions);
    const task = WorkflowJobService.loadTask(context, job.taskId);
    if (task === undefined) {
      throw new Error('延时来源任务不存在，无法应用逐帧决定');
    }
    const parameters = JSON.parse(JSON.stringify(task.parameters)) as WorkflowParameters;
    parameters.timelapseBadFrameDecisions = JSON.parse(JSON.stringify(decisions)) as TimelapseBadFrameDecision[];
    return WorkflowJobService.rerunTaskWithParameters(context, task.taskId, parameters);
  }

  private static validateManifest(manifest: TimelapseReviewManifest, job: WorkflowJob): void {
    if (manifest === undefined || manifest === null || manifest.kind !== TIMELAPSE_MANIFEST_KIND ||
      manifest.version !== 2 || manifest.jobId !== job.jobId || !Array.isArray(manifest.badFrameAnalysis) ||
      !Array.isArray(manifest.brightnessTrend) || !Array.isArray(manifest.keyframes) ||
      !Number.isInteger(manifest.width) || !Number.isInteger(manifest.height) ||
      manifest.width <= 0 || manifest.height <= 0 || !Number.isInteger(manifest.frameCount) ||
      !Number.isInteger(manifest.sourceFrameCount) || !Number.isInteger(manifest.excludedFrameCount) ||
      manifest.sourceFrameCount < 2 || manifest.sourceFrameCount > 500 || manifest.frameCount < 2 ||
      manifest.frameCount > manifest.sourceFrameCount ||
      manifest.excludedFrameCount !== manifest.sourceFrameCount - manifest.frameCount ||
      manifest.badFrameAnalysis.length !== manifest.sourceFrameCount ||
      manifest.brightnessTrend.length !== manifest.sourceFrameCount ||
      (manifest.badFramePolicy !== 'keep' && manifest.badFramePolicy !== 'exclude') ||
      manifest.safeCrop === undefined || !Number.isFinite(manifest.safeCrop.retainedAreaRatio) ||
      manifest.safeCrop.retainedAreaRatio <= 0 || manifest.safeCrop.retainedAreaRatio > 1) {
      throw new Error('延时分析清单结构无效');
    }
    const assetIds: string[] = [];
    for (let index = 0; index < manifest.badFrameAnalysis.length; index += 1) {
      const frame = manifest.badFrameAnalysis[index];
      if (!TimelapseReviewService.validFrame(frame) || assetIds.indexOf(frame.assetId) >= 0) {
        throw new Error('延时逐帧分析包含无效或重复素材');
      }
      assetIds.push(frame.assetId);
    }
    for (let index = 0; index < manifest.brightnessTrend.length; index += 1) {
      if (!TimelapseReviewService.validBrightnessPoint(manifest.brightnessTrend[index]) ||
        assetIds.indexOf(manifest.brightnessTrend[index].assetId) < 0) {
        throw new Error('延时亮度趋势与逐帧分析不一致');
      }
    }
  }

  private static validFrame(frame: TimelapseReviewFrame): boolean {
    return frame !== undefined && frame !== null && Number.isInteger(frame.sourceIndex) &&
      frame.sourceIndex > 0 && typeof frame.assetId === 'string' && frame.assetId.trim() !== '' &&
      typeof frame.sourceName === 'string' && frame.sourceName.trim() !== '' &&
      Number.isFinite(frame.luminance) && Number.isFinite(frame.expectedLuminance) &&
      Number.isFinite(frame.exposureDeltaEv) && Number.isFinite(frame.sharpness) &&
      Number.isFinite(frame.relativeSharpness) && Number.isFinite(frame.alignmentScore) &&
      Number.isFinite(frame.alignmentConfidence) && frame.alignmentConfidence >= 0 &&
      frame.alignmentConfidence <= 1 && Number.isFinite(frame.overlapRatio) && frame.overlapRatio >= 0 &&
      frame.overlapRatio <= 1 && typeof frame.badFrame === 'boolean' &&
      typeof frame.included === 'boolean' && Array.isArray(frame.reasons) &&
      frame.reasons.length <= 4;
  }

  private static validBrightnessPoint(point: TimelapseReviewBrightnessPoint): boolean {
    return point !== undefined && point !== null && Number.isInteger(point.sourceIndex) &&
      point.sourceIndex > 0 && typeof point.assetId === 'string' && point.assetId.trim() !== '' &&
      Number.isFinite(point.luminance) && point.luminance > 0 &&
      Number.isFinite(point.smoothedLuminance) && point.smoothedLuminance > 0 &&
      Number.isFinite(point.correction) && point.correction >= 0.5 && point.correction <= 2;
  }

  private static validateDecisions(manifest: TimelapseReviewManifest,
    decisions: TimelapseBadFrameDecision[]): void {
    if (!Array.isArray(decisions) || decisions.length !== manifest.badFrameAnalysis.length) {
      throw new Error('请为每一帧选择输出或剔除');
    }
    const decided: string[] = [];
    let includedCount = 0;
    for (let index = 0; index < decisions.length; index += 1) {
      const decision = decisions[index];
      if (decision === undefined || decision === null || typeof decision.assetId !== 'string' ||
        typeof decision.included !== 'boolean' || decided.indexOf(decision.assetId) >= 0 ||
        !TimelapseReviewService.manifestHasAsset(manifest, decision.assetId)) {
        throw new Error('逐帧决定不完整或已与来源序列失配');
      }
      decided.push(decision.assetId);
      if (decision.included) includedCount += 1;
    }
    if (includedCount < 2) {
      throw new Error('延时输出至少需要保留两帧');
    }
  }

  private static manifestHasAsset(manifest: TimelapseReviewManifest, assetId: string): boolean {
    for (let index = 0; index < manifest.badFrameAnalysis.length; index += 1) {
      if (manifest.badFrameAnalysis[index].assetId === assetId) return true;
    }
    return false;
  }
}
