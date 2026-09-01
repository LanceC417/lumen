/**
 * 系统分享入口的纯逻辑边界。真实 URI 的授权读取与沙箱复制由
 * ExternalImportService 负责，这里只做去重、文件类型、安全文件名、
 * 字节预算和不含用户路径的恢复提示判定。
 */

import { isRawCandidateExtension, rawReleaseReady } from '../raw/RawFormatPolicy.ts';

export const LUMEN_EXTERNAL_IMPORT_EVENT: string = 'lumen.external-import.received';
export const LUMEN_SHARE_ACTION_SINGLE: string = 'ohos.want.action.sendData';
export const LUMEN_SHARE_ACTION_MULTIPLE: string = 'ohos.want.action.sendMultipleData';
export const LUMEN_EXTERNAL_IMPORT_MAX_FILES: number = 500;
// 系统分享会先把授权 URI 复制进应用收件箱。数量上限不能替代容量上限：
// 单个异常大文件或连续多个分享批次都可能耗尽 Pad 存储，因此同时约束
// 单文件与整个待处理收件箱的实际字节数。4 GiB 足以覆盖专业相机 RAW、
// 16-bit TIFF 和超大图；8 GiB 则避免仅凭一个分享批次耗尽 64 GB Pad。
export const LUMEN_EXTERNAL_IMPORT_MAX_FILE_BYTES: number = 4 * 1024 * 1024 * 1024;
export const LUMEN_EXTERNAL_IMPORT_MAX_INBOX_BYTES: number = 8 * 1024 * 1024 * 1024;
export const LUMEN_EXTERNAL_IMPORT_MIN_FREE_BYTES: number = 1024 * 1024 * 1024;

/** 收件箱和导入库都使用平铺文件；恢复回执不能通过 ../、子目录或根目录别名越界。 */
export function isDirectExternalImportFile(directory: string, path: string): boolean {
  const prefix = `${directory}/`;
  if (typeof path !== 'string' || !path.startsWith(prefix)) return false;
  const name = path.substring(prefix.length);
  return name !== '' && name !== '.' && name !== '..' &&
    name.indexOf('/') < 0 && name.indexOf('\\') < 0 && name.indexOf('\0') < 0;
}

export type ExternalImportByteBudgetDecision =
  'accepted' | 'empty' | 'invalid-size' | 'file-too-large' | 'inbox-too-large' | 'storage-reserve';

export interface ExternalImportRejectionSummary {
  unsupportedOrExcess: number;
  unreadable: number;
  empty: number;
  fileTooLarge: number;
  inboxTooLarge: number;
  storageReserve: number;
}

const SUPPORTED_RENDERED_IMAGE_EXTENSIONS: readonly string[] = [
  'jpg', 'jpeg', 'png', 'tif', 'tiff', 'heif', 'heic', 'webp', 'bmp', 'gif'
];

/**
 * 在任何文件复制发生前判定实际字节预算。减法形式避免
 * `currentBytes + fileBytes` 在未来扩大阈值时出现安全整数溢出。
 */
export function evaluateExternalImportByteBudget(
  fileBytes: number,
  currentInboxBytes: number,
  maximumFileBytes: number = LUMEN_EXTERNAL_IMPORT_MAX_FILE_BYTES,
  maximumInboxBytes: number = LUMEN_EXTERNAL_IMPORT_MAX_INBOX_BYTES
): ExternalImportByteBudgetDecision {
  if (!Number.isSafeInteger(fileBytes) || !Number.isSafeInteger(currentInboxBytes) ||
    !Number.isSafeInteger(maximumFileBytes) || !Number.isSafeInteger(maximumInboxBytes) ||
    fileBytes < 0 || currentInboxBytes < 0 || maximumFileBytes <= 0 || maximumInboxBytes <= 0) {
    return 'invalid-size';
  }
  if (fileBytes === 0) {
    return 'empty';
  }
  if (fileBytes > maximumFileBytes) {
    return 'file-too-large';
  }
  if (currentInboxBytes > maximumInboxBytes || fileBytes > maximumInboxBytes - currentInboxBytes) {
    return 'inbox-too-large';
  }
  return 'accepted';
}

/**
 * 文件复制前用 statvfs 的实时总量/可用量保留系统安全空间：至少 1 GiB，
 * 且在大容量设备上至少保留卷总量的 10%。该门禁独立于 8 GiB 收件箱上限。
 */
export function evaluateExternalImportStorageBudget(
  fileBytes: number,
  freeBytes: number,
  totalBytes: number,
  minimumFreeBytes: number = LUMEN_EXTERNAL_IMPORT_MIN_FREE_BYTES
): ExternalImportByteBudgetDecision {
  if (!Number.isSafeInteger(fileBytes) || !Number.isSafeInteger(freeBytes) ||
    !Number.isSafeInteger(totalBytes) || !Number.isSafeInteger(minimumFreeBytes) ||
    fileBytes < 0 || freeBytes < 0 || totalBytes <= 0 || minimumFreeBytes <= 0 || freeBytes > totalBytes) {
    return 'invalid-size';
  }
  const reserveBytes = Math.max(minimumFreeBytes, Math.ceil(totalBytes / 10));
  if (freeBytes < reserveBytes || fileBytes > freeBytes - reserveBytes) {
    return 'storage-reserve';
  }
  return 'accepted';
}

/**
 * 生成不包含 URI、路径或底层异常正文的可恢复中文提示。
 * 用户可以据此分批分享、压缩单文件或改用主动文件导入。
 */
export function externalImportReceiptMessage(
  acceptedCount: number,
  summary: ExternalImportRejectionSummary
): string {
  const accepted = Math.max(0, Math.floor(Number.isFinite(acceptedCount) ? acceptedCount : 0));
  const unsupportedOrExcess = normalizedExternalImportCount(summary.unsupportedOrExcess);
  const unreadable = normalizedExternalImportCount(summary.unreadable);
  const empty = normalizedExternalImportCount(summary.empty);
  const fileTooLarge = normalizedExternalImportCount(summary.fileTooLarge);
  const inboxTooLarge = normalizedExternalImportCount(summary.inboxTooLarge);
  const storageReserve = normalizedExternalImportCount(summary.storageReserve);
  const rejected = unsupportedOrExcess + unreadable + empty + fileTooLarge + inboxTooLarge + storageReserve;

  if (accepted > 0 && rejected === 0) {
    return `已接收 ${accepted} 张照片，请选择一项风光工作流`;
  }

  const reasons: string[] = [];
  if (unsupportedOrExcess > 0) {
    reasons.push(`${unsupportedOrExcess} 项格式不支持或超过 500 张数量上限`);
  }
  if (unreadable > 0) {
    reasons.push(`${unreadable} 项未获得读取授权`);
  }
  if (empty > 0) {
    reasons.push(`${empty} 项为空文件`);
  }
  if (fileTooLarge > 0) {
    reasons.push(`${fileTooLarge} 项超过单文件 4 GiB 上限，请先转换或压缩后重试`);
  }
  if (inboxTooLarge > 0) {
    reasons.push(`${inboxTooLarge} 项会使待处理分享素材超过 8 GiB，请先处理现有素材或分批分享`);
  }
  if (storageReserve > 0) {
    reasons.push(`${storageReserve} 项会占用系统保留空间，请清理存储后重试或减少每批数量`);
  }

  if (accepted > 0) {
    return `已安全接收 ${accepted} 张；${reasons.join('；')}；可继续选择工作流`;
  }
  if (reasons.length > 0) {
    return `${reasons.join('；')}。未写入受限文件，可调整后重新分享或改用“文件 / RAW 导入”`;
  }
  return '未收到可读的图片或 RAW；请确认文件类型和分享授权后重试';
}

function normalizedExternalImportCount(value: number): number {
  if (!Number.isFinite(value) || value <= 0) {
    return 0;
  }
  return Math.floor(value);
}

export function normalizeExternalShareUris(
  primaryUri: string,
  streamUris: string[],
  maximum: number = LUMEN_EXTERNAL_IMPORT_MAX_FILES
): string[] {
  const result: string[] = [];
  const candidates: string[] = primaryUri.trim() === '' ? streamUris : [primaryUri].concat(streamUris);
  const limit = Math.max(1, Math.min(LUMEN_EXTERNAL_IMPORT_MAX_FILES, Math.round(maximum)));
  for (let index = 0; index < candidates.length && result.length < limit; index += 1) {
    const uri = candidates[index].trim();
    if (uri === '' || result.indexOf(uri) >= 0 || !isSupportedExternalShareUri(uri)) {
      continue;
    }
    result.push(uri);
  }
  return result;
}

export function isSupportedExternalShareUri(uri: string): boolean {
  const trimmed = uri.trim();
  if (trimmed === '') {
    return false;
  }
  const lower = trimmed.toLowerCase();
  const supportedScheme = lower.startsWith('file://') || lower.startsWith('content://') ||
    lower.startsWith('datashare://') || trimmed.startsWith('/');
  if (!supportedScheme) {
    return false;
  }
  return isSupportedExternalShareExtension(externalShareExtension(trimmed));
}

export function isSupportedExternalShareExtension(extension: string): boolean {
  const normalized = extension.trim().toLowerCase();
  if (SUPPORTED_RENDERED_IMAGE_EXTENSIONS.indexOf(normalized) >= 0) return true;
  // 外部分享在复制前执行与首页一致的失败关闭门禁，不能把内部 RAW 探测能力当作公开支持。
  return isRawCandidateExtension(normalized) && rawReleaseReady();
}

export function externalShareExtension(uri: string): string {
  const fileName = externalShareFileName(uri);
  const dot = fileName.lastIndexOf('.');
  if (dot < 0 || dot === fileName.length - 1) {
    return '';
  }
  return fileName.substring(dot + 1).toLowerCase();
}

export function externalShareFileName(uri: string): string {
  let decoded = uri.trim();
  try {
    decoded = decodeURIComponent(decoded);
  } catch (_error) {
  }
  const query = decoded.indexOf('?');
  if (query >= 0) {
    decoded = decoded.substring(0, query);
  }
  const fragment = decoded.indexOf('#');
  if (fragment >= 0) {
    decoded = decoded.substring(0, fragment);
  }
  const segments = decoded.split('/');
  const candidate = segments.length === 0 ? '' : segments[segments.length - 1].trim();
  return candidate === '' ? '未命名图片' : candidate;
}

export function safeExternalShareFileName(uri: string, index: number): string {
  const source = externalShareFileName(uri);
  let normalized = '';
  for (let offset = 0; offset < source.length && normalized.length < 80; offset += 1) {
    const code = source.charCodeAt(offset);
    const invalid = code < 32 || code === 34 || code === 42 || code === 47 || code === 58 ||
      code === 60 || code === 62 || code === 63 || code === 92 || code === 124;
    normalized += invalid ? '-' : source[offset];
  }
  normalized = normalized.trim();
  if (normalized === '' || normalized === '.' || normalized === '..') {
    normalized = `图片-${Math.max(1, Math.round(index) + 1)}.${externalShareExtension(uri)}`;
  }
  const prefix = String(Math.max(1, Math.round(index) + 1)).padStart(3, '0');
  return `${prefix}-${normalized}`;
}

export function isSafeExternalReceiptId(receiptId: string): boolean {
  if (receiptId.length < 8 || receiptId.length > 80) {
    return false;
  }
  for (let index = 0; index < receiptId.length; index += 1) {
    const code = receiptId.charCodeAt(index);
    const digit = code >= 48 && code <= 57;
    const uppercase = code >= 65 && code <= 90;
    const lowercase = code >= 97 && code <= 122;
    if (!digit && !uppercase && !lowercase && code !== 45 && code !== 95) {
      return false;
    }
  }
  return true;
}
