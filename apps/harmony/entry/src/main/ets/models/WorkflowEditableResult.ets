import {
  LandscapeWorkflowKind,
  WorkflowExecutionPlan,
  WorkflowParameters
} from './LandscapeWorkflow';

/**
 * 项目图层内嵌的工作流结果快照。
 *
 * 任务、素材集和作业仍是执行事实的唯一来源；这里保存一份完成时不可变快照，
 * 让项目即使在应用重启后也能解释结果来源、列出辅助产物并重新打开原配方。
 * 快照本身不会把不存在的“来源刷”或可修改算法状态伪装成已实现能力。
 */
export const LUMEN_WORKFLOW_EDITABLE_RESULT_SCHEMA_VERSION: number = 1;

export type WorkflowResultArtifactPurpose = 'result' | 'diagnostic' | 'computational' | 'delivery';

export interface WorkflowResultArtifactSnapshot {
  artifactId: string;
  role: string;
  uri: string;
  mimeType: string;
  sizeBytes: number;
  purpose: WorkflowResultArtifactPurpose;
  defaultVisible: boolean;
  createdAt: string;
}

export interface WorkflowResultSourceSnapshot {
  assetId: string;
  displayName: string;
  localUri: string;
  sourceUri: string;
  rawSourceUri?: string;
  sourceWasRaw: boolean;
  pixelWidth: number;
  pixelHeight: number;
  isReference: boolean;
}

export interface WorkflowEditableResultMetadata {
  schemaVersion: number;
  jobId: string;
  taskId: string;
  projectId: string;
  assetSetId: string;
  workflowKind: LandscapeWorkflowKind;
  contractId: string;
  contractVersion: number;
  executionPlan: WorkflowExecutionPlan;
  parameters: WorkflowParameters;
  selectedAssetIds: string[];
  referenceAssetId: string;
  sourceAssets: WorkflowResultSourceSnapshot[];
  artifacts: WorkflowResultArtifactSnapshot[];
  completedAt: string;
}

export type WorkflowRecipeSourceState = 'ready' | 'missing' | 'changed' | 'unavailable';

export interface WorkflowRecipeSourceAssessment {
  assetId: string;
  displayName: string;
  state: WorkflowRecipeSourceState;
  message: string;
}

export interface WorkflowRecipeReopenResult {
  metadata: WorkflowEditableResultMetadata;
  sourceAssessments: WorkflowRecipeSourceAssessment[];
  canCreateRevision: boolean;
  message: string;
}
