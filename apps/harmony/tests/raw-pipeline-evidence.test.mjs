import assert from 'node:assert/strict';
import { describeImageKitRawPipeline, describeNativeRawPipeline } from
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
  assert.equal(rgba8ToTiff16.workingPrimaries, 'UNKNOWN');
  assert.equal(rgba8ToTiff16.workingProfileVerified, false);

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

  const native16 = describeNativeRawPipeline('RGBA_F16', 14, 16);
  assert.equal(native16.decoderBackend, 'LIBRAW_SENSOR_LINEAR');
  assert.equal(native16.processingDomain, 'SCENE_LINEAR_REC2020');
  assert.equal(native16.workingPrimaries, 'REC2020_D65');
  assert.equal(native16.workingProfileVerified, true);
  assert.equal(native16.sourceSignalPrecisionStatus, 'VERIFIED');
  assert.equal(native16.sensorPipelineVerified, true);
  assert.equal(native16.sceneLinearVerified, true);
  assert.equal(native16.outputEffectiveBitsPerChannel, 14);
  assert.equal(native16.outputEffectiveBitDepthVerified, true);

  const native8 = describeNativeRawPipeline('RGBA_8888', 14, 16);
  assert.equal(native8.outputEffectiveBitsPerChannel, 8);
  assert.equal(native8.sceneLinearVerified, false);
  assert.match(native8.warnings.join('\n'), /RGBA_8888/);
  assert.match(native8.warnings.join('\n'), /不能把基础文件证据冒充成工作缓冲证据/);
  const unverifiedProfile = describeNativeRawPipeline(
    'RGBA_F16', 14, 16, 'SCENE_LINEAR', 'REC2020_D65', false
  );
  assert.equal(unverifiedProfile.sceneLinearVerified, false);
  assert.equal(unverifiedProfile.processingDomain, 'RENDERED_RGB_UNKNOWN_TRANSFER');
  assert.match(unverifiedProfile.warnings.join('\n'), /profile 没有通过/);
  assert.throws(() => describeNativeRawPipeline('RGBA_F16', 7, 16), /between 8 and 32/);
});
});
