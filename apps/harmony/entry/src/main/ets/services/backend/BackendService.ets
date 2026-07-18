import { http } from '@kit.NetworkKit';
import {
  FeedbackCreateRequest,
  FeedbackCreateResponse
} from '../../contracts/LumenContracts';
import { AnalyticsEvent } from './AnalyticsEventMath';
import {
  normalizeEntitlementToken,
  normalizeRemoteConfig,
  RemoteConfig,
  SignedEntitlementToken
} from './RemoteAccessMath';

interface BackendError {
  error?: string;
}

export interface BackendFetchResult<T> {
  value?: T;
  errorMessage: string;
  statusCode: number;
}

export interface BackendIdentityRequest {
  deviceId: string;
  anonymousDeviceId?: string;
  authorization?: string;
}

export interface HuaweiIdentityExchangePayload {
  deviceId: string;
  authorizationCode: string;
  idToken: string;
  openId: string;
  state: string;
  nonce: string;
}

export interface IdentitySessionResponse {
  userId: string;
  accessToken: string;
  expiresAt: string;
}

export interface HarmonyPurchaseVerificationPayload {
  deviceId: string;
  purchaseData: string;
  source: 'purchase' | 'restore';
}

export interface HarmonyPurchaseVerificationResponse {
  verified: boolean;
  productId: string;
  plan: 'pro_monthly' | 'pro_yearly';
  orderId: string;
  purchaseExpiresAt: string;
  entitlement: SignedEntitlementToken;
}

interface BackendRawResult {
  responseText: string;
  errorMessage: string;
  statusCode: number;
}

export class BackendService {
  private static baseUrl: string = '';

  static configureBaseUrl(value: string): void {
    const normalized = value.trim();
    BackendService.baseUrl = normalized.endsWith('/')
      ? normalized.substring(0, normalized.length - 1)
      : normalized;
  }

  static isConfigured(): boolean {
    return BackendService.baseUrl !== '';
  }

  static async fetchRemoteConfig(): Promise<BackendFetchResult<RemoteConfig>> {
    if (!BackendService.isConfigured()) {
      return { errorMessage: '服务尚未连接', statusCode: 0 };
    }
    const raw = await BackendService.requestString('/config', http.RequestMethod.GET, undefined, undefined);
    if (raw.statusCode < 200 || raw.statusCode >= 300) {
      return { errorMessage: raw.errorMessage, statusCode: raw.statusCode };
    }
    try {
      const value = normalizeRemoteConfig(JSON.parse(raw.responseText));
      if (value === undefined) {
        return { errorMessage: '服务返回的配置暂时无法使用', statusCode: raw.statusCode };
      }
      return { value, errorMessage: '', statusCode: raw.statusCode };
    } catch (_error) {
      return { errorMessage: '服务返回的配置暂时无法使用', statusCode: raw.statusCode };
    }
  }

  static async fetchCurrentEntitlement(
    identity: BackendIdentityRequest
  ): Promise<BackendFetchResult<SignedEntitlementToken>> {
    if (!BackendService.isConfigured()) {
      return { errorMessage: '服务尚未连接', statusCode: 0 };
    }
    const headers: Record<string, string> = {
      'x-device-id': identity.deviceId
    };
    if (identity.anonymousDeviceId !== undefined && identity.anonymousDeviceId.trim() !== '') {
      headers['x-anonymous-device-id'] = identity.anonymousDeviceId.trim();
    }
    if (identity.authorization !== undefined && identity.authorization.trim() !== '') {
      headers['Authorization'] = identity.authorization.trim();
    }
    const raw = await BackendService.requestString(
      '/entitlements/current',
      http.RequestMethod.GET,
      headers,
      undefined
    );
    if (raw.statusCode < 200 || raw.statusCode >= 300) {
      return { errorMessage: raw.errorMessage, statusCode: raw.statusCode };
    }
    try {
      const value = normalizeEntitlementToken(JSON.parse(raw.responseText), identity.deviceId);
      if (value === undefined) {
        return { errorMessage: '服务返回的权益信息暂时无法使用', statusCode: raw.statusCode };
      }
      return { value, errorMessage: '', statusCode: raw.statusCode };
    } catch (_error) {
      return { errorMessage: '服务返回的权益信息暂时无法使用', statusCode: raw.statusCode };
    }
  }

  /** 账号授权码只能发给后端交换设备绑定会话，客户端不自行相信 OpenID。 */
  static async exchangeHuaweiIdentity(
    payload: HuaweiIdentityExchangePayload
  ): Promise<BackendFetchResult<IdentitySessionResponse>> {
    return BackendService.postValidated(
      '/auth/huawei/exchange', payload, undefined,
      (text: string): IdentitySessionResponse | undefined => BackendService.parseIdentitySession(text)
    );
  }

  /** IAP purchaseData 上传服务端验证，只有响应里的服务端权益可以进入功能门禁。 */
  static async verifyHarmonyPurchase(payload: HarmonyPurchaseVerificationPayload,
    authorization: string): Promise<BackendFetchResult<HarmonyPurchaseVerificationResponse>> {
    const headers: Record<string, string> = {
      'x-device-id': payload.deviceId,
      'Authorization': `Bearer ${authorization}`
    };
    return BackendService.postValidated(
      '/billing/harmony/verify', payload, headers,
      (text: string): HarmonyPurchaseVerificationResponse | undefined =>
        BackendService.parsePurchaseVerification(text, payload.deviceId)
    );
  }

  private static async postValidated<T>(path: string, payload: Object,
    headers: Record<string, string> | undefined,
    parse: (text: string) => T | undefined): Promise<BackendFetchResult<T>> {
    if (!BackendService.isConfigured()) {
      return { errorMessage: '服务尚未连接', statusCode: 0 };
    }
    const raw = await BackendService.requestString(
      path, http.RequestMethod.POST, headers, JSON.stringify(payload)
    );
    if (raw.statusCode < 200 || raw.statusCode >= 300) {
      return { errorMessage: raw.errorMessage, statusCode: raw.statusCode };
    }
    try {
      const value = parse(raw.responseText);
      return value === undefined
        ? { errorMessage: '服务返回的商业状态无法验证', statusCode: raw.statusCode }
        : { value, errorMessage: '', statusCode: raw.statusCode };
    } catch (_error) {
      return { errorMessage: '服务返回的商业状态无法验证', statusCode: raw.statusCode };
    }
  }

  private static parseIdentitySession(text: string): IdentitySessionResponse | undefined {
    const value = JSON.parse(text) as IdentitySessionResponse;
    if (value.userId.trim().length < 3 || value.accessToken.split('.').length !== 2 ||
      !Number.isFinite(Date.parse(value.expiresAt))) return undefined;
    return value;
  }

  private static parsePurchaseVerification(text: string,
    expectedDeviceId: string): HarmonyPurchaseVerificationResponse | undefined {
    const value = JSON.parse(text) as HarmonyPurchaseVerificationResponse;
    const entitlement = normalizeEntitlementToken(value.entitlement, expectedDeviceId);
    if (value.verified !== true || value.productId.trim().length < 3 || value.orderId.trim().length < 3 ||
      (value.plan !== 'pro_monthly' && value.plan !== 'pro_yearly') || entitlement === undefined ||
      !Number.isFinite(Date.parse(value.purchaseExpiresAt))) return undefined;
    value.entitlement = entitlement;
    return value;
  }

  static async submitFeedback(
    payload: FeedbackCreateRequest
  ): Promise<FeedbackCreateResponse | undefined> {
    // 未配置部署地址时立即进入调用方的本地待发送队列，不请求设备自身的 localhost。
    if (BackendService.baseUrl === '') {
      return undefined;
    }

    const request = http.createHttp();
    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.POST,
      header: {
        'Content-Type': 'application/json'
      },
      extraData: JSON.stringify(payload),
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: 2500,
      readTimeout: 4000
    };

    try {
      const response = await request.request(`${BackendService.baseUrl}/feedback`, options);
      if (response.responseCode >= 200 && response.responseCode < 300) {
        return JSON.parse(response.result as string) as FeedbackCreateResponse;
      }

      // 发布日志只记录固定失败分类；服务端正文可能含请求标识、调试栈或用户反馈片段，
      // 不得进入设备 console。调用方仍会把原始反馈留在有界本地待发送队列中重试。
      console.error('反馈提交失败 [feedback_http_rejected]');
      return undefined;
    } catch (_error) {
      // 网络不可达时由调用方写入真实本地待发送队列，不伪造服务端成功结果。
      return undefined;
    } finally {
      request.destroy();
    }
  }

  /**
   * 只发送调用方已经最小化并校验过的产品事件。返回 true 仅代表服务端确实
   * 接收了事件；未配置或网络失败均返回 false，由有界本地 outbox 决定是否重试。
   */
  static async submitAnalyticsEvent(payload: AnalyticsEvent): Promise<boolean> {
    if (!BackendService.isConfigured()) {
      return false;
    }
    const raw = await BackendService.requestString(
      '/events',
      http.RequestMethod.POST,
      undefined,
      JSON.stringify(payload)
    );
    return raw.statusCode >= 200 && raw.statusCode < 300;
  }

  private static async requestString(path: string, method: http.RequestMethod,
    headers: Record<string, string> | undefined, payload: string | undefined): Promise<BackendRawResult> {
    const request = http.createHttp();
    const requestHeaders: Record<string, string> = headers === undefined ? {} : headers;
    if (payload !== undefined) {
      requestHeaders['Content-Type'] = 'application/json';
    }
    const options: http.HttpRequestOptions = {
      method,
      header: requestHeaders,
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: 3500,
      readTimeout: 5000
    };
    if (payload !== undefined) {
      options.extraData = payload;
    }
    try {
      const response = await request.request(`${BackendService.baseUrl}${path}`, options);
      const responseText = response.result as string;
      if (response.responseCode >= 200 && response.responseCode < 300) {
        return { responseText, errorMessage: '', statusCode: response.responseCode };
      }
      return {
        responseText,
        errorMessage: BackendService.describeFailure(response.responseCode, responseText),
        statusCode: response.responseCode
      };
    } catch (_error) {
      return { responseText: '', errorMessage: '暂时无法连接服务，已保留本机状态', statusCode: 0 };
    } finally {
      request.destroy();
    }
  }

  private static describeFailure(statusCode: number, responseText: string): string {
    if (statusCode === 401) {
      return '登录状态已失效，请重新登录后刷新';
    }
    if (statusCode === 403) {
      return '当前设备暂时无法读取权益';
    }
    if (statusCode >= 500) {
      return '服务暂时不可用，请稍后再试';
    }
    try {
      const parsed = JSON.parse(responseText) as BackendError;
      if (typeof parsed.error === 'string' && parsed.error.trim() !== '') {
        return parsed.error.trim();
      }
    } catch (_error) {
    }
    return '请求没有完成，请稍后再试';
  }
}
