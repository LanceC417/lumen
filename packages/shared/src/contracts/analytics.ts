// 数据事件只用于产品级统计，不能包含原图、项目文档内容或图层数据。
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

/**
 * 运营事件中的字符串都必须来自受控枚举。事件通道不接受文件名、路径、URI、
 * 项目标识、错误正文或任何可自由填写的诊断文本。
 */
export type AnalyticsEventSource =
  | "file_picker"
  | "gallery"
  | "share"
  | "clipboard"
  | "continuation"
  | "blank"
  | "external";

export type AnalyticsMediaFormat =
  | "jpeg"
  | "png"
  | "tiff"
  | "raw"
  | "heif"
  | "mp4"
  | "other";

export type AnalyticsWorkflowKind =
  | "hdr"
  | "focus-stack"
  | "stack"
  | "panorama"
  | "milky-way-star-reduction"
  | "timelapse";

export type AnalyticsEventStage =
  | "import"
  | "probe"
  | "develop"
  | "preflight"
  | "align"
  | "merge"
  | "render"
  | "encode"
  | "deliver"
  | "feedback"
  | "runtime";

export type AnalyticsFailureCategory =
  | "unsupported_format"
  | "invalid_input"
  | "permission_denied"
  | "insufficient_storage"
  | "memory_limit"
  | "cancelled"
  | "network_unavailable"
  | "decode_failed"
  | "encode_failed"
  | "alignment_failed"
  | "backend_rejected"
  | "corrupted_file"
  | "unknown";

export type AnalyticsOutputKind =
  | "image"
  | "image_sequence"
  | "video"
  | "project";

export type AnalyticsColorProfile = "sRGB" | "Display P3" | "Adobe RGB (1998)";

export interface AnalyticsEvent {
  name: AnalyticsEventName;
  anonymousDeviceId: string;
  appVersion: string;
  deviceType: "pc" | "pad" | "unknown";
  occurredAt: string;
  properties?: Record<string, string | number | boolean>;
}

export interface AdminAnalyticsEventQuery {
  name?: AnalyticsEventName;
  stage?: AnalyticsEventStage;
  workflowKind?: AnalyticsWorkflowKind;
  limit?: number;
}

/** 管理后台只收到运营排障需要的投影，不返回匿名设备标识或原始 properties。 */
export interface AdminAnalyticsEventItem {
  name: AnalyticsEventName;
  appVersion: string;
  deviceType: AnalyticsEvent["deviceType"];
  occurredAt: string;
  stage?: AnalyticsEventStage;
  workflowKind?: AnalyticsWorkflowKind;
  failureCategory?: AnalyticsFailureCategory;
}

export interface AdminAnalyticsEventsResponse {
  items: AdminAnalyticsEventItem[];
  matchedCount: number;
  limit: number;
}

export interface DashboardSummary {
  downloads: number;
  dau: number;
  wau: number;
  feedbackCount: number;
  openFeedbackCount: number;
  crashCount: number;
  rawImportFailures: number;
  workflowFailures: number;
  deliveryFailures: number;
  proTrials: number;
  proConversions: number;
}
