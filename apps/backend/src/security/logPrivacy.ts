/** 日志只保留固定路由模板与错误类别；不记录查询词、身份头、反馈正文或异常原文。 */
export function requestLogSummary(request: {
  method?: string | undefined;
  routeOptions?: { url?: string | undefined } | undefined;
}): Record<string, string> {
  return { method: request.method ?? '', route: request.routeOptions?.url ?? 'unmatched' };
}

interface SafeErrorLog extends Record<string, string | number> { type: string; message: string; stack: string; }

export function errorLogSummary(error: unknown): SafeErrorLog {
  if (typeof error !== 'object' || error === null) return { type: 'Error', message: '[redacted]', stack: '' };
  const record = error as Record<string, unknown>;
  const result: SafeErrorLog = { type: 'Error', message: '[redacted]', stack: '' };
  if (typeof record.name === 'string' && /^[A-Za-z][A-Za-z0-9_]{0,63}$/.test(record.name)) {
    result.type = record.name;
  }
  if (typeof record.code === 'string' && /^[A-Z0-9_]{1,64}$/.test(record.code)) result.code = record.code;
  if (typeof record.statusCode === 'number' && Number.isInteger(record.statusCode)) {
    result.statusCode = record.statusCode;
  }
  return result;
}
