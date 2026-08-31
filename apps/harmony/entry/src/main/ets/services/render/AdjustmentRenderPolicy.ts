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
      // 480px 草稿只服务拖动反馈，像素量约为旧 960px 策略的四分之一；松手后会立即
      // 用同一算法生成 1440px 精确帧，因此不会牺牲最终预览与导出质量。
      longestEdge: device === 'pad' ? 480 : 720,
      debounceMs: device === 'pad' ? 24 : 20,
      tileSize: 96
    };
  }
  return {
    // Pad 可见画布小于 1440px；更高分辨率只增加等待，原图导出仍由 export 策略保持尺寸。
    longestEdge: device === 'pad' ? 1440 : 2560,
    debounceMs: device === 'pad' ? 80 : 64,
    tileSize: 128
  };
}
