import { randomUUID } from "node:crypto";
import type { FastifyInstance } from "fastify";
import type { RemoteConfig, RemoteConfigResponse, RemoteConfigUpdateRequest } from "@lumen/shared";
import { adminCredentialId, hasValidAdminToken } from "../security/adminAuth";
import type { BackendStateRepository } from "../storage/backendStateRepository";

export async function registerConfigRoutes(
  server: FastifyInstance,
  repository: BackendStateRepository,
  adminToken: string,
  clock: () => Date = () => new Date()
) {
  server.get("/config", async () => repository.getRemoteConfig());

  server.post<{ Body: RemoteConfigUpdateRequest }>("/admin/config", async (request, reply) => {
    if (!hasValidAdminToken(request.headers["x-admin-token"], adminToken)) {
      return reply.code(401).send({ error: "管理员鉴权失败" });
    }
    const update = normalizeConfigUpdate(request.body);
    if (update === undefined) {
      return reply.code(400).send({ error: "远程配置字段无效" });
    }

    const current = await repository.getRemoteConfig();
    if (update.version !== undefined && update.version <= current.version) {
      return reply.code(409).send({ error: "配置版本必须大于当前版本" });
    }
    const now = clock();
    const nextConfig = buildNextConfig(current, update, now);
    const saved = await repository.updateRemoteConfig(nextConfig, {
      id: `audit_${randomUUID()}`,
      actorId: adminCredentialId(adminToken),
      action: "config.update",
      targetId: `config-v${nextConfig.version}`,
      occurredAt: now.toISOString(),
      detail: {
        previousVersion: current.version,
        nextVersion: nextConfig.version
      }
    });
    const response: RemoteConfigResponse = {
      version: saved.version,
      updatedAt: saved.updatedAt
    };
    return response;
  });

  server.get("/admin/audit", async (request, reply) => {
    if (!hasValidAdminToken(request.headers["x-admin-token"], adminToken)) {
      return reply.code(401).send({ error: "管理员鉴权失败" });
    }
    const query = isRecord(request.query) ? request.query : {};
    const limit = query.limit === undefined ? 100 : Number(query.limit);
    if (!Number.isInteger(limit) || limit < 1 || limit > 500) {
      return reply.code(400).send({ error: "limit 必须是 1 到 500 之间的整数" });
    }
    return { items: await repository.queryAdminAudit(limit) };
  });
}

export function buildNextConfig(
  current: RemoteConfig,
  update: RemoteConfigUpdateRequest,
  now: Date
): RemoteConfig {
  return {
    version: update.version ?? current.version + 1,
    updatedAt: now.toISOString(),
    featureFlags: {
      ...current.featureFlags,
      ...update.featureFlags
    },
    planLimits: {
      ...current.planLimits,
      ...update.planLimits
    },
    commerce: {
      monthlyProductId: current.commerce?.monthlyProductId ?? "",
      yearlyProductId: current.commerce?.yearlyProductId ?? "",
      ...update.commerce
    },
    watermarkText: update.watermarkText ?? current.watermarkText
  };
}

function normalizeConfigUpdate(value: unknown): RemoteConfigUpdateRequest | undefined {
  if (!isRecord(value)) {
    return undefined;
  }
  const update: RemoteConfigUpdateRequest = {};
  if (value.version !== undefined) {
    if (!Number.isInteger(value.version) || (value.version as number) < 1) {
      return undefined;
    }
    update.version = value.version as number;
  }
  if (value.watermarkText !== undefined) {
    if (typeof value.watermarkText !== "string" || value.watermarkText.length > 100) {
      return undefined;
    }
    update.watermarkText = value.watermarkText;
  }
  if (value.featureFlags !== undefined) {
    if (!isRecord(value.featureFlags)) {
      return undefined;
    }
    const allowedFlags = new Set([
      "enableAdvancedAdjustments",
      "enableMaskTools",
      "enableLocalExport",
      "enableCloudSync",
      "enableAiEngine",
      "enableAiAgent"
    ]);
    if (!Object.entries(value.featureFlags).every(([key, item]) => allowedFlags.has(key) && typeof item === "boolean")) {
      return undefined;
    }
    update.featureFlags = value.featureFlags;
  }
  if (value.planLimits !== undefined) {
    if (!isRecord(value.planLimits)) {
      return undefined;
    }
    const allowedLimits = new Set([
      "freeMaxProjects",
      "freeMaxLayers",
      "freeMaxExportLongEdge"
    ]);
    if (!Object.entries(value.planLimits).every(([key, item]) => (
      allowedLimits.has(key)
      && typeof item === "number"
      && Number.isInteger(item)
      && item >= 0
      && item <= 100_000
    ))) {
      return undefined;
    }
    update.planLimits = value.planLimits;
  }
  if (value.commerce !== undefined) {
    if (!isRecord(value.commerce)) return undefined;
    const allowedCommerce = new Set(["monthlyProductId", "yearlyProductId"]);
    if (!Object.entries(value.commerce).every(([key, item]) =>
      allowedCommerce.has(key) && typeof item === "string" && item.length <= 160)) return undefined;
    update.commerce = value.commerce;
  }
  return update;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}
