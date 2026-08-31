export interface AdjustmentCurvePointValue {
  input: number;
  output: number;
}

export interface AdjustmentRgbCurveValue {
  red: AdjustmentCurvePointValue[];
  green: AdjustmentCurvePointValue[];
  blue: AdjustmentCurvePointValue[];
}

export interface AdjustmentColorGradeZoneValue {
  hue: number;
  saturation: number;
  luminance: number;
}

export interface AdjustmentColorGradingValue {
  shadows: AdjustmentColorGradeZoneValue;
  midtones: AdjustmentColorGradeZoneValue;
  highlights: AdjustmentColorGradeZoneValue;
  balance: number;
  blending: number;
}

export interface AdjustmentGlobalToneInput {
  exposure: number;
  contrast: number;
  highlights: number;
  shadows: number;
  whites: number;
  blacks: number;
  temperature: number;
  tint: number;
  vibrance: number;
  saturation: number;
  dehaze: number;
  brightness: number;
}

export interface AdjustmentGlobalToneKernel {
  exposureGain: number;
  contrastGain: number;
  dehazeGain: number;
  saturationGain: number;
  brightnessGain: number;
  temperature: number;
  tint: number;
  highlights: number;
  shadows: number;
  whites: number;
  blacks: number;
  vibrance: number;
  dehaze: number;
}

const COLOR_EPSILON = 0.0001;
const HIGH_PRECISION_CURVE_SIZE = 4096;

function clamp(value: number, minimum: number, maximum: number): number {
  return Math.max(minimum, Math.min(maximum, value));
}

function clampByte(value: number): number {
  return Math.max(0, Math.min(255, Math.round(value)));
}

/** sRGB 编码值转场景线性光。预览与导出共用，避免曝光/白平衡在 Gamma 空间运算。 */
export function srgbToLinearChannel(value: number): number {
  const encoded = clamp(value, 0, 1);
  if (encoded <= 0.04045) return encoded / 12.92;
  return Math.pow((encoded + 0.055) / 1.055, 2.4);
}

/** 场景线性光转回 sRGB 编码值；只在管线输出边界裁切。 */
export function linearToSrgbChannel(value: number): number {
  const linear = Math.max(0, value);
  if (linear <= 0.0031308) return clamp(linear * 12.92, 0, 1);
  return clamp(1.055 * Math.pow(linear, 1 / 2.4) - 0.055, 0, 1);
}

/** 输入帧为 RGBA8888，256 项表可把每像素三次幂运算降为直接索引。 */
export function createSrgbToLinearByteLut(): Float32Array {
  const result = new Float32Array(256);
  for (let index = 0; index < result.length; index += 1) {
    result[index] = srgbToLinearChannel(index / 255);
  }
  return result;
}

/** 线性工作值回到显示编码空间时使用 12-bit 表和插值，避免每通道执行 Math.pow。 */
export function createLinearToSrgbLut(size: number = HIGH_PRECISION_CURVE_SIZE): Float32Array {
  const safeSize = Number.isInteger(size) && size >= 256 && size <= 65536
    ? size : HIGH_PRECISION_CURVE_SIZE;
  const result = new Float32Array(safeSize);
  for (let index = 0; index < result.length; index += 1) {
    result[index] = linearToSrgbChannel(index / (result.length - 1));
  }
  return result;
}

function luminance(red: number, green: number, blue: number): number {
  return red * 0.2126 + green * 0.7152 + blue * 0.0722;
}

export function createAdjustmentGlobalToneKernel(input: AdjustmentGlobalToneInput): AdjustmentGlobalToneKernel {
  return {
    exposureGain: Math.pow(2, input.exposure),
    contrastGain: Math.pow(2, input.contrast / 100),
    dehazeGain: Math.pow(2, input.dehaze / 130),
    saturationGain: Math.max(0, 1 + input.saturation / 100),
    brightnessGain: Math.max(0, 1 + input.brightness / 100),
    temperature: input.temperature / 100,
    tint: input.tint / 100,
    highlights: input.highlights / 100,
    shadows: input.shadows / 100,
    whites: input.whites / 100,
    blacks: input.blacks / 100,
    vibrance: input.vibrance / 100,
    dehaze: input.dehaze / 100
  };
}

/**
 * 单像素的全局色调核心。预览、导出和 Node 数学回归测试共用同一实现，保证
 * 高光/阴影/白色/黑色与自然饱和度不是“滑块有值、渲染无映射”的空操作。
 */
export function applyAdjustmentGlobalTone(
  red: number,
  green: number,
  blue: number,
  kernel: AdjustmentGlobalToneKernel,
  result: number[]
): void {
  red *= Math.max(0.55, 1 + kernel.temperature * 0.22 + kernel.tint * 0.07);
  green *= Math.max(0.55, 1 - kernel.tint * 0.14);
  blue *= Math.max(0.55, 1 - kernel.temperature * 0.22 + kernel.tint * 0.07);
  red *= kernel.exposureGain * kernel.brightnessGain;
  green *= kernel.exposureGain * kernel.brightnessGain;
  blue *= kernel.exposureGain * kernel.brightnessGain;

  let pixelLuminance = clamp(luminance(red, green, blue), 0, 1);
  const inverseLuminance = 1 - pixelLuminance;
  const shadowMask = inverseLuminance * inverseLuminance;
  const highlightMask = pixelLuminance * pixelLuminance;
  const toneShift = kernel.shadows * 0.38 * shadowMask +
    kernel.highlights * 0.34 * highlightMask +
    kernel.blacks * 0.28 * inverseLuminance * shadowMask +
    kernel.whites * 0.28 * pixelLuminance * highlightMask;
  red += toneShift;
  green += toneShift;
  blue += toneShift;

  red = (red - 0.5) * kernel.contrastGain + 0.5;
  green = (green - 0.5) * kernel.contrastGain + 0.5;
  blue = (blue - 0.5) * kernel.contrastGain + 0.5;
  const hazeOffset = kernel.dehaze * 0.08;
  red = (red - hazeOffset) * kernel.dehazeGain;
  green = (green - hazeOffset) * kernel.dehazeGain;
  blue = (blue - hazeOffset) * kernel.dehazeGain;

  pixelLuminance = luminance(red, green, blue);
  const maximum = Math.max(red, green, blue);
  const minimum = Math.min(red, green, blue);
  const currentSaturation = maximum <= COLOR_EPSILON ? 0 : clamp((maximum - minimum) / maximum, 0, 1);
  // 自然饱和度优先作用于低饱和区域，但高饱和区域仍保留 25% 响应，避免风光图
  // 本身色彩较丰富时滑块看起来完全无效。
  const vibranceWeight = 0.25 + (1 - currentSaturation) * 0.75;
  const vibranceGain = Math.max(0, 1 + kernel.vibrance * vibranceWeight * 0.9);
  const colorGain = Math.max(0, kernel.saturationGain * vibranceGain);
  result[0] = pixelLuminance + (red - pixelLuminance) * colorGain;
  result[1] = pixelLuminance + (green - pixelLuminance) * colorGain;
  result[2] = pixelLuminance + (blue - pixelLuminance) * colorGain;
}

/**
 * 构建 8-bit 曲线查找表。输入点会在函数内部复制、排序和去重，调用方的数据不会被修改。
 * 端点缺失时使用恒等端点，因而旧项目里的稀疏曲线仍可稳定渲染。
 */
function normalizedCurvePoints(points: AdjustmentCurvePointValue[]): AdjustmentCurvePointValue[] {
  const copied: AdjustmentCurvePointValue[] = [];
  if (points !== undefined) {
    for (let index = 0; index < points.length; index += 1) {
      const point = points[index];
      if (point !== undefined && Number.isFinite(point.input) && Number.isFinite(point.output)) {
        copied.push({ input: clamp(point.input, 0, 1), output: clamp(point.output, 0, 1) });
      }
    }
  }
  copied.sort((left: AdjustmentCurvePointValue, right: AdjustmentCurvePointValue): number => {
    return left.input - right.input;
  });
  const normalized: AdjustmentCurvePointValue[] = [];
  for (let index = 0; index < copied.length; index += 1) {
    const point = copied[index];
    if (normalized.length > 0 && Math.abs(normalized[normalized.length - 1].input - point.input) < COLOR_EPSILON) {
      normalized[normalized.length - 1] = point;
    } else {
      normalized.push(point);
    }
  }
  if (normalized.length === 0 || normalized[0].input > COLOR_EPSILON) {
    normalized.splice(0, 0, { input: 0, output: 0 });
  }
  if (normalized[normalized.length - 1].input < 1 - COLOR_EPSILON) {
    normalized.push({ input: 1, output: 1 });
  }
  return normalized;
}

export function createAdjustmentCurveLut(points: AdjustmentCurvePointValue[]): Uint8Array {
  const normalized = normalizedCurvePoints(points);

  const result = new Uint8Array(256);
  let segment = 0;
  for (let index = 0; index < 256; index += 1) {
    const input = index / 255;
    while (segment < normalized.length - 2 && input > normalized[segment + 1].input) {
      segment += 1;
    }
    const left = normalized[segment];
    const right = normalized[Math.min(normalized.length - 1, segment + 1)];
    const width = right.input - left.input;
    const mix = width <= COLOR_EPSILON ? 0 : clamp((input - left.input) / width, 0, 1);
    result[index] = clampByte((left.output + (right.output - left.output) * mix) * 255);
  }
  return result;
}

/**
 * 12-bit 索引、Float32 输出的曲线表。编辑链路只在最终 RGBA8888 边界量化一次，
 * 不再在主曲线和 RGB 曲线之间反复压回 8-bit。
 */
export function createAdjustmentCurveLutFloat(points: AdjustmentCurvePointValue[],
  size: number = HIGH_PRECISION_CURVE_SIZE): Float32Array {
  const safeSize = Number.isInteger(size) && size >= 256 && size <= 65536
    ? size : HIGH_PRECISION_CURVE_SIZE;
  const normalized = normalizedCurvePoints(points);
  const result = new Float32Array(safeSize);
  let segment = 0;
  for (let index = 0; index < safeSize; index += 1) {
    const input = safeSize <= 1 ? 0 : index / (safeSize - 1);
    while (segment < normalized.length - 2 && input > normalized[segment + 1].input) segment += 1;
    const left = normalized[segment];
    const right = normalized[Math.min(normalized.length - 1, segment + 1)];
    const width = right.input - left.input;
    const mix = width <= COLOR_EPSILON ? 0 : clamp((input - left.input) / width, 0, 1);
    result[index] = clamp(left.output + (right.output - left.output) * mix, 0, 1);
  }
  return result;
}

/** 对高精度曲线表做线性插值，避免相邻索引形成阶梯。 */
export function sampleAdjustmentCurveLut(lut: Float32Array, value: number): number {
  if (lut.length === 0) return clamp(value, 0, 1);
  const position = clamp(value, 0, 1) * (lut.length - 1);
  const left = Math.floor(position);
  const right = Math.min(lut.length - 1, left + 1);
  const mix = position - left;
  return lut[left] + (lut[right] - lut[left]) * mix;
}

/**
 * 在线性曝光产生 1.0 以上高光时，沿 LUT 端点斜率延伸而不是在曲线前硬裁切。
 * 最终 RGBA8888 写出仍会裁切；但负高光/白色色调和曲线可以在此之前恢复细节。
 */
export function sampleAdjustmentCurveLutExtended(lut: Float32Array, value: number): number {
  if (lut.length < 2) return value;
  if (value >= 0 && value <= 1) return sampleAdjustmentCurveLut(lut, value);
  const safeValue = clamp(value, -1, 16);
  const step = 1 / (lut.length - 1);
  if (safeValue > 1) {
    const slope = (lut[lut.length - 1] - lut[lut.length - 2]) / step;
    return lut[lut.length - 1] + slope * (safeValue - 1);
  }
  const slope = (lut[1] - lut[0]) / step;
  return lut[0] + slope * safeValue;
}

export function isAdjustmentCurveIdentity(points: AdjustmentCurvePointValue[]): boolean {
  if (points === undefined || points.length === 0) {
    return true;
  }
  for (let index = 0; index < points.length; index += 1) {
    if (!Number.isFinite(points[index].input) || !Number.isFinite(points[index].output) ||
      Math.abs(points[index].input - points[index].output) >= COLOR_EPSILON) {
      return false;
    }
  }
  return true;
}

export function isAdjustmentRgbCurvesNeutral(curves: AdjustmentRgbCurveValue): boolean {
  return curves === undefined || (isAdjustmentCurveIdentity(curves.red) &&
    isAdjustmentCurveIdentity(curves.green) && isAdjustmentCurveIdentity(curves.blue));
}

export function isThreeWayColorGradingNeutral(grading: AdjustmentColorGradingValue): boolean {
  if (grading === undefined) {
    return true;
  }
  return Math.abs(grading.shadows.saturation) < COLOR_EPSILON &&
    Math.abs(grading.shadows.luminance) < COLOR_EPSILON &&
    Math.abs(grading.midtones.saturation) < COLOR_EPSILON &&
    Math.abs(grading.midtones.luminance) < COLOR_EPSILON &&
    Math.abs(grading.highlights.saturation) < COLOR_EPSILON &&
    Math.abs(grading.highlights.luminance) < COLOR_EPSILON;
}

/**
 * 高斯交叠的三向亮度权重。balance 移动中间调中心，blending 改变交叠宽度；三个权重恒为正且和为 1，
 * 不会在阴影/中间调/高光边界制造硬色带。
 */
export function resolveThreeWayColorWeights(
  sourceLuminance: number,
  balance: number,
  blending: number,
  result: number[]
): void {
  const level = clamp(sourceLuminance, 0, 1);
  const pivot = 0.5 + clamp(balance, -100, 100) / 100 * 0.18;
  const spread = 0.16 + clamp(blending, 0, 100) / 100 * 0.24;
  const shadowCenter = pivot - 0.34;
  const highlightCenter = pivot + 0.34;
  const shadowDistance = (level - shadowCenter) / spread;
  const midtoneDistance = (level - pivot) / spread;
  const highlightDistance = (level - highlightCenter) / spread;
  const shadow = Math.exp(0 - shadowDistance * shadowDistance);
  const midtone = Math.exp(0 - midtoneDistance * midtoneDistance);
  const highlight = Math.exp(0 - highlightDistance * highlightDistance);
  const total = Math.max(COLOR_EPSILON, shadow + midtone + highlight);
  result[0] = shadow / total;
  result[1] = midtone / total;
  result[2] = highlight / total;
}

function hueDirection(hue: number, result: number[]): void {
  const normalizedHue = ((hue % 360) + 360) % 360;
  const section = normalizedHue / 60;
  const secondary = 1 - Math.abs((section % 2) - 1);
  let red = 0;
  let green = 0;
  let blue = 0;
  if (section < 1) {
    red = 1;
    green = secondary;
  } else if (section < 2) {
    red = secondary;
    green = 1;
  } else if (section < 3) {
    green = 1;
    blue = secondary;
  } else if (section < 4) {
    green = secondary;
    blue = 1;
  } else if (section < 5) {
    red = secondary;
    blue = 1;
  } else {
    red = 1;
    blue = secondary;
  }
  // 去掉色相向量自身的 Rec.709 亮度，使“饱和度”只施加色偏，不偷偷改变区域明度。
  const neutral = luminance(red, green, blue);
  result[0] = red - neutral;
  result[1] = green - neutral;
  result[2] = blue - neutral;
}

/** 对一个归一化 RGB 像素应用三向色彩分级，结果写入调用方复用的数组。 */
export function applyThreeWayColorGrading(
  red: number,
  green: number,
  blue: number,
  grading: AdjustmentColorGradingValue,
  result: number[],
  weights: number[],
  hueVector: number[]
): void {
  if (isThreeWayColorGradingNeutral(grading)) {
    result[0] = red;
    result[1] = green;
    result[2] = blue;
    return;
  }
  resolveThreeWayColorWeights(luminance(red, green, blue), grading.balance, grading.blending, weights);
  let redShift = 0;
  let greenShift = 0;
  let blueShift = 0;
  const zones: AdjustmentColorGradeZoneValue[] = [grading.shadows, grading.midtones, grading.highlights];
  for (let index = 0; index < zones.length; index += 1) {
    const zone = zones[index];
    const weight = weights[index];
    if (Math.abs(zone.saturation) >= COLOR_EPSILON) {
      hueDirection(zone.hue, hueVector);
      const tintStrength = clamp(zone.saturation, 0, 100) / 100 * 0.22 * weight;
      redShift += hueVector[0] * tintStrength;
      greenShift += hueVector[1] * tintStrength;
      blueShift += hueVector[2] * tintStrength;
    }
    const luminanceShift = clamp(zone.luminance, -100, 100) / 100 * 0.18 * weight;
    redShift += luminanceShift;
    greenShift += luminanceShift;
    blueShift += luminanceShift;
  }
  result[0] = clamp(red + redShift, 0, 1);
  result[1] = clamp(green + greenShift, 0, 1);
  result[2] = clamp(blue + blueShift, 0, 1);
}
