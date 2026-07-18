import assert from 'node:assert/strict';
import {
  parseExifDateTime,
  parseExifNumber,
  recommendAssetGroups,
  sortGroupingCandidateIds
} from '../entry/src/main/ets/services/workflow/AssetGroupingMath.ts';
import test, { describe } from 'node:test';

describe('asset grouping math', () => {
test('asset grouping math 模块行为保持稳定', () => {
  assert.equal(parseExifNumber('1/125 sec'), 1 / 125);
  assert.equal(parseExifNumber('50 mm'), 50);
  assert.equal(parseExifNumber(''), undefined);
  assert.ok((parseExifDateTime('2026:07:16 21:03:04') ?? 0) > 0);

  const signatureA = [0.1, 0.2, 0.3, 0.2, 0.4, 0.6, 0.3, 0.5, 0.8];
  const signatureExposureShift = signatureA.map((value) => Math.min(1, value + 0.1));
  const signatureOtherScene = [0.8, 0.1, 0.8, 0.1, 0.8, 0.1, 0.8, 0.1, 0.8];
  const result = recommendAssetGroups([
    {
      assetId: 'a', originalIndex: 0, modifiedTimeSeconds: 1000, width: 6000, height: 4000,
      metadata: { capturedAtMs: 1_000_000, focalLengthMm: 24, exposureSeconds: 1 / 125 },
      visualSignature: signatureA
    },
    {
      assetId: 'b', originalIndex: 1, modifiedTimeSeconds: 1001, width: 6000, height: 4000,
      metadata: { capturedAtMs: 1_010_000, focalLengthMm: 24, exposureSeconds: 1 / 30 },
      visualSignature: signatureExposureShift
    },
    {
      assetId: 'c', originalIndex: 2, modifiedTimeSeconds: 5000, width: 6000, height: 4000,
      metadata: { capturedAtMs: 5_000_000, focalLengthMm: 50, exposureSeconds: 1 / 60 },
      visualSignature: signatureOtherScene
    }
  ], 'hdr');

  assert.equal(result.groupCount, 2);
  assert.equal(result.recommendedGroupId, 'group-1');
  assert.equal(result.recommendedGroupSize, 2);
  assert.equal(result.assignments[0].groupId, 'group-1');
  assert.equal(result.assignments[1].groupId, 'group-1');
  assert.equal(result.assignments[2].groupId, 'group-2');
  assert.match(result.assignments[2].reason, /拍摄时间|焦距|画面/);
  assert.deepEqual(sortGroupingCandidateIds([
    { assetId: 'late', originalIndex: 0, modifiedTimeSeconds: 10, width: 3, height: 2,
      metadata: { capturedAtMs: 20_000 } },
    { assetId: 'early', originalIndex: 1, modifiedTimeSeconds: 30, width: 3, height: 2,
      metadata: { capturedAtMs: 10_000 } },
    { assetId: 'same-time', originalIndex: 2, modifiedTimeSeconds: 30, width: 3, height: 2,
      metadata: { capturedAtMs: 20_000 } }
  ]), ['early', 'late', 'same-time']);

  const panorama = recommendAssetGroups([
    { assetId: 'p1', originalIndex: 0, modifiedTimeSeconds: 10, width: 6000, height: 4000,
      metadata: { focalLengthMm: 35 }, visualSignature: signatureA },
    { assetId: 'p2', originalIndex: 1, modifiedTimeSeconds: 11, width: 6000, height: 4000,
      metadata: { focalLengthMm: 35 }, visualSignature: signatureOtherScene }
  ], 'panorama');
  assert.equal(panorama.groupCount, 1, '全景相邻视角不应仅因低频画面差异被拆组');
});
});
