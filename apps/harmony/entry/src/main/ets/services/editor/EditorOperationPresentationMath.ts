/**
 * 编辑器长任务的统一展示文案。
 *
 * 服务层上报稳定的英文阶段键，页面和弹窗只显示这里映射后的中文，避免同一阶段在
 * 选区笔刷、局部修复和来源帧笔刷中出现不同说法。
 */

export function formatEditorFileSize(bytes: number): string {
  return bytes < 1024 * 1024 ? `${(bytes / 1024).toFixed(1)} KB` : `${(bytes / 1024 / 1024).toFixed(1)} MB`;
}

export function pixelBrushPhaseLabel(phase: string): string {
  if (phase === 'opening' || phase === 'decoding') return '读取图层';
  if (phase === 'selection') return '计算选区';
  if (phase === 'painting') return '合成笔触';
  if (phase === 'encoding') return '保存像素';
  if (phase === 'verifying') return '校验结果';
  if (phase === 'committing') return '提交图层';
  return phase === 'complete' ? '完成' : '处理中';
}

export function localRepairPhaseLabel(phase: string, cloneMode: boolean): string {
  if (phase === 'opening') return '打开图像';
  if (phase === 'decoding') return '解码像素';
  if (phase === 'repairing') return cloneMode ? '克隆像素' : '融合修复';
  if (phase === 'encoding') return '生成结果';
  if (phase === 'verifying') return '校验结果';
  if (phase === 'committing') return '写入项目';
  return phase === 'complete' ? '完成' : '处理中';
}

export function sourceFrameBrushPhaseLabel(phase: string): string {
  if (phase === 'opening' || phase === 'decoding') return '读取结果与来源帧';
  if (phase === 'selection') return '计算活动选区';
  if (phase === 'painting') return '混入来源像素';
  if (phase === 'encoding') return '生成暂存结果';
  if (phase === 'verifying') return '全量校验 PNG';
  if (phase === 'committing') return '原子写入暂存';
  return phase === 'complete' ? '完成' : '处理中';
}
