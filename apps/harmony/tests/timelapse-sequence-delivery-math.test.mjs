import assert from 'node:assert/strict';
import {
  buildTimelapseSequencePlans,
  isPngSignature,
  normalizeTimelapseSequenceStem,
  parseTimelapseFrameSequence
} from '../entry/src/main/ets/services/workflow/TimelapseSequenceDeliveryMath.ts';
import test, { describe } from 'node:test';

describe('timelapse sequence delivery math', () => {
test('timelapse sequence delivery math 模块行为保持稳定', () => {
  assert.equal(parseTimelapseFrameSequence('timelapse-frame-000001'), 1);
  assert.equal(parseTimelapseFrameSequence('timelapse-frame-12'), 12);
  assert.equal(parseTimelapseFrameSequence('timelapse-frame-0'), undefined);
  assert.equal(parseTimelapseFrameSequence('timelapse-frame--1'), undefined);
  assert.equal(parseTimelapseFrameSequence('timelapse-frame-1.png'), undefined);
  assert.equal(parseTimelapseFrameSequence('preview-frame-1'), undefined);

  assert.equal(normalizeTimelapseSequenceStem(), 'Lumen-延时序列');
  assert.equal(normalizeTimelapseSequenceStem(' 日出:延时.PNG '), '日出-延时');
  assert.equal(normalizeTimelapseSequenceStem('....'), 'Lumen-延时序列');
  assert.equal(normalizeTimelapseSequenceStem('a/b\\c?'), 'a-b-c-');
  assert.equal(normalizeTimelapseSequenceStem('x'.repeat(100)).length, 72);

  const artifacts = [
    { artifactId: 'c', role: 'timelapse-frame-000010', uri: '/10.png', mimeType: 'image/png', sizeBytes: 10 },
    { artifactId: 'manifest', role: 'timelapse-manifest', uri: '/m.json', mimeType: 'application/json', sizeBytes: 4 },
    { artifactId: 'a', role: 'timelapse-frame-000002', uri: '/2.png', mimeType: 'image/png', sizeBytes: 20 },
    { artifactId: 'b', role: 'timelapse-frame-000001', uri: '/1.png', mimeType: 'image/png', sizeBytes: 30 }
  ];
  const plans = buildTimelapseSequencePlans(artifacts, '山景');
  assert.deepEqual(plans.map((plan) => plan.sequence), [1, 2, 10]);
  assert.deepEqual(plans.map((plan) => plan.targetName), [
    '山景-000001.png', '山景-000002.png', '山景-000010.png'
  ]);

  assert.throws(() => buildTimelapseSequencePlans([
    { artifactId: 'a', role: 'timelapse-frame-1', uri: '/1.png', mimeType: 'image/png', sizeBytes: 1 },
    { artifactId: 'b', role: 'timelapse-frame-000001', uri: '/b.png', mimeType: 'image/png', sizeBytes: 1 }
  ]), /重复帧序号/);

  const validPng = new Uint8Array([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  assert.equal(isPngSignature(validPng), true);
  assert.equal(isPngSignature(validPng, 7), false);
  assert.equal(isPngSignature(new Uint8Array([0x89, 0x50, 0x4E, 0x47, 0, 0, 0, 0])), false);
});
});
