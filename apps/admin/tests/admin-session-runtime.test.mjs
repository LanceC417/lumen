import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { describe, it } from 'node:test';
import { AdminRequestScope } from '../src/adminRequestScope.ts';

const require = createRequire(new URL('../package.json', import.meta.url));
const ts = require('typescript');
const source = readFileSync(new URL('../src/App.tsx', import.meta.url), 'utf8');
const appStart = source.indexOf('export function App() {') + 'export function App() {'.length;
const appEnd = source.indexOf('  const currentSection =', appStart);
const sourceFile = ts.createSourceFile('App.tsx', source, ts.ScriptTarget.Latest, true, ts.ScriptKind.TSX);
const helpers = sourceFile.statements.filter((node) => ts.isFunctionDeclaration(node) &&
  ['emptyEntitlementQuery', 'emptyGrantDraft', 'errorMessage', 'isUnauthorized', 'createConfigDraft'].includes(node.name?.text))
  .map((node) => node.getText(sourceFile)).join('\n');
const controller = ts.transpileModule(`${helpers}\nfunction controller() {${source.slice(appStart, appEnd)}
  return { handleAdminTokenChange, connectAdminSession, loadFeedback, confirmGrant, confirmConfigPublish,
    setPendingGrant, setPendingConfigPublish, setFeedbackNoteDraft, setEntitlementQuery,
    state: { sessionState, summary, feedback, feedbackNoteDraft, entitlementQuery, pendingGrant, pendingConfigPublish } };
}`, { compilerOptions: { target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.ESNext } }).outputText;

function harness() {
  const slots = [];
  const requests = [];
  let cursor = 0;
  const useState = (initial) => {
    const index = cursor++;
    if (!(index in slots)) slots[index] = initial;
    return [slots[index], (next) => { slots[index] = typeof next === 'function' ? next(slots[index]) : next; }];
  };
  const useRef = (initial) => {
    const index = cursor++;
    if (!(index in slots)) slots[index] = { current: initial };
    return slots[index];
  };
  class ApiError extends Error { constructor(status) { super('test'); this.status = status; } }
  // 网络边界故意无视 abort，用于证明过期响应防线独立有效；控制器和会话类均运行生产代码。
  const requestJson = (url, init) => new Promise((resolve, reject) => requests.push({ url, init, resolve, reject }));
  const factory = new Function('useState', 'useRef', 'useMemo', 'useEffect', 'AdminRequestScope',
    'requestJson', 'requestBlob', 'ApiError', `${controller}; return controller;`);
  const renderController = factory(useState, useRef, (compute) => compute(), () => {}, AdminRequestScope,
    requestJson, requestJson, ApiError);
  return { requests, render() { cursor = 0; return renderController(); } };
}

async function readyHarness() {
  const h = harness();
  h.render().handleAdminTokenChange({ target: { value: 'first-admin-secret' } });
  const pending = h.render().connectAdminSession();
  h.requests[0].resolve({ dau: 1 });
  await Promise.resolve();
  for (const request of h.requests.slice(1)) request.resolve({ items: [], matchedCount: 0 });
  await pending;
  assert.equal(h.render().state.sessionState, 'ready');
  return h;
}

describe('administrator session request lifetime', () => {
  it('changing credentials prevents an old successful connection from exposing protected data', async () => {
    const h = harness();
    h.render().handleAdminTokenChange({ target: { value: 'first-admin-secret' } });
    const pending = h.render().connectAdminSession();
    h.render().handleAdminTokenChange({ target: { value: 'replacement-secret' } });
    assert.equal(h.requests[0].init.signal.aborted, true);
    h.requests[0].resolve({ dau: 999 });
    await pending;
    assert.equal(h.render().state.sessionState, 'idle');
    assert.equal(h.render().state.summary, null);
    assert.equal(h.requests.length, 1, 'stale login must not start feedback or audit requests');
  });

  it('out-of-order feedback responses cannot replace the most recent filter result', async () => {
    const h = await readyHarness();
    const older = h.render().loadFeedback({ keyword: 'older' });
    const oldRequest = h.requests.at(-1);
    const latest = h.render().loadFeedback({ keyword: 'latest' });
    const latestRequest = h.requests.at(-1);
    assert.equal(oldRequest.init.signal.aborted, true);
    latestRequest.resolve({ items: [{ id: 'latest' }] });
    await latest;
    oldRequest.resolve({ items: [{ id: 'private-old-record' }] });
    await older;
    assert.deepEqual(h.render().state.feedback, [{ id: 'latest' }]);
  });

  it('changing credentials clears private drafts and prevents old confirmation actions', async () => {
    const h = await readyHarness();
    h.render().setPendingGrant({ request: { deviceId: 'old-user-device' } });
    h.render().setPendingConfigPublish({ update: { version: 8 } });
    h.render().setFeedbackNoteDraft({ privateFeedback: 'private support note' });
    h.render().setEntitlementQuery({ deviceId: 'private-device', userId: 'private-user', anonymousDeviceId: '' });
    h.render().handleAdminTokenChange({ target: { value: '' } });
    const current = h.render();
    assert.equal(current.state.pendingGrant, null);
    assert.equal(current.state.pendingConfigPublish, null);
    assert.equal(Object.keys(current.state.feedbackNoteDraft).length, 0);
    assert.equal(current.state.entitlementQuery.userId, '');
    const before = h.requests.length;
    await current.confirmGrant();
    await current.confirmConfigPublish();
    assert.equal(h.requests.length, before);
  });
});
