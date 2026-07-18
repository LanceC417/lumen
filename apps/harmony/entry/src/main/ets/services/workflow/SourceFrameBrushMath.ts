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
  mappingModel?: 'AFFINE' | 'PROJECTIVE_DENSE';
  projectiveH?: number[];
  denseColumns?: number;
  denseRows?: number;
  denseSpacingX?: number;
  denseSpacingY?: number;
  denseNodes?: SourceFrameBrushFlowNodeMath[];
}

export interface SourceFrameBrushFlowNodeMath {
  referenceX: number;
  referenceY: number;
  residualX: number;
  residualY: number;
  confidence: number;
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
  if (affine.mappingModel === 'PROJECTIVE_DENSE') {
    const h = affine.projectiveH;
    const nodes = affine.denseNodes;
    const columns = affine.denseColumns;
    const rows = affine.denseRows;
    const spacingX = affine.denseSpacingX;
    const spacingY = affine.denseSpacingY;
    if (h === undefined || h.length !== 9 || nodes === undefined || columns === undefined ||
      rows === undefined || spacingX === undefined || spacingY === undefined ||
      columns < 2 || rows < 2 || nodes.length !== columns * rows || spacingX <= 0 || spacingY <= 0) {
      return { x: Number.NaN, y: Number.NaN };
    }
    const denominator = h[6] * referenceX + h[7] * referenceY + h[8];
    if (!finite(denominator) || Math.abs(denominator) < 0.00000001) {
      return { x: Number.NaN, y: Number.NaN };
    }
    const projectedX = (h[0] * referenceX + h[1] * referenceY + h[2]) / denominator;
    const projectedY = (h[3] * referenceX + h[4] * referenceY + h[5]) / denominator;
    const gridX = Math.max(0, Math.min(columns - 1,
      (referenceX - nodes[0].referenceX) / spacingX));
    const gridY = Math.max(0, Math.min(rows - 1,
      (referenceY - nodes[0].referenceY) / spacingY));
    const x0 = Math.floor(gridX);
    const y0 = Math.floor(gridY);
    const x1 = Math.min(columns - 1, x0 + 1);
    const y1 = Math.min(rows - 1, y0 + 1);
    const fx = gridX - x0;
    const fy = gridY - y0;
    const indices = [y0 * columns + x0, y0 * columns + x1, y1 * columns + x0, y1 * columns + x1];
    const weights = [(1 - fx) * (1 - fy), fx * (1 - fy), (1 - fx) * fy, fx * fy];
    let residualX = 0;
    let residualY = 0;
    let weightSum = 0;
    for (let index = 0; index < indices.length; index += 1) {
      const node = nodes[indices[index]];
      const weight = weights[index] * Math.max(0, Math.min(1, node.confidence));
      residualX += node.residualX * weight;
      residualY += node.residualY * weight;
      weightSum += weight;
    }
    return weightSum <= 0.0001
      ? { x: projectedX, y: projectedY }
      : { x: projectedX + residualX / weightSum, y: projectedY + residualY / weightSum };
  }
  return {
    x: affine.a * referenceX + affine.b * referenceY + affine.tx,
    y: affine.c * referenceX + affine.d * referenceY + affine.ty
  };
}

/**
 * 仿射模型检查四角即可证明凸域安全；单应 + 稠密残差按网格加密采样并校验全部
 * 残差节点。执行阶段仍会对每个实际落笔像素做最终越界检查，二者共同构成失败关闭。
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
  if (affine.mappingModel !== 'PROJECTIVE_DENSE') {
    const determinant = affine.a * affine.d - affine.b * affine.c;
    if (Math.abs(determinant) < 0.000001) return false;
  }
  const samples = affine.mappingModel === 'PROJECTIVE_DENSE'
    ? Math.max(17, Math.min(65, Math.max(affine.denseColumns ?? 0, affine.denseRows ?? 0) * 2 + 1)) : 2;
  for (let sampleY = 0; sampleY < samples; sampleY += 1) {
    const y = (resultHeight - 1) * sampleY / Math.max(1, samples - 1);
    for (let sampleX = 0; sampleX < samples; sampleX += 1) {
      const x = (resultWidth - 1) * sampleX / Math.max(1, samples - 1);
      const point = mapSourceFrameBrushPoint(x, y, crop, affine);
      if (!finite(point.x) || !finite(point.y) || point.x < -tolerance || point.y < -tolerance ||
        point.x > sourceWidth - 1 + tolerance || point.y > sourceHeight - 1 + tolerance) {
        return false;
      }
    }
  }
  const nodes = affine.denseNodes;
  if (affine.mappingModel === 'PROJECTIVE_DENSE' && nodes !== undefined) {
    for (let index = 0; index < nodes.length; index += 1) {
      const resultX = nodes[index].referenceX - crop.x;
      const resultY = nodes[index].referenceY - crop.y;
      if (resultX < 0 || resultY < 0 || resultX > resultWidth - 1 || resultY > resultHeight - 1) continue;
      const point = mapSourceFrameBrushPoint(resultX, resultY, crop, affine);
      if (point.x < -tolerance || point.y < -tolerance ||
        point.x > sourceWidth - 1 + tolerance || point.y > sourceHeight - 1 + tolerance) return false;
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
