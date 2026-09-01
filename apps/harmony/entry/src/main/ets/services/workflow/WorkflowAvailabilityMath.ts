/** 引擎实现与发布证据是不同事实；本表不构成真机画质或性能验收。 */
export const IMPLEMENTED_LANDSCAPE_WORKFLOWS: readonly string[] = [
  'hdr', 'focus-stack', 'stack', 'panorama', 'milky-way-star-reduction', 'timelapse'
];

export const WORKFLOW_LOCAL_VALIDATION_NOTICE =
  '请使用已显影的 JPEG 或 PNG 照片。保留原片，并在导出前检查合成细节。';

export interface WorkflowAvailability {
  implemented: boolean;
  releaseReady: boolean;
  localValidationEnabled: boolean;
  canStart: boolean;
  statusLabel: string;
  reason: string;
}

/** 调用方必须传入编译生成的 DEBUG，不接受设置项、远程配置或权益 token 代替。 */
export function resolveWorkflowAvailability(kind: string, debugBuild: boolean): WorkflowAvailability {
  const implemented = IMPLEMENTED_LANDSCAPE_WORKFLOWS.indexOf(kind) >= 0;
  const localValidationEnabled = debugBuild === true && implemented;
  return {
    implemented,
    releaseReady: false,
    localValidationEnabled,
    canStart: localValidationEnabled,
    statusLabel: localValidationEnabled ? '可用' : implemented ? '筹备中' : '不可用',
    reason: localValidationEnabled ? WORKFLOW_LOCAL_VALIDATION_NOTICE : implemented
      ? '此版本暂未开放此功能。'
      : '当前没有可执行的本地工作流。'
  };
}

/** 不指定类型的共用入口只在至少一种工作流可用时开放；未知类型始终失败关闭。 */
export function resolveWorkflowEntryAvailability(kind: string | undefined,
  debugBuild: boolean): WorkflowAvailability {
  if (kind !== undefined) return resolveWorkflowAvailability(kind, debugBuild);
  let unavailable = resolveWorkflowAvailability('', debugBuild);
  for (const workflowKind of IMPLEMENTED_LANDSCAPE_WORKFLOWS) {
    const availability = resolveWorkflowAvailability(workflowKind, debugBuild);
    if (availability.canStart) return availability;
    if (availability.implemented) unavailable = availability;
  }
  return unavailable;
}
