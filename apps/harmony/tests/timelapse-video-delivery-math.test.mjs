import assert from 'node:assert/strict';
import {
  isMp4FtypHeader,
  normalizeMp4FileName
} from '../entry/src/main/ets/services/workflow/TimelapseVideoDeliveryMath.ts';
import test, { describe } from 'node:test';

describe('timelapse video delivery math', () => {
test('timelapse video delivery math 模块行为保持稳定', () => {
  assert.equal(normalizeMp4FileName(), 'Lumen-延时视频.mp4');
  assert.equal(normalizeMp4FileName('  日出:01.MP4  '), '日出-01.mp4');
  assert.equal(normalizeMp4FileName('a/b\\c?.mov'), 'a-b-c-.mov.mp4');
  assert.equal(normalizeMp4FileName('....'), 'Lumen-延时视频.mp4');
  assert.equal(normalizeMp4FileName(`${'x'.repeat(120)}.mp4`).length, 92);

  const valid = new Uint8Array([0x00, 0x00, 0x00, 0x20, 0x66, 0x74, 0x79, 0x70, 0x69, 0x73, 0x6F, 0x6D]);
  assert.equal(isMp4FtypHeader(valid), true);
  assert.equal(isMp4FtypHeader(valid, 7), false);
  assert.equal(isMp4FtypHeader(new Uint8Array([0, 0, 0, 4, 0x66, 0x74, 0x79, 0x70])), false);
  assert.equal(isMp4FtypHeader(new Uint8Array([0, 0, 0, 8, 0x6D, 0x6F, 0x6F, 0x76])), false);
  assert.equal(isMp4FtypHeader(new Uint8Array(7)), false);
});
});
