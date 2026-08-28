import assert from 'node:assert/strict';
import test, { describe } from 'node:test';
import {
  isReleasePhotoExtension,
  matchesReleasePhotoSignature,
  RELEASE_PHOTO_FILE_SUFFIX_FILTER
} from '../entry/src/main/ets/services/import/PhotoImportPolicy.ts';

describe('photo import policy', () => {
test('S0 公开导入只允许 JPEG 与 PNG', () => {
  assert.equal(RELEASE_PHOTO_FILE_SUFFIX_FILTER, '照片|jpg,jpeg,png');
  assert.equal(isReleasePhotoExtension('jpg'), true);
  assert.equal(isReleasePhotoExtension('JPEG'), true);
  assert.equal(isReleasePhotoExtension(' png '), true);
  assert.equal(isReleasePhotoExtension('dng'), false);
  assert.equal(isReleasePhotoExtension('heic'), false);
  assert.equal(isReleasePhotoExtension('tiff'), false);
  assert.equal(isReleasePhotoExtension(''), false);
});

test('文件签名必须与 JPEG/PNG 声明一致', () => {
  assert.equal(matchesReleasePhotoSignature('jpg', new Uint8Array([0xFF, 0xD8, 0xFF, 0xE0]), 4), true);
  assert.equal(matchesReleasePhotoSignature('jpg', new Uint8Array([0x89, 0x50, 0x4E]), 3), false);
  assert.equal(matchesReleasePhotoSignature('png',
    new Uint8Array([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]), 8), true);
  assert.equal(matchesReleasePhotoSignature('png', new Uint8Array(8), 8), false);
});
});
