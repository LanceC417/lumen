export type ClipboardImageAvailabilityState =
  'EMPTY' |
  'LOCAL_IMAGE' |
  'REMOTE_DATA' |
  'NOT_IMAGE';

export interface ClipboardImageAvailability {
  state: ClipboardImageAvailabilityState;
  hasPixelMap: boolean;
  hasImageUri: boolean;
}

export type ClipboardImageImportErrorCode =
  'EMPTY_CLIPBOARD' |
  'NO_IMAGE' |
  'REMOTE_DATA' |
  'PERMISSION_DENIED' |
  'READ_FAILED' |
  'INVALID_IMAGE' |
  'PERSIST_FAILED';

/**
 * 剪贴板导入的可判别错误。界面层可以直接展示 message，也可以根据 code
 * 提供“重新授权”等恢复动作；服务不会用空素材或示例数据伪装成功。
 */
export class ClipboardImageImportError extends Error {
  readonly code: ClipboardImageImportErrorCode;
  readonly systemCode?: number;

  constructor(code: ClipboardImageImportErrorCode, message: string, systemCode?: number) {
    super(message);
    this.name = 'ClipboardImageImportError';
    this.code = code;
    this.systemCode = systemCode;
  }
}
