export type FeedbackAttachmentKindValue = 'screenshot' | 'diagnostic' | 'image';
export type FeedbackAttachmentMediaTypeValue = 'image/jpeg' | 'image/png' | 'text/plain';

export interface FeedbackAttachmentShape {
  clientAttachmentId: string;
  kind: FeedbackAttachmentKindValue;
  fileName: string;
  mediaType: FeedbackAttachmentMediaTypeValue;
  byteLength: number;
  dataBase64: string;
}

export const MAX_FEEDBACK_ATTACHMENTS = 3;
export const MAX_FEEDBACK_IMAGE_BYTES = 5 * 1024 * 1024;
export const MAX_FEEDBACK_DIAGNOSTIC_BYTES = 128 * 1024;
export const MAX_FEEDBACK_ATTACHMENT_TOTAL_BYTES = 8 * 1024 * 1024;
export const MAX_FEEDBACK_OUTBOX_RECORDS = 20;
export const MAX_FEEDBACK_OUTBOX_BYTES = 24 * 1024 * 1024;

export function sanitizeFeedbackAttachmentFileName(value: string, fallback: string): string {
  const normalized = value.trim().replace(/[\\/\u0000-\u001f\u007f]/g, '-').substring(0, 120);
  return normalized === '' ? fallback : normalized;
}

export function isPngAttachment(bytes: Uint8Array): boolean {
  const signature = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];
  if (bytes.byteLength < signature.length) {
    return false;
  }
  for (let index = 0; index < signature.length; index += 1) {
    if (bytes[index] !== signature[index]) {
      return false;
    }
  }
  return true;
}

export function isJpegAttachment(bytes: Uint8Array): boolean {
  return bytes.byteLength >= 4
    && bytes[0] === 0xff && bytes[1] === 0xd8
    && bytes[bytes.byteLength - 2] === 0xff && bytes[bytes.byteLength - 1] === 0xd9;
}

export function validateFeedbackAttachments(attachments: FeedbackAttachmentShape[]): void {
  if (attachments.length > MAX_FEEDBACK_ATTACHMENTS) {
    throw new Error(`最多附加 ${MAX_FEEDBACK_ATTACHMENTS} 个文件`);
  }
  let totalBytes = 0;
  const identifiers: Set<string> = new Set<string>();
  for (let index = 0; index < attachments.length; index += 1) {
    const item = attachments[index];
    if (!/^[A-Za-z0-9_-]{8,100}$/.test(item.clientAttachmentId)
      || identifiers.has(item.clientAttachmentId)) {
      throw new Error('附件编号无效或重复');
    }
    identifiers.add(item.clientAttachmentId);
    if (item.fileName.trim() === '' || item.fileName.length > 120 || /[\\/\u0000-\u001f\u007f]/.test(item.fileName)) {
      throw new Error('附件文件名无效');
    }
    if (!Number.isInteger(item.byteLength) || item.byteLength < 1) {
      throw new Error('附件大小无效');
    }
    if (item.kind === 'diagnostic') {
      if (item.mediaType !== 'text/plain' || item.byteLength > MAX_FEEDBACK_DIAGNOSTIC_BYTES) {
        throw new Error('诊断文本不能超过 128 KiB');
      }
    } else if ((item.mediaType !== 'image/jpeg' && item.mediaType !== 'image/png')
      || item.byteLength > MAX_FEEDBACK_IMAGE_BYTES) {
      throw new Error('图片必须是 5 MiB 以内的 JPEG 或 PNG');
    }
    if (decodedBase64Length(item.dataBase64) !== item.byteLength) {
      throw new Error('附件编码长度不一致');
    }
    totalBytes += item.byteLength;
  }
  if (totalBytes > MAX_FEEDBACK_ATTACHMENT_TOTAL_BYTES) {
    throw new Error('附件总大小不能超过 8 MiB');
  }
}

export function feedbackRequestAttachmentBytes(value: { attachments?: FeedbackAttachmentShape[] }): number {
  const attachments = value.attachments ?? [];
  let total = 0;
  for (let index = 0; index < attachments.length; index += 1) {
    total += attachments[index].byteLength;
  }
  return total;
}

export function decodedBase64Length(value: string): number {
  if (value === '' || value.length % 4 !== 0 || !/^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/.test(value)) {
    return -1;
  }
  let padding = 0;
  if (value.endsWith('==')) {
    padding = 2;
  } else if (value.endsWith('=')) {
    padding = 1;
  }
  return value.length / 4 * 3 - padding;
}
