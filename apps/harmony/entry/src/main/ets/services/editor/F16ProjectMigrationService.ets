import { EditorLayer, EditorSession, LayerAdjustments } from '../../models/EditorSession';
import { DocumentColorInputReference } from '../../models/DocumentColorPipeline';
import {
  M4ColorMigrationAssessment,
  M4ColorMigrationPlan,
  M4MigrationLayerEvidence,
  assessM4ColorMigration,
  planM4ColorMigration
} from '../../models/DocumentColorMigrationMath';
import { AdjustmentPipelineService } from '../render/AdjustmentPipelineService';
import { normalizePhotographicMasterCurve } from '../render/PhotographicCurveMath';
import { EditorSessionService } from './EditorSessionService';
import {
  buildLayerHierarchy,
  collectEffectivelyVisibleLayerIndexes
} from './LayerStructureMath';

export interface F16ProjectMigrationResult {
  session: EditorSession;
  plan: M4ColorMigrationPlan;
}

/** 显式整项目迁移；调用方只在展示披露并取得确认后传 appearanceAccepted=true。 */
export class F16ProjectMigrationService {
  static assess(session: EditorSession, inputReference: DocumentColorInputReference):
    M4ColorMigrationAssessment {
    return assessM4ColorMigration({
      currentPipeline: session.document.colorPipeline,
      inputReference,
      layers: F16ProjectMigrationService.layerEvidence(session)
    });
  }

  static migrate(session: EditorSession, inputReference: DocumentColorInputReference,
    appearanceAccepted: boolean): F16ProjectMigrationResult {
    const evidence = F16ProjectMigrationService.layerEvidence(session);
    const plan = planM4ColorMigration({
      currentPipeline: session.document.colorPipeline,
      inputReference,
      appearanceAccepted,
      layers: evidence
    });
    let next = EditorSessionService.cloneSession(session);
    for (let index = 0; index < plan.recipeLayerIds.length; index += 1) {
      const layerId = plan.recipeLayerIds[index];
      const adjustments = EditorSessionService.getLayerAdjustments(next, layerId);
      next = EditorSessionService.setLayerAdjustments(
        next, layerId, F16ProjectMigrationService.upgradeAdjustments(adjustments)
      );
    }
    next.document.colorPipeline = plan.targetPipeline;
    next.dirty = plan.changesAppearance ? true : session.dirty;
    return { session: next, plan };
  }

  private static layerEvidence(session: EditorSession): M4MigrationLayerEvidence[] {
    const hierarchy = buildLayerHierarchy(session.document.layers);
    if (!hierarchy.valid) throw new Error(`M4 项目图层结构无效：${hierarchy.errorMessage}`);
    const visibleIndexes = collectEffectivelyVisibleLayerIndexes(session.document.layers, hierarchy);
    const visibleIds = new Set<string>();
    for (let index = 0; index < visibleIndexes.length; index += 1) {
      visibleIds.add(session.document.layers[visibleIndexes[index]].id);
    }
    const result: M4MigrationLayerEvidence[] = [];
    for (let index = 0; index < session.document.layers.length; index += 1) {
      const layer = session.document.layers[index];
      const adjustments = AdjustmentPipelineService.fromLayer(layer);
      result.push({
        id: layer.id, type: layer.type, effectivelyVisible: visibleIds.has(layer.id),
        hasPixelAsset: layer.assetUri.trim() !== '',
        toneModelVersion: adjustments.toneModelVersion ?? 1,
        spatialModelVersion: adjustments.spatialModelVersion ?? 1,
        hslModelVersion: adjustments.hslModelVersion ?? 1,
        sceneLinearVerified: F16ProjectMigrationService.sceneLinearVerified(layer)
      });
    }
    return result;
  }

  private static sceneLinearVerified(layer: EditorLayer): boolean {
    return layer.type === 'RAW 显影' && layer.rawWorkingPrecision === 'RGBA_F16' &&
      layer.rawWorkingPrimaries === 'REC2020_D65' && layer.rawWorkingTransfer === 'SCENE_LINEAR' &&
      layer.rawWorkingProfileVerified === true;
  }

  private static upgradeAdjustments(source: LayerAdjustments): LayerAdjustments {
    const upgraded = AdjustmentPipelineService.normalizeAdjustments(source);
    if (upgraded.toneModelVersion !== 2) {
      upgraded.toneCurve = normalizePhotographicMasterCurve(upgraded.toneCurve);
    }
    upgraded.toneModelVersion = 2;
    upgraded.spatialModelVersion = 2;
    upgraded.hslModelVersion = 2;
    return AdjustmentPipelineService.normalizeAdjustments(upgraded);
  }
}
