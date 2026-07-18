import { common } from '@kit.AbilityKit';
import { WorkflowJob } from '../../models/LandscapeWorkflow';
import { AnalyticsOutputKind } from '../backend/AnalyticsEventMath';
import { TimelapseSequenceDeliveryService } from './TimelapseSequenceDeliveryService';
import { TimelapseVideoDeliveryService } from './TimelapseVideoDeliveryService';
import { WorkflowArtifactDeliveryService } from './WorkflowArtifactDeliveryService';
import { WorkflowJobService } from './WorkflowJobService';
import {
  hasWorkflowImageSequence,
  primaryWorkflowImageArtifact,
  primaryWorkflowRadianceArtifact,
  primaryWorkflowVideoArtifact
} from './WorkflowPresentationMath';

export type WorkflowArtifactSaveKind = 'image' | 'video' | 'radiance' | 'sequence';

export interface WorkflowArtifactSaveOutcome {
  message: string;
  analyticsKind: AnalyticsOutputKind;
  failed: boolean;
  error?: Error;
  errorCode?: string;
}

/**
 * 工作流产物保存控制器。
 *
 * 统一负责产物选择、文件名、系统保存器和错误归类；页面只维护“哪个任务正忙”以及提示文字。
 * 这样新增交付格式时不会再复制四套 try/catch/finally，也不会漏报保存失败分析事件。
 */
export class WorkflowArtifactSaveController {
  static async save(context: common.UIAbilityContext, job: WorkflowJob,
    title: string, kind: WorkflowArtifactSaveKind): Promise<WorkflowArtifactSaveOutcome> {
    if (kind === 'image') return WorkflowArtifactSaveController.saveImage(context, job, title);
    if (kind === 'video') return WorkflowArtifactSaveController.saveVideo(context, job, title);
    if (kind === 'radiance') return WorkflowArtifactSaveController.saveRadiance(context, job, title);
    return WorkflowArtifactSaveController.saveSequence(context, job, title);
  }

  static pendingMessage(kind: WorkflowArtifactSaveKind): string {
    if (kind === 'image') return '请选择原尺寸 PNG 成片的保存位置';
    if (kind === 'video') return '请选择延时视频的保存位置';
    if (kind === 'radiance') return '请选择 32F HDR 合成缓存的保存位置';
    return '请选择全部延时帧的保存位置';
  }

  private static async saveImage(context: common.UIAbilityContext,
    job: WorkflowJob, title: string): Promise<WorkflowArtifactSaveOutcome> {
    const output = primaryWorkflowImageArtifact(job.outputs);
    if (job.status !== 'succeeded' || output === undefined) {
      return WorkflowArtifactSaveController.notice('这个任务没有可保存的 PNG 成片', 'image');
    }
    try {
      const result = await WorkflowArtifactDeliveryService.pickAndSavePng(
        context, output.uri, `${title}-${job.jobId.slice(-6)}.png`, output.sizeBytes
      );
      return {
        message: result.message,
        analyticsKind: 'image',
        failed: result.status === '失败',
        errorCode: result.errorCode
      };
    } catch (error) {
      return WorkflowArtifactSaveController.failure(
        `PNG 成片保存失败：${WorkflowJobService.formatError(error as Error)}`, 'image', error as Error
      );
    }
  }

  private static async saveVideo(context: common.UIAbilityContext,
    job: WorkflowJob, title: string): Promise<WorkflowArtifactSaveOutcome> {
    const output = primaryWorkflowVideoArtifact(job.outputs);
    if (output === undefined) {
      return WorkflowArtifactSaveController.notice('这个任务没有可保存的视频', 'video');
    }
    try {
      const result = await TimelapseVideoDeliveryService.pickAndSave(
        context, output.uri, `${title}-${job.jobId.slice(-6)}.mp4`
      );
      return { message: result.message, analyticsKind: 'video', failed: false };
    } catch (error) {
      return WorkflowArtifactSaveController.failure(
        `视频保存失败：${WorkflowJobService.formatError(error as Error)}`, 'video', error as Error
      );
    }
  }

  private static async saveRadiance(context: common.UIAbilityContext,
    job: WorkflowJob, title: string): Promise<WorkflowArtifactSaveOutcome> {
    const output = primaryWorkflowRadianceArtifact(job.outputs);
    if (output === undefined) {
      return WorkflowArtifactSaveController.notice('这个任务没有可保存的 32F HDR 合成缓存', 'image');
    }
    try {
      const result = await WorkflowArtifactDeliveryService.pickAndSavePfm(
        context, output.uri, `${title}-${job.jobId.slice(-6)}-32F.pfm`
      );
      return { message: result.message, analyticsKind: 'image', failed: result.status === '失败' };
    } catch (error) {
      const message = (error as Error).message;
      return WorkflowArtifactSaveController.failure(
        message === '' ? '32F HDR 保存失败' : `32F HDR 保存失败：${message}`, 'image', error as Error
      );
    }
  }

  private static async saveSequence(context: common.UIAbilityContext,
    job: WorkflowJob, title: string): Promise<WorkflowArtifactSaveOutcome> {
    if (!hasWorkflowImageSequence(job.outputs)) {
      return WorkflowArtifactSaveController.notice('这个任务没有可保存的 PNG 序列', 'image_sequence');
    }
    try {
      const result = await TimelapseSequenceDeliveryService.pickAndSave(
        context, job, `${title}-${job.jobId.slice(-6)}`
      );
      return { message: result.message, analyticsKind: 'image_sequence', failed: false };
    } catch (error) {
      return WorkflowArtifactSaveController.failure(
        `序列保存失败：${WorkflowJobService.formatError(error as Error)}`,
        'image_sequence', error as Error
      );
    }
  }

  private static failure(message: string, analyticsKind: AnalyticsOutputKind,
    error?: Error): WorkflowArtifactSaveOutcome {
    if (error === undefined) return { message, analyticsKind, failed: true };
    return { message, analyticsKind, failed: true, error };
  }

  private static notice(message: string, analyticsKind: AnalyticsOutputKind): WorkflowArtifactSaveOutcome {
    return { message, analyticsKind, failed: false };
  }
}
