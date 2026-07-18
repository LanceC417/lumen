import assert from "node:assert/strict";
import test from "node:test";
import { readEnv } from "../config/env";

test("readEnv fails explicitly when production secrets are missing", () => {
  assert.throws(() => readEnv({ PORT: "8787" }), /ADMIN_TOKEN/);
  assert.throws(() => readEnv({
    ADMIN_TOKEN: "a".repeat(24),
    ENTITLEMENT_SIGNING_SECRET: "b".repeat(32)
  }), /IDENTITY_SIGNING_SECRET/);
});

test("readEnv accepts complete configuration and validates port", () => {
  const env = readEnv({
    PORT: "9000",
    ADMIN_TOKEN: "a".repeat(24),
    ENTITLEMENT_SIGNING_SECRET: "b".repeat(32),
    IDENTITY_SIGNING_SECRET: "c".repeat(32),
    LUMEN_DATA_FILE: "./test-state.json"
  });
  assert.equal(env.port, 9000);
  assert.ok(env.dataFile.endsWith("test-state.json"));
  assert.ok(env.feedbackAttachmentDir.endsWith("feedback-attachments"));
  assert.throws(() => readEnv({
    PORT: "70000",
    ADMIN_TOKEN: "a".repeat(24),
    ENTITLEMENT_SIGNING_SECRET: "b".repeat(32),
    IDENTITY_SIGNING_SECRET: "c".repeat(32)
  }), /PORT/);
});

test("Huawei commerce configuration is all-or-nothing and normalizes PEM newlines", () => {
  const common = {
    ADMIN_TOKEN: "a".repeat(24),
    ENTITLEMENT_SIGNING_SECRET: "b".repeat(32),
    IDENTITY_SIGNING_SECRET: "c".repeat(32)
  };
  assert.throws(() => readEnv({
    ...common,
    HUAWEI_ACCOUNT_CLIENT_ID: "lumen-client"
  }), /HUAWEI_ACCOUNT_CLIENT_SECRET/);
  const publicKey = `-----BEGIN PUBLIC KEY-----\\n${"A".repeat(80)}\\n-----END PUBLIC KEY-----`;
  const env = readEnv({
    ...common,
    HUAWEI_ACCOUNT_CLIENT_ID: "lumen-client",
    HUAWEI_ACCOUNT_CLIENT_SECRET: "d".repeat(24),
    HUAWEI_ACCOUNT_REDIRECT_URI: "https://lumen.example/account/callback",
    HUAWEI_IAP_PUBLIC_KEY_PEM: publicKey
  });
  assert.equal(env.huaweiCommerce?.accountClientId, "lumen-client");
  assert.match(env.huaweiCommerce?.iapPublicKeyPem ?? "", /BEGIN PUBLIC KEY-----\n/);
});
