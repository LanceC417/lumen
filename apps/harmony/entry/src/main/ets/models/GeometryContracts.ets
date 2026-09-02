/** 图像像素尺寸。 */
export interface GeometrySize {
  width: number;
  height: number;
}

/**
 * Brown-Conrady 镜头模型。
 *
 * 坐标原点位于画面中心，x/y 使用相同的短边半径归一化。这里保存的是已由标定或
 * 用户手动输入的系数；Lumen 当前不内置、也不猜测镜头数据库参数。
 */
export interface BrownConradyCorrection {
  k1?: number;
  k2?: number;
  k3?: number;
  p1?: number;
  p2?: number;
}

/** 横向色差校正的通道采样半径比例，1 表示不校正。 */
export interface LateralChromaticAberrationCorrection {
  redScale?: number;
  blueScale?: number;
}

/**
 * 暗角增益。amount 为边缘校正强度，falloff 控制从中心到边缘的增益曲线。
 * amount=0 时不改变像素。
 */
export interface VignetteCorrection {
  amount?: number;
  falloff?: number;
}

/** 已解析镜头档案的非破坏来源；缺失时表示手动系数或旧项目。 */
export interface LensProfileProvenance {
  applicationVersion: string;
  profileId: string;
  profileVersion: string;
  resolvedCoefficientsFingerprint: string;
  sourceMetadataFingerprint: string;
}

/** 最终变换画面四边的归一化裁切比例。 */
export interface GeometryCrop {
  left?: number;
  top?: number;
  right?: number;
  bottom?: number;
}

/**
 * 单次逆向重采样参数。所有字段都可省略，省略后的整体变换严格等价于恒等变换。
 * 正旋转角在屏幕坐标系中为顺时针；horizonDegrees 用于单独保存拉平地平线的角度。
 */
export interface GeometryTransformParameters {
  lens?: BrownConradyCorrection;
  chromaticAberration?: LateralChromaticAberrationCorrection;
  vignette?: VignetteCorrection;
  lensProfile?: LensProfileProvenance;
  rotationDegrees?: number;
  horizonDegrees?: number;
  verticalPerspective?: number;
  horizontalPerspective?: number;
  scale?: number;
  crop?: GeometryCrop;
}

/** 经过有限值处理和安全范围裁剪后，可直接交给像素引擎的完整参数。 */
export interface NormalizedGeometryTransformParameters {
  k1: number;
  k2: number;
  k3: number;
  p1: number;
  p2: number;
  redScale: number;
  blueScale: number;
  vignetteAmount: number;
  vignetteFalloff: number;
  rotationDegrees: number;
  horizonDegrees: number;
  verticalPerspective: number;
  horizontalPerspective: number;
  scale: number;
  cropLeft: number;
  cropTop: number;
  cropRight: number;
  cropBottom: number;
}

/** 已经解码为直通 Alpha RGBA_8888 的纯像素请求。 */
export interface GeometryRgbaRequest {
  pixels: Uint8Array;
  width: number;
  height: number;
  parameters?: GeometryTransformParameters;
  /** 省略时按裁切后的自然像素尺寸输出。 */
  outputSize?: GeometrySize;
}

/** 从真实本地编码图像创建变换结果的请求。 */
export interface GeometryUriRequest {
  sourceUri: string;
  parameters?: GeometryTransformParameters;
  outputSize?: GeometrySize;
}

export interface GeometryRgbaResult {
  pixels: Uint8Array;
  width: number;
  height: number;
  parameters: NormalizedGeometryTransformParameters;
  fullyTransparentPixelCount: number;
  partiallyTransparentPixelCount: number;
}

export interface GeometryPipelineCapability {
  brownConrady: true;
  lateralChromaticAberration: true;
  vignetteCorrection: true;
  rotationAndHorizon: true;
  perspectiveCorrection: true;
  scaleAndCrop: true;
  interpolation: 'BILINEAR_PREMULTIPLIED_ALPHA';
  edgeMode: 'TRANSPARENT';
  maximumEdgeLength: number;
  maximumInputPixels: number;
  maximumOutputPixels: number;
  maximumWorkingBytes: number;
  lensProfilesBundled: false;
  lensProfileReason: string;
}

export type GeometryPipelineErrorCode = 'INVALID_DIMENSIONS' | 'PIXEL_LIMIT_EXCEEDED' |
  'BUFFER_SIZE_MISMATCH' | 'WORKING_MEMORY_LIMIT_EXCEEDED' | 'UNSUPPORTED_PIXEL_FORMAT' |
  'SOURCE_MISSING' | 'SOURCE_DECODE_FAILED' | 'PIXEL_READ_FAILED' | 'PIXEL_MAP_CREATE_FAILED' |
  'TRANSFORM_FAILED';

export class GeometryPipelineError extends Error {
  readonly code: GeometryPipelineErrorCode;
  readonly recoverable: boolean;

  constructor(code: GeometryPipelineErrorCode, message: string, recoverable: boolean = true) {
    super(message);
    this.name = 'GeometryPipelineError';
    this.code = code;
    this.recoverable = recoverable;
  }
}
