import assert from 'node:assert/strict';
import test, { describe } from 'node:test';
import { toneMapHdrChannel, toneMapHdrRgb } from '../entry/src/main/ets/services/workflow/HdrToneMapMath.ts';

describe('HDR tone map math', () => {
test('HDR shoulder compression is monotonic and keeps a fixed white asymptote', () => {
  for (const shoulder of [0.8, 1.5, 4]) {
    let previous = 0;
    for (const value of [0, 0.1, 1, 4, 16, 1_000_000]) {
      const mapped = toneMapHdrChannel(value, shoulder);
      assert.ok(mapped >= previous);
      assert.ok(mapped >= 0 && mapped < 1);
      previous = mapped;
    }
    assert.ok(toneMapHdrChannel(1_000_000, shoulder) > 0.999);
  }
});

test('HDR tone map sanitizes negative and non-finite input', () => {
  assert.equal(toneMapHdrChannel(-1, 1), 0);
  assert.equal(toneMapHdrChannel(Number.NaN, 1), 0);
  assert.equal(toneMapHdrChannel(1, 0), 1 / 1.01);
});

test('HDR彩色输出只映射Y，在需要色域压缩时仍保持共同对手色方向与通道顺序', () => {
  for (const input of [[0.6, 0.3, 0.15], [2, 0.1, 0.03], [0.05, 0.4, 8], [12, 16, 9]]) {
    for (const shoulder of [0.8, 1.5, 4]) {
      const output = [0, 0, 0];
      toneMapHdrRgb(...input, shoulder, output);
      const inputY = input[0] * 0.2126 + input[1] * 0.7152 + input[2] * 0.0722;
      const outputY = output[0] * 0.2126 + output[1] * 0.7152 + output[2] * 0.0722;
      assert.ok(Math.abs(outputY - toneMapHdrChannel(inputY, shoulder)) < 1e-12);
      assert.ok(output.every((value) => Number.isFinite(value) && value >= 0 && value <= 1));
      const opponentCross = (output[0] - output[1]) * (input[2] - input[1]) -
        (output[2] - output[1]) * (input[0] - input[1]);
      assert.ok(Math.abs(opponentCross) < 1e-12);
      for (let c = 0; c < 3; ++c) for (let d = c + 1; d < 3; ++d) {
        assert.ok((output[c] - output[d]) * (input[c] - input[d]) >= -1e-12);
      }
    }
  }
});

test('HDR中性梯度全程中性、连续单调，负值与坏样本不输出NaN', () => {
  const output = [0, 0, 0];
  for (const shoulder of [0.8, 1.5, 4]) {
    let previous = 0;
    for (let sample = 0; sample <= 4096; ++sample) {
      const value = sample / 256;
      toneMapHdrRgb(value, value, value, shoulder, output);
      assert.ok(output[0] >= previous - 1e-12);
      assert.ok(Math.abs(output[0] - output[1]) < 1e-12 && Math.abs(output[1] - output[2]) < 1e-12);
      previous = output[0];
    }
  }
  toneMapHdrRgb(NaN, -2, Infinity, 1, output);
  assert.deepEqual(output, [0, 0, 0]);
});
});
