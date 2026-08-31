import assert from 'node:assert/strict';
import test, { describe } from 'node:test';
import {
  blendRgbaMultiBand,
  estimateMultiBandBlendPeakBytes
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
});
