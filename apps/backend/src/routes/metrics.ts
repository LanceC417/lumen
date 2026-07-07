import type { FastifyInstance } from "fastify";
import type { AnalyticsEvent, DashboardSummary } from "@lumen/shared";
import { getFeedbackStore } from "./feedback";

const events: AnalyticsEvent[] = [];

export async function registerMetricsRoutes(server: FastifyInstance, adminToken: string) {
  // 管理员看板加了最小鉴权，避免生产环境中 dashboard 未授权读取。
  function isValidAdminToken(token: string | undefined): boolean {
    return token !== undefined && token.length > 0 && token === adminToken;
  }

  server.post<{ Body: AnalyticsEvent }>("/events", async (request, reply) => {
    // 产品埋点只保存聚合分析需要的事件，不允许包含原图、
    // 项目文档、图层内容或用户本地文件路径。
    events.push(request.body);
    return reply.code(202).send({ accepted: true });
  });

  server.get("/admin/dashboard", async (request, reply) => {
    const token = (request.headers as Record<string, string | undefined>)["x-admin-token"];
    if (!isValidAdminToken(token)) {
      return reply.code(401).send({ error: "缺少管理员 Token" });
    }

    const feedbackItems = getFeedbackStore();
    const openFeedbackCount = feedbackItems.filter((item) => item.status === "new" || item.status === "needMoreInfo").length;

    return {
      downloads: 0,
      dau: countEvents("app_open"),
      wau: countEvents("app_open"),
      // 反馈总数以后台存量为准，提交事件会受上报漏斗影响。
      feedbackCount: feedbackItems.length,
      openFeedbackCount,
      crashCount: countEvents("crash_report"),
      rawImportFailures: countEvents("raw_import_failed"),
      proTrials: countEvents("subscription_trial_start"),
      proConversions: countEvents("subscription_purchase_success")
    } as DashboardSummary;
  });
}

function countEvents(name: AnalyticsEvent["name"]) {
  return events.filter((event) => event.name === name).length;
}
