export type LayerMaskKind = 'blank' | 'brush' | 'linear-gradient' | 'radial-gradient' |
  'luminance-range' | 'color-range' | 'combined' | 'inverted' | 'selection' |
  'sky' | 'ground' | 'stars' | 'hdr-deghost' | 'focus-source' | 'panorama-seam' |
  'milky-way-boundary';

export type MaskPaintMode = 'add' | 'erase';

export type MaskCombineMode = 'union' | 'intersection' | 'subtract';

export interface MaskSize {
  width: number;
  height: number;
}

/**
 * 画笔坐标使用目标蒙版的像素坐标，而不是屏幕 vp。调用方应先完成画布到图像的坐标换算。
 */
export interface MaskBrushPoint {
  x: number;
  y: number;
  /** 0 到 1；未提供压感的指针应传 1。 */
  pressure: number;
}

export interface MaskBrushStroke {
  points: MaskBrushPoint[];
  /** 画笔最大半径，单位为目标图像像素。 */
  radius: number;
  /** 0 为完全羽化，1 为硬边。 */
  hardness: number;
  /** 单次笔触沉积量，范围 0 到 1。 */
  flow: number;
  mode: MaskPaintMode;
}

export interface LinearGradientMaskSpec {
  startX: number;
  startY: number;
  endX: number;
  endY: number;
  /** 0 为线性过渡，1 会把主要过渡压缩到中线附近。 */
  hardness: number;
  invert: boolean;
}

export interface RadialGradientMaskSpec {
  centerX: number;
  centerY: number;
  radiusX: number;
  radiusY: number;
  /** 0 为从中心持续羽化，1 为椭圆硬边。 */
  hardness: number;
  invert: boolean;
}

export interface LuminanceRangeMaskSpec {
  /** 选取的亮度区间，使用 0 到 255 的 Rec.709 亮度值。 */
  minimum: number;
  maximum: number;
  /** 区间两侧的羽化宽度，范围 0 到 255。 */
  feather: number;
  invert: boolean;
}

export interface MaskRgbColor {
  red: number;
  green: number;
  blue: number;
}

export interface ColorRangeMaskSpec {
  target: MaskRgbColor;
  /** RGB 欧氏距离内的完全选中半径，范围 0 到 441.673。 */
  tolerance: number;
  /** 容差边缘之外的附加羽化距离，范围 0 到 441.673。 */
  feather: number;
  invert: boolean;
}

export interface SkyMaskSpec {
  /** 0 到 1；默认 0.55。 */
  sensitivity: number;
  /** 0 到 64 像素；默认 6。 */
  featherRadius: number;
  /** 0 到 1；默认 0.68。 */
  edgeProtection: number;
}

/** 地景使用同一参数分析天空，再在可见像素域内取精确互补。 */
export type GroundMaskSpec = SkyMaskSpec;

export interface StarMaskSpec {
  /** 0 到 1；默认 0.58。 */
  sensitivity: number;
  /** 0 到 8 像素；默认 2.5。 */
  radius: number;
  /** 0 到 255；默认 72。 */
  minimumBrightness: number;
  /** 0 到 1；默认 0.18，用于排除单通道热像素。 */
  colorProtection: number;
}

export type SemanticMaskProgressPhase = 'decoding' | 'analyzing' | 'feathering' | 'encoding';

export interface SemanticMaskProgress {
  phase: SemanticMaskProgressPhase;
  completed: number;
  total: number;
  fraction: number;
}

export type SemanticMaskProgressHandler = (progress: SemanticMaskProgress) => void;

export interface LayerMaskDescriptor {
  maskUri: string;
  width: number;
  height: number;
  pixelCount: number;
  format: 'PNG';
  /** 当前落盘格式把覆盖率同时写入 R/G/B/A 四通道，便于灰度预览和 Alpha 消费。 */
  channelEncoding: 'GRAY_ALPHA_8';
  kind: LayerMaskKind;
  createdAt: number;
  minimumCoverage: number;
  maximumCoverage: number;
  nonZeroPixelCount: number;
}

export interface LoadedLayerMask {
  descriptor: LayerMaskDescriptor;
  /** 每像素一个 0 到 255 覆盖率值，长度严格等于 width * height。 */
  coverage: Uint8Array;
}

export interface LayerMaskCapabilityReport {
  rasterBrush: true;
  linearGradient: true;
  radialGradient: true;
  luminanceRange: true;
  colorRange: true;
  booleanComposition: true;
  semanticSky: true;
  semanticGround: true;
  semanticStars: true;
  semanticOffline: true;
  semanticPersistentPng: true;
  semanticImplementation: 'LOCAL_LANDSCAPE_HEURISTIC_V1';
  semanticLimitations: string[];
}

export type RasterMaskErrorCode = 'INVALID_DIMENSIONS' | 'PIXEL_LIMIT_EXCEEDED' | 'INVALID_PARAMETER' |
  'SOURCE_MISSING' | 'SOURCE_DECODE_FAILED' | 'MASK_DECODE_FAILED' | 'MASK_ENCODING_INVALID' |
  'MASK_DIMENSION_MISMATCH' | 'MASK_WRITE_FAILED' | 'WORK_LIMIT_EXCEEDED' | 'NO_CONFIDENT_REGION' |
  'TASK_FAILED' | 'CANCELLED';

export class RasterMaskError extends Error {
  readonly code: RasterMaskErrorCode;
  readonly recoverable: boolean;

  constructor(code: RasterMaskErrorCode, message: string, recoverable: boolean) {
    super(message);
    this.code = code;
    this.recoverable = recoverable;
  }
}
