/** 工作流输出挂接到项目的独立回执，不与引擎 succeeded 状态混为一谈。 */
export const LUMEN_WORKFLOW_DELIVERY_FILE_KIND: string = 'lumen-workflow-output-delivery';
export const LUMEN_WORKFLOW_DELIVERY_SCHEMA_VERSION: number = 1;

export type WorkflowOutputDeliveryStatus = 'pending' | 'attached' | 'failed';

export interface WorkflowOutputDeliveryReceipt {
  kind: string;
  schemaVersion: number;
  jobId: string;
  taskId: string;
  projectId: string;
  artifactId: string;
  artifactUri: string;
  status: WorkflowOutputDeliveryStatus;
  layerId: string;
  attemptCount: number;
  createdAt: string;
  updatedAt: string;
  attachedAt: string;
  lastErrorCode: string;
  lastErrorMessage: string;
}

export type WorkflowOutputDeliveryResultStatus = 'attached' | 'already-attached';

export interface WorkflowOutputDeliveryResult {
  status: WorkflowOutputDeliveryResultStatus;
  jobId: string;
  taskId: string;
  projectId: string;
  artifactId: string;
  layerId: string;
}

export interface WorkflowOutputDeliveryIssue {
  jobId: string;
  artifactId: string;
  message: string;
}

export interface WorkflowOutputReconcileReport {
  attachedCount: number;
  alreadyAttachedCount: number;
  skippedCount: number;
  issues: WorkflowOutputDeliveryIssue[];
}
