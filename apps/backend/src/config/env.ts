import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

export interface BackendEnv {
  port: number;
  adminToken: string;
  entitlementSigningSecret: string;
  identitySigningSecret: string;
  dataFile: string;
  feedbackAttachmentDir: string;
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
  return {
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
}

function requireSecret(value: string | undefined, name: string, minimumLength: number): string {
  if (value === undefined || value.trim().length < minimumLength) {
    throw new Error(`${name} 必须通过环境变量提供，且至少 ${minimumLength} 个字符`);
  }
  return value;
}
