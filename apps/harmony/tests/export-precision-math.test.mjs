import assert from 'node:assert/strict';
import { describeExportPrecision } from '../entry/src/main/ets/services/render/ExportPrecisionMath.ts';
import test, { describe } from 'node:test';

describe('export precision math', () => {
test('export precision math 模块行为保持稳定', () => {
  const jpeg8 = describeExportPrecision('JPEG', 8);
  assert.deepEqual(jpeg8, {
    containerBitsPerChannel: 8,
    effectiveBitsPerChannel: 8,
    promotedFromLowerPrecision: false,
    reducedToContainerPrecision: false,
    warning: ''
  });

  const png16Input = describeExportPrecision('PNG', 16);
  assert.equal(png16Input.containerBitsPerChannel, 8);
  assert.equal(png16Input.effectiveBitsPerChannel, 8);
  assert.equal(png16Input.promotedFromLowerPrecision, false);
  assert.equal(png16Input.reducedToContainerPrecision, true);
  assert.match(png16Input.warning, /16 位\/通道渲染结果被 8 位容器量化写入/);

  const tiffFromEightBitCanvas = describeExportPrecision('TIFF', 8);
  assert.equal(tiffFromEightBitCanvas.containerBitsPerChannel, 16);
  assert.equal(tiffFromEightBitCanvas.effectiveBitsPerChannel, 8);
  assert.equal(tiffFromEightBitCanvas.promotedFromLowerPrecision, true);
  assert.equal(tiffFromEightBitCanvas.reducedToContainerPrecision, false);
  assert.match(tiffFromEightBitCanvas.warning, /16 位容器由 8 位\/通道渲染结果扩展写入/);

  const nativeSixteenBitTiff = describeExportPrecision('TIFF', 16);
  assert.equal(nativeSixteenBitTiff.containerBitsPerChannel, 16);
  assert.equal(nativeSixteenBitTiff.effectiveBitsPerChannel, 16);
  assert.equal(nativeSixteenBitTiff.promotedFromLowerPrecision, false);
  assert.equal(nativeSixteenBitTiff.reducedToContainerPrecision, false);
  assert.equal(nativeSixteenBitTiff.warning, '');

  assert.throws(() => describeExportPrecision('EXR', 16), /Unsupported export format/);
  assert.throws(() => describeExportPrecision('TIFF', 12), /Working precision/);
});
});
