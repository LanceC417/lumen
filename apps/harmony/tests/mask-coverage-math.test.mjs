import assert from 'node:assert/strict';
import {
  normalizeMaskDensity,
  resolveMaskCoverage
} from '../entry/src/main/ets/services/editor/MaskCoverageMath.ts';
import test, { describe } from 'node:test';

describe('mask coverage math', () => {
test('mask coverage math 模块行为保持稳定', () => {
  assert.equal(normalizeMaskDensity(undefined), 1, 'old projects should keep a fully effective mask');
  assert.equal(normalizeMaskDensity(Number.NaN), 1, 'invalid persisted density should migrate safely');
  assert.equal(normalizeMaskDensity(-0.5), 0);
  assert.equal(normalizeMaskDensity(1.5), 1);
  assert.equal(normalizeMaskDensity(0.4), 0.4);

  assert.equal(resolveMaskCoverage(0, false, 1), 0, '100% density must preserve a black mask');
  assert.equal(resolveMaskCoverage(64, false, 1), 64, '100% density must preserve source coverage');
  assert.equal(resolveMaskCoverage(0, false, 0), 255, '0% density must reveal the whole layer');
  assert.equal(resolveMaskCoverage(0, false, 0.5), 127.5, '50% density should weaken the restriction halfway');
  assert.equal(resolveMaskCoverage(64, true, 1), 191, 'inversion must happen before density');
  assert.equal(resolveMaskCoverage(64, true, 0.5), 223, 'density should weaken the inverted mask toward full visibility');
  assert.equal(resolveMaskCoverage(-20, false, 1), 0, 'coverage must be clamped');
  assert.equal(resolveMaskCoverage(300, false, 1), 255, 'coverage must be clamped');
});
});
