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
      // 光学草稿使用真实 Brown-Conrady 重采样，不再用缩放/位移伪装畸变。
      // Pad 上把最长边控制在 960px，高质量插值仍足够判断线条，同时把触点到草稿的
      // 像素数降为 2048px 精确帧的约四分之一。
      longestEdge: device === 'pad' ? 960 : 1280,
      debounceMs: device === 'pad' ? 40 : 32,
      tileSize: 96
    };
  }
  return {
    longestEdge: device === 'pad' ? 2048 : 3200,
    debounceMs: device === 'pad' ? 80 : 64,
    tileSize: 128
  };
}
