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

const COLOR_EPSILON = 0.0001;

function clamp(value: number, minimum: number, maximum: number): number {
  return Math.max(minimum, Math.min(maximum, value));
}

function clampByte(value: number): number {
  return Math.max(0, Math.min(255, Math.round(value)));
}

function luminance(red: number, green: number, blue: number): number {
  return red * 0.2126 + green * 0.7152 + blue * 0.0722;
}

/**
 * 构建 8-bit 曲线查找表。输入点会在函数内部复制、排序和去重，调用方的数据不会被修改。
 * 端点缺失时使用恒等端点，因而旧项目里的稀疏曲线仍可稳定渲染。
 */
export function createAdjustmentCurveLut(points: AdjustmentCurvePointValue[]): Uint8Array {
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
