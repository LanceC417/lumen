import { createHash } from "node:crypto";
import type {
  AdminAnalyticsEventQuery,
  AnalyticsEvent,
  DashboardSummary,
  FeedbackQueryRequest,
  FeedbackRecord,
  FeedbackStatus,
  RemoteConfig
} from "@lumen/shared";
import { Pool, type PoolClient, type PoolConfig, type QueryResultRow } from "pg";
import type {
  AdminAuditRecord,
  BackendRepository,
  EntitlementGrantRecord,
  VerifiedPurchaseGrantInput,
  VerifiedPurchaseRecord
} from "./backendStateRepository";
import { createInitialRemoteConfig, RemoteConfigConflictError } from "./backendStateRepository";

const FAILURE_EVENT_NAMES = [
  "raw_import_failed",
  "workflow_failed",
  "export_failed",
  "delivery_failed",
  "crash_report"
] as const;
const MAX_PURCHASE_DEVICES_PER_USER = 3;

interface JsonRecordRow<T> extends QueryResultRow {
  record: T;
}

interface CountRow extends QueryResultRow {
  total: number;
  open: number;
}

interface EventCountRow extends QueryResultRow {
  matched_count: number;
}

interface DashboardEventRow extends QueryResultRow {
  dau: number;
  wau: number;
  crash_count: number;
  raw_import_failures: number;
  workflow_failures: number;
  delivery_failures: number;
  pro_trials: number;
  pro_conversions: number;
}

interface EntitlementRow extends QueryResultRow {
  identity_key: string;
  device_id: string;
  user_id: string | null;
  anonymous_device_id: string | null;
  plan: EntitlementGrantRecord["plan"];
  entitlement_version: number;
  granted_at: Date;
  updated_at: Date;
  expires_at: Date | null;
  reason: string | null;
}

interface PurchaseRow extends QueryResultRow {
  order_id: string;
  product_id: string;
  user_id: string;
  device_id: string;
  plan: "pro_monthly" | "pro_yearly";
  expires_at: Date;
  verified_at: Date;
}

const MIGRATION_STATEMENTS: readonly string[] = [
  `CREATE TABLE IF NOT EXISTS lumen_schema_migrations (
    version INTEGER PRIMARY KEY,
    applied_at TIMESTAMPTZ NOT NULL
  )`,
  `CREATE TABLE IF NOT EXISTS lumen_feedback (
    id TEXT PRIMARY KEY,
    status TEXT NOT NULL,
    type TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL,
    updated_at TIMESTAMPTZ NOT NULL,
    record JSONB NOT NULL
  )`,
  `CREATE INDEX IF NOT EXISTS lumen_feedback_status_created_idx
    ON lumen_feedback (status, created_at DESC)`,
  `CREATE INDEX IF NOT EXISTS lumen_feedback_type_created_idx
    ON lumen_feedback (type, created_at DESC)`,
  `CREATE INDEX IF NOT EXISTS lumen_feedback_created_idx ON lumen_feedback (created_at DESC)`,
  `CREATE TABLE IF NOT EXISTS lumen_analytics_events (
    id BIGSERIAL PRIMARY KEY,
    name TEXT NOT NULL,
    anonymous_device_id TEXT NOT NULL,
    occurred_at TIMESTAMPTZ NOT NULL,
    stage TEXT,
    workflow_kind TEXT,
    event JSONB NOT NULL
  )`,
  `CREATE INDEX IF NOT EXISTS lumen_events_name_time_idx
    ON lumen_analytics_events (name, occurred_at DESC)`,
  `CREATE INDEX IF NOT EXISTS lumen_events_stage_time_idx
    ON lumen_analytics_events (stage, occurred_at DESC)`,
  `CREATE INDEX IF NOT EXISTS lumen_events_workflow_time_idx
    ON lumen_analytics_events (workflow_kind, occurred_at DESC)`,
  `CREATE INDEX IF NOT EXISTS lumen_events_time_idx ON lumen_analytics_events (occurred_at DESC, id DESC)`,
  `CREATE TABLE IF NOT EXISTS lumen_remote_config (
    singleton BOOLEAN PRIMARY KEY DEFAULT TRUE CHECK (singleton),
    config JSONB NOT NULL
  )`,
  `CREATE TABLE IF NOT EXISTS lumen_entitlement_grants (
    identity_key TEXT PRIMARY KEY,
    device_id TEXT NOT NULL,
    user_id TEXT,
    anonymous_device_id TEXT,
    plan TEXT NOT NULL,
    entitlement_version INTEGER NOT NULL,
    granted_at TIMESTAMPTZ NOT NULL,
    updated_at TIMESTAMPTZ NOT NULL,
    expires_at TIMESTAMPTZ,
    reason TEXT
  )`,
  `CREATE INDEX IF NOT EXISTS lumen_entitlement_device_idx
    ON lumen_entitlement_grants (device_id, entitlement_version DESC)`,
  `CREATE INDEX IF NOT EXISTS lumen_entitlement_user_idx
    ON lumen_entitlement_grants (user_id, entitlement_version DESC)`,
  `CREATE INDEX IF NOT EXISTS lumen_entitlement_anonymous_idx
    ON lumen_entitlement_grants (anonymous_device_id, entitlement_version DESC)`,
  `CREATE TABLE IF NOT EXISTS lumen_verified_purchases (
    order_id TEXT PRIMARY KEY,
    product_id TEXT NOT NULL,
    user_id TEXT NOT NULL,
    device_id TEXT NOT NULL,
    plan TEXT NOT NULL,
    expires_at TIMESTAMPTZ NOT NULL,
    verified_at TIMESTAMPTZ NOT NULL
  )`,
  `CREATE TABLE IF NOT EXISTS lumen_purchase_user_locks (
    user_id TEXT PRIMARY KEY
  )`,
  `CREATE TABLE IF NOT EXISTS lumen_entitlement_device_locks (
    device_id TEXT PRIMARY KEY
  )`,
  `CREATE INDEX IF NOT EXISTS lumen_purchase_user_idx
    ON lumen_verified_purchases (user_id, verified_at DESC)`,
  `CREATE TABLE IF NOT EXISTS lumen_admin_audit (
    id TEXT PRIMARY KEY,
    actor_id TEXT NOT NULL,
    action TEXT NOT NULL,
    target_id TEXT NOT NULL,
    occurred_at TIMESTAMPTZ NOT NULL,
    record JSONB NOT NULL
  )`,
  `CREATE INDEX IF NOT EXISTS lumen_audit_time_idx
    ON lumen_admin_audit (occurred_at DESC)`
];

/**
 * 10 万用户量级的生产仓储。高频事件按行追加，查询走索引与数据库聚合；权益、订单占用和
 * 管理审计在同一事务内提交，避免 JSON 整文件重写和多实例竞态。
 */
export class PostgresBackendRepository implements BackendRepository {
  constructor(
    private readonly pool: Pool,
    private readonly clock: () => Date = () => new Date()
  ) {}

  static connect(config: PoolConfig, clock: () => Date = () => new Date()): PostgresBackendRepository {
    return new PostgresBackendRepository(new Pool(config), clock);
  }

  async initialize(): Promise<void> {
    await this.transaction(async (client) => {
      for (const statement of MIGRATION_STATEMENTS) await client.query(statement);
      await client.query(
        `INSERT INTO lumen_schema_migrations (version, applied_at)
         VALUES (1, $1) ON CONFLICT (version) DO NOTHING`,
        [this.clock().toISOString()]
      );
      await client.query(
        `INSERT INTO lumen_remote_config (singleton, config)
         VALUES (TRUE, $1::jsonb) ON CONFLICT (singleton) DO NOTHING`,
        [JSON.stringify(createInitialRemoteConfig(this.clock()))]
      );
    });
  }

  async close(): Promise<void> {
    await this.pool.end();
  }

  async queryFeedback(query: FeedbackQueryRequest = {}): Promise<FeedbackRecord[]> {
    const conditions: string[] = [];
    const values: Array<string | number> = [];
    if (query.status !== undefined) addCondition(conditions, values, "status", query.status);
    if (query.type !== undefined) addCondition(conditions, values, "type", query.type);
    const keyword = query.keyword?.trim().toLocaleLowerCase() ?? "";
    if (keyword !== "") {
      // 保留搜索字符本身并转义 LIKE 元字符；删除字符会把 100% 错查为 100。
      const literalKeyword = keyword.replace(/[\\%_]/g, '\\$&');
      values.push(`%${literalKeyword}%`);
      const parameter = `$${values.length}`;
      conditions.push(`(id ILIKE ${parameter}
        OR record->>'title' ILIKE ${parameter}
        OR record->>'description' ILIKE ${parameter}
        OR record->>'contact' ILIKE ${parameter}
        OR record->>'note' ILIKE ${parameter}
        OR record->>'handledBy' ILIKE ${parameter})`);
    }
    values.push(clampLimit(query.limit, 50, 200));
    const result = await this.pool.query<JsonRecordRow<FeedbackRecord>>(
      `SELECT record FROM lumen_feedback${whereClause(conditions)}
       ORDER BY created_at DESC LIMIT $${values.length}`,
      values
    );
    return result.rows.map((row) => row.record);
  }

  async addFeedback(record: FeedbackRecord): Promise<void> {
    await this.pool.query(
      `INSERT INTO lumen_feedback (id, status, type, created_at, updated_at, record)
       VALUES ($1, $2, $3, $4, $5, $6::jsonb)`,
      [record.id, record.status, record.type, record.createdAt, record.updatedAt, JSON.stringify(record)]
    );
  }

  async findFeedback(feedbackId: string): Promise<FeedbackRecord | undefined> {
    const result = await this.pool.query<JsonRecordRow<FeedbackRecord>>(
      "SELECT record FROM lumen_feedback WHERE id = $1",
      [feedbackId]
    );
    return result.rows[0]?.record;
  }

  async updateFeedback(
    feedbackId: string,
    update: { status?: FeedbackStatus; note?: string; handledBy?: string },
    updatedAt: string,
    audit: AdminAuditRecord
  ): Promise<FeedbackRecord | undefined> {
    return this.transaction(async (client) => {
      const current = await selectFeedbackForUpdate(client, feedbackId);
      if (current === undefined) return undefined;
      const next: FeedbackRecord = { ...current, updatedAt };
      if (update.status !== undefined) next.status = update.status;
      if (update.note !== undefined) next.note = update.note;
      if (update.handledBy !== undefined) next.handledBy = update.handledBy;
      await client.query(
        `UPDATE lumen_feedback SET status = $2, updated_at = $3, record = $4::jsonb WHERE id = $1`,
        [feedbackId, next.status, updatedAt, JSON.stringify(next)]
      );
      await insertAudit(client, audit);
      return next;
    });
  }

  async removeFeedbackAttachment(
    feedbackId: string,
    attachmentId: string,
    updatedAt: string,
    audit: AdminAuditRecord
  ): Promise<FeedbackRecord | undefined> {
    return this.transaction(async (client) => {
      const current = await selectFeedbackForUpdate(client, feedbackId);
      if (current === undefined
        || current.attachmentRefs?.some((item) => item.id === attachmentId) !== true) {
        return undefined;
      }
      const next: FeedbackRecord = {
        ...current,
        updatedAt,
        attachmentRefs: current.attachmentRefs.filter((item) => item.id !== attachmentId)
      };
      await client.query(
        "UPDATE lumen_feedback SET updated_at = $2, record = $3::jsonb WHERE id = $1",
        [feedbackId, updatedAt, JSON.stringify(next)]
      );
      await insertAudit(client, audit);
      return next;
    });
  }

  async getFeedbackCounts(): Promise<{ total: number; open: number }> {
    const result = await this.pool.query<CountRow>(
      `SELECT COUNT(*)::INTEGER AS total,
       COALESCE(SUM(CASE WHEN status IN ('new', 'needMoreInfo') THEN 1 ELSE 0 END), 0)::INTEGER AS open
       FROM lumen_feedback`
    );
    return result.rows[0] ?? { total: 0, open: 0 };
  }

  async addAnalyticsEvent(event: AnalyticsEvent): Promise<void> {
    await this.pool.query(
      `INSERT INTO lumen_analytics_events
       (name, anonymous_device_id, occurred_at, stage, workflow_kind, event)
       VALUES ($1, $2, $3, $4, $5, $6::jsonb)`,
      [
        event.name,
        event.anonymousDeviceId,
        event.occurredAt,
        event.properties?.stage ?? null,
        event.properties?.workflowKind ?? null,
        JSON.stringify(event)
      ]
    );
  }

  async getDashboardSummary(now: Date): Promise<DashboardSummary> {
    const dayStart = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate()));
    const weekStart = new Date(dayStart.getTime() - 6 * 24 * 60 * 60 * 1_000);
    const [events, feedback] = await Promise.all([
      this.pool.query<DashboardEventRow>(
        `SELECT
          COUNT(DISTINCT CASE WHEN name = 'app_open' AND occurred_at >= $1
            THEN anonymous_device_id END)::INTEGER AS dau,
          COUNT(DISTINCT CASE WHEN name = 'app_open' AND occurred_at >= $2
            THEN anonymous_device_id END)::INTEGER AS wau,
          COALESCE(SUM(CASE WHEN name = 'crash_report' THEN 1 ELSE 0 END), 0)::INTEGER AS crash_count,
          COALESCE(SUM(CASE WHEN name = 'raw_import_failed' THEN 1 ELSE 0 END), 0)::INTEGER
            AS raw_import_failures,
          COALESCE(SUM(CASE WHEN name = 'workflow_failed' THEN 1 ELSE 0 END), 0)::INTEGER
            AS workflow_failures,
          COALESCE(SUM(CASE WHEN name = 'delivery_failed' THEN 1 ELSE 0 END), 0)::INTEGER
            AS delivery_failures,
          COALESCE(SUM(CASE WHEN name = 'subscription_trial_start' THEN 1 ELSE 0 END), 0)::INTEGER
            AS pro_trials,
          COALESCE(SUM(CASE WHEN name = 'subscription_purchase_success' THEN 1 ELSE 0 END), 0)::INTEGER
            AS pro_conversions
         FROM lumen_analytics_events`,
        [dayStart.toISOString(), weekStart.toISOString()]
      ),
      this.getFeedbackCounts()
    ]);
    const row = events.rows[0];
    return {
      downloads: 0,
      dau: row?.dau ?? 0,
      wau: row?.wau ?? 0,
      feedbackCount: feedback.total,
      openFeedbackCount: feedback.open,
      crashCount: row?.crash_count ?? 0,
      rawImportFailures: row?.raw_import_failures ?? 0,
      workflowFailures: row?.workflow_failures ?? 0,
      deliveryFailures: row?.delivery_failures ?? 0,
      proTrials: row?.pro_trials ?? 0,
      proConversions: row?.pro_conversions ?? 0
    };
  }

  async queryAnalyticsEvents(
    query: AdminAnalyticsEventQuery = {},
    failuresOnly = false
  ): Promise<{ events: AnalyticsEvent[]; matchedCount: number }> {
    const conditions: string[] = [];
    const values: Array<string | number | readonly string[]> = [];
    if (failuresOnly) {
      values.push(FAILURE_EVENT_NAMES);
      conditions.push(`name = ANY($${values.length}::text[])`);
    }
    if (query.name !== undefined) addCondition(conditions, values, "name", query.name);
    if (query.stage !== undefined) addCondition(conditions, values, "stage", query.stage);
    if (query.workflowKind !== undefined) {
      addCondition(conditions, values, "workflow_kind", query.workflowKind);
    }
    const where = whereClause(conditions);
    const countResult = await this.pool.query<EventCountRow>(
      `SELECT COUNT(*)::INTEGER AS matched_count FROM lumen_analytics_events${where}`,
      values
    );
    const limit = clampLimit(query.limit, 100, 500);
    const eventValues = values.slice();
    eventValues.push(limit);
    const events = await this.pool.query<JsonRecordRow<AnalyticsEvent>>(
      `SELECT event AS record FROM lumen_analytics_events${where}
       ORDER BY occurred_at DESC, id DESC LIMIT $${eventValues.length}`,
      eventValues
    );
    return {
      events: events.rows.map((row) => row.record),
      matchedCount: countResult.rows[0]?.matched_count ?? 0
    };
  }

  async getRemoteConfig(): Promise<RemoteConfig> {
    const result = await this.pool.query<JsonRecordRow<RemoteConfig>>(
      "SELECT config AS record FROM lumen_remote_config WHERE singleton = TRUE"
    );
    const config = result.rows[0]?.record;
    if (config === undefined) throw new Error("REMOTE_CONFIG_MISSING");
    return config;
  }

  async updateRemoteConfig(config: RemoteConfig, audit: AdminAuditRecord, expectedVersion: number): Promise<RemoteConfig> {
    return this.transaction(async (client) => {
      const current = await client.query<JsonRecordRow<RemoteConfig>>(
        'SELECT config AS record FROM lumen_remote_config WHERE singleton = TRUE FOR UPDATE'
      );
      if (current.rows[0]?.record.version !== expectedVersion || config.version <= expectedVersion) {
        throw new RemoteConfigConflictError();
      }
      await client.query(
        "UPDATE lumen_remote_config SET config = $1::jsonb WHERE singleton = TRUE",
        [JSON.stringify(config)]
      );
      await insertAudit(client, audit);
      return config;
    });
  }

  async findEntitlementGrant(query: {
    deviceId?: string;
    userId?: string;
    anonymousDeviceId?: string;
  }): Promise<EntitlementGrantRecord | undefined> {
    const conditions: string[] = [];
    const values: string[] = [];
    if (query.deviceId !== undefined) addCondition(conditions, values, "device_id", query.deviceId);
    if (query.userId !== undefined) addCondition(conditions, values, "user_id", query.userId);
    if (query.anonymousDeviceId !== undefined) {
      addCondition(conditions, values, "anonymous_device_id", query.anonymousDeviceId);
    }
    const result = await this.pool.query<EntitlementRow>(
      `SELECT * FROM lumen_entitlement_grants${whereClause(conditions)}
       ORDER BY entitlement_version DESC LIMIT 1`,
      values
    );
    return result.rows[0] === undefined ? undefined : entitlementFromRow(result.rows[0]);
  }

  async upsertEntitlementGrant(
    input: Omit<EntitlementGrantRecord, "entitlementVersion" | "grantedAt" | "updatedAt">,
    now: string,
    audit: AdminAuditRecord
  ): Promise<EntitlementGrantRecord> {
    return this.transaction(async (client) => {
      await lockEntitlementDevice(client, input.deviceId);
      const key = identityKey(input.deviceId, input.userId, input.anonymousDeviceId);
      const current = await selectEntitlementForUpdate(client, key);
      const next: EntitlementGrantRecord = {
        deviceId: input.deviceId,
        plan: input.plan,
        entitlementVersion: (current?.entitlementVersion ?? 0) + 1,
        grantedAt: current?.grantedAt ?? now,
        updatedAt: now
      };
      copyOptionalEntitlementFields(next, input);
      await upsertEntitlementRow(client, key, next);
      await insertAudit(client, audit);
      return next;
    });
  }

  async upsertVerifiedPurchaseGrant(
    purchase: VerifiedPurchaseRecord,
    input: VerifiedPurchaseGrantInput,
    now: string,
    audit: AdminAuditRecord
  ): Promise<EntitlementGrantRecord> {
    return this.transaction(async (client) => {
      // 同一账号即使使用不同订单也必须串行检查设备数，避免并发新增第四、第五台设备。
      await client.query(
        "INSERT INTO lumen_purchase_user_locks (user_id) VALUES ($1) ON CONFLICT (user_id) DO NOTHING",
        [input.userId]
      );
      await client.query(
        "SELECT user_id FROM lumen_purchase_user_locks WHERE user_id = $1 FOR UPDATE",
        [input.userId]
      );
      await lockEntitlementDevice(client, input.deviceId);
      // 先在当前事务中声明订单；并发请求会在主键冲突后读取同一行并核对账号/商品。
      await client.query(
        `INSERT INTO lumen_verified_purchases
         (order_id, product_id, user_id, device_id, plan, expires_at, verified_at)
         VALUES ($1, $2, $3, $4, $5, $6, $7)
         ON CONFLICT (order_id) DO NOTHING`,
        [
          purchase.orderId,
          purchase.productId,
          purchase.userId,
          purchase.deviceId,
          purchase.plan,
          purchase.expiresAt,
          purchase.verifiedAt
        ]
      );
      const purchaseResult = await client.query<PurchaseRow>(
        "SELECT * FROM lumen_verified_purchases WHERE order_id = $1 FOR UPDATE",
        [purchase.orderId]
      );
      const existingPurchase = purchaseResult.rows[0];
      if (existingPurchase === undefined) throw new Error("PURCHASE_ORDER_CLAIM_FAILED");
      if (
        existingPurchase.user_id !== purchase.userId
        || existingPurchase.product_id !== purchase.productId
        || existingPurchase.plan !== purchase.plan
      ) {
        throw new Error("PURCHASE_ORDER_REPLAY");
      }

      const key = identityKey(input.deviceId, input.userId, undefined);
      const current = await selectEntitlementForUpdate(client, key);
      if (current !== undefined
        && current.plan === input.plan && current.expiresAt === input.expiresAt) {
        return current;
      }
      {
        // 过期设备重新激活也会增加活跃设备数，不能因数据库已有旧记录而跳过上限。
        const deviceCount = await client.query<EventCountRow>(
          `SELECT COUNT(DISTINCT device_id)::INTEGER AS matched_count
           FROM lumen_entitlement_grants
           WHERE user_id = $1 AND plan <> 'free' AND device_id <> $3
             AND (expires_at IS NULL OR expires_at > $2)`,
          [input.userId, now, input.deviceId]
        );
        if ((deviceCount.rows[0]?.matched_count ?? 0) >= MAX_PURCHASE_DEVICES_PER_USER) {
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
      await upsertEntitlementRow(client, key, next);
      if (Date.parse(purchase.expiresAt) > existingPurchase.expires_at.getTime()) {
        await client.query(
          `UPDATE lumen_verified_purchases SET expires_at = $2, verified_at = $3
           WHERE order_id = $1`,
          [purchase.orderId, purchase.expiresAt, purchase.verifiedAt]
        );
      }
      await insertAudit(client, audit);
      return next;
    });
  }

  async resetEntitlementGrantsForDevice(
    deviceId: string,
    reason: string | undefined,
    now: string,
    audit: AdminAuditRecord
  ): Promise<EntitlementGrantRecord> {
    return this.transaction(async (client) => {
      await lockEntitlementDevice(client, deviceId);
      const existing = await client.query<EntitlementRow>(
        "SELECT * FROM lumen_entitlement_grants WHERE device_id = $1 FOR UPDATE",
        [deviceId]
      );
      const nextVersion = existing.rows.reduce(
        (maximum, row) => Math.max(maximum, row.entitlement_version),
        0
      ) + 1;
      await client.query("DELETE FROM lumen_entitlement_grants WHERE device_id = $1", [deviceId]);
      const reset: EntitlementGrantRecord = {
        deviceId,
        plan: "free",
        entitlementVersion: nextVersion,
        grantedAt: now,
        updatedAt: now
      };
      if (reason !== undefined) reset.reason = reason;
      await upsertEntitlementRow(client, identityKey(deviceId, undefined, undefined), reset);
      await insertAudit(client, audit);
      return reset;
    });
  }

  async queryAdminAudit(limit = 100): Promise<AdminAuditRecord[]> {
    const result = await this.pool.query<JsonRecordRow<AdminAuditRecord>>(
      "SELECT record FROM lumen_admin_audit ORDER BY occurred_at DESC LIMIT $1",
      [clampLimit(limit, 100, 500)]
    );
    return result.rows.map((row) => row.record);
  }

  private async transaction<T>(operation: (client: PoolClient) => Promise<T>): Promise<T> {
    const client = await this.pool.connect();
    let discardConnection = false;
    try {
      await client.query("BEGIN");
      const result = await operation(client);
      await client.query("COMMIT");
      return result;
    } catch (error) {
      try {
        await client.query("ROLLBACK");
      } catch (_rollbackError) {
        // 无法回滚的连接状态不可信，必须显式淘汰，不能交给下一次请求继续使用。
        discardConnection = true;
      }
      throw error;
    } finally {
      client.release(discardConnection);
    }
  }
}

function addCondition(
  conditions: string[],
  values: Array<string | number | readonly string[]>,
  column: string,
  value: string
): void {
  values.push(value);
  conditions.push(`${column} = $${values.length}`);
}

function whereClause(conditions: string[]): string {
  return conditions.length === 0 ? "" : ` WHERE ${conditions.join(" AND ")}`;
}

function clampLimit(value: number | undefined, fallback: number, maximum: number): number {
  if (!Number.isFinite(value)) return fallback;
  return Math.max(1, Math.min(Math.trunc(value ?? fallback), maximum));
}

function identityKey(deviceId: string, userId?: string, anonymousDeviceId?: string): string {
  return createHash("sha256")
    .update(JSON.stringify([deviceId, userId ?? null, anonymousDeviceId ?? null]))
    .digest("hex");
}

/** 先占据稳定设备锁，再读取权益行；不存在的权益行自身无法用 FOR UPDATE 加锁。 */
async function lockEntitlementDevice(client: PoolClient, deviceId: string): Promise<void> {
  await client.query('INSERT INTO lumen_entitlement_device_locks (device_id) VALUES ($1) ON CONFLICT (device_id) DO NOTHING',
    [deviceId]);
  await client.query('SELECT device_id FROM lumen_entitlement_device_locks WHERE device_id = $1 FOR UPDATE', [deviceId]);
}

async function selectFeedbackForUpdate(
  client: PoolClient,
  feedbackId: string
): Promise<FeedbackRecord | undefined> {
  const result = await client.query<JsonRecordRow<FeedbackRecord>>(
    "SELECT record FROM lumen_feedback WHERE id = $1 FOR UPDATE",
    [feedbackId]
  );
  return result.rows[0]?.record;
}

async function insertAudit(client: PoolClient, audit: AdminAuditRecord): Promise<void> {
  await client.query(
    `INSERT INTO lumen_admin_audit
     (id, actor_id, action, target_id, occurred_at, record)
     VALUES ($1, $2, $3, $4, $5, $6::jsonb)`,
    [
      audit.id,
      audit.actorId,
      audit.action,
      audit.targetId,
      audit.occurredAt,
      JSON.stringify(audit)
    ]
  );
}

async function selectEntitlementForUpdate(
  client: PoolClient,
  key: string
): Promise<EntitlementGrantRecord | undefined> {
  const result = await client.query<EntitlementRow>(
    "SELECT * FROM lumen_entitlement_grants WHERE identity_key = $1 FOR UPDATE",
    [key]
  );
  return result.rows[0] === undefined ? undefined : entitlementFromRow(result.rows[0]);
}

async function upsertEntitlementRow(
  client: PoolClient,
  key: string,
  grant: EntitlementGrantRecord
): Promise<void> {
  await client.query(
    `INSERT INTO lumen_entitlement_grants
     (identity_key, device_id, user_id, anonymous_device_id, plan, entitlement_version,
      granted_at, updated_at, expires_at, reason)
     VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)
     ON CONFLICT (identity_key) DO UPDATE SET
       plan = EXCLUDED.plan,
       entitlement_version = EXCLUDED.entitlement_version,
       updated_at = EXCLUDED.updated_at,
       expires_at = EXCLUDED.expires_at,
       reason = EXCLUDED.reason`,
    [
      key,
      grant.deviceId,
      grant.userId ?? null,
      grant.anonymousDeviceId ?? null,
      grant.plan,
      grant.entitlementVersion,
      grant.grantedAt,
      grant.updatedAt,
      grant.expiresAt ?? null,
      grant.reason ?? null
    ]
  );
}

function entitlementFromRow(row: EntitlementRow): EntitlementGrantRecord {
  const grant: EntitlementGrantRecord = {
    deviceId: row.device_id,
    plan: row.plan,
    entitlementVersion: row.entitlement_version,
    grantedAt: toIsoString(row.granted_at),
    updatedAt: toIsoString(row.updated_at)
  };
  if (row.user_id !== null) grant.userId = row.user_id;
  if (row.anonymous_device_id !== null) grant.anonymousDeviceId = row.anonymous_device_id;
  if (row.expires_at !== null) grant.expiresAt = toIsoString(row.expires_at);
  if (row.reason !== null) grant.reason = row.reason;
  return grant;
}

function copyOptionalEntitlementFields(
  target: EntitlementGrantRecord,
  source: Omit<EntitlementGrantRecord, "entitlementVersion" | "grantedAt" | "updatedAt">
): void {
  if (source.userId !== undefined) target.userId = source.userId;
  if (source.anonymousDeviceId !== undefined) target.anonymousDeviceId = source.anonymousDeviceId;
  if (source.expiresAt !== undefined) target.expiresAt = source.expiresAt;
  if (source.reason !== undefined) target.reason = source.reason;
}

function toIsoString(value: Date | string): string {
  return value instanceof Date ? value.toISOString() : new Date(value).toISOString();
}
