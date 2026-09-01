import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import test from 'node:test';
import { Pool } from 'pg';
import { PostgresBackendRepository } from '../storage/postgresBackendRepository';
import type { AdminAuditRecord } from '../storage/backendStateRepository';

const connectionString = process.env.LUMEN_TEST_POSTGRES_URL;

test('real PostgreSQL serializes first grants, purchase device limits and config publishers',
  { skip: connectionString === undefined ? '设置独立测试库 LUMEN_TEST_POSTGRES_URL 后执行真实并发验证' : false }, async () => {
    assert.ok(connectionString);
    // 每次测试使用独立随机 schema，不清空数据库或其它测试资产。
    const schema = `lumen_test_${randomUUID().replaceAll('-', '')}`;
    const admin = new Pool({ connectionString, max: 1 });
    await admin.query(`CREATE SCHEMA ${schema}`);
    const pool = new Pool({ connectionString, max: 8, options: `-c search_path=${schema}` });
    const repository = new PostgresBackendRepository(pool);
    const now = new Date().toISOString();
    const audit = (action: AdminAuditRecord['action']): AdminAuditRecord => ({
      id: randomUUID(), action, actorId: 'test-admin', targetId: 'test', occurredAt: now, detail: {}
    });
    try {
      await repository.initialize();
      const base = await repository.getRemoteConfig();
      const configResults = await Promise.allSettled([2, 3].map((version) => repository.updateRemoteConfig(
        { ...base, version }, audit('config.update'), base.version)));
      assert.equal(configResults.filter((result) => result.status === 'fulfilled').length, 1);
      const configConflict = configResults.find((result) => result.status === 'rejected');
      assert.ok(configConflict?.status === 'rejected');
      assert.match(String(configConflict.reason), /重新读取/);
      const grants = await Promise.all([1, 2, 3, 4].map(() => repository.upsertEntitlementGrant({
        deviceId: 'one-device', userId: 'one-user', plan: 'education', expiresAt: '2099-01-01T00:00:00.000Z'
      }, now, audit('entitlement.grant'))));
      assert.deepEqual(grants.map((grant) => grant.entitlementVersion).sort(), [1, 2, 3, 4]);
      const purchases = await Promise.allSettled([1, 2, 3, 4].map((index) => repository.upsertVerifiedPurchaseGrant({
        orderId: `order-${index}`, productId: 'pro-yearly', userId: 'purchase-user', deviceId: `purchase-device-${index}`,
        plan: 'pro_yearly', expiresAt: '2099-01-01T00:00:00.000Z', verifiedAt: now
      }, { deviceId: `purchase-device-${index}`, userId: 'purchase-user', plan: 'pro_yearly',
        expiresAt: '2099-01-01T00:00:00.000Z', reason: 'verified' }, now, audit('purchase.verify'))));
      assert.equal(purchases.filter((result) => result.status === 'fulfilled').length, 3);
      const rejectedPurchase = purchases.find((result) => result.status === 'rejected');
      assert.ok(rejectedPurchase?.status === 'rejected');
      assert.match(String(rejectedPurchase.reason), /PURCHASE_DEVICE_LIMIT/);
      assert.equal((await pool.query('SELECT * FROM lumen_verified_purchases')).rows.length, 3,
        'rejected fourth purchase must roll back its order and audit');
      assert.equal((await repository.queryAdminAudit()).length, 8,
        'only one config publication, four grants and three verified purchases append audits');
      await repository.addFeedback({ id: 'feedback_literal', type: 'bug', title: '100% photo_name\\test',
        description: 'literal search', appVersion: '1', deviceType: 'pad', systemVersion: '1', status: 'new',
        createdAt: now, updatedAt: now });
      for (const keyword of ['%', '_', '\\', '100%']) assert.equal((await repository.queryFeedback({ keyword })).length, 1);
      assert.equal((await repository.queryFeedback({ keyword: 'no_match%' })).length, 0);
    } finally {
      await repository.close();
      await admin.query(`DROP SCHEMA ${schema} CASCADE`);
      await admin.end();
    }
  });
