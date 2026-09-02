import { resolveDocumentColorPipeline } from '../../models/DocumentColorPipeline.ts';
import type { DocumentColorPipeline } from '../../models/DocumentColorPipeline.ts';
import { F16_CANVAS_PRODUCTION_ORCHESTRATOR_VERSION } from './F16CanvasProductionMath.ts';

export type CanvasRendererRoute = 'LEGACY_SRGB_UNORM8' | 'F16_INPUT_EVIDENCE_REQUIRED' |
  'F16_TILE_PIPELINE_CAPABILITY_CHECK';

export interface CanvasRendererPlan {
  route: CanvasRendererRoute;
  reason: string;
}

/**
 * 预览与导出共用的工作域路由。v2 进入 B5 生产能力检查；不在能力切片内的文档
 * 仍整帧失败，不能静默落回旧 RGBA8 渲染器。
 */
export function resolveCanvasRendererPlan(value?: DocumentColorPipeline): CanvasRendererPlan {
  const pipeline = resolveDocumentColorPipeline(value);
  if (pipeline.mode === 'LEGACY_SRGB_UNORM8') {
    return { route: 'LEGACY_SRGB_UNORM8', reason: '' };
  }
  if (pipeline.version < 2 || pipeline.inputReference === undefined) {
    return {
      route: 'F16_INPUT_EVIDENCE_REQUIRED',
      reason: 'F16 项目缺少 display-referred / scene-referred 来源证据'
    };
  }
  return {
    route: 'F16_TILE_PIPELINE_CAPABILITY_CHECK',
    reason: `进入 ${F16_CANVAS_PRODUCTION_ORCHESTRATOR_VERSION} 完整能力检查`
  };
}
