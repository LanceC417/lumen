import assert from 'node:assert/strict';
import {
  assessWorkflowSourceStateRule,
  isWorkflowDiagnosticImageRoleRule,
  workflowArtifactPurposeRule
} from '../entry/src/main/ets/services/workflow/WorkflowEditableResultRules.ts';
import test, { describe } from 'node:test';

describe('workflow editable result rules', () => {
test('workflow editable result rules 模块行为保持稳定', () => {
  assert.equal(workflowArtifactPurposeRule('hdr-result'), 'result');
  assert.equal(workflowArtifactPurposeRule('hdr-deghost-map'), 'diagnostic');
  assert.equal(workflowArtifactPurposeRule('focus-source-map'), 'diagnostic');
  assert.equal(workflowArtifactPurposeRule('hdr-radiance-32f'), 'computational');
  assert.equal(workflowArtifactPurposeRule('timelapse-video'), 'delivery');
  assert.equal(isWorkflowDiagnosticImageRoleRule('star-reduction-mask'), true);
  assert.equal(isWorkflowDiagnosticImageRoleRule('milky-way-sky-stack'), true);
  assert.equal(isWorkflowDiagnosticImageRoleRule('milky-way-ground-stack'), true);
  assert.equal(isWorkflowDiagnosticImageRoleRule('milky-way-sky-boundary-mask'), true);
  assert.equal(isWorkflowDiagnosticImageRoleRule('milky-way-transient-candidate-overlay'), true);
  assert.equal(isWorkflowDiagnosticImageRoleRule('stack-motion-candidate-overlay'), true);
  assert.equal(workflowArtifactPurposeRule('milky-way-transient-separate-result'), 'result');
  assert.equal(isWorkflowDiagnosticImageRoleRule('unknown-map'), false);

  const snapshot = { assetId: 'a1', localUri: '/managed/a1.tif', pixelWidth: 6000, pixelHeight: 4000 };
  const current = {
    assetId: 'a1', localUri: '/managed/a1.tif', pixelWidth: 6000, pixelHeight: 4000,
    state: 'available', included: true
  };
  assert.equal(assessWorkflowSourceStateRule(snapshot, current), 'ready');
  assert.equal(assessWorkflowSourceStateRule(snapshot, undefined), 'missing');
  assert.equal(assessWorkflowSourceStateRule(snapshot, { ...current, state: 'missing' }), 'unavailable');
  assert.equal(assessWorkflowSourceStateRule(snapshot, { ...current, included: false }), 'unavailable');
  assert.equal(assessWorkflowSourceStateRule(snapshot, { ...current, pixelWidth: 5999 }), 'changed');
  assert.equal(assessWorkflowSourceStateRule(snapshot, { ...current, localUri: '/managed/replaced.tif' }), 'changed');
});
});
