// HarmonyOS 客户端只保留当前实际调用的反馈与最小化产品事件契约，避免把
// 运维后台、订阅管理等服务端结构一并编译进客户端。字段语义与 packages/shared 保持一致。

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

export type FeedbackAttachmentKind = "screenshot" | "diagnostic" | "image";
export type FeedbackAttachmentMediaType = "image/jpeg" | "image/png" | "text/plain";

export interface FeedbackAttachmentUpload {
  clientAttachmentId: string;
  kind: FeedbackAttachmentKind;
  fileName: string;
  mediaType: FeedbackAttachmentMediaType;
  byteLength: number;
  dataBase64: string;
}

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
  // 仅兼容旧版本；该字段不代表已经附带截图。
  includeScreenshotHint?: boolean;
  attachments?: FeedbackAttachmentUpload[];
}

export interface FeedbackCreateResponse {
  feedbackId: string;
  status: FeedbackStatus;
}

export type AnalyticsEventName =
  | "app_open"
  | "project_create"
  | "image_import"
  | "raw_import"
  | "raw_import_failed"
  | "workflow_start"
  | "workflow_success"
  | "workflow_failed"
  | "export_success"
  | "export_failed"
  | "delivery_failed"
  | "subscription_trial_start"
  | "subscription_purchase_success"
  | "feedback_submit"
  | "crash_report";

export type AnalyticsDeviceType = "pc" | "pad" | "unknown";
export type AnalyticsPropertyValue = string | number | boolean;

export interface AnalyticsEvent {
  name: AnalyticsEventName;
  anonymousDeviceId: string;
  appVersion: string;
  deviceType: AnalyticsDeviceType;
  occurredAt: string;
  properties?: Record<string, AnalyticsPropertyValue>;
}
