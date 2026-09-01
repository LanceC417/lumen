import type {
  SignedEntitlementToken,
  SubscriptionPlan
} from "@lumen/shared";

export type AdminAuditAction =
  | "feedback.update"
  | "feedback.attachment.delete"
  | "config.update"
  | "entitlement.grant"
  | "entitlement.reset"
  | "purchase.verify";

export interface AdminAuditRecord {
  id: string;
  actorId: string;
  action: AdminAuditAction;
  targetId: string;
  occurredAt: string;
  detail: Record<string, string | number | boolean>;
}

export interface EntitlementGrantRecord {
  deviceId: string;
  userId?: string;
  anonymousDeviceId?: string;
  plan: SubscriptionPlan;
  entitlementVersion: number;
  grantedAt: string;
  updatedAt: string;
  expiresAt?: string;
  reason?: string;
}

export interface EntitlementInspection extends Omit<SignedEntitlementToken, "signature"> {
  grantRecord: EntitlementGrantRecord;
}

export interface EntitlementInspectResponse extends SignedEntitlementToken {
  grantRecord: EntitlementGrantRecord;
}

export interface AdminEntitlementQueryRequest {
  deviceId?: string;
  userId?: string;
  anonymousDeviceId?: string;
}

export interface AdminGrantPlanRequest {
  deviceId: string;
  userId?: string;
  anonymousDeviceId?: string;
  plan: SubscriptionPlan;
  reason: string;
  expiresAt?: string;
}
