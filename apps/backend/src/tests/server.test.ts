import assert from "node:assert/strict";
import { mkdtemp, readFile, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import test from "node:test";
import type { AdminAnalyticsEventsResponse, FeedbackRecord, SignedEntitlementToken } from "@lumen/shared";
import type { BackendEnv } from "../config/env";
import { verifyEntitlementTokenSignature } from "../security/entitlementSigner";
import { createIdentitySessionToken } from "../security/identity";
import { createLumenServer } from "../server";
import type {
  CommerceVerificationProvider,
  HuaweiIdentityEvidence,
  VerifiedHarmonyPurchase,
  VerifiedHuaweiIdentity
} from "../security/commerceVerification";

const adminToken = "admin-token-value-with-24-chars";
const entitlementSecret = "entitlement-secret-value-with-at-least-32-characters";
const identitySecret = "identity-secret-value-with-at-least-32-characters";
const fixedNow = new Date("2026-07-15T08:00:00.000Z");

test("feedback is private, persisted before success, and survives a restart", async () => {
  const directory = await mkdtemp(join(tmpdir(), "lumen-server-test-"));
  const env = createTestEnv(join(directory, "state.json"));
  try {
    const first = createLumenServer({ env, logger: false, clock: () => fixedNow });
    const invalid = await first.inject({
      method: "POST",
      url: "/feedback",
      payload: { title: "缺少字段" }
    });
    assert.equal(invalid.statusCode, 400);

    const untrustedUserFeedback = await first.inject({
      method: "POST",
      url: "/feedback",
      payload: {
        type: "bug",
        title: "身份测试",
        description: "不能直接相信客户端上传的用户 ID",
        appVersion: "0.1.0",
        deviceType: "pad",
        systemVersion: "HarmonyOS 6.1",
        userId: "someone-else"
      }
    });
    assert.equal(untrustedUserFeedback.statusCode, 401);

    const created = await first.inject({
      method: "POST",
      url: "/feedback",
      payload: {
        type: "bug",
        title: "导出失败",
        description: "导出真实图片时提示磁盘空间不足",
        appVersion: "0.1.0",
        deviceType: "pad",
        systemVersion: "HarmonyOS 6.1"
      }
    });
    assert.equal(created.statusCode, 201);
    const feedbackId = created.json<{ feedbackId: string }>().feedbackId;
    assert.match(feedbackId, /^fb_[0-9a-f-]{36}$/);

    const unauthorized = await first.inject({ method: "GET", url: "/feedback" });
    assert.equal(unauthorized.statusCode, 401);
    await first.close();

    const second = createLumenServer({ env, logger: false, clock: () => fixedNow });
    const listed = await second.inject({
      method: "GET",
      url: "/admin/feedback",
      headers: { "x-admin-token": adminToken }
    });
    assert.equal(listed.statusCode, 200);
    const records = listed.json<{ items: FeedbackRecord[] }>().items;
    assert.equal(records.length, 1);
    assert.equal(records[0]?.id, feedbackId);

    const updated = await second.inject({
      method: "PATCH",
      url: `/admin/feedback/${feedbackId}`,
      headers: { "x-admin-token": adminToken },
      payload: { status: "confirmed", handledBy: "support-team" }
    });
    assert.equal(updated.statusCode, 200);
    await second.close();
  } finally {
    await rm(directory, { recursive: true, force: true });
  }
});

test("feedback attachments are validated, stored outside JSON, downloadable and permanently deletable", async () => {
  const directory = await mkdtemp(join(tmpdir(), "lumen-feedback-attachment-test-"));
  const env = createTestEnv(join(directory, "state.json"));
  const screenshot = Buffer.from(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=",
    "base64"
  );
  const diagnostic = Buffer.from("Lumen 0.1.0\n设备类型：Pad\n当前页面：反馈中心\n", "utf8");
  let server = createLumenServer({ env, logger: false, clock: () => fixedNow });
  try {
    const invalid = await server.inject({
      method: "POST",
      url: "/feedback",
      payload: {
        type: "bug",
        title: "附件格式检查",
        description: "声明 PNG 但内容不是图片",
        appVersion: "0.1.0",
        deviceType: "pad",
        systemVersion: "HarmonyOS 6.1",
        attachments: [{
          clientAttachmentId: "client_invalid_1",
          kind: "image",
          fileName: "invalid.png",
          mediaType: "image/png",
          byteLength: 4,
          dataBase64: Buffer.from("nope").toString("base64")
        }]
      }
    });
    assert.equal(invalid.statusCode, 400);

    const created = await server.inject({
      method: "POST",
      url: "/feedback",
      payload: {
        type: "bug",
        title: "全景保存失败",
        description: "用户主动附上当前应用截图和最小诊断摘要",
        appVersion: "0.1.0",
        deviceType: "pad",
        systemVersion: "HarmonyOS 6.1",
        includeDiagnosticLog: true,
        attachments: [
          {
            clientAttachmentId: "client_screenshot_1",
            kind: "screenshot",
            fileName: "lumen-current-screen.png",
            mediaType: "image/png",
            byteLength: screenshot.byteLength,
            dataBase64: screenshot.toString("base64")
          },
          {
            clientAttachmentId: "client_diagnostic_1",
            kind: "diagnostic",
            fileName: "lumen-diagnostic.txt",
            mediaType: "text/plain",
            byteLength: diagnostic.byteLength,
            dataBase64: diagnostic.toString("base64")
          }
        ]
      }
    });
    assert.equal(created.statusCode, 201);
    const feedbackId = created.json<{ feedbackId: string }>().feedbackId;
    await server.close();

    const stateText = await readFile(env.dataFile, "utf8");
    assert.equal(stateText.includes("dataBase64"), false);
    assert.equal(stateText.includes(screenshot.toString("base64")), false);

    server = createLumenServer({ env, logger: false, clock: () => fixedNow });
    const listed = await server.inject({
      method: "GET",
      url: "/admin/feedback",
      headers: { "x-admin-token": adminToken }
    });
    assert.equal(listed.statusCode, 200);
    const record = listed.json<{ items: FeedbackRecord[] }>().items[0];
    assert.equal(record?.attachmentRefs?.length, 2);
    assert.equal("attachments" in (record ?? {}), false);
    const screenshotRef = record?.attachmentRefs?.find((item) => item.kind === "screenshot");
    assert.ok(screenshotRef);
    assert.match(screenshotRef.sha256, /^[0-9a-f]{64}$/);

    const denied = await server.inject({
      method: "GET",
      url: `/admin/feedback/${feedbackId}/attachments/${screenshotRef.id}`
    });
    assert.equal(denied.statusCode, 401);
    const downloaded = await server.inject({
      method: "GET",
      url: `/admin/feedback/${feedbackId}/attachments/${screenshotRef.id}`,
      headers: { "x-admin-token": adminToken }
    });
    assert.equal(downloaded.statusCode, 200);
    assert.equal(downloaded.headers["content-type"], "image/png");
    assert.deepEqual(downloaded.rawPayload, screenshot);

    const deleted = await server.inject({
      method: "DELETE",
      url: `/admin/feedback/${feedbackId}/attachments/${screenshotRef.id}`,
      headers: { "x-admin-token": adminToken }
    });
    assert.equal(deleted.statusCode, 200);
    const missing = await server.inject({
      method: "GET",
      url: `/admin/feedback/${feedbackId}/attachments/${screenshotRef.id}`,
      headers: { "x-admin-token": adminToken }
    });
    assert.equal(missing.statusCode, 404);
    const audit = await server.inject({
      method: "GET",
      url: "/admin/audit",
      headers: { "x-admin-token": adminToken }
    });
    assert.equal(audit.json<{ items: Array<{ action: string }> }>().items[0]?.action, "feedback.attachment.delete");
  } finally {
    await server.close();
    await rm(directory, { recursive: true, force: true });
  }
});

test("entitlements require request identity and use verifiable HMAC signatures", async () => {
  const directory = await mkdtemp(join(tmpdir(), "lumen-server-test-"));
  const env = createTestEnv(join(directory, "state.json"));
  let server = createLumenServer({ env, logger: false, clock: () => fixedNow });
  try {
    const missingIdentity = await server.inject({ method: "GET", url: "/entitlements/current" });
    assert.equal(missingIdentity.statusCode, 400);

    const freeResponse = await server.inject({
      method: "GET",
      url: "/entitlements/current",
      headers: { "x-device-id": "device-123" }
    });
    assert.equal(freeResponse.statusCode, 200);
    const freeToken = freeResponse.json<SignedEntitlementToken>();
    assert.equal(freeToken.plan, "free");
    assert.equal(verifyEntitlementTokenSignature(freeToken, entitlementSecret), true);
    assert.match(freeToken.signature, /^[A-Za-z0-9_-]{43}$/);

    const untrustedUser = await server.inject({
      method: "POST",
      url: "/entitlements/refresh",
      headers: { "x-device-id": "device-123" },
      payload: {
        deviceId: "device-123",
        userId: "user-123",
        appVersion: "0.1.0"
      }
    });
    assert.equal(untrustedUser.statusCode, 401);

    const sessionToken = createIdentitySessionToken({
      userId: "user-123",
      deviceId: "device-123",
      issuedAt: fixedNow.toISOString(),
      expiresAt: new Date(fixedNow.getTime() + 60 * 60_000).toISOString()
    }, identitySecret);
    const beforeGrant = await server.inject({
      method: "POST",
      url: "/entitlements/refresh",
      headers: {
        "x-device-id": "device-123",
        authorization: `Bearer ${sessionToken}`
      },
      payload: {
        deviceId: "device-123",
        userId: "user-123",
        appVersion: "0.1.0"
      }
    });
    assert.equal(beforeGrant.statusCode, 200);
    assert.equal(beforeGrant.json<SignedEntitlementToken>().plan, "free");

    const anonymousPro = await server.inject({
      method: "POST",
      url: "/admin/entitlements/grant",
      headers: { "x-admin-token": adminToken },
      payload: {
        deviceId: "device-123",
        anonymousDeviceId: "anon-device-123",
        plan: "pro_monthly",
        reason: "anonymous-pro-must-be-rejected",
        expiresAt: new Date(fixedNow.getTime() + 24 * 60 * 60_000).toISOString()
      }
    });
    assert.equal(anonymousPro.statusCode, 400);

    const grantResponse = await server.inject({
      method: "POST",
      url: "/admin/entitlements/grant",
      headers: { "x-admin-token": adminToken },
      payload: {
        deviceId: "device-123",
        userId: "user-123",
        plan: "pro_yearly",
        reason: "paid-order-20260715",
        expiresAt: new Date(fixedNow.getTime() + 7 * 24 * 60 * 60_000).toISOString()
      }
    });
    assert.equal(grantResponse.statusCode, 200);
    const grantToken = grantResponse.json<SignedEntitlementToken>();
    assert.equal(grantToken.plan, "pro_yearly");
    assert.equal(verifyEntitlementTokenSignature(grantToken, entitlementSecret), true);

    const refreshed = await server.inject({
      method: "POST",
      url: "/entitlements/refresh",
      headers: {
        "x-device-id": "device-123",
        authorization: `Bearer ${sessionToken}`
      },
      payload: {
        deviceId: "device-123",
        userId: "user-123",
        appVersion: "0.1.0"
      }
    });
    assert.equal(refreshed.statusCode, 200);
    const refreshedToken = refreshed.json<SignedEntitlementToken>();
    assert.equal(refreshedToken.plan, "pro_yearly");
    assert.equal(verifyEntitlementTokenSignature(refreshedToken, entitlementSecret), true);

    await server.close();
    server = createLumenServer({ env, logger: false, clock: () => fixedNow });
    const inspected = await server.inject({
      method: "POST",
      url: "/admin/entitlements/inspect",
      headers: { "x-admin-token": adminToken },
      payload: { deviceId: "device-123", userId: "user-123" }
    });
    assert.equal(inspected.statusCode, 200);
    assert.equal(inspected.json<{ grantRecord: { plan: string; reason: string } }>()
      .grantRecord.plan, "pro_yearly");
    assert.equal(inspected.json<{ grantRecord: { plan: string; reason: string } }>()
      .grantRecord.reason, "paid-order-20260715");
  } finally {
    await server.close();
    await rm(directory, { recursive: true, force: true });
  }
});

test("analytics and remote config are persisted and admin protected", async () => {
  const directory = await mkdtemp(join(tmpdir(), "lumen-server-test-"));
  const env = createTestEnv(join(directory, "state.json"));
  try {
    const first = createLumenServer({ env, logger: false, clock: () => fixedNow });
    const event = await first.inject({
      method: "POST",
      url: "/events",
      payload: {
        name: "app_open",
        anonymousDeviceId: "anon-device-1",
        appVersion: "0.1.0",
        deviceType: "pad",
        occurredAt: fixedNow.toISOString()
      }
    });
    assert.equal(event.statusCode, 202);

    const denied = await first.inject({
      method: "POST",
      url: "/admin/config",
      payload: { featureFlags: { enableAdvancedAdjustments: true } }
    });
    assert.equal(denied.statusCode, 401);

    const configUpdate = await first.inject({
      method: "POST",
      url: "/admin/config",
      headers: { "x-admin-token": adminToken },
      payload: { featureFlags: { enableAdvancedAdjustments: true } }
    });
    assert.equal(configUpdate.statusCode, 200);
    assert.equal(configUpdate.json<{ version: number }>().version, 2);
    await first.close();

    const second = createLumenServer({ env, logger: false, clock: () => fixedNow });
    const dashboard = await second.inject({
      method: "GET",
      url: "/admin/dashboard",
      headers: { "x-admin-token": adminToken }
    });
    assert.equal(dashboard.statusCode, 200);
    assert.equal(dashboard.json<{ dau: number; wau: number }>().dau, 1);
    assert.equal(dashboard.json<{ dau: number; wau: number }>().wau, 1);

    const config = await second.inject({ method: "GET", url: "/config" });
    assert.equal(config.statusCode, 200);
    assert.equal(config.json<{ featureFlags: { enableAdvancedAdjustments: boolean } }>()
      .featureFlags.enableAdvancedAdjustments, true);

    const audit = await second.inject({
      method: "GET",
      url: "/admin/audit",
      headers: { "x-admin-token": adminToken }
    });
    assert.equal(audit.statusCode, 200);
    const auditItems = audit.json<{ items: Array<{ action: string; actorId: string }> }>().items;
    assert.equal(auditItems[0]?.action, "config.update");
    assert.match(auditItems[0]?.actorId ?? "", /^admin_[0-9a-f]{16}$/);
    await second.close();
  } finally {
    await rm(directory, { recursive: true, force: true });
  }
});

test("admin event queries are protected, filtered, persisted, and privacy projected", async () => {
  const directory = await mkdtemp(join(tmpdir(), "lumen-server-test-"));
  const env = createTestEnv(join(directory, "state.json"));
  try {
    const first = createLumenServer({ env, logger: false, clock: () => fixedNow });
    const unauthorized = await first.inject({ method: "GET", url: "/admin/events" });
    assert.equal(unauthorized.statusCode, 401);
    const unauthorizedFailures = await first.inject({ method: "GET", url: "/admin/events/failures" });
    assert.equal(unauthorizedFailures.statusCode, 401);

    for (const payload of [
      {
        name: "workflow_start",
        anonymousDeviceId: "anon-device-ops",
        appVersion: "0.1.0",
        deviceType: "pad",
        occurredAt: new Date(fixedNow.getTime() - 3_000).toISOString(),
        properties: {
          workflowKind: "hdr",
          stage: "preflight",
          sourceCount: 3,
          outputKind: "image"
        }
      },
      {
        name: "workflow_failed",
        anonymousDeviceId: "anon-device-ops",
        appVersion: "0.1.0",
        deviceType: "pad",
        occurredAt: new Date(fixedNow.getTime() - 2_000).toISOString(),
        properties: {
          workflowKind: "hdr",
          stage: "align",
          failureCategory: "alignment_failed",
          sourceCount: 3,
          durationMs: 812,
          outputKind: "image"
        }
      },
      {
        name: "workflow_failed",
        anonymousDeviceId: "anon-device-pc",
        appVersion: "0.1.0",
        deviceType: "pc",
        occurredAt: new Date(fixedNow.getTime() - 1_000).toISOString(),
        properties: {
          workflowKind: "panorama",
          stage: "render",
          failureCategory: "memory_limit",
          sourceCount: 8,
          durationMs: 4_200,
          outputKind: "image"
        }
      }
    ]) {
      const accepted = await first.inject({ method: "POST", url: "/events", payload });
      assert.equal(accepted.statusCode, 202);
    }
    await first.close();

    const second = createLumenServer({ env, logger: false, clock: () => fixedNow });
    const filtered = await second.inject({
      method: "GET",
      url: "/admin/events?name=workflow_failed&stage=align&workflowKind=hdr&limit=1",
      headers: { "x-admin-token": adminToken }
    });
    assert.equal(filtered.statusCode, 200);
    const filteredPayload = filtered.json<AdminAnalyticsEventsResponse>();
    assert.equal(filteredPayload.matchedCount, 1);
    assert.equal(filteredPayload.limit, 1);
    assert.deepEqual(filteredPayload.items, [{
      name: "workflow_failed",
      appVersion: "0.1.0",
      deviceType: "pad",
      occurredAt: new Date(fixedNow.getTime() - 2_000).toISOString(),
      stage: "align",
      workflowKind: "hdr",
      failureCategory: "alignment_failed"
    }]);
    assert.equal("anonymousDeviceId" in (filteredPayload.items[0] ?? {}), false);
    assert.equal("properties" in (filteredPayload.items[0] ?? {}), false);

    const failures = await second.inject({
      method: "GET",
      url: "/admin/events/failures?workflowKind=panorama&limit=100",
      headers: { "x-admin-token": adminToken }
    });
    assert.equal(failures.statusCode, 200);
    const failurePayload = failures.json<AdminAnalyticsEventsResponse>();
    assert.equal(failurePayload.matchedCount, 1);
    assert.equal(failurePayload.items[0]?.failureCategory, "memory_limit");

    for (const url of [
      "/admin/events?limit=0",
      "/admin/events?limit=501",
      "/admin/events?limit=01",
      "/admin/events?limit=1&limit=2",
      "/admin/events?stage=读取文件",
      "/admin/events?workflowKind=portrait",
      "/admin/events?unknown=value",
      "/admin/events/failures?name=app_open"
    ]) {
      const invalid = await second.inject({
        method: "GET",
        url,
        headers: { "x-admin-token": adminToken }
      });
      assert.equal(invalid.statusCode, 400, url);
    }
    await second.close();
  } finally {
    await rm(directory, { recursive: true, force: true });
  }
});

test("analytics rejects non-whitelisted, arbitrary, path, and URI properties", async () => {
  const directory = await mkdtemp(join(tmpdir(), "lumen-server-test-"));
  const env = createTestEnv(join(directory, "state.json"));
  const server = createLumenServer({ env, logger: false, clock: () => fixedNow });
  try {
    const base = {
      name: "workflow_failed",
      anonymousDeviceId: "anon-device-private",
      appVersion: "0.1.0",
      deviceType: "pad",
      occurredAt: fixedNow.toISOString()
    };
    const invalidPayloads = [
      {
        ...base,
        properties: {
          workflowKind: "hdr",
          stage: "align"
        }
      },
      {
        ...base,
        properties: {
          workflowKind: "hdr",
          stage: "align",
          failureCategory: "alignment_failed",
          errorMessage: "用户原始错误正文"
        }
      },
      {
        ...base,
        properties: {
          workflowKind: "hdr",
          stage: "file:///Users/example/photo.dng",
          failureCategory: "alignment_failed"
        }
      },
      {
        ...base,
        properties: {
          workflowKind: "hdr",
          stage: "align",
          failureCategory: "content://media/photo/1"
        }
      },
      {
        ...base,
        originalPath: "/Users/example/photo.dng",
        properties: {
          workflowKind: "hdr",
          stage: "align",
          failureCategory: "alignment_failed"
        }
      },
      {
        ...base,
        anonymousDeviceId: "file:///Users/example/device",
        properties: {
          workflowKind: "hdr",
          stage: "align",
          failureCategory: "alignment_failed"
        }
      }
    ];
    for (const payload of invalidPayloads) {
      const rejected = await server.inject({ method: "POST", url: "/events", payload });
      assert.equal(rejected.statusCode, 400);
    }

    const accepted = await server.inject({
      method: "POST",
      url: "/events",
      payload: {
        ...base,
        properties: {
          workflowKind: "hdr",
          stage: "align",
          failureCategory: "alignment_failed",
          sourceCount: 4,
          durationMs: 900,
          outputKind: "image"
        }
      }
    });
    assert.equal(accepted.statusCode, 202);
  } finally {
    await server.close();
    await rm(directory, { recursive: true, force: true });
  }
});

test("Huawei login and Harmony IAP evidence only unlock Pro after server verification", async () => {
  const directory = await mkdtemp(join(tmpdir(), "lumen-commerce-test-"));
  const env = createTestEnv(join(directory, "state.json"));
  const provider = new TestCommerceProvider();
  const server = createLumenServer({ env, logger: false, clock: () => fixedNow, commerceProvider: provider });
  try {
    const configured = await server.inject({
      method: "POST",
      url: "/admin/config",
      headers: { "x-admin-token": adminToken },
      payload: { version: 2, commerce: { yearlyProductId: "lumen-pro-yearly" } }
    });
    assert.equal(configured.statusCode, 200);
    const exchange = await server.inject({
      method: "POST",
      url: "/auth/huawei/exchange",
      payload: {
        deviceId: "device-commerce-1",
        authorizationCode: "authorization-code-1",
        idToken: "header.payload.signature",
        openId: "huawei-open-id-1",
        state: "login-state-1",
        nonce: "login-nonce-1"
      }
    });
    assert.equal(exchange.statusCode, 200);
    const session = exchange.json<{ userId: string; accessToken: string; expiresAt: string }>();
    assert.equal(session.userId, "huawei-user-1");
    assert.equal(session.accessToken.split(".").length, 2);

    const unauthenticated = await server.inject({
      method: "POST",
      url: "/billing/harmony/verify",
      headers: { "x-device-id": "device-commerce-1" },
      payload: {
        deviceId: "device-commerce-1",
        purchaseData: "header.purchase.signature",
        source: "purchase"
      }
    });
    assert.equal(unauthenticated.statusCode, 401);

    const verified = await server.inject({
      method: "POST",
      url: "/billing/harmony/verify",
      headers: {
        "x-device-id": "device-commerce-1",
        authorization: `Bearer ${session.accessToken}`
      },
      payload: {
        deviceId: "device-commerce-1",
        purchaseData: "header.purchase.signature",
        source: "restore"
      }
    });
    assert.equal(verified.statusCode, 200);
    const response = verified.json<{ verified: boolean; entitlement: SignedEntitlementToken }>();
    assert.equal(response.verified, true);
    assert.equal(response.entitlement.plan, "pro_yearly");
    assert.equal(response.entitlement.userId, "huawei-user-1");
    assert.equal(response.entitlement.deviceId, "device-commerce-1");
    assert.equal(verifyEntitlementTokenSignature(response.entitlement, entitlementSecret), true);
    assert.equal(provider.purchaseUserId, "huawei-user-1");

    const restoredAgain = await server.inject({
      method: "POST",
      url: "/billing/harmony/verify",
      headers: {
        "x-device-id": "device-commerce-1",
        authorization: `Bearer ${session.accessToken}`
      },
      payload: {
        deviceId: "device-commerce-1",
        purchaseData: "header.purchase.signature",
        source: "restore"
      }
    });
    assert.equal(restoredAgain.statusCode, 200);
    assert.equal(restoredAgain.json<{ entitlement: SignedEntitlementToken }>().entitlement.entitlementVersion,
      response.entitlement.entitlementVersion);

    const secondDeviceExchange = await server.inject({
      method: "POST",
      url: "/auth/huawei/exchange",
      payload: {
        deviceId: "device-commerce-2",
        authorizationCode: "authorization-code-2",
        idToken: "header.payload.signature",
        openId: "huawei-open-id-1",
        state: "login-state-2",
        nonce: "login-nonce-1"
      }
    });
    const secondSession = secondDeviceExchange.json<{ accessToken: string }>();
    const replayed = await server.inject({
      method: "POST",
      url: "/billing/harmony/verify",
      headers: {
        "x-device-id": "device-commerce-2",
        authorization: `Bearer ${secondSession.accessToken}`
      },
      payload: {
        deviceId: "device-commerce-2",
        purchaseData: "header.purchase.signature",
        source: "restore"
      }
    });
    assert.equal(replayed.statusCode, 200);
    assert.equal(replayed.json<{ entitlement: SignedEntitlementToken }>().entitlement.deviceId,
      "device-commerce-2");

    // Pro 支持 PC 与 Pad 等多端恢复，但必须限制活跃设备数，避免共享账号无限扩散权益。
    const verifyAdditionalDevice = async (deviceNumber: number): Promise<number> => {
      const deviceId = `device-commerce-${deviceNumber}`;
      const deviceExchange = await server.inject({
        method: "POST",
        url: "/auth/huawei/exchange",
        payload: {
          deviceId,
          authorizationCode: `authorization-code-${deviceNumber}`,
          idToken: "header.payload.signature",
          openId: "huawei-open-id-1",
          state: `login-state-${deviceNumber}`,
          nonce: "login-nonce-1"
        }
      });
      assert.equal(deviceExchange.statusCode, 200);
      const deviceSession = deviceExchange.json<{ accessToken: string }>();
      const deviceRestore = await server.inject({
        method: "POST",
        url: "/billing/harmony/verify",
        headers: {
          "x-device-id": deviceId,
          authorization: `Bearer ${deviceSession.accessToken}`
        },
        payload: {
          deviceId,
          purchaseData: "header.purchase.signature",
          source: "restore"
        }
      });
      return deviceRestore.statusCode;
    };
    assert.equal(await verifyAdditionalDevice(3), 200);
    assert.equal(await verifyAdditionalDevice(4), 403);

    const otherUserExchange = await server.inject({
      method: "POST",
      url: "/auth/huawei/exchange",
      payload: {
        deviceId: "device-commerce-other",
        authorizationCode: "authorization-code-other",
        idToken: "header.payload.signature",
        openId: "huawei-open-id-other",
        state: "login-state-other",
        nonce: "login-nonce-1"
      }
    });
    const otherUserSession = otherUserExchange.json<{ accessToken: string }>();
    const crossAccountReplay = await server.inject({
      method: "POST",
      url: "/billing/harmony/verify",
      headers: {
        "x-device-id": "device-commerce-other",
        authorization: `Bearer ${otherUserSession.accessToken}`
      },
      payload: {
        deviceId: "device-commerce-other",
        purchaseData: "header.purchase.signature",
        source: "restore"
      }
    });
    assert.equal(crossAccountReplay.statusCode, 409);
  } finally {
    await server.close();
    await rm(directory, { recursive: true, force: true });
  }
});

class TestCommerceProvider implements CommerceVerificationProvider {
  purchaseUserId: string = "";

  async verifyHuaweiIdentity(evidence: HuaweiIdentityEvidence): Promise<VerifiedHuaweiIdentity> {
    assert.equal(evidence.nonce, "login-nonce-1");
    return { userId: evidence.openId === "huawei-open-id-other" ? "huawei-user-other" : "huawei-user-1" };
  }

  async verifyHarmonyPurchase(_purchaseData: string,
    expectedUserId: string): Promise<VerifiedHarmonyPurchase> {
    this.purchaseUserId = expectedUserId;
    return {
      productId: "lumen-pro-yearly",
      orderId: "harmony-order-1",
      expiresAt: "2027-07-15T08:00:00.000Z"
    };
  }
}

function createTestEnv(dataFile: string): BackendEnv {
  return {
    port: 8787,
    adminToken,
    entitlementSigningSecret: entitlementSecret,
    identitySigningSecret: identitySecret,
    dataFile,
    feedbackAttachmentDir: join(dirname(dataFile), "feedback-attachments")
  };
}
