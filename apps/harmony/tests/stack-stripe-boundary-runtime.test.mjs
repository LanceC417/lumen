import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import * as stackMath from '../entry/src/main/ets/services/workflow/StackModeMath.ts';
import * as stripeMath from '../entry/src/main/ets/services/workflow/WorkflowStripeMath.ts';
import { fuseWorkflowStackStripe } from '../entry/src/main/ets/services/workflow/WorkflowTaskPoolMath.ts';
import { loadRenderProduction, pixelAt, rgbaPattern } from './helpers/render-production-fixture.mjs';

const options = { outlierRejection: 60, motionSmoothing: 100,
  objectSensitivity: 70, trailGapRepairRadius: 1 };
const Raster = loadRenderProduction('services/workflow/WorkflowRasterService.ets', 'WorkflowRasterService',
  stripeMath);

function fixture(frames, width, height, maximumRows, fault = {}) {
  const calls = [], output = new Uint8Array(width * height * 4), readRequests = [], plans = [], writes = [];
  let writeOffset = 0, cooperations = 0, reports = 0, closed = 0;
  const stores = frames.map((_frame, index) => ({ path: `frame-${index}`, width, height }));
  const runtime = {
    readRawRows(store, start, count) {
      calls.push('read'); readRequests.push({ start, count });
      if (fault.read) throw new Error('读取条带失败');
      assert.ok(start >= 0 && start + count <= height, '源图范围之外不能作为 halo 读取');
      const frame = frames[stores.indexOf(store)];
      return new Uint8Array(frame.subarray(start * width * 4, (start + count) * width * 4));
    },
    async cooperate() {
      calls.push('cooperate'); cooperations++;
      if (cooperations === fault.cancelCooperation) throw new Error('工作流已取消');
    },
    writeAllBytes(fd, bytes) {
      calls.push('write'); assert.equal(fd, 41);
      if (fault.write) throw new Error('写入条带失败');
      writes.push({ start: writeOffset, length: bytes.length });
      output.set(bytes, writeOffset); writeOffset += bytes.length;
    },
    async report() {
      calls.push('report'); reports++;
      if (reports === fault.cancelReport) throw new Error('工作流已取消');
    },
    assertRawSize(path, w, h, channels) {
      calls.push('verify'); assert.equal(path, '/scratch/result.rgba');
      assert.equal(writeOffset, w * h * channels);
    }
  };
  const fileIo = { OpenMode: { READ_WRITE: 1, CREATE: 2, TRUNC: 4 },
    openSync() { calls.push('open'); return { fd: 41 }; },
    closeSync(file) { calls.push('close'); assert.equal(file.fd, 41); closed++; },
    fsyncSync(fd) { calls.push('fsync'); assert.equal(fd, 41); }
  };
  const taskpool = {
    createCancelToken: () => ({ cancelled: false }),
    cancel: token => { token.cancelled = true; },
    // 这里只替换线程运输；工作线程的融合计算仍执行真实生产纯函数。
    async fuseStackStripe(samples, w, h, request) {
      calls.push('taskpool'); return fuseWorkflowStackStripe(samples, w, h, request);
    }
  };
  const Executor = loadRenderProduction('services/workflow/StackWorkflowExecutor.ets', 'StackWorkflowExecutor', {
    ...stackMath, ...stripeMath, WorkflowRasterService: Raster,
    WorkflowExecutionRuntimeService: runtime, fileIo, WorkflowTaskPoolService: taskpool,
    WorkflowJobService: { shouldStop: () => false },
    // 使用生产内存规划公式，只收紧预算来稳定覆盖不同设备上真实可发生的条带切分。
    planWorkflowStripe: (w, h, bytesPerPixel, maximumBytes, haloRows = 0) => {
      const budget = fault.workingBudgetBytes ?? Math.min(maximumBytes,
        w * Math.min(h, maximumRows + haloRows * 2) * bytesPerPixel);
      const plan = stripeMath.planWorkflowStripe(w, h, bytesPerPixel, budget, haloRows);
      plans.push({ ...plan, bytesPerPixel, haloRows, budget });
      return plan;
    }
  });
  const envelope = { job: { jobId: 'stripe-test' }, task: { parameters: {} },
    assetSet: { assets: stores.map((_, index) => ({ assetId: `asset-${index}` })) } };
  const state = { outputDirectory: '/scratch' };
  return { output, calls, readRequests, plans, writes,
    get closed() { return closed; }, get writtenBytes() { return writeOffset; },
    run: (method, intent, parameters = {}) => Executor.stackStriped({}, envelope, stores,
      '/scratch/result.rgba', method, state, intent, 0, { ...options, ...parameters }) };
}

function trailFixture(width, height) {
  const source = new Uint8Array(width * height * 4);
  for (let index = 0; index < width * height; index++) source[index * 4 + 3] = 255;
  // 第 7 行在 8 行条带末尾，但它不是图像边缘；第 6/8 行为相同轨迹的两端。
  source.set([160, 200, 240, 255], (6 * width + 3) * 4);
  source.set([160, 200, 240, 255], (8 * width + 3) * 4);
  return source;
}

describe('真实堆栈执行器的条带边界与中断', () => {
  for (const frameCount of [2, 25]) {
    test(`${frameCount} 帧星轨断点跨条带时仍修补，内存分块不改变图像结果`, async () => {
      const width = 7, height = 16, source = trailFixture(width, height);
      const frames = Array.from({ length: frameCount }, () => new Uint8Array(source));
      const full = fixture(frames, width, height, height);
      const striped = fixture(frames, width, height, 8);
      await full.run('maximum', 'light-trails');
      await striped.run('maximum', 'light-trails');
      assert.deepEqual(pixelAt(full.output, width, 3, 7), [160, 200, 240, 255]);
      assert.deepEqual(pixelAt(striped.output, width, 3, 7), [160, 200, 240, 255],
        '两端都存在的星轨断口不能仅因落在内部条带边缘就跳过修补');
      assert.deepEqual(striped.output, full.output);
      assert.equal(striped.closed, 1);
      assert.equal(striped.writtenBytes, width * height * 4);
      assert.equal(striped.plans[0].rows, 8, '旧回归仍须让第 7 行落在核心条带末尾');
      assert.ok(striped.readRequests.some(request => request.start === 0 && request.count === 9));
      assert.ok(striped.readRequests.some(request => request.start === 7 && request.count === 9));
    });

    test(`${frameCount} 帧无空间后处理的离群值降噪不受条带切分影响且不修改源图`, async () => {
      const width = 9, height = 13;
      const frames = Array.from({ length: frameCount }, (_, frame) => {
        const pixels = rgbaPattern(width, height);
        for (let offset = 0; offset < pixels.length; offset += 4) {
          pixels[offset] = 80 + frame % 3;
          pixels[offset + 1] = 100 + frame % 3;
          pixels[offset + 2] = 120 + frame % 3;
        }
        return pixels;
      });
      const snapshots = frames.map(frame => new Uint8Array(frame));
      const full = fixture(frames, width, height, height), striped = fixture(frames, width, height, 3);
      await full.run('average', 'denoise'); await striped.run('average', 'denoise');
      assert.deepEqual(striped.output, full.output);
      assert.deepEqual(frames, snapshots);
      assert.equal(striped.closed, 1);
    });
  }

  for (const frameCount of [2, 25]) for (const radius of [2, 3]) {
    for (const dx of [-1, 0, 1]) {
      test(`${frameCount} 帧半径 ${radius} 的${dx === 0 ? '竖向' : '斜向'}补缝在单核心行条带与整图逐字节一致（dx=${dx}）`, async () => {
        const width = 11, height = 19, x = 5, y = 8;
        const frames = Array.from({ length: frameCount }, () => {
          const pixels = new Uint8Array(width * height * 4);
          for (let offset = 3; offset < pixels.length; offset += 4) pixels[offset] = 255;
          return pixels;
        });
        // 两端来自不同原帧，目标颜色用双端点的手算均值断言，不复制补缝实现充当 oracle。
        frames[0].set([160, 200, 240, 255], ((y - radius) * width + x - dx * radius) * 4);
        frames.at(-1).set([200, 160, 220, 255], ((y + radius) * width + x + dx * radius) * 4);
        const before = frames.map(frame => new Uint8Array(frame));
        const full = fixture(frames, width, height, height), striped = fixture(frames, width, height, 1);
        await full.run('maximum', 'light-trails', { trailGapRepairRadius: radius });
        await striped.run('maximum', 'light-trails', { trailGapRepairRadius: radius });
        assert.deepEqual(pixelAt(full.output, width, x, y), [180, 180, 230, 255]);
        assert.deepEqual(pixelAt(striped.output, width, x, y), [180, 180, 230, 255]);
        assert.deepEqual(striped.output, full.output);
        assert.deepEqual(frames, before);
        assert.equal(striped.plans[0].rows, 1);
        assert.equal(striped.writes.length, height);
        striped.writes.forEach((write, row) => assert.deepEqual(write,
          { start: row * width * 4, length: width * 4 }, '邻域不重复写出，也不遗漏核心行'));
        const plan = striped.plans[0];
        assert.equal(plan.haloRows, radius);
        assert.equal(plan.bytesPerPixel, frameCount <= 24 ? frameCount * 8 + 20 : 20);
        assert.equal(plan.workingBytes, width * (1 + 2 * radius) * plan.bytesPerPixel);
        for (const read of striped.readRequests) {
          assert.ok(read.count * width * plan.bytesPerPixel <= plan.budget);
        }
        assert.ok(striped.readRequests.some(read => read.start === 0 && read.count === 1 + radius));
        assert.ok(striped.readRequests.some(read => read.start === height - radius - 1 && read.count === radius + 1));
      });
    }
  }

  test('图片比补缝窗口更窄或更矮时不读取伪邻域，单行预算仍能处理', async () => {
    for (const [width, height] of [[1, 19], [2, 19], [5, 19], [11, 1], [11, 2], [11, 5]]) {
      for (const frameCount of [2, 25]) {
        const source = rgbaPattern(width, height);
        const frames = Array.from({ length: frameCount }, () => new Uint8Array(source));
        const f = fixture(frames, width, height, 1);
        await f.run('maximum', 'light-trails', { trailGapRepairRadius: 3 });
        assert.deepEqual(f.output, source);
        assert.equal(f.plans[0].haloRows, 0);
        assert.ok(f.readRequests.every(read => read.count === 1));
      }
    }
  });

  test('半径归零不预留邻域，条带边界不暗中执行断点修补', async () => {
    const source = trailFixture(7, 16);
    for (const frameCount of [2, 25]) {
      const f = fixture(Array.from({ length: frameCount }, () => new Uint8Array(source)), 7, 16, 1);
      await f.run('maximum', 'light-trails', { trailGapRepairRadius: 0 });
      assert.deepEqual(f.output, source);
      assert.equal(f.plans[0].haloRows, 0);
      assert.ok(f.readRequests.every(read => read.count === 1));
    }
  });

  test('确定性纹理在不同条带划分下不变，真实图片最外侧半径行保持原有边界语义', async () => {
    const width = 13, height = 23, source = rgbaPattern(width, height);
    for (const frameCount of [2, 25]) for (const radius of [1, 2, 3]) {
      const frames = Array.from({ length: frameCount }, () => new Uint8Array(source));
      const full = fixture(frames, width, height, height);
      await full.run('maximum', 'light-trails', { trailGapRepairRadius: radius });
      for (const coreRows of [1, 2, 3, 5, 7]) {
        const striped = fixture(frames, width, height, coreRows);
        await striped.run('maximum', 'light-trails', { trailGapRepairRadius: radius });
        assert.deepEqual(striped.output, full.output,
          `帧=${frameCount}，半径=${radius}，核心行=${coreRows}`);
        for (let y = 0; y < height; y++) if (y < radius || y >= height - radius) {
          assert.deepEqual(striped.output.subarray(y * width * 4, (y + 1) * width * 4),
            source.subarray(y * width * 4, (y + 1) * width * 4));
        }
      }
    }
  });

  test('带邻域星轨在首个核心行写出后取消，不重复写邻域或开始下一个核心行', async () => {
    const width = 11, height = 19;
    for (const frameCount of [2, 25]) {
      const frames = Array.from({ length: frameCount }, () => rgbaPattern(width, height));
      const f = fixture(frames, width, height, 1, { cancelReport: 1 });
      await assert.rejects(f.run('maximum', 'light-trails', { trailGapRepairRadius: 3 }), /工作流已取消/);
      assert.deepEqual(f.writes, [{ start: 0, length: width * 4 }]);
      assert.equal(f.readRequests.length, frameCount);
      assert.ok(f.readRequests.every(read => read.start === 0 && read.count === 4));
      assert.equal(f.closed, 1);
      assert.ok(!f.calls.includes('fsync'));
      assert.ok(!f.calls.includes('verify'));
    }
  });

  test('邻域无法纳入预算时在创建输出之前拒绝，不降级为缺邻域结果', async () => {
    const width = 11, height = 19;
    const f = fixture([rgbaPattern(width, height), rgbaPattern(width, height)], width, height, 1,
      { workingBudgetBytes: width * 36 * 6 });
    await assert.rejects(f.run('maximum', 'light-trails', { trailGapRepairRadius: 3 }), /完整邻域/);
    assert.equal(f.writtenBytes, 0);
    assert.equal(f.closed, 0);
    assert.ok(!f.calls.includes('open'));
    assert.equal(f.readRequests.length, 0);
  });

  test('24MP 条带含双份 TaskPool 输入、补缝邻域后仍不超过 56MiB 与像素上限', () => {
    for (const frameCount of [2, 24, 25, 500]) for (const radius of [0, 1, 2, 3]) {
      const bytesPerPixel = frameCount <= 24 ? frameCount * 8 + 20 : 20;
      const plan = stripeMath.planWorkflowStripe(6000, 4000, bytesPerPixel,
        stripeMath.WORKFLOW_STRIPE_WORKING_BUDGET_BYTES, radius);
      assert.ok(plan.rows > 0);
      assert.equal(plan.stripePixels, 6000 * (plan.rows + 2 * radius));
      assert.equal(plan.workingBytes, plan.stripePixels * bytesPerPixel);
      assert.ok(plan.workingBytes <= 56 * 1024 * 1024);
      assert.ok(plan.stripePixels <= stripeMath.WORKFLOW_MAX_STRIPE_PIXELS);
    }
    const allRows = stripeMath.planWorkflowStripe(11, 7, 36, 11 * 7 * 36, 3);
    assert.equal(allRows.rows, 7, '整图已在预算内时不必因 halo 额外拆条带');
    assert.equal(allRows.workingBytes, 11 * 7 * 36);
    for (const radius of [-1, 1.5, Number.NaN, Number.POSITIVE_INFINITY]) {
      assert.throws(() => stripeMath.planWorkflowStripe(11, 19, 36, 10_000, radius), /invalid/);
    }
  });

  test('原生线程入口和大序列路径的长曝光均值都符合手算，并保持未缩放 alpha', async () => {
    const width = 5, height = 9;
    for (const frameCount of [2, 26]) {
      const frames = Array.from({ length: frameCount }, (_, index) => {
        const pixels = new Uint8Array(width * height * 4);
        for (let offset = 0; offset < pixels.length; offset += 4) {
          pixels.set(index % 2 === 0 ? [20, 40, 60, 255] : [100, 120, 140, 255], offset);
        }
        return pixels;
      });
      const f = fixture(frames, width, height, 4);
      await f.run('average', 'long-exposure', { motionSmoothing: 50 });
      for (let y = 0; y < height; y++) for (let x = 0; x < width; x++) {
        assert.deepEqual(pixelAt(f.output, width, x, y), [40, 60, 80, 255]);
      }
    }
  });

  test('读取来源条带后取消时不写出当前未完成条带，目标句柄只关闭一次', async () => {
    for (const count of [2, 25]) {
      const frames = Array.from({ length: count }, () => rgbaPattern(7, 9));
      const f = fixture(frames, 7, 9, 3, { cancelCooperation: 1 });
      await assert.rejects(f.run('average', 'denoise'), /工作流已取消/);
      assert.equal(f.writtenBytes, 0);
      assert.equal(f.closed, 1);
      assert.ok(!f.calls.includes('fsync'));
      assert.ok(!f.calls.includes('verify'));
    }
  });

  test('条带已写入后取消，不继续读取下一条带或把局部输出标记为完整', async () => {
    const frames = [rgbaPattern(7, 9), rgbaPattern(7, 9)];
    const f = fixture(frames, 7, 9, 3, { cancelReport: 1 });
    await assert.rejects(f.run('average', 'denoise'), /工作流已取消/);
    assert.equal(f.writtenBytes, 7 * 3 * 4);
    assert.ok(f.readRequests.every(request => request.start === 0));
    assert.equal(f.closed, 1);
    assert.ok(!f.calls.includes('verify'));
  });

  for (const phase of ['read', 'write']) {
    test(`${phase} I/O 故障关闭本次目标，不执行成功长度确认`, async () => {
      const f = fixture([rgbaPattern(7, 9), rgbaPattern(7, 9)], 7, 9, 3, { [phase]: true });
      await assert.rejects(f.run('maximum', 'light-trails'), /条带失败/);
      assert.equal(f.closed, 1);
      assert.ok(!f.calls.includes('verify'));
      assert.ok(!f.calls.includes('fsync'));
    });
  }
});
