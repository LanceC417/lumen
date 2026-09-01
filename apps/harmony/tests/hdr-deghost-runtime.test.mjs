import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import { describe, test } from 'node:test';
import { hdrDeghostWeight, hdrMotionBrightness, hdrRelativeExposureScale }
  from '../entry/src/main/ets/services/workflow/HdrExposureMath.ts';

const source = readFileSync(new URL('../entry/src/main/ets/services/workflow/HdrWorkflowExecutor.ets',
  import.meta.url), 'utf8');
const methods = source.slice(source.indexOf('  static async mergeHdrStriped('),
  source.indexOf('  static writePfm32FromRaw('));
const runtime = stripTypeScriptTypes(`class HdrWorkflowExecutor { ${methods} }\nHdrWorkflowExecutor;`);
const decode = (value) => value <= 0.04045 ? value / 12.92 : ((value + 0.055) / 1.055) ** 2.4;
const encode = (value) => value <= 0.0031308 ? value * 12.92 : 1.055 * value ** (1 / 2.4) - 0.055;

async function render(mode, strength, moving = false) {
  const reference = Uint8Array.from([128, 128, 128, 255, 128, 128, 128, 255]);
  const current = Uint8Array.from([64, 64, 64, 255, moving ? 160 : 64, moving ? 160 : 64,
    moving ? 160 : 64, 255]);
  const sources = [reference, current];
  const writes = new Map();
  const stores = sources.map((pixels) => ({ width: 2, height: 1, pixels }));
  const referenceMean = decode(128 / 255);
  const prepared = { thumbnails: [{ linearMean: referenceMean }, { linearMean: decode(64 / 255) }] };
  const scales = prepared.thumbnails.map((item) => hdrRelativeExposureScale(item.linearMean, referenceMean));
  const subject = runInNewContext(runtime, {
    Uint8Array, Float32Array, hdrDeghostWeight, hdrMotionBrightness, hdrRelativeExposureScale,
    planWorkflowStripe: () => ({ rows: 1 }),
    WorkflowExecutionError: Error,
    fileIo: {
      OpenMode: { READ_WRITE: 1, CREATE: 2, TRUNC: 4 },
      openSync(path) { writes.set(path, []); return { fd: path }; }, fsyncSync() {}, closeSync() {},
      statSync(path) { return { size: writes.get(path).reduce((sum, bytes) => sum + bytes.length, 0) }; }
    },
    WorkflowExecutionRuntimeService: {
      readRawRows(store) { return store.pixels; },
      writeAllBytes(fd, bytes) { writes.get(fd).push(Uint8Array.from(bytes)); },
      async cooperate() {}, async report() {}, assertRawSize() {}
    },
    WorkflowRasterService: {
      srgbToLinear: decode, linearToSrgb: encode,
      byte: (value) => Math.max(0, Math.min(255, Math.round(value))), assetIds: () => []
    }
  });
  const envelope = { job: { jobId: 'synthetic' } };
  const state = { outputDirectory: '/synthetic-only' };
  if (mode === 'natural') {
    await subject.mergeNaturalExposureFusionStriped({}, envelope, stores, 0, scales,
      strength, 0.5, 'result', 'diagnostic', state);
  } else {
    await subject.mergeHdrStriped({}, envelope, stores, 0, prepared, referenceMean,
      strength, 'result', 'diagnostic', state);
  }
  return { output: writes.get('result')[0], diagnostic: writes.get('diagnostic')[0] };
}

describe('真实 HDR 条带执行器的曝光归一去鬼影', () => {
  for (const mode of ['natural', 'radiance']) {
    test(`${mode}：静态不同曝光不产生运动诊断，强度 0/100 的结果一致`, async () => {
      const off = await render(mode, 0);
      const on = await render(mode, 1);
      assert.deepEqual(on.output, off.output);
      assert.equal(on.diagnostic[3], 0);
      assert.equal(on.diagnostic[7], 0);
    });
    test(`${mode}：同条带的静态区不抑制，曝光匹配后仍改变的区域有真实诊断`, async () => {
      const result = await render(mode, 1, true);
      assert.equal(result.diagnostic[3], 0);
      assert.ok(result.diagnostic[7] > 100);
    });
  }
});
