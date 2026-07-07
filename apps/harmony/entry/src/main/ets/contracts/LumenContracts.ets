// 鸿蒙端用于避免与共享包路径解析冲突的本地契约副本。
// 只放前端调用后台需要的最小类型，保持接口语义与共享包一致。

export type AnalyticsEventName =
  "app_open"
  | "project_create"
  | "image_import"
  | "raw_import"
  | "raw_import_failed"
  | "export_success"
  | "export_failed"
  | "subscription_trial_start"
  | "subscription_purchase_success"
  | "feedback_submit"
  | "crash_report";

export interface AnalyticsEvent {
  name: AnalyticsEventName;
  anonymousDeviceId: string;
  appVersion: string;
  deviceType: "pc" | "pad" | "unknown";
  occurredAt: string;
  properties?: Record<string, string | number | boolean>;
}

export type FeedbackType =
  | "suggestion"
  | "bug"
  | "crash"
  | "rawCompatibility"
  | "importExport"
  | "subscription"
  | "other";

export type FeedbackStatus =
  | "new"
  | "viewed"
  | "needMoreInfo"
  | "confirmed"
  | "fixing"
  | "fixed"
  | "closed"
  | "deferred";

export interface FeedbackCreateRequest {
  type: FeedbackType;
  title: string;
  description: string;
  appVersion: string;
  deviceType: "pc" | "pad" | "unknown";
  systemVersion: string;
  contact?: string;
  userId?: string;
  anonymousDeviceId?: string;
  includeDiagnosticLog?: boolean;
  includeScreenshotHint?: boolean;
}

export interface FeedbackRecord extends FeedbackCreateRequest {
  id: string;
  status: FeedbackStatus;
  createdAt: string;
  updatedAt: string;
  note?: string;
  handledBy?: string;
}

export interface FeedbackCreateResponse {
  feedbackId: string;
  status: FeedbackStatus;
}

export interface FeedbackQueryRequest {
  status?: FeedbackStatus;
  type?: FeedbackType;
  keyword?: string;
  limit?: number;
}

export interface FeedbackUpdateRequest {
  status?: FeedbackStatus;
  note?: string;
  handledBy?: string;
}

export interface FeedbackUpdateResponse {
  id: string;
  status: FeedbackStatus;
  updatedAt: string;
  message: string;
}

export interface FeatureFlags {
  enableAdvancedAdjustments: boolean;
  enableMaskTools: boolean;
  enableLocalExport: boolean;
  enableCloudSyncPlaceholder: boolean;
  enableAiEnginePlaceholder: boolean;
  enableAiAgentPlaceholder: boolean;
}

export interface PlanLimits {
  freeMaxProjects: number;
  freeMaxLayers: number;
  freeMaxExportLongEdge: number;
}

export interface RemoteConfig {
  version: number;
  updatedAt: string;
  featureFlags: FeatureFlags;
  planLimits: PlanLimits;
  watermarkText: string;
}

export interface RemoteConfigUpdateRequest {
  version?: number;
  featureFlags?: Partial<FeatureFlags>;
  planLimits?: Partial<PlanLimits>;
  watermarkText?: string;
}

export interface RemoteConfigResponse {
  version: number;
  updatedAt: string;
}

export interface SignedEntitlementToken {
  userId?: string;
  anonymousDeviceId?: string;
  deviceId: string;
  plan: "free" | "pro_monthly" | "pro_yearly" | "education";
  features: string[];
  limits: Record<string, number>;
  issuedAt: string;
  expiresAt: string;
  entitlementVersion: number;
  riskState: "normal" | "suspicious" | "blocked";
  signature: string;
}

export interface EntitlementRefreshRequest {
  userId?: string;
  anonymousDeviceId?: string;
  deviceId: string;
  appVersion: string;
  previousTokenId?: string;
}
