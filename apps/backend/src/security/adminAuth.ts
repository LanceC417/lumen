import { createHash } from "node:crypto";
import { constantTimeEqual } from "./hmac";

type HeaderValue = string | string[] | undefined;

export function hasValidAdminToken(header: HeaderValue, configuredToken: string): boolean {
  return typeof header === "string"
    && header.length > 0
    && constantTimeEqual(header, configuredToken);
}

export function adminCredentialId(configuredToken: string): string {
  const fingerprint = createHash("sha256").update(configuredToken, "utf8").digest("hex").slice(0, 16);
  return `admin_${fingerprint}`;
}
