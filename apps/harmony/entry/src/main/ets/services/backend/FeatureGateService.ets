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
import { WorkflowAvailabilityService } from '../workflow/WorkflowAvailabilityService';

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

  /** 发布可用性先于权益；只有编译期调试验证可绕过权益，不可由 Pro 解锁未发布工作流。 */
  static landscapeWorkflow(snapshot: RemoteAccessSnapshot, kind?: string): FeatureGateDecision {
    const availability = WorkflowAvailabilityService.entry(kind);
    if (!availability.canStart) {
      return { allowed: false, managed: false, reason: availability.reason };
    }
    if (availability.localValidationEnabled) {
      return { allowed: true, managed: false, reason: availability.reason };
    }
    // 将来发布证据开放能力后仍执行原有 Pro 策略，发布就绪本身不授予付费权益。
    return canRunFullWorkflow(snapshot);
  }

  static exportCanvas(snapshot: RemoteAccessSnapshot, input: ExportGateInput): FeatureGateDecision {
    return canExport(snapshot, input);
  }

  static batchExport(snapshot: RemoteAccessSnapshot): FeatureGateDecision {
    return canBatchExport(snapshot);
  }
}
