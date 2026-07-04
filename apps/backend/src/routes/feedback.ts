import type { FastifyInstance } from "fastify";
import type { FeedbackCreateRequest, FeedbackCreateResponse, FeedbackRecord } from "@lumen/shared";

const feedbackStore: FeedbackRecord[] = [];

export async function registerFeedbackRoutes(server: FastifyInstance) {
  server.post<{ Body: FeedbackCreateRequest }>("/feedback", async (request, reply) => {
    const body = request.body;

    // 用户反馈允许匿名提交，所以校验重点放在能否定位问题，
    // 而不是强制要求登录态或账号 ID。
    if (!body.title || !body.description || !body.type) {
      return reply.code(400).send({ error: "反馈类型、标题和描述不能为空" });
    }

    const record: FeedbackRecord = {
      ...body,
      id: `fb_${Date.now()}`,
      status: "new",
      createdAt: new Date().toISOString()
    };

    feedbackStore.unshift(record);

    const payload: FeedbackCreateResponse = {
      feedbackId: record.id,
      status: record.status
    };

    return reply.code(201).send(payload);
  });

  server.get("/feedback", async () => {
    // 当前是初始化阶段的内存存储。正式版本必须接 PostgreSQL，
    // 并给该接口加管理员鉴权和审计日志。
    return { items: feedbackStore };
  });
}
