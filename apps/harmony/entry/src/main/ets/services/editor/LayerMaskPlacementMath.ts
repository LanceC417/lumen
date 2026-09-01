/** 纯数学模块使用结构类型，避免 TS 内核反向依赖 ArkTS 平台模型。 */
interface MaskSize {
  width: number;
  height: number;
}

interface LinearGradientMaskSpec {
  startX: number;
  startY: number;
  endX: number;
  endY: number;
  hardness: number;
  invert: boolean;
}

interface RadialGradientMaskSpec {
  centerX: number;
  centerY: number;
  radiusX: number;
  radiusY: number;
  hardness: number;
  invert: boolean;
}

/** 画布上的渐变手柄统一使用 0..1 图像坐标，避免缩放或旋转视口改变蒙版几何。 */
export interface LayerMaskPlacement {
  startX: number;
  startY: number;
  endX: number;
  endY: number;
}

function clampUnit(value: number): number {
  return Math.max(0, Math.min(1, Number.isFinite(value) ? value : 0));
}

function clampHardness(value: number): number {
  return Math.max(0, Math.min(1, Number.isFinite(value) ? value : 0));
}

export function normalizeLayerMaskPlacement(startX: number, startY: number,
  endX: number, endY: number): LayerMaskPlacement {
  return {
    startX: clampUnit(startX),
    startY: clampUnit(startY),
    endX: clampUnit(endX),
    endY: clampUnit(endY)
  };
}

export function linearGradientSpecFromPlacement(placement: LayerMaskPlacement,
  size: MaskSize, hardness: number): LinearGradientMaskSpec {
  const normalized = normalizeLayerMaskPlacement(
    placement.startX, placement.startY, placement.endX, placement.endY
  );
  return {
    startX: normalized.startX * size.width,
    startY: normalized.startY * size.height,
    endX: normalized.endX * size.width,
    endY: normalized.endY * size.height,
    hardness: clampHardness(hardness),
    invert: false
  };
}

export function radialGradientSpecFromPlacement(placement: LayerMaskPlacement,
  size: MaskSize, hardness: number): RadialGradientMaskSpec {
  const normalized = normalizeLayerMaskPlacement(
    placement.startX, placement.startY, placement.endX, placement.endY
  );
  return {
    centerX: normalized.startX * size.width,
    centerY: normalized.startY * size.height,
    radiusX: Math.max(1, Math.abs(normalized.endX - normalized.startX) * size.width),
    radiusY: Math.max(1, Math.abs(normalized.endY - normalized.startY) * size.height),
    hardness: clampHardness(hardness),
    invert: false
  };
}

export function layerMaskPlacementHasExtent(placement: LayerMaskPlacement,
  displayWidth: number, displayHeight: number): boolean {
  const deltaX = (placement.endX - placement.startX) * Math.max(1, displayWidth);
  const deltaY = (placement.endY - placement.startY) * Math.max(1, displayHeight);
  return Math.sqrt(deltaX * deltaX + deltaY * deltaY) >= 4;
}
