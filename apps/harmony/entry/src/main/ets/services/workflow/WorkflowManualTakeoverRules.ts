export type WorkflowManualTakeoverKind = 'hdr' | 'focus-stack' | 'panorama' |
  'milky-way-star-reduction';

export type WorkflowManualMaskKind = 'hdr-deghost' | 'focus-source' | 'panorama-seam' |
  'milky-way-boundary';

export interface WorkflowManualArtifactLike {
  artifactId: string;
  role: string;
  uri: string;
}

export interface WorkflowManualLayerLike {
  id: string;
  sourceWorkflowJobId?: string;
  sourceArtifactId?: string;
}

export interface WorkflowManualTakeoverDefinition {
  workflowKind: WorkflowManualTakeoverKind;
  title: string;
  resultRole: string;
  diagnosticRoles: string[];
  supportRoles: string[];
  maskKind: WorkflowManualMaskKind;
  maskLabel: string;
  diagnosticLabel: string;
  repairLabel: string;
  guidance: string;
  seedMaskRole?: string;
}

export interface WorkflowManualTakeoverPlan {
  definition: WorkflowManualTakeoverDefinition;
  jobId: string;
  resultLayerId: string;
  editLayerId: string;
  diagnosticLayerIds: string[];
  supportLayerIds: string[];
  missingDiagnosticRoles: string[];
  seedMaskUri: string;
  useEditableGalaxyComposite: boolean;
}

const DEFINITIONS: WorkflowManualTakeoverDefinition[] = [
  {
    workflowKind: 'hdr',
    title: 'HDR 手动接管',
    resultRole: 'hdr-result',
    diagnosticRoles: ['hdr-deghost-map'],
    supportRoles: [],
    maskKind: 'hdr-deghost',
    maskLabel: '结果可见范围',
    diagnosticLabel: '运动来源图',
    repairLabel: '鬼影像素修补',
    guidance: '运动来源图用于定位风险；来源帧刷会真正替换区域像素，结果遮罩只控制当前合成层与下方图层的混合。'
  },
  {
    workflowKind: 'focus-stack',
    title: '景深合成手动接管',
    resultRole: 'focus-stack-result',
    diagnosticRoles: ['focus-source-map'],
    supportRoles: [],
    maskKind: 'focus-source',
    maskLabel: '结果可见范围',
    diagnosticLabel: '焦点来源图',
    repairLabel: '边缘像素修补',
    guidance: '颜色代表清晰来源帧；来源帧刷会替换区域像素，结果遮罩和修补用于处理边缘与局部瑕疵。'
  },
  {
    workflowKind: 'panorama',
    title: '全景手动接管',
    resultRole: 'panorama-result',
    diagnosticRoles: ['panorama-seam-map'],
    supportRoles: [],
    maskKind: 'panorama-seam',
    maskLabel: '结果可见范围',
    diagnosticLabel: '接缝位置图',
    repairLabel: '接缝像素修补',
    guidance: '青色线标出当前接缝中心；结果遮罩和像素修补处理局部问题，改变投影、控制点或地平线需重开配方。'
  },
  {
    workflowKind: 'milky-way-star-reduction',
    title: '银河边界手动接管',
    resultRole: 'star-reduction-result',
    diagnosticRoles: ['milky-way-sky-boundary-mask', 'star-reduction-mask'],
    supportRoles: ['milky-way-sky-stack', 'milky-way-ground-stack'],
    maskKind: 'milky-way-boundary',
    maskLabel: '天空边界',
    diagnosticLabel: '天空边界与缩星范围',
    repairLabel: '边界像素修补',
    guidance: '双帧组会展开星空与地景结果，并以引擎生成的天空覆盖率作为可编辑边界。',
    seedMaskRole: 'milky-way-sky-boundary-mask'
  }
];

export function workflowManualTakeoverDefinition(
  workflowKind: string
): WorkflowManualTakeoverDefinition | undefined {
  for (let index = 0; index < DEFINITIONS.length; index += 1) {
    if (DEFINITIONS[index].workflowKind === workflowKind) {
      return copyDefinition(DEFINITIONS[index]);
    }
  }
  return undefined;
}

/**
 * 只依据完成快照中的 artifactId/role 与图层 provenance 建立接管计划，不按图层名或 URI 猜测。
 */
export function resolveWorkflowManualTakeoverPlan(
  workflowKind: string,
  jobId: string,
  artifacts: WorkflowManualArtifactLike[],
  layers: WorkflowManualLayerLike[]
): WorkflowManualTakeoverPlan | undefined {
  const definition = workflowManualTakeoverDefinition(workflowKind);
  const normalizedJobId = jobId.trim();
  if (definition === undefined || normalizedJobId === '') {
    return undefined;
  }
  const roleToArtifact = new Map<string, WorkflowManualArtifactLike>();
  for (let index = 0; index < artifacts.length; index += 1) {
    const artifact = artifacts[index];
    if (artifact.artifactId.trim() !== '' && artifact.role.trim() !== '' && !roleToArtifact.has(artifact.role)) {
      roleToArtifact.set(artifact.role, artifact);
    }
  }
  const roleToLayerId = new Map<string, string>();
  for (let layerIndex = 0; layerIndex < layers.length; layerIndex += 1) {
    const layer = layers[layerIndex];
    if (layer.sourceWorkflowJobId !== normalizedJobId || layer.sourceArtifactId === undefined) {
      continue;
    }
    for (let artifactIndex = 0; artifactIndex < artifacts.length; artifactIndex += 1) {
      if (artifacts[artifactIndex].artifactId === layer.sourceArtifactId &&
        !roleToLayerId.has(artifacts[artifactIndex].role)) {
        roleToLayerId.set(artifacts[artifactIndex].role, layer.id);
        break;
      }
    }
  }
  const resultLayerId = roleToLayerId.get(definition.resultRole) ?? '';
  if (resultLayerId === '') {
    return undefined;
  }
  const diagnostics: string[] = [];
  const missingDiagnostics: string[] = [];
  for (let index = 0; index < definition.diagnosticRoles.length; index += 1) {
    const layerId = roleToLayerId.get(definition.diagnosticRoles[index]);
    if (layerId === undefined) {
      missingDiagnostics.push(definition.diagnosticRoles[index]);
    } else {
      diagnostics.push(layerId);
    }
  }
  const supportLayerIds: string[] = [];
  for (let index = 0; index < definition.supportRoles.length; index += 1) {
    const layerId = roleToLayerId.get(definition.supportRoles[index]);
    if (layerId !== undefined) {
      supportLayerIds.push(layerId);
    }
  }
  let editLayerId = resultLayerId;
  let useEditableGalaxyComposite = false;
  if (workflowKind === 'milky-way-star-reduction' && supportLayerIds.length === 2) {
    const skyLayerId = roleToLayerId.get('milky-way-sky-stack');
    const groundLayerId = roleToLayerId.get('milky-way-ground-stack');
    if (skyLayerId !== undefined && groundLayerId !== undefined) {
      // 最终图已经包含缩星后的天空；把天空边界挂在最终图，并以地景坐标堆栈托底，
      // 才能在修边时同时保留缩星和独立地景结果。星空坐标堆栈继续作为可查看来源保留。
      editLayerId = resultLayerId;
      useEditableGalaxyComposite = true;
    }
  }
  const seedArtifact = definition.seedMaskRole === undefined
    ? undefined : roleToArtifact.get(definition.seedMaskRole);
  return {
    definition,
    jobId: normalizedJobId,
    resultLayerId,
    editLayerId,
    diagnosticLayerIds: diagnostics,
    supportLayerIds,
    missingDiagnosticRoles: missingDiagnostics,
    seedMaskUri: seedArtifact === undefined ? '' : seedArtifact.uri,
    useEditableGalaxyComposite
  };
}

function copyDefinition(definition: WorkflowManualTakeoverDefinition): WorkflowManualTakeoverDefinition {
  return {
    workflowKind: definition.workflowKind,
    title: definition.title,
    resultRole: definition.resultRole,
    diagnosticRoles: definition.diagnosticRoles.slice(),
    supportRoles: definition.supportRoles.slice(),
    maskKind: definition.maskKind,
    maskLabel: definition.maskLabel,
    diagnosticLabel: definition.diagnosticLabel,
    repairLabel: definition.repairLabel,
    guidance: definition.guidance,
    seedMaskRole: definition.seedMaskRole
  };
}
