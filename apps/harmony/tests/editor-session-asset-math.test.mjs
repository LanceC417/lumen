import assert from 'node:assert/strict';
import {
  canEditLayerRasterAsset,
  canReplaceLayerRasterAsset,
  isLocalRasterAssetUri
} from '../entry/src/main/ets/services/editor/EditorSessionAssetMath.ts';
import test, { describe } from 'node:test';

describe('editor session asset math', () => {
test('editor session asset math 模块行为保持稳定', () => {
  assert.equal(isLocalRasterAssetUri('/data/storage/el2/base/files/repaired.png'), true);
  assert.equal(isLocalRasterAssetUri('file:///data/repaired.png'), true);
  assert.equal(isLocalRasterAssetUri('content://media/repaired.png'), true);
  assert.equal(isLocalRasterAssetUri(''), false);
  assert.equal(isLocalRasterAssetUri(' https://example.com/repaired.png '), false);

  assert.equal(canReplaceLayerRasterAsset('图片', false, '/data/original.png', '/data/repaired.png'), true);
  assert.equal(canReplaceLayerRasterAsset('空白图层', false, 'file:///blank.png', 'file:///painted.png'), true);
  assert.equal(canReplaceLayerRasterAsset('RAW 显影', false, '/data/developed.png', '/data/repaired.png'), true);
  assert.equal(canReplaceLayerRasterAsset('RAW', false, '/data/original.dng', '/data/repaired.png'), false);
  assert.equal(canReplaceLayerRasterAsset('图片', true, '/data/original.png', '/data/repaired.png'), false);
  assert.equal(canReplaceLayerRasterAsset('图片', false, '', '/data/repaired.png'), false);
  assert.equal(canReplaceLayerRasterAsset('图片', false, '/data/original.png', ''), false);
  assert.equal(canReplaceLayerRasterAsset('图片', false, '/data/original.png', 'https://example.com/repaired.png'), false);
  assert.equal(canReplaceLayerRasterAsset('图片', false, '/data/original.png', ' /data/original.png '), false);

  assert.equal(canEditLayerRasterAsset('图片', false, '/data/original.png'), true);
  assert.equal(canEditLayerRasterAsset('RAW 显影', false, '/data/developed.png'), true);
  assert.equal(canEditLayerRasterAsset('RAW', false, '/data/original.dng'), false);
  assert.equal(canEditLayerRasterAsset('图层组', false, '/data/group.png'), false);
  assert.equal(canEditLayerRasterAsset('调整图层', false, '/data/adjustment.png'), false);
  assert.equal(canEditLayerRasterAsset('图片', true, '/data/original.png'), false);
});
});
