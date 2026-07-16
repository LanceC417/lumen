export interface ClippingLayerShape {
  id: string;
  type: string;
  visible: boolean;
  parentGroupId?: string;
}

function sameParent(left?: string, right?: string): boolean {
  return (left === undefined ? '' : left) === (right === undefined ? '' : right);
}

export function findVisibleClippingBaseIndex(layers: ClippingLayerShape[], targetIndex: number): number {
  if (targetIndex <= 0 || targetIndex >= layers.length) {
    return -1;
  }
  const target = layers[targetIndex];
  for (let index = targetIndex - 1; index >= 0; index -= 1) {
    const candidate = layers[index];
    if (!sameParent(candidate.parentGroupId, target.parentGroupId)) {
      continue;
    }
    return candidate.visible ? index : -1;
  }
  return -1;
}

export function resolveClippedSourceAlpha(sourceAlpha: number, baseAlpha: number, opacity: number): number {
  const source = Math.max(0, Math.min(255, sourceAlpha));
  const base = Math.max(0, Math.min(255, baseAlpha));
  const layerOpacity = Math.max(0, Math.min(1, opacity));
  return source * base / 255 * layerOpacity;
}
