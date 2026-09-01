export type LayerMaskGradientMode = 'linear' | 'radial';
export type LayerMaskGradientCombineMode = 'replace' | 'union' | 'intersection' | 'subtract';

/**
 * 渐变蒙版 PNG 的可编辑源参数。坐标按图像归一化保存，视口缩放和项目重开不会改变手柄几何。
 * 非 replace 组合必须保留不可变的原始基线蒙版，否则再次编辑会把结果递归叠加到自身。
 */
export interface LayerMaskGradientEdit {
  mode: LayerMaskGradientMode;
  startX: number;
  startY: number;
  endX: number;
  endY: number;
  hardness: number;
  combineMode: LayerMaskGradientCombineMode;
  baseMaskUri?: string;
}

export function copyLayerMaskGradientEdit(
  value?: LayerMaskGradientEdit
): LayerMaskGradientEdit | undefined {
  if (value === undefined) return undefined;
  const coordinates: number[] = [value.startX, value.startY, value.endX, value.endY, value.hardness];
  for (let index = 0; index < coordinates.length; index += 1) {
    if (!Number.isFinite(coordinates[index]) || coordinates[index] < 0 || coordinates[index] > 1) {
      throw new Error('渐变蒙版可编辑参数必须位于 0 到 1');
    }
  }
  if (value.mode !== 'linear' && value.mode !== 'radial') throw new Error('渐变蒙版类型无效');
  if (value.combineMode !== 'replace' && value.combineMode !== 'union' &&
    value.combineMode !== 'intersection' && value.combineMode !== 'subtract') {
    throw new Error('渐变蒙版组合方式无效');
  }
  const baseMaskUri = value.baseMaskUri === undefined ? '' : value.baseMaskUri.trim();
  if (value.combineMode === 'replace' && baseMaskUri !== '') throw new Error('替换渐变不能保存组合基线');
  if (value.combineMode !== 'replace' && baseMaskUri === '') throw new Error('组合渐变缺少原始蒙版基线');
  return {
    mode: value.mode, startX: value.startX, startY: value.startY, endX: value.endX, endY: value.endY,
    hardness: value.hardness, combineMode: value.combineMode,
    baseMaskUri: value.combineMode === 'replace' ? undefined : baseMaskUri
  };
}
