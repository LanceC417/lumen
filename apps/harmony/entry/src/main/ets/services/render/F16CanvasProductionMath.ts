import { F16_BLEND_MODES } from './F16BlendMath.ts';
import type { F16BlendMode } from './F16BlendMath.ts';
import {
  normalizeGeometryMathParameters,
  resolveGeometryTiledOutputSize
} from './GeometryMath.ts';
import type { GeometryMathParameters, GeometryMathParametersInput } from './GeometryMath.ts';
import { ADJUSTMENT_LAYER_TYPE, GROUP_LAYER_TYPE } from '../../models/EditorLayerTypes.ts';
import { buildLayerHierarchy } from '../editor/LayerStructureMath.ts';
import type { LayerHierarchy } from '../editor/LayerStructureMath.ts';
import { isSupportedF16ExifOrientation, orientedExifSize } from './ExifOrientationMath.ts';

export const F16_CANVAS_PRODUCTION_ORCHESTRATOR_VERSION: string = 'F16_LAYER_TREE_TILED_V3';

export interface F16ProductionLayer {
  id: string; name?: string; type: string; visible?: boolean; assetUri: string; color?: string;
  x: number; y: number; width: number; height: number;
  scaleX: number; scaleY: number; rotation: number; cropPercent?: number;
  parentGroupId?: string; clipToBelow?: boolean; maskEnabled?: boolean; maskUri?: string;
  maskWidth?: number; maskHeight?: number; maskInverted?: boolean; maskDensity?: number;
  geometry?: GeometryMathParametersInput; blendMode: string; opacity: number;
}

export interface F16SourceDescriptor {
  /** width/height 始终是应用 EXIF 后的视觉正向尺寸。 */
  width: number;
  height: number;
  orientation: number;
  storageWidth?: number;
  storageHeight?: number;
}
export interface F16ProductionSourceDescriptor extends F16SourceDescriptor { layerId: string; }

export interface F16CanvasProductionRequest {
  visibleLayers: F16ProductionLayer[];
  documentWidth: number;
  documentHeight: number;
  outputWidth: number;
  outputHeight: number;
  /** B6 兼容入口；完整图层树使用 sources。 */
  source?: F16SourceDescriptor;
  sources?: F16ProductionSourceDescriptor[];
}

export interface F16ProductionPixelLayerPlan {
  layer: F16ProductionLayer;
  blendMode: F16BlendMode;
  sourceWidth: number;
  sourceHeight: number;
  storageWidth: number;
  storageHeight: number;
  orientation: number;
  rasterWidth: number;
  rasterHeight: number;
  geometry: GeometryMathParameters;
  geometryIdentity: string;
  maskEnabled: boolean;
  readMode: 'DYNAMIC_LAYER_REGION_DECODE';
}

export interface F16CanvasProductionPlan {
  layers: F16ProductionLayer[];
  pixelLayers: F16ProductionPixelLayerPlan[];
  hierarchy: LayerHierarchy;
  width: number;
  height: number;
  documentWidth: number;
  documentHeight: number;
  orchestratorVersion: string;
}

/** 完整 F16 画布的无 I/O 能力检查；任何不支持项都在打开像素前整帧失败。 */
export function planF16CanvasProduction(request: F16CanvasProductionRequest): F16CanvasProductionPlan {
  assertPositiveSize(request.documentWidth, request.documentHeight, 'F16 文档');
  assertPositiveSize(request.outputWidth, request.outputHeight, 'F16 输出');
  if (request.visibleLayers.length === 0) throw new Error('F16 画布没有可见图层');
  const hierarchy = buildLayerHierarchy(request.visibleLayers.map(layer => ({
    id: layer.id, type: layer.type, visible: layer.visible !== false,
    parentGroupId: layer.parentGroupId
  })));
  if (!hierarchy.valid) throw new Error(`F16 图层结构无效：${hierarchy.errorMessage}`);
  const sources = normalizeSources(request);
  const sourceByLayer = new Map<string, F16ProductionSourceDescriptor>();
  for (let index = 0; index < sources.length; index += 1) {
    const source = sources[index];
    if (sourceByLayer.has(source.layerId)) throw new Error(`F16 图层源描述重复：${source.layerId}`);
    assertPositiveSize(source.width, source.height, 'F16 源图');
    if (!isSupportedF16ExifOrientation(source.orientation)) {
      throw new Error('F16 完整分块仅支持 EXIF 方向 1、3、6、8');
    }
    const storageWidth = source.storageWidth === undefined ?
      (source.orientation === 6 || source.orientation === 8 ? source.height : source.width) :
      source.storageWidth;
    const storageHeight = source.storageHeight === undefined ?
      (source.orientation === 6 || source.orientation === 8 ? source.width : source.height) :
      source.storageHeight;
    assertPositiveSize(storageWidth, storageHeight, 'F16 存储源图');
    const oriented = orientedExifSize(storageWidth, storageHeight, source.orientation);
    if (oriented.width !== source.width || oriented.height !== source.height) {
      throw new Error('F16 EXIF 正向尺寸与存储尺寸不一致');
    }
    sourceByLayer.set(source.layerId, {
      layerId: source.layerId, width: source.width, height: source.height,
      orientation: source.orientation, storageWidth, storageHeight
    });
  }
  const pixelLayers: F16ProductionPixelLayerPlan[] = [];
  for (let index = 0; index < request.visibleLayers.length; index += 1) {
    const layer = request.visibleLayers[index];
    assertLayerContract(layer);
    if (layer.type === GROUP_LAYER_TYPE || layer.type === ADJUSTMENT_LAYER_TYPE || layer.type === '背景') {
      if (layer.type !== '背景' && layer.assetUri.trim() !== '') {
        throw new Error(`F16 结构图层“${layer.id}”不能携带像素素材`);
      }
      continue;
    }
    if (layer.assetUri.trim() === '') throw new Error(`F16 像素图层“${layer.id}”缺少素材`);
    const source = sourceByLayer.get(layer.id);
    if (source === undefined) throw new Error(`F16 像素图层“${layer.id}”缺少源描述`);
    const geometry = normalizeGeometryMathParameters(layer.geometry);
    const raster = resolveGeometryTiledOutputSize(source.width, source.height, geometry);
    const storageWidth = source.storageWidth === undefined ? source.width : source.storageWidth;
    const storageHeight = source.storageHeight === undefined ? source.height : source.storageHeight;
    pixelLayers.push({
      layer, blendMode: layer.blendMode as F16BlendMode,
      sourceWidth: source.width, sourceHeight: source.height,
      storageWidth, storageHeight, orientation: source.orientation,
      rasterWidth: raster.width, rasterHeight: raster.height,
      geometry, geometryIdentity: JSON.stringify(geometry),
      maskEnabled: enabledMask(layer), readMode: 'DYNAMIC_LAYER_REGION_DECODE'
    });
  }
  if (pixelLayers.length !== sourceByLayer.size) throw new Error('F16 存在无对应可见图层的源描述');
  return {
    layers: request.visibleLayers.slice(), pixelLayers, hierarchy,
    width: request.outputWidth, height: request.outputHeight,
    documentWidth: request.documentWidth, documentHeight: request.documentHeight,
    orchestratorVersion: F16_CANVAS_PRODUCTION_ORCHESTRATOR_VERSION
  };
}

function normalizeSources(request: F16CanvasProductionRequest): F16ProductionSourceDescriptor[] {
  if (request.sources !== undefined) return request.sources.slice();
  if (request.source !== undefined && request.visibleLayers.length === 1) {
    return [{ layerId: request.visibleLayers[0].id, ...request.source }];
  }
  return [];
}

function assertLayerContract(layer: F16ProductionLayer): void {
  if (layer.id.trim() === '' || !Number.isFinite(layer.opacity) || layer.opacity < 0 || layer.opacity > 1 ||
    F16_BLEND_MODES.indexOf(layer.blendMode) < 0) throw new Error(`F16 图层“${layer.id}”合同无效`);
  if (layer.type !== GROUP_LAYER_TYPE && layer.type !== ADJUSTMENT_LAYER_TYPE && layer.type !== '背景') {
    const values = [layer.x, layer.y, layer.width, layer.height, layer.scaleX, layer.scaleY, layer.rotation];
    if (!values.every(Number.isFinite) || layer.width <= 0 || layer.height <= 0 ||
      layer.scaleX <= 0 || layer.scaleY <= 0) throw new Error(`F16 图层“${layer.id}”变换无效`);
  }
  if (enabledMask(layer)) {
    if (layer.maskUri === undefined || layer.maskUri.trim() === '') {
      throw new Error(`F16 图层“${layer.id}”启用了蒙版但没有蒙版像素引用`);
    }
    assertOptionalMaskSize(layer.maskWidth, layer.maskHeight);
    if (layer.maskDensity !== undefined && (!Number.isFinite(layer.maskDensity) ||
      layer.maskDensity < 0 || layer.maskDensity > 1)) throw new Error('F16 图层蒙版密度必须位于 0...1');
  }
}

function enabledMask(layer: F16ProductionLayer): boolean {
  if (layer.maskEnabled === true) return true;
  return layer.maskEnabled === undefined && layer.maskUri !== undefined && layer.maskUri.trim() !== '';
}

function assertOptionalMaskSize(width: number | undefined, height: number | undefined): void {
  if ((width === undefined) !== (height === undefined)) throw new Error('F16 图层蒙版宽高记录不完整');
  if (width !== undefined && height !== undefined && (!Number.isInteger(width) ||
    !Number.isInteger(height) || width <= 0 || height <= 0)) throw new Error('F16 图层蒙版宽高记录无效');
}

function assertPositiveSize(width: number, height: number, label: string): void {
  const pixels = width * height;
  if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0 ||
    !Number.isSafeInteger(pixels) || pixels > 50_000_000) throw new Error(`${label}尺寸无效或超过 50MP`);
}
