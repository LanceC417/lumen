import {
  canAddLayer,
  canBatchExport,
  canCreateProject,
  canExport,
  canRunFullWorkflow,
  canUseAdvancedAdjustments,
  canUseMaskTools,
  ExportGateInput,
  FeatureGateDecision,
  RemoteAccessSnapshot
} from './RemoteAccessMath';

/** Single UI-facing boundary for all server-managed feature decisions. */
export class FeatureGateService {
  static createProject(snapshot: RemoteAccessSnapshot, projectCount: number): FeatureGateDecision {
    return canCreateProject(snapshot, projectCount);
  }

  static addLayer(snapshot: RemoteAccessSnapshot, layerCount: number): FeatureGateDecision {
    return canAddLayer(snapshot, layerCount);
  }

  static advancedAdjustments(snapshot: RemoteAccessSnapshot): FeatureGateDecision {
    return canUseAdvancedAdjustments(snapshot);
  }

  static maskTools(snapshot: RemoteAccessSnapshot): FeatureGateDecision {
    return canUseMaskTools(snapshot);
  }

  static fullWorkflow(snapshot: RemoteAccessSnapshot): FeatureGateDecision {
    return canRunFullWorkflow(snapshot);
  }

  static exportCanvas(snapshot: RemoteAccessSnapshot, input: ExportGateInput): FeatureGateDecision {
    return canExport(snapshot, input);
  }

  static batchExport(snapshot: RemoteAccessSnapshot): FeatureGateDecision {
    return canBatchExport(snapshot);
  }
}
