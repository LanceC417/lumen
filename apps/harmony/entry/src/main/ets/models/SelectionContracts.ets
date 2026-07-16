export const LUMEN_SELECTION_SCHEMA_VERSION: number = 1;

export type SelectionShapeKind = 'rectangle' | 'ellipse' | 'polygon' | 'invert';
export type SelectionCombineMode = 'replace' | 'add' | 'subtract' | 'intersect';

export interface SelectionPoint {
  x: number;
  y: number;
}

/**
 * 选区操作使用目标图层的固有像素坐标，不保存屏幕 vp 或缩放后的画布坐标。
 * rectangle / ellipse 使用 x/y/width/height；polygon 使用 points；invert 不读取几何字段。
 */
export interface SelectionOperation {
  operationId: string;
  shapeKind: SelectionShapeKind;
  combineMode: SelectionCombineMode;
  x: number;
  y: number;
  width: number;
  height: number;
  points: SelectionPoint[];
  /** 羽化半径，单位为目标图层像素。 */
  featherRadius: number;
  createdAt: number;
}

/**
 * 可持久化的非破坏选区。反选也作为有序操作保存，因此反选后继续增、减、交仍有确定语义。
 * 选区栅格只是该描述的派生缓存，不会取代本描述写入项目历史。
 */
export interface SelectionDescriptor {
  schemaVersion: number;
  coordinateSpace: 'layer-pixels';
  targetLayerId: string;
  width: number;
  height: number;
  operations: SelectionOperation[];
  createdAt: number;
  updatedAt: number;
}

export type SelectionErrorCode =
  'INVALID_TARGET' |
  'INVALID_DIMENSIONS' |
  'INVALID_GEOMETRY' |
  'INVALID_COMBINE_MODE' |
  'TOO_MANY_OPERATIONS' |
  'TOO_MANY_POINTS' |
  'WORK_LIMIT_EXCEEDED' |
  'NO_SELECTION' |
  'TARGET_MISMATCH' |
  'RASTERIZE_FAILED' |
  'CANCELLED';

export class SelectionError extends Error {
  readonly code: SelectionErrorCode;
  readonly recoverable: boolean;

  constructor(code: SelectionErrorCode, message: string, recoverable: boolean = true) {
    super(message);
    this.name = 'SelectionError';
    this.code = code;
    this.recoverable = recoverable;
  }
}
