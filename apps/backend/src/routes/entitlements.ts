import type { FastifyInstance } from "fastify";
import type { EntitlementRefreshRequest, SignedEntitlementToken } from "@lumen/shared";

interface AdminEntitlementQueryRequest {
  deviceId?: string;
  userId?: string;
}

interface AdminGrantPlanRequest {
  deviceId: string;
  userId?: string;
  anonymousDeviceId?: string;
  plan?: "free" | "pro_monthly" | "pro_yearly" | "education";
  reason?: string;
}

export async function registerEntitlementRoutes(server: FastifyInstance, adminToken: string) {
  function isAdminRequest(token: string | undefined): boolean {
    // 运维授权接口应使用同一套 Token，避免临时绕过导致后台能力被滥用。
    return token !== undefined && token.length > 0 && token === adminToken;
  }

  server.post<{ Body: EntitlementRefreshRequest }>(
    "/entitlements/refresh",
    async (request, reply) => {
      const { userId, anonymousDeviceId, deviceId } = request.body;

    // 免费基础版允许免登录，所以这里只要求设备 ID。
    // Pro 正式实现必须从登录态解析 userId，不能直接信任客户端上传字段。
    if (!deviceId) {
      return reply.code(400).send({ error: "deviceId 不能为空" });
    }

    const tokenParams: FreeTokenParams = { deviceId };

    if (userId) {
      tokenParams.userId = userId;
    }

      if (anonymousDeviceId !== undefined) {
        tokenParams.anonymousDeviceId = anonymousDeviceId;
      }

      return createFreeToken(tokenParams);
    }
  );

    server.post<{ Body: AdminEntitlementQueryRequest, Headers: { "x-admin-token"?: string } }>(
      "/admin/entitlements/inspect",
      async (request, reply) => {
      const token = request.headers["x-admin-token"];
      if (!isAdminRequest(token)) {
        return reply.code(401).send({ error: "缺少管理员 Token" });
      }

      const body = request.body;
      if (body.deviceId === undefined && body.userId === undefined) {
        return reply.code(400).send({ error: "deviceId 和 userId 至少填写一项" });
      }

      const inspectTarget = body.deviceId ?? `user:${body.userId}`;
      const tokenParams: FreeTokenParams = {
        deviceId: body.deviceId ?? `inspect-${inspectTarget}`
      };
      if (body.userId !== undefined) {
        tokenParams.userId = body.userId;
      }
      tokenParams.anonymousDeviceId = `inspect:${inspectTarget}`;
      return {
        ...createFreeToken({
          ...tokenParams
        }),
        featureNote: "此接口目前返回快照令牌，仅用于运维排查，正式环境需落库查询真实记录"
      };
    }
  );

  server.post<{ Body: AdminGrantPlanRequest, Headers: { "x-admin-token"?: string } }>(
    "/admin/entitlements/grant",
    async (request, reply) => {
      const token = request.headers["x-admin-token"];
      if (!isAdminRequest(token)) {
        return reply.code(401).send({ error: "缺少管理员 Token" });
      }

      const body = request.body;
      if (!body.deviceId) {
        return reply.code(400).send({ error: "deviceId 不能为空" });
      }

      const baseTokenParams: FreeTokenParams = {
        deviceId: body.deviceId
      };
      if (body.userId !== undefined) {
        baseTokenParams.userId = body.userId;
      }
      if (body.anonymousDeviceId !== undefined) {
        baseTokenParams.anonymousDeviceId = body.anonymousDeviceId;
      }
      const baseToken = createFreeToken(baseTokenParams);
      const targetPlan = body.plan ?? "free";
      const reasonText = body.reason ?? "运维补偿";

      if (targetPlan !== "free") {
        return {
          ...baseToken,
          plan: targetPlan,
          features: [
            ...baseToken.features,
            "pro_adjust",
            "pro_layer",
            "pro_export",
            "subscription_support"
          ],
          limits: {
            ...baseToken.limits,
            maxProjects: 999,
            maxLayers: 200,
            maxExportLongEdge: 9600
          },
          entitlementVersion: baseToken.entitlementVersion + 1,
          signature: `admin-grant-${reasonText}`
        };
      }

      return {
        ...baseToken,
        signature: `admin-reset-${reasonText}`
      };
    }
  );

  server.get("/entitlements/current", async () => {
    // 当前接口用于打通契约。正式版本应根据登录态或匿名设备 ID 解析权益，
    // 不能返回固定测试令牌，也不能把免费令牌直接升级成 Pro。
    return createFreeToken({ anonymousDeviceId: "anonymous", deviceId: "unknown-device" });
  });
}

interface FreeTokenParams {
  userId?: string;
  anonymousDeviceId?: string;
  deviceId: string;
}

function createFreeToken(params: FreeTokenParams): SignedEntitlementToken {
  const now = new Date();
  const expiresAt = new Date(now.getTime() + 24 * 60 * 60 * 1000);

  const token: SignedEntitlementToken = {
    anonymousDeviceId: params.anonymousDeviceId ?? `anonymous:${params.deviceId}`,
    deviceId: params.deviceId,
    plan: "free",
    features: ["basic_edit", "raw_preview", "jpeg_export"],
    limits: {
      maxProjects: 3,
      maxLayers: 5,
      maxExportLongEdge: 3000
    },
    issuedAt: now.toISOString(),
    expiresAt: expiresAt.toISOString(),
    entitlementVersion: 1,
    riskState: "normal",
    signature: "dev-placeholder-signature"
  };

  if (params.userId) {
    token.userId = params.userId;
  }

  return token;
}
