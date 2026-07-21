import assert from "node:assert/strict";
import test from "node:test";
import type { AnalyticsEvent, FeedbackRecord } from "@lumen/shared";
import { newDb } from "pg-mem";
import type { Pool } from "pg";
import type {
  AdminAuditRecord,
  VerifiedPurchaseGrantInput,
  VerifiedPurchaseRecord
} from "../storage/backendStateRepository";
import { PostgresBackendRepository } from "../storage/postgresBackendRepository";

const fixedNow = new Date("2026-07-21T08:00:00.000Z");

test("PostgreSQL repository persists feedback, audit, events and database-side dashboard aggregates", async () => {
  const repository = createRepository();
  await repository.initialize();
  await repository.initialize();
  try {
    const initialConfig = await repository.getRemoteConfig();
    assert.equal(initialConfig.version, 1);

    const feedback: FeedbackRecord = {
      id: "fb_postgres_1",
      type: "bug",
      title: "RAW 导出失败",
      description: "测试 PostgreSQL 反馈持久化",
      appVersion: "0.1.3",
      deviceType: "pad",
      systemVersion: "HarmonyOS 6.1",
      status: "new",
      createdAt: fixedNow.toISOString(),
      updatedAt: fixedNow.toISOString(),
      attachmentRefs: [{
        id: "attachment_1",
        kind: "diagnostic",
        fileName: "diagnostic.txt",
        mediaType: "text/plain",
        byteLength: 12,
        sha256: "a".repeat(64),
        createdAt: fixedNow.toISOString()
      }]
    };
    await repository.addFeedback(feedback);
    assert.equal((await repository.queryFeedback({ keyword: "raw" })).length, 1);

    const updated = await repository.updateFeedback(
      feedback.id,
      { status: "confirmed", handledBy: "owner" },
      "2026-07-21T08:01:00.000Z",
      createAudit("audit_feedback_update", "feedback.update", feedback.id)
    );
    assert.equal(updated?.status, "confirmed");
    const withoutAttachment = await repository.removeFeedbackAttachment(
      feedback.id,
      "attachment_1",
      "2026-07-21T08:02:00.000Z",
      createAudit("audit_attachment_delete", "feedback.attachment.delete", feedback.id)
    );
    assert.deepEqual(withoutAttachment?.attachmentRefs, []);

    await repository.addAnalyticsEvent(createEvent("app_open", "device-a"));
    await repository.addAnalyticsEvent(createEvent("app_open", "device-b"));
    await repository.addAnalyticsEvent(createEvent("crash_report", "device-a"));
    const dashboard = await repository.getDashboardSummary(fixedNow);
    assert.equal(dashboard.dau, 2);
    assert.equal(dashboard.wau, 2);
    assert.equal(dashboard.crashCount, 1);
    assert.equal(dashboard.feedbackCount, 1);

    const failures = await repository.queryAnalyticsEvents({}, true);
    assert.equal(failures.matchedCount, 1);
    assert.equal(failures.events[0]?.name, "crash_report");
    assert.equal((await repository.queryAdminAudit()).length, 2);
  } finally {
    await repository.close();
  }
});

test("PostgreSQL purchase transaction rejects replay and enforces the three-device limit", async () => {
  const repository = createRepository();
  await repository.initialize();
  try {
    const purchase: VerifiedPurchaseRecord = {
      orderId: "order-001",
      productId: "lumen.pro.yearly",
      userId: "user-001",
      deviceId: "device-1",
      plan: "pro_yearly",
      expiresAt: "2027-07-21T08:00:00.000Z",
      verifiedAt: fixedNow.toISOString()
    };
    for (let index = 1; index <= 3; index += 1) {
      const input: VerifiedPurchaseGrantInput = {
        deviceId: `device-${index}`,
        userId: purchase.userId,
        plan: purchase.plan,
        expiresAt: purchase.expiresAt,
        reason: "iap-verified"
      };
      const grant = await repository.upsertVerifiedPurchaseGrant(
        purchase,
        input,
        fixedNow.toISOString(),
        createAudit(`audit_purchase_${index}`, "purchase.verify", input.deviceId)
      );
      assert.equal(grant.plan, "pro_yearly");
    }

    await assert.rejects(
      repository.upsertVerifiedPurchaseGrant(
        purchase,
        {
          deviceId: "device-4",
          userId: purchase.userId,
          plan: purchase.plan,
          expiresAt: purchase.expiresAt,
          reason: "iap-verified"
        },
        fixedNow.toISOString(),
        createAudit("audit_purchase_4", "purchase.verify", "device-4")
      ),
      /PURCHASE_DEVICE_LIMIT/
    );
    assert.equal(await repository.findEntitlementGrant({ deviceId: "device-4" }), undefined);

    await assert.rejects(
      repository.upsertVerifiedPurchaseGrant(
        { ...purchase, userId: "other-user" },
        {
          deviceId: "other-device",
          userId: "other-user",
          plan: purchase.plan,
          expiresAt: purchase.expiresAt,
          reason: "iap-verified"
        },
        fixedNow.toISOString(),
        createAudit("audit_replay", "purchase.verify", "other-device")
      ),
      /PURCHASE_ORDER_REPLAY/
    );
  } finally {
    await repository.close();
  }
});

function createRepository(): PostgresBackendRepository {
  // pg-mem 3.x 会把已正确执行的 CREATE TABLE 列约束偶发判成“AST 未消费”。
  // 真实 PostgreSQL Compose 回归负责验证 DDL；这里关闭模拟器自身的覆盖诊断，继续验证仓储语义。
  const database = newDb({ autoCreateForeignKeyIndices: true, noAstCoverageCheck: true });
  const adapter = database.adapters.createPg();
  const pool = new adapter.Pool() as unknown as Pool;
  return new PostgresBackendRepository(pool, () => fixedNow);
}

function createEvent(name: AnalyticsEvent["name"], deviceId: string): AnalyticsEvent {
  const event: AnalyticsEvent = {
    name,
    anonymousDeviceId: deviceId,
    appVersion: "0.1.3",
    deviceType: "pad",
    occurredAt: fixedNow.toISOString()
  };
  if (name === "crash_report") {
    event.properties = { stage: "runtime", failureCategory: "unknown" };
  }
  return event;
}

function createAudit(
  id: string,
  action: AdminAuditRecord["action"],
  targetId: string
): AdminAuditRecord {
  return {
    id,
    actorId: "admin-test",
    action,
    targetId,
    occurredAt: fixedNow.toISOString(),
    detail: { source: "test" }
  };
}
