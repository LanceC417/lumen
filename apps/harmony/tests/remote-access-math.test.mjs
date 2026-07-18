import assert from 'node:assert/strict';
import {
  canAddLayer,
  canCreateProject,
  canExport,
  canRunFullWorkflow,
  canUseAdvancedAdjustments,
  canUseMaskTools,
  effectiveNow,
  normalizeEntitlementToken,
  normalizeRemoteConfig,
  projectRemoteAccessPresentation
} from '../entry/src/main/ets/services/backend/RemoteAccessMath.ts';
import test, { describe } from 'node:test';

describe('remote access math', () => {
test('remote access math 模块行为保持稳定', () => {
  const now = Date.parse('2026-07-15T12:00:00.000Z');
  const config = normalizeRemoteConfig({
    version: 7,
    updatedAt: '2026-07-15T11:59:00.000Z',
    featureFlags: {
      enableAdvancedAdjustments: true,
      enableMaskTools: true,
      enableLocalExport: true,
      enableCloudSync: false,
      enableAiEngine: false,
      enableAiAgent: false
    },
    planLimits: {
      freeMaxProjects: 3,
      freeMaxLayers: 5,
      freeMaxExportLongEdge: 3000
    },
    watermarkText: 'Lumen'
  });
  assert.ok(config);
  assert.deepEqual(config.commerce, { monthlyProductId: '', yearlyProductId: '' },
    '旧版配置缺少商业字段时应平滑迁移');
  assert.equal(normalizeRemoteConfig({ version: 1, featureFlags: {} }), undefined);

  const freeToken = normalizeEntitlementToken({
    deviceId: 'device-install-1',
    anonymousDeviceId: 'anonymous-install-1',
    plan: 'free',
    features: ['basic_edit', 'raw_preview', 'jpeg_export'],
    limits: { maxProjects: 3, maxLayers: 5, maxExportLongEdge: 3000 },
    issuedAt: '2026-07-15T11:00:00.000Z',
    expiresAt: '2026-07-16T11:00:00.000Z',
    entitlementVersion: 2,
    riskState: 'normal',
    signature: 'a'.repeat(43)
  }, 'device-install-1');
  assert.ok(freeToken);

  assert.equal(normalizeEntitlementToken({
    ...freeToken,
    plan: 'pro_yearly',
    features: ['pro_adjust'],
    userId: undefined
  }, 'device-install-1'), undefined, 'anonymous Pro must never be accepted');

  const unmanaged = {
    deviceId: 'device-install-1',
    configured: false,
    status: 'unconfigured',
    configSource: 'none',
    entitlementSource: 'none',
    configReceivedAt: '',
    entitlementReceivedAt: '',
    lastRefreshAt: '',
    latestObservedAt: '2026-07-15T12:00:00.000Z',
    message: ''
  };
  assert.equal(canUseMaskTools(unmanaged, now).allowed, false,
    '图层蒙版属于 Pro，缺少服务端权益时必须失败关闭');
  assert.equal(canRunFullWorkflow(unmanaged, now).allowed, false,
    '未连接服务不能把 Pro 工作流误判为免费解锁');
  assert.equal(canCreateProject(unmanaged, 2, now).allowed, true);
  assert.equal(canCreateProject(unmanaged, 3, now).allowed, false);
  assert.equal(canAddLayer(unmanaged, 4, now).allowed, true);
  assert.equal(canAddLayer(unmanaged, 5, now).allowed, false);
  assert.equal(canExport(unmanaged, { format: 'JPEG', width: 3000, height: 2000 }, now).allowed, true);
  assert.equal(canExport(unmanaged, { format: 'PNG', width: 1200, height: 800 }, now).allowed, false);

  const free = { ...unmanaged, configured: true, status: 'online', config, entitlement: freeToken };
  assert.equal(canUseMaskTools(free, now).allowed, false);
  assert.equal(canRunFullWorkflow(free, now).allowed, false);
  assert.equal(canExport(free, { format: 'JPEG', width: 3000, height: 2000 }, now).allowed, true);
  assert.equal(canExport(free, { format: 'JPEG', width: 3001, height: 2000 }, now).allowed, false);
  assert.equal(canExport(free, { format: 'PNG', width: 1200, height: 800 }, now).allowed, false);
  assert.equal(canCreateProject(free, 2, now).allowed, true);
  assert.equal(canCreateProject(free, 3, now).allowed, false);
  assert.equal(canAddLayer(free, 4, now).allowed, true);
  assert.equal(canAddLayer(free, 5, now).allowed, false);

  const proToken = normalizeEntitlementToken({
    deviceId: 'device-install-1',
    userId: 'user-account-1',
    plan: 'pro_yearly',
    features: ['basic_edit', 'raw_preview', 'jpeg_export', 'pro_adjust', 'pro_layer', 'pro_export'],
    limits: { maxProjects: 999, maxLayers: 200, maxExportLongEdge: 9600 },
    issuedAt: '2026-07-15T11:00:00.000Z',
    expiresAt: '2026-07-16T11:00:00.000Z',
    entitlementVersion: 8,
    riskState: 'normal',
    signature: 'b'.repeat(43)
  }, 'device-install-1');
  assert.ok(proToken);
  const pro = { ...free, entitlement: proToken };
  assert.equal(canUseAdvancedAdjustments(pro, now).allowed, true);
  assert.equal(canUseMaskTools(pro, now).allowed, true);
  assert.equal(canRunFullWorkflow(pro, now).allowed, true);
  assert.equal(canExport(pro, { format: 'TIFF', width: 9000, height: 6000 }, now).allowed, true);

  const disabledConfig = {
    ...config,
    featureFlags: { ...config.featureFlags, enableAdvancedAdjustments: false }
  };
  assert.equal(canUseAdvancedAdjustments({ ...pro, config: disabledConfig }, now).allowed, false,
    'an explicit remote kill switch overrides Pro');

  const expired = { ...pro, latestObservedAt: '2026-07-17T12:00:00.000Z' };
  assert.equal(effectiveNow(expired, now), Date.parse(expired.latestObservedAt));
  assert.equal(canRunFullWorkflow(expired, now).allowed, false, 'clock rollback cannot extend offline Pro');

  const presentation = projectRemoteAccessPresentation({
    ...expired,
    status: 'offline',
    configSource: 'cache',
    entitlementSource: 'cache',
    lastRefreshAt: '2026-07-15T12:00:00.000Z',
    message: '离线使用缓存'
  }, '', now);
  assert.equal(presentation.statusLabel, '离线 · 使用上次同步结果');
  assert.equal(presentation.sourceLabel, '上次同步缓存');
  assert.match(presentation.planLabel, /需要刷新$/);
  assert.match(presentation.timestampLabel, /^2026-07-15 /);
  assert.equal(presentation.detailMessage, '离线使用缓存');
});
});
