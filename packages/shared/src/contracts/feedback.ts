// 反馈契约同时服务 App 内反馈表单和运维后台反馈中心。
// 诊断日志和附件必须是可选字段，并且需要用户明确授权后才能上传。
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
