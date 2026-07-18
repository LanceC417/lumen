// 远程配置用于在不发版的情况下控制功能开关和阈值，先从服务器拉取，未拉到时用本地兜底。
export interface FeatureFlags {
  enableAdvancedAdjustments: boolean;
  enableMaskTools: boolean;
  enableLocalExport: boolean;
  enableCloudSync: boolean;
  enableAiEngine: boolean;
  enableAiAgent: boolean;
}

export interface PlanLimits {
  freeMaxProjects: number;
  freeMaxLayers: number;
  freeMaxExportLongEdge: number;
}

export interface CommerceConfig {
  /** AppGallery Connect 商品未创建时保持空串，客户端隐藏购买入口并明确显示未配置。 */
  monthlyProductId: string;
  yearlyProductId: string;
}

export interface RemoteConfig {
  version: number;
  updatedAt: string;
  featureFlags: FeatureFlags;
  planLimits: PlanLimits;
  /** 兼容 V1 早期状态文件；服务升级后下一次配置写入会补全该字段。 */
  commerce?: CommerceConfig;
  watermarkText: string;
}

export interface RemoteConfigUpdateRequest {
  version?: number;
  featureFlags?: Partial<FeatureFlags>;
  planLimits?: Partial<PlanLimits>;
  commerce?: Partial<CommerceConfig>;
  watermarkText?: string;
}

export interface RemoteConfigResponse {
  version: number;
  updatedAt: string;
}
