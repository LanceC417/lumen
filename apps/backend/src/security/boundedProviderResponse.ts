import { CommerceProviderUnavailableError } from './commerceVerification';

/** 在流入过程中限额，不先把整个第三方响应读入内存；超时持续覆盖响应体。 */
export async function readBoundedProviderJson(
  response: Response,
  signal: AbortSignal,
  maximumBytes: number
): Promise<Record<string, unknown>> {
  const reader = response.body?.getReader();
  if (reader === undefined) throw new Error('华为账号响应不是有效 JSON');
  const cancelOnAbort = (): void => { void reader.cancel().catch(() => {}); };
  signal.addEventListener('abort', cancelOnAbort, { once: true });
  const chunks: Uint8Array[] = [];
  let byteLength = 0;
  try {
    const declaredLength = Number(response.headers.get('content-length') ?? 0);
    if (declaredLength > maximumBytes) throw new Error('华为账号响应超过安全限制');
    while (true) {
      if (signal.aborted) throw new CommerceProviderUnavailableError('华为账号服务响应超时');
      const chunk = await reader.read();
      if (signal.aborted) throw new CommerceProviderUnavailableError('华为账号服务响应超时');
      if (chunk.done) break;
      byteLength += chunk.value.byteLength;
      if (byteLength > maximumBytes) throw new Error('华为账号响应超过安全限制');
      chunks.push(chunk.value);
    }
    let parsed: unknown;
    try {
      parsed = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(Buffer.concat(chunks)));
    } catch {
      throw new Error('华为账号响应不是有效 JSON');
    }
    if (typeof parsed !== 'object' || parsed === null || Array.isArray(parsed)) {
      throw new Error('华为账号响应必须是对象');
    }
    return parsed as Record<string, unknown>;
  } finally {
    signal.removeEventListener('abort', cancelOnAbort);
    // 拒绝超限或损坏响应时主动释放连接，避免后台仍继续接收无用数据。
    await reader.cancel().catch(() => {});
    reader.releaseLock();
  }
}
