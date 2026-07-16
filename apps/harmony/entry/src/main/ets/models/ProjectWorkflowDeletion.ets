export const LUMEN_PROJECT_WORKFLOW_DELETION_FILE_KIND: string = 'lumen-project-workflow-deletion';
export const LUMEN_PROJECT_WORKFLOW_DELETION_SCHEMA_VERSION: number = 1;

/** 用户确认删除后先写入此日志；任一步崩溃都可在下次启动继续完成。 */
export interface ProjectWorkflowDeletionJournal {
  kind: string;
  schemaVersion: number;
  projectId: string;
  taskIds: string[];
  jobIds: string[];
  assetSetIds: string[];
  outputUris: string[];
  createdAt: string;
  updatedAt: string;
}

export interface ProjectWorkflowDeletionResult {
  projectId: string;
  projectExisted: boolean;
  deletedTaskCount: number;
  deletedJobCount: number;
  deletedAssetSetCount: number;
  retainedAssetSetCount: number;
  deletedOutputCount: number;
  retainedOutputCount: number;
}

export interface ProjectWorkflowDeletionIssue {
  projectId: string;
  message: string;
}

export interface ProjectWorkflowDeletionReconcileReport {
  completedCount: number;
  issues: ProjectWorkflowDeletionIssue[];
}
