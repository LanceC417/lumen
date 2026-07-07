import type { FastifyInstance } from "fastify";
import type { RemoteConfig, RemoteConfigUpdateRequest, RemoteConfigResponse } from "@lumen/shared";

const LOCAL_REMOTE_CONFIG: RemoteConfig = {
  version: 1,
  updatedAt: new Date().toISOString(),
  featureFlags: {
    enableAdvancedAdjustments: false,
    enableMaskTools: true,
    enableLocalExport: true,
    enableCloudSyncPlaceholder: false,
    enableAiEnginePlaceholder: false,
    enableAiAgentPlaceholder: false
  },
  planLimits: {
    freeMaxProjects: 3,
    freeMaxLayers: 5,
    freeMaxExportLongEdge: 3000
  },
  watermarkText: "Lumen"
};

// 远程配置在 M7 负责把灰度和功能开关下沉到服务端。
// 当前实现以内存对象为主，确保前端和后台先打通交互链路。
export async function registerConfigRoutes(server: FastifyInstance, adminToken: string) {
  server.get("/config", async () => LOCAL_REMOTE_CONFIG);

  server.post<{ Body: RemoteConfigUpdateRequest, Headers: { "x-admin-token"?: string } }>(
    "/admin/config",
    async (request, reply) => {
      const token = request.headers["x-admin-token"];
      if (token === undefined || token !== adminToken) {
        return reply.code(401).send({ error: "缺少管理员 Token" });
      }

      const payload = request.body;
      const nextConfig = buildNextConfig(payload);
      Object.assign(LOCAL_REMOTE_CONFIG, nextConfig);

      const response: RemoteConfigResponse = {
        version: LOCAL_REMOTE_CONFIG.version,
        updatedAt: LOCAL_REMOTE_CONFIG.updatedAt
      };

      return response;
    }
  );
}

function buildNextConfig(update: RemoteConfigUpdateRequest): RemoteConfig {
  const nextVersion = update.version === undefined ? LOCAL_REMOTE_CONFIG.version + 1 : update.version;
  const now = new Date().toISOString();

  return {
    version: nextVersion,
    updatedAt: now,
    featureFlags: {
      ...LOCAL_REMOTE_CONFIG.featureFlags,
      ...update.featureFlags
    },
    planLimits: {
      ...LOCAL_REMOTE_CONFIG.planLimits,
      ...update.planLimits
    },
    watermarkText: update.watermarkText ?? LOCAL_REMOTE_CONFIG.watermarkText
  };
}
