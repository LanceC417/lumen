export interface AdjustmentPriorityRegion {
  x: number;
  y: number;
  width: number;
  height: number;
}

export interface AdjustmentTile {
  x: number;
  y: number;
  width: number;
  height: number;
  priority: number;
}

function clamp(value: number, minimum: number, maximum: number): number {
  return Math.max(minimum, Math.min(maximum, Number.isFinite(value) ? value : minimum));
}

function intersects(left: AdjustmentTile, right: AdjustmentPriorityRegion): boolean {
  return left.x < right.x + right.width && left.x + left.width > right.x &&
    left.y < right.y + right.height && left.y + left.height > right.y;
}

/**
 * 构建确定性的分块执行计划。可视区域相交块优先，其余块按到视口中心的距离排序；
 * 所有块仍恰好覆盖整帧一次，因此只改变首屏完成顺序，不改变最终像素。
 */
export function createAdjustmentTilePlan(width: number, height: number, tileSize: number = 128,
  priorityRegion?: AdjustmentPriorityRegion): AdjustmentTile[] {
  if (!Number.isInteger(width) || !Number.isInteger(height) || width < 1 || height < 1) return [];
  const size = Number.isInteger(tileSize) ? Math.max(32, Math.min(512, tileSize)) : 128;
  const region = priorityRegion === undefined ? {
    x: 0, y: 0, width, height
  } : {
    x: clamp(priorityRegion.x, 0, width),
    y: clamp(priorityRegion.y, 0, height),
    width: clamp(priorityRegion.width, 1, width),
    height: clamp(priorityRegion.height, 1, height)
  };
  const centerX = region.x + region.width / 2;
  const centerY = region.y + region.height / 2;
  const tiles: AdjustmentTile[] = [];
  for (let y = 0; y < height; y += size) {
    for (let x = 0; x < width; x += size) {
      const tile: AdjustmentTile = {
        x,
        y,
        width: Math.min(size, width - x),
        height: Math.min(size, height - y),
        priority: 0
      };
      const dx = x + tile.width / 2 - centerX;
      const dy = y + tile.height / 2 - centerY;
      tile.priority = (intersects(tile, region) ? 0 : width * width + height * height) + dx * dx + dy * dy;
      tiles.push(tile);
    }
  }
  tiles.sort((left: AdjustmentTile, right: AdjustmentTile): number => {
    if (left.priority !== right.priority) return left.priority - right.priority;
    if (left.y !== right.y) return left.y - right.y;
    return left.x - right.x;
  });
  return tiles;
}

/** 把归一化视口中心转换为一块优先处理区域。 */
export function normalizedPriorityRegion(width: number, height: number,
  centerX: number, centerY: number, coverage: number = 0.55): AdjustmentPriorityRegion {
  const safeCoverage = clamp(coverage, 0.2, 1);
  const regionWidth = Math.max(1, Math.round(width * safeCoverage));
  const regionHeight = Math.max(1, Math.round(height * safeCoverage));
  const centerPixelX = clamp(centerX, 0, 1) * width;
  const centerPixelY = clamp(centerY, 0, 1) * height;
  return {
    x: clamp(centerPixelX - regionWidth / 2, 0, Math.max(0, width - regionWidth)),
    y: clamp(centerPixelY - regionHeight / 2, 0, Math.max(0, height - regionHeight)),
    width: regionWidth,
    height: regionHeight
  };
}
