export type ExportDeliveryStatus = '完成' | '已取消' | '权限被拒绝' | '失败';

export type ExportDeliveryAction = '系统分享' | '保存到图库';

export interface ExportDeliveryResult {
  action: ExportDeliveryAction;
  status: ExportDeliveryStatus;
  sourceUri: string;
  // 保存到图库时为系统创建的媒体库 URI；分享时通常为空。
  destinationUri?: string;
  // 分享目标能力名称，仅在系统明确回报完成时提供。
  targetName?: string;
  message: string;
  errorCode?: number;
}

export type ExportDeliveryErrorCode =
  'INVALID_SOURCE' |
  'SOURCE_NOT_FOUND' |
  'EMPTY_SOURCE' |
  'UNSUPPORTED_FORMAT' |
  'CACHE_COPY_FAILED' |
  'VIEW_FAILED';

export class ExportDeliveryError extends Error {
  readonly code: ExportDeliveryErrorCode;

  constructor(code: ExportDeliveryErrorCode, message: string) {
    super(message);
    this.code = code;
    this.name = 'ExportDeliveryError';
  }
}
