import {
  compositeF16LayerTilesFloat32Reference,
  F16_LAYER_COMPOSITE_VERSION
} from './F16LayerCompositeMath.ts';
import type { F16CompositeLayerTile } from './F16LayerCompositeMath.ts';
import {
  mapLinearRec2020RgbaToFiniteOutput,
  OUTPUT_GAMUT_MAPPING_VERSION
} from './OutputGamutMappingMath.ts';
import type {
  FiniteOutputColorSpace,
  FiniteOutputTonePolicy
} from './OutputGamutMappingMath.ts';
import { F16_BLEND_ADAPTER_VERSION } from './F16BlendMath.ts';

export const F16_CANVAS_TILE_EXECUTOR_VERSION: string = 'F16_CANVAS_TILE_OUTPUT_V1';

export interface F16CanvasOutputTileResult {
  pixels: Uint8Array;
  width: number;
  height: number;
  target: FiniteOutputColorSpace;
  executorVersion: string;
  compositeVersion: string;
  blendAdapterVersion: string;
  outputMappingVersion: string;
}

/**
 * F16 图层 tile → Float32 source-over/创意混合 → M3A → 有限 RGBA8 的共享执行核心。
 * 输入层已经完成读取、几何、蒙版同坐标采样和调整 halo 裁切；平台 I/O 不在本纯模块内。
 */
export function renderF16CanvasOutputTileReference(layers: F16CompositeLayerTile[],
  width: number, height: number, target: FiniteOutputColorSpace,
  policy: FiniteOutputTonePolicy,
  isCancelled: () => boolean = (): boolean => false): F16CanvasOutputTileResult {
  assertNotCancelled(isCancelled);
  const composed = compositeF16LayerTilesFloat32Reference(layers, width, height);
  assertNotCancelled(isCancelled);
  const encoded = mapLinearRec2020RgbaToFiniteOutput(composed, width, height, target, policy);
  const pixels = new Uint8Array(encoded.length);
  for (let offset = 0; offset < encoded.length; offset += 4) {
    pixels[offset] = encodeByte(encoded[offset]);
    pixels[offset + 1] = encodeByte(encoded[offset + 1]);
    pixels[offset + 2] = encodeByte(encoded[offset + 2]);
    pixels[offset + 3] = encodeByte(encoded[offset + 3]);
  }
  // 发布给平台 sink / 持久缓存前最后检查一次；取消结果不能成为可见 tile。
  assertNotCancelled(isCancelled);
  return {
    pixels,
    width,
    height,
    target,
    executorVersion: F16_CANVAS_TILE_EXECUTOR_VERSION,
    compositeVersion: F16_LAYER_COMPOSITE_VERSION,
    blendAdapterVersion: F16_BLEND_ADAPTER_VERSION,
    outputMappingVersion: OUTPUT_GAMUT_MAPPING_VERSION
  };
}

/** 完整图层树已经在 Float32 隔离缓冲区完成时，只执行一次 M3A 与有限输出编码。 */
export function renderF16CanvasFloat32OutputTileReference(composed: Float32Array,
  width: number, height: number, target: FiniteOutputColorSpace,
  policy: FiniteOutputTonePolicy,
  isCancelled: () => boolean = (): boolean => false): F16CanvasOutputTileResult {
  assertNotCancelled(isCancelled);
  if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0 ||
    composed.length !== width * height * 4) throw new Error('F16 Float32 输出 tile 尺寸无效');
  const encoded = mapLinearRec2020RgbaToFiniteOutput(composed, width, height, target, policy);
  const pixels = new Uint8Array(encoded.length);
  for (let offset = 0; offset < encoded.length; offset += 4) {
    pixels[offset] = encodeByte(encoded[offset]);
    pixels[offset + 1] = encodeByte(encoded[offset + 1]);
    pixels[offset + 2] = encodeByte(encoded[offset + 2]);
    pixels[offset + 3] = encodeByte(encoded[offset + 3]);
  }
  assertNotCancelled(isCancelled);
  return {
    pixels, width, height, target,
    executorVersion: F16_CANVAS_TILE_EXECUTOR_VERSION,
    compositeVersion: F16_LAYER_COMPOSITE_VERSION,
    blendAdapterVersion: F16_BLEND_ADAPTER_VERSION,
    outputMappingVersion: OUTPUT_GAMUT_MAPPING_VERSION
  };
}

function encodeByte(value: number): number {
  if (!Number.isFinite(value) || value < 0 || value > 1) {
    throw new Error('F16 有限输出编码结果必须位于 0...1');
  }
  return Math.round(value * 255);
}

function assertNotCancelled(isCancelled: () => boolean): void {
  if (isCancelled()) throw new Error('F16 画布 tile 执行已取消');
}
