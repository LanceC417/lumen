export interface NativeRawDecodeOptions {
  /** 使用 LibRaw 半尺寸去马赛克，供交互预览降低内存峰值。 */
  halfSize: boolean;
  /** 以 EV 表示的线性曝光补偿，范围 -8 至 +8。 */
  exposureEv: number;
  /** LibRaw 高光模式，Lumen 默认使用 5 进行颜色重建。 */
  highlightMode: number;
  /** 单次 Native 任务 ID，用于把 ArkTS 取消令牌贯穿到 LibRaw 回调。 */
  requestId: number;
}

export interface NativeRawDecodeResult {
  width: number;
  height: number;
  rawWidth: number;
  rawHeight: number;
  sourceBits: number;
  outputBits: number;
  /** 固定 LibRaw out_rgb[] 序号；8 = Rec.2020，6 = ACES。 */
  outputColor: number;
  colors: number;
  orientation: number;
  blackLevel: number;
  whiteLevel: number;
  bytesWritten: number;
  make: string;
  model: string;
  normalizedMake: string;
  normalizedModel: string;
  decoder: string;
  outputPrimaries: 'REC2020_D65';
  outputTransfer: 'SCENE_LINEAR';
  outputProfileId: 'LIBRAW_REC2020_D65_GAMMA1_V1';
  cameraWhiteBalance: number[];
  cameraToXyz: number[];
}

export interface LumenNativeRaw {
  decodeToLinearTiff(sourcePath: string, outputPath: string,
    options: NativeRawDecodeOptions): Promise<NativeRawDecodeResult>;
  cancelDecode(requestId: number): void;
}

declare const lumenNativeRaw: LumenNativeRaw;
export default lumenNativeRaw;
