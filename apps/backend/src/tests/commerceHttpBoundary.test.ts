import assert from 'node:assert/strict';
import test from 'node:test';
import type { SignedEntitlementToken } from '@lumen/shared';
import { CommerceEvidenceError, CommerceProviderUnavailableError,
  type CommerceVerificationProvider } from '../security/commerceVerification';
import { verifyEntitlementTokenSignature } from '../security/entitlementSigner';
import { adminHeaders, httpFixture, identityBody, identityHeaders, purchaseBody,
  HTTP_TEST_ENTITLEMENT_SECRET } from './helpers/httpFixture';

test('commerce HTTP rejects malformed evidence and unauthenticated device changes before provider calls', async () => {
  let identityCalls = 0, purchaseCalls = 0;
  const provider: CommerceVerificationProvider = {
    async verifyHuaweiIdentity() { identityCalls++; return { userId: 'user-one' }; },
    async verifyHarmonyPurchase() { purchaseCalls++; return {
      productId: 'lumen.yearly', orderId: 'order-one', expiresAt: '2027-08-31T00:00:00.000Z'
    }; }
  };
  const f = await httpFixture({ commerceProvider: provider });
  try {
    for (const change of [{ deviceId: '' }, { authorizationCode: '' }, { idToken: 'not-jwt' },
      { nonce: 'bad\nnonce' }, { state: null }, { openId: [] }]) {
      const response = await f.server.inject({ method: 'POST', url: '/auth/huawei/exchange',
        payload: { ...identityBody, ...change } });
      assert.equal(response.statusCode, 400, JSON.stringify(change));
    }
    for (const change of [{ purchaseData: 'not-jwt' }, { source: 'client-grant' }, { deviceId: null }]) {
      const response = await f.server.inject({ method: 'POST', url: '/billing/harmony/verify',
        headers: identityHeaders(), payload: { ...purchaseBody, ...change } });
      assert.equal(response.statusCode, 400);
    }
    for (const [headers, status] of [[{}, 400], [{ 'x-device-id': 'device-one' }, 401],
      [{ ...identityHeaders(), 'x-device-id': 'device-two' }, 403]] as const) {
      const response = await f.server.inject({ method: 'POST', url: '/billing/harmony/verify',
        headers, payload: purchaseBody });
      assert.equal(response.statusCode, status);
    }
    assert.deepEqual([identityCalls, purchaseCalls], [0, 0]);
    assert.deepEqual((await f.server.inject({ url: '/admin/audit', headers: adminHeaders })).json().items, []);
  } finally { await f.close(); }
});

test('commerce HTTP maps known provider failures and redacts unexpected errors without issuing grants', async () => {
  for (const [failure, status] of [
    [new CommerceProviderUnavailableError('Provider unavailable'), 503],
    [new CommerceEvidenceError('Invalid signed evidence'), 401],
    [new Error('private provider credential /private/server.key'), 500]
  ] as const) {
    const f = await httpFixture({ commerceProvider: {
      async verifyHuaweiIdentity() { throw failure; }, async verifyHarmonyPurchase() { throw failure; }
    } });
    try {
      for (const route of ['/auth/huawei/exchange', '/billing/harmony/verify']) {
        const response = await f.server.inject({ method: 'POST', url: route, headers: identityHeaders(),
          payload: route.includes('/auth/') ? identityBody : purchaseBody });
        assert.equal(response.statusCode, status);
        assert.equal(response.json().accessToken, undefined);
        assert.equal(response.json().entitlement, undefined);
        assert.doesNotMatch(response.body, /server\.key|private provider credential/);
      }
      assert.deepEqual((await f.server.inject({ url: '/admin/audit', headers: adminHeaders })).json().items, []);
    } finally { await f.close(); }
  }
});

test('unconfigured default commerce provider fails closed for valid exchange and purchase requests', async () => {
  const f = await httpFixture();
  try {
    for (const [url, payload] of [['/auth/huawei/exchange', identityBody], ['/billing/harmony/verify', purchaseBody]] as const) {
      const response = await f.server.inject({ method: 'POST', url, headers: identityHeaders(), payload });
      assert.equal(response.statusCode, 503);
      assert.match(response.json().error, /尚未配置/);
    }
  } finally { await f.close(); }
});

test('commerce catalog cannot publish identical monthly and yearly products, including a partial update', async () => {
  const f = await httpFixture();
  try {
    const publish = (commerce: object) => f.server.inject({ method: 'POST', url: '/admin/config',
      headers: adminHeaders, payload: { commerce } });
    // 管理页已经拒绝相同商品；HTTP 同样必须拒绝，否则年订阅会被路由优先识别为月订阅。
    assert.equal((await publish({ monthlyProductId: 'lumen.same', yearlyProductId: 'lumen.same' })).statusCode, 400);
    assert.equal((await publish({ monthlyProductId: 'lumen.same', yearlyProductId: ' lumen.same ' })).statusCode, 400);
    assert.equal((await f.server.inject({ url: '/config' })).json().version, 1);
    assert.equal((await publish({ monthlyProductId: 'lumen.monthly', yearlyProductId: 'lumen.yearly' })).statusCode, 200);
    assert.equal((await publish({ yearlyProductId: 'lumen.monthly' })).statusCode, 400);
    assert.equal((await publish({ yearlyProductId: ' lumen.monthly ' })).statusCode, 400);
    const config = (await f.server.inject({ url: '/config' })).json();
    assert.equal(config.version, 2);
    assert.equal(config.commerce.yearlyProductId, 'lumen.yearly');
    assert.equal((await f.server.inject({ url: '/admin/audit', headers: adminHeaders })).json().items.length, 1);
  } finally { await f.close(); }
});

test('verified purchase must match enabled catalog and future expiry before any entitlement is stored', async () => {
  let purchase = { productId: 'lumen.yearly', orderId: 'order-one', expiresAt: '2026-08-31T08:30:00.000Z' };
  const f = await httpFixture({ commerceProvider: {
    async verifyHuaweiIdentity() { return { userId: 'user-one' }; },
    async verifyHarmonyPurchase(_data, user) { assert.equal(user, 'user-one'); return purchase; }
  } });
  try {
    const verify = () => f.server.inject({ method: 'POST', url: '/billing/harmony/verify',
      headers: identityHeaders(), payload: purchaseBody });
    assert.equal((await verify()).statusCode, 503, 'no catalog is not an active subscription');
    assert.equal((await f.server.inject({ method: 'POST', url: '/admin/config', headers: adminHeaders,
      payload: { commerce: { yearlyProductId: 'lumen.other' } } })).statusCode, 200);
    assert.equal((await verify()).statusCode, 403, 'a different catalog product cannot grant access');
    purchase = { ...purchase, productId: 'lumen.other', expiresAt: '2026-08-31T08:00:00.000Z' };
    assert.equal((await verify()).statusCode, 502, 'expiry equal to now is already expired');
    assert.equal((await f.server.inject({ method: 'POST', url: '/admin/entitlements/inspect',
      headers: adminHeaders, payload: { deviceId: 'device-one' } })).statusCode, 404);
    purchase = { ...purchase, expiresAt: '2026-08-31T08:30:00.000Z' };
    const response = await verify();
    assert.equal(response.statusCode, 200);
    const token = response.json<{ entitlement: SignedEntitlementToken }>().entitlement;
    assert.equal(token.plan, 'pro_yearly');
    assert.equal(token.expiresAt, purchase.expiresAt, 'token cannot outlive the actual subscription');
    assert.equal(verifyEntitlementTokenSignature(token, HTTP_TEST_ENTITLEMENT_SECRET), true);
    await f.restart();
    const restored = await f.server.inject({ url: '/entitlements/current', headers: identityHeaders() });
    assert.equal(restored.json().plan, 'pro_yearly');
    f.setTime(purchase.expiresAt);
    assert.equal((await f.server.inject({ url: '/entitlements/current', headers: identityHeaders() })).json().plan, 'free');
  } finally { await f.close(); }
});

for (const yearlyProductId of ['lumen.same', ' lumen.same ']) {
test(`legacy conflicting catalog (${JSON.stringify(yearlyProductId)}) fails closed without recording a purchase`, async () => {
  const f = await httpFixture({ commerceProvider: {
    async verifyHuaweiIdentity() { return { userId: 'user-one' }; },
    async verifyHarmonyPurchase() { return { productId: 'lumen.same', orderId: 'legacy-order',
      expiresAt: '2027-08-31T08:00:00.000Z' }; }
  } });
  try {
    const current = await f.repository.getRemoteConfig();
    // 模拟旧版已经持久化的冲突，不经新路由；不能让一次恢复购买按月付优先级误授权益。
    await f.repository.updateRemoteConfig({ ...current, version: current.version + 1,
      commerce: { monthlyProductId: 'lumen.same', yearlyProductId } }, {
      id: 'fixture-legacy-config', actorId: 'fixture', action: 'config.update',
      targetId: 'legacy-config', occurredAt: current.updatedAt, detail: {}
    }, current.version);
    const response = await f.server.inject({ method: 'POST', url: '/billing/harmony/verify',
      headers: identityHeaders(), payload: purchaseBody });
    assert.equal(response.statusCode, 503);
    assert.equal(response.json().entitlement, undefined);
    assert.equal((await f.server.inject({ url: '/admin/audit', headers: adminHeaders })).json().items.length, 1);
    assert.equal((await f.server.inject({ method: 'POST', url: '/admin/entitlements/inspect',
      headers: adminHeaders, payload: { deviceId: 'device-one' } })).statusCode, 404);
  } finally { await f.close(); }
});
}

test('catalog normalizes surrounding whitespace, rejects invalid identifiers, and allows explicitly disabling products', async () => {
  const f = await httpFixture();
  try {
    const publish = (commerce: object) => f.server.inject({ method: 'POST', url: '/admin/config',
      headers: adminHeaders, payload: { commerce } });
    for (const id of ['ab', 'a/b', '商品编号', 'lumen\nproduct', 'x'.repeat(161)]) {
      assert.equal((await publish({ monthlyProductId: id })).statusCode, 400);
    }
    assert.equal((await f.repository.queryAdminAudit()).length, 0);
    assert.equal((await publish({ monthlyProductId: ' lumen.monthly ', yearlyProductId: 'lumen.yearly' })).statusCode, 200);
    assert.equal((await f.repository.getRemoteConfig()).commerce?.monthlyProductId, 'lumen.monthly');
    assert.equal((await publish({ monthlyProductId: '', yearlyProductId: '' })).statusCode, 200);
    assert.deepEqual((await f.repository.getRemoteConfig()).commerce, { monthlyProductId: '', yearlyProductId: '' });
  } finally { await f.close(); }
});
