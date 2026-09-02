export interface LinearRec2020F16Raster {
  pixels: Uint16Array;
  width: number;
  height: number;
}

// IEC 61966-2-1 sRGB 与 ITU-R BT.2020 均使用 D65。矩阵只变换线性 RGB，
// transfer 解码/编码必须在矩阵边界外完成。
const SRGB_TO_REC2020: number[] = [
  0.627403895934699, 0.329283038377884, 0.043313065687417,
  0.069097289358232, 0.919540395075458, 0.011362315566309,
  0.016391438875150, 0.088013307877226, 0.895595253247624
];
const REC2020_TO_SRGB: number[] = [
  1.660491002108435, -0.587641138788550, -0.072849863319886,
  -0.124550474521591, 1.132899897125960, -0.008349422604369,
  -0.018150763354905, -0.100578898008007, 1.118729661362914
];
// Display P3 与 Rec.2020 同为 D65；两组矩阵由标准原色/白点经 XYZ 双精度推导。
const REC2020_TO_DISPLAY_P3: number[] = [
  1.343578252584332, -0.282179670526136, -0.061398582058196,
  -0.065297452789119, 1.075787915848574, -0.010490463059455,
  0.002821787261701, -0.019598494524494, 1.016776707262793
];
const SRGB_TO_DISPLAY_P3: number[] = [
  0.822461968714362, 0.177538031285638, 0,
  0.033194198850962, 0.966805801149038, 0,
  0.017082630721120, 0.072397440663963, 0.910519928614917
];

/** 把现有 RGBA8888 sRGB 边界提升为未预乘、scene-linear Rec.2020 F16 工作栅格。 */
export function decodeSrgbRgba8888ToLinearRec2020F16(
  source: Uint8Array,
  width: number,
  height: number
): LinearRec2020F16Raster {
  assertRgbaDimensions(source.length, width, height, 4);
  const output = new Uint16Array(width * height * 4);
  for (let offset = 0; offset < source.length; offset += 4) {
    const red = srgbToLinear(source[offset] / 255);
    const green = srgbToLinear(source[offset + 1] / 255);
    const blue = srgbToLinear(source[offset + 2] / 255);
    output[offset] = floatToHalf(multiplyRow(SRGB_TO_REC2020, 0, red, green, blue));
    output[offset + 1] = floatToHalf(multiplyRow(SRGB_TO_REC2020, 3, red, green, blue));
    output[offset + 2] = floatToHalf(multiplyRow(SRGB_TO_REC2020, 6, red, green, blue));
    output[offset + 3] = floatToHalf(source[offset + 3] / 255);
  }
  return { pixels: output, width, height };
}

/**
 * 在显示/8-bit 编码边界执行 Rec.2020 → sRGB 与 transfer 编码。工作缓冲中的超白和
 * 负色分量此前一直保留，只在这个明确的有限范围输出边界钳制。
 */
export function encodeLinearRec2020F16ToSrgbRgba8888(
  source: Uint16Array,
  width: number,
  height: number
): Uint8Array {
  assertRgbaDimensions(source.length, width, height, 4);
  const output = new Uint8Array(width * height * 4);
  for (let offset = 0; offset < source.length; offset += 4) {
    const red = halfToFloat(source[offset]);
    const green = halfToFloat(source[offset + 1]);
    const blue = halfToFloat(source[offset + 2]);
    output[offset] = encodeSrgbByte(multiplyRow(REC2020_TO_SRGB, 0, red, green, blue));
    output[offset + 1] = encodeSrgbByte(multiplyRow(REC2020_TO_SRGB, 3, red, green, blue));
    output[offset + 2] = encodeSrgbByte(multiplyRow(REC2020_TO_SRGB, 6, red, green, blue));
    output[offset + 3] = Math.round(clamp01(halfToFloat(source[offset + 3])) * 255);
  }
  return output;
}

export function linearSrgbToLinearRec2020(red: number, green: number, blue: number): number[] {
  const result: number[] = [0, 0, 0];
  linearSrgbToLinearRec2020Into(red, green, blue, result);
  return result;
}

export function linearRec2020ToLinearSrgb(red: number, green: number, blue: number): number[] {
  const result: number[] = [0, 0, 0];
  linearRec2020ToLinearSrgbInto(red, green, blue, result);
  return result;
}

/** 无分配矩阵入口；分块像素循环复用调用方数组，避免为每个像素创建临时对象。 */
export function linearSrgbToLinearRec2020Into(red: number, green: number, blue: number,
  result: number[]): void {
  assertResultTriplet(result);
  assertFiniteTriplet(red, green, blue);
  result[0] = multiplyRow(SRGB_TO_REC2020, 0, red, green, blue);
  result[1] = multiplyRow(SRGB_TO_REC2020, 3, red, green, blue);
  result[2] = multiplyRow(SRGB_TO_REC2020, 6, red, green, blue);
}

export function linearRec2020ToLinearSrgbInto(red: number, green: number, blue: number,
  result: number[]): void {
  assertResultTriplet(result);
  assertFiniteTriplet(red, green, blue);
  result[0] = multiplyRow(REC2020_TO_SRGB, 0, red, green, blue);
  result[1] = multiplyRow(REC2020_TO_SRGB, 3, red, green, blue);
  result[2] = multiplyRow(REC2020_TO_SRGB, 6, red, green, blue);
}

export function linearRec2020ToLinearDisplayP3(red: number, green: number, blue: number): number[] {
  assertFiniteTriplet(red, green, blue);
  return [
    multiplyRow(REC2020_TO_DISPLAY_P3, 0, red, green, blue),
    multiplyRow(REC2020_TO_DISPLAY_P3, 3, red, green, blue),
    multiplyRow(REC2020_TO_DISPLAY_P3, 6, red, green, blue)
  ];
}

export function linearSrgbToLinearDisplayP3(red: number, green: number, blue: number): number[] {
  assertFiniteTriplet(red, green, blue);
  return [
    multiplyRow(SRGB_TO_DISPLAY_P3, 0, red, green, blue),
    multiplyRow(SRGB_TO_DISPLAY_P3, 3, red, green, blue),
    multiplyRow(SRGB_TO_DISPLAY_P3, 6, red, green, blue)
  ];
}

function multiplyRow(matrix: number[], offset: number, red: number, green: number, blue: number): number {
  return matrix[offset] * red + matrix[offset + 1] * green + matrix[offset + 2] * blue;
}

function srgbToLinear(value: number): number {
  return value <= 0.04045 ? value / 12.92 : Math.pow((value + 0.055) / 1.055, 2.4);
}

/** M1/M3B 共用的扩展 sRGB transfer；负值沿线性脚延伸，超白不在内部钳制。 */
export function linearToExtendedSrgb(value: number): number {
  if (!Number.isFinite(value)) throw new Error('扩展 sRGB transfer 只接受有限分量');
  return value <= 0.0031308 ? value * 12.92 : 1.055 * Math.pow(value, 1 / 2.4) - 0.055;
}

export function extendedSrgbToLinear(value: number): number {
  if (!Number.isFinite(value)) throw new Error('扩展 sRGB transfer 只接受有限分量');
  return value <= 0.04045 ? value / 12.92 : Math.pow((value + 0.055) / 1.055, 2.4);
}

function encodeSrgbByte(value: number): number {
  const linear = clamp01(value);
  const encoded = linear <= 0.0031308 ? linear * 12.92 : 1.055 * Math.pow(linear, 1 / 2.4) - 0.055;
  return Math.round(clamp01(encoded) * 255);
}

function clamp01(value: number): number {
  return Math.max(0, Math.min(1, Number.isFinite(value) ? value : 0));
}

// 保持该纯模块可被 Node 覆盖率入口直接加载；算法与 RAW 边界同为 IEEE 754 binary16
// nearest-even，但这里允许工作色彩空间保留负分量。
export function halfToFloat(value: number): number {
  const sign = (value & 0x8000) === 0 ? 1 : -1;
  const exponent = (value >> 10) & 0x1f;
  const fraction = value & 0x03ff;
  if (exponent === 0) return sign * Math.pow(2, -14) * (fraction / 1024);
  if (exponent === 31) return fraction === 0 ? sign * 65504 : 0;
  return sign * Math.pow(2, exponent - 15) * (1 + fraction / 1024);
}

export function floatToHalf(value: number): number {
  const finite = Number.isFinite(value) ? value : 0;
  const signBit = finite < 0 || 1 / finite === -Infinity ? 0x8000 : 0;
  const absolute = Math.min(65504, Math.abs(finite));
  if (absolute === 0) return signBit;
  if (absolute < Math.pow(2, -14)) return signBit | roundHalfToEven(absolute / Math.pow(2, -24));
  let exponent = Math.floor(Math.log2(absolute));
  let fraction = roundHalfToEven((absolute / Math.pow(2, exponent) - 1) * 1024);
  if (fraction >= 1024) {
    exponent += 1;
    fraction = 0;
  }
  return signBit | (Math.min(30, exponent + 15) << 10) | (fraction & 0x03ff);
}

function roundHalfToEven(value: number): number {
  const lower = Math.floor(value);
  const remainder = value - lower;
  return remainder > 0.5 || (remainder === 0.5 && lower % 2 !== 0) ? lower + 1 : lower;
}

function assertFiniteTriplet(red: number, green: number, blue: number): void {
  if (!Number.isFinite(red) || !Number.isFinite(green) || !Number.isFinite(blue)) {
    throw new Error('工作色彩空间矩阵只接受有限 RGB 分量');
  }
}

function assertResultTriplet(result: number[]): void {
  if (result.length < 3) throw new Error('工作色彩空间结果数组至少需要三个槽位');
}

function assertRgbaDimensions(length: number, width: number, height: number, channels: number): void {
  if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0 ||
    !Number.isSafeInteger(width * height * channels) || length !== width * height * channels) {
    throw new Error('工作色彩空间 RGBA 缓冲区尺寸无效');
  }
}
