export type RasterSelectionShapeKind = 'rectangle' | 'ellipse' | 'polygon' | 'invert';
export type RasterSelectionCombineMode = 'replace' | 'add' | 'subtract' | 'intersect';

export interface RasterSelectionPoint {
  x: number;
  y: number;
}

export interface RasterSelectionOperation {
  operationId: string;
  shapeKind: RasterSelectionShapeKind;
  combineMode: RasterSelectionCombineMode;
  x: number;
  y: number;
  width: number;
  height: number;
  points: RasterSelectionPoint[];
  featherRadius: number;
  createdAt: number;
}

export interface RasterSelectionDescriptor {
  schemaVersion: number;
  coordinateSpace: string;
  targetLayerId: string;
  width: number;
  height: number;
  operations: RasterSelectionOperation[];
  createdAt: number;
  updatedAt: number;
}

export type SelectionRasterCheckpoint = (completedOperations: number, totalOperations: number) => void;
export type SelectionRasterCooperate = () => void;

const MAXIMUM_SELECTION_EDGE = 16_384;
const MAXIMUM_SELECTION_PIXELS = 24_000_000;
const MAXIMUM_SELECTION_OPERATIONS = 128;
const MAXIMUM_POLYGON_POINTS = 2_048;
const MAXIMUM_FEATHER_RADIUS = 4_096;
const MAXIMUM_RASTER_WORK = 600_000_000;

interface OperationBounds {
  left: number;
  top: number;
  right: number;
  bottom: number;
}

export function isValidSelectionDescriptor(descriptor: RasterSelectionDescriptor): boolean {
  try {
    validateSelectionDescriptor(descriptor);
    return true;
  } catch (_error) {
    return false;
  }
}

export function validateSelectionDescriptor(descriptor: RasterSelectionDescriptor): void {
  if (descriptor === undefined || descriptor === null || descriptor.schemaVersion !== 1 ||
    descriptor.coordinateSpace !== 'layer-pixels' || descriptor.targetLayerId.trim() === '') {
    throw new RangeError('Selection descriptor target or schema is invalid');
  }
  if (!Number.isInteger(descriptor.width) || !Number.isInteger(descriptor.height) ||
    descriptor.width <= 0 || descriptor.height <= 0 || descriptor.width > MAXIMUM_SELECTION_EDGE ||
    descriptor.height > MAXIMUM_SELECTION_EDGE || descriptor.width * descriptor.height > MAXIMUM_SELECTION_PIXELS) {
    throw new RangeError('Selection dimensions exceed the raster limit');
  }
  if (!Number.isFinite(descriptor.createdAt) || !Number.isFinite(descriptor.updatedAt) ||
    descriptor.createdAt < 0 || descriptor.updatedAt < descriptor.createdAt ||
    !Array.isArray(descriptor.operations) || descriptor.operations.length === 0 ||
    descriptor.operations.length > MAXIMUM_SELECTION_OPERATIONS) {
    throw new RangeError('Selection operation history is invalid');
  }
  const ids = new Set<string>();
  let estimatedWork = 0;
  for (let index = 0; index < descriptor.operations.length; index += 1) {
    const operation = descriptor.operations[index];
    validateOperation(operation);
    if (ids.has(operation.operationId)) {
      throw new RangeError('Selection operation identifiers must be unique');
    }
    ids.add(operation.operationId);
    if (operation.shapeKind === 'invert') {
      estimatedWork += descriptor.width * descriptor.height;
    } else {
      const bounds = operationBounds(operation, descriptor.width, descriptor.height);
      const area = Math.max(0, bounds.right - bounds.left) * Math.max(0, bounds.bottom - bounds.top);
      estimatedWork += area * (operation.shapeKind === 'polygon' ? operation.points.length : 1);
    }
    if (!Number.isSafeInteger(estimatedWork) || estimatedWork > MAXIMUM_RASTER_WORK) {
      throw new RangeError('Selection exceeds the bounded raster work limit');
    }
  }
}

/** 将有序向量操作栅格化为每像素 0...255 覆盖率。 */
export function rasterizeSelectionCoverage(
  descriptor: RasterSelectionDescriptor,
  checkpoint?: SelectionRasterCheckpoint,
  cooperate?: SelectionRasterCooperate
): Uint8Array {
  validateSelectionDescriptor(descriptor);
  let coverage = new Uint8Array(descriptor.width * descriptor.height);
  for (let operationIndex = 0; operationIndex < descriptor.operations.length; operationIndex += 1) {
    const operation = descriptor.operations[operationIndex];
    if (operation.shapeKind === 'invert') {
      for (let index = 0; index < coverage.length; index += 1) {
        coverage[index] = 255 - coverage[index];
        if (cooperate !== undefined && index % 262_144 === 0) {
          cooperate();
        }
      }
    } else {
      coverage = applyShapeOperation(coverage, descriptor.width, descriptor.height, operation, cooperate);
    }
    if (checkpoint !== undefined) {
      checkpoint(operationIndex + 1, descriptor.operations.length);
    }
  }
  return coverage;
}

function applyShapeOperation(
  base: Uint8Array,
  width: number,
  height: number,
  operation: RasterSelectionOperation,
  cooperate?: SelectionRasterCooperate
): Uint8Array {
  let output = base;
  if (operation.combineMode === 'replace') {
    output = new Uint8Array(base.length);
  } else if (operation.combineMode === 'intersect') {
    output = new Uint8Array(base.length);
  }
  const bounds = operationBounds(operation, width, height);
  for (let y = bounds.top; y < bounds.bottom; y += 1) {
    if (cooperate !== undefined && (y - bounds.top) % 32 === 0) {
      cooperate();
    }
    for (let x = bounds.left; x < bounds.right; x += 1) {
      const source = shapeCoverage(operation, x + 0.5, y + 0.5);
      const offset = y * width + x;
      const current = base[offset];
      if (operation.combineMode === 'replace') {
        output[offset] = source;
      } else if (operation.combineMode === 'add') {
        output[offset] = Math.max(current, source);
      } else if (operation.combineMode === 'subtract') {
        output[offset] = Math.round(current * (1 - source / 255));
      } else {
        output[offset] = Math.round(current * source / 255);
      }
    }
  }
  return output;
}

function shapeCoverage(operation: RasterSelectionOperation, pixelX: number, pixelY: number): number {
  let signedDistance = 0;
  if (operation.shapeKind === 'rectangle') {
    signedDistance = rectangleSignedDistance(operation, pixelX, pixelY);
  } else if (operation.shapeKind === 'ellipse') {
    signedDistance = ellipseSignedDistance(operation, pixelX, pixelY);
  } else {
    signedDistance = polygonSignedDistance(operation.points, pixelX, pixelY);
  }
  if (operation.featherRadius <= 0) {
    return signedDistance >= 0 ? 255 : 0;
  }
  const ramp = 0.5 + signedDistance / (2 * operation.featherRadius);
  const clamped = Math.max(0, Math.min(1, ramp));
  const smooth = clamped * clamped * (3 - 2 * clamped);
  return Math.max(0, Math.min(255, Math.round(smooth * 255)));
}

function rectangleSignedDistance(operation: RasterSelectionOperation, x: number, y: number): number {
  const left = operation.x;
  const top = operation.y;
  const right = operation.x + operation.width;
  const bottom = operation.y + operation.height;
  const outsideX = Math.max(left - x, 0, x - right);
  const outsideY = Math.max(top - y, 0, y - bottom);
  if (outsideX > 0 || outsideY > 0) {
    return -Math.hypot(outsideX, outsideY);
  }
  return Math.min(x - left, right - x, y - top, bottom - y);
}

function ellipseSignedDistance(operation: RasterSelectionOperation, x: number, y: number): number {
  const radiusX = operation.width / 2;
  const radiusY = operation.height / 2;
  const centerX = operation.x + radiusX;
  const centerY = operation.y + radiusY;
  const normalizedDistance = Math.hypot((x - centerX) / radiusX, (y - centerY) / radiusY);
  return (1 - normalizedDistance) * Math.min(radiusX, radiusY);
}

function polygonSignedDistance(points: RasterSelectionPoint[], x: number, y: number): number {
  let inside = false;
  let minimumDistanceSquared = Number.POSITIVE_INFINITY;
  for (let currentIndex = 0, previousIndex = points.length - 1;
    currentIndex < points.length; previousIndex = currentIndex, currentIndex += 1) {
    const current = points[currentIndex];
    const previous = points[previousIndex];
    if ((current.y > y) !== (previous.y > y)) {
      const crossingX = (previous.x - current.x) * (y - current.y) /
        (previous.y - current.y) + current.x;
      if (x < crossingX) {
        inside = !inside;
      }
    }
    minimumDistanceSquared = Math.min(
      minimumDistanceSquared,
      pointSegmentDistanceSquared(x, y, current.x, current.y, previous.x, previous.y)
    );
  }
  const distance = Math.sqrt(minimumDistanceSquared);
  return inside ? distance : -distance;
}

function pointSegmentDistanceSquared(
  x: number,
  y: number,
  startX: number,
  startY: number,
  endX: number,
  endY: number
): number {
  const dx = endX - startX;
  const dy = endY - startY;
  const lengthSquared = dx * dx + dy * dy;
  if (lengthSquared <= 0.0000001) {
    return (x - startX) * (x - startX) + (y - startY) * (y - startY);
  }
  const ratio = Math.max(0, Math.min(1, ((x - startX) * dx + (y - startY) * dy) / lengthSquared));
  const projectedX = startX + ratio * dx;
  const projectedY = startY + ratio * dy;
  return (x - projectedX) * (x - projectedX) + (y - projectedY) * (y - projectedY);
}

function operationBounds(
  operation: RasterSelectionOperation,
  width: number,
  height: number
): OperationBounds {
  let left = operation.x;
  let top = operation.y;
  let right = operation.x + operation.width;
  let bottom = operation.y + operation.height;
  if (operation.shapeKind === 'polygon') {
    left = Number.POSITIVE_INFINITY;
    top = Number.POSITIVE_INFINITY;
    right = Number.NEGATIVE_INFINITY;
    bottom = Number.NEGATIVE_INFINITY;
    for (let index = 0; index < operation.points.length; index += 1) {
      left = Math.min(left, operation.points[index].x);
      top = Math.min(top, operation.points[index].y);
      right = Math.max(right, operation.points[index].x);
      bottom = Math.max(bottom, operation.points[index].y);
    }
  }
  const padding = operation.featherRadius + 1;
  return {
    left: Math.max(0, Math.floor(left - padding)),
    top: Math.max(0, Math.floor(top - padding)),
    right: Math.min(width, Math.ceil(right + padding)),
    bottom: Math.min(height, Math.ceil(bottom + padding))
  };
}

function validateOperation(operation: RasterSelectionOperation): void {
  if (operation === undefined || operation === null || operation.operationId.trim() === '' ||
    !Number.isFinite(operation.createdAt) || operation.createdAt < 0 ||
    (operation.combineMode !== 'replace' && operation.combineMode !== 'add' &&
      operation.combineMode !== 'subtract' && operation.combineMode !== 'intersect') ||
    !Number.isFinite(operation.featherRadius) || operation.featherRadius < 0 ||
    operation.featherRadius > MAXIMUM_FEATHER_RADIUS || !Array.isArray(operation.points)) {
    throw new RangeError('Selection operation metadata is invalid');
  }
  if (operation.shapeKind === 'invert') {
    if (operation.featherRadius !== 0 || operation.points.length !== 0) {
      throw new RangeError('Selection invert operation cannot contain geometry');
    }
    return;
  }
  if (operation.shapeKind === 'rectangle' || operation.shapeKind === 'ellipse') {
    if (!Number.isFinite(operation.x) || !Number.isFinite(operation.y) ||
      !Number.isFinite(operation.width) || !Number.isFinite(operation.height) ||
      operation.width <= 0 || operation.height <= 0 || operation.points.length !== 0) {
      throw new RangeError('Rectangle or ellipse selection geometry is invalid');
    }
    return;
  }
  if (operation.shapeKind !== 'polygon' || operation.points.length < 3 ||
    operation.points.length > MAXIMUM_POLYGON_POINTS) {
    throw new RangeError('Polygon selection point count is invalid');
  }
  for (let index = 0; index < operation.points.length; index += 1) {
    if (!Number.isFinite(operation.points[index].x) || !Number.isFinite(operation.points[index].y)) {
      throw new RangeError('Polygon selection contains a non-finite point');
    }
  }
}
