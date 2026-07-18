import assert from 'node:assert/strict';
import {
  resolveWorkflowManualTakeoverPlan,
  workflowManualTakeoverDefinition
} from '../entry/src/main/ets/services/workflow/WorkflowManualTakeoverRules.ts';
import test, { describe } from 'node:test';

describe('workflow manual takeover rules', () => {
test('workflow manual takeover rules 模块行为保持稳定', () => {
  assert.equal(workflowManualTakeoverDefinition('stack'), undefined);
  assert.equal(workflowManualTakeoverDefinition('hdr')?.maskLabel, '结果可见范围');
  assert.equal(workflowManualTakeoverDefinition('focus-stack')?.maskLabel, '结果可见范围');
  assert.equal(workflowManualTakeoverDefinition('panorama')?.maskLabel, '结果可见范围');
  assert.equal(workflowManualTakeoverDefinition('focus-stack')?.diagnosticLabel, '焦点来源图');
  assert.equal(workflowManualTakeoverDefinition('panorama')?.maskKind, 'panorama-seam');

  const hdrArtifacts = [
    { artifactId: 'result-a', role: 'hdr-result', uri: '/hdr.png' },
    { artifactId: 'map-a', role: 'hdr-deghost-map', uri: '/deghost.png' }
  ];
  const hdrLayers = [
    { id: 'normal-layer' },
    { id: 'hdr-layer', sourceWorkflowJobId: 'job-hdr', sourceArtifactId: 'result-a' },
    { id: 'map-layer', sourceWorkflowJobId: 'job-hdr', sourceArtifactId: 'map-a' }
  ];
  const hdr = resolveWorkflowManualTakeoverPlan('hdr', 'job-hdr', hdrArtifacts, hdrLayers);
  assert.equal(hdr?.resultLayerId, 'hdr-layer');
  assert.equal(hdr?.editLayerId, 'hdr-layer');
  assert.deepEqual(hdr?.diagnosticLayerIds, ['map-layer']);
  assert.equal(hdr?.useEditableGalaxyComposite, false);

  const galaxyArtifacts = [
    { artifactId: 'final', role: 'star-reduction-result', uri: '/final.png' },
    { artifactId: 'stars', role: 'star-reduction-mask', uri: '/stars.png' },
    { artifactId: 'sky', role: 'milky-way-sky-stack', uri: '/sky.png' },
    { artifactId: 'ground', role: 'milky-way-ground-stack', uri: '/ground.png' },
    { artifactId: 'boundary', role: 'milky-way-sky-boundary-mask', uri: '/boundary.png' }
  ];
  const galaxyLayers = galaxyArtifacts.map((artifact) => ({
    id: `layer-${artifact.artifactId}`,
    sourceWorkflowJobId: 'job-galaxy',
    sourceArtifactId: artifact.artifactId
  }));
  const galaxy = resolveWorkflowManualTakeoverPlan(
    'milky-way-star-reduction', 'job-galaxy', galaxyArtifacts, galaxyLayers
  );
  assert.equal(galaxy?.resultLayerId, 'layer-final');
  assert.equal(galaxy?.editLayerId, 'layer-final');
  assert.deepEqual(galaxy?.supportLayerIds, ['layer-sky', 'layer-ground']);
  assert.deepEqual(galaxy?.diagnosticLayerIds, ['layer-boundary', 'layer-stars']);
  assert.equal(galaxy?.seedMaskUri, '/boundary.png');
  assert.equal(galaxy?.useEditableGalaxyComposite, true);

  const singleGalaxy = resolveWorkflowManualTakeoverPlan(
    'milky-way-star-reduction',
    'job-single',
    galaxyArtifacts.filter((artifact) => artifact.role !== 'milky-way-sky-stack' &&
      artifact.role !== 'milky-way-ground-stack'),
    galaxyLayers.filter((layer) => layer.sourceArtifactId !== 'sky' && layer.sourceArtifactId !== 'ground')
      .map((layer) => ({ ...layer, sourceWorkflowJobId: 'job-single' }))
  );
  assert.equal(singleGalaxy?.editLayerId, 'layer-final');
  assert.equal(singleGalaxy?.useEditableGalaxyComposite, false);

  const missingSeam = resolveWorkflowManualTakeoverPlan(
    'panorama',
    'job-pano',
    [{ artifactId: 'pano', role: 'panorama-result', uri: '/pano.png' }],
    [{ id: 'pano-layer', sourceWorkflowJobId: 'job-pano', sourceArtifactId: 'pano' }]
  );
  assert.deepEqual(missingSeam?.missingDiagnosticRoles, ['panorama-seam-map']);
  assert.equal(missingSeam?.editLayerId, 'pano-layer');

  assert.equal(resolveWorkflowManualTakeoverPlan('hdr', 'job', hdrArtifacts, []), undefined);
});
});
