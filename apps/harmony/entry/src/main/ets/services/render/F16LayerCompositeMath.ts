import { floatToHalf, halfToFloat } from './WorkingColorSpaceMath.ts';
import {
  blendLinearRec2020Into,
  F16_BLEND_MODES,
  F16BlendWorkspace
} from './F16BlendMath.ts';
import type { F16BlendMode } from './F16BlendMath.ts';

export const F16_LAYER_COMPOSITE_VERSION: string = 'F16_EXTENDED_SRGB_SOURCE_OVER_V2';

const MAXIMUM_REFERENCE_PIXELS = 4_000_000;
const HALF_MAXIMUM = 65504;

export interface F16CompositeLayerTile {
  pixels: Uint16Array;
  opacity: number;
  blendMode: F16BlendMode;
  maskCoverage?: Uint8Array;
  maskInverted?: boolean;
  maskDensity?: number;
  /** 直通 alpha 的单通道 F16 tile；用于 clip-to-below，不重新采样坐标。 */
  clippingBaseAlpha?: Uint16Array;
}

/**
 * 图层 tile 的 F16 存储边界包装；内部整组图层只在 Float32 中融合，最后量化一次。
 */
export function compositeF16LayerTilesReference(layers: F16CompositeLayerTile[],
  width: number, height: number): Uint16Array {
  const target = compositeF16LayerTilesFloat32Reference(layers, width, height);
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

/** M3B 执行核心入口：输出映射可直接消费 Float32，不在同一 tile 内多落一次 F16。 */
export function compositeF16LayerTilesFloat32Reference(layers: F16CompositeLayerTile[],
  width: number, height: number): Float32Array {
  const pixelCount = assertDimensions(width, height);
  if (layers.length > 256) throw new Error('F16 图层分块超过 256 层参考上限');
  const target = new Float32Array(pixelCount * 4);
  const workspace = new F16BlendWorkspace();
  const blended: number[] = [0, 0, 0];
  for (let layerIndex = 0; layerIndex < layers.length; layerIndex += 1) {
    const layer = layers[layerIndex];
    assertLayer(layer, pixelCount);
    compositeLayerInto(target, layer, pixelCount, blended, workspace);
  }
  return target;
}

function compositeLayerInto(target: Float32Array, layer: F16CompositeLayerTile,
  pixelCount: number, blended: number[], workspace: F16BlendWorkspace): void {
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
    blendLinearRec2020Into(
      target[offset], target[offset + 1], target[offset + 2],
      sourceRed, sourceGreen, sourceBlue, layer.blendMode, blended, workspace
    );
    target[offset] = compositeChannel(target[offset], sourceRed, blended[0],
      destinationAlpha, sourceAlpha, outputAlpha);
    target[offset + 1] = compositeChannel(target[offset + 1], sourceGreen, blended[1],
      destinationAlpha, sourceAlpha, outputAlpha);
    target[offset + 2] = compositeChannel(target[offset + 2], sourceBlue, blended[2],
      destinationAlpha, sourceAlpha, outputAlpha);
    target[offset + 3] = outputAlpha;
  }
}

function compositeChannel(destination: number, source: number, blended: number,
  destinationAlpha: number, sourceAlpha: number, outputAlpha: number): number {
  const mixedSource = source * (1 - destinationAlpha) + blended * destinationAlpha;
  return (mixedSource * sourceAlpha + destination * destinationAlpha * (1 - sourceAlpha)) /
    outputAlpha;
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
  if (F16_BLEND_MODES.indexOf(layer.blendMode) < 0) {
    throw new Error(`F16 不支持的图层混合模式：${layer.blendMode}`);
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
