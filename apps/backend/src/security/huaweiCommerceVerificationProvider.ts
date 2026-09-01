import {
  constants as cryptoConstants,
  createPublicKey,
  type KeyObject,
  verify as verifySignature
} from 'node:crypto';
import {
  CommerceProviderUnavailableError,
  CommerceEvidenceError,
  type CommerceVerificationProvider,
  type HuaweiIdentityEvidence,
  type VerifiedHarmonyPurchase,
  type VerifiedHuaweiIdentity
} from './commerceVerification';
import { readBoundedProviderJson } from './boundedProviderResponse';

const HUAWEI_ACCOUNT_TOKEN_ENDPOINT = 'https://oauth-login.cloud.huawei.com/oauth2/v3/token';
const MAX_PROVIDER_RESPONSE_BYTES = 64 * 1024;
const PROVIDER_TIMEOUT_MS = 8_000;

type JsonObject = Record<string, unknown>;

export interface HuaweiCommerceProviderConfig {
  accountClientId: string;
  accountClientSecret: string;
  accountRedirectUri: string;
  iapPublicKeyPem: string;
}

/**
 * 正式华为商业服务适配器。
 *
 * 账号身份来自后端用 authorizationCode 向华为官方端点交换的 ID Token，不信任客户端
 * 自报 OpenID；订阅数据必须通过 AGC IAP 公钥验签，并与登录账号绑定后才返回给权益路由。
 */
export class HuaweiCommerceVerificationProvider implements CommerceVerificationProvider {
  private readonly iapPublicKey: KeyObject;

  constructor(private readonly config: HuaweiCommerceProviderConfig,
    private readonly fetcher: typeof fetch = fetch) {
    this.iapPublicKey = createPublicKey(config.iapPublicKeyPem);
  }

  async verifyHuaweiIdentity(evidence: HuaweiIdentityEvidence): Promise<VerifiedHuaweiIdentity> {
    const idToken = await this.exchangeAuthorizationCode(evidence.authorizationCode);
    const serverClaims = decodeCompactPayload(idToken, '华为账号 ID Token');
    validateAudience(serverClaims.aud, this.config.accountClientId);
    validateFutureExpiration(serverClaims.exp, '华为账号 ID Token');
    validateOptionalNonce(serverClaims.nonce, evidence.nonce);

    const userId = readRequiredString(serverClaims, ['sub', 'open_id', 'openId'], '华为账号用户标识');
    if (userId !== evidence.openId) {
      throw new CommerceEvidenceError('华为账号返回的用户标识与客户端授权结果不一致');
    }

    // 客户端 ID Token 不承担信任根，只用于确认同一次 nonce 和同一账号，防止证据串包。
    const clientClaims = decodeCompactPayload(evidence.idToken, '客户端华为账号 ID Token');
    validateOptionalNonce(clientClaims.nonce, evidence.nonce);
    const clientUserId = readRequiredString(clientClaims, ['sub', 'open_id', 'openId'],
      '客户端华为账号用户标识');
    if (clientUserId !== userId) {
      throw new CommerceEvidenceError('华为账号授权码与 ID Token 不属于同一用户');
    }
    return { userId };
  }

  async verifyHarmonyPurchase(purchaseData: string,
    expectedUserId: string): Promise<VerifiedHarmonyPurchase> {
    const segments = splitCompactToken(purchaseData, 'AppGallery 订阅凭据');
    const header = decodeJsonSegment(segments[0], 'AppGallery 订阅头');
    const algorithm = readRequiredString(header, ['alg'], 'AppGallery 签名算法');
    if (algorithm !== 'PS256' && algorithm !== 'RS256') {
      throw new CommerceEvidenceError('AppGallery 订阅签名算法不受支持');
    }
    const signature = decodeBase64Url(segments[2], 'AppGallery 订阅签名');
    const signedBytes = Buffer.from(`${segments[0]}.${segments[1]}`, 'utf8');
    const verified = algorithm === 'PS256'
      ? verifySignature('sha256', signedBytes, {
        key: this.iapPublicKey,
        padding: cryptoConstants.RSA_PKCS1_PSS_PADDING,
        saltLength: 32
      }, signature)
      : verifySignature('sha256', signedBytes, {
        key: this.iapPublicKey,
        padding: cryptoConstants.RSA_PKCS1_PADDING
      }, signature);
    if (!verified) {
      throw new CommerceEvidenceError('AppGallery 订阅签名无效');
    }

    // 只有验签通过后才解析和消费业务载荷，避免让未认证字段进入账号与权益判断。
    const claims = decodeJsonSegment(segments[1], 'AppGallery 订阅载荷');
    const accountBinding = readRequiredString(claims,
      ['applicationUserName', 'accountBinding', 'obfuscatedAccountId'], '订阅账号绑定');
    if (accountBinding !== expectedUserId) {
      throw new CommerceEvidenceError('AppGallery 订阅不属于当前登录账号');
    }
    rejectInactiveSubscription(claims);
    return {
      productId: readRequiredString(claims, ['productId'], '订阅商品 ID'),
      orderId: readRequiredString(claims, ['purchaseOrderId', 'orderId'], '订阅订单号'),
      expiresAt: readRequiredTimestamp(claims,
        ['expirationTime', 'expiresAt', 'subscriptionExpirationTime'], '订阅到期时间')
    };
  }

  private async exchangeAuthorizationCode(authorizationCode: string): Promise<string> {
    const form = new URLSearchParams({
      grant_type: 'authorization_code',
      code: authorizationCode,
      client_id: this.config.accountClientId,
      client_secret: this.config.accountClientSecret,
      redirect_uri: this.config.accountRedirectUri
    });
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), PROVIDER_TIMEOUT_MS);
    try {
      const response = await this.fetcher(HUAWEI_ACCOUNT_TOKEN_ENDPOINT, {
        method: 'POST',
        redirect: 'error',
        signal: controller.signal,
        headers: {
          accept: 'application/json',
          'content-type': 'application/x-www-form-urlencoded'
        },
        body: form.toString()
      });
      if (response.status >= 500) {
        await response.body?.cancel();
        throw new CommerceProviderUnavailableError('华为账号服务暂时不可用');
      }
      const body = await readBoundedProviderJson(response, controller.signal, MAX_PROVIDER_RESPONSE_BYTES);
      if (!response.ok) throw new CommerceEvidenceError('华为账号授权码无效或已经使用');
      return readRequiredString(body, ['id_token'], '华为账号 ID Token');
    } catch (error) {
      if (controller.signal.aborted || error instanceof TypeError) {
        throw new CommerceProviderUnavailableError('华为账号服务暂时不可用');
      }
      throw error;
    } finally {
      clearTimeout(timer);
    }
  }
}

function decodeCompactPayload(token: string, label: string): JsonObject {
  const segments = splitCompactToken(token, label);
  return decodeJsonSegment(segments[1], `${label}载荷`);
}

function splitCompactToken(token: string, label: string): [string, string, string] {
  const segments = token.split('.');
  if (segments.length !== 3 || segments.some((segment) => segment.length === 0)) {
    throw new CommerceEvidenceError(`${label}格式无效`);
  }
  return [segments[0]!, segments[1]!, segments[2]!];
}

function decodeJsonSegment(segment: string, label: string): JsonObject {
  const bytes = decodeBase64Url(segment, label);
  if (bytes.byteLength > MAX_PROVIDER_RESPONSE_BYTES) {
    throw new CommerceEvidenceError(`${label}超过安全限制`);
  }
  try {
    return requireJsonObject(JSON.parse(bytes.toString('utf8')), label);
  } catch (error) {
    if (error instanceof Error && error.message.startsWith(label)) throw error;
    throw new CommerceEvidenceError(`${label}不是有效 JSON`);
  }
}

function decodeBase64Url(value: string, label: string): Buffer {
  if (!/^[A-Za-z0-9_-]+$/.test(value)) {
    throw new CommerceEvidenceError(`${label}不是有效 Base64URL`);
  }
  return Buffer.from(value, 'base64url');
}

function requireJsonObject(value: unknown, label: string): JsonObject {
  if (typeof value !== 'object' || value === null || Array.isArray(value)) {
    throw new CommerceEvidenceError(`${label}必须是对象`);
  }
  return value as JsonObject;
}

function readRequiredString(source: JsonObject, keys: string[], label: string): string {
  for (const key of keys) {
    const value = source[key];
    if (typeof value === 'string' && value.trim().length >= 1 && value.trim().length <= 4096 &&
      !/[\u0000-\u001f\u007f]/.test(value)) {
      return value.trim();
    }
  }
  throw new CommerceEvidenceError(`${label}缺失或无效`);
}

function readRequiredTimestamp(source: JsonObject, keys: string[], label: string): string {
  for (const key of keys) {
    const value = source[key];
    const milliseconds = parseTimestamp(value);
    if (milliseconds !== undefined) return new Date(milliseconds).toISOString();
  }
  throw new CommerceEvidenceError(`${label}缺失或无效`);
}

function parseTimestamp(value: unknown): number | undefined {
  if (typeof value === 'number' && Number.isFinite(value)) {
    const milliseconds = value < 100_000_000_000 ? value * 1_000 : value;
    return Number.isFinite(new Date(milliseconds).getTime()) ? milliseconds : undefined;
  }
  if (typeof value !== 'string' || value.trim() === '') return undefined;
  if (/^\d+$/.test(value.trim())) return parseTimestamp(Number(value.trim()));
  const milliseconds = Date.parse(value);
  return Number.isFinite(milliseconds) ? milliseconds : undefined;
}

function validateAudience(value: unknown, expectedClientId: string): void {
  if (value === expectedClientId) return;
  if (Array.isArray(value) && value.every((item) => typeof item === 'string') &&
    value.includes(expectedClientId)) return;
  throw new CommerceEvidenceError('华为账号 ID Token 的受众不匹配');
}

function validateFutureExpiration(value: unknown, label: string): void {
  const milliseconds = parseTimestamp(value);
  if (milliseconds === undefined || milliseconds <= Date.now() - 30_000) {
    throw new CommerceEvidenceError(`${label}已经过期`);
  }
}

function validateOptionalNonce(value: unknown, expectedNonce: string): void {
  if (value !== undefined && value !== expectedNonce) {
    throw new CommerceEvidenceError('华为账号登录 nonce 校验失败');
  }
}

function rejectInactiveSubscription(claims: JsonObject): void {
  const value = claims.subscriptionStatus ?? claims.status;
  if (typeof value !== 'string') {
    throw new CommerceEvidenceError('AppGallery 订阅状态缺失，拒绝发放权益');
  }
  const normalized = value.trim().toLowerCase();
  if (!['active', 'trial', 'grace_period', 'grace-period'].includes(normalized)) {
    throw new CommerceEvidenceError('AppGallery 订阅已经失效');
  }
}
