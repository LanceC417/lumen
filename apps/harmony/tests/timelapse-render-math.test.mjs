import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import {
  createTimelapseBrightnessTrend,
  measureCentralLinearLuminance
} from '../entry/src/main/ets/services/workflow/TimelapseAnalysisMath.ts';
import {
  timelapseExposureCorrection,
  timelapseVideoProgressWatermark
} from '../entry/src/main/ets/services/workflow/TimelapseRenderMath.ts';

function grayFrame(byte) {
  const pixels = new Uint8Array(8 * 8 * 4);
  for (let offset = 0; offset < pixels.length; offset += 4) pixels.set([byte, byte, byte, 255], offset);
  return pixels;
}

describe('timelapse linear metering and resumable rendering', () => {
  test('100% 去闪在线性光中消除单帧曝光异常，而不是残留半档闪烁', () => {
    const neutral = measureCentralLinearLuminance(grayFrame(90), 8, 8, 60);
    const bright = measureCentralLinearLuminance(grayFrame(123), 8, 8, 60);
    const trend = createTimelapseBrightnessTrend([neutral, neutral, neutral, bright, neutral, neutral, neutral]);
    const correction = timelapseExposureCorrection(trend[3].correction, 1, 0);
    assert.ok(Math.abs(Math.log2(bright * correction / neutral)) < 1e-10);
    assert.equal(timelapseExposureCorrection(trend[3].correction, 0, 0), 1);
  });

  test('逐通道线性测光，中央ROI与透明域不被外围亮像素污染', () => {
    const pixels = grayFrame(255);
    for (let y = 2; y < 6; y += 1) for (let x = 2; x < 6; x += 1) {
      pixels.set([255, 0, 0, 255], (y * 8 + x) * 4);
    }
    assert.ok(Math.abs(measureCentralLinearLuminance(pixels, 8, 8, 50) - 0.2126) < 1e-10);
    pixels.set([255, 255, 255, 0], (3 * 8 + 3) * 4);
    assert.ok(Math.abs(measureCentralLinearLuminance(pixels, 8, 8, 50) - 0.2126) < 1e-10);
    assert.throws(() => measureCentralLinearLuminance(pixels, 8, 9, 50), /dimensions/);
  });

  test('±5EV关键帧不受去闪安全限幅影响', () => {
    assert.equal(timelapseExposureCorrection(1, 1, 5), 32);
    assert.equal(timelapseExposureCorrection(1, 1, -5), 1 / 32);
    assert.equal(timelapseExposureCorrection(2, 1, 5), 64);
    assert.equal(timelapseExposureCorrection(0.5, 1, -5), 1 / 64);
    assert.throws(() => timelapseExposureCorrection(NaN, 1, 0), /invalid/);
  });

  test('恢复编码只在追上已保存write水位后报告，避免进度倒退失败', () => {
    assert.equal(timelapseVideoProgressWatermark('render', 10, 32), -1);
    let watermark = timelapseVideoProgressWatermark('write', 19, 32);
    const reported = [];
    for (const completed of [0, 1, 10, 18, 20, 25, 32]) {
      if (completed < watermark) continue;
      assert.ok(completed >= watermark);
      reported.push(completed);
      watermark = completed;
    }
    assert.deepEqual(reported, [20, 25, 32]);
    assert.equal(timelapseVideoProgressWatermark('write', NaN, 32), -1);
  });
});
