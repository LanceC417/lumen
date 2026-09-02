import { F16_BLEND_MODES } from './F16BlendMath.ts';
import type { F16BlendMode } from './F16BlendMath.ts';

export const F16_CANVAS_PRODUCTION_ORCHESTRATOR_VERSION: string = 'F16_SINGLE_LAYER_TILE_IO_V1';
export const F16_MAXIMUM_RESIZED_SOURCE_PIXELS: number = 4_000_000;

export type F16SourceReadMode = 'EXACT_REGION_DECODE' | 'RESIZED_PIXEL_MAP';

export interface F16ProductionLayer {
  type: string; assetUri: string; x: number; y: number; width: number; height: number;
  scaleX: number; scaleY: number; rotation: number; cropPercent?: number;
  parentGroupId?: string; clipToBelow?: boolean; maskEnabled?: boolean; maskUri?: string;
  geometry?: object; blendMode: string; opacity: number;
}

export interface F16SourceDescriptor {
  width: number;
  height: number;
  orientation: number;
}

export interface F16CanvasProductionRequest {
  visibleLayers: F16ProductionLayer[];
  documentWidth: number;
  documentHeight: number;
  outputWidth: number;
  outputHeight: number;
  source: F16SourceDescriptor;
}

export interface F16CanvasProductionPlan {
  layer: F16ProductionLayer;
  blendMode: F16BlendMode;
  readMode: F16SourceReadMode;
  width: number;
  height: number;
  sourceWidth: number;
  sourceHeight: number;
  orchestratorVersion: string;
}

/**
 * B5 第一条真实生产能力切片。任何未覆盖语义在像素读取前整帧拒绝；不允许先渲染
 * 一部分 F16，再把组、蒙版、几何或旧配方回退到 RGBA8。
 */
export function planF16CanvasProduction(request: F16CanvasProductionRequest): F16CanvasProductionPlan {
  assertPositiveSize(request.documentWidth, request.documentHeight, 'F16 文档');
  assertPositiveSize(request.outputWidth, request.outputHeight, 'F16 输出');
  assertPositiveSize(request.source.width, request.source.height, 'F16 源图');
  if (request.visibleLayers.length !== 1) {
    throw new Error('F16 B5 生产切片当前只放行单个可见像素图层');
  }
  const layer = request.visibleLayers[0];
  if (layer.type !== '图片' || layer.assetUri.trim() === '') {
    throw new Error('F16 B5 生产切片只放行已显影的普通图片图层');
  }
  if (request.source.orientation !== 1) {
    throw new Error('F16 B5 生产切片尚未接通 EXIF 方向重采样');
  }
  if (request.documentWidth !== request.source.width || request.documentHeight !== request.source.height) {
    throw new Error('F16 B5 要求文档尺寸与源图像素尺寸一致');
  }
  if (request.outputWidth * request.source.height !== request.outputHeight * request.source.width) {
    throw new Error('F16 B5 暂不裁切或拉伸源图宽高比');
  }
  if (!defaultFullCanvasTransform(layer)) {
    throw new Error('F16 B5 尚未接通图层位移、缩放、旋转或裁切');
  }
  if (layer.parentGroupId !== undefined || layer.clipToBelow === true) {
    throw new Error('F16 B5 尚未接通组隔离或剪贴图层');
  }
  if (layer.maskEnabled === true ||
    (layer.maskEnabled === undefined && layer.maskUri !== undefined && layer.maskUri.trim() !== '')) {
    throw new Error('F16 B5 尚未接通生产蒙版局部读取');
  }
  if (layer.geometry !== undefined) {
    throw new Error('F16 B5 尚未接通生产几何局部读取');
  }
  if (F16_BLEND_MODES.indexOf(layer.blendMode) < 0) {
    throw new Error(`F16 不支持的图层混合模式：${layer.blendMode}`);
  }
  const outputPixels = request.outputWidth * request.outputHeight;
  const readMode: F16SourceReadMode = request.outputWidth === request.source.width &&
    request.outputHeight === request.source.height
    ? 'EXACT_REGION_DECODE'
    : outputPixels <= F16_MAXIMUM_RESIZED_SOURCE_PIXELS
      ? 'RESIZED_PIXEL_MAP'
      : failResize();
  return {
    layer,
    blendMode: layer.blendMode as F16BlendMode,
    readMode,
    width: request.outputWidth,
    height: request.outputHeight,
    sourceWidth: request.source.width,
    sourceHeight: request.source.height,
    orchestratorVersion: F16_CANVAS_PRODUCTION_ORCHESTRATOR_VERSION
  };
}

function defaultFullCanvasTransform(layer: F16ProductionLayer): boolean {
  return layer.x === 0 && layer.y === 0 && layer.width === 900 && layer.height === 600 &&
    Math.abs(layer.scaleX - 1) < 0.0001 && Math.abs(layer.scaleY - 1) < 0.0001 &&
    Math.abs(layer.rotation) < 0.0001 && Math.abs(layer.cropPercent === undefined ? 0 : layer.cropPercent) < 0.0001;
}

function assertPositiveSize(width: number, height: number, label: string): void {
  const pixels = width * height;
  if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0 ||
    !Number.isSafeInteger(pixels) || pixels > 50_000_000) {
    throw new Error(`${label}尺寸无效或超过 50MP`);
  }
}

function failResize(): never {
  throw new Error('F16 B5 的非原尺寸输出暂限 4MP；大图缩放分块尚未接通');
}
