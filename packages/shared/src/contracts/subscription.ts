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
  // 免费版允许免登录，因此 userId 只在 Pro 或教育订阅权益中强制存在。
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
  // 免费基础版可以只传匿名设备 ID；Pro 刷新必须由服务端登录态解析 userId。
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
