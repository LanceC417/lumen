export interface RasterBrushPoint {
  x: number;
  y: number;
  pressure: number;
}

export interface RasterBrushStroke {
  points: RasterBrushPoint[];
  radius: number;
  hardness: number;
  flow: number;
  erase: boolean;
}

export interface RasterLinearGradient {
  startX: number;
  startY: number;
  endX: number;
  endY: number;
  hardness: number;
  invert: boolean;
}

export interface RasterRadialGradient {
  centerX: number;
  centerY: number;
  radiusX: number;
  radiusY: number;
  hardness: number;
  invert: boolean;
}

export type RasterMaskCombineMode = 'union' | 'intersection' | 'subtract';
export type RasterBrushCheckpoint = (completedStamps: number, totalStamps: number) => void;

const MAXIMUM_BRUSH_STAMPS = 1_000_000;
const MAXIMUM_BRUSH_PIXEL_VISITS = 180_000_000;

function clamp01(value: number): number {
  return Math.max(0, Math.min(1, value));
}

function smoothStep(value: number): number {
  const clamped = clamp01(value);
  return clamped * clamped * (3 - 2 * clamped);
}

function byteCoverage(value: number): number {
  return Math.max(0, Math.min(255, Math.round(value)));
}

function validateRaster(coverage: Uint8Array, width: number, height: number): void {
  if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0 ||
    coverage.length !== width * height) {
    throw new RangeError('Mask raster dimensions do not match its coverage buffer');
  }
}

function assertFinite(value: number, label: string): void {
  if (!Number.isFinite(value)) {
    throw new RangeError(`${label} must be finite`);
  }
}

function gradientRamp(value: number, hardness: number): number {
  const hard = clamp01(hardness);
  if (hard >= 0.999) {
    return value >= 0.5 ? 1 : 0;
  }
  const halfWidth = Math.max(0.0005, (1 - hard) * 0.5);
  return smoothStep((value - (0.5 - halfWidth)) / (halfWidth * 2));
}

function rangeMembership(value: number, minimum: number, maximum: number, feather: number): number {
  if (value >= minimum && value <= maximum) {
    return 1;
  }
  if (feather <= 0) {
    return 0;
  }
  if (value < minimum) {
    return smoothStep((value - (minimum - feather)) / feather);
  }
  return 1 - smoothStep((value - maximum) / feather);
}

export function createSolidMask(width: number, height: number, coverage: number): Uint8Array {
  if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0) {
    throw new RangeError('Mask dimensions must be positive integers');
  }
  assertFinite(coverage, 'coverage');
  const output = new Uint8Array(width * height);
  output.fill(byteCoverage(coverage));
  return output;
}

export function paintBrushStroke(
  base: Uint8Array,
  width: number,
  height: number,
  stroke: RasterBrushStroke,
  checkpoint?: RasterBrushCheckpoint
): Uint8Array {
  validateRaster(base, width, height);
  if (stroke.points.length === 0) {
    throw new RangeError('Brush stroke must contain at least one point');
  }
  assertFinite(stroke.radius, 'radius');
  assertFinite(stroke.hardness, 'hardness');
  assertFinite(stroke.flow, 'flow');
  if (stroke.radius <= 0 || stroke.hardness < 0 || stroke.hardness > 1 || stroke.flow <= 0 || stroke.flow > 1) {
    throw new RangeError('Brush radius, hardness, or flow is outside the supported range');
  }

  const output = new Uint8Array(base);
  const spacing = Math.max(0.5, stroke.radius * 0.22);
  let stampCount = 1;
  for (let index = 0; index < stroke.points.length; index += 1) {
    const point = stroke.points[index];
    assertFinite(point.x, 'point.x');
    assertFinite(point.y, 'point.y');
    assertFinite(point.pressure, 'point.pressure');
    if (point.pressure < 0 || point.pressure > 1) {
      throw new RangeError('Brush pressure must be between 0 and 1');
    }
    if (index > 0) {
      const previous = stroke.points[index - 1];
      const distance = Math.hypot(point.x - previous.x, point.y - previous.y);
      stampCount += Math.max(1, Math.ceil(distance / spacing));
    }
  }
  const diameter = Math.ceil(stroke.radius * 2 + 2);
  const estimatedVisits = stampCount * diameter * diameter;
  if (stampCount > MAXIMUM_BRUSH_STAMPS || estimatedVisits > MAXIMUM_BRUSH_PIXEL_VISITS) {
    throw new RangeError('Brush stroke exceeds the bounded raster work limit');
  }

  let completedStamps = 0;
  const stamp = (x: number, y: number, pressure: number): void => {
    if (pressure <= 0) {
      completedStamps += 1;
      if (checkpoint !== undefined) {
        checkpoint(completedStamps, stampCount);
      }
      return;
    }
    const pressureRadius = stroke.radius * (0.25 + pressure * 0.75);
    const innerRadius = pressureRadius * stroke.hardness;
    const minimumX = Math.max(0, Math.floor(x - pressureRadius));
    const maximumX = Math.min(width - 1, Math.ceil(x + pressureRadius));
    const minimumY = Math.max(0, Math.floor(y - pressureRadius));
    const maximumY = Math.min(height - 1, Math.ceil(y + pressureRadius));
    for (let pixelY = minimumY; pixelY <= maximumY; pixelY += 1) {
      if (checkpoint !== undefined && (pixelY - minimumY) % 32 === 0) {
        checkpoint(completedStamps, stampCount);
      }
      for (let pixelX = minimumX; pixelX <= maximumX; pixelX += 1) {
        const distance = Math.hypot(pixelX + 0.5 - x, pixelY + 0.5 - y);
        if (distance > pressureRadius) {
          continue;
        }
        let edgeCoverage = 1;
        if (distance > innerRadius && pressureRadius > innerRadius) {
          edgeCoverage = 1 - smoothStep((distance - innerRadius) / (pressureRadius - innerRadius));
        }
        const deposit = clamp01(stroke.flow * pressure * edgeCoverage);
        const offset = pixelY * width + pixelX;
        const current = output[offset] / 255;
        const next = stroke.erase ? current * (1 - deposit) : 1 - (1 - current) * (1 - deposit);
        output[offset] = byteCoverage(next * 255);
      }
    }
    completedStamps += 1;
    if (checkpoint !== undefined) {
      checkpoint(completedStamps, stampCount);
    }
  };

  const first = stroke.points[0];
  stamp(first.x, first.y, first.pressure);
  for (let index = 1; index < stroke.points.length; index += 1) {
    const previous = stroke.points[index - 1];
    const current = stroke.points[index];
    const distance = Math.hypot(current.x - previous.x, current.y - previous.y);
    const steps = Math.max(1, Math.ceil(distance / spacing));
    for (let step = 1; step <= steps; step += 1) {
      const ratio = step / steps;
      stamp(
        previous.x + (current.x - previous.x) * ratio,
        previous.y + (current.y - previous.y) * ratio,
        previous.pressure + (current.pressure - previous.pressure) * ratio
      );
    }
  }
  return output;
}

export function createLinearGradientMask(
  width: number,
  height: number,
  spec: RasterLinearGradient
): Uint8Array {
  const output = createSolidMask(width, height, 0);
  const vectorX = spec.endX - spec.startX;
  const vectorY = spec.endY - spec.startY;
  const lengthSquared = vectorX * vectorX + vectorY * vectorY;
  if (!Number.isFinite(lengthSquared) || lengthSquared < 0.000001 || spec.hardness < 0 || spec.hardness > 1) {
    throw new RangeError('Linear gradient vector or hardness is invalid');
  }
  for (let y = 0; y < height; y += 1) {
    for (let x = 0; x < width; x += 1) {
      const projection = ((x + 0.5 - spec.startX) * vectorX + (y + 0.5 - spec.startY) * vectorY) /
        lengthSquared;
      let value = gradientRamp(projection, spec.hardness);
      if (spec.invert) {
        value = 1 - value;
      }
      output[y * width + x] = byteCoverage(value * 255);
    }
  }
  return output;
}

export function createRadialGradientMask(
  width: number,
  height: number,
  spec: RasterRadialGradient
): Uint8Array {
  const output = createSolidMask(width, height, 0);
  if (!Number.isFinite(spec.centerX) || !Number.isFinite(spec.centerY) || !Number.isFinite(spec.radiusX) ||
    !Number.isFinite(spec.radiusY) || spec.radiusX <= 0 || spec.radiusY <= 0 ||
    spec.hardness < 0 || spec.hardness > 1) {
    throw new RangeError('Radial gradient center, radius, or hardness is invalid');
  }
  for (let y = 0; y < height; y += 1) {
    for (let x = 0; x < width; x += 1) {
      const normalizedX = (x + 0.5 - spec.centerX) / spec.radiusX;
      const normalizedY = (y + 0.5 - spec.centerY) / spec.radiusY;
      const distance = Math.hypot(normalizedX, normalizedY);
      let value = 0;
      if (distance <= spec.hardness) {
        value = 1;
      } else if (distance < 1 && spec.hardness < 1) {
        value = 1 - smoothStep((distance - spec.hardness) / (1 - spec.hardness));
      }
      if (spec.invert) {
        value = 1 - value;
      }
      output[y * width + x] = byteCoverage(value * 255);
    }
  }
  return output;
}

export function createLuminanceRangeMask(
  rgba: Uint8Array,
  width: number,
  height: number,
  minimum: number,
  maximum: number,
  feather: number,
  invert: boolean
): Uint8Array {
  if (rgba.length !== width * height * 4 || minimum < 0 || maximum > 255 || minimum > maximum ||
    feather < 0 || feather > 255) {
    throw new RangeError('Luminance range inputs are invalid');
  }
  const output = createSolidMask(width, height, 0);
  for (let index = 0; index < output.length; index += 1) {
    const offset = index * 4;
    const luminance = rgba[offset] * 0.2126 + rgba[offset + 1] * 0.7152 + rgba[offset + 2] * 0.0722;
    let value = rangeMembership(luminance, minimum, maximum, feather) * (rgba[offset + 3] / 255);
    if (invert) {
      value = 1 - value;
    }
    output[index] = byteCoverage(value * 255);
  }
  return output;
}

export function createColorRangeMask(
  rgba: Uint8Array,
  width: number,
  height: number,
  targetRed: number,
  targetGreen: number,
  targetBlue: number,
  tolerance: number,
  feather: number,
  invert: boolean
): Uint8Array {
  const maximumDistance = Math.sqrt(3 * 255 * 255);
  if (rgba.length !== width * height * 4 || targetRed < 0 || targetRed > 255 || targetGreen < 0 ||
    targetGreen > 255 || targetBlue < 0 || targetBlue > 255 || tolerance < 0 ||
    tolerance > maximumDistance || feather < 0 || feather > maximumDistance) {
    throw new RangeError('Color range inputs are invalid');
  }
  const output = createSolidMask(width, height, 0);
  for (let index = 0; index < output.length; index += 1) {
    const offset = index * 4;
    const redDelta = rgba[offset] - targetRed;
    const greenDelta = rgba[offset + 1] - targetGreen;
    const blueDelta = rgba[offset + 2] - targetBlue;
    const distance = Math.sqrt(redDelta * redDelta + greenDelta * greenDelta + blueDelta * blueDelta);
    let value = distance <= tolerance ? 1 : 0;
    if (distance > tolerance && feather > 0) {
      value = 1 - smoothStep((distance - tolerance) / feather);
    }
    value *= rgba[offset + 3] / 255;
    if (invert) {
      value = 1 - value;
    }
    output[index] = byteCoverage(value * 255);
  }
  return output;
}

export function combineMasks(
  left: Uint8Array,
  right: Uint8Array,
  mode: RasterMaskCombineMode
): Uint8Array {
  if (left.length !== right.length || left.length === 0) {
    throw new RangeError('Masks must have the same non-zero pixel count');
  }
  const output = new Uint8Array(left.length);
  for (let index = 0; index < output.length; index += 1) {
    if (mode === 'union') {
      output[index] = Math.max(left[index], right[index]);
    } else if (mode === 'intersection') {
      output[index] = Math.min(left[index], right[index]);
    } else if (mode === 'subtract') {
      output[index] = Math.max(0, left[index] - right[index]);
    } else {
      throw new RangeError('Unsupported mask combination mode');
    }
  }
  return output;
}

export function invertMask(source: Uint8Array): Uint8Array {
  if (source.length === 0) {
    throw new RangeError('Mask must not be empty');
  }
  const output = new Uint8Array(source.length);
  for (let index = 0; index < source.length; index += 1) {
    output[index] = 255 - source[index];
  }
  return output;
}

/**
 * 使用归一化图像坐标对任意尺寸蒙版做双线性采样。调用方可让低分辨率蒙版稳定作用于高分辨率导出，
 * 也可让全尺寸蒙版跟随缩略输出；边界使用 clamp-to-edge，返回 0 到 255 的浮点覆盖率。
 */
export function sampleMaskBilinear(
  coverage: Uint8Array,
  width: number,
  height: number,
  normalizedX: number,
  normalizedY: number
): number {
  validateRaster(coverage, width, height);
  assertFinite(normalizedX, 'normalizedX');
  assertFinite(normalizedY, 'normalizedY');
  const sourceX = clamp01(normalizedX) * (width - 1);
  const sourceY = clamp01(normalizedY) * (height - 1);
  const left = Math.floor(sourceX);
  const top = Math.floor(sourceY);
  const right = Math.min(width - 1, left + 1);
  const bottom = Math.min(height - 1, top + 1);
  const xMix = sourceX - left;
  const yMix = sourceY - top;
  const topValue = coverage[top * width + left] * (1 - xMix) + coverage[top * width + right] * xMix;
  const bottomValue = coverage[bottom * width + left] * (1 - xMix) +
    coverage[bottom * width + right] * xMix;
  return topValue * (1 - yMix) + bottomValue * yMix;
}

/**
 * 把蒙版按归一化画布坐标重采样到目标尺寸。目标边缘与源边缘精确对齐；单像素轴采样源轴中心。
 * 该函数只返回新的覆盖率缓冲区，不修改输入，供不同分辨率的局部蒙版做真实布尔组合。
 */
export function resampleMaskBilinear(
  coverage: Uint8Array,
  width: number,
  height: number,
  targetWidth: number,
  targetHeight: number
): Uint8Array {
  validateRaster(coverage, width, height);
  if (!Number.isInteger(targetWidth) || !Number.isInteger(targetHeight) || targetWidth <= 0 || targetHeight <= 0) {
    throw new RangeError('Target mask dimensions must be positive integers');
  }
  if (width === targetWidth && height === targetHeight) {
    return new Uint8Array(coverage);
  }
  const result = new Uint8Array(targetWidth * targetHeight);
  for (let y = 0; y < targetHeight; y += 1) {
    const normalizedY = targetHeight === 1 ? 0.5 : y / (targetHeight - 1);
    for (let x = 0; x < targetWidth; x += 1) {
      const normalizedX = targetWidth === 1 ? 0.5 : x / (targetWidth - 1);
      result[y * targetWidth + x] = byteCoverage(
        sampleMaskBilinear(coverage, width, height, normalizedX, normalizedY)
      );
    }
  }
  return result;
}
