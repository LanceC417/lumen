import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import test, { describe } from 'node:test';
import {
  blendRgbaMultiBand,
  estimateMultiBandBlendPeakBytes,
  planMultiBandStripes
} from '../entry/src/main/ets/services/workflow/MultiBandBlendMath.ts';

describe('multi-band blend math', () => {
test('拉普拉斯金字塔在接缝两侧保留低频过渡和高频结构', () => {
  const width = 96;
  const height = 48;
  const left = new Uint8Array(width * height * 4);
  const right = new Uint8Array(left.length);
  const mask = new Uint8Array(width * height);
  for (let y = 0; y < height; y += 1) {
    for (let x = 0; x < width; x += 1) {
      const offset = (y * width + x) * 4;
      const detail = ((x + y) % 8) < 4 ? 22 : -22;
      left[offset] = 45 + detail;
      left[offset + 1] = 70 + detail;
      left[offset + 2] = 95 + detail;
      left[offset + 3] = 255;
      right[offset] = 185 + detail;
      right[offset + 1] = 165 + detail;
      right[offset + 2] = 135 + detail;
      right[offset + 3] = 255;
      mask[y * width + x] = x < width / 2 ? 0 : 255;
    }
  }
  const output = blendRgbaMultiBand(left, right, mask, width, height, { levels: 5, maximumPixels: 20_000 });
  const channel = (x, y, c) => output[(y * width + x) * 4 + c];
  assert.ok(channel(3, 20, 0) < 80);
  assert.ok(channel(width - 4, 20, 0) > 150);
  assert.ok(channel(width / 2 - 2, 20, 0) > 65 && channel(width / 2 - 2, 20, 0) < 165);
  assert.ok(channel(width / 2 + 2, 20, 0) > 75 && channel(width / 2 + 2, 20, 0) < 175);
  assert.equal(channel(30, 12, 3), 255);
  assert.throws(() => blendRgbaMultiBand(left, right, mask, width, height,
    { levels: 5, maximumPixels: 100 }), /memory budget/);
  const estimatedBytes = estimateMultiBandBlendPeakBytes(width, height, 5);
  assert.ok(estimatedBytes > left.byteLength + right.byteLength + mask.byteLength);
  assert.throws(() => blendRgbaMultiBand(left, right, mask, width, height,
    { levels: 5, maximumPixels: 20_000, maximumBytes: estimatedBytes - 1 }), /byte memory budget/);
});

test('带halo条带在奇数尺寸和跨条带接缝上与完整金字塔一致', () => {
  for (const [width, height, maximumRows] of [[96, 257, 180], [97, 289, 192], [96, 192, 128]]) {
    const plan = planMultiBandStripes(width, height, 5, width * maximumRows);
    const left = new Uint8Array(width * height * 4);
    const right = new Uint8Array(left.length);
    const mask = new Uint8Array(width * height);
    for (let y = 0; y < height; y += 1) for (let x = 0; x < width; x += 1) {
      const pixel = y * width + x;
      left.set([40 + (x + y) % 9, 60, 80, 255], pixel * 4);
      right.set([200, 170 + (x * y) % 23, 100, 255], pixel * 4);
      mask[pixel] = y < height * 0.48 + x * 0.2 ? 0 : 255;
    }
    const full = blendRgbaMultiBand(left, right, mask, width, height,
      { levels: plan.levels, maximumPixels: width * height });
    const striped = new Uint8Array(left.length);
    for (let core = 0; core < height; core += plan.coreRows) {
      const count = Math.min(plan.coreRows, height - core);
      const start = Math.max(0, core - plan.haloRows);
      const end = Math.min(height, core + count + plan.haloRows);
      const firstPixel = start * width;
      const lastPixel = end * width;
      assert.ok((end - start) * width <= width * maximumRows);
      const output = blendRgbaMultiBand(
        left.subarray(firstPixel * 4, lastPixel * 4), right.subarray(firstPixel * 4, lastPixel * 4),
        mask.subarray(firstPixel, lastPixel), width, end - start,
        { levels: plan.levels, maximumPixels: width * maximumRows });
      striped.set(output.subarray((core - start) * width * 4, (core - start + count) * width * 4), core * width * 4);
    }
    assert.deepEqual(striped, full, `${width}×${height} 条带不能引入边界明暗跳变`);
  }
});

test('宽全景会降低金字塔层数，但halo和核心行始终保持硬内存预算', () => {
  for (const width of [6000, 16000, 30000]) {
    const plan = planMultiBandStripes(width, 4000, 5, 1_048_576);
    assert.ok(plan.coreRows > 0 && plan.haloRows > 0);
    assert.ok(width * (plan.coreRows + plan.haloRows * 2) <= 1_048_576);
  }
  assert.throws(() => planMultiBandStripes(100000, 4000, 5, 1_048_576), /too wide/);
});

test('有界取消检查不改变任何像素，且可在卷积中途而非整条带结束时停止', () => {
  const width = 257, height = 33;
  const left = Uint8Array.from({ length: width * height * 4 }, (_, i) => (i * 17) % 256);
  const right = Uint8Array.from(left, (value) => 255 - value);
  const mask = new Uint8Array(width * height).fill(137);
  const options = { levels: 5, maximumPixels: width * height };
  const expected = blendRgbaMultiBand(left, right, mask, width, height, options);
  let checkpoints = 0;
  const actual = blendRgbaMultiBand(left, right, mask, width, height, options,
    { checkpoint: () => { checkpoints++; } });
  assert.equal(Buffer.compare(actual, expected), 0);
  assert.ok(checkpoints > 100);
  // 前十次包含首幅转换；该阈值落在第一座高斯金字塔的 5×5 卷积阶段。
  let cancelledAt = 0;
  assert.throws(() => blendRgbaMultiBand(left, right, mask, width, height, options, {
    checkpoint: () => { if (++cancelledAt === 15) throw new Error('cancelled in pyramid'); }
  }), /cancelled in pyramid/);
  assert.equal(cancelledAt, 15);
});

test('同色常量场在有效域金字塔下严格恒等（正确性判据，优先于金样）', () => {
  // 旧金样只证明“与旧实现相同”，无法证明旧实现正确：修复前该内核在重叠区把
  // footprint 外的 RGBA 零值当作黑色观测，同色平场也会出现暗带与过冲亮带。
  // 因此先断言可独立推导的性质，再用金样防未来漂移。
  const width = 256;
  const height = 128;
  const left = new Uint8Array(width * height * 4);
  const right = new Uint8Array(width * height * 4);
  const mask = new Uint8Array(width * height);
  for (let y = 0; y < height; y += 1) {
    for (let x = 0; x < width; x += 1) {
      const offset = (y * width + x) * 4;
      if (x < 160) left.set([128, 128, 128, 255], offset);
      if (x >= 96) right.set([128, 128, 128, 255], offset);
      mask[y * width + x] = x < 128 ? 255 : 0;
    }
  }
  const blended = blendRgbaMultiBand(left, right, mask, width, height,
    { levels: 5, maximumPixels: width * height }, { checkpoint() {} });
  for (let pixel = 0; pixel < width * height; pixel += 1) {
    const offset = pixel * 4;
    if (blended[offset + 3] === 0) continue;
    for (let channel = 0; channel < 3; channel += 1) {
      assert.equal(blended[offset + channel], 128,
        `像素 ${pixel % width},${Math.floor(pixel / width)} 通道 ${channel} 破坏了同色恒等`);
    }
  }
});

test('覆盖率过冲分支：重建覆盖率超过 1 时不得截断后再反预乘', () => {
  // 硬蒙版 + 全不透明输入不会让重建覆盖率超过 1，因此上一条用例在修复前也能通过。
  // 这里用软蒙版跨越两张图各自的 footprint 阶跃，使拉普拉斯重建的覆盖率产生过冲：
  // 若先 clamp(coverage,0,1) 再拿它作反预乘分母，颜色会被按 1/coverage 放大。
  // 该构造在修复前的实现上最大误差为 31 码值，修复后为 0。
  const width = 128;
  const height = 64;
  const constant = 128;
  const left = new Uint8Array(width * height * 4);
  const right = new Uint8Array(width * height * 4);
  const mask = new Uint8Array(width * height);
  for (let y = 0; y < height; y += 1) {
    for (let x = 0; x < width; x += 1) {
      const offset = (y * width + x) * 4;
      if (x <= 84) left.set([constant, constant, constant, 255], offset);
      if (x >= 42) right.set([constant, constant, constant, 255], offset);
      mask[y * width + x] = Math.round(
        Math.max(0, Math.min(1, 0.5 + 0.5 * Math.sin((x + y) * 0.2))) * 255);
    }
  }
  const blended = blendRgbaMultiBand(left, right, mask, width, height,
    { levels: 5, maximumPixels: width * height }, { checkpoint() {} });
  let maximumError = 0;
  for (let pixel = 0; pixel < width * height; pixel += 1) {
    const offset = pixel * 4;
    if (blended[offset + 3] === 0) continue;
    for (let channel = 0; channel < 3; channel += 1) {
      maximumError = Math.max(maximumError, Math.abs(blended[offset + channel] - constant));
    }
  }
  assert.equal(maximumError, 0, `软蒙版下同色恒等被破坏，最大误差 ${maximumError}`);
});

test('有效域金字塔内核的固定像素金样', () => {
  // 金样锁定修复后的内核，防止后续重构静默改变输出；它不替代上面的正确性判据。
  for (const [width, height, digest] of [
    [1, 1, 'ee2ea7f19f78d4cfc078cc09cac583e43bd9d205020f8e7c39b0c0930791f897'],
    [97, 53, '15dc4a6ae2255f1cbd0f3c35e1e982e931bcea12cb9c4989facaae8da41783ae'],
    [576, 240, 'e8ee0cd52f4ec86c165383c933f4b4e11696466bb95e0e7b939c3e1c23127bd7']
  ]) {
    const left = Uint8Array.from({ length: width * height * 4 }, (_, i) => (i * 17) % 256);
    const right = Uint8Array.from(left, (value) => 255 - value);
    const result = blendRgbaMultiBand(left, right, new Uint8Array(width * height).fill(137), width, height,
      { levels: 5, maximumPixels: width * height }, { checkpoint() {} });
    assert.equal(createHash('sha256').update(result).digest('hex'), digest, `${width}×${height}`);
  }
});
});
