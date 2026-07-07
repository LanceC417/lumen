import { http } from '@kit.NetworkKit';
  import {
  AnalyticsEvent,
  EntitlementRefreshRequest,
  FeedbackCreateRequest,
  FeedbackCreateResponse,
  FeedbackQueryRequest,
  FeedbackRecord,
  FeedbackUpdateRequest,
  FeedbackUpdateResponse,
  RemoteConfig,
  RemoteConfigUpdateRequest,
  RemoteConfigResponse,
  SignedEntitlementToken
} from '../../contracts/LumenContracts';

interface DashboardPayload {
  downloads: number;
  dau: number;
  wau: number;
  feedbackCount: number;
  openFeedbackCount: number;
  crashCount: number;
  rawImportFailures: number;
  proTrials: number;
  proConversions: number;
}

interface AdminEntitlementGrant {
  deviceId: string;
  plan?: 'free' | 'pro_monthly' | 'pro_yearly' | 'education';
  userId?: string;
  anonymousDeviceId?: string;
  reason?: string;
}

interface InspectEntitlementRequest {
  deviceId?: string;
  userId?: string;
}

interface FeedbackListResponse {
  items: FeedbackRecord[];
}

// 使用 Record 避免 ArkTS 在 23 时代对未声明索引签名和对象字面量的严格限制。
type QueryValue = string | number | boolean | undefined;

type QueryDict = Record<string, QueryValue>;

export class BackendService {
  private static readonly baseUrl: string = 'http://127.0.0.1:8787';
  private static readonly defaultHeaders: Record<string, string> = {
    'Content-Type': 'application/json'
  };

  private static buildHeaders(adminToken: string = ''): Record<string, string> {
    const result: Record<string, string> = {
      'Content-Type': BackendService.defaultHeaders['Content-Type']
    };

    if (adminToken.length > 0) {
      result['x-admin-token'] = adminToken;
    }

    return result;
  }

  private static normalizeQuery(query?: QueryDict | FeedbackQueryRequest): QueryDict | undefined {
    // 把可选查询对象转换为统一的 Record，兼容 ArkTS 严格的索引签名约束。
    if (query === undefined) {
      return undefined;
    }

    const normalized: QueryDict = {};
    const hasStatus = (query as FeedbackQueryRequest).status;
    if (hasStatus !== undefined) {
      normalized.status = hasStatus as string;
    }

    const hasType = (query as FeedbackQueryRequest).type;
    if (hasType !== undefined) {
      normalized.type = hasType;
    }

    const hasKeyword = (query as FeedbackQueryRequest).keyword;
    if (hasKeyword !== undefined) {
      normalized.keyword = hasKeyword;
    }

    const hasLimit = (query as FeedbackQueryRequest).limit;
    if (hasLimit !== undefined) {
      normalized.limit = hasLimit;
    }

    return normalized;
  }

  private static buildQueryString(query?: QueryDict): string {
    if (query === undefined) {
      return '';
    }

    // 用 key 列表逐项展开，避免 Object.entries 在目标规范下返回元组类型导致推断失败。
    const pairs: string[] = [];
    const queryKeys: string[] = Object.keys(query);
    let index = 0;
    while (index < queryKeys.length) {
      const key = queryKeys[index];
      const rawValue = query[key];
      const value = rawValue === undefined ? undefined : `${rawValue}`;
      if (value !== undefined) {
        const text = `${value}`;
        if (text.trim() !== '') {
          pairs.push(`${encodeURIComponent(key)}=${encodeURIComponent(text)}`);
        }
      }
      index++;
    }

    if (pairs.length === 0) {
      return '';
    }

    return `?${pairs.join('&')}`;
  }

  private static async requestJson<T>(
    path: string,
    method: http.RequestMethod,
    headers: Record<string, string>,
    body?: string
  ): Promise<T | undefined> {
    const request = http.createHttp();
    const requestOptions: http.HttpRequestOptions = {
      method,
      header: headers,
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: 8000,
      readTimeout: 8000
    };
    if (body !== undefined && body.length > 0) {
      requestOptions.extraData = body;
    }

    try {
      const response = await request.request(`${BackendService.baseUrl}${path}`, requestOptions);
      if (response.responseCode >= 200 && response.responseCode < 300) {
        return JSON.parse(response.result as string) as T;
      }
      const bodyText = response.result as string;
      const parsed = JSON.parse(bodyText) as BackendError;
      console.error(`请求失败: ${response.responseCode} ${parsed.error ?? bodyText}`);
      return undefined;
  } catch (_error) {
      return undefined;
    } finally {
      request.destroy();
    }
  }

  static async sendEvent(event: AnalyticsEvent): Promise<boolean> {
    const response: FeedbackUpdateResponse | undefined = await BackendService.requestJson<FeedbackUpdateResponse>(
      '/events',
      http.RequestMethod.POST,
      BackendService.buildHeaders(),
      JSON.stringify(event)
    );
    return response !== undefined;
  }

  static async submitFeedback(request: FeedbackCreateRequest): Promise<FeedbackCreateResponse | undefined> {
    return await BackendService.requestJson<FeedbackCreateResponse>(
      '/feedback',
      http.RequestMethod.POST,
      BackendService.buildHeaders(),
      JSON.stringify(request)
    );
  }

  static async listFeedback(query?: FeedbackQueryRequest): Promise<FeedbackRecord[]> {
    const queryString = BackendService.buildQueryString(BackendService.normalizeQuery(query));
    const response = await BackendService.requestJson<FeedbackListResponse>(
      `/admin/feedback${queryString}`,
      http.RequestMethod.GET,
      BackendService.buildHeaders()
    );
    if (response === undefined) {
      return [];
    }
    return response.items;
  }

  static async updateFeedbackStatus(
    id: string,
    request: FeedbackUpdateRequest,
    adminToken: string
  ): Promise<boolean> {
    const response: FeedbackUpdateResponse | undefined = await BackendService.requestJson<FeedbackUpdateResponse>(
      `/admin/feedback/${id}`,
      http.RequestMethod.POST,
      BackendService.buildHeaders(adminToken),
      JSON.stringify(request)
    );
    return response !== undefined;
  }

  static async getDashboard(adminToken: string): Promise<DashboardPayload | undefined> {
    return await BackendService.requestJson<DashboardPayload>(
      '/admin/dashboard',
      http.RequestMethod.GET,
      BackendService.buildHeaders(adminToken)
    );
  }

  static async loadRemoteConfig(): Promise<RemoteConfig | undefined> {
    return await BackendService.requestJson<RemoteConfig>(
      '/config',
      http.RequestMethod.GET,
      BackendService.buildHeaders()
    );
  }

  static async updateRemoteConfig(
    request: RemoteConfigUpdateRequest,
    adminToken: string
  ): Promise<RemoteConfigResponse | undefined> {
    return await BackendService.requestJson<RemoteConfigResponse>(
      '/admin/config',
      http.RequestMethod.POST,
      BackendService.buildHeaders(adminToken),
      JSON.stringify(request)
    );
  }

  static async loadEntitlement(
    deviceId: string,
    appVersion: string,
    userId?: string,
    anonymousDeviceId?: string
  ): Promise<SignedEntitlementToken | undefined> {
    const body: EntitlementRefreshRequest = {
      deviceId,
      appVersion,
      userId,
      anonymousDeviceId
    };

    return await BackendService.requestJson<SignedEntitlementToken>(
      '/entitlements/refresh',
      http.RequestMethod.POST,
      BackendService.buildHeaders(),
      JSON.stringify(body)
    );
  }

  static async inspectEntitlement(
    request: InspectEntitlementRequest,
    adminToken: string
  ): Promise<SignedEntitlementToken | undefined> {
    return await BackendService.requestJson<SignedEntitlementToken>(
      '/admin/entitlements/inspect',
      http.RequestMethod.POST,
      BackendService.buildHeaders(adminToken),
      JSON.stringify(request)
    );
  }

  static async grantEntitlement(
    request: AdminEntitlementGrant,
    adminToken: string
  ): Promise<SignedEntitlementToken | undefined> {
    return await BackendService.requestJson<SignedEntitlementToken>(
      '/admin/entitlements/grant',
      http.RequestMethod.POST,
      BackendService.buildHeaders(adminToken),
      JSON.stringify(request)
    );
  }

  // 返回值可直接用于导出失败回退文案，避免后续因为空值导致崩溃。
  static extractErrorMessage(error: Error): string {
    return `后端请求失败：${error.message}`;
  }
}

interface BackendError {
  error?: string;
}
