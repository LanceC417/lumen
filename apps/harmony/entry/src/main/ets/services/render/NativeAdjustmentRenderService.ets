import nativeAdjustment, { NativeBasicAdjustmentOptions, NativeSpatialOptions } from 'liblumen_adjustment.so';
import { EditorLayer, LayerAdjustments } from '../../models/EditorSession';
import { LuminanceHistogram } from './HistogramMath';
import { isAdjustmentCurveIdentity } from './AdjustmentColorMath';
import { createPhotographicCurveLut } from './PhotographicCurveMath';

/** 高频基础调色的 Native 编译优化入口；参数语义仍由 AdjustmentPipelineService 决定。 */
export class NativeAdjustmentRenderService {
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
