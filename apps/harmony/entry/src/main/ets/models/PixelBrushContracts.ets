import { EditorSession } from './EditorSession';

export type PixelBrushMode = 'paint' | 'erase';

export interface PixelBrushPoint {
  x: number;
  y: number;
  /** 0...1；无压感设备传 1。 */
  pressure: number;
}

export interface PixelBrushColor {
  red: number;
  green: number;
  blue: number;
  alpha: number;
}

export interface PixelBrushStroke {
  mode: PixelBrushMode;
  points: PixelBrushPoint[];
  /** 最大半径，目标图层像素。 */
  radius: number;
  /** 0 为完全软边，1 为硬边。 */
  hardness: number;
  /** 每次采样沉积量 0...1。 */
  flow: number;
  color: PixelBrushColor;
}

export interface PixelBrushBounds {
  left: number;
  top: number;
  right: number;
  bottom: number;
}

export interface PixelBrushDocumentResult {
  sourceUri: string;
  assetUri: string;
  width: number;
  height: number;
  affectedPixelCount: number;
  bounds?: PixelBrushBounds;
  outputBytes: number;
  mode: PixelBrushMode;
  selectionApplied: boolean;
  format: 'PNG';
  execution: 'TASK_POOL';
  /** PNG 复解码后，对全部 RGBA 像素执行透明度语义校验。 */
  verification: 'FULL_RGBA_SEMANTIC';
}

export interface PixelBrushSessionResult {
  session: EditorSession;
  layerId: string;
  documentResult: PixelBrushDocumentResult;
}

export type PixelBrushErrorCode =
  'INVALID_LAYER' |
  'INVALID_STROKE' |
  'SOURCE_MISSING' |
  'SOURCE_DECODE_FAILED' |
  'PIXEL_LIMIT_EXCEEDED' |
  'SELECTION_MISMATCH' |
  'TASK_FAILED' |
  'NO_PIXELS_CHANGED' |
  'ENCODE_FAILED' |
  'VERIFY_FAILED' |
  'COMMIT_FAILED' |
  'CANCELLED';

export class PixelBrushError extends Error {
  readonly code: PixelBrushErrorCode;
  readonly recoverable: boolean;

  constructor(code: PixelBrushErrorCode, message: string, recoverable: boolean = true) {
    super(message);
    this.name = 'PixelBrushError';
    this.code = code;
    this.recoverable = recoverable;
  }
}
