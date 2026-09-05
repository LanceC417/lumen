import { floatToHalf, halfToFloat } from './WorkingColorSpaceMath.ts';
import {
  blendLinearRec2020Into,
  F16_BLEND_MODES,
  F16BlendWorkspace
} from './F16BlendMath.ts';
import type { F16BlendMode } from './F16BlendMath.ts';
import { F16AdjustmentGraphMath } from './F16AdjustmentGraphMath.ts';
import type { F16AdjustmentNode, F16RenderFrameContext } from './F16AdjustmentGraphMath.ts';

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
  clippingBaseAlpha?: Uint16Array | Float32Array;
  /** 是否开启剪贴。必须与 clippingBaseAlpha 分开表达：未开启剪贴的覆盖率是 1，
   *  开启剪贴但基底缺失（例如基底被隐藏）的覆盖率是 0，二者不能都用 undefined。 */
  clipToBelow?: boolean;
}

export interface F16Float32CompositeLayerTile {
  pixels: Float32Array;
  opacity: number;
  blendMode: F16BlendMode;
  maskCoverage?: Uint8Array;
  maskInverted?: boolean;
  maskDensity?: number;
  clippingBaseAlpha?: Uint16Array | Float32Array;
  clipToBelow?: boolean;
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
    compositeF16LayerInto(target, layer, pixelCount, blended, workspace);
  }
  return target;
}

/** 在既有 Float32 隔离缓冲区上合成一个 F16 图层，不创建中间 F16 边界。 */
export function compositeF16LayerIntoFloat32Reference(target: Float32Array,
  layer: F16CompositeLayerTile, width: number, height: number): void {
  const pixelCount = assertDimensions(width, height);
  if (target.length !== pixelCount * 4) throw new Error('F16 目标融合缓冲区尺寸无效');
  assertLayer(layer, pixelCount);
  compositeF16LayerInto(target, layer, pixelCount, [0, 0, 0], new F16BlendWorkspace());
}

/** 组隔离结果保持 Float32 后直接进入父组，量化只发生在 tile/cache 发布边界。 */
export function compositeFloat32LayerIntoFloat32Reference(target: Float32Array,
  layer: F16Float32CompositeLayerTile, width: number, height: number): void {
  const pixelCount = assertDimensions(width, height);
  if (target.length !== pixelCount * 4) throw new Error('F16 目标融合缓冲区尺寸无效');
  assertFloat32Layer(layer, pixelCount);
  compositeFloat32LayerInto(target, layer, pixelCount, [0, 0, 0], new F16BlendWorkspace());
}

/** 返回图层经 opacity/mask 后的实际 alpha；clip-to-below 的同级基线只复用此结果。 */
export function resolveF16CompositeLayerAlpha(layer: F16CompositeLayerTile,
  width: number, height: number): Float32Array {
  const pixelCount = assertDimensions(width, height);
  assertLayer(layer, pixelCount);
  const result = new Float32Array(pixelCount);
  for (let pixel = 0; pixel < pixelCount; pixel += 1) {
    result[pixel] = halfToFloat(layer.pixels[pixel * 4 + 3]) * layer.opacity *
      resolveCoverage(layer, pixel);
  }
  return result;
}

export function resolveFloat32CompositeLayerAlpha(layer: F16Float32CompositeLayerTile,
  width: number, height: number): Float32Array {
  const pixelCount = assertDimensions(width, height);
  assertFloat32Layer(layer, pixelCount);
  const result = new Float32Array(pixelCount);
  for (let pixel = 0; pixel < pixelCount; pixel += 1) {
    result[pixel] = layer.pixels[pixel * 4 + 3] * layer.opacity * resolveCoverage(layer, pixel);
  }
  return result;
}

/** 调整图层只插值 RGB，保持当前隔离缓冲区 alpha；空间节点消费调用方提供的 halo。 */
export function applyF16AdjustmentLayerFloat32Reference(target: Float32Array,
  width: number, height: number, nodes: F16AdjustmentNode[], opacity: number,
  blendMode: F16BlendMode, maskCoverage?: Uint8Array, maskInverted: boolean = false,
  maskDensity: number = 1, context?: F16RenderFrameContext): void {
  const pixelCount = assertDimensions(width, height);
  if (target.length !== pixelCount * 4 || !Number.isFinite(opacity) || opacity < 0 || opacity > 1 ||
    !Number.isFinite(maskDensity) || maskDensity < 0 || maskDensity > 1 ||
    (maskCoverage !== undefined && maskCoverage.length !== pixelCount) ||
    F16_BLEND_MODES.indexOf(blendMode) < 0) throw new Error('F16 调整图层合同无效');
  if (opacity <= 0 || nodes.length === 0) return;
  const adjusted = F16AdjustmentGraphMath.renderFloat32Source(target, width, height, nodes, context);
  const workspace = new F16BlendWorkspace();
  const blended: number[] = [0, 0, 0];
  for (let pixel = 0; pixel < pixelCount; pixel += 1) {
    const offset = pixel * 4;
    if (target[offset + 3] <= 0) continue;
    let coverage = opacity;
    if (maskCoverage !== undefined) {
      const normalized = maskCoverage[pixel] / 255;
      const oriented = maskInverted ? 1 - normalized : normalized;
      coverage *= 1 - (1 - oriented) * maskDensity;
    }
    if (coverage <= 0) continue;
    blendLinearRec2020Into(target[offset], target[offset + 1], target[offset + 2],
      adjusted[offset], adjusted[offset + 1], adjusted[offset + 2], blendMode, blended, workspace);
    target[offset] += (blended[0] - target[offset]) * coverage;
    target[offset + 1] += (blended[1] - target[offset + 1]) * coverage;
    target[offset + 2] += (blended[2] - target[offset + 2]) * coverage;
  }
}

function compositeF16LayerInto(target: Float32Array, layer: F16CompositeLayerTile,
  pixelCount: number, blended: number[], workspace: F16BlendWorkspace): void {
  for (let pixel = 0; pixel < pixelCount; pixel += 1) {
    const offset = pixel * 4;
    const storedAlpha = halfToFloat(layer.pixels[offset + 3]);
    if (!Number.isFinite(storedAlpha) || storedAlpha < 0 || storedAlpha > 1) {
      throw new Error('F16 图层 alpha 必须位于 0...1');
    }
    const sourceAlpha = storedAlpha * layer.opacity * resolveCoverage(layer, pixel) *
      resolveClipping(layer.clippingBaseAlpha, pixel, layer.clipToBelow === true);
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

function compositeFloat32LayerInto(target: Float32Array, layer: F16Float32CompositeLayerTile,
  pixelCount: number, blended: number[], workspace: F16BlendWorkspace): void {
  for (let pixel = 0; pixel < pixelCount; pixel += 1) {
    const offset = pixel * 4;
    const storedAlpha = layer.pixels[offset + 3];
    const sourceAlpha = storedAlpha * layer.opacity * resolveCoverage(layer, pixel) *
      resolveClipping(layer.clippingBaseAlpha, pixel, layer.clipToBelow === true);
    if (sourceAlpha <= 0) continue;
    compositeDecodedPixel(target, offset, layer.pixels[offset], layer.pixels[offset + 1],
      layer.pixels[offset + 2], sourceAlpha, layer.blendMode, blended, workspace);
  }
}

function compositeDecodedPixel(target: Float32Array, offset: number,
  sourceRed: number, sourceGreen: number, sourceBlue: number, sourceAlpha: number,
  mode: F16BlendMode, blended: number[], workspace: F16BlendWorkspace): void {
  const destinationAlpha = target[offset + 3];
  if (destinationAlpha === 0) {
    target[offset] = sourceRed;
    target[offset + 1] = sourceGreen;
    target[offset + 2] = sourceBlue;
    target[offset + 3] = sourceAlpha;
    return;
  }
  const outputAlpha = sourceAlpha + destinationAlpha * (1 - sourceAlpha);
  blendLinearRec2020Into(target[offset], target[offset + 1], target[offset + 2],
    sourceRed, sourceGreen, sourceBlue, mode, blended, workspace);
  target[offset] = compositeChannel(target[offset], sourceRed, blended[0],
    destinationAlpha, sourceAlpha, outputAlpha);
  target[offset + 1] = compositeChannel(target[offset + 1], sourceGreen, blended[1],
    destinationAlpha, sourceAlpha, outputAlpha);
  target[offset + 2] = compositeChannel(target[offset + 2], sourceBlue, blended[2],
    destinationAlpha, sourceAlpha, outputAlpha);
  target[offset + 3] = outputAlpha;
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

function resolveCoverage(layer: { maskCoverage?: Uint8Array; maskInverted?: boolean;
  maskDensity?: number }, pixel: number): number {
  if (layer.maskCoverage === undefined) return 1;
  const density = layer.maskDensity === undefined ? 1 : layer.maskDensity;
  const source = layer.maskCoverage[pixel] / 255;
  const oriented = layer.maskInverted === true ? 1 - source : source;
  return 1 - (1 - oriented) * density;
}

function resolveClipping(alpha: Uint16Array | Float32Array | undefined, pixel: number,
  clipToBelow: boolean = false): number {
  // 基底被隐藏或不存在时，剪贴图层的可见范围是空集，不是"不剪贴"。
  if (alpha === undefined) return clipToBelow ? 0 : 1;
  const value = alpha instanceof Uint16Array ? halfToFloat(alpha[pixel]) : alpha[pixel];
  if (!Number.isFinite(value) || value < 0 || value > 1) {
    throw new Error('F16 图层剪贴基线 alpha 必须位于 0...1');
  }
  return value;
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


function assertFloat32Layer(layer: F16Float32CompositeLayerTile, pixelCount: number): void {
  if (F16_BLEND_MODES.indexOf(layer.blendMode) < 0 || layer.pixels.length !== pixelCount * 4 ||
    !Number.isFinite(layer.opacity) || layer.opacity < 0 || layer.opacity > 1 ||
    (layer.maskCoverage !== undefined && layer.maskCoverage.length !== pixelCount) ||
    (layer.clippingBaseAlpha !== undefined && layer.clippingBaseAlpha.length !== pixelCount) ||
    (layer.maskDensity !== undefined && (!Number.isFinite(layer.maskDensity) ||
      layer.maskDensity < 0 || layer.maskDensity > 1))) throw new Error('F16 Float32 图层合同无效');
  for (let offset = 0; offset < layer.pixels.length; offset += 4) {
    if (!Number.isFinite(layer.pixels[offset]) || !Number.isFinite(layer.pixels[offset + 1]) ||
      !Number.isFinite(layer.pixels[offset + 2]) || !Number.isFinite(layer.pixels[offset + 3]) ||
      layer.pixels[offset + 3] < 0 || layer.pixels[offset + 3] > 1) {
      throw new Error('F16 Float32 图层像素无效');
    }
  }
}
