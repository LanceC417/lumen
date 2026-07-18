import { common } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { FeedbackType } from '../contracts/LumenContracts';
import { WorkflowJob } from '../models/LandscapeWorkflow';
import { AnalyticsController } from '../services/backend/AnalyticsController';
import { AnalyticsOutboxService } from '../services/backend/AnalyticsOutboxService';
import {
  AnalyticsEventName,
  AnalyticsOutputKind,
  AnalyticsPropertyValue,
  resolveAnalyticsFailureCategory
} from '../services/backend/AnalyticsEventMath';
import {
  FeatureGateDecision,
  projectRemoteAccessPresentation,
  RemoteAccessPresentation
} from '../services/backend/RemoteAccessMath';
import { RemoteAccessService } from '../services/backend/RemoteAccessService';
import { FeedbackOutboxService } from '../services/feedback/FeedbackOutboxService';
import { OnboardingService } from '../services/onboarding/OnboardingService';
import { AssetSetRepositoryService } from '../services/workflow/AssetSetRepositoryService';
import {
  AnalyticsCodedError,
  LUMEN_APP_VERSION
} from './IndexPageContracts';
import {
  AppShellState,
  EditorChromePageState,
  FeedbackPageState
} from './IndexPageState';

export class ContextualFailureDraft {
  title: string = '';
  description: string = '';
  type: FeedbackType = 'bug';
}

/**
 * 应用外壳控制器。
 *
 * 订阅门禁、远端状态、匿名遥测、首次引导和上下文错误都不属于编辑文档。
 * 这些能力集中在这里后，页面只负责提供当前可观察状态和宿主 Context。
 */
export class AppShellPageController {
  initializeLocal(context: common.Context, shell: AppShellState, feedback: FeedbackPageState): void {
    shell.showOnboardingGuide = OnboardingService.shouldPresent(context);
    shell.analyticsCollectionEnabled = AnalyticsOutboxService.isCollectionEnabled(context);
    feedback.feedbackPendingCount = FeedbackOutboxService.load(context).length;
    try {
      shell.remoteAccessState = RemoteAccessService.load(context);
    } catch (_error) {
      shell.remoteAccessState = {
        deviceId: '',
        configured: false,
        status: 'unconfigured',
        configSource: 'none',
        entitlementSource: 'none',
        configReceivedAt: '',
        entitlementReceivedAt: '',
        lastRefreshAt: '',
        latestObservedAt: new Date(0).toISOString(),
        message: '暂时无法读取服务状态；现有本地功能保持可用'
      };
    }
    try {
      AssetSetRepositoryService.cleanupAbandonedReviews(context);
    } catch (_error) {
      // 启动清理失败不阻断本地项目和编辑器首帧。
    }
  }

  deviceType(): 'pc' | 'pad' | 'unknown' {
    if (deviceInfo.deviceType === 'tablet') return 'pad';
    if (deviceInfo.deviceType === '2in1') return 'pc';
    return 'unknown';
  }

  presentGate(shell: AppShellState, decision: FeatureGateDecision): boolean {
    if (decision.allowed) return true;
    shell.remoteAccessGateMessage = decision.reason;
    shell.showServiceStatusDialog = true;
    return false;
  }

  presentation(shell: AppShellState): RemoteAccessPresentation {
    return projectRemoteAccessPresentation(
      shell.remoteAccessState,
      shell.remoteAccessGateMessage,
      Date.now()
    );
  }

  async refreshRemoteAccess(context: common.Context | undefined, shell: AppShellState): Promise<void> {
    if (shell.remoteAccessRefreshing) return;
    if (context === undefined) {
      shell.remoteAccessGateMessage = '暂时无法读取服务状态，请重新打开页面后再试';
      return;
    }
    shell.remoteAccessRefreshing = true;
    shell.remoteAccessGateMessage = '';
    try {
      shell.remoteAccessState = await RemoteAccessService.refresh(context, LUMEN_APP_VERSION);
    } catch (_error) {
      shell.remoteAccessGateMessage = '状态刷新没有完成，已继续使用本机已有信息';
    } finally {
      shell.remoteAccessRefreshing = false;
    }
  }

  completeOnboarding(context: common.Context | undefined, shell: AppShellState,
    chrome: EditorChromePageState): void {
    // 先关闭遮罩，确保存储异常也不会把用户困在首次引导中。
    shell.showOnboardingGuide = false;
    if (context === undefined) {
      chrome.editorStatusMessage = '快速入门已关闭；当前无法保存完成状态';
      return;
    }
    try {
      OnboardingService.markCompleted(context);
    } catch (error) {
      chrome.editorStatusMessage = (error as Error).message;
    }
  }

  track(context: common.Context | undefined, shell: AppShellState, name: AnalyticsEventName,
    properties?: Record<string, AnalyticsPropertyValue>): void {
    if (context === undefined) return;
    AnalyticsController.track(
      context,
      shell.analyticsCollectionEnabled,
      shell.remoteAccessState,
      LUMEN_APP_VERSION,
      this.deviceType(),
      name,
      properties
    );
  }

  setAnalyticsEnabled(context: common.Context | undefined, shell: AppShellState, enabled: boolean): void {
    if (context === undefined) return;
    try {
      AnalyticsController.setCollectionEnabled(
        context,
        enabled,
        shell.remoteAccessState,
        LUMEN_APP_VERSION,
        this.deviceType()
      );
      shell.analyticsCollectionEnabled = enabled;
    } catch (_error) {
      shell.remoteAccessGateMessage = '产品事件设置暂时无法保存';
    }
  }

  trackDeliveryFailure(context: common.Context | undefined, shell: AppShellState, job: WorkflowJob,
    outputKind: AnalyticsOutputKind, error: Error): void {
    const properties: Record<string, AnalyticsPropertyValue> = {};
    properties['workflowKind'] = job.workflowKind;
    properties['outputKind'] = outputKind;
    properties['stage'] = 'deliver';
    const coded = error as AnalyticsCodedError;
    properties['failureCategory'] = resolveAnalyticsFailureCategory(`${coded.code ?? ''}`);
    this.track(context, shell, 'delivery_failed', properties);
  }

  trackDeliveryFailureCode(context: common.Context | undefined, shell: AppShellState, job: WorkflowJob,
    outputKind: AnalyticsOutputKind, code?: string): void {
    const deliveryError = new Error('workflow artifact delivery failed') as AnalyticsCodedError;
    deliveryError.code = code;
    this.trackDeliveryFailure(context, shell, job, outputKind, deliveryError);
  }

  openFailure(shell: AppShellState, title: string, description: string,
    type: FeedbackType = 'bug', feedbackLabel: string = '反馈此问题'): void {
    shell.contextualFailureTitle = title.trim().slice(0, 120);
    shell.contextualFailureDescription = description.trim().slice(0, 4000);
    shell.contextualFailureType = type;
    shell.contextualFailureFeedbackLabel = feedbackLabel;
    shell.showContextualFailureDialog = true;
  }

  takeFailure(shell: AppShellState): ContextualFailureDraft {
    const draft = new ContextualFailureDraft();
    draft.title = shell.contextualFailureTitle;
    draft.description = shell.contextualFailureDescription;
    draft.type = shell.contextualFailureType;
    shell.showContextualFailureDialog = false;
    return draft;
  }
}
