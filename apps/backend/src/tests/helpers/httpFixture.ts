import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import type { BackendEnv } from '../../config/env';
import { createIdentitySessionToken } from '../../security/identity';
import { createLumenServer, type LumenServerOptions } from '../../server';
import { BackendStateRepository } from '../../storage/backendStateRepository';

export const HTTP_TEST_NOW = '2026-08-31T08:00:00.000Z';
export const HTTP_TEST_ADMIN = 'isolated-http-admin-token-longer-than-24';
export const HTTP_TEST_IDENTITY_SECRET = 'isolated-http-identity-secret-longer-than-32';
export const HTTP_TEST_ENTITLEMENT_SECRET = 'isolated-http-entitlement-secret-longer-than-32';
export const adminHeaders = { 'x-admin-token': HTTP_TEST_ADMIN };

/** 每个用例创建独立临时状态；不读取进程 DATABASE_URL，也不连接任何数据库。 */
export async function httpFixture(options: Omit<LumenServerOptions, 'env' | 'clock' | 'logger'> = {}) {
  const directory = await mkdtemp(join(tmpdir(), 'lumen-http-contract-'));
  let now = new Date(HTTP_TEST_NOW);
  const env: BackendEnv = {
    port: 8787, adminToken: HTTP_TEST_ADMIN, identitySigningSecret: HTTP_TEST_IDENTITY_SECRET,
    entitlementSigningSecret: HTTP_TEST_ENTITLEMENT_SECRET,
    dataFile: join(directory, 'state.json'), feedbackAttachmentDir: join(directory, 'attachments')
  };
  let repository = options.repository ?? new BackendStateRepository(env.dataFile, () => now);
  const create = () => createLumenServer({ ...options, repository, env, clock: () => now, logger: false,
    publicRequestLimits: options.publicRequestLimits ?? [] });
  let server = create();
  return {
    directory, env,
    get server() { return server; },
    get repository() { return repository; },
    setTime(value: string) { now = new Date(value); },
    async restart() {
      await server.close();
      repository = options.repository ?? new BackendStateRepository(env.dataFile, () => now);
      server = create();
    },
    async close() { try { await server.close(); } finally { await rm(directory, { recursive: true, force: true }); } }
  };
}

export function identityHeaders(deviceId = 'device-one', userId = 'user-one',
  issuedAt = HTTP_TEST_NOW, expiresAt = '2026-08-31T09:00:00.000Z') {
  return { 'x-device-id': deviceId, authorization: `Bearer ${createIdentitySessionToken({
    deviceId, userId, issuedAt, expiresAt
  }, HTTP_TEST_IDENTITY_SECRET)}` };
}

export const feedbackBody = {
  type: 'bug', title: '导出边界回归', description: '仅测试夹具，不包含用户数据',
  appVersion: '0.1.0', deviceType: 'pad', systemVersion: 'HarmonyOS fixture'
};

export const identityBody = {
  deviceId: 'device-one', authorizationCode: 'authorization-fixture', idToken: 'header.payload.signature',
  openId: 'open-id-fixture', state: 'state-fixture', nonce: 'nonce-fixture'
};
export const purchaseBody = { deviceId: 'device-one', purchaseData: 'header.purchase.signature', source: 'restore' };
