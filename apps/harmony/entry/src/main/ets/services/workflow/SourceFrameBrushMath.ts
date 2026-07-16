export interface SourceFrameBrushCropMath {
  x: number;
  y: number;
  width: number;
  height: number;
}

export interface SourceFrameBrushAffineMath {
  a: number;
  b: number;
  c: number;
  d: number;
  tx: number;
  ty: number;
}

export interface SourceFrameBrushPointMath {
  x: number;
  y: number;
}

export interface SourceFrameBrushBoundsMath {
  left: number;
  top: number;
  right: number;
  bottom: number;
}

export interface SourceFrameBrushCompositeMathResult {
  pixels: Uint8Array;
  affectedPixelCount: number;
  bounds?: SourceFrameBrushBoundsMath;
}

/** 宽色域 PNG 重编码后以工作 sRGB 复解码，允许 RGB 1–2 级量化，但 Alpha 必须完全一致。 */
export function firstSourceFrameBrushRoundTripMismatch(
  expected: Uint8Array,
  actual: Uint8Array,
  decodedPremultiplied: boolean,
  rgbTolerance: number,
  checkpoint?: (completed: number, total: number) => void
): number {
  if (expected.length !== actual.length || expected.length % 4 !== 0 ||
    !Number.isInteger(rgbTolerance) || rgbTolerance < 0 || rgbTolerance > 4) {
    return Math.min(expected.length, actual.length) + 1;
  }
  for (let offset = 0; offset < expected.length; offset += 4) {
    const alpha = expected[offset + 3];
    if (actual[offset + 3] !== alpha) {
      return offset + 4;
    }
    for (let channel = 0; channel < 3; channel += 1) {
      if (alpha === 0) {
        continue;
      }
      const expectedValue = decodedPremultiplied
        ? Math.round(expected[offset + channel] * alpha / 255)
        : expected[offset + channel];
      const tolerance = rgbTolerance + (decodedPremultiplied ? 1 : 0);
      if (Math.abs(expectedValue - actual[offset + channel]) > tolerance) {
        return offset + channel + 1;
      }
    }
    if (checkpoint !== undefined && (offset + 4) % 262_144 === 0) {
      checkpoint(offset + 4, expected.length);
    }
  }
  return 0;
}

function finite(value: number): boolean {
  return Number.isFinite(value);
}

export function mapSourceFrameBrushPoint(
  resultX: number,
  resultY: number,
  crop: SourceFrameBrushCropMath,
  affine: SourceFrameBrushAffineMath
): SourceFrameBrushPointMath {
  const referenceX = resultX + crop.x;
  const referenceY = resultY + crop.y;
  return {
    x: affine.a * referenceX + affine.b * referenceY + affine.tx,
    y: affine.c * referenceX + affine.d * referenceY + affine.ty
  };
}

/**
 * 来源刷不能对无法证明安全的坐标关系做近似。四角在仿射下都位于来源帧内，
 * 即可证明整个轴对齐结果矩形都在凸的来源矩形内。
 */
export function isSourceFrameBrushMappingSafe(
  resultWidth: number,
  resultHeight: number,
  sourceWidth: number,
  sourceHeight: number,
  crop: SourceFrameBrushCropMath,
  affine: SourceFrameBrushAffineMath,
  tolerance: number = 0.01
): boolean {
  if (!Number.isInteger(resultWidth) || !Number.isInteger(resultHeight) || resultWidth <= 0 || resultHeight <= 0 ||
    !Number.isInteger(sourceWidth) || !Number.isInteger(sourceHeight) || sourceWidth <= 0 || sourceHeight <= 0 ||
    !Number.isInteger(crop.width) || !Number.isInteger(crop.height) || crop.width !== resultWidth ||
    crop.height !== resultHeight || !finite(crop.x) || !finite(crop.y) ||
    !finite(affine.a) || !finite(affine.b) || !finite(affine.c) || !finite(affine.d) ||
    !finite(affine.tx) || !finite(affine.ty) || !finite(tolerance) || tolerance < 0) {
    return false;
  }
  const determinant = affine.a * affine.d - affine.b * affine.c;
  if (Math.abs(determinant) < 0.000001) {
    return false;
  }
  const corners: SourceFrameBrushPointMath[] = [
    mapSourceFrameBrushPoint(0, 0, crop, affine),
    mapSourceFrameBrushPoint(resultWidth - 1, 0, crop, affine),
    mapSourceFrameBrushPoint(0, resultHeight - 1, crop, affine),
    mapSourceFrameBrushPoint(resultWidth - 1, resultHeight - 1, crop, affine)
  ];
  for (let index = 0; index < corners.length; index += 1) {
    const point = corners[index];
    if (point.x < -tolerance || point.y < -tolerance ||
      point.x > sourceWidth - 1 + tolerance || point.y > sourceHeight - 1 + tolerance) {
      return false;
    }
  }
  return true;
}

function sampleBilinear(
  pixels: Uint8Array,
  width: number,
  height: number,
  x: number,
  y: number,
  output: Float32Array
): boolean {
  // 对小于 0.01 像素的裁切舍入误差夹紧；更大的越界必须由安全校验阻断。
  if (x < -0.01 || y < -0.01 || x > width - 1 + 0.01 || y > height - 1 + 0.01) {
    return false;
  }
  const safeX = Math.max(0, Math.min(width - 1, x));
  const safeY = Math.max(0, Math.min(height - 1, y));
  const x0 = Math.floor(safeX);
  const y0 = Math.floor(safeY);
  const x1 = Math.min(width - 1, x0 + 1);
  const y1 = Math.min(height - 1, y0 + 1);
  const fx = safeX - x0;
  const fy = safeY - y0;
  const topLeft = (y0 * width + x0) * 4;
  const topRight = (y0 * width + x1) * 4;
  const bottomLeft = (y1 * width + x0) * 4;
  const bottomRight = (y1 * width + x1) * 4;
  for (let channel = 0; channel < 4; channel += 1) {
    const top = pixels[topLeft + channel] * (1 - fx) + pixels[topRight + channel] * fx;
    const bottom = pixels[bottomLeft + channel] * (1 - fx) + pixels[bottomRight + channel] * fx;
    output[channel] = top * (1 - fy) + bottom * fy;
  }
  return true;
}

/**
 * 将已对齐来源帧按画笔覆盖率混入结果像素。coverage 已包含直径、硬度、流量和压感；
 * selectionCoverage 为空表示不限制选区，否则继续与活动选区相乘。
 */
export function compositeSourceFrameBrush(
  target: Uint8Array,
  resultWidth: number,
  resultHeight: number,
  source: Uint8Array,
  sourceWidth: number,
  sourceHeight: number,
  coverage: Uint8Array,
  selectionCoverage: Uint8Array,
  crop: SourceFrameBrushCropMath,
  affine: SourceFrameBrushAffineMath
): SourceFrameBrushCompositeMathResult {
  if (target.length !== resultWidth * resultHeight * 4 || source.length !== sourceWidth * sourceHeight * 4 ||
    coverage.length !== resultWidth * resultHeight ||
    (selectionCoverage.length !== 0 && selectionCoverage.length !== resultWidth * resultHeight)) {
    throw new RangeError('Source frame brush buffer dimensions do not match');
  }
  if (!isSourceFrameBrushMappingSafe(
    resultWidth, resultHeight, sourceWidth, sourceHeight, crop, affine
  )) {
    throw new RangeError('Source frame brush mapping is not safe for the complete result raster');
  }
  const output = new Uint8Array(target);
  const sample = new Float32Array(4);
  let affectedPixelCount = 0;
  let left = resultWidth;
  let top = resultHeight;
  let right = -1;
  let bottom = -1;
  for (let y = 0; y < resultHeight; y += 1) {
    for (let x = 0; x < resultWidth; x += 1) {
      const pixel = y * resultWidth + x;
      const brush = coverage[pixel] / 255;
      const selection = selectionCoverage.length === 0 ? 1 : selectionCoverage[pixel] / 255;
      const weight = brush * selection;
      if (weight <= 0) {
        continue;
      }
      const mapped = mapSourceFrameBrushPoint(x, y, crop, affine);
      if (!sampleBilinear(source, sourceWidth, sourceHeight, mapped.x, mapped.y, sample)) {
        throw new RangeError('Source frame brush sampled outside the proven alignment crop');
      }
      const offset = pixel * 4;
      let changed = false;
      for (let channel = 0; channel < 4; channel += 1) {
        const next = Math.max(0, Math.min(255,
          Math.round(target[offset + channel] * (1 - weight) + sample[channel] * weight)
        ));
        if (next !== target[offset + channel]) {
          changed = true;
        }
        output[offset + channel] = next;
      }
      if (changed) {
        affectedPixelCount += 1;
        left = Math.min(left, x);
        top = Math.min(top, y);
        right = Math.max(right, x);
        bottom = Math.max(bottom, y);
      }
    }
  }
  return {
    pixels: output,
    affectedPixelCount,
    bounds: affectedPixelCount === 0 ? undefined : { left, top, right, bottom }
  };
}
