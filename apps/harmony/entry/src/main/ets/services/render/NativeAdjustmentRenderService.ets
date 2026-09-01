import nativeAdjustment, { NativeBasicAdjustmentOptions, NativeSpatialOptions } from 'liblumen_adjustment.so';
import { EditorLayer, LayerAdjustments } from '../../models/EditorSession';
import { LuminanceHistogram } from './HistogramMath';
import { isAdjustmentCurveIdentity } from './AdjustmentColorMath';
import { createPhotographicCurveLut } from './PhotographicCurveMath';
import { CubeLutMathData } from './CubeLutMath';

/** 高频基础调色的 Native 编译优化入口；参数语义仍由 AdjustmentPipelineService 决定。 */
export class NativeAdjustmentRenderService {
  /**
   * 在 C++ 热路径执行标准 3D LUT 三线性插值。输入使用 Float64，避免把 .cube 文本中的
   * 双精度样本提前降成 Float32；因此预览、导出与原 ArkTS 参考实现保持同一舍入语义。
   */
  static applyCubeLut(pixels: Uint8Array, width: number, height: number,
    data: CubeLutMathData, strength: number): void {
    if (pixels.byteOffset !== 0 || pixels.byteLength !== pixels.buffer.byteLength) {
      throw new Error('Native LUT 需要完整像素缓冲区');
    }
    const samples = new Float64Array(data.data.length);
    for (let index = 0; index < data.data.length; index += 1) samples[index] = data.data[index];
    const minimum = new Float64Array(data.domainMinimum);
    const maximum = new Float64Array(data.domainMaximum);
    if (!nativeAdjustment.applyCubeLutRgba(
      pixels.buffer as ArrayBuffer, width, height, samples.buffer as ArrayBuffer, data.size,
      minimum.buffer as ArrayBuffer, maximum.buffer as ArrayBuffer, strength
    )) {
      throw new Error('Native 3D LUT 未完成');
    }
  }

  static createSpatial(pixels: Uint8Array, width: number, height: number,
    adjustments: LayerAdjustments, pixelScale: number): Object {
    if (adjustments.spatialModelVersion !== 2 || pixels.byteOffset !== 0 ||
      pixels.byteLength !== pixels.buffer.byteLength) {
      throw new Error('Native 空间滤镜需要显式版本 2 和完整像素缓冲区');
    }
    const options: NativeSpatialOptions = {
      spatialModelVersion: 2,
      texture: adjustments.texture,
      clarity: adjustments.clarity,
      sharpening: adjustments.sharpening,
      noiseReduction: adjustments.noiseReduction,
      pixelScale: pixelScale
    };
    return nativeAdjustment.createSpatialRgba(pixels.buffer as ArrayBuffer, width, height, options);
  }

  static renderSpatialRows(handle: Object, rowCount: number): boolean {
    return nativeAdjustment.renderSpatialRows(handle, rowCount);
  }

  static disposeSpatial(handle: Object): void {
    nativeAdjustment.disposeSpatialRgba(handle);
  }

  static applyBasic(pixels: Uint8Array, width: number, height: number,
    layer: EditorLayer, adjustments: LayerAdjustments): LuminanceHistogram {
    const options: NativeBasicAdjustmentOptions = {
      toneModelVersion: adjustments.toneModelVersion === 2 ? 2 : 1,
      exposure: adjustments.exposure,
      brightness: layer.brightness === undefined ? 0 : layer.brightness,
      contrast: adjustments.contrast,
      highlights: adjustments.highlights,
      shadows: adjustments.shadows,
      whites: adjustments.whites,
      blacks: adjustments.blacks,
      temperature: adjustments.temperature,
      tint: adjustments.tint,
      vibrance: adjustments.vibrance,
      saturation: adjustments.saturation,
      dehaze: adjustments.dehaze
    };
    if (adjustments.toneModelVersion === 2 && !isAdjustmentCurveIdentity(adjustments.toneCurve)) {
      // createPhotographicCurveLut allocates a new, non-shared Float32Array.
      const curve: Float32Array = createPhotographicCurveLut(adjustments.toneCurve);
      options.masterCurveLut = curve.buffer as ArrayBuffer;
    }
    const data = new Float64Array(64 * 4 + 5);
    if (!nativeAdjustment.applyBasicRgba(pixels.buffer, width, height, options, data.buffer)) {
      throw new Error('Native 基础调整未完成');
    }
    let index = 0;
    const take = (): number[] => {
      const values: number[] = [];
      for (let bin = 0; bin < 64; bin += 1) values.push(data[index++]);
      return values;
    };
    const luminanceBins = take();
    return {
      bins: luminanceBins,
      luminanceBins,
      redBins: take(),
      greenBins: take(),
      blueBins: take(),
      redMean: data[index++],
      greenMean: data[index++],
      blueMean: data[index++],
      shadowClippingRatio: data[index++],
      highlightClippingRatio: data[index]
    };
  }
}
