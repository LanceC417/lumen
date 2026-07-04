import type { FastifyInstance } from "fastify";
import type { EntitlementRefreshRequest, SignedEntitlementToken } from "@lumen/shared";

export async function registerEntitlementRoutes(server: FastifyInstance) {
  server.post<{ Body: EntitlementRefreshRequest }>("/entitlements/refresh", async (request, reply) => {
    const { userId, anonymousDeviceId, deviceId } = request.body;

    // 免费基础版允许免登录，所以这里仅要求设备 ID。
    // Pro 正式实现必须从登录态解析 userId，不能信任客户端直接传入的账号字段。
    if (!deviceId) {
      return reply.code(400).send({ error: "deviceId 不能为空" });
    }

    const tokenParams: FreeTokenParams = { deviceId };

    if (userId) {
      tokenParams.userId = userId;
    }

    if (anonymousDeviceId) {
      tokenParams.anonymousDeviceId = anonymousDeviceId;
    }

    return createFreeToken(tokenParams);
  });

  server.get("/entitlements/current", async () => {
    // 当前接口用于打通契约。正式版本应根据登录态或匿名设备 ID 解析权益，
    // 不能返回固定测试权益，也不能把免费令牌升级成 Pro 令牌。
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
