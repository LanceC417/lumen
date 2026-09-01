export interface NativeBasicAdjustmentOptions {
  /** Missing version deliberately preserves legacy saved recipes. */
  toneModelVersion?: number;
  exposure: number;
  brightness: number;
  contrast: number;
  highlights: number;
  shadows: number;
  whites: number;
  blacks: number;
  temperature: number;
  tint: number;
  vibrance: number;
  saturation: number;
  /** Supported by photographic v2; legacy callers keep their existing gate. */
  dehaze?: number;
  /** v2 only: shared PCHIP Float32 LUT, 2...65536 finite monotone values, fixed endpoints 0/1. */
  masterCurveLut?: ArrayBuffer;
}

export interface LumenNativeAdjustment {
  /** 原位处理 RGBA8888；alpha 不变。 */
  applyBasicRgba(pixels: ArrayBuffer, width: number, height: number,
    options: NativeBasicAdjustmentOptions, histogram: ArrayBuffer): boolean;
  /** 原位应用标准 3D .cube LUT；采样顺序为 R 最快、G 次之、B 最慢。 */
  applyCubeLutRgba(pixels: ArrayBuffer, width: number, height: number, lut: ArrayBuffer,
    size: number, domainMinimum: ArrayBuffer, domainMaximum: ArrayBuffer, strength: number): boolean;
  /** v2 空间滤镜；强持有 RGBA8 sRGB ArrayBuffer。句柄只在创建环境内使用，不可传输。 */
  createSpatialRgba(pixels: ArrayBuffer, width: number, height: number, options: NativeSpatialOptions): Object;
  /** 原位执行 1…32768 行，true 表示完成；批间调用方检查取消。 */
  renderSpatialRows(handle: Object, rowCount: number): boolean;
  /** 必须 finally 调用，允许重复释放；释放后禁止继续渲染，GC 另有最终清理。 */
  disposeSpatialRgba(handle: Object): void;
}

export interface NativeSpatialOptions {
  /** 必须为 2；不隐式改变缺失/旧版空间配方。 */
  spatialModelVersion: number;
  texture: number;
  clarity: number;
  sharpening: number;
  noiseReduction: number;
  /** 解码后、裁切前长边 / 1024，范围 (0,32]；不是裁切图自身尺寸。 */
  pixelScale: number;
}

declare const lumenNativeAdjustment: LumenNativeAdjustment;
export default lumenNativeAdjustment;
