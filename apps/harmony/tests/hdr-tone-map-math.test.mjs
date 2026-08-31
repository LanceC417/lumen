import assert from 'node:assert/strict';
import test, { describe } from 'node:test';
import { toneMapHdrChannel } from '../entry/src/main/ets/services/workflow/HdrToneMapMath.ts';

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
});
