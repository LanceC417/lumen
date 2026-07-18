import { common } from '@kit.AbilityKit';
import { FeedbackType } from '../contracts/LumenContracts';
import { AnalyticsEventName, AnalyticsPropertyValue } from '../services/backend/AnalyticsEventMath';
import {
  FeedbackController,
  FeedbackDiagnosticInput
} from '../services/feedback/FeedbackController';
import { FeedbackOutboxService } from '../services/feedback/FeedbackOutboxService';
import { FeedbackPageState } from './IndexPageState';

export interface FeedbackPageBridge {
  state: FeedbackPageState;
  getContext: () => common.Context | undefined;
  getUIContext: () => UIContext;
  getViewName: () => string;
  getDeviceType: () => 'pc' | 'pad' | 'unknown';
  getSystemVersion: () => string;
  getAppVersion: () => string;
  diagnosticInput: () => FeedbackDiagnosticInput;
  track: (name: AnalyticsEventName, properties: Record<string, AnalyticsPropertyValue>) => void;
}

/** 反馈表单、附件和离线重发的页面级控制器。 */
export class FeedbackPageController {
  openIssue(state: FeedbackPageState, title: string, description: string,
    type: FeedbackType = 'bug'): void {
    state.feedbackType = type;
    state.feedbackTitleText = title.trim().slice(0, 120);
    state.feedbackDescriptionText = description.trim().slice(0, 4000);
    state.feedbackSubmitMessage = '';
    state.feedbackIncludeDiagnostics = true;
    state.showFeedbackDialog = true;
  }

  diagnosticSummary(bridge: FeedbackPageBridge): string {
    return FeedbackController.diagnosticSummary(bridge.diagnosticInput());
  }

  async captureScreenshot(bridge: FeedbackPageBridge): Promise<void> {
    if (bridge.state.feedbackAttachmentBusy) return;
    bridge.state.feedbackAttachmentBusy = true;
    bridge.state.feedbackSubmitMessage = '正在截取当前应用界面';
    try {
      const outcome = await FeedbackController.captureScreenshot(
        bridge.getUIContext(),
        bridge.getViewName(),
        bridge.state.feedbackAttachments
      );
      bridge.state.feedbackAttachments = outcome.attachments;
      bridge.state.feedbackSubmitMessage = outcome.message;
    } catch (error) {
      bridge.state.feedbackSubmitMessage = (error as Error).message;
    } finally {
      bridge.state.feedbackAttachmentBusy = false;
    }
  }

  async pickImages(bridge: FeedbackPageBridge): Promise<void> {
    if (bridge.state.feedbackAttachmentBusy) return;
    const context = bridge.getContext();
    if (context === undefined) {
      bridge.state.feedbackSubmitMessage = '无法打开文件选择器，请重新打开应用后再试';
      return;
    }
    bridge.state.feedbackAttachmentBusy = true;
    bridge.state.feedbackSubmitMessage = '请选择 JPEG 或 PNG 图片';
    try {
      const outcome = await FeedbackController.pickImages(context, bridge.state.feedbackAttachments);
      bridge.state.feedbackAttachments = outcome.attachments;
      bridge.state.feedbackSubmitMessage = outcome.message;
    } catch (error) {
      bridge.state.feedbackSubmitMessage = (error as Error).message;
    } finally {
      bridge.state.feedbackAttachmentBusy = false;
    }
  }

  removeAttachment(state: FeedbackPageState, clientAttachmentId: string): void {
    const outcome = FeedbackController.removeAttachment(state.feedbackAttachments, clientAttachmentId);
    state.feedbackAttachments = outcome.attachments;
    state.feedbackSubmitMessage = outcome.message;
  }

  async submit(bridge: FeedbackPageBridge): Promise<void> {
    bridge.state.feedbackSubmitMessage = '提交中';
    const outcome = await FeedbackController.submit({
      context: bridge.getContext(),
      type: bridge.state.feedbackType,
      title: bridge.state.feedbackTitleText,
      description: bridge.state.feedbackDescriptionText,
      contact: bridge.state.feedbackContactText,
      appVersion: bridge.getAppVersion(),
      deviceType: bridge.getDeviceType(),
      systemVersion: bridge.getSystemVersion(),
      includeDiagnostics: bridge.state.feedbackIncludeDiagnostics,
      diagnosticSummary: this.diagnosticSummary(bridge),
      attachments: bridge.state.feedbackAttachments
    });
    bridge.state.feedbackSubmitMessage = outcome.message;
    if (outcome.pendingCount !== undefined) bridge.state.feedbackPendingCount = outcome.pendingCount;
    if (outcome.clearDraft) {
      bridge.state.feedbackTitleText = '';
      bridge.state.feedbackDescriptionText = '';
      bridge.state.feedbackContactText = '';
      bridge.state.feedbackIncludeDiagnostics = false;
      bridge.state.feedbackAttachments = [];
    }
    if (outcome.queued !== undefined) {
      const properties: Record<string, AnalyticsPropertyValue> = {};
      properties['type'] = bridge.state.feedbackType;
      properties['queued'] = outcome.queued;
      bridge.track('feedback_submit', properties);
    }
    const context = bridge.getContext();
    if (outcome.clearDraft && context !== undefined && FeedbackOutboxService.load(context).length > 0) {
      void this.flushOutbox(bridge, false);
    }
  }

  async flushOutbox(bridge: FeedbackPageBridge, showResult: boolean): Promise<void> {
    const context = bridge.getContext();
    if (context === undefined || bridge.state.feedbackOutboxBusy) return;
    bridge.state.feedbackOutboxBusy = true;
    if (showResult) bridge.state.feedbackSubmitMessage = '正在重发本机待发送反馈';
    try {
      const outcome = await FeedbackController.flushOutbox(context);
      const previousCount = bridge.state.feedbackPendingCount;
      bridge.state.feedbackPendingCount = outcome.pendingCount;
      if (showResult || outcome.pendingCount < previousCount) {
        bridge.state.feedbackSubmitMessage = outcome.message;
      }
    } catch (_error) {
      bridge.state.feedbackPendingCount = FeedbackOutboxService.load(context).length;
      if (showResult) bridge.state.feedbackSubmitMessage = '待发送队列暂时无法更新，请稍后重试';
    } finally {
      bridge.state.feedbackOutboxBusy = false;
    }
  }

  switchType(state: FeedbackPageState, nextType: FeedbackType): void {
    state.feedbackType = nextType;
    state.feedbackSubmitMessage = '';
  }
}
