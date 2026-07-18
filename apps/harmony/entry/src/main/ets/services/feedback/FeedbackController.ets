import { common } from '@kit.AbilityKit';
import {
  FeedbackAttachmentUpload,
  FeedbackCreateRequest,
  FeedbackCreateResponse,
  FeedbackType
} from '../../contracts/LumenContracts';
import { BackendService } from '../backend/BackendService';
import { FeedbackAttachmentService } from './FeedbackAttachmentService';
import { FeedbackOutboxService } from './FeedbackOutboxService';

export interface FeedbackDiagnosticInput {
  appVersion: string;
  deviceType: string;
  systemVersion: string;
  viewLabel: string;
  viewportWidth: number;
  viewportHeight: number;
  projectName: string;
  documentWidth: number;
  documentHeight: number;
  layerCount: number;
  editorStatus: string;
  workflowStatus: string;
}

export interface FeedbackSubmitInput {
  context?: common.Context;
  type: FeedbackType;
  title: string;
  description: string;
  contact: string;
  appVersion: string;
  deviceType: 'pc' | 'pad' | 'unknown';
  systemVersion: string;
  includeDiagnostics: boolean;
  diagnosticSummary: string;
  attachments: FeedbackAttachmentUpload[];
}

export interface FeedbackSubmitOutcome {
  message: string;
  clearDraft: boolean;
  queued?: boolean;
  pendingCount?: number;
}

export interface FeedbackAttachmentOutcome {
  attachments: FeedbackAttachmentUpload[];
  message: string;
}

export interface FeedbackOutboxOutcome {
  pendingCount: number;
  message: string;
}

/**
 * 反馈业务控制器。
 *
 * 页面只负责表单字段和 busy 状态；附件合并、请求校验、离线入队与重发都在此处。
 * 这能避免新人修改一个反馈弹窗时误碰编辑器历史、预览或工作流状态。
 */
export class FeedbackController {
  static statusLabel(status: string): string {
    if (status === 'new') return '已收到';
    if (status === 'viewed') return '已查看';
    if (status === 'confirmed') return '已确认';
    return '已提交';
  }

  static diagnosticSummary(input: FeedbackDiagnosticInput): string {
    const lines: string[] = [
      `应用：Lumen ${input.appVersion}`,
      `设备类型：${input.deviceType}`,
      `系统：${input.systemVersion}`,
      `界面：${input.viewLabel}`,
      `窗口：${Math.round(input.viewportWidth)} × ${Math.round(input.viewportHeight)}`
    ];
    if (input.projectName.trim() !== '') {
      lines.push(`项目：${input.projectName.trim()}`);
      lines.push(`画布：${input.documentWidth} × ${input.documentHeight}`);
      lines.push(`图层数：${input.layerCount}`);
    }
    if (input.editorStatus.trim() !== '') lines.push(`最近状态：${input.editorStatus.trim()}`);
    if (input.workflowStatus.trim() !== '') lines.push(`专项状态：${input.workflowStatus.trim()}`);
    return lines.join('\n');
  }

  static async captureScreenshot(
    uiContext: UIContext,
    viewName: string,
    attachments: FeedbackAttachmentUpload[]
  ): Promise<FeedbackAttachmentOutcome> {
    const attachment = await FeedbackAttachmentService.captureComponent(
      uiContext, 'lumen-feedback-capture', `Lumen-${viewName}.jpg`);
    const retained: FeedbackAttachmentUpload[] = [];
    for (let index = 0; index < attachments.length; index += 1) {
      if (attachments[index].kind !== 'screenshot') retained.push(attachments[index]);
    }
    return {
      attachments: FeedbackAttachmentService.combine(retained, [attachment]),
      message: '已附加当前应用界面截图；提交前可删除'
    };
  }

  static async pickImages(
    context: common.Context,
    attachments: FeedbackAttachmentUpload[]
  ): Promise<FeedbackAttachmentOutcome> {
    const additions = await FeedbackAttachmentService.pickImages(context);
    if (additions.length === 0) return { attachments, message: '已取消选择图片' };
    return {
      attachments: FeedbackAttachmentService.combine(attachments, additions),
      message: `已附加 ${additions.length} 张图片；提交前可删除`
    };
  }

  static removeAttachment(
    attachments: FeedbackAttachmentUpload[],
    clientAttachmentId: string
  ): FeedbackAttachmentOutcome {
    const retained: FeedbackAttachmentUpload[] = [];
    for (let index = 0; index < attachments.length; index += 1) {
      if (attachments[index].clientAttachmentId !== clientAttachmentId) retained.push(attachments[index]);
    }
    return {
      attachments: retained,
      message: retained.length === 0 ? '附件已清空' : `还附加 ${retained.length} 个文件`
    };
  }

  static async submit(input: FeedbackSubmitInput): Promise<FeedbackSubmitOutcome> {
    const title = input.title.trim();
    const description = input.description.trim();
    if (title === '') return { message: '请填写反馈标题', clearDraft: false };
    if (description === '') return { message: '请描述遇到的问题或建议', clearDraft: false };

    let attachments = input.attachments.slice();
    try {
      if (input.includeDiagnostics) {
        attachments = FeedbackAttachmentService.combine(attachments, [
          FeedbackAttachmentService.createDiagnosticAttachment(input.diagnosticSummary)
        ]);
      }
    } catch (error) {
      return { message: (error as Error).message, clearDraft: false };
    }
    const request: FeedbackCreateRequest = {
      type: input.type,
      title,
      description,
      appVersion: input.appVersion,
      deviceType: input.deviceType,
      systemVersion: input.systemVersion,
      contact: input.contact.trim() || undefined,
      includeDiagnosticLog: input.includeDiagnostics,
      attachments
    };
    const response: FeedbackCreateResponse | undefined = await BackendService.submitFeedback(request);
    if (response !== undefined) {
      return {
        message: `${FeedbackController.statusLabel(response.status)}：${response.feedbackId}`,
        clearDraft: true,
        queued: false
      };
    }
    if (input.context === undefined) {
      return { message: '暂时无法保存反馈，请稍后重试', clearDraft: false };
    }
    try {
      const pending = FeedbackOutboxService.enqueue(input.context, request);
      return {
        message: `网络不可用，已保存在本机（${pending.localId}）`,
        clearDraft: false,
        queued: true,
        pendingCount: FeedbackOutboxService.load(input.context).length
      };
    } catch (_error) {
      return { message: '反馈未发送且无法保存，请稍后重试', clearDraft: false };
    }
  }

  static async flushOutbox(context: common.Context): Promise<FeedbackOutboxOutcome> {
    const result = await FeedbackOutboxService.flush(context);
    return {
      pendingCount: result.remainingCount,
      message: result.remainingCount === 0
        ? `已发送 ${result.sentCount} 条本机反馈`
        : `已发送 ${result.sentCount} 条，仍有 ${result.remainingCount} 条等待网络恢复`
    };
  }
}
