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
      // 480px 在 2.8K Pad 上会显著发虚。交互帧提升至 768px，仍只有 2048px
      // 精确帧约 14% 的像素数；配合 latest-only 合并，在清晰触屏反馈和能耗之间取平衡。
      longestEdge: device === 'pad' ? 768 : 960,
      debounceMs: device === 'pad' ? 18 : 16,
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
