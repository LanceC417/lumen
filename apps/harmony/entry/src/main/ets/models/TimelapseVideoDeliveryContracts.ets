export type TimelapseVideoDeliveryStatus = '完成' | '已取消' | '权限被拒绝' | '失败';

export type TimelapseVideoDeliveryAction = '另存为 MP4' | '系统分享';

export type TimelapseVideoDeliveryErrorCode =
  'INVALID_SOURCE' |
  'SOURCE_NOT_FOUND' |
  'EMPTY_SOURCE' |
  'NOT_MP4' |
  'PICKER_FAILED' |
  'INVALID_DESTINATION' |
  'DESTINATION_OPEN_FAILED' |
  'COPY_FAILED' |
  'DESTINATION_VALIDATION_FAILED' |
  'SHARE_FAILED';

export type TimelapseVideoDeliveryCleanupStatus = '未改动' | '已删除' | '已清空' | '无法清理';

/**
 * 交付方法只在系统明确回报成功时返回“完成”。
 * 用户关闭选择器/分享面板属于“已取消”，不会被伪装成交付成功。
 */
export interface TimelapseVideoDeliveryResult {
  action: TimelapseVideoDeliveryAction;
  status: TimelapseVideoDeliveryStatus;
  sourceUri: string;
  destinationUri?: string;
  targetName?: string;
  bytesWritten?: number;
  message: string;
  errorCode?: TimelapseVideoDeliveryErrorCode;
  systemErrorCode?: number;
  /** 写入失败时对系统已创建目标文件的清理结果。 */
  cleanupStatus?: TimelapseVideoDeliveryCleanupStatus;
}

export class TimelapseVideoDeliveryError extends Error {
  readonly code: TimelapseVideoDeliveryErrorCode;
  readonly systemErrorCode?: number;

  constructor(code: TimelapseVideoDeliveryErrorCode, message: string, systemErrorCode?: number) {
    super(message);
    this.name = 'TimelapseVideoDeliveryError';
    this.code = code;
    this.systemErrorCode = systemErrorCode;
  }
}
