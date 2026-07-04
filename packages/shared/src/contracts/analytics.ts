// 数据事件只用于产品级统计，不能包含原图、项目文档内容或图层数据。
export type AnalyticsEventName =
  | "app_open"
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

export interface DashboardSummary {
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
