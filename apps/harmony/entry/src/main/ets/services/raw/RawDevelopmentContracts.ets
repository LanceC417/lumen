import { common } from '@kit.AbilityKit';
import { RawOutputFormat } from '../../models/RawOutputContracts';

export type RawWorkingPrecision = 'RGBA_F16' | 'RGBA_8888';

/**
 * 当前正式实现只接收 ImageKit 已经完成去马赛克/色彩处理后的 RGB PixelMap。
 * 这个枚举故意不出现 `SENSOR_LINEAR`：在真正的 Native RAW 引擎接管 Bayer/CFA
 * 之前，任何调用方都不能把 F16 存储格式等同于传感器线性数据。
 */
export type RawDecoderBackend = 'IMAGEKIT_RENDERED_RGB';

export type RawProcessingDomain = 'RENDERED_RGB_UNKNOWN_TRANSFER';

export type RawSourceSignalPrecisionStatus = 'UNVERIFIED';

export type DngSensorEvidenceStatus =
  'NOT_INSPECTED' |
  'NOT_DNG' |
  'UNSUPPORTED_CONTAINER' |
  'TRUNCATED_METADATA' |
  'MISSING_SENSOR_IFD' |
  'UNSUPPORTED_SENSOR_LAYOUT' |
  'COMPLETE_METADATA';

/**
 * 仅描述文件中能被独立验证的 DNG 传感器标签，不代表这些样本已经被当前解码器消费。
 */
export interface DngSensorEvidence {
  status: DngSensorEvidenceStatus;
  version?: string;
  sensorWidth?: number;
  sensorHeight?: number;
  sensorBitsPerSample?: number;
  compression?: number;
  photometricInterpretation?: number;
  cfaPattern?: string;
  blackLevelMinimum?: number;
  whiteLevelMaximum?: number;
  blackLevelPresent: boolean;
  whiteLevelPresent: boolean;
  colorMatrixPresent: boolean;
  asShotNeutralPresent: boolean;
  nativeSensorDecoderRequired: boolean;
  reason: string;
}

export type RawFullResolutionStatus = 'VERIFIED' | 'NOT_VERIFIED';

export type RawDevelopmentErrorCode =
  'INVALID_SOURCE' |
  'NOT_RAW' |
  'UNSUPPORTED_RAW' |
  'EMBEDDED_PREVIEW_ONLY' |
  'IMAGE_TOO_LARGE' |
  'DECODE_FAILED' |
  'OUTPUT_FORMAT_UNSUPPORTED' |
  'WRITE_FAILED' |
  'ENCODE_FAILED' |
  'CANCELLED';

export interface RawDevelopmentCapability {
  apiLevel: number;
  sourceFormats: string[];
  outputFormats: string[];
  supportsDngByDeclaredMime: boolean;
  supportsPngOutput: boolean;
  supportsTiffOutput: boolean;
  preferredWorkingPrecision: RawWorkingPrecision;
  decoderBackend: RawDecoderBackend;
  processingDomain: RawProcessingDomain;
  /** ImageKit 没有向应用暴露未处理 Bayer/CFA 平面。 */
  sensorMosaicAccessible: boolean;
  /** 当前实现没有可审计的 Lumen 黑白场/坏点/去马赛克/相机矩阵管线。 */
  sensorPipelineVerified: boolean;
  /** 当前 RGB PixelMap 的传递函数没有被 ImageKit 契约声明为 scene-linear。 */
  sceneLinearVerified: boolean;
  /** RGBA_F16 只证明存储容器；不能证明来源保留了超过 8 位的有效信号。 */
  sourceSignalPrecisionVerified: boolean;
  fullRawMvpReady: boolean;
  maximumPixelMapBytes: number;
  maximumTileBytes: number;
  notes: string[];
}

export interface RawExifField {
  key: string;
  label: string;
  value: string;
}

export interface RawProbeRequest {
  uri: string;
  fileName?: string;
  verifyFullResolution?: boolean;
}

export interface RawProbeResult {
  uri: string;
  fileName: string;
  extension: string;
  rawKind: string;
  mimeType: string;
  encodedWidth: number;
  encodedHeight: number;
  displayWidth: number;
  displayHeight: number;
  orientation: number;
  bitsPerSample?: number;
  isHdr: boolean;
  dngVersion?: string;
  fullResolutionStatus: RawFullResolutionStatus;
  verifiedWorkingPrecision?: RawWorkingPrecision;
  decoderBackend: RawDecoderBackend;
  processingDomain: RawProcessingDomain;
  sourceSignalPrecisionStatus: RawSourceSignalPrecisionStatus;
  sensorPipelineVerified: boolean;
  sceneLinearVerified: boolean;
  dngSensorEvidence: DngSensorEvidence;
  exif: RawExifField[];
  warnings: string[];
}

export interface RawDevelopmentAdjustments {
  exposureEv: number;
  temperatureKelvin: number;
  tint: number;
  highlightProtection: number;
}

export interface RawDevelopmentCancelToken {
  cancelled: boolean;
}

export interface RawDevelopmentRequest {
  context: common.Context;
  uri: string;
  fileName?: string;
  outputFormat: RawOutputFormat;
  outputBaseName?: string;
  /** 可选的项目托管目录；必须位于 context.filesDir 内，供多帧工作流直接持有中间图。 */
  outputDirectory?: string;
  allowPngFallback?: boolean;
  adjustments: RawDevelopmentAdjustments;
  cancelToken?: RawDevelopmentCancelToken;
}

export type RawDevelopmentStage = '探测' | '解码' | '显影' | '方向校正' | '编码' | '验证';

export interface RawDevelopmentProgress {
  stage: RawDevelopmentStage;
  completed: number;
  total: number;
  message: string;
}

export type RawDevelopmentProgressHandler = (progress: RawDevelopmentProgress) => void;

export interface RawDevelopmentResult {
  path: string;
  requestedFormat: RawOutputFormat;
  actualFormat: RawOutputFormat;
  mimeType: string;
  width: number;
  height: number;
  workingPrecision: RawWorkingPrecision;
  /** PixelMap 存储元素宽度，不代表 RAW 来源的有效位数。 */
  workingBitsPerChannel: number;
  /** 与 workingBitsPerChannel 同义的无歧义字段，新调用方优先使用。 */
  workingStorageBitsPerChannel: number;
  decoderBackend: RawDecoderBackend;
  processingDomain: RawProcessingDomain;
  sourceSignalPrecisionStatus: RawSourceSignalPrecisionStatus;
  sensorPipelineVerified: boolean;
  sceneLinearVerified: boolean;
  /** 输出容器实际声明的样本位数；不能用来推断有效图像精度。 */
  outputContainerBitsPerChannel?: number;
  outputContainerBitDepthVerified: boolean;
  /**
   * 兼容字段：只在当前链路能证明最终有效精度上限时返回。
   * F16 ImageKit RGB 写入 16-bit 容器时来源有效精度未知，因此必须为 undefined。
   */
  outputBitsPerChannel?: number;
  outputEffectiveBitsPerChannel?: number;
  /** 表示 outputEffectiveBitsPerChannel 已验证，不表示容器位深已验证。 */
  outputBitDepthVerified: boolean;
  bytesWritten: number;
  adjustments: RawDevelopmentAdjustments;
  metadataItemsWritten: number;
  durationMs: number;
  warnings: string[];
}

/** RawPreviewService 使用的底层基础解码请求；neutral PNG 固定落到 cacheDir。 */
export interface RawDevelopmentPreviewBaseRequest {
  context: common.Context;
  uri: string;
  fileName?: string;
  maximumLongEdge: number;
  outputKey: string;
  cancelToken: RawDevelopmentCancelToken;
}

export interface RawDevelopmentPreviewBaseResult {
  neutralPath: string;
  /** EXIF 方向校正前的不可变 RGBA_8888 基础像素。 */
  pixels: Uint8Array;
  rawWidth: number;
  rawHeight: number;
  orientation: number;
  width: number;
  height: number;
  sourceWidth: number;
  sourceHeight: number;
  neutralBytesWritten: number;
  shadowClippingRatio: number;
  highlightClippingRatio: number;
  clippingSampleCount: number;
  durationMs: number;
  warnings: string[];
}

/** 只消费已经完成真实 RAW 解码与方向校正的不可变基础像素，不再触发 RAW 解码。 */
export interface RawDevelopmentPreviewAdjustRequest {
  context: common.Context;
  pixels: Uint8Array;
  rawWidth: number;
  rawHeight: number;
  orientation: number;
  width: number;
  height: number;
  sourceWidth: number;
  sourceHeight: number;
  adjustments: RawDevelopmentAdjustments;
  outputKey: string;
  cancelToken: RawDevelopmentCancelToken;
  warnings: string[];
}

export interface RawDevelopmentPreviewRenderResult {
  path: string;
  width: number;
  height: number;
  sourceWidth: number;
  sourceHeight: number;
  bytesWritten: number;
  adjustments: RawDevelopmentAdjustments;
  /** 调参后预览显示空间的接近黑场比例。 */
  shadowClippingRatio: number;
  /** 调参后预览显示空间的接近白场比例。 */
  highlightClippingRatio: number;
  clippingSampleCount: number;
  durationMs: number;
  warnings: string[];
}

export class RawDevelopmentError extends Error {
  readonly code: RawDevelopmentErrorCode;
  readonly systemCode?: number;

  constructor(code: RawDevelopmentErrorCode, message: string, systemCode?: number) {
    super(message);
    this.name = 'RawDevelopmentError';
    this.code = code;
    this.systemCode = systemCode;
  }
}
