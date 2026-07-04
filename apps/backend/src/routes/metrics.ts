import type { FastifyInstance } from "fastify";
import type { AnalyticsEvent, DashboardSummary } from "@lumen/shared";

const events: AnalyticsEvent[] = [];

export async function registerMetricsRoutes(server: FastifyInstance) {
  server.post<{ Body: AnalyticsEvent }>("/events", async (request, reply) => {
    // 产品埋点只保存聚合分析需要的事件，不允许包含原图、
    // 项目文档、图层内容或用户本地文件路径。
    events.push(request.body);
    return reply.code(202).send({ accepted: true });
  });

  server.get("/admin/dashboard", async (): Promise<DashboardSummary> => {
    // V1 后台先看核心运营健康度：活跃、反馈、崩溃、RAW 失败和订阅转化。
    // 下载量后续应从应用市场或安装回调导入，这里先保留字段。
    return {
      downloads: 0,
      dau: countEvents("app_open"),
      wau: countEvents("app_open"),
      feedbackCount: countEvents("feedback_submit"),
      openFeedbackCount: countEvents("feedback_submit"),
      crashCount: countEvents("crash_report"),
      rawImportFailures: countEvents("raw_import_failed"),
      proTrials: countEvents("subscription_trial_start"),
      proConversions: countEvents("subscription_purchase_success")
    };
  });
}

function countEvents(name: AnalyticsEvent["name"]) {
  return events.filter((event) => event.name === name).length;
}
