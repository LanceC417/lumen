import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { ApiError } from '../../src/api.ts';
import { AdminRequestScope } from '../../src/adminRequestScope.ts';
import * as labels from '../../src/adminLabels.ts';

const require = createRequire(new URL('../../package.json', import.meta.url));
const ts = require('typescript');
const source = readFileSync(new URL('../../src/App.tsx', import.meta.url), 'utf8');
const marker = 'export function App() {';
const start = source.indexOf(marker) + marker.length;
const end = source.indexOf('  const currentSection =', start);
assert.ok(start >= marker.length && end > start, 'production controller boundaries must remain present');
const sourceFile = ts.createSourceFile('App.tsx', source, ts.ScriptTarget.Latest, true, ts.ScriptKind.TSX);
const helperNames = ['emptyEntitlementQuery', 'emptyGrantDraft', 'errorMessage', 'isUnauthorized',
  'createConfigDraft', 'parseConfigDraft', 'buildConfigUpdate', 'buildEntitlementQuery', 'validateGrantDraft',
  'sanitizeEntitlementInspection', 'jsonHeaders', 'formatDateTime', 'toDateTimeLocal', 'planLabel', 'maskIdentifier'];
const helpers = sourceFile.statements.filter((node) => ts.isFunctionDeclaration(node) &&
  helperNames.includes(node.name?.text)).map((node) => node.getText(sourceFile)).join('\n');
const body = source.slice(start, end);
const stateSlots = [...body.matchAll(/const \[(\w+), (\w+)\] = useState/g)];
const methods = ['handleAdminTokenChange', 'connectAdminSession', 'loadDashboard', 'loadEvents', 'loadFeedback',
  'updateFeedback', 'downloadFeedbackAttachment', 'deleteFeedbackAttachment', 'loadRemoteConfig',
  'prepareConfigPublish', 'confirmConfigPublish', 'inspectEntitlement', 'prepareGrant', 'confirmGrant', 'loadAudit'];
const controller = ts.transpileModule(`${helpers}\nfunction controller() {${body}
  return { ${methods.join(',')}, ${stateSlots.map((slot) => slot[2]).join(',')},
    state: { ${stateSlots.map((slot) => slot[1]).join(',')} } };
}`, { compilerOptions: { target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.ESNext } }).outputText;

/** 只替换 React 调度与网络/浏览器边界；执行真实 App 控制器、校验器和请求生命周期类，不复制业务分支。 */
export function appControllerHarness() {
  const slots = [];
  const requests = [];
  const confirmations = [];
  const downloads = [];
  const timers = [];
  let cursor = 0;
  const browser = {
    confirmResult: false,
    confirm(message) { confirmations.push(message); return browser.confirmResult; },
    setTimeout(callback, delay) { timers.push({ callback, delay }); return timers.length; }
  };
  const document = { createElement(tag) {
    assert.equal(tag, 'a');
    const anchor = { click() { downloads.push({ href: anchor.href, download: anchor.download, rel: anchor.rel }); } };
    return anchor;
  } };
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
  // 故意允许 abort 后仍返回响应，证明旧响应拦截并不依赖 fetch 恰好取消成功。
  const request = (kind) => (url, init) => new Promise((resolve, reject) => requests.push({ kind, url, init, resolve, reject }));
  const dependencies = { useState, useRef, useMemo: (compute) => compute(), useEffect: () => {},
    AdminRequestScope, requestJson: request('json'), requestBlob: request('blob'), ApiError,
    window: browser, document, ...labels };
  const factory = new Function(...Object.keys(dependencies), `${controller}; return controller;`);
  const renderController = factory(...Object.values(dependencies));
  return { requests, browser, confirmations, downloads, timers,
    render() { cursor = 0; return renderController(); } };
}

export async function readyController() {
  const harness = appControllerHarness();
  harness.render().handleAdminTokenChange({ target: { value: 'test-admin-secret-not-persisted' } });
  const pending = harness.render().connectAdminSession();
  harness.requests[0].resolve({ dau: 4 });
  await Promise.resolve();
  for (const request of harness.requests.slice(1)) request.resolve({ items: [], matchedCount: 0 });
  await pending;
  assert.equal(harness.render().state.sessionState, 'ready');
  return harness;
}

export function configFixture(version = 7) {
  return { version, updatedAt: '2026-08-31T08:00:00.000Z',
    featureFlags: Object.fromEntries(Object.keys(labels.featureFlagLabels).map((key) => [key, false])),
    planLimits: { freeMaxProjects: 8, freeMaxLayers: 3, freeMaxExportLongEdge: 1920 },
    watermarkText: 'Lumen', commerce: { monthlyProductId: 'lumen.monthly', yearlyProductId: 'lumen.yearly' } };
}

export async function loadConfig(harness, config = configFixture()) {
  const pending = harness.render().loadRemoteConfig();
  harness.requests.at(-1).resolve(config);
  await pending;
}

export const inspectionFixture = () => ({ deviceId: 'private-device', userId: 'private-user', plan: 'pro_monthly',
  features: ['advanced_editing'], limits: { maxProjects: 100 }, issuedAt: '2026-08-31T08:00:00.000Z',
  expiresAt: '2026-09-01T08:00:00.000Z', entitlementVersion: 4, riskState: 'normal',
  tokenId: 'must-not-remain-in-state', signature: 'must-not-remain-in-state',
  grantRecord: { deviceId: 'private-device', userId: 'private-user', plan: 'pro_monthly',
    issuedAt: '2026-08-31T08:00:00.000Z', expiresAt: '2026-09-01T08:00:00.000Z' } });
