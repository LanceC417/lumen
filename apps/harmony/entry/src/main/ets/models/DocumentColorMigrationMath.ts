import {
  copyDocumentColorPipeline,
  isValidDocumentColorPipeline,
  LINEAR_REC2020_F16_DISPLAY_PIPELINE,
  LINEAR_REC2020_F16_SCENE_PIPELINE
} from './DocumentColorPipeline.ts';
import type {
  DocumentColorInputReference,
  DocumentColorPipeline
} from './DocumentColorPipeline.ts';

export const M4_COLOR_MIGRATION_VERSION: string = 'M4_EXPLICIT_PROJECT_MIGRATION_V1';
export const M4_NEW_PROJECT_F16_DEFAULT_ENABLED: boolean = false;

export interface M4MigrationLayerEvidence {
  id: string;
  type: string;
  effectivelyVisible: boolean;
  hasPixelAsset: boolean;
  toneModelVersion: number;
  spatialModelVersion: number;
  hslModelVersion: number;
  sceneLinearVerified: boolean;
}

export interface M4ColorMigrationRequest {
  currentPipeline?: DocumentColorPipeline;
  inputReference: DocumentColorInputReference;
  appearanceAccepted: boolean;
  layers: M4MigrationLayerEvidence[];
}

export interface M4ColorMigrationAssessmentRequest {
  currentPipeline?: DocumentColorPipeline;
  inputReference: DocumentColorInputReference;
  layers: M4MigrationLayerEvidence[];
}

export interface M4ColorMigrationPlan {
  version: string;
  targetPipeline: DocumentColorPipeline;
  recipeLayerIds: string[];
  changesAppearance: boolean;
  disclosures: string[];
}

export interface M4ColorMigrationAssessment {
  available: boolean;
  blocker: string;
  recipeLayerCount: number;
  changesAppearance: boolean;
  disclosures: string[];
}

const APPEARANCE_DISCLOSURES: string[] = [
  '光线、HSL、空间细节与曲线统一迁移到 v2，旧参数值保留但画面可能变化',
  'Orton 柔光与高光扩散改在线性光域相加，并由输出肩部统一滚降',
  '创意混合模式通过显式 encoded-sRGB 适配器执行，超白和负分量不再逐通道硬裁',
  '项目切换为 scene-linear Rec.2020 / F16；撤销可恢复迁移前的完整项目合同'
];

export function m4AppearanceDisclosures(): string[] {
  return APPEARANCE_DISCLOSURES.slice();
}

/** UI 的只读能力探测与正式迁移共用同一个计划器，避免按钮状态和提交判据漂移。 */
export function assessM4ColorMigration(request: M4ColorMigrationAssessmentRequest):
  M4ColorMigrationAssessment {
  try {
    const plan = planM4ColorMigration({ ...request, appearanceAccepted: true });
    return {
      available: true, blocker: '', recipeLayerCount: plan.recipeLayerIds.length,
      changesAppearance: plan.changesAppearance, disclosures: plan.disclosures.slice()
    };
  } catch (error) {
    return {
      available: false, blocker: (error as Error).message, recipeLayerCount: 0,
      changesAppearance: false, disclosures: m4AppearanceDisclosures()
    };
  }
}

/** M4 只生成一次整项目迁移计划；没有明确外观确认时绝不返回可写入合同。 */
export function planM4ColorMigration(request: M4ColorMigrationRequest): M4ColorMigrationPlan {
  if (!isValidDocumentColorPipeline(request.currentPipeline)) throw new Error('迁移前项目工作域合同无效');
  if (request.inputReference !== 'DISPLAY_REFERRED' && request.inputReference !== 'SCENE_REFERRED') {
    throw new Error('M4 迁移必须明确选择 display-referred 或 scene-referred');
  }
  assertLayerEvidence(request.layers);
  const target = request.inputReference === 'SCENE_REFERRED'
    ? LINEAR_REC2020_F16_SCENE_PIPELINE : LINEAR_REC2020_F16_DISPLAY_PIPELINE;
  const recipeLayerIds: string[] = [];
  let hasPixels = false;
  for (let index = 0; index < request.layers.length; index += 1) {
    const layer = request.layers[index];
    // 未显影 RAW 不是 ImageKit 可读取的工作栅格；当前可见时两种迁移都必须拒绝。
    // scene-referred 又是文档级合同，所以下方 hasPixelAsset 检查还会覆盖隐藏像素层，
    // 防止一次显隐操作让同一份缓存中的像素被按另一种光度语义解释。
    if (layer.effectivelyVisible && layer.type === 'RAW') {
      throw new Error('尚未显影的 RAW 图层不能进入 F16 项目迁移');
    }
    if (layer.hasPixelAsset) {
      hasPixels = true;
      if (request.inputReference === 'SCENE_REFERRED' && !layer.sceneLinearVerified) {
        throw new Error(`图层“${layer.id}”没有可信 scene-linear 证据`);
      }
    }
    if (layer.type === '图层组' || layer.type === '背景' || layer.type === 'RAW') continue;
    if (layer.toneModelVersion !== 2 || layer.spatialModelVersion !== 2 ||
      layer.hslModelVersion !== 2) recipeLayerIds.push(layer.id);
  }
  if (!hasPixels && request.inputReference === 'SCENE_REFERRED') {
    throw new Error('scene-referred 迁移至少需要一个已验证的像素图层');
  }
  const current = request.currentPipeline;
  const pipelineChanges = current === undefined || current.version !== target.version ||
    current.mode !== target.mode || current.primaries !== target.primaries ||
    current.transfer !== target.transfer || current.sampleType !== target.sampleType ||
    current.alphaType !== target.alphaType || current.inputReference !== target.inputReference;
  const changesAppearance = pipelineChanges || recipeLayerIds.length > 0;
  if (changesAppearance && request.appearanceAccepted !== true) {
    throw new Error('M4 项目迁移需要用户明确确认可能的外观变化');
  }
  return {
    version: M4_COLOR_MIGRATION_VERSION,
    targetPipeline: copyDocumentColorPipeline(target),
    recipeLayerIds,
    changesAppearance,
    disclosures: APPEARANCE_DISCLOSURES.slice()
  };
}

function assertLayerEvidence(layers: M4MigrationLayerEvidence[]): void {
  const ids = new Set<string>();
  for (let index = 0; index < layers.length; index += 1) {
    const layer = layers[index];
    if (layer.id.trim() === '' || ids.has(layer.id) || !Number.isInteger(layer.toneModelVersion) ||
      !Number.isInteger(layer.spatialModelVersion) || !Number.isInteger(layer.hslModelVersion)) {
      throw new Error('M4 图层迁移证据无效或重复');
    }
    ids.add(layer.id);
  }
}
