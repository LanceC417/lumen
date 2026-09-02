import { OutputColorProfile } from './ColorProfile';

export type CanvasExportFormat = 'JPEG' | 'PNG' | 'TIFF';

export type CanvasExportMetadataPolicy = '保留基础信息' | '移除全部信息';

export interface CanvasExportSettings {
  format: CanvasExportFormat;
  // JPEG 使用 1-100；PNG/TIFF 为无损编码，服务会忽略该参数并在结果中返回 100。
  quality: number;
  // 两项都不设置时使用文档原始尺寸；只设置一项时按文档宽高比计算另一项。
  width?: number;
  height?: number;
  // PNG/TIFF 可保留透明背景；JPEG 始终使用 backgroundColor 合成不透明背景。
  transparentBackground?: boolean;
  backgroundColor?: string;
  metadataPolicy?: CanvasExportMetadataPolicy;
  /** 真实转换并写入文件的输出 profile；未设置时使用 sRGB。 */
  colorProfile?: OutputColorProfile;
  /** 输出尺寸完成后的轻量反差锐化，0 为关闭，100 为最大推荐强度。 */
  outputSharpening?: number;
}

export type CanvasExportStage = '准备' | '解码' | '合成' | '编码' | '写入信息' | '完成';

export interface CanvasExportProgress {
  stage: CanvasExportStage;
  completed: number;
  total: number;
  message: string;
}

export type CanvasExportProgressHandler = (progress: CanvasExportProgress) => void;

export interface CanvasExportResult {
  path: string;
  format: CanvasExportFormat;
  mimeType: string;
  /**
   * 当前渲染管线中真实保留下来的有效精度。
   *
   * 这是旧调用方仍在读取的兼容字段，语义与 effectiveBitsPerChannel 相同；不能用它描述
   * TIFF 容器的样本宽度。当前编辑画布为 RGBA8888，因此即使写入合法 16-bit TIFF，
   * 这里也必须返回 8，避免把 8 -> 16 的数值扩展误报成新增图像精度。
   */
  bitsPerChannel: 8 | 16;
  /** 输出文件容器实际声明并写入的每通道样本位数。 */
  containerBitsPerChannel: 8 | 16;
  /** 从渲染输入到输出过程中真实保留下来的每通道有效位数。 */
  effectiveBitsPerChannel: 8 | 16;
  quality: number;
  width: number;
  height: number;
  renderedLayerCount: number;
  bytesWritten: number;
  metadataPolicy: CanvasExportMetadataPolicy;
  metadataItemCount: number;
  colorProfile: OutputColorProfile;
  outputSharpening: number;
  durationMs: number;
  usedDirectSourcePath: boolean;
  warnings: string[];
}

export type CanvasExportErrorCode =
  'INVALID_DESTINATION' |
  'INVALID_DOCUMENT_SIZE' |
  'INVALID_EXPORT_SIZE' |
  'INVALID_OUTPUT_SHARPENING' |
  'INVALID_LAYER_STRUCTURE' |
  'NO_VISIBLE_CONTENT' |
  'RAW_RENDERER_UNAVAILABLE' |
  'F16_PIPELINE_UNAVAILABLE' |
  'SOURCE_EQUALS_DESTINATION' |
  'IMAGE_TOO_LARGE' |
  'DECODE_FAILED' |
  'MASK_DECODE_FAILED' |
  'UNSUPPORTED_COLOR_PROFILE' |
  'ENCODE_FAILED' |
  'WRITE_FAILED';

export class CanvasExportError extends Error {
  readonly code: CanvasExportErrorCode;

  constructor(code: CanvasExportErrorCode, message: string) {
    super(message);
    this.code = code;
    this.name = 'CanvasExportError';
  }
}
