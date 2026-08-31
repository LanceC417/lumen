import assert from 'node:assert/strict';
import test, { describe } from 'node:test';
import {
  createRawToneParameters,
  floatToHalf,
  halfToFloat,
  processRawF16Tile,
  processRawRgba8888Tile
} from '../entry/src/main/ets/services/raw/RawToneMath.ts';

describe('RAW tone transfer boundaries', () => {
test('F16 preserves linear headroom while RGBA8888 clamps only at encode', () => {
  const tone = createRawToneParameters({
    exposureEv: 1,
    temperatureKelvin: 6500,
    tint: 0,
    highlightProtection: 0
  });
  const f16Buffer = new ArrayBuffer(8);
  const f16 = new Uint16Array(f16Buffer);
  f16[0] = floatToHalf(0.75);
  f16[1] = floatToHalf(0.75);
  f16[2] = floatToHalf(0.75);
  f16[3] = floatToHalf(1);
  processRawF16Tile(f16Buffer, 1, tone);
  assert.ok(Math.abs(halfToFloat(f16[0]) - 1.5) < 0.002);

  const rgbaBuffer = new ArrayBuffer(4);
  const rgba = new Uint8Array(rgbaBuffer);
  rgba.set([225, 225, 225, 255]);
  processRawRgba8888Tile(rgbaBuffer, 1, tone);
  assert.deepEqual(Array.from(rgba), [255, 255, 255, 255]);
});
});
