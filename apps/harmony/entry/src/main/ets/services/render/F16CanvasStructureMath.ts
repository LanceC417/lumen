import { ADJUSTMENT_LAYER_TYPE, GROUP_LAYER_TYPE } from '../../models/EditorLayerTypes.ts';
import { buildLayerHierarchy } from '../editor/LayerStructureMath.ts';
import type { LayerTreeNode } from '../editor/LayerStructureMath.ts';
import type { F16BlendMode } from './F16BlendMath.ts';
import {
  applyF16AdjustmentLayerFloat32Reference,
  compositeF16LayerIntoFloat32Reference,
  compositeFloat32LayerIntoFloat32Reference,
  resolveF16CompositeLayerAlpha,
  resolveFloat32CompositeLayerAlpha
} from './F16LayerCompositeMath.ts';
import type { F16CompositeLayerTile, F16Float32CompositeLayerTile } from './F16LayerCompositeMath.ts';
import type { F16AdjustmentNode, F16RenderFrameContext } from './F16AdjustmentGraphMath.ts';
import { decodeSrgbRgba8888ToLinearRec2020F16 } from './WorkingColorSpaceMath.ts';

export const F16_CANVAS_STRUCTURE_VERSION: string = 'F16_ISOLATED_LAYER_TREE_V1';

export interface F16StructureLayer {
  id: string;
  type: string;
  visible: boolean;
  parentGroupId?: string;
  opacity: number;
  blendMode: F16BlendMode;
  clipToBelow?: boolean;
  color?: string;
  maskInverted?: boolean;
  maskDensity?: number;
}

export interface F16StructurePixelTile { layerId: string; pixels: Uint16Array; }
export interface F16StructureMaskTile { layerId: string; coverage: Uint8Array; }
export interface F16StructureAdjustment { layerId: string; nodes: F16AdjustmentNode[]; }

/** 完整图层树的 tile 内 Float32 权威：组隔离、调整图层和剪贴均不增加 F16 边界。 */
export function renderF16LayerTreeTileReference(layers: F16StructureLayer[], width: number,
  height: number, pixelTiles: F16StructurePixelTile[], maskTiles: F16StructureMaskTile[],
  adjustments: F16StructureAdjustment[], context: F16RenderFrameContext): Float32Array {
  assertSize(width, height);
  const hierarchy = buildLayerHierarchy(layers);
  if (!hierarchy.valid) throw new Error(`F16 图层树无效：${hierarchy.errorMessage}`);
  const pixelsById = uniqueMap(pixelTiles, '像素');
  const masksById = uniqueMaskMap(maskTiles);
  const adjustmentsById = uniqueAdjustmentMap(adjustments);
  return renderNodes(layers, hierarchy.roots, width, height, pixelsById, masksById,
    adjustmentsById, context);
}

function renderNodes(layers: F16StructureLayer[], nodes: LayerTreeNode[], width: number,
  height: number, pixelsById: Map<string, Uint16Array>, masksById: Map<string, Uint8Array>,
  adjustmentsById: Map<string, F16AdjustmentNode[]>, context: F16RenderFrameContext): Float32Array {
  const target = new Float32Array(width * height * 4);
  let clippingBaseAlpha: Float32Array | undefined = undefined;
  for (let index = 0; index < nodes.length; index += 1) {
    const node = nodes[index];
    const layer = layers[node.layerIndex];
    if (!layer.visible) {
      if (layer.type !== ADJUSTMENT_LAYER_TYPE && layer.clipToBelow !== true) clippingBaseAlpha = undefined;
      continue;
    }
    const maskCoverage = masksById.get(layer.id);
    if (maskCoverage !== undefined && maskCoverage.length !== width * height) {
      throw new Error(`F16 图层“${layer.id}”蒙版 tile 尺寸无效`);
    }
    if (layer.type === GROUP_LAYER_TYPE) {
      const groupPixels = renderNodes(layers, node.children, width, height, pixelsById,
        masksById, adjustmentsById, context);
      const composite: F16Float32CompositeLayerTile = {
        pixels: groupPixels, opacity: layer.opacity, blendMode: layer.blendMode,
        maskCoverage, maskInverted: layer.maskInverted,
        maskDensity: layer.maskDensity
      };
      compositeFloat32LayerIntoFloat32Reference(target, composite, width, height);
      clippingBaseAlpha = resolveFloat32CompositeLayerAlpha(composite, width, height);
      continue;
    }
    if (layer.type === ADJUSTMENT_LAYER_TYPE) {
      const layerNodes = adjustmentsById.get(layer.id);
      if (layerNodes === undefined) throw new Error(`F16 调整图层“${layer.id}”缺少节点配方`);
      applyF16AdjustmentLayerFloat32Reference(target, width, height, layerNodes,
        layer.opacity, layer.blendMode, maskCoverage, layer.maskInverted === true,
        layer.maskDensity === undefined ? 1 : layer.maskDensity, context);
      continue;
    }
    const isBackground = layer.type === '背景';
    const pixels = isBackground
      ? createBackgroundPixels(layer.color === undefined ? '#00000000' : layer.color, width, height)
      : pixelsById.get(layer.id);
    if (pixels === undefined) throw new Error(`F16 像素图层“${layer.id}”缺少 tile`);
    const composite: F16CompositeLayerTile = {
      pixels, opacity: layer.opacity, blendMode: layer.blendMode,
      maskCoverage, maskInverted: layer.maskInverted,
      maskDensity: layer.maskDensity,
      clippingBaseAlpha: !isBackground && layer.clipToBelow === true ? clippingBaseAlpha : undefined,
      clipToBelow: !isBackground && layer.clipToBelow === true
    };
    compositeF16LayerIntoFloat32Reference(target, composite, width, height);
    if (isBackground || layer.clipToBelow !== true) {
      clippingBaseAlpha = resolveF16CompositeLayerAlpha(composite, width, height);
    }
  }
  return target;
}

function createBackgroundPixels(color: string, width: number, height: number): Uint16Array {
  const rgba = parseColor(color);
  const one = decodeSrgbRgba8888ToLinearRec2020F16(new Uint8Array(rgba), 1, 1).pixels;
  const output = new Uint16Array(width * height * 4);
  for (let offset = 0; offset < output.length; offset += 4) output.set(one, offset);
  return output;
}

function parseColor(color: string): number[] {
  const normalized = color.trim();
  const value = normalized.startsWith('#') ? normalized.substring(1) : normalized;
  if (value.length === 8) {
    return [parseHex(value.substring(2, 4), 255), parseHex(value.substring(4, 6), 255),
      parseHex(value.substring(6, 8), 255), parseHex(value.substring(0, 2), 255)];
  }
  if (value.length === 6) {
    return [parseHex(value.substring(0, 2), 255), parseHex(value.substring(2, 4), 255),
      parseHex(value.substring(4, 6), 255), 255];
  }
  return [255, 255, 255, 255];
}

function parseHex(value: string, fallback: number): number {
  const parsed = Number.parseInt(value, 16);
  return Number.isNaN(parsed) ? fallback : parsed;
}

function uniqueMap(items: F16StructurePixelTile[], label: string): Map<string, Uint16Array> {
  const result = new Map<string, Uint16Array>();
  for (let index = 0; index < items.length; index += 1) {
    if (result.has(items[index].layerId)) throw new Error(`F16 ${label} tile 重复`);
    result.set(items[index].layerId, items[index].pixels);
  }
  return result;
}

function uniqueMaskMap(items: F16StructureMaskTile[]): Map<string, Uint8Array> {
  const result = new Map<string, Uint8Array>();
  for (let index = 0; index < items.length; index += 1) {
    if (result.has(items[index].layerId)) throw new Error('F16 蒙版 tile 重复');
    result.set(items[index].layerId, items[index].coverage);
  }
  return result;
}

function uniqueAdjustmentMap(items: F16StructureAdjustment[]): Map<string, F16AdjustmentNode[]> {
  const result = new Map<string, F16AdjustmentNode[]>();
  for (let index = 0; index < items.length; index += 1) {
    if (result.has(items[index].layerId)) throw new Error('F16 调整图层配方重复');
    result.set(items[index].layerId, items[index].nodes);
  }
  return result;
}

function assertSize(width: number, height: number): void {
  if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0 ||
    !Number.isSafeInteger(width * height) || width * height > 4_000_000) {
    throw new Error('F16 图层树 tile 尺寸无效');
  }
}
