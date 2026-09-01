import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import * as math from '../entry/src/main/ets/services/editor/LocalRepairMath.ts';
import { deferred, loadRenderProduction, rgbaPattern } from './helpers/render-production-fixture.mjs';

const stroke = { mode: 'clone', points: [{ x: 4, y: 3 }], radius: 1,
  hardness: 1, opacity: 1, sourceOffsetX: -2, sourceOffsetY: 0 };
function fixture(options = {}) {
  const source = options.source ?? rgbaPattern(7, 5), calls = [];
  const resultMap = { async release() { calls.push('release-result'); await options.release?.(); } };
  const inputMap = {
    async getImageInfo() {
      calls.push('info'); await options.info?.();
      return { size: options.size ?? { width: 7, height: 5 }, pixelFormat: options.format ?? 3,
        alphaType: options.alphaType ?? 3 };
    },
    async readPixelsToBuffer(buffer) {
      calls.push('read'); await options.read?.(); new Uint8Array(buffer).set(source);
    },
    async release() { calls.push('release-input'); }
  };
  const image = { PixelMapFormat: { RGBA_8888: 3 }, AlphaType: { OPAQUE: 1, PREMUL: 2, UNPREMUL: 3 },
    async createPixelMap(buffer, config) {
      calls.push('create'); await options.create?.();
      assert.equal(config.alphaType, image.AlphaType.UNPREMUL); assert.equal(config.srcPixelFormat, 3);
      assert.equal(buffer.byteLength, source.byteLength);
      return resultMap;
    } };
  const Service = loadRenderProduction('services/editor/LocalRepairService.ets', 'LocalRepairService',
    { ...math, image });
  return { Service, inputMap, resultMap, source, calls };
}
const hasCode = expected => error => error.name === 'LocalRepairError' && error.code === expected;

describe('真实局部修复服务的取消时序与 PixelMap 所有权', () => {
  test('成功结果由调用方持有，输入图片不被修改或释放', async () => {
    const f = fixture(), snapshot = new Uint8Array(f.source);
    const result = await f.Service.repairPixelMap(f.inputMap, stroke);
    assert.equal(result.pixelMap, f.resultMap);
    assert.deepEqual(result.pixels, math.repairRgba8888(f.source, 7, 5, stroke).pixels);
    assert.deepEqual(f.calls, ['info', 'read', 'create']);
    assert.deepEqual(f.source, snapshot);
    await result.pixelMap.release();
    assert.deepEqual(f.calls, ['info', 'read', 'create', 'release-result']);
  });

  test('预先取消的任务不启动图片信息读取', async () => {
    const f = fixture(), token = f.Service.createCancelToken(); f.Service.cancel(token);
    await assert.rejects(f.Service.repairPixelMap(f.inputMap, stroke, token), hasCode('CANCELLED'));
    assert.deepEqual(f.calls, []);
  });

  for (const phase of ['info', 'read']) {
    test(`在 ${phase} 异步阶段取消后，不再计算或创建结果，也不释放调用方输入`, async () => {
      const entered = deferred(), leave = deferred();
      const f = fixture({ [phase]: async () => { entered.resolve(); await leave.promise; } });
      const token = f.Service.createCancelToken();
      const request = f.Service.repairPixelMap(f.inputMap, stroke, token);
      await entered.promise; f.Service.cancel(token); leave.resolve();
      await assert.rejects(request, hasCode('CANCELLED'));
      assert.deepEqual(f.calls, phase === 'info' ? ['info'] : ['info', 'read']);
    });
  }

  test('在最后一个同步 checkpoint 取消时，RGBA 入口也不能返回完成结果', () => {
    const f = fixture(), token = f.Service.createCancelToken();
    assert.throws(() => f.Service.repairRgba(f.source, 7, 5, stroke, token,
      () => f.Service.cancel(token)), hasCode('CANCELLED'));
  });

  test('结果 PixelMap 创建期间取消，必须丢弃并释放该结果而不是发布过期修复', async () => {
    const entered = deferred(), leave = deferred();
    const f = fixture({ create: async () => { entered.resolve(); await leave.promise; } });
    const token = f.Service.createCancelToken();
    const request = f.Service.repairPixelMap(f.inputMap, stroke, token);
    await entered.promise; f.Service.cancel(token); leave.resolve();
    let outcome;
    try { outcome = { result: await request }; } catch (error) { outcome = { error }; }
    assert.equal(outcome.error?.code, 'CANCELLED', '取消不能返回正常的 PixelMap 结果');
    assert.equal(outcome.result, undefined);
    assert.equal(f.calls.filter(call => call === 'release-result').length, 1);
    assert.ok(!f.calls.includes('release-input'));
  });

  test('取消后的结果释放失败仍保持取消语义，明确回收错误且不尝试重复释放', async () => {
    const entered = deferred(), leave = deferred();
    const f = fixture({ create: async () => { entered.resolve(); await leave.promise; },
      release: async () => { throw new Error('platform-release-failed'); } });
    const token = f.Service.createCancelToken();
    const request = f.Service.repairPixelMap(f.inputMap, stroke, token);
    await entered.promise; f.Service.cancel(token); leave.resolve();
    await assert.rejects(request, error => hasCode('CANCELLED')(error) && /释放/.test(error.message));
    assert.equal(f.calls.filter(call => call === 'release-result').length, 1);
    assert.ok(!f.calls.includes('release-input'));
  });

  test('PixelMap 的合法 PREMUL 输入在自有读取副本中规范化，不改借用输入', async () => {
    const source = new Uint8Array(7 * 5 * 4);
    for (let offset = 0; offset < source.length; offset += 4) source.set([128, 64, 0, 128], offset);
    const snapshot = new Uint8Array(source), f = fixture({ source, alphaType: 2 });
    const result = await f.Service.repairPixelMap(f.inputMap, stroke);
    assert.deepEqual(Array.from(result.pixels.subarray((3 * 7 + 4) * 4, (3 * 7 + 5) * 4)), [255, 128, 0, 128]);
    assert.deepEqual(source, snapshot);
    assert.ok(!f.calls.some(call => call.startsWith('release')));
    await result.pixelMap.release();
    assert.equal(f.calls.filter(call => call === 'release-result').length, 1);
  });

  for (const phase of ['info', 'read', 'create']) {
    test(`${phase} 平台错误保持稳定错误码，不接管输入所有权`, async () => {
      const f = fixture({ [phase]: async () => { throw new Error(`fault-${phase}`); } });
      await assert.rejects(f.Service.repairPixelMap(f.inputMap, stroke),
        hasCode(phase === 'create' ? 'PIXEL_MAP_CREATE_FAILED' : 'PIXEL_READ_FAILED'));
      assert.ok(!f.calls.some(call => call.startsWith('release')));
    });
  }

  test('非法像素格式和超限尺寸在分配读取缓冲之前拒绝', async () => {
    for (const [options, code] of [[{ format: 99 }, 'UNSUPPORTED_PIXEL_FORMAT'],
      [{ size: { width: 32769, height: 1 } }, 'INVALID_DIMENSIONS'],
      [{ size: { width: 8000, height: 5000 } }, 'PIXEL_LIMIT_EXCEEDED']]) {
      const f = fixture(options);
      await assert.rejects(f.Service.repairPixelMap(f.inputMap, stroke), hasCode(code));
      assert.deepEqual(f.calls, ['info']);
    }
  });
});
