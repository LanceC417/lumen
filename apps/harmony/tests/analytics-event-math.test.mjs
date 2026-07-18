import assert from 'node:assert/strict';
import test, { describe } from 'node:test';
import {
  createAnalyticsEvent,
  normalizeAnalyticsProperties,
  resolveAnalyticsFailureCategory,
  resolveAnalyticsMediaFormat,
  resolveAnalyticsOutputKind,
  resolveAnalyticsWorkflowStage,
  trimAnalyticsOutbox
} from '../entry/src/main/ets/services/backend/AnalyticsEventMath.ts';

describe('analytics event math', () => {
test('analytics events normalize controlled metadata without leaking paths', () => {
const event = createAnalyticsEvent(
  'export_success',
  'lumen-installation-1',
  '0.1.0',
  'pad',
  '2026-07-15T12:00:00.000Z',
  { format: 'tiff', width: 6000, height: 4000, colorProfile: 'sRGB', effectiveBits: 8, stage: 'encode' }
);
assert.ok(event);
assert.deepEqual(event.properties,
  { format: 'tiff', width: 6000, height: 4000, colorProfile: 'sRGB', effectiveBits: 8, stage: 'encode' });
assert.equal(createAnalyticsEvent(
  'workflow_failed',
  'lumen-installation-1',
  '0.1.0',
  'pad',
  '2026-07-15T12:00:00.000Z',
  { workflowKind: 'hdr', stage: 'merge' }
), undefined, 'failure events must include a controlled failure category');
assert.equal(createAnalyticsEvent(
  'image_import',
  'lumen-installation-1',
  '0.1.0',
  'pad',
  '2026-07-15T12:00:00.000Z',
  { source: 'gallery', format: 'jpeg', createdProject: true, fileName: 'private.jpg' }
), undefined, 'unknown event properties must be rejected');
assert.equal(createAnalyticsEvent(
  'image_import',
  'lumen-installation-1',
  '0.1.0',
  'pad',
  'invalid-date'
), undefined);
assert.equal(normalizeAnalyticsProperties({ uri: 'file:///Users/person/private.dng' }), undefined,
  'local paths and file URIs must never enter analytics');
assert.equal(normalizeAnalyticsProperties({ source: 'content://media/photo/7' }), undefined,
  'content provider identifiers must never enter analytics');
assert.equal(normalizeAnalyticsProperties({ value: Number.NaN }), undefined);
assert.equal(normalizeAnalyticsProperties(Object.fromEntries(
  Array.from({ length: 31 }, (_value, index) => [`k${index}`, index])
)), undefined);
assert.deepEqual(trimAnalyticsOutbox([1, 2, 3, 4], 2), [3, 4]);
assert.deepEqual(trimAnalyticsOutbox([1, 2], 5), [1, 2]);
assert.equal(resolveAnalyticsMediaFormat('.CR3'), 'raw');
assert.equal(resolveAnalyticsMediaFormat('heic'), 'heif');
assert.equal(resolveAnalyticsFailureCategory('PANORAMA_OVERLAP_GRAPH_DISCONNECTED'), 'alignment_failed');
assert.equal(resolveAnalyticsFailureCategory('PIXEL_LIMIT_EXCEEDED'), 'memory_limit');
assert.equal(resolveAnalyticsWorkflowStage('feature-solve'), 'align');
assert.equal(resolveAnalyticsWorkflowStage('write-png'), 'encode');
assert.equal(resolveAnalyticsOutputKind('timelapse', 'image-sequence'), 'image_sequence');
assert.equal(resolveAnalyticsOutputKind('panorama'), 'image');
});
});
