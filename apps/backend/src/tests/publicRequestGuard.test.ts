import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import type { BackendEnv } from "../config/env";
import {
  DEFAULT_PUBLIC_REQUEST_LIMITS,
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

test("default admin fallback rate-limits newly added routes", () => {
  const guard = new PublicRequestGuard(DEFAULT_PUBLIC_REQUEST_LIMITS, () => 1_000_000);
  const decision = guard.consume("POST", "/admin/future-operation", "10.0.0.1");
  assert.equal(decision?.allowed, true);
  assert.equal(decision?.remaining, 59);
});

test('automatically registered HEAD routes share the GET request limit', () => {
  const guard = new PublicRequestGuard([{ method: 'GET', path: '/config', maximumRequests: 2, windowMs: 10_000 }]);
  assert.equal(guard.consume('HEAD', '/config', 'client')?.remaining, 1);
  assert.equal(guard.consume('GET', '/config', 'client')?.remaining, 0);
  assert.equal(guard.consume('HEAD', '/config', 'client')?.allowed, false);
});

test("wildcard admin rules share one counter across resource identifiers", () => {
  const guard = new PublicRequestGuard([{
    method: "GET",
    path: "/admin/feedback/*",
    maximumRequests: 2,
    windowMs: 10_000
  }], () => 1_000_000);

  assert.equal(guard.consume("GET", "/admin/feedback/fb_1", "10.0.0.1")?.allowed, true);
  assert.equal(guard.consume("GET", "/admin/feedback/fb_2/attachments/att_2", "10.0.0.1")?.allowed, true);
  assert.equal(guard.consume("GET", "/admin/feedback/fb_3", "10.0.0.1")?.allowed, false);
  assert.equal(guard.consume("GET", "/admin/feedback", "10.0.0.1"), undefined);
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

test("client address honors both the trusted proxy list and the hop limit", async () => {
  const directory = await mkdtemp(join(tmpdir(), "lumen-proxy-"));
  try {
    for (const hops of [0, 1]) {
      const env: BackendEnv = {
        port: 8787, trustedProxyHops: hops, trustedProxyAddresses: ["192.0.2.10"],
        adminToken: "a".repeat(24), entitlementSigningSecret: "b".repeat(32),
        identitySigningSecret: "c".repeat(32), dataFile: join(directory, "state.json"),
        feedbackAttachmentDir: join(directory, "attachments")
      };
      const server = createLumenServer({ env, logger: false });
      server.get("/test-address", request => request.ip);
      try {
        for (const remoteAddress of ["192.0.2.10", "192.0.2.11"]) {
          const response = await server.inject({
            method: "GET", url: "/test-address", remoteAddress,
            headers: { "x-forwarded-for": "198.51.100.1, 192.0.2.10" }
          });
          assert.equal(response.body, remoteAddress);
          const single = await server.inject({
            method: "GET", url: "/test-address", remoteAddress,
            headers: { "x-forwarded-for": "198.51.100.1" }
          });
          assert.equal(single.body, hops && remoteAddress === "192.0.2.10"
            ? "198.51.100.1" : remoteAddress);
        }
      } finally {
        await server.close();
      }
    }
  } finally {
    await rm(directory, { recursive: true, force: true });
  }
});
