export type TimelapseSequenceDeliveryStatus = '完成' | '已取消' | '权限被拒绝' | '部分失败' | '失败';

export type TimelapseSequenceDeliveryItemStatus =
  '完成' |
  '未写入' |
  '源文件无效' |
  '写入失败' |
  '已清理' |
  '清理失败';

export type TimelapseSequenceDeliveryCleanupStatus = '未创建' | '未改动' | '已删除' | '已清空' | '无法清理';

export type TimelapseSequenceDeliveryErrorCode =
  'INVALID_JOB' |
  'NO_FRAMES' |
  'TOO_MANY_FRAMES' |
  'DUPLICATE_FRAME_SEQUENCE' |
  'INVALID_SOURCE' |
  'SOURCE_NOT_FOUND' |
  'EMPTY_SOURCE' |
  'NOT_PNG' |
  'SOURCE_SIZE_CHANGED' |
  'PICKER_FAILED' |
  'DESTINATION_COUNT_MISMATCH' |
  'INVALID_DESTINATION' |
  'DUPLICATE_DESTINATION' |
  'DESTINATION_OPEN_FAILED' |
  'COPY_FAILED' |
  'DESTINATION_VALIDATION_FAILED';

export interface TimelapseSequenceDeliveryItemResult {
  artifactId: string;
  role: string;
  sequence: number;
  sourceUri: string;
  targetName: string;
  destinationUri?: string;
  status: TimelapseSequenceDeliveryItemStatus;
  expectedBytes: number;
  bytesWritten: number;
  message: string;
  errorCode?: TimelapseSequenceDeliveryErrorCode;
  systemErrorCode?: number;
  cleanupStatus?: TimelapseSequenceDeliveryCleanupStatus;
}

/** 仅在系统异常返回了多于帧数的目标 URI 时出现，保证额外空文件的清理也可审计。 */
export interface TimelapseSequenceDeliveryExtraTargetResult {
  destinationUri: string;
  cleanupStatus: TimelapseSequenceDeliveryCleanupStatus;
  message: string;
}

/**
 * 一个序列仅在每一帧都通过字节数和 PNG 文件头校验时返回“完成”。
 * “部分失败”保留已经完整写入并验证过的帧，但会清理每个失败帧的半成品。
 */
export interface TimelapseSequenceDeliveryResult {
  action: '保存 PNG 序列';
  status: TimelapseSequenceDeliveryStatus;
  jobId: string;
  totalFrames: number;
  savedFrames: number;
  failedFrames: number;
  cleanedFrames: number;
  items: TimelapseSequenceDeliveryItemResult[];
  extraTargets: TimelapseSequenceDeliveryExtraTargetResult[];
  message: string;
  errorCode?: TimelapseSequenceDeliveryErrorCode;
  systemErrorCode?: number;
}

export class TimelapseSequenceDeliveryError extends Error {
  readonly code: TimelapseSequenceDeliveryErrorCode;
  readonly systemErrorCode?: number;

  constructor(code: TimelapseSequenceDeliveryErrorCode, message: string, systemErrorCode?: number) {
    super(message);
    this.name = 'TimelapseSequenceDeliveryError';
    this.code = code;
    this.systemErrorCode = systemErrorCode;
  }
}
