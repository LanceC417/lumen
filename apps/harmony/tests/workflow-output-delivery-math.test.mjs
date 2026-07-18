import assert from 'node:assert/strict';
import {
  canDeleteWorkflowAssetSet,
  canDeleteWorkflowOutput,
  findUnclaimedWorkflowOutputLayerId,
  findWorkflowOutputLayerId,
  selectAttachableWorkflowImages,
  shouldAttemptWorkflowDelivery,
  uniqueNonEmptyValues
} from '../entry/src/main/ets/services/workflow/WorkflowOutputDeliveryMath.ts';
import test, { describe } from 'node:test';

describe('workflow output delivery math', () => {
test('workflow output delivery math 模块行为保持稳定', () => {
  const artifacts = [
    { artifactId: 'result', role: 'hdr-result', uri: '/hdr.png', mimeType: 'image/png', sizeBytes: 10 },
    { artifactId: 'diagnostic', role: 'hdr-deghost-map', uri: '/deghost.png', mimeType: 'image/png', sizeBytes: 10 },
    { artifactId: 'sky-stack', role: 'milky-way-sky-stack', uri: '/sky.png', mimeType: 'image/png', sizeBytes: 10 },
    { artifactId: 'ground-stack', role: 'milky-way-ground-stack', uri: '/ground.png', mimeType: 'image/png', sizeBytes: 10 },
    { artifactId: 'sky-mask', role: 'milky-way-sky-boundary-mask', uri: '/sky-mask.png', mimeType: 'image/png', sizeBytes: 10 },
    { artifactId: 'trail-overlay', role: 'milky-way-transient-candidate-overlay', uri: '/trail-overlay.png', mimeType: 'image/png', sizeBytes: 10 },
    { artifactId: 'motion-overlay', role: 'stack-motion-candidate-overlay', uri: '/motion-overlay.png', mimeType: 'image/png', sizeBytes: 10 },
    { artifactId: 'trail-result', role: 'milky-way-transient-separate-result', uri: '/trail.png', mimeType: 'image/png', sizeBytes: 10 },
    { artifactId: 'frame', role: 'timelapse-frame-000001', uri: '/frame.png', mimeType: 'image/png', sizeBytes: 10 },
    { artifactId: 'video', role: 'timelapse-video', uri: '/video.mp4', mimeType: 'video/mp4', sizeBytes: 10 },
    { artifactId: 'empty', role: 'stack-result', uri: '/empty.png', mimeType: 'image/png', sizeBytes: 0 }
  ];
  assert.deepEqual(selectAttachableWorkflowImages(artifacts).map((item) => item.artifactId), [
    'result', 'diagnostic', 'sky-stack', 'ground-stack', 'sky-mask',
    'trail-overlay', 'motion-overlay', 'trail-result'
  ]);

  const layers = [
    { id: 'normal', assetUri: '/hdr.png' },
    { id: 'delivered', sourceWorkflowJobId: 'job-1', sourceArtifactId: 'artifact-1' }
  ];
  assert.equal(findWorkflowOutputLayerId(layers, 'job-1', 'artifact-1'), 'delivered');
  assert.equal(findWorkflowOutputLayerId(layers, 'job-1', 'artifact-2'), undefined);
  assert.equal(findUnclaimedWorkflowOutputLayerId(layers, '/hdr.png'), 'normal');
  assert.equal(findUnclaimedWorkflowOutputLayerId(layers, '/missing.png'), undefined);

  assert.equal(shouldAttemptWorkflowDelivery(undefined, false), true);
  assert.equal(shouldAttemptWorkflowDelivery('pending', false), true);
  assert.equal(shouldAttemptWorkflowDelivery('failed', false), false);
  assert.equal(shouldAttemptWorkflowDelivery('failed', true), true);
  assert.equal(shouldAttemptWorkflowDelivery('attached', true), false);

  assert.deepEqual(uniqueNonEmptyValues([' a ', '', 'a', 'b', ' b ']), ['a', 'b']);

  assert.equal(canDeleteWorkflowAssetSet(['/set/a.raw'], [], false), true);
  assert.equal(canDeleteWorkflowAssetSet(['/set/a.raw'], ['/set/a.raw'], false), false);
  assert.equal(canDeleteWorkflowAssetSet(['/set/a.raw'], [], true), false);
  assert.equal(canDeleteWorkflowOutput('/out/result.png', [], []), true);
  assert.equal(canDeleteWorkflowOutput('/out/result.png', ['/out/result.png'], []), false);
  assert.equal(canDeleteWorkflowOutput('/out/result.png', [], ['/out/result.png']), false);
});
});
