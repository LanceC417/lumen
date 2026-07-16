import {
  AssetSet,
  WorkflowJob,
  WorkflowOutputArtifact,
  WorkflowTask
} from '../../models/LandscapeWorkflow';
import {
  LUMEN_WORKFLOW_EDITABLE_RESULT_SCHEMA_VERSION,
  WorkflowEditableResultMetadata,
  WorkflowRecipeReopenResult,
  WorkflowRecipeSourceAssessment,
  WorkflowResultArtifactPurpose,
  WorkflowResultArtifactSnapshot,
  WorkflowResultSourceSnapshot
} from '../../models/WorkflowEditableResult';
import {
  assessWorkflowSourceStateRule,
  isWorkflowDiagnosticImageRoleRule,
  workflowArtifactPurposeRule
} from './WorkflowEditableResultRules';

export function workflowArtifactPurpose(role: string): WorkflowResultArtifactPurpose {
  return workflowArtifactPurposeRule(role);
}

export function isWorkflowDiagnosticImageRole(role: string): boolean {
  return isWorkflowDiagnosticImageRoleRule(role);
}

export function isWorkflowProjectImageArtifact(artifact: WorkflowOutputArtifact): boolean {
  if (artifact.mimeType !== 'image/png' || artifact.uri.trim() === '' || artifact.sizeBytes <= 0) {
    return false;
  }
  const purpose = workflowArtifactPurpose(artifact.role);
  return purpose === 'result' || purpose === 'diagnostic';
}

export function buildWorkflowEditableResultMetadata(
  job: WorkflowJob,
  task: WorkflowTask,
  assetSet: AssetSet
): WorkflowEditableResultMetadata {
  if (job.status !== 'succeeded' || job.taskId !== task.taskId || task.assetSetId !== assetSet.assetSetId ||
    job.workflowKind !== task.workflowKind || task.workflowKind !== assetSet.workflowKind) {
    throw new Error('工作流结果、任务与素材集不一致');
  }
  const sources: WorkflowResultSourceSnapshot[] = [];
  for (let sourceIndex = 0; sourceIndex < task.selectedAssetIds.length; sourceIndex += 1) {
    const assetId = task.selectedAssetIds[sourceIndex];
    const asset = findAsset(assetSet, assetId);
    if (asset === undefined) {
      throw new Error('工作流结果引用的素材已不在素材集中');
    }
    sources.push({
      assetId,
      displayName: asset.displayName,
      localUri: asset.localUri,
      sourceUri: asset.sourceUri,
      rawSourceUri: asset.rawSourceUri,
      sourceWasRaw: asset.sourceWasRaw === true || asset.isRaw,
      pixelWidth: asset.pixelWidth,
      pixelHeight: asset.pixelHeight,
      isReference: assetId === task.referenceAssetId
    });
  }
  const artifacts: WorkflowResultArtifactSnapshot[] = [];
  for (let artifactIndex = 0; artifactIndex < job.outputs.length; artifactIndex += 1) {
    const artifact = job.outputs[artifactIndex];
    const purpose = workflowArtifactPurpose(artifact.role);
    artifacts.push({
      artifactId: artifact.artifactId,
      role: artifact.role,
      uri: artifact.uri,
      mimeType: artifact.mimeType,
      sizeBytes: artifact.sizeBytes,
      purpose,
      defaultVisible: purpose === 'result',
      createdAt: artifact.createdAt
    });
  }
  return {
    schemaVersion: LUMEN_WORKFLOW_EDITABLE_RESULT_SCHEMA_VERSION,
    jobId: job.jobId,
    taskId: task.taskId,
    projectId: task.projectId,
    assetSetId: task.assetSetId,
    workflowKind: task.workflowKind,
    contractId: task.contractId,
    contractVersion: task.contractVersion,
    executionPlan: clone(task.executionPlan),
    parameters: clone(task.parameters),
    selectedAssetIds: task.selectedAssetIds.slice(),
    referenceAssetId: task.referenceAssetId,
    sourceAssets: sources,
    artifacts,
    completedAt: job.finishedAt === '' ? job.updatedAt : job.finishedAt
  };
}

export function assessWorkflowRecipeSources(
  metadata: WorkflowEditableResultMetadata,
  assetSet: AssetSet | undefined
): WorkflowRecipeReopenResult {
  const assessments: WorkflowRecipeSourceAssessment[] = [];
  let canCreateRevision = assetSet !== undefined && assetSet.assetSetId === metadata.assetSetId &&
    assetSet.workflowKind === metadata.workflowKind;
  for (let index = 0; index < metadata.sourceAssets.length; index += 1) {
    const source = metadata.sourceAssets[index];
    const current = assetSet === undefined ? undefined : findAsset(assetSet, source.assetId);
    const state = assessWorkflowSourceStateRule(source, current);
    if (state === 'missing') {
      assessments.push({
        assetId: source.assetId,
        displayName: source.displayName,
        state: 'missing',
        message: '素材记录已缺失，需要重新选择对应原片'
      });
      canCreateRevision = false;
      continue;
    }
    if (state === 'unavailable') {
      assessments.push({
        assetId: source.assetId,
        displayName: source.displayName,
        state: 'unavailable',
        message: '素材当前不可读取或已从任务中排除'
      });
      canCreateRevision = false;
      continue;
    }
    if (state === 'changed') {
      assessments.push({
        assetId: source.assetId,
        displayName: source.displayName,
        state: 'changed',
        message: '素材托管文件或像素尺寸已变化，不能静默复用原配方'
      });
      canCreateRevision = false;
      continue;
    }
    assessments.push({
      assetId: source.assetId,
      displayName: source.displayName,
      state: 'ready',
      message: source.isReference ? '参考帧可用' : '素材可用'
    });
  }
  if (metadata.selectedAssetIds.length === 0 || metadata.selectedAssetIds.length !== metadata.sourceAssets.length ||
    metadata.selectedAssetIds.indexOf(metadata.referenceAssetId) < 0) {
    canCreateRevision = false;
  }
  return {
    metadata: clone(metadata),
    sourceAssessments: assessments,
    canCreateRevision,
    message: canCreateRevision
      ? '原素材和参考帧可用，可按保存的算法参数创建新版本'
      : '配方仍可查看，但素材状态不满足安全重算条件'
  };
}

export function isValidWorkflowEditableResultMetadata(value: WorkflowEditableResultMetadata): boolean {
  if (value === undefined || value === null ||
    value.schemaVersion !== LUMEN_WORKFLOW_EDITABLE_RESULT_SCHEMA_VERSION ||
    !isNonEmptyString(value.jobId) || !isNonEmptyString(value.taskId) ||
    !isNonEmptyString(value.projectId) || !isNonEmptyString(value.assetSetId) ||
    !isNonEmptyString(value.contractId) || !Number.isFinite(value.contractVersion) ||
    value.executionPlan === undefined || value.executionPlan === null ||
    value.parameters === undefined || value.parameters === null ||
    !Array.isArray(value.selectedAssetIds) || !isNonEmptyString(value.referenceAssetId) ||
    !Array.isArray(value.sourceAssets) || !Array.isArray(value.artifacts) ||
    !isTimestamp(value.completedAt)) {
    return false;
  }
  if (!sameStringArray(value.executionPlan.sourceAssetIds, value.selectedAssetIds) ||
    value.executionPlan.referenceAssetId !== value.referenceAssetId ||
    value.selectedAssetIds.indexOf(value.referenceAssetId) < 0 ||
    value.sourceAssets.length !== value.selectedAssetIds.length) {
    return false;
  }
  for (let index = 0; index < value.sourceAssets.length; index += 1) {
    const source = value.sourceAssets[index];
    if (source.assetId !== value.selectedAssetIds[index] || !isNonEmptyString(source.displayName) ||
      !isNonEmptyString(source.localUri) || typeof source.sourceUri !== 'string' ||
      typeof source.sourceWasRaw !== 'boolean' || !Number.isFinite(source.pixelWidth) || source.pixelWidth <= 0 ||
      !Number.isFinite(source.pixelHeight) || source.pixelHeight <= 0 ||
      typeof source.isReference !== 'boolean' || source.isReference !== (source.assetId === value.referenceAssetId) ||
      (source.rawSourceUri !== undefined && !isNonEmptyString(source.rawSourceUri))) {
      return false;
    }
  }
  for (let index = 0; index < value.artifacts.length; index += 1) {
    const artifact = value.artifacts[index];
    if (!isNonEmptyString(artifact.artifactId) || !isNonEmptyString(artifact.role) ||
      !isNonEmptyString(artifact.uri) || !isNonEmptyString(artifact.mimeType) ||
      !Number.isFinite(artifact.sizeBytes) || artifact.sizeBytes <= 0 ||
      (artifact.purpose !== 'result' && artifact.purpose !== 'diagnostic' &&
        artifact.purpose !== 'computational' && artifact.purpose !== 'delivery') ||
      typeof artifact.defaultVisible !== 'boolean' || !isTimestamp(artifact.createdAt)) {
      return false;
    }
  }
  return value.artifacts.length > 0;
}

export function workflowArtifactDisplayName(role: string, workflowName: string): string {
  if (role === 'hdr-deghost-map') {
    return `${workflowName} · 运动抑制诊断`;
  }
  if (role === 'focus-source-map') {
    return `${workflowName} · 清晰来源图`;
  }
  if (role === 'panorama-seam-map') {
    return `${workflowName} · 接缝诊断`;
  }
  if (role === 'star-reduction-mask') {
    return `${workflowName} · 缩星作用范围`;
  }
  if (role === 'milky-way-sky-stack') {
    return `${workflowName} · 星空坐标堆栈`;
  }
  if (role === 'milky-way-ground-stack') {
    return `${workflowName} · 地景坐标堆栈`;
  }
  if (role === 'milky-way-sky-boundary-mask') {
    return `${workflowName} · 天空边界蒙版`;
  }
  if (role === 'milky-way-transient-candidate-overlay') {
    return `${workflowName} · 星空轨迹候选`;
  }
  if (role === 'stack-motion-candidate-overlay') {
    return `${workflowName} · 运动区域候选`;
  }
  if (role === 'milky-way-transient-separate-result') {
    return `${workflowName} · 单独轨迹`;
  }
  return `${workflowName} · 合成结果`;
}

function findAsset(assetSet: AssetSet, assetId: string) {
  for (let index = 0; index < assetSet.assets.length; index += 1) {
    if (assetSet.assets[index].assetId === assetId) {
      return assetSet.assets[index];
    }
  }
  return undefined;
}

function sameStringArray(left: string[], right: string[]): boolean {
  if (left.length !== right.length) {
    return false;
  }
  for (let index = 0; index < left.length; index += 1) {
    if (left[index] !== right[index]) {
      return false;
    }
  }
  return true;
}

function isNonEmptyString(value: string): boolean {
  return typeof value === 'string' && value.trim() !== '';
}

function isTimestamp(value: string): boolean {
  return typeof value === 'string' && value.trim() !== '' && Number.isFinite(Date.parse(value));
}

function clone<T>(value: T): T {
  return JSON.parse(JSON.stringify(value)) as T;
}
