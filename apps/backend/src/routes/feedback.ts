import type { FastifyInstance } from "fastify";
import type {
  FeedbackCreateRequest,
  FeedbackCreateResponse,
  FeedbackQueryRequest,
  FeedbackRecord,
  FeedbackUpdateRequest,
  FeedbackUpdateResponse
} from "@lumen/shared";

const feedbackStore: FeedbackRecord[] = [];
const MAX_STORE_SIZE = 500;

// 反馈与后台处理是 M7 里程碑的核心最小闭环。
// 内存存储可跑通闭环流程，后续仅需替换为数据库持久化并打上鉴权即可。
export async function registerFeedbackRoutes(server: FastifyInstance, adminToken?: string) {
  server.get("/feedback", async (request) => {
    const query = request.query as FeedbackQueryRequest;
    const limit = Number.isFinite(Number(query.limit)) ? Number(query.limit) : 50;

    const normalizedKeyword = query.keyword ? `${query.keyword}`.trim().toLowerCase() : "";
    const filtered = feedbackStore
      .filter((item: FeedbackRecord) => {
        if (query.status !== undefined && item.status !== query.status) {
          return false;
        }
        if (query.type !== undefined && item.type !== query.type) {
          return false;
        }
        if (normalizedKeyword !== "") {
          const fields = `${item.id}${item.title}${item.description}${item.contact ?? ""}${item.note ?? ""}${item.handledBy ?? ""}`.toLowerCase();
          return fields.includes(normalizedKeyword);
        }
        return true;
      })
      .slice(0, Math.max(1, Math.min(limit, 200)));

    return { items: filtered };
  });

  server.post<{ Body: FeedbackCreateRequest }>("/feedback", async (request, reply) => {
    const body = request.body;

    // 允许匿名提交，先把最关键字段校验清楚，避免垃圾数据拖垮后台和运维分析。
    if (!body.title || !body.description || !body.type) {
      return reply.code(400).send({ error: "反馈类型、标题和描述不能为空" });
    }

    const now = new Date().toISOString();
    const record: FeedbackRecord = {
      ...body,
      id: `fb_${Date.now()}`,
      status: "new",
      createdAt: now,
      updatedAt: now
    };

    feedbackStore.unshift(record);
    if (feedbackStore.length > MAX_STORE_SIZE) {
      feedbackStore.length = MAX_STORE_SIZE;
    }
    const payload: FeedbackCreateResponse = {
      feedbackId: record.id,
      status: record.status
    };

    return reply.code(201).send(payload);
  });

  server.patch<{ Params: { id: string }, Body: FeedbackUpdateRequest }>(
    "/admin/feedback/:id",
    async (request, reply) => {
      const token = (request.headers as Record<string, string | undefined>)["x-admin-token"];
      if (adminToken !== undefined && token !== adminToken) {
        return reply.code(401).send({ error: "缺少管理员 Token" });
      }

      const feedbackId = request.params.id;
      const body = request.body;

      const matchedIndex = feedbackStore.findIndex((item: FeedbackRecord) => item.id === feedbackId);
      if (matchedIndex < 0) {
        return reply.code(404).send({ error: `反馈 ${feedbackId} 不存在` });
      }

      const feedback = feedbackStore[matchedIndex];
      if (feedback === undefined) {
        return reply.code(404).send({ error: `反馈 ${feedbackId} 不存在` });
      }
      if (body.status !== undefined) {
        feedback.status = body.status;
      }
      if (body.note !== undefined) {
        feedback.note = body.note.trim();
      }
      if (body.handledBy !== undefined) {
        feedback.handledBy = body.handledBy.trim();
      }
      feedback.updatedAt = new Date().toISOString();
      feedbackStore[matchedIndex] = feedback;

      const response: FeedbackUpdateResponse = {
        id: feedback.id,
        status: feedback.status,
        updatedAt: feedback.updatedAt,
        message: "反馈状态更新成功"
      };

      return response;
    }
  );

  // 兼容旧版直接读取全部反馈的调用，保持 admin 面板稳定。
  server.get("/admin/feedback", async (request, reply) => {
    const token = (request.headers as Record<string, string | undefined>)["x-admin-token"];
    if (adminToken !== undefined && token !== adminToken) {
      return reply.code(401).send({ error: "缺少管理员 Token" });
    }

    return queryFeedbacks(request.query);
  });
}

export function getFeedbackStore(): FeedbackRecord[] {
  return feedbackStore.slice(0, feedbackStore.length);
}

function queryFeedbacks(query: unknown): { items: FeedbackRecord[] } {
  // 这里保留独立函数，方便复用并避免 Fastify 类型重定义下重复序列化逻辑。
  const params = (query as FeedbackQueryRequest | undefined) ?? {};
  const limit = Number.isFinite(Number(params.limit)) ? Number(params.limit) : 50;
  const normalizedKeyword = params.keyword ? `${params.keyword}`.trim().toLowerCase() : "";

  const filtered = feedbackStore
      .filter((item: FeedbackRecord) => {
      if (params.status !== undefined && item.status !== params.status) {
        return false;
      }
      if (params.type !== undefined && item.type !== params.type) {
        return false;
      }
        if (normalizedKeyword !== "") {
          const fields = `${item.id}${item.title}${item.description}${item.contact ?? ""}${item.note ?? ""}${item.handledBy ?? ""}`.toLowerCase();
          return fields.includes(normalizedKeyword);
        }
        return true;
      })
    .slice(0, Math.max(1, Math.min(limit, 200)));

  return { items: filtered };
}
