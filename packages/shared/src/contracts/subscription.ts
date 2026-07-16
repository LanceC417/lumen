// 订阅契约只描述 Pro 编辑权益。AI 点数和 Agent 能力按产品决策独立建模。
// Pro 权益不能只依赖客户端本地布尔值，客户端应使用服务端签发的短期签名令牌。
export type SubscriptionPlan = "free" | "pro_monthly" | "pro_yearly" | "education";

export type EntitlementRiskState = "normal" | "suspicious" | "blocked";

export interface SubscriptionEntitlement {
  plan: SubscriptionPlan;
  features: string[];
  limits: Record<string, number>;
  expiresAt?: string;
  gracePeriodEndsAt?: string;
  entitlementVersion: number;
  deviceId: string;
  riskState: EntitlementRiskState;
}

export interface SignedEntitlementToken {
  // signature 是服务端对其余规范化字段的 HMAC-SHA256，不是客户端可生成的状态标签。
  // 免费版允许免登录，因此 userId 只在已认证用户的权益中存在。
  userId?: string;
  anonymousDeviceId?: string;
  deviceId: string;
  plan: SubscriptionPlan;
  features: string[];
  limits: Record<string, number>;
  issuedAt: string;
  expiresAt: string;
  entitlementVersion: number;
  riskState: EntitlementRiskState;
  signature: string;
}

export interface EntitlementRefreshRequest {
  // deviceId 必须与 x-device-id 一致；Pro 的 userId 必须来自 Authorization 身份令牌。
  // 请求体字段只用于契约兼容与一致性校验，服务端不会直接信任客户端上传的 userId。
  userId?: string;
  anonymousDeviceId?: string;
  deviceId: string;
  appVersion: string;
  previousTokenId?: string;
}

export interface TemporaryGrantRequest {
  userId: string;
  reason: string;
  expiresAt: string;
}
