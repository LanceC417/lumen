// 远程配置用于在不发版的情况下控制功能开关和阈值，先从服务器拉取，未拉到时用本地兜底。
export interface FeatureFlags {
  enableAdvancedAdjustments: boolean;
  enableMaskTools: boolean;
  enableLocalExport: boolean;
  enableCloudSyncPlaceholder: boolean;
  enableAiEnginePlaceholder: boolean;
  enableAiAgentPlaceholder: boolean;
}

export interface PlanLimits {
  freeMaxProjects: number;
  freeMaxLayers: number;
  freeMaxExportLongEdge: number;
}

export interface RemoteConfig {
  version: number;
  updatedAt: string;
  featureFlags: FeatureFlags;
  planLimits: PlanLimits;
  watermarkText: string;
}

export interface RemoteConfigUpdateRequest {
  version?: number;
  featureFlags?: Partial<FeatureFlags>;
  planLimits?: Partial<PlanLimits>;
  watermarkText?: string;
}

export interface RemoteConfigResponse {
  version: number;
  updatedAt: string;
}
