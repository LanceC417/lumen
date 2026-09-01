export interface RawToneAdjustmentValues {
  exposureEv: number;
  temperatureKelvin: number;
  tint: number;
  highlightProtection: number;
}

export interface RawToneParameters {
  exposureGain: number;
  redGain: number;
  greenGain: number;
  blueGain: number;
  highlightProtection: number;
  decodeLut: Float32Array;
  encodeLut: Uint8Array;
}

export function createRawToneParameters(adjustments: RawToneAdjustmentValues): RawToneParameters {
  const temperatureOffset = Math.log(adjustments.temperatureKelvin / 6500);
  const tintOffset = adjustments.tint / 150;
  const decodeLut = new Float32Array(256);
  const encodeLut = new Uint8Array(4097);
  for (let index = 0; index < decodeLut.length; index += 1) {
    const encoded = index / 255;
    decodeLut[index] = encoded <= 0.04045 ? encoded / 12.92 : Math.pow((encoded + 0.055) / 1.055, 2.4);
  }
  for (let index = 0; index < encodeLut.length; index += 1) {
    const linear = index / 4096;
    const encoded = linear <= 0.0031308 ? linear * 12.92 : 1.055 * Math.pow(linear, 1 / 2.4) - 0.055;
    encodeLut[index] = Math.round(clamp01(encoded) * 255);
  }
  return {
    exposureGain: Math.pow(2, adjustments.exposureEv),
    redGain: Math.exp(temperatureOffset * 0.45 + tintOffset * 0.08),
    greenGain: Math.exp(-tintOffset * 0.18),
    blueGain: Math.exp(-temperatureOffset * 0.55 + tintOffset * 0.08),
    highlightProtection: adjustments.highlightProtection,
    decodeLut,
    encodeLut
  };
}

export function processRawRgba8888Tile(
  buffer: ArrayBuffer,
  pixelCount: number,
  tone: RawToneParameters
): void {
  const pixels = new Uint8Array(buffer);
  const output = new Float32Array(3);
  for (let index = 0; index < pixelCount; index += 1) {
    const offset = index * 4;
    applyTone(tone.decodeLut[pixels[offset]], tone.decodeLut[pixels[offset + 1]],
      tone.decodeLut[pixels[offset + 2]], tone, output);
    // RGBA8888 只能在写回编码边界表达 0..1；钳制不能提前污染共享线性 kernel。
    pixels[offset] = encodeLinear8(output[0], tone.encodeLut);
    pixels[offset + 1] = encodeLinear8(output[1], tone.encodeLut);
    pixels[offset + 2] = encodeLinear8(output[2], tone.encodeLut);
  }
}

export function processRawF16Tile(buffer: ArrayBuffer, pixelCount: number, tone: RawToneParameters): void {
  const pixels = new Uint16Array(buffer);
  const output = new Float32Array(3);
  for (let index = 0; index < pixelCount; index += 1) {
    const offset = index * 4;
    applyTone(halfToFloat(pixels[offset]), halfToFloat(pixels[offset + 1]),
      halfToFloat(pixels[offset + 2]), tone, output);
    // F16 工作图保留大于 1.0 的场景线性余量；显示或整数输出应在各自边界做 tone-map/钳制。
    pixels[offset] = floatToHalf(output[0]);
    pixels[offset + 1] = floatToHalf(output[1]);
    pixels[offset + 2] = floatToHalf(output[2]);
  }
}

function applyTone(red: number, green: number, blue: number,
  tone: RawToneParameters, output: Float32Array): void {
  let adjustedRed = sanitizeLinear(red) * tone.redGain;
  let adjustedGreen = sanitizeLinear(green) * tone.greenGain;
  let adjustedBlue = sanitizeLinear(blue) * tone.blueGain;
  const sourcePeak = Math.max(adjustedRed, Math.max(adjustedGreen, adjustedBlue));
  let exposureGain = tone.exposureGain;
  if (exposureGain > 1 && tone.highlightProtection > 0) {
    exposureGain = 1 + (exposureGain - 1) *
      (1 - tone.highlightProtection * smoothStep(0.45, 1, sourcePeak));
  }
  adjustedRed *= exposureGain;
  adjustedGreen *= exposureGain;
  adjustedBlue *= exposureGain;
  const exposedPeak = Math.max(adjustedRed, Math.max(adjustedGreen, adjustedBlue));
  if (tone.highlightProtection > 0 && exposedPeak > 0.72) {
    const excess = exposedPeak - 0.72;
    const compressedPeak = Math.min(1, 0.72 + excess / (1 + tone.highlightProtection * 2.8 * excess));
    const scale = compressedPeak / exposedPeak;
    adjustedRed *= scale;
    adjustedGreen *= scale;
    adjustedBlue *= scale;
  }
  output[0] = sanitizeLinear(adjustedRed);
  output[1] = sanitizeLinear(adjustedGreen);
  output[2] = sanitizeLinear(adjustedBlue);
}

function encodeLinear8(value: number, encodeLut: Uint8Array): number {
  return encodeLut[Math.round(clamp01(value) * 4096)];
}

function smoothStep(edge0: number, edge1: number, value: number): number {
  const position = Math.max(0, Math.min(1, (value - edge0) / (edge1 - edge0)));
  return position * position * (3 - 2 * position);
}

function sanitizeLinear(value: number): number {
  return Math.max(0, Number.isFinite(value) ? value : 0);
}

function clamp01(value: number): number {
  return Math.max(0, Math.min(1, Number.isFinite(value) ? value : 0));
}

export function halfToFloat(value: number): number {
  const sign = (value & 0x8000) === 0 ? 1 : -1;
  const exponent = (value >> 10) & 0x1f;
  const fraction = value & 0x03ff;
  if (exponent === 0) return sign * Math.pow(2, -14) * (fraction / 1024);
  if (exponent === 31) return fraction === 0 ? sign * 65504 : 0;
  return sign * Math.pow(2, exponent - 15) * (1 + fraction / 1024);
}

export function floatToHalf(value: number): number {
  const signBit = value < 0 || 1 / value === -Infinity ? 0x8000 : 0;
  const absolute = Math.min(65504, Math.abs(Number.isFinite(value) ? value : 0));
  if (absolute === 0) return signBit;
  if (absolute < Math.pow(2, -14)) {
    // 次正规数按固定 2^-24 间距取偶舍入；1024 必须进位成最小正规数，不能钳回 1023。
    return signBit | roundHalfToEven(absolute / Math.pow(2, -24));
  }
  let exponent = Math.floor(Math.log2(absolute));
  let fraction = roundHalfToEven((absolute / Math.pow(2, exponent) - 1) * 1024);
  if (fraction >= 1024) {
    exponent += 1;
    fraction = 0;
  }
  return signBit | (Math.min(30, exponent + 15) << 10) | (fraction & 0x03ff);
}

/** 有限工作像素使用 binary16 的 nearest-even；仍保留本管线既有的有限饱和/非数清零策略。 */
function roundHalfToEven(value: number): number {
  const lower = Math.floor(value);
  const remainder = value - lower;
  return remainder > 0.5 || (remainder === 0.5 && lower % 2 !== 0) ? lower + 1 : lower;
}
