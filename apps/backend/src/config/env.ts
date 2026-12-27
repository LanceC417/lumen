import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

export interface BackendEnv {
  port: number;
  trustedProxyHops?: number;
  trustedProxyAddresses?: string[];
  databaseUrl?: string;
  databasePoolMax?: number;
  databaseSsl?: boolean;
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
  const runtimeEnvironment = readRuntimeEnvironment(env.NODE_ENV);
  const databaseUrl = readDatabaseUrl(env.DATABASE_URL);
  if (runtimeEnvironment === "production" && databaseUrl === undefined) {
    throw new Error("生产环境必须配置 DATABASE_URL，JSON 状态库只允许本地开发和测试");
  }
  const base: BackendEnv = {
    port,
    trustedProxyHops: readTrustedProxyHops(env.TRUSTED_PROXY_HOPS),
    trustedProxyAddresses: (env.TRUSTED_PROXY_ADDRESSES?.trim() || "loopback")
      .split(",").map(value => value.trim()),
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
  if (databaseUrl !== undefined) {
    base.databaseUrl = databaseUrl;
    base.databasePoolMax = readDatabasePoolMax(env.DATABASE_POOL_MAX);
    base.databaseSsl = readDatabaseSsl(env.DATABASE_SSL_MODE, runtimeEnvironment);
  }
  const huaweiCommerce = readHuaweiCommerceEnv(env);
  return huaweiCommerce === undefined ? base : { ...base, huaweiCommerce };
}

function readRuntimeEnvironment(value: string | undefined): "development" | "test" | "production" {
  if (value === undefined || value.trim() === "") return "development";
  if (value === "development" || value === "test" || value === "production") return value;
  throw new Error("NODE_ENV 必须是 development、test 或 production");
}

function readDatabaseUrl(value: string | undefined): string | undefined {
  if (value === undefined || value.trim() === "") return undefined;
  let parsed: URL;
  try {
    parsed = new URL(value);
  } catch (_error) {
    throw new Error("DATABASE_URL 必须是完整的 PostgreSQL 连接串");
  }
  if (parsed.protocol !== "postgres:" && parsed.protocol !== "postgresql:") {
    throw new Error("DATABASE_URL 必须使用 postgres:// 或 postgresql://");
  }
  if (parsed.hostname === "" || parsed.pathname.length <= 1) {
    throw new Error("DATABASE_URL 必须包含数据库主机和数据库名");
  }
  return value;
}

function readDatabasePoolMax(value: string | undefined): number {
  if (value === undefined || value.trim() === "") return 20;
  const maximum = Number(value);
  if (!Number.isSafeInteger(maximum) || maximum < 1 || maximum > 50) {
    throw new Error("DATABASE_POOL_MAX 必须是 1 到 50 之间的整数");
  }
  return maximum;
}

function readDatabaseSsl(
  value: string | undefined,
  runtimeEnvironment: "development" | "test" | "production"
): boolean {
  if (value === undefined || value.trim() === "") return runtimeEnvironment === "production";
  if (value === "verify-full") return true;
  if (value === "disable") return false;
  throw new Error("DATABASE_SSL_MODE 必须是 verify-full 或 disable");
}

/** 只信任明确数量的反向代理；默认 0，避免客户端伪造 X-Forwarded-For 绕过限流。 */
function readTrustedProxyHops(value: string | undefined): number {
  if (value === undefined || value.trim() === "") return 0;
  const hops = Number(value);
  if (!Number.isSafeInteger(hops) || hops < 0 || hops > 8) {
    throw new Error("TRUSTED_PROXY_HOPS 必须是 0 到 8 之间的整数");
  }
  return hops;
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
