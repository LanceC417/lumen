export type LayerSelectionMode = 'replace' | 'toggle' | 'range';
export type LayerAlignment = 'left' | 'center-horizontal' | 'right' | 'top' | 'center-vertical' | 'bottom';
export type LayerDistribution = 'horizontal' | 'vertical';

export interface LayoutLayer {
  id: string;
  x: number;
  y: number;
  width: number;
  height: number;
  scaleX: number;
  scaleY: number;
  rotation: number;
  visible: boolean;
  locked: boolean;
}

export interface LayerPositionUpdate {
  id: string;
  x: number;
  y: number;
}

export interface SnappedLayerMove {
  updates: LayerPositionUpdate[];
  snappedX: boolean;
  snappedY: boolean;
}

interface LayoutBounds {
  left: number;
  top: number;
  right: number;
  bottom: number;
  centerX: number;
  centerY: number;
}

function uniqueValidIds(ids: string[], orderedIds: string[]): string[] {
  const valid = new Set<string>(orderedIds);
  const seen = new Set<string>();
  const result: string[] = [];
  for (let index = 0; index < ids.length; index += 1) {
    const id = ids[index];
    if (valid.has(id) && !seen.has(id)) {
      result.push(id);
      seen.add(id);
    }
  }
  return result;
}

export function normalizeLayerSelection(selectedIds: string[] | undefined, primaryId: string,
  orderedIds: string[]): string[] {
  const normalized = uniqueValidIds(selectedIds === undefined ? [] : selectedIds, orderedIds);
  if (primaryId !== '' && orderedIds.indexOf(primaryId) >= 0 && normalized.indexOf(primaryId) < 0) {
    normalized.push(primaryId);
  }
  return normalized;
}

export function updateLayerSelectionIds(
  selectedIds: string[] | undefined,
  primaryId: string,
  targetId: string,
  mode: LayerSelectionMode,
  orderedIds: string[]
): string[] {
  if (orderedIds.indexOf(targetId) < 0) {
    return normalizeLayerSelection(selectedIds, primaryId, orderedIds);
  }
  const current = normalizeLayerSelection(selectedIds, primaryId, orderedIds);
  if (mode === 'replace') {
    return [targetId];
  }
  if (mode === 'toggle') {
    const targetIndex = current.indexOf(targetId);
    if (targetIndex >= 0) {
      if (current.length === 1) {
        return current;
      }
      const next = current.slice();
      next.splice(targetIndex, 1);
      return next;
    }
    return current.concat([targetId]);
  }
  const anchorIndex = orderedIds.indexOf(primaryId);
  const targetIndex = orderedIds.indexOf(targetId);
  if (anchorIndex < 0) {
    return [targetId];
  }
  const start = Math.min(anchorIndex, targetIndex);
  const end = Math.max(anchorIndex, targetIndex);
  return orderedIds.slice(start, end + 1);
}

function bounds(layer: LayoutLayer): LayoutBounds {
  const scaledWidth = Math.max(0, layer.width * Math.abs(layer.scaleX));
  const scaledHeight = Math.max(0, layer.height * Math.abs(layer.scaleY));
  const radians = (Number.isFinite(layer.rotation) ? layer.rotation : 0) * Math.PI / 180;
  // 对齐和吸附使用旋转后外接矩形，避免倾斜图层的可见边缘与参考线错位。
  const visualWidth = Math.abs(scaledWidth * Math.cos(radians)) + Math.abs(scaledHeight * Math.sin(radians));
  const visualHeight = Math.abs(scaledWidth * Math.sin(radians)) + Math.abs(scaledHeight * Math.cos(radians));
  const centerX = layer.x + layer.width / 2;
  const centerY = layer.y + layer.height / 2;
  return {
    left: centerX - visualWidth / 2,
    top: centerY - visualHeight / 2,
    right: centerX + visualWidth / 2,
    bottom: centerY + visualHeight / 2,
    centerX,
    centerY
  };
}

function selectedEditableLayers(layers: LayoutLayer[], selectedIds: string[]): LayoutLayer[] {
  const selected = new Set<string>(selectedIds);
  return layers.filter((layer: LayoutLayer): boolean => selected.has(layer.id) && !layer.locked);
}

function selectionBounds(layers: LayoutLayer[]): LayoutBounds | undefined {
  if (layers.length === 0) {
    return undefined;
  }
  let result = bounds(layers[0]);
  for (let index = 1; index < layers.length; index += 1) {
    const current = bounds(layers[index]);
    result = {
      left: Math.min(result.left, current.left),
      top: Math.min(result.top, current.top),
      right: Math.max(result.right, current.right),
      bottom: Math.max(result.bottom, current.bottom),
      centerX: 0,
      centerY: 0
    };
    result.centerX = (result.left + result.right) / 2;
    result.centerY = (result.top + result.bottom) / 2;
  }
  return result;
}

export function alignLayers(layers: LayoutLayer[], selectedIds: string[], alignment: LayerAlignment): LayerPositionUpdate[] {
  const selected = selectedEditableLayers(layers, selectedIds);
  const group = selectionBounds(selected);
  if (selected.length < 2 || group === undefined) {
    return [];
  }
  return selected.map((layer: LayoutLayer): LayerPositionUpdate => {
    const current = bounds(layer);
    let deltaX = 0;
    let deltaY = 0;
    if (alignment === 'left') deltaX = group.left - current.left;
    if (alignment === 'center-horizontal') deltaX = group.centerX - current.centerX;
    if (alignment === 'right') deltaX = group.right - current.right;
    if (alignment === 'top') deltaY = group.top - current.top;
    if (alignment === 'center-vertical') deltaY = group.centerY - current.centerY;
    if (alignment === 'bottom') deltaY = group.bottom - current.bottom;
    return { id: layer.id, x: layer.x + deltaX, y: layer.y + deltaY };
  });
}

export function distributeLayers(layers: LayoutLayer[], selectedIds: string[], direction: LayerDistribution): LayerPositionUpdate[] {
  const selected = selectedEditableLayers(layers, selectedIds);
  if (selected.length < 3) {
    return [];
  }
  const sorted = selected.slice().sort((left: LayoutLayer, right: LayoutLayer): number => {
    return direction === 'horizontal' ? bounds(left).centerX - bounds(right).centerX : bounds(left).centerY - bounds(right).centerY;
  });
  const first = bounds(sorted[0]);
  const last = bounds(sorted[sorted.length - 1]);
  const span = direction === 'horizontal' ? last.centerX - first.centerX : last.centerY - first.centerY;
  const step = span / (sorted.length - 1);
  return sorted.map((layer: LayoutLayer, index: number): LayerPositionUpdate => {
    const current = bounds(layer);
    if (direction === 'horizontal') {
      return { id: layer.id, x: layer.x + first.centerX + step * index - current.centerX, y: layer.y };
    }
    return { id: layer.id, x: layer.x, y: layer.y + first.centerY + step * index - current.centerY };
  });
}

function bestSnapDelta(movingAnchors: number[], targets: number[], threshold: number): number | undefined {
  let best: number | undefined = undefined;
  for (let anchorIndex = 0; anchorIndex < movingAnchors.length; anchorIndex += 1) {
    for (let targetIndex = 0; targetIndex < targets.length; targetIndex += 1) {
      const delta = targets[targetIndex] - movingAnchors[anchorIndex];
      if (Math.abs(delta) <= threshold && (best === undefined || Math.abs(delta) < Math.abs(best))) {
        best = delta;
      }
    }
  }
  return best;
}

export function moveLayersWithSnap(
  layers: LayoutLayer[],
  selectedIds: string[],
  deltaX: number,
  deltaY: number,
  canvasWidth: number,
  canvasHeight: number,
  threshold: number = 6
): SnappedLayerMove {
  const selected = selectedEditableLayers(layers, selectedIds);
  const selectedSet = new Set<string>(selected.map((layer: LayoutLayer): string => layer.id));
  const moved = selected.map((layer: LayoutLayer): LayoutLayer => ({
    ...layer,
    x: layer.x + deltaX,
    y: layer.y + deltaY
  }));
  const group = selectionBounds(moved);
  if (group === undefined) {
    return { updates: [], snappedX: false, snappedY: false };
  }
  const xTargets: number[] = [0, canvasWidth / 2, canvasWidth];
  const yTargets: number[] = [0, canvasHeight / 2, canvasHeight];
  for (let index = 0; index < layers.length; index += 1) {
    const layer = layers[index];
    if (selectedSet.has(layer.id) || !layer.visible) {
      continue;
    }
    const current = bounds(layer);
    xTargets.push(current.left, current.centerX, current.right);
    yTargets.push(current.top, current.centerY, current.bottom);
  }
  const snapX = bestSnapDelta([group.left, group.centerX, group.right], xTargets, Math.max(0, threshold));
  const snapY = bestSnapDelta([group.top, group.centerY, group.bottom], yTargets, Math.max(0, threshold));
  return {
    updates: moved.map((layer: LayoutLayer): LayerPositionUpdate => ({
      id: layer.id,
      x: layer.x + (snapX === undefined ? 0 : snapX),
      y: layer.y + (snapY === undefined ? 0 : snapY)
    })),
    snappedX: snapX !== undefined,
    snappedY: snapY !== undefined
  };
}
