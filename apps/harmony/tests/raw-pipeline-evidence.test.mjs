import assert from 'node:assert/strict';
import { describeImageKitRawPipeline } from
  '../entry/src/main/ets/services/raw/RawPipelineEvidenceMath.ts';
import test, { describe } from 'node:test';

describe('raw pipeline evidence', () => {
test('raw pipeline evidence 模块行为保持稳定', () => {
  const rgba8ToTiff16 = describeImageKitRawPipeline('RGBA_8888', 16);
  assert.equal(rgba8ToTiff16.workingStorageBitsPerChannel, 8);
  assert.equal(rgba8ToTiff16.outputContainerBitsPerChannel, 16);
  assert.equal(rgba8ToTiff16.outputEffectiveBitsPerChannel, 8);
  assert.equal(rgba8ToTiff16.outputContainerBitDepthVerified, true);
  assert.equal(rgba8ToTiff16.outputEffectiveBitDepthVerified, true);
  assert.equal(rgba8ToTiff16.sensorPipelineVerified, false);
  assert.equal(rgba8ToTiff16.sceneLinearVerified, false);

  const f16ToTiff16 = describeImageKitRawPipeline('RGBA_F16', 16);
  assert.equal(f16ToTiff16.workingStorageBitsPerChannel, 16);
  assert.equal(f16ToTiff16.outputContainerBitsPerChannel, 16);
  assert.equal(f16ToTiff16.outputEffectiveBitsPerChannel, undefined);
  assert.equal(f16ToTiff16.outputContainerBitDepthVerified, true);
  assert.equal(f16ToTiff16.outputEffectiveBitDepthVerified, false);
  assert.match(f16ToTiff16.warnings.join('\n'), /只证明文件容器位深/);
  assert.match(f16ToTiff16.warnings.join('\n'), /scene-linear 状态未验证/);

  const f16ToPng8 = describeImageKitRawPipeline('RGBA_F16', 8);
  assert.equal(f16ToPng8.outputEffectiveBitsPerChannel, 8);
  assert.equal(f16ToPng8.outputEffectiveBitDepthVerified, true);

  const unknownContainer = describeImageKitRawPipeline('RGBA_F16');
  assert.equal(unknownContainer.outputContainerBitDepthVerified, false);
  assert.equal(unknownContainer.outputEffectiveBitDepthVerified, false);

  assert.throws(() => describeImageKitRawPipeline('RGB_161616', 16), /Unsupported RAW/);
  assert.throws(() => describeImageKitRawPipeline('RGBA_F16', 0), /between 1 and 64/);
});
});
