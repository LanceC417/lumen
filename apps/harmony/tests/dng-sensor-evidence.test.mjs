import assert from 'node:assert/strict';
import { inspectDngSensorEvidence } from
  '../entry/src/main/ets/services/raw/DngSensorEvidenceMath.ts';
import test, { describe } from 'node:test';

describe('dng sensor evidence', () => {
test('dng sensor evidence 模块行为保持稳定', () => {
  function u16(bytes, offset, value) {
    bytes[offset] = value & 0xff;
    bytes[offset + 1] = (value >>> 8) & 0xff;
  }

  function u32(bytes, offset, value) {
    bytes[offset] = value & 0xff;
    bytes[offset + 1] = (value >>> 8) & 0xff;
    bytes[offset + 2] = (value >>> 16) & 0xff;
    bytes[offset + 3] = (value >>> 24) & 0xff;
  }

  function entry(bytes, offset, tag, type, count, inlineOrOffset) {
    u16(bytes, offset, tag);
    u16(bytes, offset + 2, type);
    u32(bytes, offset + 4, count);
    u32(bytes, offset + 8, inlineOrOffset);
  }

  function makeSonyLikeDng() {
    const bytes = new Uint8Array(1024);
    bytes[0] = 73;
    bytes[1] = 73;
    u16(bytes, 2, 42);
    u32(bytes, 4, 8);

    u16(bytes, 8, 4);
    entry(bytes, 10, 50706, 1, 4, 0x00000701); // DNG 1.7.0.0
    entry(bytes, 22, 330, 4, 1, 256);
    entry(bytes, 34, 50721, 5, 9, 600);
    entry(bytes, 46, 50728, 5, 3, 700);
    u32(bytes, 58, 0);

    u16(bytes, 256, 10);
    entry(bytes, 258, 256, 4, 1, 4262);
    entry(bytes, 270, 257, 4, 1, 2848);
    entry(bytes, 282, 258, 3, 1, 16);
    entry(bytes, 294, 259, 3, 1, 7);
    entry(bytes, 306, 262, 3, 1, 32803);
    entry(bytes, 318, 277, 3, 1, 1);
    entry(bytes, 330, 33421, 3, 2, 0x00020002);
    entry(bytes, 342, 33422, 1, 4, 0x02010100); // RGGB
    entry(bytes, 354, 50714, 5, 4, 740);
    entry(bytes, 366, 50717, 3, 1, 16383);
    u32(bytes, 378, 0);
    for (let index = 0; index < 4; index += 1) {
      u32(bytes, 740 + index * 8, 512);
      u32(bytes, 744 + index * 8, 1);
    }
    return bytes;
  }

  const valid = makeSonyLikeDng();
  const evidence = inspectDngSensorEvidence(valid);
  assert.equal(evidence.status, 'COMPLETE_METADATA');
  assert.equal(evidence.version, '1.7.0.0');
  assert.equal(evidence.sensorWidth, 4262);
  assert.equal(evidence.sensorHeight, 2848);
  assert.equal(evidence.sensorBitsPerSample, 16);
  assert.equal(evidence.compression, 7);
  assert.equal(evidence.cfaPattern, 'RGGB');
  assert.equal(evidence.blackLevelMinimum, 512);
  assert.equal(evidence.whiteLevelMaximum, 16383);
  assert.equal(evidence.blackLevelPresent, true);
  assert.equal(evidence.whiteLevelPresent, true);
  assert.equal(evidence.colorMatrixPresent, true);
  assert.equal(evidence.asShotNeutralPresent, true);
  assert.equal(evidence.nativeSensorDecoderRequired, true);

  const missingMatrix = makeSonyLikeDng();
  u16(missingMatrix, 34, 65000);
  const incomplete = inspectDngSensorEvidence(missingMatrix);
  assert.equal(incomplete.status, 'UNSUPPORTED_SENSOR_LAYOUT');
  assert.match(incomplete.reason, /相机色彩矩阵/);

  const truncated = inspectDngSensorEvidence(valid.subarray(0, 300));
  assert.equal(truncated.status, 'TRUNCATED_METADATA');

  const bigTiff = makeSonyLikeDng();
  u16(bigTiff, 2, 43);
  assert.equal(inspectDngSensorEvidence(bigTiff).status, 'UNSUPPORTED_CONTAINER');

  const notDng = makeSonyLikeDng();
  u16(notDng, 10, 65000);
  assert.equal(inspectDngSensorEvidence(notDng).status, 'NOT_DNG');
});
});
