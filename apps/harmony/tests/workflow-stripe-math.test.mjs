import assert from 'node:assert/strict';
import { inflateRawSync } from 'node:zlib';
import {
  WORKFLOW_MAX_PANORAMA_OUTPUT_PIXELS,
  WORKFLOW_MEMORY_BUDGET_BYTES,
  WORKFLOW_STRIPE_WORKING_BUDGET_BYTES,
  calculateWorkflowPanoramaBounds,
  classifyWorkflowPanoramaAxis,
  createWorkflowStoredDeflateBlock,
  estimateStripedDecodePeakBytes,
  planWorkflowStripe,
  updateWorkflowAdler32,
  updateWorkflowCrc32
} from '../entry/src/main/ets/services/workflow/WorkflowStripeMath.ts';
import test, { describe } from 'node:test';

describe('workflow stripe math', () => {
test('workflow stripe math 模块行为保持稳定', () => {
  assert.ok(WORKFLOW_MAX_PANORAMA_OUTPUT_PIXELS >= 100_000_000,
    '100MP panorama acceptance requires a >=100MP striped output ceiling');

  const width = 6000;
  const height = 4000;
  const pixels24Mp = width * height;
  assert.equal(pixels24Mp, 24_000_000);

  for (const bytesPerPixel of [12, 26, 28, 40]) {
    const plan = planWorkflowStripe(width, height, bytesPerPixel);
    assert.ok(plan.rows >= 1);
    assert.ok(plan.stripePixels <= 1_048_576);
    assert.ok(plan.workingBytes <= WORKFLOW_STRIPE_WORKING_BUDGET_BYTES);
  }

  const removePeople500Frames = planWorkflowStripe(width, height, 500 * 4 + 16);
  assert.ok(removePeople500Frames.rows >= 1, '500-frame median must still get a bounded stripe');
  assert.ok(removePeople500Frames.workingBytes <= WORKFLOW_STRIPE_WORKING_BUDGET_BYTES);

  const decodePeak = estimateStripedDecodePeakBytes(width, height);
  assert.ok(decodePeak < WORKFLOW_MEMORY_BUDGET_BYTES);
  assert.equal(decodePeak, 196_176_000);

  const horizontal = calculateWorkflowPanoramaBounds([
    { x: 0, y: 0, width: 6000, height: 4000 },
    { x: 4800, y: 0, width: 6000, height: 4000 }
  ]);
  assert.equal(horizontal.pixelCount, 43_200_000);
  assert.ok(horizontal.pixelCount > 24_000_000);
  assert.ok(horizontal.pixelCount <= WORKFLOW_MAX_PANORAMA_OUTPUT_PIXELS);

  const vertical = calculateWorkflowPanoramaBounds([
    { x: 0, y: 0, width: 4000, height: 6000 },
    { x: 0, y: 4800, width: 4000, height: 6000 }
  ]);
  assert.equal(vertical.pixelCount, 43_200_000);
  assert.ok(vertical.pixelCount <= WORKFLOW_MAX_PANORAMA_OUTPUT_PIXELS);
  assert.equal(classifyWorkflowPanoramaAxis(4800, 30, 6000, 4000), 'horizontal');
  assert.equal(classifyWorkflowPanoramaAxis(30, -4800, 4000, 6000), 'vertical');

  const ascii = new TextEncoder().encode('123456789');
  assert.equal(updateWorkflowCrc32(0, ascii), 0xCBF43926);
  const firstCrc = updateWorkflowCrc32(0, ascii.subarray(0, 4));
  assert.equal(updateWorkflowCrc32(firstCrc, ascii.subarray(4)), 0xCBF43926);

  const wikipedia = new TextEncoder().encode('Wikipedia');
  assert.equal(updateWorkflowAdler32(1, wikipedia), 0x11E60398);
  const firstAdler = updateWorkflowAdler32(1, wikipedia.subarray(0, 3));
  assert.equal(updateWorkflowAdler32(firstAdler, wikipedia.subarray(3)), 0x11E60398);

  const storedPayload = new Uint8Array([0, 1, 2, 3, 254, 255]);
  const storedBlock = createWorkflowStoredDeflateBlock(storedPayload, true);
  assert.deepEqual([...inflateRawSync(storedBlock)], [...storedPayload]);
  assert.throws(() => createWorkflowStoredDeflateBlock(new Uint8Array(0), true), /length/);
});
});
