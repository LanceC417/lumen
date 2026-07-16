import type { SignedEntitlementToken } from "@lumen/shared";
import { canonicalJson, constantTimeEqual, hmacSha256Base64Url } from "./hmac";

export type UnsignedEntitlementToken = Omit<SignedEntitlementToken, "signature">;

export function signEntitlementToken(
  token: UnsignedEntitlementToken,
  signingSecret: string
): SignedEntitlementToken {
  return {
    ...token,
    signature: hmacSha256Base64Url(signingSecret, entitlementSigningInput(token))
  };
}

export function verifyEntitlementTokenSignature(
  token: SignedEntitlementToken,
  signingSecret: string
): boolean {
  const { signature, ...unsigned } = token;
  const expected = hmacSha256Base64Url(signingSecret, entitlementSigningInput(unsigned));
  return constantTimeEqual(signature, expected);
}

export function deriveAnonymousDeviceId(deviceId: string, signingSecret: string): string {
  const digest = hmacSha256Base64Url(signingSecret, `lumen.anonymous-device.v1.${deviceId}`);
  return `anon_${digest.slice(0, 32)}`;
}

function entitlementSigningInput(token: UnsignedEntitlementToken): string {
  return `lumen.entitlement.v1.${canonicalJson(token)}`;
}
