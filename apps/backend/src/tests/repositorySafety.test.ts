import assert from 'node:assert/strict';
import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { newDb } from 'pg-mem';
import type { Pool } from 'pg';
import { BackendStateRepository, createInitialRemoteConfig, type BackendRepository, type AdminAuditRecord } from '../storage/backendStateRepository';
import { PostgresBackendRepository } from '../storage/postgresBackendRepository';
import { createLumenServer } from '../server';

const now = '2026-08-31T00:00:00.000Z';
const audit = (id: string, action: AdminAuditRecord['action'] = 'purchase.verify'): AdminAuditRecord => ({
  id, action, actorId: 'test-admin', targetId: 'test', occurredAt: now, detail: {}
});

test('full local feedback storage refuses a new write instead of losing existing records and attachment references', async () => {
  const directory = await mkdtemp(join(tmpdir(), 'lumen-feedback-capacity-'));
  const path = join(directory, 'state.json');
  const record = { id: 'fb_original', type: 'bug' as const, title: 'original feedback', description: 'keep me',
    appVersion: '1', deviceType: 'pad' as const, systemVersion: '1', status: 'new' as const, createdAt: now, updatedAt: now };
  await writeFile(path, JSON.stringify({ schemaVersion: 1, feedback: Array.from({ length: 5000 }, (_, index) =>
    ({ ...record, id: `fb_original_${index}` })), analyticsEvents: [], remoteConfig: createInitialRemoteConfig(new Date(now)),
    entitlementGrants: [], adminAudit: [] }));
  const repository = new BackendStateRepository(path);
  try {
    await repository.initialize();
    await assert.rejects(repository.addFeedback({ ...record, id: 'fb_new' }), /容量上限/);
    assert.ok(await repository.findFeedback('fb_original_4999'));
    assert.equal(await repository.findFeedback('fb_new'), undefined);
  } finally { await repository.close(); await rm(directory, { recursive: true, force: true }); }
});

for (const engine of ['json', 'postgres'] as const) {
  test(`${engine} rejects stale configuration writes without appending audit or replacing the winner`, async () => {
    await withRepository(engine, async (repository) => {
      const base = await repository.getRemoteConfig();
      await repository.updateRemoteConfig({ ...base, version: 2, watermarkText: 'winner' }, audit('winner', 'config.update'), 1);
      await assert.rejects(repository.updateRemoteConfig({ ...base, version: 9, watermarkText: 'stale' },
        audit('stale', 'config.update'), 1), /重新读取/);
      assert.equal((await repository.getRemoteConfig()).watermarkText, 'winner');
      assert.equal((await repository.queryAdminAudit()).length, 1);
    });
  });

  test(`${engine} expired devices cannot reactivate beyond three active purchase devices`, async () => {
    await withRepository(engine, async (repository) => {
      await repository.upsertEntitlementGrant({ deviceId: 'old-device', userId: 'user-one', plan: 'pro_yearly',
        expiresAt: '2026-08-01T00:00:00.000Z' }, now, audit('expired', 'entitlement.grant'));
      const purchase = { orderId: 'order', productId: 'product', userId: 'user-one', deviceId: 'device-1',
        plan: 'pro_yearly' as const, expiresAt: '2027-08-31T00:00:00.000Z', verifiedAt: now };
      for (let index = 1; index <= 3; index += 1) {
        await repository.upsertVerifiedPurchaseGrant(purchase, { deviceId: `device-${index}`, userId: 'user-one',
          plan: 'pro_yearly', expiresAt: purchase.expiresAt, reason: 'verified' }, now, audit(`grant-${index}`));
      }
      await assert.rejects(repository.upsertVerifiedPurchaseGrant(purchase, { deviceId: 'old-device', userId: 'user-one',
        plan: 'pro_yearly', expiresAt: purchase.expiresAt, reason: 'verified' }, now, audit('reactivate')),
      /PURCHASE_DEVICE_LIMIT/);
      assert.equal((await repository.findEntitlementGrant({ deviceId: 'old-device' }))?.expiresAt,
        '2026-08-01T00:00:00.000Z');
      assert.equal((await repository.queryAdminAudit()).length, 4);
    });
  });
}

test('simultaneous HTTP config publishers receive one success and one real conflict', async () => {
  const directory = await mkdtemp(join(tmpdir(), 'lumen-config-race-'));
  const repository = new BackendStateRepository(join(directory, 'state.json'));
  const read = repository.getRemoteConfig.bind(repository);
  let release: () => void = () => {};
  const bothRead = new Promise<void>((resolve) => { release = resolve; });
  let reads = 0;
  repository.getRemoteConfig = async () => {
    const config = await read();
    reads += 1;
    if (reads === 2) release();
    await bothRead;
    return config;
  };
  const server = createLumenServer({ logger: false, repository, env: {
    port: 8787, adminToken: 'test-admin-token-with-24-characters',
    entitlementSigningSecret: 'test-entitlement-secret-with-more-than-32-characters',
    identitySigningSecret: 'test-identity-secret-with-more-than-32-characters',
    dataFile: join(directory, 'state.json'), feedbackAttachmentDir: join(directory, 'attachments')
  } });
  try {
    const responses = await Promise.all(['one', 'two'].map((watermarkText) => server.inject({
      method: 'POST', url: '/admin/config', headers: { 'x-admin-token': 'test-admin-token-with-24-characters' },
      payload: { version: 2, watermarkText }
    })));
    assert.deepEqual(responses.map((response) => response.statusCode).sort(), [200, 409]);
    assert.equal((await repository.queryAdminAudit()).length, 1);
  } finally { await server.close(); await rm(directory, { recursive: true, force: true }); }
});

test('a failed rollback discards the connection and preserves the original write failure', async () => {
  const original = new Error('write failed');
  const statements: string[] = [];
  const released: boolean[] = [];
  const config = createInitialRemoteConfig(new Date(now));
  const client = {
    async query(statement: string) {
      statements.push(statement);
      if (statement.startsWith('SELECT')) return { rows: [{ record: config }] };
      if (statement.startsWith('UPDATE')) throw original;
      if (statement === 'ROLLBACK') throw new Error('connection lost');
      return { rows: [] };
    },
    release(discard: boolean) { released.push(discard); }
  };
  // 仅替换数据库连接边界，实际执行仓储的事务与失败清理逻辑。
  const repository = new PostgresBackendRepository({ connect: async () => client } as unknown as Pool);
  await assert.rejects(repository.updateRemoteConfig({ ...config, version: config.version + 1 },
    audit('rollback-failed', 'config.update'), config.version), (error) => error === original);
  assert.deepEqual(released, [true]);
  assert.equal(statements.at(-1), 'ROLLBACK');
  assert.equal(statements.includes('COMMIT'), false);
  assert.equal(statements.some((statement) => statement.includes('INSERT INTO lumen_admin_audit')), false);
});

async function withRepository(engine: 'json' | 'postgres', run: (repository: BackendRepository) => Promise<void>) {
  const directory = await mkdtemp(join(tmpdir(), 'lumen-repository-safety-'));
  const database = newDb({ autoCreateForeignKeyIndices: true, noAstCoverageCheck: true });
  const adapter = database.adapters.createPg();
  const repository: BackendRepository = engine === 'json' ? new BackendStateRepository(join(directory, 'state.json'))
    : new PostgresBackendRepository(new adapter.Pool() as unknown as Pool);
  try { await repository.initialize(); await run(repository); }
  finally { await repository.close(); await rm(directory, { recursive: true, force: true }); }
}
