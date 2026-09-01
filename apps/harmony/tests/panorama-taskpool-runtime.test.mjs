import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { describe, test } from 'node:test';
import { Worker } from 'node:worker_threads';
import { blendRgbaMultiBand, estimateMultiBandBlendPeakBytes, planMultiBandStripes }
  from '../entry/src/main/ets/services/workflow/MultiBandBlendMath.ts';
import { isWorkflowTaskPoolCancellation }
  from '../entry/src/main/ets/services/workflow/WorkflowTaskPoolMath.ts';

function code(path) {
  return stripTypeScriptTypes(readFileSync(new URL(`../entry/src/main/ets/services/workflow/${path}`, import.meta.url), 'utf8')
    .replace(/^import[\s\S]*?;\n/gm, '').replace(/^@Concurrent\s*$/gm, '').replace(/export /g, ''));
}
const taskBody = code('WorkflowTaskPoolService.ets');
const mathBody = code('MultiBandBlendMath.ts');
const panoramaBody = code('PanoramaBlendService.ets');
function load(body, name, dependencies) {
  return new Function(...Object.keys(dependencies), `${body}; return ${name};`)(...Object.values(dependencies));
}

// 用真正的 Node 工作线程替换平台调度器，执行生产 @Concurrent 函数和生产数学代码。
// 输入/结果都采用真实 transferList；不是在同一线程同步调用函数的伪并发验证。
function taskFixture() {
  const calls = [];
  const running = new Set();
  let onStarted = () => {};
  class Task {
    constructor(name, fn, ...args) {
      this.name = name; this.fn = fn; this.args = args;
      this.flag = new Int32Array(new SharedArrayBuffer(4));
    }
    setTransferList(buffers) { this.transfer = buffers; }
  }
  const pool = {
    Task, Priority: { HIGH: 1 },
    cancel(task) { Atomics.store(task.flag, 0, 1); },
    execute(task) {
      calls.push(task);
      const worker = new Worker(`
        const { parentPort, workerData } = require('node:worker_threads');
        const blend = new Function(workerData.math + ';return blendRgbaMultiBand;')();
        const taskpool = { Task: { isCanceled: () => Atomics.load(new Int32Array(workerData.flag), 0) !== 0 } };
        const fn = new Function('taskpool', 'blendRgbaMultiBand', 'return (' + workerData.fn + ');')(taskpool, blend);
        parentPort.postMessage({ ready: true });
        try {
          const result = fn(...workerData.args);
          parentPort.postMessage({ result }, [result]);
        } catch (error) { parentPort.postMessage({ error: error.message }); }
      `, { eval: true, workerData: { fn: task.fn.toString(), math: mathBody, args: task.args, flag: task.flag.buffer },
        transferList: task.transfer });
      running.add(worker);
      return new Promise((resolve, reject) => {
        worker.on('message', (message) => {
          if (message.ready) onStarted(task);
          else if (message.error) reject(new Error(message.error));
          else resolve(message.result);
        });
        worker.on('error', reject);
        worker.on('exit', (exitCode) => { running.delete(worker); if (exitCode !== 0) reject(new Error(`worker exit ${exitCode}`)); });
      });
    }
  };
  const Subject = load(taskBody, 'WorkflowTaskPoolService', {
    taskpool: pool, blendRgbaMultiBand, estimateMultiBandBlendPeakBytes, isWorkflowTaskPoolCancellation
  });
  return { Subject, calls, pool, setOnStarted: (callback) => { onStarted = callback; },
    close: async () => { await Promise.all([...running].map((worker) => worker.terminate())); } };
}

function pixels(width, height) {
  const previous = new Uint8Array(width * height * 4);
  const incoming = new Uint8Array(previous.length);
  const mask = new Uint8Array(width * height);
  for (let p = 0; p < width * height; p++) {
    previous.set([(p * 17) % 256, (p * 39) % 256, (p * 61) % 256, p % 4 < 2 ? 255 : 0], p * 4);
    incoming.set([(p * 23) % 256, (p * 41) % 256, (p * 73) % 256, p % 2 === 0 ? 255 : 0], p * 4);
    mask[p] = (p * 31) % 256;
  }
  return [previous, incoming, mask];
}
const options = (width, height) => ({ levels: 5, maximumPixels: width * height,
  maximumBytes: estimateMultiBandBlendPeakBytes(width, height, 5) });

// 独立保留迁移前的透明域规则，验证调度变化不能改动有效域与像素。
function legacyResult(previous, incoming, mask, width, height) {
  const result = blendRgbaMultiBand(previous, incoming, mask, width, height, options(width, height));
  for (let p = 0; p < width * height; p++) {
    const offset = p * 4, left = previous[offset + 3] > 0, right = incoming[offset + 3] > 0;
    if (left && !right) result.set(previous.subarray(offset, offset + 3), offset);
    if (!left && right) result.set(incoming.subarray(offset, offset + 3), offset);
    if (!left && !right) result.fill(0, offset, offset + 3);
    result[offset + 3] = left || right ? 255 : 0;
  }
  return result;
}

describe('全景多带工作线程的结果与所有权', () => {
  test('真实转移三个输入和结果，四类透明域与迁移前逐字节相同且界面心跳持续', async () => {
    const f = taskFixture();
    let ticks = 0;
    const timer = setInterval(() => { ticks++; }, 5);
    try {
      const width = 576, height = 240, inputs = pixels(width, height);
      const expected = legacyResult(...inputs, width, height);
      const token = f.Subject.createCancelToken();
      const pending = f.Subject.blendPanoramaStripeOwned(...inputs, width, height, options(width, height), token);
      assert.deepEqual(inputs.map((input) => input.byteLength), [0, 0, 0], '提交后主线程输入已实际 detach');
      const result = await pending;
      assert.equal(Buffer.compare(result, expected), 0);
      assert.equal(f.calls[0].name, 'lumen-workflow-panorama-blend');
      assert.equal(token.activeTask, undefined);
      assert.ok(ticks >= 2, `等待工作线程期间主线程心跳次数=${ticks}`);
    } finally { clearInterval(timer); await f.close(); }
  });

  test('单像素、奇数尺寸和窄条带也保持结果与紧凑返回约定', async () => {
    const f = taskFixture();
    try {
      for (const [width, height] of [[1, 1], [1, 37], [97, 53]]) {
        const inputs = pixels(width, height), expected = legacyResult(...inputs, width, height);
        const result = await f.Subject.blendPanoramaStripeOwned(...inputs, width, height, options(width, height));
        assert.equal(Buffer.compare(result, expected), 0);
        assert.equal(result.byteLength, result.buffer.byteLength);
      }
    } finally { await f.close(); }
  });

  test('共享视图、别名、预算和已取消令牌在转移前拒绝，保留调用方输入', async () => {
    const f = taskFixture();
    for (const mode of ['subarray', 'alias', 'length', 'budget', 'pixels', 'levels', 'cancelled', 'busy']) {
      const inputs = pixels(16, 16), configuration = options(16, 16), token = f.Subject.createCancelToken();
      if (mode === 'subarray') inputs[0] = new Uint8Array(inputs[0].length + 4).subarray(4);
      if (mode === 'alias') inputs[1] = inputs[0];
      if (mode === 'length') inputs[2] = new Uint8Array(10);
      if (mode === 'budget') configuration.maximumBytes--;
      if (mode === 'pixels') configuration.maximumPixels--;
      if (mode === 'levels') configuration.levels = NaN;
      if (mode === 'cancelled') token.cancelled = true;
      if (mode === 'busy') token.activeTask = {};
      const lengths = inputs.map((input) => input.byteLength);
      await assert.rejects(f.Subject.blendPanoramaStripeOwned(...inputs, 16, 16, configuration, token));
      assert.deepEqual(inputs.map((input) => input.byteLength), lengths);
    }
    assert.equal(f.calls.length, 0);
  });

  test('工作线程已经开始计算仍可中止，令牌释放且不返回部分像素', async () => {
    const f = taskFixture(), token = f.Subject.createCancelToken();
    f.setOnStarted(() => f.Subject.cancel(token));
    try {
      await assert.rejects(f.Subject.blendPanoramaStripeOwned(...pixels(576, 400), 576, 400, options(576, 400), token),
        (error) => error.code === 'WORKFLOW_TASKPOOL_CANCELLED');
      assert.equal(token.activeTask, undefined);
      assert.equal(token.cancelled, true);
    } finally { await f.close(); }
  });

  test('任务构造、transfer、执行和错误返回均归一化失败并释放令牌', async () => {
    for (const mode of ['constructor', 'transfer', 'execute', 'result']) {
      const f = taskFixture(), token = f.Subject.createCancelToken();
      if (mode === 'constructor') f.pool.Task = class { constructor() { throw new Error('constructor failed'); } };
      if (mode === 'transfer') f.pool.Task.prototype.setTransferList = () => { throw new Error('transfer failed'); };
      if (mode === 'execute') f.pool.execute = async () => { throw new Error('execute failed'); };
      if (mode === 'result') f.pool.execute = async () => new ArrayBuffer(2);
      await assert.rejects(f.Subject.blendPanoramaStripeOwned(...pixels(8, 8), 8, 8, options(8, 8), token),
        (error) => error.code === (mode === 'result' ? 'WORKFLOW_TASKPOOL_RESULT_INVALID' : 'WORKFLOW_TASKPOOL_FAILED'));
      assert.equal(token.activeTask, undefined);
    }
  });
});

function orchestrationFixture() {
  const timers = new Map(), writes = [], closed = [], pending = [];
  let serial = 0, status = 'running', acknowledgements = 0;
  const runtime = {
    cooperate: async () => {
      if (status !== 'running') { acknowledgements++; throw new Error(`stop:${status}`); }
    },
    assertJobRunning: () => { if (status !== 'running') throw new Error('stop requested'); },
    readRawRows: () => new Uint8Array(8 * 8 * 4).fill(255),
    writeAllBytes: (fd, data) => writes.push({ fd, data: data.slice() }),
    report: async () => {}, assertRawSize() {}
  };
  const Subject = load(panoramaBody, 'PanoramaBlendService', {
    WorkflowExecutionRuntimeService: runtime,
    WorkflowTaskPoolService: {
      createCancelToken: () => ({ cancelled: false }),
      cancel: (token) => { token.cancelled = true; },
      blendPanoramaStripeOwned: (...args) => new Promise((resolve, reject) => pending.push({ args, resolve, reject }))
    },
    WorkflowRasterService: { byte: Math.round, assertWorkingBytes() {}, assetIds: () => [] },
    fileIo: { OpenMode: { READ_WRITE: 1, CREATE: 2, TRUNC: 4 }, openSync: (path) => ({ fd: path }),
      closeSync: (file) => closed.push(file.fd), fsyncSync() {} },
    planMultiBandStripes, estimateMultiBandBlendPeakBytes,
    WORKFLOW_MEMORY_BUDGET_BYTES: 320 * 1024 * 1024, WORKFLOW_MAX_STRIPE_PIXELS: 1_048_576,
    mapProjectivePoint: (_pose, point) => point, panoramaSeamCurrentWeight: () => 1,
    panoramaApplyLinearGain: (value) => value,
    setInterval: (callback, interval) => { assert.equal(interval, 200); timers.set(++serial, callback); return serial; },
    clearInterval: (id) => timers.delete(id)
  });
  return { Subject, timers, writes, closed, pending, setStatus: (next) => { status = next; },
    get acknowledgements() { return acknowledgements; } };
}
const flush = async () => { for (let i = 0; i < 20; i++) await Promise.resolve(); };

describe('生产全景条带调度的停止与文件发布', () => {
  test('计算暂停期间文件不写入，完成后才接收结果；定时器和句柄收尾', async () => {
    const f = orchestrationFixture();
    const bounds = { minimumX: 0, minimumY: 0, maximumX: 7, maximumY: 7, width: 8, height: 8 };
    const store = { bounds, inversePose: [], store: { width: 8, height: 8 }, gains: { red: 1, green: 1, blue: 1 } };
    const pending = f.Subject.composePanoramaGraphStriped({}, { job: { jobId: 'job' } }, [store], '/raw', '/seam',
      bounds, 'perspective', { outputDirectory: '/scratch' });
    await flush();
    assert.equal(f.pending.length, 1); assert.equal(f.writes.length, 0); assert.equal(f.timers.size, 1);
    f.pending[0].resolve(new Uint8Array(8 * 8 * 4).fill(37));
    await pending;
    assert.equal(f.writes.length, 2); assert.equal(f.writes[0].data[0], 37);
    assert.deepEqual(f.closed, ['/raw', '/seam']); assert.equal(f.timers.size, 0);
  });

  test('完整条带计算失败或被取消时关闭两个输出句柄，禁止写入部分结果', async () => {
    for (const stop of [false, true]) {
      const f = orchestrationFixture();
      const bounds = { minimumX: 0, minimumY: 0, maximumX: 7, maximumY: 7, width: 8, height: 8 };
      const store = { bounds, inversePose: [], store: { width: 8, height: 8 }, gains: { red: 1, green: 1, blue: 1 } };
      const promise = f.Subject.composePanoramaGraphStriped({}, { job: { jobId: 'job' } }, [store], '/raw', '/seam',
        bounds, 'perspective', { outputDirectory: '/scratch' });
      await flush();
      if (stop) {
        f.setStatus('cancel-requested');
        for (const callback of f.timers.values()) callback();
      }
      f.pending[0].reject(new Error('worker interrupted'));
      await assert.rejects(promise, stop ? /stop:cancel-requested/ : /worker interrupted/);
      assert.deepEqual(f.closed, ['/raw', '/seam']); assert.equal(f.writes.length, 0); assert.equal(f.timers.size, 0);
    }
  });

  for (const status of ['pause-requested', 'cancel-requested']) {
    for (const completion of ['reject', 'resolve']) {
      test(`${status}在计算期发生且任务${completion}：只确认一次停止，不发布晚到结果`, async () => {
        const f = orchestrationFixture();
        const promise = f.Subject.blendStripeOffMainThread({}, 'job', '/scratch', ...pixels(8, 8), 8, 8, options(8, 8));
        await flush(); f.setStatus(status);
        for (const callback of f.timers.values()) callback();
        assert.equal(f.pending[0].args.at(-1).cancelled, true);
        if (completion === 'reject') f.pending[0].reject(new Error('worker cancelled'));
        else f.pending[0].resolve(new Uint8Array(256));
        await assert.rejects(promise, new RegExp(`stop:${status}`));
        assert.equal(f.acknowledgements, 1); assert.equal(f.writes.length, 0); assert.equal(f.timers.size, 0);
      });
    }
  }

  test('计算失败保留主错误，计算前停止不创建任务或轮询', async () => {
    const f = orchestrationFixture();
    const promise = f.Subject.blendStripeOffMainThread({}, 'job', '/scratch', ...pixels(8, 8), 8, 8, options(8, 8));
    await flush(); f.pending[0].reject(new Error('original worker error'));
    await assert.rejects(promise, /original worker error/); assert.equal(f.timers.size, 0);
    f.setStatus('cancel-requested');
    await assert.rejects(f.Subject.blendStripeOffMainThread({}, 'job', '/scratch', ...pixels(8, 8), 8, 8, options(8, 8)),
      /stop:cancel-requested/);
    assert.equal(f.pending.length, 1); assert.equal(f.timers.size, 0);
  });
});
