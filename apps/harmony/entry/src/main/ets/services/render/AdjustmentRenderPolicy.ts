export type AdjustmentRenderDevice = 'pc' | 'pad' | 'unknown';
export type AdjustmentRenderIntent = 'interactive' | 'settled' | 'histogram' | 'export';

export interface AdjustmentRenderProfile {
  /** 0 表示保持原始输出尺寸，由导出器决定最终画布。 */
  longestEdge: number;
  debounceMs: number;
  tileSize: number;
}

/**
 * 预览、直方图和导出共享同一像素引擎，只允许调度策略不同。
 * 把分辨率、合帧窗口和 Tile 尺寸集中在这里，避免三个调用方逐渐形成三套参数语义。
 */
export function resolveAdjustmentRenderProfile(device: AdjustmentRenderDevice,
  intent: AdjustmentRenderIntent): AdjustmentRenderProfile {
  if (intent === 'export') return { longestEdge: 0, debounceMs: 0, tileSize: 256 };
  if (intent === 'histogram') return { longestEdge: 256, debounceMs: 100, tileSize: 64 };
  if (intent === 'interactive') {
    return {
      longestEdge: device === 'pad' ? 1280 : 1600,
      debounceMs: device === 'pad' ? 90 : 72,
      tileSize: 128
    };
  }
  return {
    longestEdge: device === 'pad' ? 2048 : 3200,
    debounceMs: device === 'pad' ? 80 : 64,
    tileSize: 128
  };
}
