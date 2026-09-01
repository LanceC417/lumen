import assert from 'node:assert/strict';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { Writable } from 'node:stream';
import test from 'node:test';
import { createLumenServer } from '../server';

test('actual server request and failure logs exclude query, credentials and internal error details', async () => {
  const directory = await mkdtemp(join(tmpdir(), 'lumen-log-privacy-'));
  const output: string[] = [];
  const logStream = new Writable({ write(chunk, _encoding, callback) { output.push(String(chunk)); callback(); } });
  const server = createLumenServer({ env: {
    port: 8787, adminToken: 'admin-test-token-which-must-not-be-logged',
    entitlementSigningSecret: 'entitlement-test-secret-more-than-thirty-two-characters',
    identitySigningSecret: 'identity-test-secret-more-than-thirty-two-characters',
    dataFile: join(directory, 'state.json'), feedbackAttachmentDir: join(directory, 'attachments')
  }, logStream, commerceProvider: {
    async verifyHuaweiIdentity() { throw new Error('database-private-commerce-secret'); },
    async verifyHarmonyPurchase() { throw new Error('database-private-commerce-secret'); }
  } });
  server.get('/test-failure/:id', async () => { throw new Error('database private credential /private/user-photo.jpg'); });
  try {
    const failure = await server.inject({ url: '/test-failure/private-device?contact=private@example.test',
      headers: { 'x-admin-token': 'admin-test-token-which-must-not-be-logged', authorization: 'Bearer private-token' } });
    assert.equal(failure.statusCode, 500);
    assert.deepEqual(Object.keys(failure.json()).sort(), ['error', 'requestId']);
    const invalid = await server.inject({ method: 'POST', url: '/feedback',
      headers: { 'content-type': 'application/json' }, payload: '{private-body-secret' });
    assert.equal(invalid.statusCode, 400);
    const missing = await server.inject('/unknown/private-name?token=private-token');
    assert.equal(missing.statusCode, 404);
    const commerce = await server.inject({ method: 'POST', url: '/auth/huawei/exchange', payload: {
      deviceId: 'device-one', authorizationCode: 'code-one', idToken: 'one.two.three', openId: 'open-one',
      nonce: 'nonce-one', state: 'state-one'
    } });
    assert.equal(commerce.statusCode, 500);
    const visible = output.join('') + failure.body + invalid.body + commerce.body;
    for (const secret of ['private-device', 'private@example.test', 'private-token', 'private-body-secret',
      'private-name', '/private/user-photo.jpg', 'admin-test-token-which-must-not-be-logged', 'database-private-commerce-secret']) {
      assert.equal(visible.includes(secret), false, `private field leaked: ${secret}`);
    }
    assert.ok(output.some((line) => line.includes('API request failed')));
  } finally { await server.close(); await rm(directory, { recursive: true, force: true }); }
});
