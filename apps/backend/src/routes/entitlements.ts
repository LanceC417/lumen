import { randomUUID } from "node:crypto";
import type { FastifyInstance, FastifyReply } from "fastify";
import type {
  EntitlementRefreshRequest,
  SignedEntitlementToken,
  SubscriptionPlan
} from "@lumen/shared";
import { adminCredentialId, hasValidAdminToken } from "../security/adminAuth";
import {
  deriveAnonymousDeviceId,
  signEntitlementToken,
  type UnsignedEntitlementToken
} from "../security/entitlementSigner";
import {
  RequestIdentityError,
  resolveRequestIdentity,
  type RequestIdentity
} from "../security/identity";
import type {
  BackendStateRepository,
  EntitlementGrantRecord
} from "../storage/backendStateRepository";

interface AdminEntitlementQueryRequest {
  deviceId?: string;
  userId?: string;
  anonymousDeviceId?: string;
}

interface AdminGrantPlanRequest {
  deviceId: string;
  userId?: string;
  anonymousDeviceId?: string;
  plan?: SubscriptionPlan;
  reason?: string;
  expiresAt?: string;
}

interface EntitlementRouteSecrets {
  entitlementSigningSecret: string;
  identitySigningSecret: string;
}

const plans = new Set<SubscriptionPlan>(["free", "pro_monthly", "pro_yearly", "education"]);

export async function registerEntitlementRoutes(
  server: FastifyInstance,
  repository: BackendStateRepository,
  adminToken: string,
  secrets: EntitlementRouteSecrets,
  clock: () => Date = () => new Date()
) {
  server.post<{ Body: EntitlementRefreshRequest }>(
    "/entitlements/refresh",
    async (request, reply) => {
      const body = normalizeRefreshRequest(request.body);
      if (body === undefined) {
        return reply.code(400).send({ error: "权益刷新请求字段无效" });
      }

      const identity = resolveIdentityOrReply(
        request.headers,
        secrets.identitySigningSecret,
        reply,
        clock()
      );
      if (identity === undefined) {
        return;
      }
      if (identity.deviceId !== body.deviceId) {
        return reply.code(403).send({ error: "请求体 deviceId 与身份请求头不一致" });
      }
      if (body.userId !== undefined && identity.userId !== body.userId) {
        return reply.code(401).send({ error: "userId 必须来自有效的服务端身份令牌" });
      }
      if (body.anonymousDeviceId !== undefined
        && identity.anonymousDeviceId !== undefined
        && body.anonymousDeviceId !== identity.anonymousDeviceId) {
        return reply.code(403).send({ error: "匿名设备身份不一致" });
      }

      const effectiveIdentity: RequestIdentity = {
        deviceId: identity.deviceId,
        anonymousDeviceId: body.anonymousDeviceId
          ?? identity.anonymousDeviceId
          ?? deriveAnonymousDeviceId(identity.deviceId, secrets.entitlementSigningSecret)
      };
      if (identity.userId !== undefined) {
        effectiveIdentity.userId = identity.userId;
      }
      return issueCurrentToken(repository, effectiveIdentity, secrets.entitlementSigningSecret, clock());
    }
  );

  server.get("/entitlements/current", async (request, reply) => {
    const identity = resolveIdentityOrReply(
      request.headers,
      secrets.identitySigningSecret,
      reply,
      clock()
    );
    if (identity === undefined) {
      return;
    }
    if (identity.anonymousDeviceId === undefined) {
      identity.anonymousDeviceId = deriveAnonymousDeviceId(
        identity.deviceId,
        secrets.entitlementSigningSecret
      );
    }
    return issueCurrentToken(repository, identity, secrets.entitlementSigningSecret, clock());
  });

  server.post<{ Body: AdminEntitlementQueryRequest }>(
    "/admin/entitlements/inspect",
    async (request, reply) => {
      if (!hasValidAdminToken(request.headers["x-admin-token"], adminToken)) {
        return reply.code(401).send({ error: "管理员鉴权失败" });
      }
      const query = normalizeAdminQuery(request.body);
      if (query === undefined) {
        return reply.code(400).send({ error: "deviceId、userId 或 anonymousDeviceId 至少填写一项" });
      }
      const grant = await repository.findEntitlementGrant(query);
      if (grant === undefined) {
        return reply.code(404).send({ error: "未找到匹配的权益记录" });
      }
      return {
        ...createTokenFromGrant(grant, secrets.entitlementSigningSecret, clock()),
        grantRecord: grant
      };
    }
  );

  server.post<{ Body: AdminGrantPlanRequest }>(
    "/admin/entitlements/grant",
    async (request, reply) => {
      if (!hasValidAdminToken(request.headers["x-admin-token"], adminToken)) {
        return reply.code(401).send({ error: "管理员鉴权失败" });
      }
      const body = normalizeAdminGrant(request.body, clock());
      if (body === undefined) {
        return reply.code(400).send({ error: "权益发放字段无效" });
      }
      if (body.plan !== "free" && body.userId === undefined) {
        return reply.code(400).send({ error: "Pro 或教育权益必须绑定登录 userId" });
      }
      if (body.plan !== "free" && body.expiresAt === undefined) {
        return reply.code(400).send({ error: "手动 Pro 或教育补偿必须设置到期时间" });
      }

      const now = clock().toISOString();
      const audit = {
        id: `audit_${randomUUID()}`,
        actorId: adminCredentialId(adminToken),
        action: body.plan === "free" ? "entitlement.reset" as const : "entitlement.grant" as const,
        targetId: body.userId ?? body.anonymousDeviceId ?? body.deviceId,
        occurredAt: now,
        detail: {
          deviceId: body.deviceId,
          plan: body.plan,
          reason: body.reason
        }
      };
      let grant: EntitlementGrantRecord;
      if (body.plan === "free" && body.userId === undefined && body.anonymousDeviceId === undefined) {
        grant = await repository.resetEntitlementGrantsForDevice(body.deviceId, body.reason, now, audit);
      } else {
        const input: Omit<EntitlementGrantRecord, "entitlementVersion" | "grantedAt" | "updatedAt"> = {
          deviceId: body.deviceId,
          plan: body.plan
        };
        if (body.userId !== undefined) {
          input.userId = body.userId;
        }
        if (body.anonymousDeviceId !== undefined) {
          input.anonymousDeviceId = body.anonymousDeviceId;
        }
        if (body.expiresAt !== undefined) {
          input.expiresAt = body.expiresAt;
        }
        if (body.reason !== undefined) {
          input.reason = body.reason;
        }
        grant = await repository.upsertEntitlementGrant(input, now, audit);
      }
      return createTokenFromGrant(grant, secrets.entitlementSigningSecret, clock());
    }
  );
}

async function issueCurrentToken(
  repository: BackendStateRepository,
  identity: RequestIdentity,
  signingSecret: string,
  now: Date
): Promise<SignedEntitlementToken> {
  let grant: EntitlementGrantRecord | undefined;
  if (identity.userId !== undefined) {
    grant = await repository.findEntitlementGrant({
      deviceId: identity.deviceId,
      userId: identity.userId
    });
  } else if (identity.anonymousDeviceId !== undefined) {
    grant = await repository.findEntitlementGrant({
      deviceId: identity.deviceId,
      anonymousDeviceId: identity.anonymousDeviceId
    });
  }
  if (grant === undefined) {
    grant = await repository.findEntitlementGrant({ deviceId: identity.deviceId });
    // 不能把绑定其他用户/匿名身份的权益泄露给只伪造 deviceId 的请求。
    if (grant?.userId !== undefined || grant?.anonymousDeviceId !== undefined) {
      grant = undefined;
    }
  }

  if (grant === undefined
    || isExpired(grant.expiresAt, now)
    || (grant.plan !== "free" && identity.userId === undefined)) {
    return createFreeToken(identity, signingSecret, now, grant?.entitlementVersion ?? 1);
  }
  return createTokenFromGrant(grant, signingSecret, now, identity);
}

function createTokenFromGrant(
  grant: EntitlementGrantRecord,
  signingSecret: string,
  now: Date,
  requestIdentity?: RequestIdentity
): SignedEntitlementToken {
  const identity: RequestIdentity = {
    deviceId: grant.deviceId,
    anonymousDeviceId: grant.anonymousDeviceId
      ?? requestIdentity?.anonymousDeviceId
      ?? deriveAnonymousDeviceId(grant.deviceId, signingSecret)
  };
  if (grant.userId !== undefined) {
    identity.userId = grant.userId;
  } else if (requestIdentity?.userId !== undefined) {
    identity.userId = requestIdentity.userId;
  }

  if (grant.plan === "free" || isExpired(grant.expiresAt, now)) {
    return createFreeToken(identity, signingSecret, now, grant.entitlementVersion);
  }

  const tokenExpiry = calculateTokenExpiry(now, grant.expiresAt);
  const unsigned: UnsignedEntitlementToken = {
    deviceId: grant.deviceId,
    plan: grant.plan,
    features: [
      "basic_edit",
      "raw_preview",
      "jpeg_export",
      "pro_adjust",
      "pro_layer",
      "pro_export",
      "subscription_support"
    ],
    limits: {
      maxProjects: 999,
      maxLayers: 200,
      maxExportLongEdge: 9_600
    },
    issuedAt: now.toISOString(),
    expiresAt: tokenExpiry.toISOString(),
    entitlementVersion: grant.entitlementVersion,
    riskState: "normal"
  };
  addIdentityFields(unsigned, identity);
  return signEntitlementToken(unsigned, signingSecret);
}

function createFreeToken(
  identity: RequestIdentity,
  signingSecret: string,
  now: Date,
  entitlementVersion: number
): SignedEntitlementToken {
  const unsigned: UnsignedEntitlementToken = {
    deviceId: identity.deviceId,
    plan: "free",
    features: ["basic_edit", "raw_preview", "jpeg_export"],
    limits: {
      maxProjects: 3,
      maxLayers: 5,
      maxExportLongEdge: 3_000
    },
    issuedAt: now.toISOString(),
    expiresAt: new Date(now.getTime() + 24 * 60 * 60_000).toISOString(),
    entitlementVersion,
    riskState: "normal"
  };
  addIdentityFields(unsigned, identity);
  return signEntitlementToken(unsigned, signingSecret);
}

function addIdentityFields(token: UnsignedEntitlementToken, identity: RequestIdentity): void {
  if (identity.userId !== undefined) {
    token.userId = identity.userId;
  }
  if (identity.anonymousDeviceId !== undefined) {
    token.anonymousDeviceId = identity.anonymousDeviceId;
  }
}

function resolveIdentityOrReply(
  headers: Record<string, string | string[] | undefined>,
  signingSecret: string,
  reply: FastifyReply,
  now: Date
): RequestIdentity | undefined {
  try {
    return resolveRequestIdentity(headers, signingSecret, now);
  } catch (error) {
    if (error instanceof RequestIdentityError) {
      void reply.code(error.statusCode).send({ error: error.message });
      return undefined;
    }
    throw error;
  }
}

function normalizeRefreshRequest(value: unknown): EntitlementRefreshRequest | undefined {
  if (!isRecord(value)
    || !isIdentifier(value.deviceId)
    || !isIdentifier(value.appVersion)
    || !isOptionalIdentifier(value.userId)
    || !isOptionalIdentifier(value.anonymousDeviceId)
    || !isOptionalIdentifier(value.previousTokenId)) {
    return undefined;
  }
  const request: EntitlementRefreshRequest = {
    deviceId: value.deviceId.trim(),
    appVersion: value.appVersion.trim()
  };
  addOptionalIdentifier(request, "userId", value.userId);
  addOptionalIdentifier(request, "anonymousDeviceId", value.anonymousDeviceId);
  addOptionalIdentifier(request, "previousTokenId", value.previousTokenId);
  return request;
}

function normalizeAdminQuery(value: unknown): AdminEntitlementQueryRequest | undefined {
  if (!isRecord(value)
    || !isOptionalIdentifier(value.deviceId)
    || !isOptionalIdentifier(value.userId)
    || !isOptionalIdentifier(value.anonymousDeviceId)) {
    return undefined;
  }
  const query: AdminEntitlementQueryRequest = {};
  addOptionalIdentifier(query, "deviceId", value.deviceId);
  addOptionalIdentifier(query, "userId", value.userId);
  addOptionalIdentifier(query, "anonymousDeviceId", value.anonymousDeviceId);
  return Object.keys(query).length === 0 ? undefined : query;
}

function normalizeAdminGrant(value: unknown, now: Date): Required<Pick<AdminGrantPlanRequest, "deviceId" | "plan" | "reason">>
  & Omit<AdminGrantPlanRequest, "deviceId" | "plan" | "reason"> | undefined {
  if (!isRecord(value)
    || !isIdentifier(value.deviceId)
    || (value.plan !== undefined && !plans.has(value.plan as SubscriptionPlan))
    || !isOptionalIdentifier(value.userId)
    || !isOptionalIdentifier(value.anonymousDeviceId)
    || !isRequiredText(value.reason, 3, 500)
    || !isOptionalFutureDate(value.expiresAt, now, 30)) {
    return undefined;
  }
  const grant: Required<Pick<AdminGrantPlanRequest, "deviceId" | "plan" | "reason">>
    & Omit<AdminGrantPlanRequest, "deviceId" | "plan" | "reason"> = {
      deviceId: value.deviceId.trim(),
      plan: (value.plan as SubscriptionPlan | undefined) ?? "free",
      reason: (value.reason as string).trim()
    };
  addOptionalIdentifier(grant, "userId", value.userId);
  addOptionalIdentifier(grant, "anonymousDeviceId", value.anonymousDeviceId);
  if (typeof value.expiresAt === "string") {
    grant.expiresAt = new Date(value.expiresAt).toISOString();
  }
  return grant;
}

function calculateTokenExpiry(now: Date, grantExpiresAt: string | undefined): Date {
  const shortLivedExpiry = now.getTime() + 24 * 60 * 60_000;
  if (grantExpiresAt === undefined) {
    return new Date(shortLivedExpiry);
  }
  return new Date(Math.min(shortLivedExpiry, Date.parse(grantExpiresAt)));
}

function isExpired(expiresAt: string | undefined, now: Date): boolean {
  return expiresAt !== undefined && Date.parse(expiresAt) <= now.getTime();
}

function addOptionalIdentifier<T extends object, K extends keyof T>(target: T, key: K, value: unknown): void {
  if (typeof value === "string" && value.trim() !== "") {
    target[key] = value.trim() as T[K];
  }
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function isIdentifier(value: unknown): value is string {
  return typeof value === "string"
    && value.trim().length >= 3
    && value.trim().length <= 160
    && !/[\u0000-\u001f\u007f]/.test(value);
}

function isOptionalIdentifier(value: unknown): boolean {
  return value === undefined || isIdentifier(value);
}

function isRequiredText(value: unknown, minimum: number, maximum: number): value is string {
  return typeof value === "string"
    && value.trim().length >= minimum
    && value.trim().length <= maximum;
}

function isOptionalFutureDate(value: unknown, now: Date, maximumDays: number): boolean {
  return value === undefined
    || (typeof value === "string"
      && Number.isFinite(Date.parse(value))
      && Date.parse(value) > now.getTime()
      && Date.parse(value) <= now.getTime() + maximumDays * 24 * 60 * 60_000);
}
