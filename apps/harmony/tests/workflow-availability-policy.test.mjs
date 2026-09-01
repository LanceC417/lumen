import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import test, { describe } from 'node:test';
import {
  IMPLEMENTED_LANDSCAPE_WORKFLOWS,
  resolveWorkflowAvailability,
  resolveWorkflowEntryAvailability,
  WORKFLOW_LOCAL_VALIDATION_NOTICE
} from '../entry/src/main/ets/services/workflow/WorkflowAvailabilityMath.ts';
import { canRunFullWorkflow } from '../entry/src/main/ets/services/backend/RemoteAccessMath.ts';

const source = (path) => readFileSync(new URL(path, import.meta.url), 'utf8');
const gatePath = '../entry/src/main/ets/services/backend/FeatureGateService.ets';
const availabilityPath = '../entry/src/main/ets/services/workflow/WorkflowAvailabilityService.ets';

function loadService(path, name, dependencies) {
  const text = source(path);
  const body = text.slice(text.indexOf(`export class ${name}`)).replace('export class', 'class');
  return runInNewContext(stripTypeScriptTypes(`${body}\n${name};`), dependencies);
}

function remoteSnapshot(pro = false) {
  const now = Date.now();
  const snapshot = {
    deviceId: 'device-workflow-gate-test', configured: false, status: 'unconfigured',
    configSource: 'none', entitlementSource: 'none', configReceivedAt: '', entitlementReceivedAt: '',
    lastRefreshAt: '', latestObservedAt: new Date(now).toISOString(), message: ''
  };
  if (pro) snapshot.entitlement = {
    deviceId: snapshot.deviceId, userId: 'user-workflow-gate-test', plan: 'pro_yearly',
    features: ['pro_adjust'], limits: {}, issuedAt: new Date(now - 60000).toISOString(),
    expiresAt: new Date(now + 3600000).toISOString(), entitlementVersion: 1,
    riskState: 'normal', signature: 'test-only-in-memory-token'
  };
  return snapshot;
}

describe('landscape workflow development availability', () => {
  test('all six implemented engines are executable only in a debug build, never release-ready', () => {
    assert.deepEqual(IMPLEMENTED_LANDSCAPE_WORKFLOWS,
      ['hdr', 'focus-stack', 'stack', 'panorama', 'milky-way-star-reduction', 'timelapse']);
    for (const kind of IMPLEMENTED_LANDSCAPE_WORKFLOWS) {
      const debug = resolveWorkflowAvailability(kind, true);
      assert.equal(debug.implemented, true);
      assert.equal(debug.localValidationEnabled, true);
      assert.equal(debug.canStart, true);
      assert.equal(debug.releaseReady, false);
      assert.equal(debug.statusLabel, '可用');
      assert.equal(debug.reason, WORKFLOW_LOCAL_VALIDATION_NOTICE);
      const release = resolveWorkflowAvailability(kind, false);
      assert.equal(release.implemented, true);
      assert.equal(release.localValidationEnabled, false);
      assert.equal(release.canStart, false);
      assert.equal(release.releaseReady, false);
      assert.equal(release.statusLabel, '筹备中');
    }
    for (const unknown of ['raw-development', 'single-raw', 'deep-space-info', '', 'HDR']) {
      assert.equal(resolveWorkflowAvailability(unknown, true).canStart, false);
      assert.equal(resolveWorkflowAvailability(unknown, true).implemented, false);
    }
  });

  test('untyped entry uses any available workflow, while explicit unknown types fail closed', () => {
    for (const debug of [true, false]) {
      const entry = resolveWorkflowEntryAvailability(undefined, debug);
      assert.equal(entry.canStart, IMPLEMENTED_LANDSCAPE_WORKFLOWS.some((kind) =>
        resolveWorkflowAvailability(kind, debug).canStart));
      assert.equal(entry.implemented, true);
      assert.equal(entry.releaseReady, false);
      for (const kind of IMPLEMENTED_LANDSCAPE_WORKFLOWS) {
        assert.deepEqual(resolveWorkflowEntryAvailability(kind, debug), resolveWorkflowAvailability(kind, debug));
      }
      assert.equal(resolveWorkflowEntryAvailability('', debug).canStart, false);
      assert.equal(resolveWorkflowEntryAvailability('unknown-workflow', debug).canStart, false);
    }
  });

  test('the runtime boundary uses generated DEBUG and leaves production paid decisions unchanged', () => {
    const availability = source('../entry/src/main/ets/services/workflow/WorkflowAvailabilityService.ets');
    const gate = source('../entry/src/main/ets/services/backend/FeatureGateService.ets');
    const home = source('../entry/src/main/ets/pages/HomePageController.ets');
    assert.match(availability, /import BuildProfile from 'BuildProfile'/);
    assert.match(availability, /resolveWorkflowAvailability\(kind, BuildProfile.DEBUG\)/);
    assert.match(availability, /return BuildProfile.DEBUG === true/);
    assert.doesNotMatch(availability, /AppStorage|preferences|entitlement|RemoteAccessSnapshot/);
    assert.match(gate, /static fullWorkflow\(snapshot: RemoteAccessSnapshot\): FeatureGateDecision \{\s*return canRunFullWorkflow\(snapshot\);/);
    assert.match(availability, /resolveWorkflowEntryAvailability\(kind, BuildProfile.DEBUG\)/);
    assert.match(gate, /static landscapeWorkflow[\s\S]*WorkflowAvailabilityService.entry\(kind\)[\s\S]*return canRunFullWorkflow\(snapshot\)/);
    assert.match(home, /WorkflowCatalogService.listContracts\(\)/);
    assert.match(home, /if \(!availability.canStart\) continue/);
    assert.match(home, /statusLabel: availability.statusLabel/);
  });

  test('actual service gate rejects unreleased jobs in release even with valid Pro; Debug remains explicit', () => {
    const BuildProfile = { DEBUG: false };
    const WorkflowAvailabilityService = loadService(availabilityPath, 'WorkflowAvailabilityService', {
      BuildProfile, resolveWorkflowAvailability, resolveWorkflowEntryAvailability, WORKFLOW_LOCAL_VALIDATION_NOTICE
    });
    const gate = loadService(gatePath, 'FeatureGateService', { WorkflowAvailabilityService, canRunFullWorkflow });
    const pro = remoteSnapshot(true);
    const free = remoteSnapshot();
    const originalPro = JSON.stringify(pro);
    assert.equal(canRunFullWorkflow(pro).allowed, true, 'the original entitlement policy accepts this Pro fixture');
    assert.equal(gate.fullWorkflow(pro).allowed, true, 'non-landscape entitlement API stays unchanged');
    for (const kind of [undefined, ...IMPLEMENTED_LANDSCAPE_WORKFLOWS]) {
      for (const snapshot of [free, pro]) {
        const decision = gate.landscapeWorkflow(snapshot, kind);
        assert.equal(decision.allowed, false);
        assert.equal(decision.managed, false);
        assert.match(decision.reason, /此版本暂未开放/);
      }
    }
    BuildProfile.DEBUG = true;
    for (const kind of [undefined, ...IMPLEMENTED_LANDSCAPE_WORKFLOWS]) {
      const decision = gate.landscapeWorkflow(free, kind);
      assert.equal(decision.allowed, true);
      assert.equal(decision.managed, false);
      assert.equal(decision.reason, WORKFLOW_LOCAL_VALIDATION_NOTICE);
    }
    assert.equal(gate.landscapeWorkflow(pro, 'unknown-workflow').allowed, false);
    assert.equal(gate.landscapeWorkflow(pro, '').allowed, false);
    assert.equal(JSON.stringify(pro), originalPro, 'availability never modifies the entitlement snapshot');
  });

  test('a future released-capability test double still requires the existing paid entitlement policy', () => {
    const WorkflowAvailabilityService = { entry() {
      return { implemented: true, releaseReady: true, localValidationEnabled: false,
        canStart: true, statusLabel: 'test-only released capability', reason: '' };
    } };
    const gate = loadService(gatePath, 'FeatureGateService', { WorkflowAvailabilityService, canRunFullWorkflow });
    const free = remoteSnapshot();
    const pro = remoteSnapshot(true);
    const blocked = { ...pro, entitlement: { ...pro.entitlement, riskState: 'blocked' } };
    const expired = { ...pro, entitlement: { ...pro.entitlement, expiresAt: new Date(0).toISOString() } };
    for (const snapshot of [free, pro, blocked, expired]) {
      const expected = canRunFullWorkflow(snapshot);
      const decision = gate.landscapeWorkflow(snapshot, 'hdr');
      assert.equal(decision.allowed, expected.allowed);
      assert.equal(decision.managed, expected.managed);
      assert.equal(decision.reason, expected.reason);
    }
  });

  test('workflow RAW gate precedes file copy and blocks old RAW task execution', () => {
    const catalog = source('../entry/src/main/ets/services/workflow/WorkflowCatalogService.ets');
    const preflight = source('../entry/src/main/ets/services/workflow/WorkflowAssetPreflightMath.ts');
    const repository = source('../entry/src/main/ets/services/workflow/AssetSetRepositoryService.ets');
    for (const file of [catalog, preflight, repository]) {
      assert.doesNotMatch(file, /'dng', 'raw', 'cr2', 'cr3'|\|jpg,jpeg,png,heif,heic,tif,tiff,dng/);
    }
    assert.match(catalog, /acceptedExtensions: workflowInputExtensions\(\)/);
    assert.match(repository, /options.fileSuffixFilters = \[workflowInputFileSuffixFilter\(\)\]/);
    const importBody = repository.slice(repository.indexOf('private static async importAsset('),
      repository.indexOf('private static async developRawIntermediate('));
    const rawGate = importBody.indexOf('asset.sourceWasRaw === true && !rawReleaseReady()');
    assert.ok(rawGate >= 0);
    assert.ok(rawGate < importBody.indexOf('fileIo.openSync(sourceUri'));
    assert.ok(rawGate < importBody.indexOf('BoundedFileCopyService.copyExactBytes('));
    assert.match(importBody, /RAW_RELEASE_VALIDATION_REQUIRED/);
    const oldTask = repository.slice(repository.indexOf('private static async prepareRawAssetForExecution('));
    assert.match(oldTask, /Promise<void> \{\s*if \(!rawReleaseReady\(\)\) throw new Error/);
  });
});
