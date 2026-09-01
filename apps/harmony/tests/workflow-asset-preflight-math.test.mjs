import assert from 'node:assert/strict';
import {
  findWorkflowDimensionMismatch,
  hasReviewableWorkflowSubset,
  isWorkflowSelectionValid,
  isWorkflowRawExtension,
  workflowAllowsMixedDimensions,
  workflowInputExtensions,
  workflowInputFileSuffixFilter
} from '../entry/src/main/ets/services/workflow/WorkflowAssetPreflightMath.ts';
import {
  isManagedRawOutputDirectory
} from '../entry/src/main/ets/services/raw/RawManagedOutputMath.ts';
import test, { describe } from 'node:test';

describe('workflow asset preflight math', () => {
test('workflow asset preflight math 模块行为保持稳定', () => {
  for (const extension of ['DNG', 'raw', 'Cr2', 'cr3', 'NEF', 'arw', 'RAF', 'orf', 'rw2']) {
    assert.equal(isWorkflowRawExtension(extension), true, extension);
  }
  assert.equal(isWorkflowRawExtension('tif'), false);
  assert.equal(isWorkflowRawExtension('cr3.exe'), false);
  assert.deepEqual(workflowInputExtensions(), [
    'jpg', 'jpeg', 'png', 'heif', 'heic', 'tif', 'tiff', 'webp', 'bmp', 'gif',
    'dng', 'raw', 'cr2', 'cr3', 'nef', 'arw', 'raf', 'orf', 'rw2'
  ]);
  assert.equal(workflowInputFileSuffixFilter(),
    '图片与 RAW|jpg,jpeg,png,heif,heic,tif,tiff,webp,bmp,gif,dng,raw,cr2,cr3,nef,arw,raf,orf,rw2');
  const copiedExtensions = workflowInputExtensions();
  copiedExtensions.push('dng');
  copiedExtensions.push('malicious');
  assert.equal(workflowInputExtensions().includes('malicious'), false,
    'callers cannot mutate the central accepted format list');

  assert.equal(workflowAllowsMixedDimensions('panorama'), true);
  assert.equal(workflowAllowsMixedDimensions('timelapse'), false);
  assert.equal(workflowAllowsMixedDimensions('hdr'), false);
  assert.equal(workflowAllowsMixedDimensions('stack'), false);

  const equalFrames = [
    { assetId: 'a', available: true, width: 6000, height: 4000 },
    { assetId: 'b', available: true, width: 6000, height: 4000 }
  ];
  assert.equal(findWorkflowDimensionMismatch(equalFrames), undefined);
  assert.equal(findWorkflowDimensionMismatch([
    { assetId: 'missing', available: false, width: 0, height: 0 },
    ...equalFrames
  ]), undefined);
  assert.deepEqual(findWorkflowDimensionMismatch([
    ...equalFrames,
    { assetId: 'c', available: true, width: 4000, height: 6000 }
  ]), {
    expectedAssetId: 'a',
    expectedWidth: 6000,
    expectedHeight: 4000,
    actualAssetId: 'c',
    actualWidth: 4000,
    actualHeight: 6000
  });

  const oneBadButReviewable = [
    ...equalFrames,
    { assetId: 'broken', available: false, width: 0, height: 0 }
  ];
  assert.equal(hasReviewableWorkflowSubset(oneBadButReviewable, 2, 9, false), true);
  assert.equal(isWorkflowSelectionValid(oneBadButReviewable, 2, 9, false), true);

  const oneDifferentButReviewable = [
    ...equalFrames,
    { assetId: 'different', available: true, width: 4000, height: 6000 }
  ];
  assert.equal(hasReviewableWorkflowSubset(oneDifferentButReviewable, 2, 9, false), true);
  assert.equal(isWorkflowSelectionValid(oneDifferentButReviewable, 2, 9, false), false);
  assert.equal(isWorkflowSelectionValid([
    ...equalFrames,
    { assetId: 'different', available: false, width: 4000, height: 6000 }
  ], 2, 9, false), true);

  assert.equal(hasReviewableWorkflowSubset([
    { assetId: 'landscape', available: true, width: 6000, height: 4000 },
    { assetId: 'portrait', available: true, width: 4000, height: 6000 }
  ], 2, 9, false), false);
  assert.equal(hasReviewableWorkflowSubset([
    { assetId: 'landscape', available: true, width: 6000, height: 4000 },
    { assetId: 'portrait', available: true, width: 4000, height: 6000 }
  ], 2, 100, true), true);
  assert.equal(hasReviewableWorkflowSubset(equalFrames, 3, 9, false), false);
  assert.equal(isWorkflowSelectionValid(equalFrames, 1, 1, false), false);

  assert.equal(isManagedRawOutputDirectory('/data/app/files', '/data/app/files/lumen-workflows/assets/set-1'), true);
  assert.equal(isManagedRawOutputDirectory('/data/app/files/', '/data/app/files/lumen-raw-developed/'), true);
  assert.equal(isManagedRawOutputDirectory('/data/app/files', '/data/app/files'), false);
  for (const alias of ['/data/app/files/.', '/data/app/files/./', '/data/app//files//./.']) {
    assert.equal(isManagedRawOutputDirectory('/data/app/files', alias), false, alias);
  }
  assert.equal(isManagedRawOutputDirectory('/data/app/files', '/data/app/files/./raw/.'), true);
  assert.equal(isManagedRawOutputDirectory('/data/app/files', '/data/app/files-other/output'), false);
  assert.equal(isManagedRawOutputDirectory('/data/app/files', '/data/app/files/work/../outside'), false);
  assert.equal(isManagedRawOutputDirectory('/data/app/files', ''), false);
});
});
