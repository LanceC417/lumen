const MARKED_ERROR_CODE = /(?:Error\s*Code|系统错误码|系统错误|错误码)\s*[:：]?\s*-?\d+/gi;
const LEADING_NUMERIC_CODE = /^\s*-?\d{3,}\s*(?:[:：-]\s*|\s+)/;
const EMPTY_PARENS = /[（(]\s*[)）]/g;
const REPEATED_WHITESPACE = /\s+/g;

/**
 * 将可能来自系统异常的 message 变成可直接展示的文本。
 *
 * 内部错误对象仍保存 code 供状态机和日志使用；这里仅清除系统码标记及裸数字前缀，
 * 避免把 201、10106102、7700103 一类开发诊断信息暴露给最终用户。
 */
export function toUserFacingErrorMessage(message: string, fallback: string): string {
  const normalizedFallback = fallback.trim() === '' ? '操作失败，请稍后重试' : fallback.trim();
  if (message === undefined || message === null) {
    return normalizedFallback;
  }
  let cleaned = String(message).replace(MARKED_ERROR_CODE, '');
  cleaned = cleaned.replace(LEADING_NUMERIC_CODE, '');
  cleaned = cleaned.replace(EMPTY_PARENS, '');
  cleaned = cleaned.replace(REPEATED_WHITESPACE, ' ').trim();
  cleaned = cleaned.replace(/^[：:，,；;\s]+/, '').replace(/[：:，,；;\s]+$/, '').trim();
  return cleaned === '' ? normalizedFallback : cleaned;
}
