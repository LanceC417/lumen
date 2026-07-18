import { mapDenseFlowPoint, type DenseFlowField } from './DenseFlowAlignmentMath.ts';

export interface AdvancedAlignmentCropBounds {
  left: number;
  top: number;
  right: number;
  bottom: number;
}

/** 将一条仿射下界约束投影到轴对齐公共裁切框。 */
export function shrinkCropForMinimum(bounds: AdvancedAlignmentCropBounds,
  coefficientX: number, coefficientY: number, constant: number, minimum: number): void {
  const selectedX = coefficientX >= 0 ? bounds.left : bounds.right;
  const selectedY = coefficientY >= 0 ? bounds.top : bounds.bottom;
  const deficit = minimum - (coefficientX * selectedX + coefficientY * selectedY + constant);
  if (deficit <= 0) return;
  const denominator = coefficientX * coefficientX + coefficientY * coefficientY;
  if (denominator <= 0.0000001) {
    bounds.left = bounds.right + 1;
    return;
  }
  const changeX = deficit * Math.abs(coefficientX) / denominator;
  const changeY = deficit * Math.abs(coefficientY) / denominator;
  if (coefficientX >= 0) bounds.left += changeX; else bounds.right -= changeX;
  if (coefficientY >= 0) bounds.top += changeY; else bounds.bottom -= changeY;
}

/** 将一条仿射上界约束投影到轴对齐公共裁切框。 */
export function shrinkCropForMaximum(bounds: AdvancedAlignmentCropBounds,
  coefficientX: number, coefficientY: number, constant: number, maximum: number): void {
  const selectedX = coefficientX >= 0 ? bounds.right : bounds.left;
  const selectedY = coefficientY >= 0 ? bounds.bottom : bounds.top;
  const excess = coefficientX * selectedX + coefficientY * selectedY + constant - maximum;
  if (excess <= 0) return;
  const denominator = coefficientX * coefficientX + coefficientY * coefficientY;
  if (denominator <= 0.0000001) {
    bounds.left = bounds.right + 1;
    return;
  }
  const changeX = excess * Math.abs(coefficientX) / denominator;
  const changeY = excess * Math.abs(coefficientY) / denominator;
  if (coefficientX >= 0) bounds.right -= changeX; else bounds.left += changeX;
  if (coefficientY >= 0) bounds.bottom -= changeY; else bounds.top += changeY;
}

interface UnsafeCropSides {
  left: boolean;
  top: boolean;
  right: boolean;
  bottom: boolean;
}

/**
 * 把越界样点归因到离它最近的裁切边。直接把“上边存在右侧越界”归因给上边会造成
 * 无谓的双向裁切；按坐标轴归因后，纯平移可保留理论最大公共矩形。
 */
function unsafeCropSides(bounds: AdvancedAlignmentCropBounds, sourceWidth: number,
  sourceHeight: number, denseFlow: DenseFlowField): UnsafeCropSides {
  const result: UnsafeCropSides = { left: false, top: false, right: false, bottom: false };
  const columns = Math.max(33, denseFlow.columns * 2 + 1);
  const rows = Math.max(33, denseFlow.rows * 2 + 1);
  const centerX = (bounds.left + bounds.right) * 0.5;
  const centerY = (bounds.top + bounds.bottom) * 0.5;
  for (let row = 0; row < rows; row += 1) {
    const y = bounds.top + (bounds.bottom - bounds.top) * row / Math.max(1, rows - 1);
    for (let column = 0; column < columns; column += 1) {
      const x = bounds.left + (bounds.right - bounds.left) * column / Math.max(1, columns - 1);
      const mapped = mapDenseFlowPoint(denseFlow, { x, y });
      if (!Number.isFinite(mapped.x) || !Number.isFinite(mapped.y)) {
        return { left: true, top: true, right: true, bottom: true };
      }
      if (mapped.x < 0 || mapped.x > sourceWidth - 1) {
        if (x <= centerX) result.left = true; else result.right = true;
      }
      if (mapped.y < 0 || mapped.y > sourceHeight - 1) {
        if (y <= centerY) result.top = true; else result.bottom = true;
      }
    }
  }
  return result;
}

/**
 * 单应与局部残差不再构成四条线性半平面，因此从仿射安全框逐边收紧，并同时检查
 * 内部网格。若无法证明整个矩形可采样，返回空范围，使上层失败关闭而不是混入透明像素。
 */
export function shrinkAdvancedAlignmentCropBounds(bounds: AdvancedAlignmentCropBounds,
  sourceWidth: number, sourceHeight: number, denseFlow: DenseFlowField): void {
  for (let iteration = 0; iteration < 192; iteration += 1) {
    const width = bounds.right - bounds.left;
    const height = bounds.bottom - bounds.top;
    if (width < 32 || height < 32) {
      bounds.left = bounds.right + 1;
      return;
    }
    const stepX = Math.max(0.5, width / 256);
    const stepY = Math.max(0.5, height / 256);
    const unsafe = unsafeCropSides(bounds, sourceWidth, sourceHeight, denseFlow);
    if (!unsafe.left && !unsafe.right && !unsafe.top && !unsafe.bottom) return;
    if (unsafe.left) bounds.left += stepX;
    if (unsafe.right) bounds.right -= stepX;
    if (unsafe.top) bounds.top += stepY;
    if (unsafe.bottom) bounds.bottom -= stepY;
  }
  bounds.left = bounds.right + 1;
}
