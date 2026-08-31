import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import { hasCompleteWorkflowPngEnvelope } from '../entry/src/main/ets/services/workflow/WorkflowPngIntegrityMath.ts';
import { updateWorkflowCrc32 } from '../entry/src/main/ets/services/workflow/WorkflowStripeMath.ts';

function envelope(width, height) {
  const header = new Uint8Array(33);
  header.set([137, 80, 78, 71, 13, 10, 26, 10]);
  const head = new DataView(header.buffer);
  head.setUint32(8, 13);
  head.setUint32(12, 0x49484452);
  head.setUint32(16, width);
  head.setUint32(20, height);
  header[24] = 8;
  header[25] = 6;
  head.setUint32(29, updateWorkflowCrc32(0, header.subarray(12, 29)));
  const trailer = new Uint8Array(12);
  const tail = new DataView(trailer.buffer);
  tail.setUint32(4, 0x49454E44);
  tail.setUint32(8, updateWorkflowCrc32(0, trailer.subarray(4, 8)));
  return { header, trailer };
}

describe('workflow PNG completion envelope', () => {
  test('尺寸一致的完整PNG封套允许恢复，非空但缺尾部的文件不允许复用', () => {
    const { header, trailer } = envelope(640, 480);
    assert.equal(hasCompleteWorkflowPngEnvelope(header, trailer, 4096, 640, 480), true);
    assert.equal(hasCompleteWorkflowPngEnvelope(header, new Uint8Array(12), 2048, 640, 480), false);
    assert.equal(hasCompleteWorkflowPngEnvelope(header, trailer, 4096, 641, 480), false);
    assert.equal(hasCompleteWorkflowPngEnvelope(header, trailer, 32, 640, 480), false);
  });

  test('损坏的IHDR/IEND校验和不得被当成完整帧', () => {
    const { header, trailer } = envelope(640, 480);
    const corruptHeader = header.slice();
    corruptHeader[29] ^= 1;
    assert.equal(hasCompleteWorkflowPngEnvelope(corruptHeader, trailer, 4096, 640, 480), false);
    trailer[11] ^= 1;
    assert.equal(hasCompleteWorkflowPngEnvelope(header, trailer, 4096, 640, 480), false);
  });
});
