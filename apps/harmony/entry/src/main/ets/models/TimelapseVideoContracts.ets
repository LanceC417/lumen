export type TimelapseFrameSortMode = 'AUTO' | 'INPUT_ORDER' | 'FILE_NAME' | 'SEQUENCE' | 'CAPTURE_TIME';

export interface TimelapseVideoFrame {
  uri: string;
  displayName?: string;
  /** 显式序号；SEQUENCE 模式要求每帧都有唯一整数序号。 */
  sequence?: number;
  /** 拍摄时间戳；CAPTURE_TIME 模式要求每帧都有唯一有限时间戳。 */
  capturedAtMs?: number;
}

export interface TimelapseVideoSize {
  width: number;
  height: number;
}

export interface TimelapseVideoBackground {
  red: number;
  green: number;
  blue: number;
}

export interface TimelapseVideoCancelToken {
  cancelled: boolean;
}

export interface TimelapseVideoExportRequest {
  frames: TimelapseVideoFrame[];
  frameRate: number;
  bitrate: number;
  sortMode?: TimelapseFrameSortMode;
  outputSize?: TimelapseVideoSize;
  outputBaseName?: string;
  /** 省略时写入应用默认延时目录；指定时必须位于当前应用 filesDir 内。 */
  outputDirectory?: string;
  /** MP4 不支持透明通道，透明像素会先合成到该颜色；省略时使用黑色。 */
  background?: TimelapseVideoBackground;
  cancelToken?: TimelapseVideoCancelToken;
}

export type TimelapseVideoProgressStage = '校验素材' | '解码帧' | '编码帧' | '封装 MP4' | '验证成片';

export interface TimelapseVideoProgress {
  stage: TimelapseVideoProgressStage;
  completed: number;
  total: number;
  message: string;
}

export type TimelapseVideoProgressHandler = (progress: TimelapseVideoProgress) => void;

export interface TimelapseVideoExportResult {
  outputPath: string;
  mimeType: 'video/mp4';
  container: 'MPEG-4';
  videoCodec: 'H.264/AVC';
  width: number;
  height: number;
  frameRate: number;
  bitrate: number;
  frameCount: number;
  encodedSampleCount: number;
  durationMs: number;
  bytesWritten: number;
  sortedFrameUris: string[];
  warnings: string[];
}

export interface TimelapseVideoCapability {
  pngAndJpegFrameInput: true;
  h264Avc: true;
  mp4Muxer: true;
  nativeNv12BufferInput: true;
  bt709LimitedRange: true;
  pureArktsRawFrameEncoder: false;
  pureArktsUnavailableReason: string;
  maximumFrameCount: number;
  maximumEdgeLength: number;
  maximumPixelsPerFrame: number;
  notes: string[];
}

export type TimelapseVideoErrorCode = 'INVALID_REQUEST' | 'FRAME_MISSING' | 'FRAME_ORDER_INVALID' |
  'FRAME_INFO_FAILED' | 'FRAME_DIMENSION_MISMATCH' | 'FRAME_DECODE_FAILED' | 'VIDEO_SIZE_UNSUPPORTED' |
  'NATIVE_ENCODER_UNAVAILABLE' | 'H264_ENCODE_FAILED' | 'MP4_MUX_FAILED' | 'OUTPUT_INVALID' |
  'CANCELLED';

export class TimelapseVideoError extends Error {
  readonly code: TimelapseVideoErrorCode;
  readonly recoverable: boolean;

  constructor(code: TimelapseVideoErrorCode, message: string, recoverable: boolean = true) {
    super(message);
    this.name = 'TimelapseVideoError';
    this.code = code;
    this.recoverable = recoverable;
  }
}
