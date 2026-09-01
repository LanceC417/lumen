import assert from 'node:assert/strict';
import test, { describe } from 'node:test';
import {
  isReleasePhotoExtension,
  matchesReleasePhotoSignature,
  RELEASE_PHOTO_FILE_SUFFIX_FILTER
} from '../entry/src/main/ets/services/import/PhotoImportPolicy.ts';

describe('photo import policy', () => {
test('公开导入列出真实可探测的普通图片候选格式', () => {
  assert.equal(RELEASE_PHOTO_FILE_SUFFIX_FILTER, '照片|jpg,jpeg,png,tif,tiff,heif,heic,webp,bmp,gif');
  assert.equal(isReleasePhotoExtension('jpg'), true);
  assert.equal(isReleasePhotoExtension('JPEG'), true);
  assert.equal(isReleasePhotoExtension(' png '), true);
  assert.equal(isReleasePhotoExtension('dng'), false);
  for (const extension of ['heic', 'heif', 'tif', 'tiff', 'webp', 'bmp', 'gif']) {
    assert.equal(isReleasePhotoExtension(extension), true, extension);
  }
  assert.equal(isReleasePhotoExtension(''), false);
});

test('每种公开候选格式都在设备解码前校验容器签名', () => {
  assert.equal(matchesReleasePhotoSignature('jpg', new Uint8Array([0xFF, 0xD8, 0xFF, 0xE0]), 4), true);
  assert.equal(matchesReleasePhotoSignature('jpg', new Uint8Array([0x89, 0x50, 0x4E]), 3), false);
  assert.equal(matchesReleasePhotoSignature('png',
    new Uint8Array([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]), 8), true);
  assert.equal(matchesReleasePhotoSignature('png', new Uint8Array(8), 8), false);
  assert.equal(matchesReleasePhotoSignature('tif', new Uint8Array([0x49, 0x49, 0x2A, 0]), 4), true);
  assert.equal(matchesReleasePhotoSignature('tiff', new Uint8Array([0x4D, 0x4D, 0, 0x2A]), 4), true);
  assert.equal(matchesReleasePhotoSignature('webp',
    new Uint8Array([0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x45, 0x42, 0x50]), 12), true);
  assert.equal(matchesReleasePhotoSignature('bmp', new Uint8Array([0x42, 0x4D]), 2), true);
  assert.equal(matchesReleasePhotoSignature('gif', new TextEncoder().encode('GIF89a'), 6), true);
  assert.equal(matchesReleasePhotoSignature('heic',
    new Uint8Array([0, 0, 0, 24, 0x66, 0x74, 0x79, 0x70, 0x68, 0x65, 0x69, 0x63]), 12), true);
  assert.equal(matchesReleasePhotoSignature('heif',
    new Uint8Array([0, 0, 0, 24, 0x66, 0x74, 0x79, 0x70, 0x61, 0x76, 0x69, 0x66]), 12), false,
    '尚未声明 AVIF 时不能仅凭 ISO BMFF 外壳放行');
});
});
