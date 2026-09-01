import assert from 'node:assert/strict';
import test, { describe } from 'node:test';
import {
  isRawCandidateExtension,
  isReleaseCamera,
  rawReleaseReady,
  RAW_FILE_SUFFIX_FILTER
} from '../entry/src/main/ets/services/raw/RawFormatPolicy.ts';

describe('RAW release format policy', () => {
test('安装包提供真实RAW引擎，但扩展名与引擎可用不等于机型已经标定', () => {
  assert.equal(isRawCandidateExtension('DNG'), true);
  assert.equal(isRawCandidateExtension('cr3'), true);
  assert.equal(isRawCandidateExtension('jpg'), false);
  assert.match(RAW_FILE_SUFFIX_FILTER, /dng/);
  assert.equal(rawReleaseReady(), true);
  assert.equal(isReleaseCamera('Canon', 'EOS R5'), false);
});
});
