import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import { deflateSync } from 'node:zlib';
import { describe, test } from 'node:test';
import { hasCompleteWorkflowPngEnvelope } from '../entry/src/main/ets/services/workflow/WorkflowPngIntegrityMath.ts';
import { updateWorkflowCrc32 } from '../entry/src/main/ets/services/workflow/WorkflowStripeMath.ts';

// 运行真实 ArkTS 方法，只替换平台 ImageKit/FileIo 边界，验证故障不会破坏正式结果。
const raster = readFileSync(new URL('../entry/src/main/ets/services/workflow/WorkflowPngService.ets', import.meta.url), 'utf8');
const start = raster.indexOf('  static async writePng(');
const end = raster.lastIndexOf('\n}');
const methods = raster.slice(start, end);
const runtime = stripTypeScriptTypes(`class WorkflowPngService {\n${methods}\n}\nWorkflowPngService;`);

function chunk(type, bytes) {
  const output = Buffer.alloc(bytes.length + 12);
  output.writeUInt32BE(bytes.length, 0);
  output.write(type, 4, 'ascii');
  output.set(bytes, 8);
  output.writeUInt32BE(updateWorkflowCrc32(0, output.subarray(4, 8 + bytes.length)), 8 + bytes.length);
  return output;
}

function pngFixture() {
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(1, 0);
  ihdr.writeUInt32BE(1, 4);
  ihdr[8] = 8;
  ihdr[9] = 6;
  return Buffer.concat([
    Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]),
    chunk('IHDR', ihdr), chunk('IDAT', deflateSync(Buffer.from([0, 80, 90, 100, 255]))),
    chunk('IEND', Buffer.alloc(0))
  ]);
}

function fixture(failure = '') {
  const original = Buffer.from('previous-completed-image');
  const encoded = pngFixture();
  const files = new Map([['/result.png', original]]);
  const handles = new Map();
  const events = [];
  let nextFd = 1;
  const fileIo = {
    OpenMode: { READ_WRITE: 1, CREATE: 2, TRUNC: 4 },
    openSync(path) {
      events.push(`open:${path}`);
      files.set(path, Buffer.alloc(0));
      const fd = nextFd++;
      handles.set(fd, path);
      return { fd };
    },
    closeSync(file) { events.push('close'); handles.delete(file.fd); },
    fsyncSync() { events.push('fsync'); },
    accessSync(path) {
      if (failure === 'cleanup-access') throw new Error('injected cleanup access failure');
      return files.has(path);
    },
    statSync: (path) => ({ size: files.get(typeof path === 'number' ? handles.get(path) : path).length }),
    unlinkSync(path) {
      if (failure === 'cleanup-unlink') throw new Error('injected cleanup unlink failure');
      events.push(`unlink:${path}`); files.delete(path);
    },
    moveFileSync(from, to) {
      events.push('commit');
      assert.deepEqual(files.get(to), original, '提交前不能改写已有结果');
      files.set(to, files.get(from));
      files.delete(from);
    }
  };
  const image = {
    PixelMapFormat: { RGBA_8888: 0 }, AlphaType: { UNPREMUL: 0 },
    async createPixelMap() { return { async release() { events.push('release-pixel'); } }; },
    createImagePacker() {
      return {
        async packToFile(_pixelMap, fd) {
          events.push('pack');
          assert.deepEqual(files.get('/result.png'), original);
          const failPack = failure === 'pack' || failure.startsWith('cleanup-');
          files.set(handles.get(fd), failPack ? encoded.subarray(0, 20) : encoded);
          if (failPack) throw new Error('injected encoder failure');
        },
        async release() { events.push('release-packer'); }
      };
    }
  };
  class WorkflowExecutionError extends Error {
    constructor(code, message, recoverable) { super(message); this.code = code; this.recoverable = recoverable; }
  }
  const subject = runInNewContext(runtime, {
    fileIo, image, util: { generateRandomUUID: () => 'fixture' }, WorkflowExecutionError,
    WORKFLOW_WIDE_GAMUT_MAX_PIXELS: 12_000_000,
    hasCompleteWorkflowPngEnvelope,
    WorkflowExecutionRuntimeService: {
      readExactBytes: (path, position, length) => new Uint8Array(files.get(path).subarray(position, position + length))
    },
    ImageColorProfileService: {
      requireProfile: () => 'sRGB',
      async convertWorkingSrgbPixelMap() {},
      async verifyEncodedFile(path) {
        events.push('verify');
        assert.match(path, /\.part$/);
        assert.deepEqual(files.get('/result.png'), original);
        if (failure === 'verify') throw new Error('injected profile failure');
      }
    }
  });
  return { subject, files, events, original, encoded, handles };
}

describe('workflow PNG atomic write fault injection', () => {
  test('真实writePng在完整编码及验证后才提交', async () => {
    const state = fixture();
    await state.subject.writePng('/result.png', new Uint8Array([80, 90, 100, 255]), 1, 1, 'sRGB');
    assert.deepEqual(state.files.get('/result.png'), state.encoded);
    assert.equal(state.files.size, 1);
    assert.ok(state.events.indexOf('verify') < state.events.indexOf('commit'));
    assert.equal(state.subject.canReuseCompletedPng('/result.png', 1, 1), true);
    assert.equal(state.subject.canReuseCompletedPng('/result.png', 2, 1), false);
  });

  for (const failure of ['pack', 'verify']) {
    test(`${failure}失败清理临时文件并保留已有完成帧`, async () => {
      const state = fixture(failure);
      await assert.rejects(state.subject.writePng('/result.png', new Uint8Array(4), 1, 1, 'sRGB'), /injected/);
      assert.deepEqual(state.files.get('/result.png'), state.original);
      assert.equal(state.files.size, 1);
      assert.equal(state.events.includes('commit'), false);
    });
  }

  for (const failure of ['cleanup-access', 'cleanup-unlink']) {
    test(`${failure}不覆盖编码主错误，仍释放图像/编码器和文件句柄`, async () => {
      const state = fixture(failure);
      await assert.rejects(state.subject.writePng('/result.png', new Uint8Array(4), 1, 1, 'sRGB'),
        (error) => error.code === 'OUTPUT_ENCODE_FAILED' && /injected encoder failure/.test(error.message));
      assert.deepEqual(state.files.get('/result.png'), state.original);
      assert.equal(state.events.includes('commit'), false);
      assert.equal(state.events.includes('release-packer'), true);
      assert.equal(state.events.includes('release-pixel'), true);
      assert.equal(state.handles.size, 0);
    });
  }

  test('非空截断帧和错误尺寸不参与恢复复用', () => {
    const state = fixture();
    state.files.set('/partial.png', state.encoded.subarray(0, state.encoded.length - 8));
    assert.equal(state.subject.canReuseCompletedPng('/partial.png', 1, 1), false);
    assert.equal(state.subject.canReuseCompletedPng('/missing.png', 1, 1), false);
  });
});
