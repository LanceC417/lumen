import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

export interface BackendEnv {
  port: number;
  adminToken: string;
  entitlementSigningSecret: string;
  identitySigningSecret: string;
  dataFile: string;
  feedbackAttachmentDir: string;
  huaweiCommerce?: HuaweiCommerceEnv;
}

export interface HuaweiCommerceEnv {
  accountClientId: string;
  accountClientSecret: string;
  accountRedirectUri: string;
  iapPublicKeyPem: string;
}

export function readEnv(env: NodeJS.ProcessEnv = process.env): BackendEnv {
  const port = Number(env.PORT ?? 8787);
  if (!Number.isInteger(port) || port < 1 || port > 65_535) {
    throw new Error("PORT 必须是 1 到 65535 之间的整数");
  }

  const dataFile = resolve(
    env.LUMEN_DATA_FILE
      ?? fileURLToPath(new URL("../../data/lumen-state.json", import.meta.url))
  );
  const base: BackendEnv = {
    port,
    adminToken: requireSecret(env.ADMIN_TOKEN, "ADMIN_TOKEN", 24),
    entitlementSigningSecret: requireSecret(
      env.ENTITLEMENT_SIGNING_SECRET,
      "ENTITLEMENT_SIGNING_SECRET",
      32
    ),
    identitySigningSecret: requireSecret(
      env.IDENTITY_SIGNING_SECRET,
      "IDENTITY_SIGNING_SECRET",
      32
    ),
    dataFile,
    feedbackAttachmentDir: resolve(
      env.LUMEN_FEEDBACK_ATTACHMENT_DIR
        ?? join(dirname(dataFile), "feedback-attachments")
    )
  };
  const huaweiCommerce = readHuaweiCommerceEnv(env);
  return huaweiCommerce === undefined ? base : { ...base, huaweiCommerce };
}

/** 四项商业配置必须同时存在，防止账号可登录但购买无法验签的半配置部署。 */
function readHuaweiCommerceEnv(env: NodeJS.ProcessEnv): HuaweiCommerceEnv | undefined {
  const values = [
    env.HUAWEI_ACCOUNT_CLIENT_ID,
    env.HUAWEI_ACCOUNT_CLIENT_SECRET,
    env.HUAWEI_ACCOUNT_REDIRECT_URI,
    env.HUAWEI_IAP_PUBLIC_KEY_PEM
  ];
  if (values.every((value) => value === undefined || value.trim() === "")) return undefined;
  const accountClientId = requireSecret(env.HUAWEI_ACCOUNT_CLIENT_ID, "HUAWEI_ACCOUNT_CLIENT_ID", 3);
  const accountClientSecret = requireSecret(env.HUAWEI_ACCOUNT_CLIENT_SECRET,
    "HUAWEI_ACCOUNT_CLIENT_SECRET", 16);
  const accountRedirectUri = requireSecret(env.HUAWEI_ACCOUNT_REDIRECT_URI,
    "HUAWEI_ACCOUNT_REDIRECT_URI", 8);
  const publicKey = requireSecret(env.HUAWEI_IAP_PUBLIC_KEY_PEM, "HUAWEI_IAP_PUBLIC_KEY_PEM", 64)
    .replace(/\\n/g, "\n");
  if (!publicKey.includes("BEGIN PUBLIC KEY") || !publicKey.includes("END PUBLIC KEY")) {
    throw new Error("HUAWEI_IAP_PUBLIC_KEY_PEM 必须是 PEM 格式的 AGC IAP 公钥");
  }
  return {
    accountClientId,
    accountClientSecret,
    accountRedirectUri,
    iapPublicKeyPem: publicKey
  };
}

function requireSecret(value: string | undefined, name: string, minimumLength: number): string {
  if (value === undefined || value.trim().length < minimumLength) {
    throw new Error(`${name} 必须通过环境变量提供，且至少 ${minimumLength} 个字符`);
  }
  return value;
}
