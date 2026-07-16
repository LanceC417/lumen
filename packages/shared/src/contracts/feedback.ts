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

export type FeedbackAttachmentKind = "screenshot" | "diagnostic" | "image";

export type FeedbackAttachmentMediaType = "image/jpeg" | "image/png" | "text/plain";

/**
 * 客户端提交时使用的短生命周期载荷。dataBase64 只用于一次上传或本机离线队列，
 * 服务端必须在校验并落盘后移除它，不能写入反馈状态文件或返回给管理端。
 */
export interface FeedbackAttachmentUpload {
  clientAttachmentId: string;
  kind: FeedbackAttachmentKind;
  fileName: string;
  mediaType: FeedbackAttachmentMediaType;
  byteLength: number;
  dataBase64: string;
}

/** 服务端确认写入附件文件后生成的只读元数据。 */
export interface FeedbackAttachmentRef {
  id: string;
  kind: FeedbackAttachmentKind;
  fileName: string;
  mediaType: FeedbackAttachmentMediaType;
  byteLength: number;
  sha256: string;
  createdAt: string;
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
  /** @deprecated 旧客户端的意愿提示，不代表存在截图；新客户端应提交 attachments。 */
  includeScreenshotHint?: boolean;
  attachments?: FeedbackAttachmentUpload[];
}

export interface FeedbackRecord extends Omit<FeedbackCreateRequest, "attachments"> {
  id: string;
  status: FeedbackStatus;
  createdAt: string;
  updatedAt: string;
  attachmentRefs?: FeedbackAttachmentRef[];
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
