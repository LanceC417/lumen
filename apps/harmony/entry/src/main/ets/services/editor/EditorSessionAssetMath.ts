export function isLocalRasterAssetUri(assetUri: string): boolean {
  const normalized = assetUri.trim();
  if (normalized === '') {
    return false;
  }
  const lower = normalized.toLowerCase();
  return !lower.startsWith('http://') && !lower.startsWith('https://');
}

/**
 * 像素编辑只能替换已经落盘的本地栅格引用。RAW 原片必须先显影；RAW 显影图层的
 * type 为“RAW 显影”，因此仍可替换其派生 PNG，同时保留原片引用与显影配方。
 */
export function canReplaceLayerRasterAsset(
  layerType: string,
  locked: boolean,
  currentAssetUri: string,
  nextAssetUri: string
): boolean {
  if (!canEditLayerRasterAsset(layerType, locked, currentAssetUri) || !isLocalRasterAssetUri(nextAssetUri)) {
    return false;
  }
  return currentAssetUri.trim() !== nextAssetUri.trim();
}

export function canEditLayerRasterAsset(layerType: string, locked: boolean, currentAssetUri: string): boolean {
  return !locked && layerType !== 'RAW' && layerType !== '图层组' && layerType !== '调整图层' &&
    isLocalRasterAssetUri(currentAssetUri);
}
