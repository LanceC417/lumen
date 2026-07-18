import { EditorSession } from './EditorSession';
import { PixelBrushBounds, PixelBrushPoint } from './PixelBrushContracts';

/** HDR / 景深合成在完成时写出的不可变像素配准合同。 */
export interface SourceFrameAlignmentCrop {
  x: number;
  y: number;
  width: number;
  height: number;
}

/** 结果参考坐标到某一来源帧（完成 EXIF 方向复位后）像素坐标的仿射映射。 */
export interface SourceFrameAlignmentTransform {
  assetId: string;
  sourceWidth: number;
  sourceHeight: number;
  sourceSizeBytes: number;
  a: number;
  b: number;
  c: number;
  d: number;
  tx: number;
  ty: number;
  score: number;
  confidence: number;
  overlapRatio: number;
  mappingModel: 'AFFINE' | 'PROJECTIVE_DENSE';
  /** 参考帧坐标到来源帧坐标的 3×3 单应矩阵。 */
  projectiveH?: number[];
  denseColumns?: number;
  denseRows?: number;
  denseSpacingX?: number;
  denseSpacingY?: number;
  denseNodes?: SourceFrameAlignmentFlowNode[];
}

export interface SourceFrameAlignmentFlowNode {
  referenceX: number;
  referenceY: number;
  residualX: number;
  residualY: number;
  confidence: number;
}

export interface SourceFrameAlignmentManifest {
  kind: 'lumen-source-frame-alignment';
  version: number;
  workflowKind: 'hdr' | 'focus-stack';
  jobId: string;
  taskId: string;
  assetSetId: string;
  referenceAssetId: string;
  outputColorProfile: string;
  resultWidth: number;
  resultHeight: number;
  crop: SourceFrameAlignmentCrop;
  sources: SourceFrameAlignmentTransform[];
  createdAt: string;
}

export interface SourceFrameBrushSource {
  assetId: string;
  displayName: string;
  localUri: string;
  isReference: boolean;
}

export interface SourceFrameBrushPreparation {
  layerId: string;
  workflowKind: 'hdr' | 'focus-stack';
  resultUri: string;
  width: number;
  height: number;
  sources: SourceFrameBrushSource[];
  selectedSourceAssetId: string;
  manifest: SourceFrameAlignmentManifest;
}

export interface SourceFrameBrushStroke {
  points: PixelBrushPoint[];
  radius: number;
  hardness: number;
  flow: number;
}

export type SourceFrameBrushPhase =
  'opening' | 'decoding' | 'selection' | 'painting' | 'encoding' | 'verifying' | 'committing' | 'complete';

export interface SourceFrameBrushProgress {
  phase: SourceFrameBrushPhase;
  fraction: number;
  completed: number;
  total: number;
}

export interface SourceFrameBrushDocumentResult {
  targetUri: string;
  sourceUri: string;
  sourceAssetId: string;
  assetUri: string;
  width: number;
  height: number;
  affectedPixelCount: number;
  bounds?: PixelBrushBounds;
  outputBytes: number;
  selectionApplied: boolean;
  format: 'PNG';
  execution: 'TASK_POOL';
  verification: 'FULL_RGBA_SEMANTIC';
}

export interface SourceFrameBrushCommitResult {
  session: EditorSession;
  layerId: string;
  assetUri: string;
}

export type SourceFrameBrushErrorCode =
  'UNSUPPORTED_RESULT' |
  'PROVENANCE_MISSING' |
  'SOURCE_CHANGED' |
  'INVALID_MAPPING' |
  'INVALID_STROKE' |
  'SELECTION_MISMATCH' |
  'SOURCE_DECODE_FAILED' |
  'PIXEL_LIMIT_EXCEEDED' |
  'NO_PIXELS_CHANGED' |
  'TASK_FAILED' |
  'ENCODE_FAILED' |
  'VERIFY_FAILED' |
  'COMMIT_FAILED' |
  'CANCELLED';

export class SourceFrameBrushError extends Error {
  readonly code: SourceFrameBrushErrorCode;
  readonly recoverable: boolean;

  constructor(code: SourceFrameBrushErrorCode, message: string, recoverable: boolean = true) {
    super(message);
    this.name = 'SourceFrameBrushError';
    this.code = code;
    this.recoverable = recoverable;
  }
}
