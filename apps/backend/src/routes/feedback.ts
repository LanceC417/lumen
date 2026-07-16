import { randomUUID } from "node:crypto";
import type { FastifyInstance } from "fastify";
import type {
  FeedbackCreateRequest,
  FeedbackCreateResponse,
  FeedbackAttachmentRef,
  FeedbackAttachmentUpload,
  FeedbackQueryRequest,
  FeedbackRecord,
  FeedbackStatus,
  FeedbackType,
  FeedbackUpdateRequest,
  FeedbackUpdateResponse
} from "@lumen/shared";
import { adminCredentialId, hasValidAdminToken } from "../security/adminAuth";
import { RequestIdentityError, resolveRequestIdentity } from "../security/identity";
import type { BackendStateRepository } from "../storage/backendStateRepository";
import {
  FeedbackAttachmentStore,
  FeedbackAttachmentValidationError,
  MAX_FEEDBACK_REQUEST_BODY_BYTES,
  validateFeedbackAttachmentUploads
} from "../storage/feedbackAttachmentStore";

const feedbackTypes = new Set<FeedbackType>([
  "suggestion",
  "bug",
  "crash",
  "rawCompatibility",
  "importExport",
  "subscription",
  "other"
]);
const feedbackStatuses = new Set<FeedbackStatus>([
  "new",
  "viewed",
  "needMoreInfo",
  "confirmed",
  "fixing",
  "fixed",
  "closed",
  "deferred"
]);

export async function registerFeedbackRoutes(
  server: FastifyInstance,
  repository: BackendStateRepository,
  attachmentStore: FeedbackAttachmentStore,
  adminToken: string,
  identitySigningSecret: string,
  clock: () => Date = () => new Date()
) {
  // 保留旧 GET 路径兼容管理工具，但反馈内容属于隐私数据，必须经过管理端鉴权。
  server.get("/feedback", async (request, reply) => {
    if (!hasValidAdminToken(request.headers["x-admin-token"], adminToken)) {
      return reply.code(401).send({ error: "管理员鉴权失败" });
    }
    const query = parseFeedbackQuery(request.query);
    if (query === undefined) {
      return reply.code(400).send({ error: "反馈查询参数无效" });
    }
    return { items: await repository.queryFeedback(query) };
  });

  server.post<{ Body: FeedbackCreateRequest }>("/feedback", {
    bodyLimit: MAX_FEEDBACK_REQUEST_BODY_BYTES
  }, async (request, reply) => {
    const normalized = normalizeFeedbackCreateRequest(request.body);
    if (normalized === undefined) {
      return reply.code(400).send({ error: "反馈字段缺失、格式错误或长度超限" });
    }
    if (normalized.userId !== undefined) {
      try {
        const identity = resolveRequestIdentity(request.headers, identitySigningSecret, clock());
        if (identity.userId !== normalized.userId) {
          return reply.code(401).send({ error: "反馈 userId 必须来自有效的服务端身份令牌" });
        }
      } catch (error) {
        if (error instanceof RequestIdentityError) {
          return reply.code(error.statusCode === 400 ? 401 : error.statusCode).send({ error: error.message });
        }
        throw error;
      }
    }

    const now = clock().toISOString();
    const feedbackId = `fb_${randomUUID()}`;
    let attachmentRefs: FeedbackAttachmentRef[] = [];
    try {
      attachmentRefs = await attachmentStore.saveAll(feedbackId, normalized.attachments ?? [], now);
    } catch (error) {
      if (error instanceof FeedbackAttachmentValidationError) {
        return reply.code(400).send({ error: error.message });
      }
      throw error;
    }
    const { attachments: _attachments, ...persistedRequest } = normalized;
    const record: FeedbackRecord = {
      ...persistedRequest,
      id: feedbackId,
      status: "new",
      createdAt: now,
      updatedAt: now
    };
    if (attachmentRefs.length > 0) {
      record.attachmentRefs = attachmentRefs;
    }

    // 只有原子落盘成功后才返回 201；磁盘失败由 Fastify 作为真实 5xx 上报。
    try {
      await repository.addFeedback(record);
    } catch (error) {
      await attachmentStore.deleteFeedback(feedbackId);
      throw error;
    }
    const payload: FeedbackCreateResponse = {
      feedbackId: record.id,
      status: record.status
    };
    return reply.code(201).send(payload);
  });

  server.patch<{ Params: { id: string }; Body: FeedbackUpdateRequest }>(
    "/admin/feedback/:id",
    async (request, reply) => {
      if (!hasValidAdminToken(request.headers["x-admin-token"], adminToken)) {
        return reply.code(401).send({ error: "管理员鉴权失败" });
      }
      if (!isIdentifier(request.params.id)) {
        return reply.code(400).send({ error: "反馈 ID 无效" });
      }

      const update = normalizeFeedbackUpdate(request.body);
      if (update === undefined) {
        return reply.code(400).send({ error: "反馈更新字段无效" });
      }
      const updatedAt = clock().toISOString();
      const auditDetail: Record<string, string | number | boolean> = {};
      if (update.status !== undefined) {
        auditDetail.status = update.status;
      }
      if (update.handledBy !== undefined) {
        auditDetail.handledBy = update.handledBy;
      }
      auditDetail.noteChanged = update.note !== undefined;
      const updated = await repository.updateFeedback(
        request.params.id,
        update,
        updatedAt,
        {
          id: `audit_${randomUUID()}`,
          actorId: adminCredentialId(adminToken),
          action: "feedback.update",
          targetId: request.params.id,
          occurredAt: updatedAt,
          detail: auditDetail
        }
      );
      if (updated === undefined) {
        return reply.code(404).send({ error: `反馈 ${request.params.id} 不存在` });
      }

      const response: FeedbackUpdateResponse = {
        id: updated.id,
        status: updated.status,
        updatedAt: updated.updatedAt,
        message: "反馈状态更新成功"
      };
      return response;
    }
  );

  server.get("/admin/feedback", async (request, reply) => {
    if (!hasValidAdminToken(request.headers["x-admin-token"], adminToken)) {
      return reply.code(401).send({ error: "管理员鉴权失败" });
    }
    const query = parseFeedbackQuery(request.query);
    if (query === undefined) {
      return reply.code(400).send({ error: "反馈查询参数无效" });
    }
    return { items: await repository.queryFeedback(query) };
  });

  server.get<{ Params: { feedbackId: string; attachmentId: string } }>(
    "/admin/feedback/:feedbackId/attachments/:attachmentId",
    async (request, reply) => {
      if (!hasValidAdminToken(request.headers["x-admin-token"], adminToken)) {
        return reply.code(401).send({ error: "管理员鉴权失败" });
      }
      if (!isIdentifier(request.params.feedbackId) || !isIdentifier(request.params.attachmentId)) {
        return reply.code(400).send({ error: "反馈或附件 ID 无效" });
      }
      const feedback = await repository.findFeedback(request.params.feedbackId);
      const attachment = feedback?.attachmentRefs?.find((item) => item.id === request.params.attachmentId);
      if (attachment === undefined) {
        return reply.code(404).send({ error: "附件不存在或已删除" });
      }
      const bytes = await attachmentStore.read(request.params.feedbackId, attachment);
      if (bytes === undefined) {
        return reply.code(404).send({ error: "附件文件不存在或完整性校验失败" });
      }
      reply.header("Content-Type", attachment.mediaType);
      reply.header("Content-Length", String(bytes.byteLength));
      reply.header("Content-Disposition", contentDisposition(attachment.fileName));
      reply.header("Cache-Control", "private, no-store");
      reply.header("X-Content-Type-Options", "nosniff");
      return reply.send(bytes);
    }
  );

  server.delete<{ Params: { feedbackId: string; attachmentId: string } }>(
    "/admin/feedback/:feedbackId/attachments/:attachmentId",
    async (request, reply) => {
      if (!hasValidAdminToken(request.headers["x-admin-token"], adminToken)) {
        return reply.code(401).send({ error: "管理员鉴权失败" });
      }
      if (!isIdentifier(request.params.feedbackId) || !isIdentifier(request.params.attachmentId)) {
        return reply.code(400).send({ error: "反馈或附件 ID 无效" });
      }
      const feedback = await repository.findFeedback(request.params.feedbackId);
      const attachment = feedback?.attachmentRefs?.find((item) => item.id === request.params.attachmentId);
      if (attachment === undefined) {
        return reply.code(404).send({ error: "附件不存在或已删除" });
      }

      // 先删除私有文件，再原子移除元数据；即便状态落盘暂时失败，内容也不会继续暴露。
      await attachmentStore.delete(request.params.feedbackId, request.params.attachmentId);
      const updatedAt = clock().toISOString();
      const updated = await repository.removeFeedbackAttachment(
        request.params.feedbackId,
        request.params.attachmentId,
        updatedAt,
        {
          id: `audit_${randomUUID()}`,
          actorId: adminCredentialId(adminToken),
          action: "feedback.attachment.delete",
          targetId: request.params.feedbackId,
          occurredAt: updatedAt,
          detail: {
            attachmentId: attachment.id,
            kind: attachment.kind,
            byteLength: attachment.byteLength
          }
        }
      );
      if (updated === undefined) {
        return reply.code(404).send({ error: "附件不存在或已删除" });
      }
      return {
        feedbackId: updated.id,
        attachmentId: request.params.attachmentId,
        deletedAt: updatedAt
      };
    }
  );
}

function normalizeFeedbackCreateRequest(value: unknown): FeedbackCreateRequest | undefined {
  if (!isRecord(value)
    || !feedbackTypes.has(value.type as FeedbackType)
    || !isTrimmedString(value.title, 1, 120)
    || !isTrimmedString(value.description, 1, 10_000)
    || !isTrimmedString(value.appVersion, 1, 64)
    || !isDeviceType(value.deviceType)
    || !isTrimmedString(value.systemVersion, 1, 160)
    || !isOptionalTrimmedString(value.contact, 320)
    || !isOptionalTrimmedString(value.userId, 160)
    || !isOptionalTrimmedString(value.anonymousDeviceId, 160)
    || !isOptionalBoolean(value.includeDiagnosticLog)
    || !isOptionalBoolean(value.includeScreenshotHint)) {
    return undefined;
  }

  let attachments: FeedbackAttachmentUpload[] = [];
  try {
    const attachmentValue: unknown = value.attachments ?? [];
    validateFeedbackAttachmentUploads(attachmentValue);
    attachments = attachmentValue;
  } catch (_error) {
    return undefined;
  }

  const normalized: FeedbackCreateRequest = {
    type: value.type as FeedbackType,
    title: value.title.trim(),
    description: value.description.trim(),
    appVersion: value.appVersion.trim(),
    deviceType: value.deviceType,
    systemVersion: value.systemVersion.trim()
  };
  addOptionalTrimmedString(normalized, "contact", value.contact);
  addOptionalTrimmedString(normalized, "userId", value.userId);
  addOptionalTrimmedString(normalized, "anonymousDeviceId", value.anonymousDeviceId);
  if (typeof value.includeDiagnosticLog === "boolean") {
    normalized.includeDiagnosticLog = value.includeDiagnosticLog;
  }
  if (typeof value.includeScreenshotHint === "boolean") {
    normalized.includeScreenshotHint = value.includeScreenshotHint;
  }
  if (attachments.length > 0) {
    normalized.attachments = attachments.map((item) => ({
      clientAttachmentId: item.clientAttachmentId,
      kind: item.kind,
      fileName: item.fileName.trim(),
      mediaType: item.mediaType,
      byteLength: item.byteLength,
      dataBase64: item.dataBase64
    }));
  }
  return normalized;
}

function normalizeFeedbackUpdate(value: unknown): {
  status?: FeedbackStatus;
  note?: string;
  handledBy?: string;
} | undefined {
  if (!isRecord(value)
    || (value.status !== undefined && !feedbackStatuses.has(value.status as FeedbackStatus))
    || !isOptionalTrimmedString(value.note, 4_000, true)
    || !isOptionalTrimmedString(value.handledBy, 160, true)) {
    return undefined;
  }

  const update: { status?: FeedbackStatus; note?: string; handledBy?: string } = {};
  if (value.status !== undefined) {
    update.status = value.status as FeedbackStatus;
  }
  if (typeof value.note === "string") {
    update.note = value.note.trim();
  }
  if (typeof value.handledBy === "string") {
    update.handledBy = value.handledBy.trim();
  }
  return Object.keys(update).length === 0 ? undefined : update;
}

function parseFeedbackQuery(value: unknown): FeedbackQueryRequest | undefined {
  if (value === undefined) {
    return {};
  }
  if (!isRecord(value)
    || (value.status !== undefined && !feedbackStatuses.has(value.status as FeedbackStatus))
    || (value.type !== undefined && !feedbackTypes.has(value.type as FeedbackType))
    || !isOptionalTrimmedString(value.keyword, 200, true)) {
    return undefined;
  }
  const query: FeedbackQueryRequest = {};
  if (value.status !== undefined) {
    query.status = value.status as FeedbackStatus;
  }
  if (value.type !== undefined) {
    query.type = value.type as FeedbackType;
  }
  if (typeof value.keyword === "string") {
    query.keyword = value.keyword.trim();
  }
  if (value.limit !== undefined) {
    const limit = Number(value.limit);
    if (!Number.isInteger(limit) || limit < 1 || limit > 200) {
      return undefined;
    }
    query.limit = limit;
  }
  return query;
}

function addOptionalTrimmedString<T extends object, K extends keyof T>(
  target: T,
  key: K,
  value: unknown
): void {
  if (typeof value === "string" && value.trim() !== "") {
    target[key] = value.trim() as T[K];
  }
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function isDeviceType(value: unknown): value is FeedbackCreateRequest["deviceType"] {
  return value === "pc" || value === "pad" || value === "unknown";
}

function isTrimmedString(value: unknown, minimum: number, maximum: number): value is string {
  return typeof value === "string"
    && value.trim().length >= minimum
    && value.trim().length <= maximum;
}

function isOptionalTrimmedString(value: unknown, maximum: number, allowEmpty = false): boolean {
  return value === undefined
    || (typeof value === "string" && (allowEmpty || value.trim().length > 0) && value.trim().length <= maximum);
}

function isOptionalBoolean(value: unknown): boolean {
  return value === undefined || typeof value === "boolean";
}

function isIdentifier(value: unknown): value is string {
  return typeof value === "string" && /^[A-Za-z0-9_-]{3,200}$/.test(value);
}

function contentDisposition(fileName: string): string {
  const fallback = fileName.replace(/[^A-Za-z0-9._-]/g, "_").substring(0, 100) || "attachment";
  return `attachment; filename="${fallback}"; filename*=UTF-8''${encodeURIComponent(fileName)}`;
}
