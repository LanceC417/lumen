import { randomUUID } from 'node:crypto';
import type { FastifyInstance } from 'fastify';
import type {
  HarmonyPurchaseVerificationRequest,
  HarmonyPurchaseVerificationResponse,
  HuaweiIdentityExchangeRequest,
  IdentitySessionResponse,
  SignedEntitlementToken
} from '@lumen/shared';
import {
  CommerceProviderUnavailableError,
  CommerceEvidenceError,
  type CommerceVerificationProvider
} from '../security/commerceVerification';
import {
  createIdentitySessionToken,
  type RequestIdentity,
  RequestIdentityError,
  resolveRequestIdentity
} from '../security/identity';
import { signEntitlementToken, type UnsignedEntitlementToken } from '../security/entitlementSigner';
import type {
  BackendRepository,
  EntitlementGrantRecord,
  VerifiedPurchaseGrantInput
} from '../storage/backendStateRepository';

interface CommerceRouteSecrets {
  entitlementSigningSecret: string;
  identitySigningSecret: string;
}

/** 华为账号与 IAP 只负责提交证据，最终用户身份和 Pro 权益都由服务端签发。 */
export async function registerCommerceRoutes(server: FastifyInstance,
  repository: BackendRepository, provider: CommerceVerificationProvider,
  secrets: CommerceRouteSecrets, clock: () => Date = () => new Date()) {
  server.post<{ Body: HuaweiIdentityExchangeRequest }>('/auth/huawei/exchange', async (request, reply) => {
    const body = normalizeIdentityExchange(request.body);
    if (body === undefined) {
      return reply.code(400).send({ error: '华为账号交换字段无效' });
    }
    try {
      const identity = await provider.verifyHuaweiIdentity({
        authorizationCode: body.authorizationCode,
        idToken: body.idToken,
        openId: body.openId,
        nonce: body.nonce
      });
      if (!isIdentifier(identity.userId)) {
        return reply.code(502).send({ error: '账号服务返回的用户身份无效' });
      }
      const issuedAt = clock();
      const expiresAt = new Date(issuedAt.getTime() + 24 * 60 * 60_000);
      const accessToken = createIdentitySessionToken({
        userId: identity.userId,
        deviceId: body.deviceId,
        issuedAt: issuedAt.toISOString(),
        expiresAt: expiresAt.toISOString()
      }, secrets.identitySigningSecret);
      const response: IdentitySessionResponse = {
        userId: identity.userId,
        accessToken,
        expiresAt: expiresAt.toISOString()
      };
      return response;
    } catch (error) {
      return commerceFailure(reply, error as Error, '账号凭据验证失败');
    }
  });

  server.post<{ Body: HarmonyPurchaseVerificationRequest }>('/billing/harmony/verify', async (request, reply) => {
    const body = normalizePurchaseRequest(request.body);
    if (body === undefined) {
      return reply.code(400).send({ error: '订阅验证字段无效' });
    }
    let identity: RequestIdentity;
    try {
      identity = resolveRequestIdentity(request.headers, secrets.identitySigningSecret, clock());
    } catch (error) {
      if (error instanceof RequestIdentityError) {
        return reply.code(error.statusCode).send({ error: error.message });
      }
      throw error;
    }
    if (identity.deviceId !== body.deviceId || identity.userId === undefined) {
      return reply.code(401).send({ error: '订阅验证必须使用当前设备的登录账号' });
    }

    try {
      const purchase = await provider.verifyHarmonyPurchase(body.purchaseData, identity.userId);
      const now = clock();
      if (!isIdentifier(purchase.productId) || !isIdentifier(purchase.orderId) ||
        !isFutureTimestamp(purchase.expiresAt, now)) {
        return reply.code(502).send({ error: 'AppGallery 返回的订阅状态无效' });
      }
      const config = await repository.getRemoteConfig();
      const monthlyProductId = config.commerce?.monthlyProductId?.trim() ?? '';
      const yearlyProductId = config.commerce?.yearlyProductId?.trim() ?? '';
      // 旧版本可能已存入冲突目录；即使配置入口已修复，也不能用分支顺序猜测订阅周期。
      if ((monthlyProductId !== '' && monthlyProductId === yearlyProductId) ||
        [monthlyProductId, yearlyProductId].some((id) => id !== '' && !/^[A-Za-z0-9._-]{3,160}$/.test(id))) {
        return reply.code(503).send({ error: '订阅商品配置存在冲突，暂时无法验证订阅' });
      }
      const plan = purchase.productId === monthlyProductId ? 'pro_monthly'
        : purchase.productId === yearlyProductId ? 'pro_yearly' : undefined;
      if (monthlyProductId === '' && yearlyProductId === '') {
        return reply.code(503).send({ error: '订阅商品尚未在远程配置中启用' });
      }
      if (plan === undefined) {
        return reply.code(403).send({ error: '订阅商品不属于当前 Lumen 商业配置' });
      }
      const audit = {
        id: `audit_${randomUUID()}`,
        actorId: 'harmony-iap',
        action: 'purchase.verify' as const,
        targetId: identity.userId,
        occurredAt: now.toISOString(),
        detail: {
          deviceId: body.deviceId,
          productId: purchase.productId,
          orderId: purchase.orderId,
          source: body.source
        }
      };
      const input: VerifiedPurchaseGrantInput = {
        deviceId: body.deviceId,
        userId: identity.userId,
        plan,
        reason: `Harmony IAP ${purchase.orderId}`,
        expiresAt: purchase.expiresAt
      };
      const grant = await repository.upsertVerifiedPurchaseGrant({
        orderId: purchase.orderId,
        productId: purchase.productId,
        userId: identity.userId,
        deviceId: body.deviceId,
        plan,
        expiresAt: purchase.expiresAt,
        verifiedAt: now.toISOString()
      }, input, now.toISOString(), audit);
      const entitlement = createPurchaseEntitlement(grant, secrets.entitlementSigningSecret, now);
      const response: HarmonyPurchaseVerificationResponse = {
        verified: true,
        productId: purchase.productId,
        plan,
        orderId: purchase.orderId,
        purchaseExpiresAt: purchase.expiresAt,
        entitlement
      };
      return response;
    } catch (error) {
      if ((error as Error).message === 'PURCHASE_ORDER_REPLAY') {
        return reply.code(409).send({ error: '该订阅订单已绑定其他账号或商品' });
      }
      if ((error as Error).message === 'PURCHASE_DEVICE_LIMIT') {
        return reply.code(403).send({ error: '当前账号已达到 3 台活跃设备上限，请先在设备管理中移除旧设备' });
      }
      return commerceFailure(reply, error as Error, '订阅凭据验证失败');
    }
  });
}

function createPurchaseEntitlement(grant: EntitlementGrantRecord,
  secret: string, now: Date): SignedEntitlementToken {
  if (grant.userId === undefined) {
    throw new Error('订阅权益缺少已验证账号');
  }
  const purchaseExpiry = grant.expiresAt === undefined ? now.getTime() : Date.parse(grant.expiresAt);
  const tokenExpiry = Math.min(purchaseExpiry, now.getTime() + 24 * 60 * 60_000);
  const token: UnsignedEntitlementToken = {
    deviceId: grant.deviceId,
    userId: grant.userId,
    plan: grant.plan,
    features: ['basic_edit', 'raw_preview', 'jpeg_export', 'pro_adjust', 'pro_layer', 'pro_export',
      'subscription_support'],
    limits: { maxProjects: 999, maxLayers: 200, maxExportLongEdge: 9600 },
    issuedAt: now.toISOString(),
    expiresAt: new Date(tokenExpiry).toISOString(),
    entitlementVersion: grant.entitlementVersion,
    riskState: 'normal'
  };
  return signEntitlementToken(token, secret);
}

function normalizeIdentityExchange(value: unknown): HuaweiIdentityExchangeRequest | undefined {
  if (!isRecord(value) || !isIdentifier(value.deviceId) || !isIdentifier(value.authorizationCode) ||
    !isJwt(value.idToken) || !isIdentifier(value.openId) || !isIdentifier(value.state) ||
    !isIdentifier(value.nonce)) return undefined;
  return {
    deviceId: value.deviceId.trim(), authorizationCode: value.authorizationCode.trim(),
    idToken: value.idToken.trim(), openId: value.openId.trim(), state: value.state.trim(), nonce: value.nonce.trim()
  };
}

function normalizePurchaseRequest(value: unknown): HarmonyPurchaseVerificationRequest | undefined {
  if (!isRecord(value) || !isIdentifier(value.deviceId) || !isJwt(value.purchaseData) ||
    (value.source !== 'purchase' && value.source !== 'restore')) return undefined;
  return { deviceId: value.deviceId.trim(), purchaseData: value.purchaseData.trim(), source: value.source };
}

function commerceFailure(reply: import('fastify').FastifyReply, error: Error, fallback: string) {
  if (error instanceof CommerceProviderUnavailableError) {
    return reply.code(503).send({ error: error.message });
  }
  if (error instanceof CommerceEvidenceError) {
    return reply.code(401).send({ error: error.message.trim() === '' ? fallback : error.message });
  }
  throw error;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}
function isIdentifier(value: unknown): value is string {
  return typeof value === 'string' && value.trim().length >= 3 && value.trim().length <= 4096 &&
    !/[\u0000-\u001f\u007f]/.test(value);
}
function isJwt(value: unknown): value is string {
  return isIdentifier(value) && value.split('.').length === 3;
}
function isFutureTimestamp(value: unknown, now: Date): value is string {
  return typeof value === 'string' && Number.isFinite(Date.parse(value)) && Date.parse(value) > now.getTime();
}
