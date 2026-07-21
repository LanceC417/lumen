import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import type { BackendEnv } from "../config/env";
import {
  PublicRequestGuard,
  type PublicRequestLimitRule
} from "../security/publicRequestGuard";
import { createLumenServer } from "../server";

test("public request guard limits each route and client independently", () => {
  let now = 1_000_000;
  const rules: readonly PublicRequestLimitRule[] = [{
    method: "POST",
    path: "/feedback",
    maximumRequests: 2,
    windowMs: 10_000
  }];
  const guard = new PublicRequestGuard(rules, () => now);

  assert.deepEqual(guard.consume("POST", "/feedback", "10.0.0.1"), {
    allowed: true,
    remaining: 1,
    retryAfterSeconds: 0
  });
  assert.equal(guard.consume("GET", "/feedback", "10.0.0.1"), undefined);
  assert.equal(guard.consume("POST", "/feedback", "10.0.0.2")?.allowed, true);
  assert.equal(guard.consume("POST", "/feedback", "10.0.0.1")?.allowed, true);
  assert.deepEqual(guard.consume("POST", "/feedback", "10.0.0.1"), {
    allowed: false,
    remaining: 0,
    retryAfterSeconds: 10
  });

  now += 10_000;
  assert.equal(guard.consume("POST", "/feedback", "10.0.0.1")?.allowed, true);
});

test("server applies rate limits and default API security headers", async () => {
  const directory = await mkdtemp(join(tmpdir(), "lumen-rate-limit-test-"));
  const env: BackendEnv = {
    port: 8787,
    adminToken: "admin-token-value-with-24-chars",
    entitlementSigningSecret: "entitlement-secret-value-with-at-least-32-characters",
    identitySigningSecret: "identity-secret-value-with-at-least-32-characters",
    dataFile: join(directory, "state.json"),
    feedbackAttachmentDir: join(directory, "feedback-attachments")
  };
  const limits: readonly PublicRequestLimitRule[] = [{
    method: "POST",
    path: "/feedback",
    maximumRequests: 2,
    windowMs: 60_000
  }];
  const server = createLumenServer({ env, logger: false, publicRequestLimits: limits });

  try {
    for (let index = 0; index < 2; index += 1) {
      const response = await server.inject({
        method: "POST",
        url: "/feedback",
        payload: { title: "无效请求也应计入滥用保护" }
      });
      assert.equal(response.statusCode, 400);
      assert.equal(response.headers["x-content-type-options"], "nosniff");
      assert.equal(response.headers["x-frame-options"], "DENY");
      assert.equal(response.headers["cache-control"], "no-store");
    }

    const limited = await server.inject({
      method: "POST",
      url: "/feedback",
      payload: { title: "第三次请求" }
    });
    assert.equal(limited.statusCode, 429);
    assert.equal(limited.headers["retry-after"], "60");
    assert.deepEqual(limited.json(), { error: "请求过于频繁，请稍后重试" });

    const health = await server.inject({ method: "GET", url: "/health" });
    assert.equal(health.statusCode, 200);
  } finally {
    await server.close();
    await rm(directory, { recursive: true, force: true });
  }
});

test("invalid request limit rules fail during server setup", () => {
  assert.throws(
    () => new PublicRequestGuard([{
      method: "POST",
      path: "feedback",
      maximumRequests: 0,
      windowMs: 10
    }]),
    /公共接口限流规则无效/
  );
});
