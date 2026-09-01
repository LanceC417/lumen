export class ApiError extends Error {
  readonly status: number;

  constructor(status: number, message: string) {
    super(message);
    this.name = "ApiError";
    this.status = status;
  }
}

export async function requestJson<T>(input: RequestInfo | URL, init?: RequestInit): Promise<T> {
  return withDeadline(input, init, async (response) => {
    const payload = await readJson(response);

    if (!response.ok) {
      const message = isRecord(payload) && typeof payload.error === "string"
        ? payload.error
        : `请求失败（HTTP ${response.status}）`;
      throw new ApiError(response.status, message);
    }

    return payload as T;
  });
}

export async function requestBlob(input: RequestInfo | URL, init?: RequestInit): Promise<Blob> {
  return withDeadline(input, init, async (response) => {
    if (!response.ok) {
      const payload = await readJson(response);
      const message = isRecord(payload) && typeof payload.error === "string"
        ? payload.error
        : `请求失败（HTTP ${response.status}）`;
      throw new ApiError(response.status, message);
    }
    return response.blob();
  });
}

/** 会话取消与整次请求超时都覆盖响应体；禁止重定向把管理凭据带到其它来源。 */
async function withDeadline<T>(input: RequestInfo | URL, init: RequestInit | undefined,
  consume: (response: Response) => Promise<T>): Promise<T> {
  const controller = new AbortController();
  const abortFromCaller = (): void => controller.abort();
  const timer = setTimeout(() => controller.abort(), 30_000);
  init?.signal?.addEventListener('abort', abortFromCaller, { once: true });
  if (init?.signal?.aborted) controller.abort();
  try {
    const response = await fetch(input, { ...init, signal: controller.signal,
      credentials: 'same-origin', mode: 'same-origin', redirect: 'error' });
    return await consume(response);
  } catch (error) {
    if (controller.signal.aborted && !init?.signal?.aborted) throw new ApiError(0, '请求超时，请重试。');
    throw error;
  } finally {
    clearTimeout(timer);
    init?.signal?.removeEventListener('abort', abortFromCaller);
  }
}

async function readJson(response: Response): Promise<unknown> {
  try {
    return await response.json();
  } catch {
    if (!response.ok) {
      throw new ApiError(response.status, `请求失败（HTTP ${response.status}）`);
    }
    throw new ApiError(response.status, "服务端返回了无法解析的数据");
  }
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}
