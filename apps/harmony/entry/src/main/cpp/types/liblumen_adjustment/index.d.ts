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
}

declare const lumenNativeAdjustment: LumenNativeAdjustment;
export default lumenNativeAdjustment;
