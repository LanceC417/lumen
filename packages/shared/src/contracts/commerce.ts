import type { SignedEntitlementToken, SubscriptionPlan } from './subscription';

export interface HuaweiIdentityExchangeRequest {
  deviceId: string;
  authorizationCode: string;
  idToken: string;
  openId: string;
  state: string;
  nonce: string;
}

export interface IdentitySessionResponse {
  userId: string;
  accessToken: string;
  expiresAt: string;
}

export interface HarmonyPurchaseVerificationRequest {
  deviceId: string;
  purchaseData: string;
  source: 'purchase' | 'restore';
}

export interface HarmonyPurchaseVerificationResponse {
  verified: boolean;
  productId: string;
  plan: Exclude<SubscriptionPlan, 'free' | 'education'>;
  orderId: string;
  purchaseExpiresAt: string;
  entitlement: SignedEntitlementToken;
}
