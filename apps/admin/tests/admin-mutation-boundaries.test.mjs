import assert from 'node:assert/strict';
import { describe, it } from 'node:test';
import { ApiError } from '../src/api.ts';
import { appControllerHarness, readyController, configFixture, loadConfig, inspectionFixture } from './helpers/appControllerHarness.mjs';

describe('production administrator controller mutation boundaries', () => {
  it('an expired ready session clears protected state and rejects a late response from another section', async () => {
    const h = await readyController();
    const draft = h.render();
    draft.setFeedback([{ id: 'private-feedback' }]);
    draft.setAuditRecords([{ id: 'private-audit' }]);
    draft.setEntitlementInspection(inspectionFixture());
    draft.setFeedbackNoteDraft({ privateFeedback: 'private-note' });
    draft.setPendingGrant({ request: { deviceId: 'private-device' } });
    draft.setPendingConfigPublish({ update: { version: 8 } });
    const pendingEvents = h.render().loadEvents();
    const events = h.requests.at(-1);
    const pendingFeedback = h.render().loadFeedback();
    h.requests.at(-1).reject(new ApiError(401, 'expired'));
    await pendingFeedback;
    assert.equal(events.init.signal.aborted, true);
    events.resolve({ items: [{ id: 'private-late-event' }], matchedCount: 1 });
    await pendingEvents;
    const state = h.render().state;
    assert.equal(state.sessionState, 'invalid');
    for (const key of ['summary', 'eventRecords', 'feedback', 'auditRecords', 'entitlementInspection', 'pendingGrant', 'pendingConfigPublish']) {
      assert.equal(state[key], null, key);
    }
    assert.equal(Object.keys(state.feedbackNoteDraft).length, 0);
    assert.equal(state.eventsLoading, false);
    assert.equal(state.feedbackLoading, false);
    const requestCount = h.requests.length;
    await h.render().confirmGrant();
    await h.render().loadAudit();
    assert.equal(h.requests.length, requestCount);
  });

  it('feedback edits send only normalized mutable fields and refresh all affected sections after success', async () => {
    const h = await readyController();
    const item = { id: 'feedback/with?reserved', status: 'new', contact: 'private-contact', description: 'not-in-patch' };
    h.render().setFeedbackStatusDraft({ [item.id]: 'fixed' });
    h.render().setFeedbackNoteDraft({ [item.id]: '  verified fix  ' });
    h.render().setFeedbackOwnerDraft({ [item.id]: '  operator-one  ' });
    const pending = h.render().updateFeedback(item);
    const update = h.requests.at(-1);
    assert.equal(update.url, '/admin/feedback/feedback%2Fwith%3Freserved');
    assert.equal(update.init.method, 'PATCH');
    assert.equal(update.init.headers['content-type'], 'application/json');
    assert.equal(update.init.headers['x-admin-token'], 'test-admin-secret-not-persisted');
    assert.deepEqual(JSON.parse(update.init.body), { status: 'fixed', note: 'verified fix', handledBy: 'operator-one' });
    const before = h.requests.length;
    update.resolve({ message: '更新成功' });
    await Promise.resolve();
    assert.deepEqual(h.requests.slice(before).map((request) => request.url.split('?')[0]).sort(),
      ['/admin/audit', '/admin/dashboard', '/admin/feedback']);
    for (const request of h.requests.slice(before)) request.resolve(request.url === '/admin/dashboard' ? { dau: 5 } : { items: [] });
    await pending;
    assert.equal(h.render().state.feedbackSavingId, '');
    assert.match(h.render().state.feedbackHint, /更新成功/);
    assert.equal(Object.keys(h.render().state.feedbackNoteDraft).length, 0);
  });

  it('feedback server rejection preserves the unsaved draft without reporting success or triggering refresh', async () => {
    const h = await readyController();
    h.render().setFeedbackNoteDraft({ feedbackOne: 'must remain editable' });
    const pending = h.render().updateFeedback({ id: 'feedbackOne', status: 'new' });
    const before = h.requests.length;
    h.requests.at(-1).reject(new ApiError(400, '备注超出长度限制'));
    await pending;
    assert.equal(h.requests.length, before);
    assert.equal(h.render().state.feedbackNoteDraft.feedbackOne, 'must remain editable');
    assert.equal(h.render().state.feedbackHint, '');
    assert.equal(h.render().state.feedbackError, '备注超出长度限制');
    assert.equal(h.render().state.feedbackSavingId, '');
  });

  it('attachment deletion requires a ready session and explicit confirmation, then refreshes metadata and audit', async () => {
    const attachment = { id: 'attachment/?id', fileName: 'diagnostic.txt' };
    const locked = appControllerHarness();
    await locked.render().deleteFeedbackAttachment('feedback-one', attachment);
    assert.equal(locked.confirmations.length, 0);
    assert.equal(locked.requests.length, 0);
    const h = await readyController();
    const before = h.requests.length;
    await h.render().deleteFeedbackAttachment('feedback/one', attachment);
    assert.equal(h.requests.length, before);
    assert.match(h.confirmations[0], /永久删除.*diagnostic\.txt.*无法恢复/);
    h.browser.confirmResult = true;
    const pending = h.render().deleteFeedbackAttachment('feedback/one', attachment);
    const remove = h.requests.at(-1);
    assert.equal(remove.url, '/admin/feedback/feedback%2Fone/attachments/attachment%2F%3Fid');
    assert.equal(remove.init.method, 'DELETE');
    const refreshStart = h.requests.length;
    remove.resolve({ deletedAt: '2026-08-31T08:00:00.000Z' });
    await Promise.resolve();
    assert.deepEqual(h.requests.slice(refreshStart).map((request) => request.url.split('?')[0]).sort(),
      ['/admin/audit', '/admin/feedback']);
    for (const request of h.requests.slice(refreshStart)) request.resolve({ items: [] });
    await pending;
    assert.equal(h.render().state.feedbackAttachmentBusyId, '');
    assert.match(h.render().state.feedbackHint, /已永久删除/);
  });

  it('late attachment data after logout cannot trigger a browser download, while valid downloads release the object URL', async (context) => {
    let created = 0;
    const revoked = [];
    context.mock.method(URL, 'createObjectURL', () => `blob:test-${++created}`);
    context.mock.method(URL, 'revokeObjectURL', (value) => revoked.push(value));
    const h = await readyController();
    const attachment = { id: 'attachment-one', fileName: 'diagnostic.txt' };
    const pending = h.render().downloadFeedbackAttachment('feedback-one', attachment);
    const old = h.requests.at(-1);
    assert.equal(old.kind, 'blob');
    h.render().handleAdminTokenChange({ target: { value: '' } });
    old.resolve(new Blob(['private diagnostic']));
    await pending;
    assert.equal(created, 0);
    assert.deepEqual(h.downloads, []);
    const current = await readyController();
    const download = current.render().downloadFeedbackAttachment('feedback-one', attachment);
    current.requests.at(-1).resolve(new Blob(['fixture diagnostic']));
    await download;
    assert.deepEqual(current.downloads, [{ href: 'blob:test-1', download: 'diagnostic.txt', rel: 'noopener' }]);
    assert.equal(current.timers[0].delay, 30_000);
    current.timers[0].callback();
    assert.deepEqual(revoked, ['blob:test-1']);
    assert.equal(current.render().state.feedbackAttachmentBusyId, '');
  });

  it('configuration reads are public and credential changes do not cancel their independent request', async () => {
    const h = await readyController();
    const pending = h.render().loadRemoteConfig();
    const read = h.requests.at(-1);
    assert.equal(read.url, '/config');
    assert.equal(read.init.headers, undefined);
    h.render().handleAdminTokenChange({ target: { value: '' } });
    assert.equal(read.init.signal.aborted, false);
    read.resolve(configFixture());
    await pending;
    assert.equal(h.render().state.remoteConfig.version, 7);
    h.render().prepareConfigPublish();
    assert.equal(h.render().state.pendingConfigPublish, null);
    assert.match(h.render().state.configError, /先使用管理员口令/);
  });

  it('config validation blocks invalid limits and duplicate products and creates a versioned minimal confirmed diff', async () => {
    const h = await readyController();
    await loadConfig(h);
    const initial = h.render().state.configDraft;
    const before = h.requests.length;
    for (const invalid of ['1.5', '-1', '100001', '1e3']) {
      h.render().setConfigDraft({ ...initial, planLimits: { ...initial.planLimits, freeMaxProjects: invalid } });
      h.render().prepareConfigPublish();
      assert.equal(h.render().state.pendingConfigPublish, null);
      assert.match(h.render().state.configError, /整数/);
    }
    h.render().setConfigDraft({ ...initial, commerce: { monthlyProductId: 'same.product', yearlyProductId: 'same.product' } });
    h.render().prepareConfigPublish();
    assert.equal(h.render().state.pendingConfigPublish, null);
    assert.match(h.render().state.configError, /相同商品/);
    h.render().setConfigDraft(initial);
    h.render().prepareConfigPublish();
    assert.equal(h.render().state.pendingConfigPublish, null);
    assert.match(h.render().state.configHint, /没有变更/);
    h.render().setConfigDraft({ ...initial, planLimits: { ...initial.planLimits, freeMaxProjects: ' 12 ' } });
    h.render().prepareConfigPublish();
    assert.deepEqual(h.render().state.pendingConfigPublish.update, { version: 8, planLimits: { freeMaxProjects: 12 } });
    assert.equal(h.requests.length, before, 'preparation must not publish without confirmation');
  });

  it('config version conflicts discard the old confirmation and reload current data without retrying the mutation', async () => {
    const h = await readyController();
    await loadConfig(h);
    h.render().setConfigDraft({ ...h.render().state.configDraft, watermarkText: 'changed' });
    h.render().prepareConfigPublish();
    const pending = h.render().confirmConfigPublish();
    const publish = h.requests.at(-1);
    assert.equal(publish.url, '/admin/config');
    assert.deepEqual(JSON.parse(publish.init.body), { version: 8, watermarkText: 'changed' });
    publish.reject(new ApiError(409, 'version conflict'));
    await Promise.resolve();
    const reload = h.requests.at(-1);
    assert.equal(reload.url, '/config');
    assert.equal(h.render().state.pendingConfigPublish, null);
    reload.resolve(configFixture(9));
    await pending;
    const state = h.render().state;
    assert.equal(state.remoteConfig.version, 9);
    assert.equal(state.configDraft.watermarkText, 'Lumen');
    assert.match(state.configError, /重新核对差异/);
    assert.equal(state.configSaving, false);
    assert.equal(h.requests.filter((request) => request.init.method === 'POST').length, 1);
  });

  it('entitlement inspection retains a detached display record but never the signed bearer token', async () => {
    const h = await readyController();
    h.render().setEntitlementQuery({ deviceId: '  private-device ', userId: '', anonymousDeviceId: '' });
    const pending = h.render().inspectEntitlement();
    const read = h.requests.at(-1);
    assert.deepEqual(JSON.parse(read.init.body), { deviceId: 'private-device' });
    const payload = inspectionFixture();
    read.resolve(payload);
    await pending;
    const safe = h.render().state.entitlementInspection;
    assert.equal(Object.hasOwn(safe, 'signature'), false);
    assert.equal(Object.hasOwn(safe, 'tokenId'), false);
    payload.features.push('mutated');
    payload.limits.maxProjects = 999;
    payload.grantRecord.plan = 'free';
    assert.deepEqual(safe.features, ['advanced_editing']);
    assert.equal(safe.limits.maxProjects, 100);
    assert.equal(safe.grantRecord.plan, 'pro_monthly');
    assert.equal(h.render().state.entitlementLoading, false);
  });

  it('grant preparation enforces finite compensation and sends no mutation before explicit confirmation', async () => {
    const h = await readyController();
    const original = { deviceId: 'device-one', userId: 'user-one', anonymousDeviceId: '',
      plan: 'pro_monthly', reason: 'fixture compensation', expiresAtLocal: '' };
    const before = h.requests.length;
    for (const expiresAtLocal of ['', 'not-a-date', new Date(Date.now() - 60_000).toISOString(),
      new Date(Date.now() + 31 * 86_400_000).toISOString()]) {
      h.render().setGrantDraft({ ...original, expiresAtLocal });
      h.render().prepareGrant();
      assert.equal(h.render().state.pendingGrant, null);
      assert.match(h.render().state.entitlementError, /到期时间/);
    }
    h.render().setGrantDraft({ ...original, plan: 'free', reason: '  clear device fixture  ' });
    h.render().prepareGrant();
    assert.deepEqual(h.render().state.pendingGrant.request,
      { deviceId: 'device-one', plan: 'free', reason: 'clear device fixture' });
    assert.ok(h.render().state.pendingGrant.summary.some((line) => line.includes('清除该设备现有绑定权益')));
    assert.equal(h.requests.length, before);
    const pending = h.render().confirmGrant();
    const grant = h.requests.at(-1);
    assert.equal(grant.url, '/admin/entitlements/grant');
    assert.equal(grant.init.method, 'POST');
    assert.deepEqual(JSON.parse(grant.init.body), { deviceId: 'device-one', plan: 'free', reason: 'clear device fixture' });
    grant.reject(new ApiError(401, 'expired'));
    await pending;
    assert.equal(h.render().state.pendingGrant, null);
    assert.equal(h.render().state.sessionState, 'invalid');
    assert.equal(h.render().state.grantSaving, false);
  });
});
