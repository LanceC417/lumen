import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import * as repairMath from '../entry/src/main/ets/services/editor/LocalRepairMath.ts';
import * as documentMath from '../entry/src/main/ets/services/editor/LocalRepairDocumentMath.ts';
import { deferred, loadRenderProduction, pixelAt } from './helpers/render-production-fixture.mjs';

// 使用当前 ImageKit SDK 的真实枚举值；两个合法解码分支表示同一个半透明橙色。
const AlphaType = { OPAQUE: 1, PREMUL: 2, UNPREMUL: 3 };
const width = 5, height = 3;
const sourcePath = '/app/files/source.png';
const visibleColor = [255, 128, 0, 128];

function fixture(decodedAlphaType, options = {}) {
  const sourcePixels = new Uint8Array(width * height * 4);
  const storedColor = options.storedColor ??
    (decodedAlphaType === AlphaType.PREMUL ? [128, 64, 0, 128] : visibleColor);
  for (let offset = 0; offset < sourcePixels.length; offset += 4) sourcePixels.set(storedColor, offset);
  sourcePixels.set([0, 0, 0, 255], (width + 3) * 4);
  const files = new Map([[sourcePath, { pixels: sourcePixels, alphaType: decodedAlphaType }]]);
  const directories = new Set(['/app/files']);
  const handles = new Map(), calls = [], packed = [], tasks = [];
  let nextFd = 1, activeTask, cancellationChecks = 0;
  const fileIo = {
    OpenMode: { READ_ONLY: 0, READ_WRITE: 1, CREATE: 2, TRUNC: 4 },
    openSync(path, mode) {
      if (mode !== 0) files.set(path, { pixels: new Uint8Array(), alphaType: AlphaType.UNPREMUL });
      assert.ok(files.has(path));
      const file = { fd: nextFd++ };
      handles.set(file.fd, path);
      return file;
    },
    closeSync(file) { assert.ok(handles.delete(file.fd)); },
    fsyncSync(fd) { assert.ok(handles.has(fd)); },
    accessSync: path => files.has(path) || directories.has(path),
    mkdirSync: path => { directories.add(path); },
    statSync: path => ({ size: files.get(path).pixels.length }),
    moveFileSync(from, to) { assert.ok(files.has(from)); files.set(to, files.get(from)); files.delete(from); },
    unlinkSync: path => { files.delete(path); }
  };
  const image = {
    PixelMapFormat: { RGBA_8888: 3 }, AlphaType, PropertyKey: { ORIENTATION: 'Orientation' },
    createImageSource(input) {
      const path = typeof input === 'number' ? handles.get(input) : input;
      assert.ok(files.has(path));
      return {
        async getImageInfo() { return { size: { width, height } }; },
        async getImageProperty() { return '1'; },
        async createPixelMap(options) {
          assert.equal(options.desiredPixelFormat, 3);
          const stored = files.get(path);
          calls.push(path === sourcePath ? 'decode-source' : 'decode-verification');
          return {
            async getImageInfo() {
              return { size: { width, height }, pixelFormat: 3, alphaType: stored.alphaType };
            },
            async readPixelsToBuffer(buffer) { new Uint8Array(buffer).set(stored.pixels); },
            async release() { calls.push('release-decoded'); }
          };
        },
        async release() { calls.push('release-source'); }
      };
    },
    async createPixelMap(buffer, config) {
      calls.push('create-output');
      await options.outputCreate?.();
      assert.equal(config.srcPixelFormat, 3);
      assert.equal(config.alphaType, AlphaType.UNPREMUL);
      return { pixels: new Uint8Array(buffer.slice(0)), alphaType: config.alphaType,
        async release() { calls.push('release-output'); } };
    },
    createImagePacker() {
      return {
        async packToFile(map, fd, options) {
          assert.equal(options.format, 'image/png');
          const snapshot = { pixels: new Uint8Array(map.pixels), alphaType: map.alphaType };
          packed.push(snapshot); files.set(handles.get(fd), snapshot);
        },
        async release() { calls.push('release-packer'); }
      };
    }
  };
  class Task {
    constructor(name, worker, ...args) {
      this.name = name; this.worker = worker; this.args = args;
      tasks.push({ name, input: new Uint8Array(args[0].slice(0)) });
    }
    setTransferList(buffers) { this.transferList = buffers; }
    onReceiveData(callback) { this.callback = callback; }
    static isCanceled() {
      cancellationChecks++;
      return cancellationChecks === options.cancelWorkerAtCheck;
    }
    static sendData(...args) { activeTask?.callback?.(...args); }
  }
  const taskpool = { Task, Priority: { HIGH: 1 },
    async execute(task) {
      calls.push(task.name); activeTask = task;
      try {
        // 平台替身执行真实 @Concurrent 函数，并模拟 ArrayBuffer 所有权转移和返回载荷。
        const args = structuredClone(task.args, { transfer: task.transferList });
        const output = task.worker(...args);
        return output instanceof ArrayBuffer ? structuredClone(output, { transfer: [output] }) : output;
      } finally { activeTask = undefined; }
    } };
  const Service = loadRenderProduction('services/editor/LocalRepairDocumentService.ets',
    'LocalRepairDocumentService', { ...repairMath, ...documentMath, image, fileIo, taskpool,
      util: { generateRandomUUID: () => 'alpha-contract' } });
  return { Service, sourcePixels, files, packed, calls, handles, tasks };
}

function request() {
  return { sourceUri: sourcePath, outputBaseName: 'alpha-contract',
    stroke: { mode: 'clone', points: [{ x: 3, y: 1 }], radius: 1,
      hardness: 1, opacity: 1, sourceOffsetX: -3, sourceOffsetY: 0 } };
}

describe('真实文档修复的解码 Alpha 格式契约', () => {
  for (const [label, alphaType] of [['UNPREMUL', AlphaType.UNPREMUL], ['PREMUL', AlphaType.PREMUL]]) {
    test(`${label} 合法输入经解码、真实工作线程计算及写出后保持相同可见颜色`, async () => {
      const f = fixture(alphaType), original = new Uint8Array(f.sourcePixels);
      // 整数位置、全强度克隆排除半像素/笔刷混合因素，只检查格式转换的边界职责。
      const result = await f.Service.repairUri({ filesDir: '/app/files' }, request());
      assert.equal(result.execution, 'TASK_POOL');
      assert.equal(result.verification, 'FULL_RGBA_SEMANTIC');
      assert.equal(f.packed.length, 1);
      assert.equal(f.packed[0].alphaType, AlphaType.UNPREMUL);
      assert.deepEqual(f.sourcePixels, original, '不能通过原地转换破坏借用的源文件像素');
      assert.ok(f.files.has(result.uri));
      assert.equal(f.handles.size, 0);
      assert.ok(f.calls.includes('lumen-local-repair'));
      assert.ok(f.calls.includes('lumen-local-repair-verify'));
      assert.deepEqual(f.tasks[0].input, original,
        '解码结果应原样转移到工作线程，不能提前在 UI 线程新增整图转换');
      // 这里校验真实 writePng 交给 ImageKit 的像素，不声称测试替身完成真实 PNG 编解码。
      assert.deepEqual(pixelAt(f.packed[0].pixels, width, 3, 1), visibleColor,
        '输出已声明非预乘格式，不能把预乘值再次当可见颜色写出');
      assert.deepEqual(pixelAt(f.packed[0].pixels, width, 4, 0), visibleColor,
        '未被笔刷覆盖的半透明像素也必须保持原有可见颜色');
    });
  }

  test('PREMUL 文档的透明零值、低 Alpha 舍入与不透明颜色都按合法存储解释', async () => {
    for (const [storedColor, expected] of [
      [[0, 0, 0, 0], [0, 0, 0, 0]],
      [[1, 2, 3, 3], [85, 170, 255, 3]],
      [[15, 99, 237, 255], [15, 99, 237, 255]]
    ]) {
      const f = fixture(AlphaType.PREMUL, { storedColor });
      await f.Service.repairUri({ filesDir: '/app/files' }, request());
      assert.deepEqual(pixelAt(f.packed[0].pixels, width, 3, 1), expected);
      assert.deepEqual(pixelAt(f.packed[0].pixels, width, 4, 0), expected);
      assert.equal(f.handles.size, 0);
    }
  });

  test('工作线程在反预乘最后检查点取消时，不执行写出，也不泄露源解码资源', async () => {
    const f = fixture(AlphaType.PREMUL, { cancelWorkerAtCheck: 2 });
    const token = f.Service.createCancelToken();
    await assert.rejects(f.Service.repairUri({ filesDir: '/app/files' }, request(), token),
      error => error.code === 'CANCELLED');
    assert.equal(f.packed.length, 0);
    assert.ok(!f.calls.includes('create-output'));
    assert.deepEqual(Array.from(f.files.keys()), [sourcePath]);
    assert.equal(f.handles.size, 0);
    assert.equal(token.activeTask, undefined);
    assert.equal(f.calls.filter(call => call === 'release-decoded').length, 1);
    assert.equal(f.calls.filter(call => call === 'release-source').length, 1);
  });

  test('Document 创建输出 PixelMap 期间取消会回收结果与临时文件，原片仍保留', async () => {
    const entered = deferred(), leave = deferred();
    const f = fixture(AlphaType.PREMUL, {
      outputCreate: async () => { entered.resolve(); await leave.promise; }
    });
    const original = new Uint8Array(f.sourcePixels), token = f.Service.createCancelToken();
    const pending = f.Service.repairUri({ filesDir: '/app/files' }, request(), token);
    await entered.promise; f.Service.cancel(token); leave.resolve();
    await assert.rejects(pending, error => error.code === 'CANCELLED');
    assert.deepEqual(Array.from(f.files.keys()), [sourcePath]);
    assert.deepEqual(f.sourcePixels, original);
    assert.equal(f.handles.size, 0);
    assert.equal(f.calls.filter(call => call === 'release-output').length, 1);
    assert.ok(!f.calls.includes('decode-verification'));
  });
});
