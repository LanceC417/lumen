export interface NativeBasicAdjustmentOptions {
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
}

export interface LumenNativeAdjustment {
  /** 原位处理 RGBA8888；alpha 不变。 */
  applyBasicRgba(pixels: ArrayBuffer, width: number, height: number,
    options: NativeBasicAdjustmentOptions, histogram: ArrayBuffer): boolean;
}

declare const lumenNativeAdjustment: LumenNativeAdjustment;
export default lumenNativeAdjustment;
