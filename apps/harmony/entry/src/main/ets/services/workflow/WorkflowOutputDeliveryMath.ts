export interface WorkflowDeliveryLayerLike {
  id: string;
  assetUri?: string;
  sourceWorkflowJobId?: string;
  sourceArtifactId?: string;
}

/** 迁移旧版交付：同一物理输出已在项目中但尚无回执时，可原位补 provenance。 */
export function findUnclaimedWorkflowOutputLayerId(
  layers: WorkflowDeliveryLayerLike[],
  artifactUri: string
): string | undefined {
  for (let index = 0; index < layers.length; index += 1) {
    if (layers[index].assetUri === artifactUri && layers[index].sourceWorkflowJobId === undefined &&
      layers[index].sourceArtifactId === undefined) {
      return layers[index].id;
    }
  }
  return undefined;
}

export interface WorkflowDeliveryArtifactLike {
  artifactId: string;
  role: string;
  uri: string;
  mimeType: string;
  sizeBytes: number;
}

const WORKFLOW_DIAGNOSTIC_IMAGE_ROLES: string[] = [
  'hdr-deghost-map',
  'focus-source-map',
  'panorama-seam-map',
  'star-reduction-mask',
  'milky-way-sky-stack',
  'milky-way-ground-stack',
  'milky-way-sky-boundary-mask',
  'milky-way-transient-candidate-overlay',
  'stack-motion-candidate-overlay'
];

export type WorkflowDeliveryReceiptStatusLike = 'pending' | 'attached' | 'failed';

/**
 * 最终 PNG 作为可见图层，真实算法生成的诊断 PNG 作为默认隐藏图层挂到项目；
 * 延时帧、清单、视频和 HDR 计算文件仍保留独立交付，不伪装成可编辑像素图层。
 */
export function isAttachableWorkflowImage(artifact: WorkflowDeliveryArtifactLike): boolean {
  return artifact.artifactId.trim() !== '' && artifact.uri.trim() !== '' && artifact.sizeBytes > 0 &&
    artifact.mimeType === 'image/png' &&
    (artifact.role.endsWith('-result') || WORKFLOW_DIAGNOSTIC_IMAGE_ROLES.indexOf(artifact.role) >= 0);
}

export function isWorkflowDiagnosticImage(role: string): boolean {
  return WORKFLOW_DIAGNOSTIC_IMAGE_ROLES.indexOf(role) >= 0;
}

export function selectAttachableWorkflowImages(
  artifacts: WorkflowDeliveryArtifactLike[]
): WorkflowDeliveryArtifactLike[] {
  const result: WorkflowDeliveryArtifactLike[] = [];
  for (let index = 0; index < artifacts.length; index += 1) {
    if (isAttachableWorkflowImage(artifacts[index])) {
      result.push(artifacts[index]);
    }
  }
  return result;
}

export function findWorkflowOutputLayerId(
  layers: WorkflowDeliveryLayerLike[],
  jobId: string,
  artifactId: string
): string | undefined {
  for (let index = 0; index < layers.length; index += 1) {
    if (layers[index].sourceWorkflowJobId === jobId && layers[index].sourceArtifactId === artifactId) {
      return layers[index].id;
    }
  }
  return undefined;
}

/** 自动刷新不反复冲击已失败的存储；显式重试或启动恢复可选择重试 failed。 */
export function shouldAttemptWorkflowDelivery(
  receiptStatus: WorkflowDeliveryReceiptStatusLike | undefined,
  retryFailed: boolean
): boolean {
  if (receiptStatus === 'attached') {
    return false;
  }
  if (receiptStatus === 'failed') {
    return retryFailed;
  }
  return true;
}

export function uniqueNonEmptyValues(values: string[]): string[] {
  const result: string[] = [];
  for (let index = 0; index < values.length; index += 1) {
    const value = values[index].trim();
    if (value !== '' && result.indexOf(value) < 0) {
      result.push(value);
    }
  }
  return result;
}

/** 素材集仍被任务使用，或其中任一文件仍被项目/历史引用时，整组必须保留。 */
export function canDeleteWorkflowAssetSet(
  localUris: string[],
  referencedAssetUris: string[],
  referencedByRemainingTask: boolean
): boolean {
  if (referencedByRemainingTask) {
    return false;
  }
  for (let index = 0; index < localUris.length; index += 1) {
    if (referencedAssetUris.indexOf(localUris[index]) >= 0) {
      return false;
    }
  }
  return true;
}

/** 输出只有在没有项目/历史引用且没有其他 job 复用时才可物理删除。 */
export function canDeleteWorkflowOutput(
  uri: string,
  referencedAssetUris: string[],
  remainingJobOutputUris: string[]
): boolean {
  return uri.trim() !== '' && referencedAssetUris.indexOf(uri) < 0 && remainingJobOutputUris.indexOf(uri) < 0;
}
