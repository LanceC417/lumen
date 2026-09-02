import { floatToHalf, halfToFloat } from './WorkingColorSpaceMath.ts';

export const F16_LAYER_COMPOSITE_VERSION: string = 'F16_NORMAL_SOURCE_OVER_V1';

const MAXIMUM_REFERENCE_PIXELS = 4_000_000;
const HALF_MAXIMUM = 65504;

export interface F16CompositeLayerTile {
  pixels: Uint16Array;
  opacity: number;
  blendMode: string;
  maskCoverage?: Uint8Array;
  maskInverted?: boolean;
  maskDensity?: number;
  /** 直通 alpha 的单通道 F16 tile；用于 clip-to-below，不重新采样坐标。 */
  clippingBaseAlpha?: Uint16Array;
}

/**
 * M3B-B3 的图层 tile 正确性参考。整组图层在 Float32 中按直通 alpha source-over
 * 融合，最后只量化一次 F16。当前只放行 normal；创意混合模式仍是有界显示域算子，
 * 在其超白/负值域适配器冻结前不得把旧 RGBA8 方程直接搬入 scene-linear。
 */
export function compositeF16LayerTilesReference(layers: F16CompositeLayerTile[],
  width: number, height: number): Uint16Array {
  const pixelCount = assertDimensions(width, height);
  if (layers.length > 256) throw new Error('F16 图层分块超过 256 层参考上限');
  const target = new Float32Array(pixelCount * 4);
  for (let layerIndex = 0; layerIndex < layers.length; layerIndex += 1) {
    const layer = layers[layerIndex];
    assertLayer(layer, pixelCount);
    compositeLayerInto(target, layer, pixelCount);
  }
  const result = new Uint16Array(target.length);
  for (let index = 0; index < target.length; index += 1) {
    const value = target[index];
    if (!Number.isFinite(value) || Math.abs(value) > HALF_MAXIMUM) {
      throw new Error('F16 图层融合结果无法表示');
    }
    result[index] = floatToHalf(value);
  }
  return result;
}

function compositeLayerInto(target: Float32Array, layer: F16CompositeLayerTile,
  pixelCount: number): void {
  const opacity = layer.opacity;
  const density = layer.maskDensity === undefined ? 1 : layer.maskDensity;
  for (let pixel = 0; pixel < pixelCount; pixel += 1) {
    const offset = pixel * 4;
    const storedAlpha = halfToFloat(layer.pixels[offset + 3]);
    if (!Number.isFinite(storedAlpha) || storedAlpha < 0 || storedAlpha > 1) {
      throw new Error('F16 图层 alpha 必须位于 0...1');
    }
    let coverage = 1;
    if (layer.maskCoverage !== undefined) {
      const source = layer.maskCoverage[pixel] / 255;
      const oriented = layer.maskInverted === true ? 1 - source : source;
      coverage = 1 - (1 - oriented) * density;
    }
    let clipping = 1;
    if (layer.clippingBaseAlpha !== undefined) {
      clipping = halfToFloat(layer.clippingBaseAlpha[pixel]);
      if (!Number.isFinite(clipping) || clipping < 0 || clipping > 1) {
        throw new Error('F16 图层剪贴基线 alpha 必须位于 0...1');
      }
    }
    const sourceAlpha = storedAlpha * opacity * coverage * clipping;
    if (sourceAlpha <= 0) continue;
    const sourceRed = finiteComponent(layer.pixels[offset]);
    const sourceGreen = finiteComponent(layer.pixels[offset + 1]);
    const sourceBlue = finiteComponent(layer.pixels[offset + 2]);
    const destinationAlpha = target[offset + 3];
    if (destinationAlpha === 0) {
      target[offset] = sourceRed;
      target[offset + 1] = sourceGreen;
      target[offset + 2] = sourceBlue;
      target[offset + 3] = sourceAlpha;
      continue;
    }
    const outputAlpha = sourceAlpha + destinationAlpha * (1 - sourceAlpha);
    target[offset] = (sourceRed * sourceAlpha + target[offset] * destinationAlpha *
      (1 - sourceAlpha)) / outputAlpha;
    target[offset + 1] = (sourceGreen * sourceAlpha + target[offset + 1] * destinationAlpha *
      (1 - sourceAlpha)) / outputAlpha;
    target[offset + 2] = (sourceBlue * sourceAlpha + target[offset + 2] * destinationAlpha *
      (1 - sourceAlpha)) / outputAlpha;
    target[offset + 3] = outputAlpha;
  }
}

function finiteComponent(value: number): number {
  const decoded = halfToFloat(value);
  if (!Number.isFinite(decoded)) throw new Error('F16 图层颜色分量必须有限');
  return decoded;
}

function assertDimensions(width: number, height: number): number {
  const pixelCount = width * height;
  if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0 ||
    !Number.isSafeInteger(pixelCount) || pixelCount > MAXIMUM_REFERENCE_PIXELS) {
    throw new Error('F16 图层分块尺寸无效');
  }
  return pixelCount;
}

function assertLayer(layer: F16CompositeLayerTile, pixelCount: number): void {
  if (layer.blendMode !== 'normal') {
    throw new Error(`F16 图层混合模式尚未冻结显式工作域适配器：${layer.blendMode}`);
  }
  if (!Number.isFinite(layer.opacity) || layer.opacity < 0 || layer.opacity > 1 ||
    layer.pixels.length !== pixelCount * 4 ||
    (layer.maskCoverage !== undefined && layer.maskCoverage.length !== pixelCount) ||
    (layer.clippingBaseAlpha !== undefined && layer.clippingBaseAlpha.length !== pixelCount) ||
    (layer.maskDensity !== undefined && (!Number.isFinite(layer.maskDensity) ||
      layer.maskDensity < 0 || layer.maskDensity > 1))) {
    throw new Error('F16 图层分块合同无效');
  }
}
