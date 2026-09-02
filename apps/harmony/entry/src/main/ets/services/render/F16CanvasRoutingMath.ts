import { resolveDocumentColorPipeline } from '../../models/DocumentColorPipeline.ts';
import type { DocumentColorPipeline } from '../../models/DocumentColorPipeline.ts';
import { F16_CANVAS_TILE_EXECUTOR_VERSION } from './F16CanvasTileExecutorMath.ts';

export type CanvasRendererRoute = 'LEGACY_SRGB_UNORM8' | 'F16_TILE_PIPELINE_NOT_YET_PUBLISHABLE';

export interface CanvasRendererPlan {
  route: CanvasRendererRoute;
  reason: string;
}

/**
 * 预览与导出共用的工作域路由。B4 已冻结纯 tile 执行核心，但仍缺少平台局部读取/
 * sink/缓存编排，因此 F16 合同必须
 * 明确拒绝，不能静默落回旧 RGBA8 渲染器并把错误像素冒充为 Rec.2020/F16 结果。
 */
export function resolveCanvasRendererPlan(value?: DocumentColorPipeline): CanvasRendererPlan {
  const pipeline = resolveDocumentColorPipeline(value);
  if (pipeline.mode === 'LEGACY_SRGB_UNORM8') {
    return { route: 'LEGACY_SRGB_UNORM8', reason: '' };
  }
  if (pipeline.version < 2 || pipeline.inputReference === undefined) {
    return {
      route: 'F16_TILE_PIPELINE_NOT_YET_PUBLISHABLE',
      reason: 'F16 项目缺少 display-referred / scene-referred 来源证据'
    };
  }
  return {
    route: 'F16_TILE_PIPELINE_NOT_YET_PUBLISHABLE',
    reason: `F16 分块执行核心 ${F16_CANVAS_TILE_EXECUTOR_VERSION} 已冻结，` +
      '平台局部读取、缓存编排与输出 sink 尚未完成生产发布接线'
  };
}
