import assert from 'node:assert/strict';
import {
  inspectWorkflowPngHeader,
  isWorkflowPngIendTail,
  normalizeWorkflowPngFileName
} from '../entry/src/main/ets/services/workflow/WorkflowArtifactDeliveryMath.ts';
import test, { describe } from 'node:test';

describe('workflow artifact delivery math', () => {
test('workflow artifact delivery math 模块行为保持稳定', () => {
  assert.equal(normalizeWorkflowPngFileName(), 'Lumen-风光成片.png');
  assert.equal(normalizeWorkflowPngFileName(' 雪山:全景.PNG '), '雪山-全景.png');
  assert.equal(normalizeWorkflowPngFileName('/private/task/result.png'), '-private-task-result.png');
  assert.equal(normalizeWorkflowPngFileName('....'), 'Lumen-风光成片.png');
  assert.equal(normalizeWorkflowPngFileName('x'.repeat(120)).length, 100);

  function makeHeader(width, height, bitDepth = 8, colorType = 6) {
    const bytes = new Uint8Array(29);
    bytes.set([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
    bytes.set([0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52], 8);
    bytes[16] = (width >>> 24) & 0xff;
    bytes[17] = (width >>> 16) & 0xff;
    bytes[18] = (width >>> 8) & 0xff;
    bytes[19] = width & 0xff;
    bytes[20] = (height >>> 24) & 0xff;
    bytes[21] = (height >>> 16) & 0xff;
    bytes[22] = (height >>> 8) & 0xff;
    bytes[23] = height & 0xff;
    bytes[24] = bitDepth;
    bytes[25] = colorType;
    bytes[26] = 0;
    bytes[27] = 0;
    bytes[28] = 0;
    return bytes;
  }

  const hundredMegapixelHeader = makeHeader(15000, 7000);
  assert.deepEqual(inspectWorkflowPngHeader(hundredMegapixelHeader), {
    valid: true,
    width: 15000,
    height: 7000,
    bitDepth: 8,
    colorType: 6,
    reason: ''
  });
  assert.equal(inspectWorkflowPngHeader(hundredMegapixelHeader, 28).valid, false);

  const invalidSignature = makeHeader(6000, 4000);
  invalidSignature[1] = 0;
  assert.equal(inspectWorkflowPngHeader(invalidSignature).reason, '文件内容不是 PNG');

  const invalidDimensions = makeHeader(0, 4000);
  assert.equal(inspectWorkflowPngHeader(invalidDimensions).reason, 'PNG 像素尺寸无效');

  const invalidColorMode = makeHeader(6000, 4000, 4, 6);
  assert.equal(inspectWorkflowPngHeader(invalidColorMode).reason, 'PNG 颜色或压缩参数无效');

  const iend = new Uint8Array([0, 0, 0, 0, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82]);
  assert.equal(isWorkflowPngIendTail(iend), true);
  assert.equal(isWorkflowPngIendTail(iend, 11), false);
  const corruptIend = new Uint8Array(iend);
  corruptIend[11] = 0;
  assert.equal(isWorkflowPngIendTail(corruptIend), false);
});
});
