export class ApiError extends Error {
  readonly status: number;

  constructor(status: number, message: string) {
    super(message);
    this.name = "ApiError";
    this.status = status;
  }
}

export async function requestJson<T>(input: RequestInfo | URL, init?: RequestInit): Promise<T> {
  const response = await fetch(input, init);
  const payload = await readJson(response);

  if (!response.ok) {
    const message = isRecord(payload) && typeof payload.error === "string"
      ? payload.error
      : `请求失败（HTTP ${response.status}）`;
    throw new ApiError(response.status, message);
  }

  return payload as T;
}

export async function requestBlob(input: RequestInfo | URL, init?: RequestInit): Promise<Blob> {
  const response = await fetch(input, init);
  if (!response.ok) {
    const payload = await readJson(response);
    const message = isRecord(payload) && typeof payload.error === "string"
      ? payload.error
      : `请求失败（HTTP ${response.status}）`;
    throw new ApiError(response.status, message);
  }
  return response.blob();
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
