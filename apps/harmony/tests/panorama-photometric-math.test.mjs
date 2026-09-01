import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { describe, test } from 'node:test';
import { createPanoramaColorProxy, estimatePanoramaOverlapGains, panoramaApplyLinearGain,
  panoramaPhotometricProxyEdge } from '../entry/src/main/ets/services/workflow/PanoramaPhotometricMath.ts';

const decode = (value) => value <= 0.04045 ? value / 12.92 : ((value + 0.055) / 1.055) ** 2.4;
const encode = (value) => Math.round(255 * (value <= 0.0031308 ? value * 12.92 : 1.055 * value ** (1 / 2.4) - 0.055));
const transform = { h: [1, 0, 64, 0, 1, 0, 0, 0, 1] };
function fixture(gains = [1, 1, 1], contaminate = false) {
  const reference = new Uint8Array(128 * 64 * 4);
  const current = new Uint8Array(reference.length);
  for (let y = 0; y < 64; ++y) for (let x = 0; x < 128; ++x) {
    const offset = (y * 128 + x) * 4;
    const world = (worldX, channel) => 0.08 + channel * 0.03 + ((worldX * 3 + y * 7) % 29) * 0.006;
    for (let channel = 0; channel < 3; ++channel) {
      reference[offset + channel] = x < 64 ? [220, 180, 90][channel] : encode(world(x, channel));
      current[offset + channel] = x >= 64 ? [30, 110, 210][channel] : encode(world(x + 64, channel) * gains[channel]);
    }
    reference[offset + 3] = current[offset + 3] = 255;
    if (contaminate && x < 64 && y % 7 === 0) current.set([190, 55, 70, 255], offset);
  }
  return { reference, current };
}
function estimate(input) {
  return estimatePanoramaOverlapGains(createPanoramaColorProxy(input.reference, 128, 64, 192),
    createPanoramaColorProxy(input.current, 128, 64, 192), transform);
}

describe('全景同位置重叠测光，不把构图差异当颜色差异', () => {
  test('非重叠区分别偏黄/偏蓝仍得单位增益，改动非重叠内容不改变结果', () => {
    const input = fixture();
    const first = estimate(input);
    assert.ok(first.sampleCount > 100);
    assert.deepEqual(first.gains, { red: 1, green: 1, blue: 1 });
    for (let y = 0; y < 64; ++y) for (let x = 0; x < 64; ++x) input.reference.set([10, 240, 10, 255], (y * 128 + x) * 4);
    assert.deepEqual(estimate(input), first);
  });
  test('真实共同曝光和白平衡偏差在线性域恢复，不受少量运动区域污染', () => {
    for (const contaminated of [false, true]) {
      const result = estimate(fixture([0.7, 0.8, 0.6], contaminated));
      assert.ok(result.sampleCount > 100);
      [result.gains.red, result.gains.green, result.gains.blue].forEach((value, index) => {
        assert.ok(Math.abs(value - 1 / [0.7, 0.8, 0.6][index]) < 0.015);
      });
    }
  });
  test('无有效重叠、透明或剪裁样本不退回全帧均值猜色', () => {
    const { reference, current } = fixture([0.5, 0.5, 0.5]);
    const a = createPanoramaColorProxy(reference, 128, 64, 192);
    const b = createPanoramaColorProxy(current, 128, 64, 192);
    const neutral = { gains: { red: 1, green: 1, blue: 1 }, sampleCount: 0 };
    assert.deepEqual(estimatePanoramaOverlapGains(a, b, { h: [1, 0, 300, 0, 1, 0, 0, 0, 1] }), neutral);
    b.pixels.fill(255);
    assert.deepEqual(estimatePanoramaOverlapGains(a, b, transform), neutral);
    b.pixels.fill(0);
    assert.deepEqual(estimatePanoramaOverlapGains(a, b, transform), neutral);
    assert.deepEqual(estimatePanoramaOverlapGains(a, b, { h: [NaN] }), neutral);
  });
  test('线性倍率查表对照精确 sRGB 方程，不超过一个输出码值', () => {
    for (const gain of [0.25, 0.5, 1, 2, 4]) for (let input = 0; input <= 255; input += 0.5) {
      const expected = encode(Math.min(1, decode(input / 255) * gain));
      const actual = Math.round(panoramaApplyLinearGain(input, gain));
      assert.ok(Math.abs(expected - actual) <= 1, `${input}, ${gain}: ${expected} != ${actual}`);
    }
    assert.ok(panoramaApplyLinearGain(128, 2) < 180);
  });
  test('代理尺寸限制总预算，生产链采用实际pose配对并在线性光应用', () => {
    for (const frames of [2, 32, 500, 2000]) {
      const edge = panoramaPhotometricProxyEdge(frames);
      assert.ok(frames * edge * edge * 4 <= 8 * 1024 * 1024);
    }
    const executor = readFileSync(new URL('../entry/src/main/ets/services/workflow/PanoramaWorkflowService.ets', import.meta.url), 'utf8');
    const blend = readFileSync(new URL('../entry/src/main/ets/services/workflow/PanoramaBlendService.ets', import.meta.url), 'utf8');
    assert.match(executor, /estimatePanoramaOverlapGains\(proxiesByFrame\[parentIndex\]/);
    assert.match(executor, /invertProjectiveTransform\(fullPoses\[parentIndex\]\), pose/);
    assert.doesNotMatch(executor, /panoramaPhotometricGains\(/);
    assert.match(executor, /photometricWorkingSpace: 'linear-sRGB'/);
    assert.match(blend, /panoramaApplyLinearGain\(sample\[0\], store\.gains\.red\)/);
  });
});
