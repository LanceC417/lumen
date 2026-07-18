/**
 * 全景配方编辑的纯状态规则。
 *
 * 本文件不依赖 ArkUI、文件系统或工作流执行服务，因此可以在 Node.js 中直接测试。
 * 页面层只负责把触摸坐标和响应式状态传进来，不再自行维护控制点算法。
 */

export type PanoramaRecipeCoordinateField = 'referenceX' | 'referenceY' | 'currentX' | 'currentY';

export interface PanoramaRecipeAsset {
  assetId: string;
  displayName: string;
  localUri?: string;
}

export interface PanoramaRecipeControlPoint {
  controlPointId: string;
  referenceAssetId: string;
  currentAssetId: string;
  referenceX: number;
  referenceY: number;
  currentX: number;
  currentY: number;
}

export interface PanoramaRecipeControlState {
  points: PanoramaRecipeControlPoint[];
  selectedIndex: number;
}

function clamp(value: number, minimum: number, maximum: number): number {
  return Math.max(minimum, Math.min(maximum, value));
}

function copyPoint(point: PanoramaRecipeControlPoint): PanoramaRecipeControlPoint {
  return {
    controlPointId: point.controlPointId,
    referenceAssetId: point.referenceAssetId,
    currentAssetId: point.currentAssetId,
    referenceX: point.referenceX,
    referenceY: point.referenceY,
    currentX: point.currentX,
    currentY: point.currentY
  };
}

/** 根据素材 ID 获取面向用户的名称，缺失素材统一回退为“原素材”。 */
export function panoramaRecipeAssetName(assets: PanoramaRecipeAsset[], assetId: string): string {
  for (let index = 0; index < assets.length; index += 1) {
    if (assets[index].assetId === assetId) return assets[index].displayName;
  }
  return '原素材';
}

/** 返回当前游标对应的相邻图对；全景手工控制点只连接相邻素材。 */
export function panoramaRecipePairIds(includedIds: string[], cursor: number): string[] {
  if (includedIds.length < 2) return [];
  const safeCursor = clamp(cursor, 0, includedIds.length - 2);
  return [includedIds[safeCursor], includedIds[safeCursor + 1]];
}

export function panoramaRecipePairLabel(assets: PanoramaRecipeAsset[], includedIds: string[], cursor: number): string {
  const ids = panoramaRecipePairIds(includedIds, cursor);
  if (ids.length < 2) return '先保留至少两张素材';
  return `${panoramaRecipeAssetName(assets, ids[0])} ↔ ${panoramaRecipeAssetName(assets, ids[1])}`;
}

export function movePanoramaRecipePairCursor(includedCount: number, cursor: number, direction: number): number {
  const pairCount = Math.max(0, includedCount - 1);
  return pairCount === 0 ? 0 : clamp(cursor + direction, 0, pairCount - 1);
}

/** 创建控制点时上下交错默认位置，避免多个新点完全重叠而难以选中。 */
export function addPanoramaRecipeControlPoint(points: PanoramaRecipeControlPoint[], pairIds: string[],
  controlPointId: string): PanoramaRecipeControlState | undefined {
  if (pairIds.length < 2) return undefined;
  let pairPointCount = 0;
  for (let index = 0; index < points.length; index += 1) {
    if (points[index].referenceAssetId === pairIds[0] && points[index].currentAssetId === pairIds[1]) {
      pairPointCount += 1;
    }
  }
  const lowerPoint = pairPointCount % 2 === 1;
  const next = points.map(copyPoint);
  next.push({
    controlPointId,
    referenceAssetId: pairIds[0],
    currentAssetId: pairIds[1],
    referenceX: 0.72,
    referenceY: lowerPoint ? 0.68 : 0.32,
    currentX: 0.28,
    currentY: lowerPoint ? 0.68 : 0.32
  });
  return { points: next, selectedIndex: next.length - 1 };
}

export function selectedPanoramaRecipeControlPoint(points: PanoramaRecipeControlPoint[], selectedIndex: number):
  PanoramaRecipeControlPoint | undefined {
  return selectedIndex < 0 || selectedIndex >= points.length ? undefined : points[selectedIndex];
}

export function selectPanoramaRecipeControlPoint(pointsLength: number, selectedIndex: number,
  direction: number): number {
  return pointsLength === 0 ? -1 : clamp(selectedIndex + direction, 0, pointsLength - 1);
}

/** 更新后返回新数组，保证 ArkUI 能可靠观察到控制点变化。 */
export function updatePanoramaRecipeControlPoint(points: PanoramaRecipeControlPoint[], selectedIndex: number,
  field: PanoramaRecipeCoordinateField, value: number): PanoramaRecipeControlPoint[] {
  if (selectedIndex < 0 || selectedIndex >= points.length) return points;
  const next = points.map(copyPoint);
  next[selectedIndex][field] = clamp(value, 0, 1);
  return next;
}

export function panoramaRecipeAssetUri(assets: PanoramaRecipeAsset[], point: PanoramaRecipeControlPoint | undefined,
  reference: boolean): string {
  if (point === undefined) return '';
  const assetId = reference ? point.referenceAssetId : point.currentAssetId;
  for (let index = 0; index < assets.length; index += 1) {
    if (assets[index].assetId === assetId) return assets[index].localUri ?? '';
  }
  return '';
}

export function panoramaRecipeMarkerPosition(normalizedValue: number, previewSize: number,
  markerSize: number): number {
  return clamp(normalizedValue * previewSize - markerSize / 2, 0, previewSize - markerSize);
}

export function panoramaRecipeCoordinate(point: PanoramaRecipeControlPoint | undefined,
  field: PanoramaRecipeCoordinateField): number {
  return point === undefined ? 0 : point[field];
}

export function removePanoramaRecipeControlPoint(points: PanoramaRecipeControlPoint[], selectedIndex: number):
  PanoramaRecipeControlState {
  if (selectedIndex < 0 || selectedIndex >= points.length) {
    return { points, selectedIndex };
  }
  const next: PanoramaRecipeControlPoint[] = [];
  for (let index = 0; index < points.length; index += 1) {
    if (index !== selectedIndex) next.push(copyPoint(points[index]));
  }
  return { points: next, selectedIndex: Math.min(selectedIndex, next.length - 1) };
}
