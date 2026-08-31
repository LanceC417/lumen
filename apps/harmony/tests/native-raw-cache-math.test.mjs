import assert from 'node:assert/strict';
import test, { describe } from 'node:test';
import {
  hasNativeRawWriteBudget,
  isManagedNativeRawCacheName,
  NATIVE_RAW_MAXIMUM_EXPECTED_OUTPUT_BYTES,
  NATIVE_RAW_MINIMUM_FREE_BYTES
} from '../entry/src/main/ets/services/raw/NativeRawCacheMath.ts';

describe('Native RAW cache policy', () => {
test('startup cleanup names and storage reserve stay bounded', () => {
  assert.equal(isManagedNativeRawCacheName('capture-1.tif'), true);
  assert.equal(isManagedNativeRawCacheName('capture-1.TIFF'), true);
  assert.equal(isManagedNativeRawCacheName('capture-1.tmp'), true);
  assert.equal(isManagedNativeRawCacheName('project.json'), false);

  const gib = 1024 * 1024 * 1024;
  assert.equal(hasNativeRawWriteBudget(8 * gib, 64 * gib), true);
  assert.equal(hasNativeRawWriteBudget(
    NATIVE_RAW_MINIMUM_FREE_BYTES + NATIVE_RAW_MAXIMUM_EXPECTED_OUTPUT_BYTES - 1,
    8 * gib
  ), false);
  assert.equal(hasNativeRawWriteBudget(Number.NaN, 64 * gib), false);
});
});
