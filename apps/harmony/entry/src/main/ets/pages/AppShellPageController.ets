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
import {
  BackendFetchResult,
  BackendService,
  HarmonyPurchaseVerificationResponse,
  IdentitySessionResponse
} from '../services/backend/BackendService';
import { RemoteAccessRepositoryService } from '../services/backend/RemoteAccessRepositoryService';
import { HuaweiAccountLoginResult, HuaweiAccountService } from '../services/account/HuaweiAccountService';
import {
  HarmonyPurchaseService,
  LumenPurchaseEvidence,
  LumenSubscriptionProductIds
} from '../services/purchase/HarmonyPurchaseService';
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
      const authorization = shell.identitySessionToken === '' ? undefined : shell.identitySessionToken;
      shell.remoteAccessState = await RemoteAccessService.refresh(
        context, LUMEN_APP_VERSION, { authorization }
      );
    } catch (_error) {
      shell.remoteAccessGateMessage = '状态刷新没有完成，已继续使用本机已有信息';
    } finally {
      shell.remoteAccessRefreshing = false;
    }
  }

  async login(context: common.Context | undefined, shell: AppShellState): Promise<void> {
    if (shell.commerceBusy) return;
    if (context === undefined || !BackendService.isConfigured()) {
      shell.remoteAccessGateMessage = '账号服务尚未连接';
      return;
    }
    shell.commerceBusy = true;
    shell.remoteAccessGateMessage = '正在打开华为账号登录';
    try {
      const login: HuaweiAccountLoginResult = await HuaweiAccountService.login(context);
      const result: BackendFetchResult<IdentitySessionResponse> = await BackendService.exchangeHuaweiIdentity({
        deviceId: shell.remoteAccessState.deviceId,
        authorizationCode: login.authorizationCode,
        idToken: login.idToken,
        openId: login.openId,
        state: login.state,
        nonce: login.nonce
      });
      if (result.value === undefined) throw new Error(result.errorMessage);
      shell.signedInUserId = result.value.userId;
      shell.identitySessionToken = result.value.accessToken;
      shell.identitySessionExpiresAt = result.value.expiresAt;
      shell.remoteAccessGateMessage = '账号已登录，正在同步权益';
      shell.remoteAccessState = await RemoteAccessService.refresh(
        context, LUMEN_APP_VERSION, { authorization: result.value.accessToken }
      );
      shell.remoteAccessGateMessage = '账号与权益已同步';
    } catch (error) {
      shell.remoteAccessGateMessage = (error as Error).message;
    } finally {
      shell.commerceBusy = false;
    }
  }

  async purchase(context: common.Context | undefined, shell: AppShellState,
    period: 'monthly' | 'yearly'): Promise<void> {
    if (shell.commerceBusy) return;
    const productIds = this.commerceProductIds(shell);
    if (context === undefined || productIds === undefined || !this.hasIdentitySession(shell)) {
      shell.remoteAccessGateMessage = productIds === undefined
        ? 'AppGallery 订阅商品尚未配置' : '请先登录华为账号';
      return;
    }
    shell.commerceBusy = true;
    shell.remoteAccessGateMessage = '正在打开 AppGallery 订阅';
    try {
      const evidence = await HarmonyPurchaseService.purchase(
        context as common.UIAbilityContext,
        period === 'monthly' ? productIds.monthly : productIds.yearly,
        shell.signedInUserId
      );
      await this.verifyPurchaseEvidence(context, shell, evidence);
      shell.remoteAccessGateMessage = '订阅已验证，Pro 权益已更新';
    } catch (error) {
      shell.remoteAccessGateMessage = (error as Error).message;
    } finally {
      shell.commerceBusy = false;
    }
  }

  async restorePurchases(context: common.Context | undefined, shell: AppShellState): Promise<void> {
    if (shell.commerceBusy) return;
    if (context === undefined || !this.hasIdentitySession(shell)) {
      shell.remoteAccessGateMessage = '请先登录华为账号再恢复购买';
      return;
    }
    shell.commerceBusy = true;
    shell.remoteAccessGateMessage = '正在查询 AppGallery 订阅记录';
    try {
      const evidence = await HarmonyPurchaseService.restore(context as common.UIAbilityContext);
      if (evidence.length === 0) throw new Error('当前华为账号没有可恢复的订阅');
      let verifiedCount = 0;
      for (let index = 0; index < evidence.length; index += 1) {
        await this.verifyPurchaseEvidence(context, shell, evidence[index]);
        verifiedCount += 1;
      }
      shell.remoteAccessGateMessage = `已恢复 ${verifiedCount} 条有效订阅记录`;
    } catch (error) {
      shell.remoteAccessGateMessage = (error as Error).message;
    } finally {
      shell.commerceBusy = false;
    }
  }

  private async verifyPurchaseEvidence(context: common.Context, shell: AppShellState,
    evidence: LumenPurchaseEvidence): Promise<void> {
    const result: BackendFetchResult<HarmonyPurchaseVerificationResponse> =
      await BackendService.verifyHarmonyPurchase({
        deviceId: shell.remoteAccessState.deviceId,
        purchaseData: evidence.purchaseData,
        source: evidence.source
      }, shell.identitySessionToken);
    if (result.value === undefined) throw new Error(result.errorMessage);
    const now = new Date().toISOString();
    shell.remoteAccessState.entitlement = result.value.entitlement;
    shell.remoteAccessState.entitlementSource = 'network';
    shell.remoteAccessState.entitlementReceivedAt = now;
    shell.remoteAccessState.latestObservedAt = now;
    shell.remoteAccessState.status = 'online';
    shell.remoteAccessState.message = '订阅与权益已由服务端验证';
    RemoteAccessRepositoryService.save(context, shell.remoteAccessState);
  }

  private commerceProductIds(shell: AppShellState): LumenSubscriptionProductIds | undefined {
    const commerce = shell.remoteAccessState.config?.commerce;
    if (commerce === undefined || commerce.monthlyProductId.trim() === '' ||
      commerce.yearlyProductId.trim() === '') return undefined;
    return { monthly: commerce.monthlyProductId, yearly: commerce.yearlyProductId };
  }

  private hasIdentitySession(shell: AppShellState): boolean {
    return shell.signedInUserId !== '' && shell.identitySessionToken !== '' &&
      Date.parse(shell.identitySessionExpiresAt) > Date.now();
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
