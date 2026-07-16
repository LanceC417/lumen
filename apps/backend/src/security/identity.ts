import { constantTimeEqual, hmacSha256Base64Url } from "./hmac";

type HeaderValue = string | string[] | undefined;
type HeaderMap = Record<string, HeaderValue>;

interface IdentityTokenPayload {
  version: 1;
  userId: string;
  deviceId: string;
  issuedAt: string;
  expiresAt: string;
}

export interface RequestIdentity {
  deviceId: string;
  anonymousDeviceId?: string;
  userId?: string;
}

export class RequestIdentityError extends Error {
  constructor(readonly statusCode: 400 | 401 | 403, message: string) {
    super(message);
  }
}

export function resolveRequestIdentity(
  headers: HeaderMap,
  identitySigningSecret: string,
  now: Date = new Date()
): RequestIdentity {
  const deviceId = normalizeIdentifier(singleHeader(headers["x-device-id"]), "x-device-id");
  const anonymousHeader = singleHeader(headers["x-anonymous-device-id"]);
  const authorization = singleHeader(headers.authorization);
  const identity: RequestIdentity = { deviceId };

  if (anonymousHeader !== undefined) {
    identity.anonymousDeviceId = normalizeIdentifier(anonymousHeader, "x-anonymous-device-id");
  }
  if (authorization === undefined) {
    return identity;
  }
  if (!authorization.startsWith("Bearer ")) {
    throw new RequestIdentityError(401, "Authorization 必须使用 Bearer 身份令牌");
  }

  const payload = verifyIdentitySessionToken(
    authorization.slice("Bearer ".length),
    identitySigningSecret,
    now
  );
  if (payload.deviceId !== deviceId) {
    throw new RequestIdentityError(403, "身份令牌与当前设备不匹配");
  }
  identity.userId = payload.userId;
  return identity;
}

/**
 * Creates the token accepted by the entitlement boundary. It is intentionally
 * not exposed through an HTTP route; the real account/login service issues it.
 */
export function createIdentitySessionToken(
  input: Omit<IdentityTokenPayload, "version">,
  identitySigningSecret: string
): string {
  const payload: IdentityTokenPayload = { version: 1, ...input };
  validateIdentityTokenPayload(payload, new Date(input.issuedAt), false);
  const encodedPayload = Buffer.from(JSON.stringify(payload), "utf8").toString("base64url");
  const signature = hmacSha256Base64Url(identitySigningSecret, identitySigningInput(encodedPayload));
  return `${encodedPayload}.${signature}`;
}

export function verifyIdentitySessionToken(
  token: string,
  identitySigningSecret: string,
  now: Date = new Date()
): IdentityTokenPayload {
  const segments = token.split(".");
  if (segments.length !== 2) {
    throw new RequestIdentityError(401, "身份令牌格式无效");
  }
  const encodedPayload = segments[0];
  const signature = segments[1];
  if (encodedPayload === undefined || signature === undefined || encodedPayload === "" || signature === "") {
    throw new RequestIdentityError(401, "身份令牌格式无效");
  }

  const expected = hmacSha256Base64Url(identitySigningSecret, identitySigningInput(encodedPayload));
  if (!constantTimeEqual(signature, expected)) {
    throw new RequestIdentityError(401, "身份令牌签名无效");
  }

  let parsed: unknown;
  try {
    parsed = JSON.parse(Buffer.from(encodedPayload, "base64url").toString("utf8"));
  } catch {
    throw new RequestIdentityError(401, "身份令牌载荷无效");
  }
  validateIdentityTokenPayload(parsed, now, true);
  return parsed;
}

function validateIdentityTokenPayload(
  value: unknown,
  now: Date,
  enforceLifetime: boolean
): asserts value is IdentityTokenPayload {
  if (typeof value !== "object" || value === null || Array.isArray(value)) {
    throw new RequestIdentityError(401, "身份令牌载荷无效");
  }
  const record = value as Record<string, unknown>;
  if (record.version !== 1
    || !isIdentifier(record.userId)
    || !isIdentifier(record.deviceId)
    || !isIsoDate(record.issuedAt)
    || !isIsoDate(record.expiresAt)) {
    throw new RequestIdentityError(401, "身份令牌字段无效");
  }
  const issuedAt = Date.parse(record.issuedAt);
  const expiresAt = Date.parse(record.expiresAt);
  const nowValue = now.getTime();
  if (expiresAt <= issuedAt || expiresAt - issuedAt > 24 * 60 * 60_000) {
    throw new RequestIdentityError(401, "身份令牌有效期无效");
  }
  if (!enforceLifetime) {
    return;
  }
  if (issuedAt > nowValue + 5 * 60_000) {
    throw new RequestIdentityError(401, "身份令牌签发时间无效");
  }
  if (expiresAt <= nowValue) {
    throw new RequestIdentityError(401, "身份令牌已过期");
  }
}

function identitySigningInput(encodedPayload: string): string {
  return `lumen.identity.v1.${encodedPayload}`;
}

function singleHeader(value: HeaderValue): string | undefined {
  if (Array.isArray(value)) {
    throw new RequestIdentityError(400, "身份请求头不能重复");
  }
  return value;
}

function normalizeIdentifier(value: string | undefined, fieldName: string): string {
  if (value === undefined || !isIdentifier(value)) {
    throw new RequestIdentityError(400, `${fieldName} 缺失或格式无效`);
  }
  return value.trim();
}

function isIdentifier(value: unknown): value is string {
  return typeof value === "string"
    && value.trim().length >= 3
    && value.trim().length <= 160
    && !/[\u0000-\u001f\u007f]/.test(value);
}

function isIsoDate(value: unknown): value is string {
  return typeof value === "string" && value !== "" && Number.isFinite(Date.parse(value));
}
