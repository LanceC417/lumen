import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import { evaluateHarmonySmokeLog, parseHdcTargets } from '../lib/device-smoke.mjs';

describe('DevEco/HDC 设备证据门禁', () => {
  test('目标列表拒绝空标记并保留真实设备标识', () => {
    assert.deepEqual(parseHdcTargets('\n127.0.0.1:5555\n emulator-5554 \n'),
      ['127.0.0.1:5555', 'emulator-5554']);
    assert.deepEqual(parseHdcTargets('[Empty]\n'), []);
    assert.deepEqual(parseHdcTargets('Connect server failed\n'), []);
  });
  test('调整自检只有 DONE 且 status passed 才通过', () => {
    assert.equal(evaluateHarmonySmokeLog('LumenAdjustmentSmoke BEGIN', 'adjustment-preview').status, 'pending');
    assert.equal(evaluateHarmonySmokeLog(
      'LumenAdjustmentSmoke DONE {"status":"passed"} summary=/a', 'adjustment-preview').status, 'passed');
    assert.equal(evaluateHarmonySmokeLog(
      'LumenAdjustmentSmoke DONE {"status":"failed"} summary=/a', 'adjustment-preview').status, 'failed');
  });
  test('工作流自检拒绝部分通过及任何 FATAL', () => {
    assert.equal(evaluateHarmonySmokeLog(
      'LumenWorkflowSmoke DONE passed=10 total=10 summary=/a', 'hdr').status, 'passed');
    assert.match(evaluateHarmonySmokeLog(
      'LumenWorkflowSmoke DONE passed=9 total=10 summary=/a', 'all').reason, /9\/10/);
    assert.equal(evaluateHarmonySmokeLog('LumenWorkflowSmoke FATAL timeout', 'hdr').status, 'failed');
  });
  test('F16 画布设备证据必须由专用 DONE 明确标记通过', () => {
    assert.equal(evaluateHarmonySmokeLog('LumenF16CanvasSmoke BEGIN', 'f16-canvas').status, 'pending');
    assert.equal(evaluateHarmonySmokeLog(
      'LumenF16CanvasSmoke DONE {"status":"passed"} summary=/a', 'f16-canvas').status, 'passed');
    assert.equal(evaluateHarmonySmokeLog(
      'LumenF16CanvasSmoke DONE {"status":"failed"} summary=/a', 'f16-canvas').status, 'failed');
  });
});
