import { ADJUSTMENT_LAYER_TYPE, GROUP_LAYER_TYPE } from '../../models/EditorLayerTypes.ts';

// 兼容既有调用方；新组件应从 models 读取类型，避免展示层依赖 Service/Math 目录。
export { ADJUSTMENT_LAYER_TYPE, GROUP_LAYER_TYPE } from '../../models/EditorLayerTypes.ts';

export interface LayerStructureItem {
  id: string;
  type: string;
  visible: boolean;
  parentGroupId?: string;
  groupCollapsed?: boolean;
}

export interface LayerTreeNode {
  layerIndex: number;
  children: LayerTreeNode[];
}

export interface LayerHierarchy {
  valid: boolean;
  errorMessage: string;
  roots: LayerTreeNode[];
  nodesById: Map<string, LayerTreeNode>;
}

export interface LayerSiblingSwap {
  sourceIndex: number;
  targetIndex: number;
}

/** 图层面板使用的稳定顺序；只记录索引和缩进，不复制完整图层对象。 */
export interface LayerDisplayEntry {
  layerIndex: number;
  depth: number;
}

/**
 * 工程文件继续使用一个底到顶的扁平 layers 数组，parentGroupId 只提供层级关系。
 * 因此旧项目缺少 parentGroupId 时天然迁移为根图层，不需要重排或改写原数组。
 */
export function buildLayerHierarchy(layers: LayerStructureItem[]): LayerHierarchy {
  const nodesById = new Map<string, LayerTreeNode>();
  const itemsById = new Map<string, LayerStructureItem>();
  for (let index = 0; index < layers.length; index += 1) {
    const layer = layers[index];
    if (layer === undefined || layer === null || layer.id.trim() === '') {
      return invalidHierarchy('图层 ID 不能为空', nodesById);
    }
    if (nodesById.has(layer.id)) {
      return invalidHierarchy(`存在重复图层 ID：${layer.id}`, nodesById);
    }
    nodesById.set(layer.id, { layerIndex: index, children: [] });
    itemsById.set(layer.id, layer);
  }

  for (let index = 0; index < layers.length; index += 1) {
    const layer = layers[index];
    if (layer.parentGroupId === undefined) {
      continue;
    }
    const parentId = layer.parentGroupId.trim();
    if (parentId === '') {
      return invalidHierarchy(`图层“${layer.id}”的父组 ID 为空`, nodesById);
    }
    const parent = itemsById.get(parentId);
    if (parent === undefined) {
      return invalidHierarchy(`图层“${layer.id}”引用了不存在的父组`, nodesById);
    }
    if (parent.type !== GROUP_LAYER_TYPE) {
      return invalidHierarchy(`图层“${layer.id}”的父节点不是图层组`, nodesById);
    }
    if (parentId === layer.id) {
      return invalidHierarchy(`图层组“${layer.id}”不能包含自身`, nodesById);
    }
  }

  for (let index = 0; index < layers.length; index += 1) {
    const visited = new Set<string>();
    let current: LayerStructureItem | undefined = layers[index];
    while (current !== undefined && current.parentGroupId !== undefined) {
      if (visited.has(current.id)) {
        return invalidHierarchy(`图层层级存在循环：${current.id}`, nodesById);
      }
      visited.add(current.id);
      current = itemsById.get(current.parentGroupId);
    }
  }

  const roots: LayerTreeNode[] = [];
  for (let index = 0; index < layers.length; index += 1) {
    const layer = layers[index];
    const node = nodesById.get(layer.id) as LayerTreeNode;
    if (layer.parentGroupId === undefined) {
      roots.push(node);
      continue;
    }
    const parentNode = nodesById.get(layer.parentGroupId);
    if (parentNode === undefined) {
      return invalidHierarchy(`图层“${layer.id}”的父组结构丢失`, nodesById);
    }
    parentNode.children.push(node);
  }
  return { valid: true, errorMessage: '', roots, nodesById };
}

/** 返回实际会参与合成的节点索引；隐藏组会同时隐藏整个子树。 */
export function collectEffectivelyVisibleLayerIndexes(
  layers: LayerStructureItem[],
  hierarchy?: LayerHierarchy
): number[] {
  const resolved = hierarchy === undefined ? buildLayerHierarchy(layers) : hierarchy;
  if (!resolved.valid) {
    return [];
  }
  const result: number[] = [];
  appendVisibleNodes(layers, resolved.roots, result);
  return result;
}

/**
 * 图层面板按“最上层优先”展示，并在展开的组后递归插入子图层。
 * 工程层级损坏时仍以扁平逆序回退，保证用户至少能看见并导出原图层。
 */
export function buildLayerDisplayEntries(layers: LayerStructureItem[]): LayerDisplayEntry[] {
  const hierarchy = buildLayerHierarchy(layers);
  const result: LayerDisplayEntry[] = [];
  if (!hierarchy.valid) {
    for (let index = layers.length - 1; index >= 0; index -= 1) {
      result.push({ layerIndex: index, depth: 0 });
    }
    return result;
  }
  appendLayerDisplayEntries(layers, hierarchy.roots, 0, result);
  return result;
}

export function layerDisplayDepth(layers: LayerStructureItem[], layerId: string): number {
  const entries = buildLayerDisplayEntries(layers);
  for (let index = 0; index < entries.length; index += 1) {
    if (layers[entries[index].layerIndex].id === layerId) return entries[index].depth;
  }
  return 0;
}

export function countDirectLayerChildren(layers: LayerStructureItem[], layerId: string): number {
  let count = 0;
  for (let index = 0; index < layers.length; index += 1) {
    if (layers[index].parentGroupId === layerId) count += 1;
  }
  return count;
}

/** 返回画布真正需要绘制的普通图层索引，组和调整图层只参与结构/效果计算。 */
export function collectVisibleRenderableLayerIndexes(layers: LayerStructureItem[]): number[] {
  const hierarchy = buildLayerHierarchy(layers);
  if (!hierarchy.valid) {
    const fallback: number[] = [];
    for (let index = 0; index < layers.length; index += 1) {
      if (layers[index].visible && layers[index].type !== GROUP_LAYER_TYPE &&
        layers[index].type !== ADJUSTMENT_LAYER_TYPE) fallback.push(index);
    }
    return fallback;
  }
  const visible = collectEffectivelyVisibleLayerIndexes(layers, hierarchy);
  const result: number[] = [];
  for (let index = 0; index < visible.length; index += 1) {
    const layerIndex = visible[index];
    if (layers[layerIndex].type !== GROUP_LAYER_TYPE && layers[layerIndex].type !== ADJUSTMENT_LAYER_TYPE) {
      result.push(layerIndex);
    }
  }
  return result;
}

/**
 * 上移/下移只在同一父组的兄弟间调整，不会把子图层意外换出所属组。
 * 数组索引越大越靠上，direction=up 因而选择下一个兄弟。
 */
export function findLayerSiblingSwap(
  layers: LayerStructureItem[],
  layerId: string,
  direction: 'up' | 'down'
): LayerSiblingSwap {
  const hierarchy = buildLayerHierarchy(layers);
  const sourceNode = hierarchy.nodesById.get(layerId);
  if (!hierarchy.valid || sourceNode === undefined) {
    return { sourceIndex: -1, targetIndex: -1 };
  }
  const source = layers[sourceNode.layerIndex];
  let siblings = hierarchy.roots;
  if (source.parentGroupId !== undefined) {
    const parentNode = hierarchy.nodesById.get(source.parentGroupId);
    if (parentNode === undefined) {
      return { sourceIndex: -1, targetIndex: -1 };
    }
    siblings = parentNode.children;
  }
  let siblingIndex = -1;
  for (let index = 0; index < siblings.length; index += 1) {
    if (siblings[index].layerIndex === sourceNode.layerIndex) {
      siblingIndex = index;
      break;
    }
  }
  const targetSiblingIndex = direction === 'up' ? siblingIndex + 1 : siblingIndex - 1;
  if (siblingIndex < 0 || targetSiblingIndex < 0 || targetSiblingIndex >= siblings.length) {
    return { sourceIndex: -1, targetIndex: -1 };
  }
  return {
    sourceIndex: sourceNode.layerIndex,
    targetIndex: siblings[targetSiblingIndex].layerIndex
  };
}

export function wouldCreateLayerGroupCycle(
  layers: LayerStructureItem[],
  layerId: string,
  candidateParentGroupId: string
): boolean {
  if (layerId === candidateParentGroupId) {
    return true;
  }
  const byId = new Map<string, LayerStructureItem>();
  for (let index = 0; index < layers.length; index += 1) {
    byId.set(layers[index].id, layers[index]);
  }
  const visited = new Set<string>();
  let current = byId.get(candidateParentGroupId);
  while (current !== undefined) {
    if (current.id === layerId || visited.has(current.id)) {
      return true;
    }
    visited.add(current.id);
    current = current.parentGroupId === undefined ? undefined : byId.get(current.parentGroupId);
  }
  return false;
}

/** 调整图层强度由图层不透明度与 8-bit 蒙版覆盖率共同决定。 */
export function resolveAdjustmentCoverage(opacity: number, maskCoverage: number = 255): number {
  const safeOpacity = Math.max(0, Math.min(1, Number.isFinite(opacity) ? opacity : 0));
  const safeMask = Math.max(0, Math.min(255, Number.isFinite(maskCoverage) ? maskCoverage : 0));
  return safeOpacity * safeMask / 255;
}

export function mixAdjustedChannel(base: number, adjusted: number, coverage: number): number {
  const safeCoverage = Math.max(0, Math.min(1, Number.isFinite(coverage) ? coverage : 0));
  const mixed = base + (adjusted - base) * safeCoverage;
  return Math.max(0, Math.min(255, Math.round(mixed)));
}

function appendVisibleNodes(
  layers: LayerStructureItem[],
  nodes: LayerTreeNode[],
  result: number[]
): void {
  for (let index = 0; index < nodes.length; index += 1) {
    const node = nodes[index];
    const layer = layers[node.layerIndex];
    if (!layer.visible) {
      continue;
    }
    result.push(node.layerIndex);
    if (layer.type === GROUP_LAYER_TYPE) {
      appendVisibleNodes(layers, node.children, result);
    }
  }
}

function appendLayerDisplayEntries(
  layers: LayerStructureItem[],
  nodes: LayerTreeNode[],
  depth: number,
  result: LayerDisplayEntry[]
): void {
  for (let index = nodes.length - 1; index >= 0; index -= 1) {
    const node = nodes[index];
    const layer = layers[node.layerIndex];
    result.push({ layerIndex: node.layerIndex, depth });
    if (layer.type === GROUP_LAYER_TYPE && layer.groupCollapsed !== true) {
      appendLayerDisplayEntries(layers, node.children, depth + 1, result);
    }
  }
}

function invalidHierarchy(message: string, nodesById: Map<string, LayerTreeNode>): LayerHierarchy {
  return { valid: false, errorMessage: message, roots: [], nodesById };
}
