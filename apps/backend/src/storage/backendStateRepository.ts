import type {
  AdminAnalyticsEventQuery,
  AnalyticsEvent,
  AnalyticsEventName,
  DashboardSummary,
  FeedbackAttachmentRef,
  FeedbackQueryRequest,
  FeedbackRecord,
  FeedbackStatus,
  RemoteConfig,
  SubscriptionPlan
} from "@lumen/shared";
import { isFailureAnalyticsEventName, isPersistedAnalyticsEvent } from "../security/analyticsPolicy";
import { AtomicJsonFile } from "./atomicJsonFile";

const STATE_SCHEMA_VERSION = 1;
const MAX_FEEDBACK_RECORDS = 5_000;
const MAX_ANALYTICS_EVENTS = 50_000;
const MAX_ADMIN_AUDIT_RECORDS = 20_000;
const MAX_VERIFIED_PURCHASES = 100_000;
const MAX_PURCHASE_DEVICES_PER_USER = 3;

export class RemoteConfigConflictError extends Error {
  constructor() { super('远程配置已更新，请重新读取后再发布'); }
}

export interface AdminAuditRecord {
  id: string;
  actorId: string;
  action: "feedback.update" | "feedback.attachment.delete" | "config.update" | "entitlement.grant" |
    "entitlement.reset" | "purchase.verify";
  targetId: string;
  occurredAt: string;
  detail: Record<string, string | number | boolean>;
}

export interface EntitlementGrantRecord {
  deviceId: string;
  userId?: string;
  anonymousDeviceId?: string;
  plan: SubscriptionPlan;
  entitlementVersion: number;
  grantedAt: string;
  updatedAt: string;
  expiresAt?: string;
  reason?: string;
}

export interface VerifiedPurchaseRecord {
  orderId: string;
  productId: string;
  userId: string;
  /** 首次完成验签的设备，仅用于审计；同一账号允许在受限设备数内恢复购买。 */
  deviceId: string;
  plan: "pro_monthly" | "pro_yearly";
  expiresAt: string;
  verifiedAt: string;
}

/** 商业购买只能签发给已登录账号，不能复用允许匿名补偿的通用输入。 */
export interface VerifiedPurchaseGrantInput {
  deviceId: string;
  userId: string;
  plan: "pro_monthly" | "pro_yearly";
  expiresAt: string;
  reason: string;
}

export interface BackendPersistentState {
  schemaVersion: typeof STATE_SCHEMA_VERSION;
  feedback: FeedbackRecord[];
  analyticsEvents: AnalyticsEvent[];
  remoteConfig: RemoteConfig;
  entitlementGrants: EntitlementGrantRecord[];
  /** 旧 V1 状态文件可能缺失；首次购买写入时原地补全。 */
  verifiedPurchases?: VerifiedPurchaseRecord[];
  adminAudit: AdminAuditRecord[];
}

/** 路由层只依赖该接口；生产 PostgreSQL 与本地 JSON 必须保持完全相同的业务原子性。 */
export interface BackendRepository {
  initialize(): Promise<void>;
  close(): Promise<void>;
  queryFeedback(query?: FeedbackQueryRequest): Promise<FeedbackRecord[]>;
  addFeedback(record: FeedbackRecord): Promise<void>;
  findFeedback(feedbackId: string): Promise<FeedbackRecord | undefined>;
  updateFeedback(
    feedbackId: string,
    update: { status?: FeedbackStatus; note?: string; handledBy?: string },
    updatedAt: string,
    audit: AdminAuditRecord
  ): Promise<FeedbackRecord | undefined>;
  removeFeedbackAttachment(
    feedbackId: string,
    attachmentId: string,
    updatedAt: string,
    audit: AdminAuditRecord
  ): Promise<FeedbackRecord | undefined>;
  getFeedbackCounts(): Promise<{ total: number; open: number }>;
  addAnalyticsEvent(event: AnalyticsEvent): Promise<void>;
  getDashboardSummary(now: Date): Promise<DashboardSummary>;
  queryAnalyticsEvents(
    query?: AdminAnalyticsEventQuery,
    failuresOnly?: boolean
  ): Promise<{ events: AnalyticsEvent[]; matchedCount: number }>;
  getRemoteConfig(): Promise<RemoteConfig>;
  updateRemoteConfig(config: RemoteConfig, audit: AdminAuditRecord, expectedVersion: number): Promise<RemoteConfig>;
  findEntitlementGrant(query: {
    deviceId?: string;
    userId?: string;
    anonymousDeviceId?: string;
  }): Promise<EntitlementGrantRecord | undefined>;
  upsertEntitlementGrant(
    input: Omit<EntitlementGrantRecord, "entitlementVersion" | "grantedAt" | "updatedAt">,
    now: string,
    audit: AdminAuditRecord
  ): Promise<EntitlementGrantRecord>;
  upsertVerifiedPurchaseGrant(
    purchase: VerifiedPurchaseRecord,
    input: VerifiedPurchaseGrantInput,
    now: string,
    audit: AdminAuditRecord
  ): Promise<EntitlementGrantRecord>;
  resetEntitlementGrantsForDevice(
    deviceId: string,
    reason: string | undefined,
    now: string,
    audit: AdminAuditRecord
  ): Promise<EntitlementGrantRecord>;
  queryAdminAudit(limit?: number): Promise<AdminAuditRecord[]>;
}

export class BackendStateRepository implements BackendRepository {
  private readonly file: AtomicJsonFile<BackendPersistentState>;

  constructor(filePath: string, clock: () => Date = () => new Date()) {
    this.file = new AtomicJsonFile(
      filePath,
      () => createInitialState(clock()),
      isBackendPersistentState
    );
  }

  async initialize(): Promise<void> {
    await this.file.initialize();
  }

  async close(): Promise<void> {
    // JSON 文件没有长连接；方法用于与 PostgreSQL 仓储保持一致的生命周期协议。
  }

  async queryFeedback(query: FeedbackQueryRequest = {}): Promise<FeedbackRecord[]> {
    const state = await this.file.read();
    const limit = clampLimit(query.limit, 50, 200);
    const keyword = query.keyword?.trim().toLocaleLowerCase() ?? "";

    return state.feedback
      .filter((item) => {
        if (query.status !== undefined && item.status !== query.status) {
          return false;
        }
        if (query.type !== undefined && item.type !== query.type) {
          return false;
        }
        if (keyword !== "") {
          const fields = [
            item.id,
            item.title,
            item.description,
            item.contact ?? "",
            item.note ?? "",
            item.handledBy ?? ""
          ].join(" ").toLocaleLowerCase();
          return fields.includes(keyword);
        }
        return true;
      })
      .slice(0, limit);
  }

  async addFeedback(record: FeedbackRecord): Promise<void> {
    await this.file.mutate((state) => {
      // 本地 JSON 容量有限时明确失败，不静默丢弃旧反馈并遗留无法管理的私有附件。
      if (state.feedback.length >= MAX_FEEDBACK_RECORDS) throw new Error('本地反馈库已达到容量上限');
      state.feedback.unshift(record);
    });
  }

  async findFeedback(feedbackId: string): Promise<FeedbackRecord | undefined> {
    const state = await this.file.read();
    return state.feedback.find((item) => item.id === feedbackId);
  }

  async updateFeedback(
    feedbackId: string,
    update: { status?: FeedbackStatus; note?: string; handledBy?: string },
    updatedAt: string,
    audit: AdminAuditRecord
  ): Promise<FeedbackRecord | undefined> {
    return this.file.mutate((state) => {
      const index = state.feedback.findIndex((item) => item.id === feedbackId);
      const current = state.feedback[index];
      if (index < 0 || current === undefined) {
        return undefined;
      }

      const next: FeedbackRecord = {
        ...current,
        updatedAt
      };
      if (update.status !== undefined) {
        next.status = update.status;
      }
      if (update.note !== undefined) {
        next.note = update.note;
      }
      if (update.handledBy !== undefined) {
        next.handledBy = update.handledBy;
      }
      state.feedback[index] = next;
      appendAuditRecord(state, audit);
      return structuredClone(next);
    });
  }

  async removeFeedbackAttachment(
    feedbackId: string,
    attachmentId: string,
    updatedAt: string,
    audit: AdminAuditRecord
  ): Promise<FeedbackRecord | undefined> {
    return this.file.mutate((state) => {
      const index = state.feedback.findIndex((item) => item.id === feedbackId);
      const current = state.feedback[index];
      if (index < 0 || current === undefined
        || current.attachmentRefs?.some((item) => item.id === attachmentId) !== true) {
        return undefined;
      }
      const next: FeedbackRecord = {
        ...current,
        updatedAt,
        attachmentRefs: current.attachmentRefs.filter((item) => item.id !== attachmentId)
      };
      state.feedback[index] = next;
      appendAuditRecord(state, audit);
      return structuredClone(next);
    });
  }

  async getFeedbackCounts(): Promise<{ total: number; open: number }> {
    const state = await this.file.read();
    return {
      total: state.feedback.length,
      open: state.feedback.filter((item) => item.status === "new" || item.status === "needMoreInfo").length
    };
  }

  async addAnalyticsEvent(event: AnalyticsEvent): Promise<void> {
    await this.file.mutate((state) => {
      state.analyticsEvents.push(event);
      if (state.analyticsEvents.length > MAX_ANALYTICS_EVENTS) {
        state.analyticsEvents.splice(0, state.analyticsEvents.length - MAX_ANALYTICS_EVENTS);
      }
    });
  }

  private async getAnalyticsEvents(): Promise<AnalyticsEvent[]> {
    const state = await this.file.read();
    return state.analyticsEvents;
  }

  async getDashboardSummary(now: Date): Promise<DashboardSummary> {
    const [events, feedbackCounts] = await Promise.all([
      this.getAnalyticsEvents(),
      this.getFeedbackCounts()
    ]);
    const dayStart = Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate());
    const weekStart = dayStart - 6 * 24 * 60 * 60 * 1_000;
    return {
      downloads: 0,
      dau: countUniqueDevices(events, "app_open", dayStart),
      wau: countUniqueDevices(events, "app_open", weekStart),
      feedbackCount: feedbackCounts.total,
      openFeedbackCount: feedbackCounts.open,
      crashCount: countEvents(events, "crash_report"),
      rawImportFailures: countEvents(events, "raw_import_failed"),
      workflowFailures: countEvents(events, "workflow_failed"),
      deliveryFailures: countEvents(events, "delivery_failed"),
      proTrials: countEvents(events, "subscription_trial_start"),
      proConversions: countEvents(events, "subscription_purchase_success")
    };
  }

  async queryAnalyticsEvents(
    query: AdminAnalyticsEventQuery = {},
    failuresOnly = false
  ): Promise<{ events: AnalyticsEvent[]; matchedCount: number }> {
    const state = await this.file.read();
    const matched = state.analyticsEvents.filter((event) => {
      if (failuresOnly && !isFailureAnalyticsEventName(event.name)) {
        return false;
      }
      if (query.name !== undefined && event.name !== query.name) {
        return false;
      }
      if (query.stage !== undefined && event.properties?.stage !== query.stage) {
        return false;
      }
      if (query.workflowKind !== undefined && event.properties?.workflowKind !== query.workflowKind) {
        return false;
      }
      return true;
    });
    const limit = clampLimit(query.limit, 100, 500);
    return {
      events: matched.slice(Math.max(0, matched.length - limit)).reverse(),
      matchedCount: matched.length
    };
  }

  async getRemoteConfig(): Promise<RemoteConfig> {
    const state = await this.file.read();
    return state.remoteConfig;
  }

  async updateRemoteConfig(config: RemoteConfig, audit: AdminAuditRecord, expectedVersion: number): Promise<RemoteConfig> {
    return this.file.mutate((state) => {
      // 比较与写入必须处于同一串行事务，路由读取后的提前比较无法防止并发覆盖。
      if (state.remoteConfig.version !== expectedVersion || config.version <= expectedVersion) {
        throw new RemoteConfigConflictError();
      }
      state.remoteConfig = config;
      appendAuditRecord(state, audit);
      return structuredClone(config);
    });
  }

  async findEntitlementGrant(query: {
    deviceId?: string;
    userId?: string;
    anonymousDeviceId?: string;
  }): Promise<EntitlementGrantRecord | undefined> {
    const state = await this.file.read();
    const matches = state.entitlementGrants.filter((grant) => {
      if (query.deviceId !== undefined && grant.deviceId !== query.deviceId) {
        return false;
      }
      if (query.userId !== undefined && grant.userId !== query.userId) {
        return false;
      }
      if (query.anonymousDeviceId !== undefined && grant.anonymousDeviceId !== query.anonymousDeviceId) {
        return false;
      }
      return true;
    });
    matches.sort((left, right) => right.entitlementVersion - left.entitlementVersion);
    return matches[0];
  }

  async upsertEntitlementGrant(
    input: Omit<EntitlementGrantRecord, "entitlementVersion" | "grantedAt" | "updatedAt">,
    now: string,
    audit: AdminAuditRecord
  ): Promise<EntitlementGrantRecord> {
    return this.file.mutate((state) => {
      const index = state.entitlementGrants.findIndex((grant) => (
        grant.deviceId === input.deviceId
        && grant.userId === input.userId
        && grant.anonymousDeviceId === input.anonymousDeviceId
      ));
      const current = state.entitlementGrants[index];
      const next: EntitlementGrantRecord = {
        deviceId: input.deviceId,
        plan: input.plan,
        entitlementVersion: (current?.entitlementVersion ?? 0) + 1,
        grantedAt: current?.grantedAt ?? now,
        updatedAt: now
      };
      if (input.userId !== undefined) {
        next.userId = input.userId;
      }
      if (input.anonymousDeviceId !== undefined) {
        next.anonymousDeviceId = input.anonymousDeviceId;
      }
      if (input.expiresAt !== undefined) {
        next.expiresAt = input.expiresAt;
      }
      if (input.reason !== undefined) {
        next.reason = input.reason;
      }

      if (index < 0) {
        state.entitlementGrants.push(next);
      } else {
        state.entitlementGrants[index] = next;
      }
      appendAuditRecord(state, audit);
      return structuredClone(next);
    });
  }

  /**
   * 订单占用和权益签发必须处于同一原子提交。同一账号可在受控设备数内恢复同一订单，
   * 其他账号、其他商品或其他套餐重放必须失败关闭，最终权益令牌仍绑定具体设备。
   */
  async upsertVerifiedPurchaseGrant(
    purchase: VerifiedPurchaseRecord,
    input: VerifiedPurchaseGrantInput,
    now: string,
    audit: AdminAuditRecord
  ): Promise<EntitlementGrantRecord> {
    return this.file.mutate((state) => {
      const purchases = state.verifiedPurchases ?? [];
      state.verifiedPurchases = purchases;
      const existingPurchase = purchases.find((item) => item.orderId === purchase.orderId);
      if (existingPurchase !== undefined &&
        (existingPurchase.userId !== purchase.userId || existingPurchase.productId !== purchase.productId ||
          existingPurchase.plan !== purchase.plan)) {
        throw new Error("PURCHASE_ORDER_REPLAY");
      }
      const grantIndex = state.entitlementGrants.findIndex((grant) => (
        grant.deviceId === input.deviceId && grant.userId === input.userId
      ));
      const current = state.entitlementGrants[grantIndex];
      if (existingPurchase !== undefined && current !== undefined &&
        current.plan === input.plan && current.expiresAt === input.expiresAt) {
        return structuredClone(current);
      }
      {
        const activeDevices = new Set<string>();
        for (const grant of state.entitlementGrants) {
          const active = grant.plan !== 'free' &&
            (grant.expiresAt === undefined || Date.parse(grant.expiresAt) > Date.parse(now));
          if (grant.userId === input.userId && active) activeDevices.add(grant.deviceId);
        }
        if (!activeDevices.has(input.deviceId) && activeDevices.size >= MAX_PURCHASE_DEVICES_PER_USER) {
          throw new Error("PURCHASE_DEVICE_LIMIT");
        }
      }
      const next: EntitlementGrantRecord = {
        deviceId: input.deviceId,
        userId: input.userId,
        plan: input.plan,
        entitlementVersion: (current?.entitlementVersion ?? 0) + 1,
        grantedAt: current?.grantedAt ?? now,
        updatedAt: now,
        expiresAt: input.expiresAt,
        reason: input.reason
      };
      if (grantIndex < 0) state.entitlementGrants.push(next);
      else state.entitlementGrants[grantIndex] = next;
      if (existingPurchase === undefined) {
        purchases.unshift(purchase);
        if (purchases.length > MAX_VERIFIED_PURCHASES) purchases.length = MAX_VERIFIED_PURCHASES;
      } else if (Date.parse(purchase.expiresAt) > Date.parse(existingPurchase.expiresAt)) {
        existingPurchase.expiresAt = purchase.expiresAt;
        existingPurchase.verifiedAt = purchase.verifiedAt;
      }
      appendAuditRecord(state, audit);
      return structuredClone(next);
    });
  }

  async resetEntitlementGrantsForDevice(
    deviceId: string,
    reason: string | undefined,
    now: string,
    audit: AdminAuditRecord
  ): Promise<EntitlementGrantRecord> {
    return this.file.mutate((state) => {
      const existing = state.entitlementGrants.filter((grant) => grant.deviceId === deviceId);
      const nextVersion = existing.reduce(
        (maximum, grant) => Math.max(maximum, grant.entitlementVersion),
        0
      ) + 1;
      state.entitlementGrants = state.entitlementGrants.filter((grant) => grant.deviceId !== deviceId);
      const reset: EntitlementGrantRecord = {
        deviceId,
        plan: "free",
        entitlementVersion: nextVersion,
        grantedAt: now,
        updatedAt: now
      };
      if (reason !== undefined) {
        reset.reason = reason;
      }
      state.entitlementGrants.push(reset);
      appendAuditRecord(state, audit);
      return structuredClone(reset);
    });
  }

  async queryAdminAudit(limit = 100): Promise<AdminAuditRecord[]> {
    const state = await this.file.read();
    const normalizedLimit = Math.max(1, Math.min(Math.trunc(limit), 500));
    return state.adminAudit.slice(0, normalizedLimit);
  }
}

function createInitialState(now: Date): BackendPersistentState {
  return {
    schemaVersion: STATE_SCHEMA_VERSION,
    feedback: [],
    analyticsEvents: [],
    remoteConfig: createInitialRemoteConfig(now),
    entitlementGrants: [],
    verifiedPurchases: [],
    adminAudit: []
  };
}

export function createInitialRemoteConfig(now: Date): RemoteConfig {
  return {
    version: 1,
    updatedAt: now.toISOString(),
    featureFlags: {
      enableAdvancedAdjustments: false,
      enableMaskTools: true,
      enableLocalExport: true,
      enableCloudSync: false,
      enableAiEngine: false,
      enableAiAgent: false
    },
    planLimits: {
      freeMaxProjects: 3,
      freeMaxLayers: 5,
      freeMaxExportLongEdge: 3000
    },
    commerce: {
      monthlyProductId: "",
      yearlyProductId: ""
    },
    watermarkText: "Lumen"
  };
}

function clampLimit(value: number | undefined, fallback: number, maximum: number): number {
  const parsed = Number(value);
  if (!Number.isFinite(parsed)) {
    return fallback;
  }
  return Math.max(1, Math.min(Math.trunc(parsed), maximum));
}

function countEvents(events: AnalyticsEvent[], name: AnalyticsEventName): number {
  return events.filter((event) => event.name === name).length;
}

function countUniqueDevices(
  events: AnalyticsEvent[],
  name: AnalyticsEventName,
  earliestTimestamp: number
): number {
  return new Set(
    events
      .filter((event) => event.name === name && Date.parse(event.occurredAt) >= earliestTimestamp)
      .map((event) => event.anonymousDeviceId)
  ).size;
}

function isBackendPersistentState(value: unknown): value is BackendPersistentState {
  if (!isRecord(value)
    || value.schemaVersion !== STATE_SCHEMA_VERSION
    || !Array.isArray(value.feedback)
    || !value.feedback.every(isFeedbackRecord)
    || !Array.isArray(value.analyticsEvents)
    || !value.analyticsEvents.every(isPersistedAnalyticsEvent)
    || !isRemoteConfig(value.remoteConfig)
    || !Array.isArray(value.entitlementGrants)
    || !value.entitlementGrants.every(isEntitlementGrantRecord)
    || (value.verifiedPurchases !== undefined &&
      (!Array.isArray(value.verifiedPurchases) || !value.verifiedPurchases.every(isVerifiedPurchaseRecord)))
    || !Array.isArray(value.adminAudit)
    || !value.adminAudit.every(isAdminAuditRecord)) {
    return false;
  }
  return value.feedback.length <= MAX_FEEDBACK_RECORDS
    && value.analyticsEvents.length <= MAX_ANALYTICS_EVENTS
    && value.adminAudit.length <= MAX_ADMIN_AUDIT_RECORDS
    && (value.verifiedPurchases === undefined || value.verifiedPurchases.length <= MAX_VERIFIED_PURCHASES);
}

const feedbackTypes = new Set([
  "suggestion",
  "bug",
  "crash",
  "rawCompatibility",
  "importExport",
  "subscription",
  "other"
]);
const feedbackStatuses = new Set([
  "new",
  "viewed",
  "needMoreInfo",
  "confirmed",
  "fixing",
  "fixed",
  "closed",
  "deferred"
]);
const plans = new Set(["free", "pro_monthly", "pro_yearly", "education"]);

function isFeedbackRecord(value: unknown): value is FeedbackRecord {
  return isRecord(value)
    && isStringInSet(value.type, feedbackTypes)
    && isBoundedString(value.title, 1, 120)
    && isBoundedString(value.description, 1, 10_000)
    && isBoundedString(value.appVersion, 1, 64)
    && isStringInSet(value.deviceType, new Set(["pc", "pad", "unknown"]))
    && isBoundedString(value.systemVersion, 1, 160)
    && optionalBoundedString(value.contact, 320)
    && optionalBoundedString(value.userId, 160)
    && optionalBoundedString(value.anonymousDeviceId, 160)
    && optionalBoolean(value.includeDiagnosticLog)
    && optionalBoolean(value.includeScreenshotHint)
    && optionalFeedbackAttachmentRefs(value.attachmentRefs)
    && isBoundedString(value.id, 3, 200)
    && isStringInSet(value.status, feedbackStatuses)
    && isIsoDate(value.createdAt)
    && isIsoDate(value.updatedAt)
    && optionalBoundedString(value.note, 4_000, true)
    && optionalBoundedString(value.handledBy, 160, true);
}

function isRemoteConfig(value: unknown): value is RemoteConfig {
  if (!isRecord(value)
    || !Number.isInteger(value.version)
    || (value.version as number) < 1
    || !isIsoDate(value.updatedAt)
    || !isRecord(value.featureFlags)
    || !isRecord(value.planLimits)
    || (value.commerce !== undefined && !isRecord(value.commerce))
    || typeof value.watermarkText !== "string"
    || value.watermarkText.length > 100) {
    return false;
  }
  const flags = value.featureFlags;
  const limits = value.planLimits;
  const commerce = isRecord(value.commerce) ? value.commerce : {};
  return typeof flags.enableAdvancedAdjustments === "boolean"
    && typeof flags.enableMaskTools === "boolean"
    && typeof flags.enableLocalExport === "boolean"
    && typeof flags.enableCloudSync === "boolean"
    && typeof flags.enableAiEngine === "boolean"
    && typeof flags.enableAiAgent === "boolean"
    && isBoundedNonNegativeInteger(limits.freeMaxProjects, 100_000)
    && isBoundedNonNegativeInteger(limits.freeMaxLayers, 100_000)
    && isBoundedNonNegativeInteger(limits.freeMaxExportLongEdge, 100_000)
    && optionalBoundedString(commerce.monthlyProductId, 160, true)
    && optionalBoundedString(commerce.yearlyProductId, 160, true);
}

function isEntitlementGrantRecord(value: unknown): value is EntitlementGrantRecord {
  if (!isRecord(value)
    || !isBoundedString(value.deviceId, 3, 160)
    || !optionalBoundedString(value.userId, 160)
    || !optionalBoundedString(value.anonymousDeviceId, 160)
    || !isStringInSet(value.plan, plans)
    || !isPositiveInteger(value.entitlementVersion)
    || !isIsoDate(value.grantedAt)
    || !isIsoDate(value.updatedAt)
    || !optionalIsoDate(value.expiresAt)
    || !optionalBoundedString(value.reason, 500, true)) {
    return false;
  }
  return value.plan === "free"
    || (isBoundedString(value.userId, 3, 160) && isIsoDate(value.expiresAt));
}

function isVerifiedPurchaseRecord(value: unknown): value is VerifiedPurchaseRecord {
  return isRecord(value)
    && isBoundedString(value.orderId, 3, 4096)
    && isBoundedString(value.productId, 3, 160)
    && isBoundedString(value.userId, 3, 160)
    && isBoundedString(value.deviceId, 3, 160)
    && (value.plan === "pro_monthly" || value.plan === "pro_yearly")
    && isIsoDate(value.expiresAt)
    && isIsoDate(value.verifiedAt);
}

function isAdminAuditRecord(value: unknown): value is AdminAuditRecord {
  return isRecord(value)
    && isBoundedString(value.id, 3, 200)
    && isBoundedString(value.actorId, 3, 200)
    && (value.action === "feedback.update"
      || value.action === "feedback.attachment.delete"
      || value.action === "config.update"
      || value.action === "entitlement.grant"
      || value.action === "entitlement.reset"
      || value.action === "purchase.verify")
    && isBoundedString(value.targetId, 3, 200)
    && isIsoDate(value.occurredAt)
    && isRecord(value.detail)
    && Object.keys(value.detail).length <= 30
    && Object.values(value.detail).every((item) => (
      (typeof item === "string" && item.length <= 500)
      || (typeof item === "number" && Number.isFinite(item))
      || typeof item === "boolean"
    ));
}

function optionalFeedbackAttachmentRefs(value: unknown): value is FeedbackAttachmentRef[] | undefined {
  return value === undefined || (Array.isArray(value)
    && value.length <= 3
    && value.every((item) => isRecord(item)
      && isBoundedString(item.id, 3, 200)
      && (item.kind === "screenshot" || item.kind === "diagnostic" || item.kind === "image")
      && isBoundedString(item.fileName, 1, 120)
      && (item.mediaType === "image/jpeg" || item.mediaType === "image/png" || item.mediaType === "text/plain")
      && isPositiveInteger(item.byteLength)
      && item.byteLength <= 5 * 1024 * 1024
      && typeof item.sha256 === "string"
      && /^[0-9a-f]{64}$/.test(item.sha256)
      && isIsoDate(item.createdAt)));
}

function appendAuditRecord(state: BackendPersistentState, audit: AdminAuditRecord): void {
  state.adminAudit.unshift(audit);
  if (state.adminAudit.length > MAX_ADMIN_AUDIT_RECORDS) {
    state.adminAudit.length = MAX_ADMIN_AUDIT_RECORDS;
  }
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function isNonEmptyString(value: unknown): value is string {
  return typeof value === "string" && value.trim().length > 0;
}

function isBoundedString(value: unknown, minimum: number, maximum: number): value is string {
  return typeof value === "string"
    && value.trim().length >= minimum
    && value.trim().length <= maximum;
}

function optionalBoundedString(value: unknown, maximum: number, allowEmpty = false): value is string | undefined {
  return value === undefined
    || (typeof value === "string"
      && (allowEmpty || value.trim().length > 0)
      && value.trim().length <= maximum);
}

function optionalBoolean(value: unknown): value is boolean | undefined {
  return value === undefined || typeof value === "boolean";
}

function isStringInSet(value: unknown, values: ReadonlySet<string>): value is string {
  return typeof value === "string" && values.has(value);
}

function isIsoDate(value: unknown): value is string {
  return typeof value === "string" && value !== "" && Number.isFinite(Date.parse(value));
}

function optionalIsoDate(value: unknown): value is string | undefined {
  return value === undefined || isIsoDate(value);
}

function isBoundedNonNegativeInteger(value: unknown, maximum: number): value is number {
  return typeof value === "number" && Number.isInteger(value) && value >= 0 && value <= maximum;
}

function isPositiveInteger(value: unknown): value is number {
  return typeof value === "number" && Number.isInteger(value) && value > 0;
}
