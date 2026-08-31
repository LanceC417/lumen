import assert from 'node:assert/strict';
import test, { describe } from 'node:test';
import {
  isRawCandidateExtension,
  isReleaseCamera,
  rawReleaseReady,
  RAW_FILE_SUFFIX_FILTER
} from '../entry/src/main/ets/services/raw/RawFormatPolicy.ts';

describe('RAW release format policy', () => {
test('RAW file names are only candidates until auditable camera evidence is registered', () => {
  assert.equal(isRawCandidateExtension('DNG'), true);
  assert.equal(isRawCandidateExtension('cr3'), true);
  assert.equal(isRawCandidateExtension('jpg'), false);
  assert.match(RAW_FILE_SUFFIX_FILTER, /dng/);
  assert.equal(rawReleaseReady(), false);
  assert.equal(isReleaseCamera('Canon', 'EOS R5'), false);
});
});
