import type { FastifyInstance } from "fastify";
import type {
  AdminAnalyticsEventQuery,
  AdminAnalyticsEventsResponse,
  AnalyticsEvent,
} from "@lumen/shared";
import { hasValidAdminToken } from "../security/adminAuth";
import {
  isAnalyticsEventName,
  isAnalyticsEventStage,
  isAnalyticsWorkflowKind,
  isFailureAnalyticsEventName,
  normalizeAnalyticsEvent,
  projectAdminAnalyticsEvent
} from "../security/analyticsPolicy";
import type { BackendRepository } from "../storage/backendStateRepository";

export async function registerMetricsRoutes(
  server: FastifyInstance,
  repository: BackendRepository,
  adminToken: string,
  clock: () => Date = () => new Date()
) {
  server.post<{ Body: AnalyticsEvent }>("/events", async (request, reply) => {
    const event = normalizeAnalyticsEvent(request.body, clock());
    if (event === undefined) {
      return reply.code(400).send({ error: "埋点事件字段无效" });
    }

    // 落盘失败时不返回 accepted，避免客户端把丢失事件当成已接收。
    await repository.addAnalyticsEvent(event);
    return reply.code(202).send({ accepted: true });
  });

  server.get("/admin/dashboard", async (request, reply) => {
    if (!hasValidAdminToken(request.headers["x-admin-token"], adminToken)) {
      return reply.code(401).send({ error: "管理员鉴权失败" });
    }

    // 聚合由仓储下推到 PostgreSQL，避免 10 万用户事件被整批加载进 Node 内存。
    return repository.getDashboardSummary(clock());
  });

  server.get<{ Querystring: Record<string, unknown> }>("/admin/events", async (request, reply) => {
    if (!hasValidAdminToken(request.headers["x-admin-token"], adminToken)) {
      return reply.code(401).send({ error: "管理员鉴权失败" });
    }
    const parsed = parseAdminEventQuery(request.query, false);
    if ("error" in parsed) {
      return reply.code(400).send({ error: parsed.error });
    }
    const result = await repository.queryAnalyticsEvents(parsed.query, false);
    const response: AdminAnalyticsEventsResponse = {
      items: result.events.map(projectAdminAnalyticsEvent),
      matchedCount: result.matchedCount,
      limit: parsed.query.limit ?? 100
    };
    return response;
  });

  server.get<{ Querystring: Record<string, unknown> }>("/admin/events/failures", async (request, reply) => {
    if (!hasValidAdminToken(request.headers["x-admin-token"], adminToken)) {
      return reply.code(401).send({ error: "管理员鉴权失败" });
    }
    const parsed = parseAdminEventQuery(request.query, true);
    if ("error" in parsed) {
      return reply.code(400).send({ error: parsed.error });
    }
    const result = await repository.queryAnalyticsEvents(parsed.query, true);
    const response: AdminAnalyticsEventsResponse = {
      items: result.events.map(projectAdminAnalyticsEvent),
      matchedCount: result.matchedCount,
      limit: parsed.query.limit ?? 100
    };
    return response;
  });
}

function parseAdminEventQuery(
  value: Record<string, unknown>,
  failuresOnly: boolean
): { query: AdminAnalyticsEventQuery } | { error: string } {
  const allowedKeys = new Set(["name", "stage", "workflowKind", "limit"]);
  if (Object.keys(value).some((key) => !allowedKeys.has(key))) {
    return { error: "运行事件查询包含不支持的参数" };
  }

  const query: AdminAnalyticsEventQuery = {};
  if (value.name !== undefined) {
    if (!isAnalyticsEventName(value.name)
      || (failuresOnly && !isFailureAnalyticsEventName(value.name))) {
      return { error: "事件名称筛选值无效" };
    }
    query.name = value.name;
  }
  if (value.stage !== undefined) {
    if (!isAnalyticsEventStage(value.stage)) {
      return { error: "事件阶段筛选值无效" };
    }
    query.stage = value.stage;
  }
  if (value.workflowKind !== undefined) {
    if (!isAnalyticsWorkflowKind(value.workflowKind)) {
      return { error: "工作流筛选值无效" };
    }
    query.workflowKind = value.workflowKind;
  }
  if (value.limit !== undefined) {
    if (typeof value.limit !== "string" || !/^[1-9]\d{0,2}$/.test(value.limit)) {
      return { error: "limit 必须是 1 到 500 的整数" };
    }
    const limit = Number(value.limit);
    if (!Number.isSafeInteger(limit) || limit < 1 || limit > 500) {
      return { error: "limit 必须是 1 到 500 的整数" };
    }
    query.limit = limit;
  }
  return { query };
}
