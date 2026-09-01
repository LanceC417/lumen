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
      // 高频帧直接发布 PixelMap，不再承担 PNG 往返开销。1280px 与 MatePad Pro
      // 当前照片视区近似 1:1；连续触点先由 GPU 跟手，96ms 合帧窗可避免为马上过期的
      // 中间值启动无法中断的 Native 批处理。暂停或松手后只渲染最新真实参数。
      longestEdge: device === 'pad' ? 1280 : 1600,
      debounceMs: device === 'pad' ? 96 : 64,
      tileSize: 96
    };
  }
  return {
    // 2048px 覆盖 MatePad Pro 12.2 精调区的可见像素需求；原图导出仍由
    // export 策略保持完整尺寸，预览不会反向限制成片分辨率。
    longestEdge: device === 'pad' ? 2048 : 3072,
    debounceMs: device === 'pad' ? 64 : 48,
    tileSize: 128
  };
}
