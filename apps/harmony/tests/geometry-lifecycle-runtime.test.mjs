import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import * as math from '../entry/src/main/ets/services/render/GeometryMath.ts';
import { loadRenderProduction, rgbaPattern } from './helpers/render-production-fixture.mjs';

const GeometryPipelineError = loadRenderProduction('models/GeometryContracts.ets', 'GeometryPipelineError');
const hasCode = code => error => error instanceof GeometryPipelineError && error.code === code;

function fixture(options = {}) {
  const calls = [], pixels = rgbaPattern(7, 5), owned = { file: 0, source: 0, decoded: 0, result: 0 };
  const fail = phase => { if (options.fail === phase) throw new Error(`故障注入 ${phase}`); };
  const inputMap = {
    async getImageInfo() {
      calls.push('decoded-info'); fail('decoded-info');
      return { size: { width: 7, height: 5 }, pixelFormat: options.pixelFormat ?? 3 };
    },
    async readPixelsToBuffer(buffer) {
      calls.push('read'); fail('read'); new Uint8Array(buffer).set(pixels);
    },
    async release() { calls.push('release-decoded'); owned.decoded--; fail('release-decoded'); }
  };
  const source = {
    async getImageInfo(index) {
      calls.push('source-info'); assert.equal(index, 0); fail('source-info');
      return { size: options.size ?? { width: 7, height: 5 } };
    },
    async createPixelMap(config) {
      calls.push('decode'); fail('decode');
      assert.equal(config.desiredPixelFormat, 3); assert.equal(config.editable, false);
      owned.decoded++; return inputMap;
    },
    async release() { calls.push('release-source'); owned.source--; fail('release-source'); }
  };
  const resultMap = { async release() { calls.push('release-result'); owned.result--; } };
  const image = { PixelMapFormat: { RGBA_8888: 3 }, AlphaType: { UNPREMUL: 2 },
    createImageSource(fd) {
      calls.push('source'); assert.equal(fd, 17); fail('source');
      if (options.noSource) return undefined;
      owned.source++; return source;
    },
    async createPixelMap(buffer, config) {
      calls.push('create'); fail('create');
      assert.equal(config.alphaType, 2); assert.equal(config.srcPixelFormat, 3);
      assert.equal(buffer.byteLength, config.size.width * config.size.height * 4);
      owned.result++; return resultMap;
    } };
  const fileIo = { OpenMode: { READ_ONLY: 1 },
    accessSync(uri) { calls.push('access'); assert.equal(uri, '/source.png'); return options.exists ?? true; },
    openSync(uri, mode) {
      calls.push('open'); assert.equal(uri, '/source.png'); assert.equal(mode, 1); fail('open');
      owned.file++; return { fd: 17 };
    },
    closeSync(file) {
      calls.push('close'); assert.equal(file.fd, 17); owned.file--; fail('close');
    } };
  const Service = loadRenderProduction('services/render/GeometryPipelineService.ets', 'GeometryPipelineService',
    { ...math, image, fileIo, GeometryPipelineError });
  return { Service, calls, owned, pixels, inputMap, resultMap };
}

describe('真实几何管线的解码与资源所有权', () => {
  test('URI 成功路径精确释放内部三种资源，只把新结果所有权交给调用者', async () => {
    const f = fixture(), original = new Uint8Array(f.pixels);
    const result = await f.Service.transformUri({ sourceUri: '/source.png' });
    assert.equal(result.pixelMap, f.resultMap);
    assert.deepEqual(result.pixels, original);
    assert.deepEqual(f.pixels, original);
    assert.deepEqual(f.calls, ['access', 'open', 'source', 'source-info', 'decode', 'decoded-info',
      'read', 'create', 'release-decoded', 'release-source', 'close']);
    assert.deepEqual(f.owned, { file: 0, source: 0, decoded: 0, result: 1 });
    await result.pixelMap.release();
    assert.deepEqual(f.owned, { file: 0, source: 0, decoded: 0, result: 0 });
  });

  test('直接 PixelMap 入口不释放调用方输入，实际几何像素与独立 180° 置换一致', async () => {
    const f = fixture();
    const result = await f.Service.transformPixelMap(f.inputMap, { rotationDegrees: 180 });
    const expected = new Uint8Array(f.pixels.length);
    for (let index = 0; index < 35; index++) {
      expected.set(f.pixels.subarray((34 - index) * 4, (35 - index) * 4), index * 4);
    }
    assert.deepEqual(result.pixels, expected);
    assert.deepEqual(f.calls, ['decoded-info', 'read', 'create']);
    await result.pixelMap.release();
  });

  test('缺失文件、文件打开失败与解码器未创建时，不泄漏或重复关闭句柄', async () => {
    for (const [options, code, calls] of [
      [{ exists: false }, 'SOURCE_MISSING', ['access']],
      [{ fail: 'open' }, 'SOURCE_DECODE_FAILED', ['access', 'open']],
      [{ fail: 'source' }, 'SOURCE_DECODE_FAILED', ['access', 'open', 'source', 'close']],
      [{ noSource: true }, 'SOURCE_DECODE_FAILED', ['access', 'open', 'source', 'close']]
    ]) {
      const f = fixture(options);
      await assert.rejects(f.Service.transformUri({ sourceUri: '/source.png' }), hasCode(code));
      assert.deepEqual(f.calls, calls);
      assert.deepEqual(f.owned, { file: 0, source: 0, decoded: 0, result: 0 });
    }
  });

  for (const [phase, code, decoded] of [
    ['source-info', 'SOURCE_DECODE_FAILED', false], ['decode', 'SOURCE_DECODE_FAILED', false],
    ['decoded-info', 'PIXEL_READ_FAILED', true], ['read', 'PIXEL_READ_FAILED', true],
    ['create', 'PIXEL_MAP_CREATE_FAILED', true]
  ]) {
    test(`${phase} 异步失败仍释放此前真正取得的资源，保留业务错误码`, async () => {
      const f = fixture({ fail: phase });
      await assert.rejects(f.Service.transformUri({ sourceUri: '/source.png' }), hasCode(code));
      assert.equal(f.calls.filter(call => call === 'release-decoded').length, decoded ? 1 : 0);
      assert.equal(f.calls.filter(call => call === 'release-source').length, 1);
      assert.equal(f.calls.filter(call => call === 'close').length, 1);
      assert.deepEqual(f.owned, { file: 0, source: 0, decoded: 0, result: 0 });
    });
  }

  test('源尺寸超限时在解码与 RGBA 分配前拒绝，同时释放 ImageSource 和文件', async () => {
    for (const [size, code] of [[{ width: 0, height: 5 }, 'INVALID_DIMENSIONS'],
      [{ width: 32769, height: 1 }, 'INVALID_DIMENSIONS'],
      [{ width: 8000, height: 5000 }, 'PIXEL_LIMIT_EXCEEDED']]) {
      const f = fixture({ size });
      await assert.rejects(f.Service.transformUri({ sourceUri: '/source.png' }), hasCode(code));
      assert.deepEqual(f.calls, ['access', 'open', 'source', 'source-info', 'release-source', 'close']);
      assert.deepEqual(f.owned, { file: 0, source: 0, decoded: 0, result: 0 });
    }
  });

  test('错误像素格式不能按 RGBA 误读，URI 入口仍负责释放其内部解码结果', async () => {
    const f = fixture({ pixelFormat: 99 });
    await assert.rejects(f.Service.transformUri({ sourceUri: '/source.png' }),
      hasCode('UNSUPPORTED_PIXEL_FORMAT'));
    assert.ok(!f.calls.includes('read'));
    assert.ok(!f.calls.includes('create'));
    assert.deepEqual(f.owned, { file: 0, source: 0, decoded: 0, result: 0 });
  });

  test('某个清理步骤抛错不能阻止后续清理，成功结果仍由调用者持有', async () => {
    for (const phase of ['release-decoded', 'release-source', 'close']) {
      const f = fixture({ fail: phase });
      const result = await f.Service.transformUri({ sourceUri: '/source.png' });
      assert.deepEqual(f.calls.slice(-3), ['release-decoded', 'release-source', 'close']);
      assert.deepEqual(f.owned, { file: 0, source: 0, decoded: 0, result: 1 });
      assert.equal(result.pixelMap, f.resultMap);
      await result.pixelMap.release();
    }
  });

  test('非零 byteOffset 的有效像素视图不会把前后哨兵字节当成图像', () => {
    const f = fixture(), backing = new Uint8Array(f.pixels.length + 16).fill(231);
    const input = backing.subarray(8, backing.length - 8); input.set(f.pixels);
    const result = f.Service.transformRgba({ pixels: input, width: 7, height: 5 });
    assert.deepEqual(result.pixels, f.pixels);
    assert.notEqual(result.pixels.buffer, backing.buffer);
    assert.ok(backing.subarray(0, 8).every(value => value === 231));
    assert.ok(backing.subarray(backing.length - 8).every(value => value === 231));
  });
});
