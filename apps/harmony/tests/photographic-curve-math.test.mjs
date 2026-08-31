import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import {
  constrainPhotographicCurveOutput,
  createPhotographicCurveLut,
  normalizePhotographicMasterCurve,
  samplePhotographicCurve
} from '../entry/src/main/ets/services/render/PhotographicCurveMath.ts';

const identity = [{ input: 0, output: 0 }, { input: 1, output: 1 }];
const points = (...outputs) => [
  { input: 0, output: 0 },
  ...outputs.map((output, index) => ({ input: (index + 1) / (outputs.length + 1), output })),
  { input: 1, output: 1 }
];

describe('photographic master curve v2', () => {
  test('identity is precise at every 12-bit LUT sample, including black and white', () => {
    const lut = createPhotographicCurveLut(identity);
    assert.equal(lut.length, 4096);
    assert.equal(lut[0], 0);
    assert.equal(lut[4095], 1);
    for (let index = 0; index < lut.length; index += 1) {
      assert.ok(Math.abs(lut[index] - index / 4095) < 3e-8);
    }
  });

  test('72% shadow / 50% midpoint fold repairs to the nearest isotonic outputs without mutating source', () => {
    const source = points(0.72, 0.5, 0.75);
    const original = structuredClone(source);
    const repaired = normalizePhotographicMasterCurve(source);
    assert.deepEqual(source, original);
    assert.equal(repaired[1].output, 0.61);
    assert.equal(repaired[2].output, 0.61);
    assert.equal(repaired[3].output, 0.75);
    const lut = createPhotographicCurveLut(source);
    for (let index = 1; index < lut.length; index += 1) assert.ok(lut[index] >= lut[index - 1]);
  });

  test('normalization is finite, ordered, deterministic and idempotent for malformed input', () => {
    const source = [
      { input: 1, output: -2 }, { input: 0.75, output: 5 },
      { input: 0.25, output: -2 }, { input: 0.25, output: 0.6 },
      { input: NaN, output: 0.2 }, { input: 0.4, output: Infinity },
      { input: 0.5, output: 0.2 }, { input: -1, output: 0.3 }
    ];
    const repaired = normalizePhotographicMasterCurve(source);
    assert.deepEqual(repaired, points(0.4, 0.4, 1));
    assert.deepEqual(normalizePhotographicMasterCurve(repaired), repaired);
    assert.deepEqual(normalizePhotographicMasterCurve([]), identity);
    assert.equal(createPhotographicCurveLut([], NaN).length, 4096);
    assert.equal(createPhotographicCurveLut([], -1).length, 2);
  });

  test('editing a node respects latest neighbors, while exact endpoints remain anchored', () => {
    assert.equal(constrainPhotographicCurveOutput(points(0.25, 0.5, 0.75), 0.25, 0.72), 0.5);
    assert.equal(constrainPhotographicCurveOutput(points(0.4, 0.5, 0.7), 0.5, 0.2), 0.4);
    assert.equal(constrainPhotographicCurveOutput(points(0.4, 0.5, 0.7), 0.5, 0.9), 0.7);
    assert.equal(constrainPhotographicCurveOutput(points(0.4, 0.5, 0.7), 0.5, NaN), 0.5);
    assert.equal(constrainPhotographicCurveOutput(identity, 0, 0.2), 0);
    assert.equal(constrainPhotographicCurveOutput(identity, 1, 0.8), 1);
  });

  test('flat intervals stay flat and adjacent cubic segments share a continuous derivative', () => {
    const lut = createPhotographicCurveLut(points(0.35, 0.35, 0.8), 65536);
    assert.equal(lut[20000], lut[30000]);
    for (const knot of [0.25, 0.5, 0.75]) {
      const index = Math.round(knot * 65535);
      const distance = 16;
      const left = (lut[index] - lut[index - distance]) * 65535 / distance;
      const right = (lut[index + distance] - lut[index]) * 65535 / distance;
      assert.ok(Math.abs(left - right) < 0.02, `C1 at ${knot}: ${left} vs ${right}`);
    }
  });

  test('scalar inspector sampling uses exactly the same PCHIP curve as the raster LUT', () => {
    const source = points(0.15, 0.6, 0.85);
    const lut = createPhotographicCurveLut(source);
    for (const index of [100, 1024, 2048, 3072, 4000]) {
      assert.ok(Math.abs(lut[index] - samplePhotographicCurve(source, index / 4095)) < 3e-8);
    }
  });

  test('nonuniform knots, steep highlights, and many repaired recipes never overshoot or reverse', () => {
    let seed = 0x1842a3;
    const random = () => ((seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0) / 4294967296);
    for (let trial = 0; trial < 100; trial += 1) {
      const source = Array.from({ length: 10 }, () => ({ input: random(), output: random() }));
      const lut = createPhotographicCurveLut(source);
      assert.equal(lut[0], 0);
      assert.equal(lut[lut.length - 1], 1);
      for (let index = 1; index < lut.length; index += 1) {
        assert.ok(Number.isFinite(lut[index]));
        assert.ok(lut[index] >= lut[index - 1] && lut[index] <= 1);
      }
    }
  });
});
