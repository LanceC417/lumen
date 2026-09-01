import assert from 'node:assert/strict';
import test, { describe } from 'node:test';
import {
  createRawToneParameters,
  floatToHalf,
  halfToFloat,
  processRawF16Tile,
  processRawRgba8888Tile
} from '../entry/src/main/ets/services/raw/RawToneMath.ts';

describe('RAW tone transfer boundaries', () => {
test('binary16 正规/次正规边界允许进位，并采用 nearest-even 而非单向舍入', () => {
  const quantum = 2 ** -24;
  assert.equal(floatToHalf(1023.5 * quantum), 0x0400);
  assert.equal(floatToHalf(-1023.5 * quantum), 0x8400);
  assert.equal(floatToHalf(0.5 * quantum), 0);
  assert.equal(floatToHalf(1.5 * quantum), 2);
  assert.equal(floatToHalf(2.5 * quantum), 2);
  assert.equal(floatToHalf(1 + 2 ** -11), 0x3c00);
  assert.equal(floatToHalf(1 + 3 * 2 ** -11), 0x3c02);
  assert.equal(floatToHalf(-0), 0x8000);
});

test('全部有限 binary16 可精确往返，每对正数相邻值的中点舍入到偶数尾数', () => {
  for (let bits = 0; bits < 0x7c00; bits += 1) {
    const value = halfToFloat(bits);
    assert.equal(floatToHalf(value), bits, `positive ${bits}`);
    assert.equal(floatToHalf(-value), bits | 0x8000, `negative ${bits}`);
    if (bits < 0x7bff) {
      const midpoint = (value + halfToFloat(bits + 1)) / 2;
      const nearestEven = bits % 2 === 0 ? bits : bits + 1;
      assert.equal(floatToHalf(midpoint), nearestEven, `midpoint ${bits}`);
      assert.equal(floatToHalf(-midpoint), nearestEven | 0x8000, `negative midpoint ${bits}`);
    }
  }
});

test('工作像素的非有限/超界策略保持兼容，避免产生无穷与 NaN 图像数据', () => {
  assert.equal(floatToHalf(1e9), 0x7bff);
  assert.equal(floatToHalf(-1e9), 0xfbff);
  assert.equal(floatToHalf(Infinity), 0);
  assert.equal(floatToHalf(-Infinity), 0x8000);
  assert.equal(floatToHalf(NaN), 0);
});

test('F16 preserves linear headroom while RGBA8888 clamps only at encode', () => {
  const tone = createRawToneParameters({
    exposureEv: 1,
    temperatureKelvin: 6500,
    tint: 0,
    highlightProtection: 0
  });
  const f16Buffer = new ArrayBuffer(8);
  const f16 = new Uint16Array(f16Buffer);
  f16[0] = floatToHalf(0.75);
  f16[1] = floatToHalf(0.75);
  f16[2] = floatToHalf(0.75);
  f16[3] = floatToHalf(1);
  processRawF16Tile(f16Buffer, 1, tone);
  assert.ok(Math.abs(halfToFloat(f16[0]) - 1.5) < 0.002);

  const rgbaBuffer = new ArrayBuffer(4);
  const rgba = new Uint8Array(rgbaBuffer);
  rgba.set([225, 225, 225, 255]);
  processRawRgba8888Tile(rgbaBuffer, 1, tone);
  assert.deepEqual(Array.from(rgba), [255, 255, 255, 255]);
});
});
