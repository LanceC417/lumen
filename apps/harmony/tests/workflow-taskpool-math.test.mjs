import assert from 'node:assert/strict';
import test, { describe } from 'node:test';
import {
  decodeWorkflowAlignmentResult,
  encodeWorkflowAlignmentResult,
  fuseWorkflowStackStripe,
  isWorkflowTaskPoolCancellation
} from '../entry/src/main/ets/services/workflow/WorkflowTaskPoolMath.ts';

const baseOptions = {
  method: 'average',
  intent: 'long-exposure',
  referenceIndex: 0,
  outlierRejection: 60,
  motionSmoothing: 50,
  objectSensitivity: 70,
  trailGapRepairRadius: 1
};

describe('workflow taskpool math', () => {
test('full-resolution stripe average and long exposure smoothing preserve prior pixel semantics', () => {
  const output = fuseWorkflowStackStripe([
    new Uint8Array([20, 40, 60, 255]),
    new Uint8Array([100, 120, 140, 255])
  ], 1, 1, baseOptions);
  assert.deepEqual(Array.from(output), [40, 60, 80, 255]);
});

test('robust denoise rejects outliers inside the serializable worker kernel', () => {
  const output = fuseWorkflowStackStripe([
    new Uint8Array([100, 100, 100, 255]),
    new Uint8Array([102, 99, 101, 255]),
    new Uint8Array([250, 0, 250, 255])
  ], 1, 1, { ...baseOptions, intent: 'denoise', outlierRejection: 100 });
  assert.deepEqual(Array.from(output), [101, 100, 101, 255]);
});

test('zero outlier rejection is a pure mean in the worker kernel', () => {
  const output = fuseWorkflowStackStripe([
    new Uint8Array([10, 10, 10, 255]),
    new Uint8Array([10, 10, 10, 255]),
    new Uint8Array([250, 250, 250, 255])
  ], 1, 1, { ...baseOptions, intent: 'denoise', outlierRejection: 0 });
  assert.deepEqual(Array.from(output), [90, 90, 90, 255]);
});

test('maximum trail stack repairs a bounded gap without touching alpha', () => {
  const width = 5;
  const height = 3;
  const source = new Uint8Array(width * height * 4);
  for (let pixel = 0; pixel < width * height; pixel += 1) source[pixel * 4 + 3] = 255;
  source[(width + 1) * 4] = 200;
  source[(width + 3) * 4] = 200;
  const output = fuseWorkflowStackStripe([source], width, height, {
    ...baseOptions, method: 'maximum', intent: 'light-trails'
  });
  assert.equal(output[(width + 2) * 4], 200);
  assert.equal(output[(width + 2) * 4 + 3], 255);
});

test('worker kernel exposes bounded cancellation checkpoints during a stripe', () => {
  const width = 80;
  const height = 80;
  const sample = new Uint8Array(width * height * 4);
  assert.throws(() => fuseWorkflowStackStripe(
    [sample, new Uint8Array(sample)], width, height,
    { ...baseOptions, intent: 'denoise' },
    {
      checkpoint: (completed) => {
        if (completed >= 1024) throw new Error('cancelled-by-test');
      }
    }
  ), /cancelled-by-test/);
});

test('alignment worker payload rejects invalid results and cancellation classification is explicit', () => {
  const estimate = {
    dx: 2.5, dy: -1.25, rotationRadians: 0.01, scale: 1.002,
    score: 0.8, confidence: 0.7, overlapRatio: 0.95, peakMargin: 0.2
  };
  assert.deepEqual(decodeWorkflowAlignmentResult(encodeWorkflowAlignmentResult(estimate)), estimate);
  assert.throws(() => decodeWorkflowAlignmentResult('{"dx":null}'), /invalid result/);
  assert.equal(isWorkflowTaskPoolCancellation(false, 'LUMEN_WORKFLOW_TASKPOOL_CANCELLED'), true);
  assert.equal(isWorkflowTaskPoolCancellation(false, 'ordinary worker failure'), false);
});
});
