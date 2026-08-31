import assert from 'node:assert/strict';
import {
  constants as cryptoConstants,
  generateKeyPairSync,
  sign as createSignature
} from 'node:crypto';
import test from 'node:test';
import { HuaweiCommerceVerificationProvider } from '../security/huaweiCommerceVerificationProvider';

const accountClientId = 'lumen-account-client';
const accountUserId = 'huawei-user-production';
const accountNonce = 'login-nonce-production';

test('Huawei production provider exchanges authorization code and verifies account-bound IAP JWS', async () => {
  const { privateKey, publicKey } = generateKeyPairSync('rsa', { modulusLength: 2048 });
  const serverIdToken = createUnsignedJwt({
    aud: accountClientId,
    sub: accountUserId,
    nonce: accountNonce,
    exp: Math.floor(Date.now() / 1_000) + 600
  });
  const fetcher = (async (input: string | URL | Request, init?: RequestInit): Promise<Response> => {
    assert.equal(String(input), 'https://oauth-login.cloud.huawei.com/oauth2/v3/token');
    assert.equal(init?.method, 'POST');
    assert.match(String(init?.body), /grant_type=authorization_code/);
    assert.doesNotMatch(String(init?.body), /huawei-user-production/);
    return new Response(JSON.stringify({ id_token: serverIdToken }), {
      status: 200,
      headers: { 'content-type': 'application/json' }
    });
  }) as typeof fetch;
  const provider = new HuaweiCommerceVerificationProvider({
    accountClientId,
    accountClientSecret: 'account-secret-production',
    accountRedirectUri: 'https://lumen.example/account/callback',
    iapPublicKeyPem: publicKey.export({ type: 'spki', format: 'pem' }).toString()
  }, fetcher);

  const identity = await provider.verifyHuaweiIdentity({
    authorizationCode: 'single-use-authorization-code',
    idToken: createUnsignedJwt({ sub: accountUserId, nonce: accountNonce }),
    openId: accountUserId,
    nonce: accountNonce
  });
  assert.equal(identity.userId, accountUserId);

  const purchaseData = createPs256Jws({
    productId: 'lumen-pro-yearly',
    purchaseOrderId: 'huawei-order-production',
    applicationUserName: accountUserId,
    expirationTime: Date.now() + 365 * 24 * 60 * 60_000,
    subscriptionStatus: 'ACTIVE'
  }, privateKey);
  const purchase = await provider.verifyHarmonyPurchase(purchaseData, accountUserId);
  assert.equal(purchase.productId, 'lumen-pro-yearly');
  assert.equal(purchase.orderId, 'huawei-order-production');
  assert.ok(Date.parse(purchase.expiresAt) > Date.now());

  const missingStatus = createPs256Jws({
    productId: 'lumen-pro-yearly',
    purchaseOrderId: 'huawei-order-without-status',
    applicationUserName: accountUserId,
    expirationTime: Date.now() + 365 * 24 * 60 * 60_000
  }, privateKey);
  await assert.rejects(() => provider.verifyHarmonyPurchase(missingStatus, accountUserId),
    /订阅状态缺失/);

  await assert.rejects(() => provider.verifyHarmonyPurchase(purchaseData, 'other-user'),
    /不属于当前登录账号/);
  const purchaseSegments = purchaseData.split('.');
  const signature = purchaseSegments[2]!;
  const tamperedSignature = `${signature.startsWith('A') ? 'B' : 'A'}${signature.slice(1)}`;
  const tampered = `${purchaseSegments[0]}.${purchaseSegments[1]}.${tamperedSignature}`;
  await assert.rejects(() => provider.verifyHarmonyPurchase(tampered, accountUserId), /签名无效/);
});

function createUnsignedJwt(payload: Record<string, string | number>): string {
  return `${encodeJson({ alg: 'PS256', typ: 'JWT' })}.${encodeJson(payload)}.c2lnbmF0dXJl`;
}

function createPs256Jws(payload: Record<string, string | number>,
  privateKey: import('node:crypto').KeyObject): string {
  const header = encodeJson({ alg: 'PS256', typ: 'JWT' });
  const body = encodeJson(payload);
  const signature = createSignature('sha256', Buffer.from(`${header}.${body}`, 'utf8'), {
    key: privateKey,
    padding: cryptoConstants.RSA_PKCS1_PSS_PADDING,
    saltLength: 32
  });
  return `${header}.${body}.${signature.toString('base64url')}`;
}

function encodeJson(value: Record<string, string | number>): string {
  return Buffer.from(JSON.stringify(value), 'utf8').toString('base64url');
}
