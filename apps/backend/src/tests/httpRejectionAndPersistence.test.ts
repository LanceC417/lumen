import assert from 'node:assert/strict';
import { readFile, readdir } from 'node:fs/promises';
import test from 'node:test';
import type { FeedbackRecord, RemoteConfig } from '@lumen/shared';
import { adminHeaders, feedbackBody, httpFixture, identityHeaders, HTTP_TEST_ADMIN,
  HTTP_TEST_NOW } from './helpers/httpFixture';

test('every protected HTTP route rejects missing and incorrect credentials before reading or changing state', async () => {
  const f = await httpFixture();
  try {
    const routes = [
      ['GET', '/feedback'], ['GET', '/admin/feedback'], ['PATCH', '/admin/feedback/fb_absent'],
      ['GET', '/admin/feedback/fb_absent/attachments/att_absent'],
      ['DELETE', '/admin/feedback/fb_absent/attachments/att_absent'],
      ['GET', '/admin/dashboard'], ['GET', '/admin/events'], ['GET', '/admin/events/failures'],
      ['GET', '/admin/audit'], ['POST', '/admin/config'],
      ['POST', '/admin/entitlements/grant'], ['POST', '/admin/entitlements/inspect']
    ] as const;
    for (const [method, url] of routes) {
      for (const headers of [{}, { 'x-admin-token': 'incorrect' },
        { 'x-admin-token': `${HTTP_TEST_ADMIN}x` }]) {
        const result = await f.server.inject({ method, url, headers });
        assert.equal(result.statusCode, 401, `${method} ${url}`);
        assert.deepEqual(result.json(), { error: '管理员鉴权失败' });
      }
    }
    assert.deepEqual(await f.repository.queryAdminAudit(), []);
    assert.deepEqual(await f.repository.queryFeedback(), []);
    assert.equal((await f.repository.getRemoteConfig()).version, 1);
  } finally { await f.close(); }
});

test('feedback HTTP validation failures do not create records and status/note updates survive process restart', async () => {
  const f = await httpFixture();
  try {
    for (const change of [{ type: 'unknown' }, { title: ' ' }, { title: 'x'.repeat(121) },
      { description: 'x'.repeat(10_001) }, { deviceType: 'desktop' }, { includeDiagnosticLog: 'true' },
      { includeScreenshotHint: 1 }, { contact: 'x'.repeat(321) }]) {
      const response = await f.server.inject({ method: 'POST', url: '/feedback', payload: { ...feedbackBody, ...change } });
      assert.equal(response.statusCode, 400, JSON.stringify(change).slice(0, 100));
    }
    assert.deepEqual(await f.repository.queryFeedback(), []);
    const created = await f.server.inject({ method: 'POST', url: '/feedback', payload: {
      ...feedbackBody, title: '  RAW resume  ', contact: '  example@example.invalid  '
    } });
    const id: string = created.json().feedbackId;
    assert.equal(created.statusCode, 201);
    for (const payload of [{}, { status: 'bogus' }, { note: 'x'.repeat(4001) }, { handledBy: [] }]) {
      assert.equal((await f.server.inject({ method: 'PATCH', url: `/admin/feedback/${id}`,
        headers: adminHeaders, payload })).statusCode, 400);
    }
    assert.equal((await f.server.inject({ method: 'PATCH', url: '/admin/feedback/fb_missing',
      headers: adminHeaders, payload: { status: 'viewed' } })).statusCode, 404);
    assert.deepEqual(await f.repository.queryAdminAudit(), []);
    f.setTime('2026-08-31T08:01:00.000Z');
    assert.equal((await f.server.inject({ method: 'PATCH', url: `/admin/feedback/${id}`, headers: adminHeaders,
      payload: { status: 'needMoreInfo', note: '  private diagnosis  ', handledBy: '  test-operator  ' } })).statusCode, 200);
    await f.restart();
    const filtered = await f.server.inject({ url: '/admin/feedback?status=needMoreInfo&type=bug&keyword=raw&limit=1',
      headers: adminHeaders });
    const items = filtered.json<{ items: FeedbackRecord[] }>().items;
    assert.equal(items.length, 1);
    assert.equal(items[0]?.id, id);
    assert.equal(items[0]?.note, 'private diagnosis');
    assert.equal(items[0]?.handledBy, 'test-operator');
    assert.equal(items[0]?.contact, 'example@example.invalid');
    assert.equal(items[0]?.updatedAt, '2026-08-31T08:01:00.000Z');
    const audit = await f.repository.queryAdminAudit();
    assert.equal(audit.length, 1);
    assert.equal(audit[0]?.detail.noteChanged, true);
    assert.doesNotMatch(JSON.stringify(audit), /private diagnosis|example@example/);
    for (const query of ['status=bogus', 'type=bogus', 'limit=0', 'limit=201', 'limit=1.5',
      'status=new&status=closed', `keyword=${'x'.repeat(201)}`]) {
      assert.equal((await f.server.inject({ url: `/admin/feedback?${query}`, headers: adminHeaders })).statusCode, 400);
    }
  } finally { await f.close(); }
});

test('failed feedback persistence cleans uploaded files and never reports created; retry creates only one record', async (context) => {
  const f = await httpFixture();
  try {
    await f.server.ready();
    const diagnostic = Buffer.from('Synthetic diagnostic fixture only', 'utf8');
    const body = { ...feedbackBody, attachments: [{ clientAttachmentId: 'client-diagnostic', kind: 'diagnostic',
      fileName: 'diagnostic.txt', mediaType: 'text/plain', byteLength: diagnostic.length,
      dataBase64: diagnostic.toString('base64') }] };
    const failure = context.mock.method(f.repository, 'addFeedback', async () => {
      throw new Error('private persistence failure /business/secret.json');
    });
    const response = await f.server.inject({ method: 'POST', url: '/feedback', payload: body });
    assert.equal(response.statusCode, 500);
    assert.doesNotMatch(response.body, /business|secret|persistence failure/);
    assert.equal(response.json().feedbackId, undefined);
    assert.deepEqual(await readdir(f.env.feedbackAttachmentDir), []);
    assert.deepEqual(await f.repository.queryFeedback(), []);
    failure.mock.restore();
    assert.equal((await f.server.inject({ method: 'POST', url: '/feedback', payload: body })).statusCode, 201);
    await f.restart();
    assert.equal((await f.repository.queryFeedback()).length, 1);
    const state = await readFile(f.env.dataFile, 'utf8');
    assert.doesNotMatch(state, /dataBase64|Synthetic diagnostic fixture only/);
  } finally { await f.close(); }
});

test('failed analytics persistence returns failure rather than accepted and does not poison the next valid request', async (context) => {
  const f = await httpFixture();
  try {
    await f.server.ready();
    const body = { name: 'app_open', anonymousDeviceId: 'anonymous-fixture', appVersion: '0.1.0',
      deviceType: 'pad', occurredAt: HTTP_TEST_NOW };
    const failure = context.mock.method(f.repository, 'addAnalyticsEvent', async () => { throw new Error('storage-failed'); });
    const rejected = await f.server.inject({ method: 'POST', url: '/events', payload: body });
    assert.equal(rejected.statusCode, 500);
    assert.equal(rejected.json().accepted, undefined);
    failure.mock.restore();
    assert.equal((await f.server.inject({ method: 'POST', url: '/events', payload: body })).statusCode, 202);
    await f.restart();
    const events = (await f.server.inject({ url: '/admin/events', headers: adminHeaders })).json();
    assert.equal(events.matchedCount, 1);
  } finally { await f.close(); }
});

test('HTTP identity expiry, signature, device and refresh-body checks cannot expose another account entitlement', async () => {
  const f = await httpFixture();
  try {
    assert.equal((await f.server.inject({ method: 'POST', url: '/admin/entitlements/grant', headers: adminHeaders,
      payload: { deviceId: 'device-one', userId: 'user-one', plan: 'pro_yearly', reason: 'test compensation',
        expiresAt: '2026-09-01T00:00:00.000Z' } })).statusCode, 200);
    for (const headers of [{ 'x-device-id': 'device-one' }, identityHeaders('device-one', 'user-other')]) {
      const response = await f.server.inject({ url: '/entitlements/current', headers });
      assert.equal(response.statusCode, 200);
      assert.equal(response.json().plan, 'free');
      assert.notEqual(response.json().userId, 'user-one');
    }
    const badSignature = { ...identityHeaders(), authorization: `${identityHeaders().authorization}x` };
    for (const [headers, expected] of [
      [{ ...identityHeaders(), 'x-device-id': 'device-two' }, 403], [badSignature, 401],
      [identityHeaders('device-one', 'user-one', '2026-08-31T07:00:00.000Z', HTTP_TEST_NOW), 401],
      [identityHeaders('device-one', 'user-one', '2026-08-31T08:06:00.000Z', '2026-08-31T09:06:00.000Z'), 401]
    ] as const) {
      const response = await f.server.inject({ url: '/entitlements/current', headers });
      assert.equal(response.statusCode, expected);
      assert.equal(response.json().plan, undefined);
    }
    for (const [change, status] of [[{ deviceId: 'device-two' }, 403], [{ userId: 'user-other' }, 401]] as const) {
      const response = await f.server.inject({ method: 'POST', url: '/entitlements/refresh', headers: identityHeaders(),
        payload: { ...{ deviceId: 'device-one', appVersion: '0.1.0' }, ...change } });
      assert.equal(response.statusCode, status);
    }
    assert.equal((await f.repository.queryAdminAudit()).length, 1);
  } finally { await f.close(); }
});

test('invalid config and entitlement grants leave original state and audit untouched', async () => {
  const f = await httpFixture();
  try {
    const before = (await f.server.inject({ url: '/config' })).json<RemoteConfig>();
    for (const payload of [{}, { unsupported: true }, { version: 1.5 }, { version: Number.MAX_SAFE_INTEGER + 1 },
      { featureFlags: { enableLocalExport: 'true' } }, { featureFlags: { unknownFlag: true } },
      { planLimits: { freeMaxLayers: -1 } }, { planLimits: { freeMaxProjects: 100_001 } },
      { commerce: { unknown: 'product' } }, { watermarkText: 'x'.repeat(101) }]) {
      assert.equal((await f.server.inject({ method: 'POST', url: '/admin/config', headers: adminHeaders, payload })).statusCode, 400);
    }
    for (const change of [{ deviceId: 'x' }, { plan: 'admin' }, { reason: 'x' },
      { userId: null }, { expiresAt: HTTP_TEST_NOW }, { expiresAt: '2026-10-01T08:00:00.000Z' }]) {
      assert.equal((await f.server.inject({ method: 'POST', url: '/admin/entitlements/grant', headers: adminHeaders,
        payload: { deviceId: 'device-one', userId: 'user-one', plan: 'pro_monthly', reason: 'test-only',
          expiresAt: '2026-09-01T08:00:00.000Z', ...change } })).statusCode, 400);
    }
    assert.deepEqual((await f.server.inject({ url: '/config' })).json(), before);
    assert.deepEqual(await f.repository.queryAdminAudit(), []);
    assert.equal(await f.repository.findEntitlementGrant({ deviceId: 'device-one' }), undefined);
    await f.restart();
    assert.deepEqual((await f.server.inject({ url: '/config' })).json(), before);
  } finally { await f.close(); }
});

test('framework parse and body-limit failures retain security headers and exclude submitted body fragments', async () => {
  const f = await httpFixture();
  try {
    for (const [payload, expected] of [['{"private-contact":"secret@example.invalid",', 400],
      [JSON.stringify({ privatePayload: 'x'.repeat(260 * 1024) }), 413]] as const) {
      const response = await f.server.inject({ method: 'POST', url: '/events',
        headers: { 'content-type': 'application/json' }, payload });
      assert.equal(response.statusCode, expected);
      assert.doesNotMatch(response.body, /private-contact|secret@example|privatePayload/);
      assert.equal(response.headers['cache-control'], 'no-store');
      assert.equal(response.headers['x-content-type-options'], 'nosniff');
      assert.equal(response.headers['x-frame-options'], 'DENY');
      assert.match(response.json().requestId, /^req-/);
    }
    assert.equal((await f.server.inject({ url: '/not-a-route?secret=private' })).statusCode, 404);
  } finally { await f.close(); }
});
