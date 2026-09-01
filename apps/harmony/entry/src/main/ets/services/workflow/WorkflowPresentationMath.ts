/**
 * 风光工作流的无副作用展示规则。
 *
 * 任务状态、配方摘要和结果名称会同时出现在首页与启动弹窗。把规则放在纯函数中，
 * 可避免页面 Builder 和任务执行服务分别维护一套中文文案。
 */

export interface WorkflowRecipeSummaryInput {
  kind: string;
  hdrMergeMode: 'natural-fusion' | 'radiance-32f';
  hdrDeghostStrength: number;
  focusSmoothing: number;
  stackIntent: 'denoise' | 'long-exposure' | 'remove-people' | 'light-trails';
  panoramaProjection: 'auto' | 'perspective' | 'cylindrical' | 'spherical';
  panoramaCropToContent: boolean;
  panoramaHorizonDegrees: number;
  panoramaControlPointCount: number;
  starRadius: number;
  starStrength: number;
  timelapseFps: number;
  timelapseOutputFormat: string;
}

export type WorkflowJobMenuAction =
  'open-project' | 'candidates' | 'rerun' | 'timelapse-review' | 'resume' | 'edit-recipe' |
  'save-image' | 'retry-delivery' | 'save-radiance' | 'show-failure' | 'report-failure';

export interface WorkflowJobMenuSpec {
  label: string;
  action: WorkflowJobMenuAction;
}

export interface WorkflowJobMenuInput {
  status: string;
  failureRecoverable: boolean;
  hasFailure: boolean;
  temporalKind: string;
  hasTemporalManifest: boolean;
  hasTimelapseReview: boolean;
  hasImage: boolean;
  hasRadiance: boolean;
}

/**
 * 任务产物的最小展示契约。
 *
 * 这里刻意不依赖 LandscapeWorkflow 模型，使规则可由 Node 直接测试；泛型返回值会保留
 * 调用方的完整产物类型，页面拿到结果后仍可读取 uri、文件名等交付字段。
 */
export interface WorkflowArtifactPresentationInput {
  mimeType: string;
  role: string;
  sizeBytes: number;
}

export function primaryWorkflowImageArtifact<T extends WorkflowArtifactPresentationInput>(outputs: T[]): T | undefined {
  for (let index = 0; index < outputs.length; index += 1) {
    const output = outputs[index];
    if (output.mimeType === 'image/png' && output.sizeBytes > 0 && output.role.endsWith('-result')) {
      return output;
    }
  }
  return undefined;
}

export function primaryWorkflowVideoArtifact<T extends WorkflowArtifactPresentationInput>(outputs: T[]): T | undefined {
  for (let index = 0; index < outputs.length; index += 1) {
    const output = outputs[index];
    if (output.mimeType === 'video/mp4' && output.role === 'timelapse-video') {
      return output;
    }
  }
  return undefined;
}

export function primaryWorkflowRadianceArtifact<T extends WorkflowArtifactPresentationInput>(outputs: T[]): T | undefined {
  for (let index = 0; index < outputs.length; index += 1) {
    const output = outputs[index];
    if (output.role === 'hdr-radiance-32f' && output.mimeType === 'image/x-portable-floatmap') {
      return output;
    }
  }
  return undefined;
}

export function hasWorkflowImageSequence(outputs: WorkflowArtifactPresentationInput[]): boolean {
  for (let index = 0; index < outputs.length; index += 1) {
    if (outputs[index].mimeType === 'image/png' && outputs[index].role.startsWith('timelapse-frame-')) {
      return true;
    }
  }
  return false;
}

export function workflowStackIntentLabel(intent: string): string {
  if (intent === 'long-exposure') return '模拟长曝光';
  if (intent === 'remove-people') return '移除运动对象';
  if (intent === 'light-trails') return '星轨 / 光轨';
  return '多帧降噪';
}

export function workflowProjectionLabel(projection: string): string {
  if (projection === 'perspective') return '透视';
  if (projection === 'cylindrical') return '柱面（近似）';
  if (projection === 'spherical') return '球面（近似）';
  return '自动';
}

export function workflowStatusLabel(status: string): string {
  if (status === 'queued' || status === 'validating') return '正在检查素材';
  if (status === 'ready') return '可以开始';
  if (status === 'running' || status === 'pause-requested' || status === 'cancel-requested') return '处理中';
  if (status === 'paused') return '已暂停';
  if (status === 'succeeded') return '已完成';
  if (status === 'cancelled') return '已取消';
  return '需要处理';
}

export function workflowCanResume(status: string, failureRecoverable: boolean): boolean {
  return status === 'ready' || status === 'paused' || (status === 'failed' && failureRecoverable);
}

export function workflowCanCancel(status: string): boolean {
  return status === 'queued' || status === 'validating' || status === 'ready' || status === 'running' ||
    status === 'paused' || status === 'pause-requested';
}

/** 首页任务菜单的显示顺序与能力判断；动作执行仍由页面编排。 */
export function workflowJobMenuSpecs(input: WorkflowJobMenuInput): WorkflowJobMenuSpec[] {
  const specs: WorkflowJobMenuSpec[] = [{ label: '打开项目', action: 'open-project' }];
  if (input.status === 'succeeded' && input.hasTemporalManifest) {
    specs.push({ label: `逐项处理${input.temporalKind}候选`, action: 'candidates' });
  } else if (input.status === 'succeeded' && input.temporalKind !== '') {
    specs.push({ label: `重新分析${input.temporalKind}候选`, action: 'rerun' });
  }
  if (input.hasTimelapseReview) specs.push({ label: '检查坏帧与亮度曲线', action: 'timelapse-review' });
  if (workflowCanResume(input.status, input.failureRecoverable)) {
    specs.push({ label: input.status === 'paused' ? '继续处理' : '重试任务', action: 'resume' });
  }
  specs.push({ label: '按原配方重新处理', action: 'rerun' });
  specs.push({ label: '调整配方后重新计算', action: 'edit-recipe' });
  if (input.status === 'succeeded' && input.hasImage) {
    specs.push({ label: '保存成片', action: 'save-image' });
    specs.push({ label: '核对并重新加入项目', action: 'retry-delivery' });
  }
  if (input.status === 'succeeded' && input.hasRadiance) {
    specs.push({ label: '保存 32F HDR', action: 'save-radiance' });
  }
  if (input.hasFailure) {
    specs.push({ label: '查看错误原因', action: 'show-failure' });
    specs.push({ label: '反馈此问题', action: 'report-failure' });
  }
  return specs;
}

export function workflowSelectedResult(
  kind: string,
  defaultResult: string,
  timelapseOutputFormat: string,
  hdrMergeMode: string
): string {
  if (kind === 'timelapse') {
    return timelapseOutputFormat === 'mp4' ? 'H.264 MP4 延时视频' : '无损去闪 PNG 序列';
  }
  if (kind === 'hdr') {
    return hdrMergeMode === 'natural-fusion' ? '加权曝光融合 PNG' : '显示预览 PNG + 32F PFM 合成缓存';
  }
  return defaultResult;
}

export function workflowRecipeSummary(input: WorkflowRecipeSummaryInput): string {
  if (input.kind === 'hdr') {
    return `${input.hdrMergeMode === 'natural-fusion' ? '加权曝光融合' : '32F 浮点合成'} · 去鬼影 ${
      Math.round(input.hdrDeghostStrength)}`;
  }
  if (input.kind === 'focus-stack') return `边缘过渡 ${Math.round(input.focusSmoothing)}`;
  if (input.kind === 'stack') return workflowStackIntentLabel(input.stackIntent);
  if (input.kind === 'panorama') {
    return `${workflowProjectionLabel(input.panoramaProjection)} · ${
      input.panoramaCropToContent ? '自动裁切' : '保留完整画布'} · ` +
      `地平线 ${input.panoramaHorizonDegrees.toFixed(1)}° · ${input.panoramaControlPointCount} 个控制点`;
  }
  if (input.kind === 'milky-way-star-reduction') {
    return `半径 ${input.starRadius.toFixed(1)} · 强度 ${Math.round(input.starStrength)}`;
  }
  if (input.kind === 'timelapse') {
    return `${Math.round(input.timelapseFps)} fps · ${
      input.timelapseOutputFormat === 'mp4' ? 'H.264 MP4' : 'PNG 序列'}`;
  }
  return '智能默认';
}

export function workflowDialogDescription(
  recomputeTaskId: string,
  recomputeLayerId: string,
  pendingAssetSetId: string
): string {
  if (recomputeTaskId !== '' || recomputeLayerId !== '') {
    return recomputeLayerId !== ''
      ? '可调整参与素材、参考帧和参数；原任务、原结果与项目历史不会被覆盖。'
      : '修改参数并重新计算；原任务、原结果和项目历史不会被覆盖。';
  }
  return pendingAssetSetId === ''
    ? '选择素材后会先检查清晰度与曝光，再建立可继续精修的本地项目。'
    : '确认参与素材与参考帧；其余步骤会按当前配方自动完成。';
}
