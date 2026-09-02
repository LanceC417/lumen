import { F16_BLEND_MODES } from './F16BlendMath.ts';
import type { F16BlendMode } from './F16BlendMath.ts';
import {
  GEOMETRY_MAXIMUM_INPUT_PIXELS,
  GEOMETRY_MAXIMUM_OUTPUT_PIXELS,
  isGeometryMathIdentity,
  normalizeGeometryMathParameters
} from './GeometryMath.ts';
import type { GeometryMathParametersInput } from './GeometryMath.ts';

export const F16_CANVAS_PRODUCTION_ORCHESTRATOR_VERSION: string = 'F16_SINGLE_LAYER_GEOMETRY_MASK_V2';
export const F16_MAXIMUM_RESIZED_SOURCE_PIXELS: number = 4_000_000;

export type F16SourceReadMode = 'EXACT_REGION_DECODE' | 'RESIZED_PIXEL_MAP' |
  'DYNAMIC_GEOMETRY_REGION_DECODE';
export type F16GeometryProductionMode = 'IDENTITY' | 'DYNAMIC_INVERSE';

export interface F16ProductionLayer {
  type: string; assetUri: string; x: number; y: number; width: number; height: number;
  scaleX: number; scaleY: number; rotation: number; cropPercent?: number;
  parentGroupId?: string; clipToBelow?: boolean; maskEnabled?: boolean; maskUri?: string;
  maskWidth?: number; maskHeight?: number; maskInverted?: boolean; maskDensity?: number;
  geometry?: GeometryMathParametersInput; blendMode: string; opacity: number;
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
  geometryMode: F16GeometryProductionMode;
  geometryIdentity: string;
  maskEnabled: boolean;
  orchestratorVersion: string;
}

/**
 * B6 单平面几何/蒙版生产能力切片。任何未覆盖语义在像素读取前整帧拒绝；不允许先渲染
 * 一部分 F16，再把组、蒙版、几何或旧配方回退到 RGBA8。
 */
export function planF16CanvasProduction(request: F16CanvasProductionRequest): F16CanvasProductionPlan {
  assertPositiveSize(request.documentWidth, request.documentHeight, 'F16 文档');
  assertPositiveSize(request.outputWidth, request.outputHeight, 'F16 输出');
  assertPositiveSize(request.source.width, request.source.height, 'F16 源图');
  if (request.visibleLayers.length !== 1) {
    throw new Error('F16 B6 生产切片当前只放行单个可见像素图层');
  }
  const layer = request.visibleLayers[0];
  if (layer.type !== '图片' || layer.assetUri.trim() === '') {
    throw new Error('F16 B6 生产切片只放行已显影的普通图片图层');
  }
  if (request.source.orientation !== 1) {
    throw new Error('F16 B6 生产切片尚未接通 EXIF 方向重采样');
  }
  if (request.documentWidth !== request.source.width || request.documentHeight !== request.source.height) {
    throw new Error('F16 B6 要求文档尺寸与源图像素尺寸一致');
  }
  if (request.outputWidth * request.source.height !== request.outputHeight * request.source.width) {
    throw new Error('F16 B6 暂不裁切或拉伸源图宽高比');
  }
  if (!defaultFullCanvasTransform(layer)) {
    throw new Error('F16 B6 尚未接通图层位移、缩放、旋转或裁切');
  }
  if (layer.parentGroupId !== undefined || layer.clipToBelow === true) {
    throw new Error('F16 B6 尚未接通组隔离或剪贴图层');
  }
  if (F16_BLEND_MODES.indexOf(layer.blendMode) < 0) {
    throw new Error(`F16 不支持的图层混合模式：${layer.blendMode}`);
  }
  if (!Number.isFinite(layer.opacity) || layer.opacity < 0 || layer.opacity > 1) {
    throw new Error('F16 图层不透明度必须位于 0...1');
  }
  const geometry = normalizeGeometryMathParameters(layer.geometry);
  const geometryMode: F16GeometryProductionMode = isGeometryMathIdentity(geometry)
    ? 'IDENTITY' : 'DYNAMIC_INVERSE';
  if (geometry.cropLeft !== 0 || geometry.cropTop !== 0 ||
    geometry.cropRight !== 0 || geometry.cropBottom !== 0) {
    throw new Error('F16 B6 尚未接通会改变内容画幅的几何裁切');
  }
  const maskEnabled = enabledMask(layer);
  if (maskEnabled && (layer.maskUri === undefined || layer.maskUri.trim() === '')) {
    throw new Error('F16 图层启用了蒙版但没有蒙版像素引用');
  }
  if (maskEnabled) {
    assertOptionalMaskSize(layer.maskWidth, layer.maskHeight);
    if (layer.maskDensity !== undefined &&
      (!Number.isFinite(layer.maskDensity) || layer.maskDensity < 0 || layer.maskDensity > 1)) {
      throw new Error('F16 图层蒙版密度必须位于 0...1');
    }
  }
  if ((geometryMode === 'DYNAMIC_INVERSE' || maskEnabled) &&
    (request.source.width * request.source.height > GEOMETRY_MAXIMUM_INPUT_PIXELS ||
      request.outputWidth * request.outputHeight > GEOMETRY_MAXIMUM_OUTPUT_PIXELS)) {
    throw new Error('F16 几何/蒙版生产切片当前保持 32MP 安全上限');
  }
  const outputPixels = request.outputWidth * request.outputHeight;
  const readMode: F16SourceReadMode = geometryMode === 'DYNAMIC_INVERSE' || maskEnabled
    ? 'DYNAMIC_GEOMETRY_REGION_DECODE'
    : request.outputWidth === request.source.width &&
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
    geometryMode,
    geometryIdentity: JSON.stringify(geometry),
    maskEnabled,
    orchestratorVersion: F16_CANVAS_PRODUCTION_ORCHESTRATOR_VERSION
  };
}

function enabledMask(layer: F16ProductionLayer): boolean {
  if (layer.maskEnabled === true) return true;
  return layer.maskEnabled === undefined && layer.maskUri !== undefined && layer.maskUri.trim() !== '';
}

function assertOptionalMaskSize(width: number | undefined, height: number | undefined): void {
  if ((width === undefined) !== (height === undefined)) {
    throw new Error('F16 图层蒙版宽高记录不完整');
  }
  if (width !== undefined && height !== undefined &&
    (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0)) {
    throw new Error('F16 图层蒙版宽高记录无效');
  }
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
  throw new Error('F16 B6 的非原尺寸输出暂限 4MP；大图缩放分块尚未接通');
}
