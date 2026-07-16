export type AiParameterValue = string | number | boolean;
export type AiExecutionLocation = 'on-device' | 'remote';
export type AiResultPlacement = 'new-layer' | 'new-mask' | 'new-adjustment';

export interface AiProtocolProvider {
  providerId: string;
  executionLocation: AiExecutionLocation;
  operationIds: string[];
}

export interface AiProtocolAsset {
  assetId: string;
  localUri: string;
  mimeType: string;
  byteLength: number;
  checksum: string;
}

export interface AiProtocolRequest {
  requestId: string;
  providerId: string;
  operationId: string;
  projectId: string;
  selectedLayerIds: string[];
  inputs: AiProtocolAsset[];
  parameters: Record<string, AiParameterValue>;
  resultPlacement: AiResultPlacement;
  userConfirmedRemoteTransfer: boolean;
}

export interface AiProtocolToolDescriptor {
  toolId: string;
  parameterNames: string[];
  destructive: boolean;
}

export interface AiProtocolToolInvocation {
  invocationId: string;
  toolId: string;
  parameters: Record<string, AiParameterValue>;
  projectId: string;
  userConfirmed: boolean;
}

function validIdentifier(value: string): boolean {
  return /^[a-z0-9][a-z0-9._-]{1,95}$/.test(value);
}

function uniqueNonEmpty(values: string[], maximum: number): boolean {
  if (values.length > maximum) return false;
  const seen = new Set<string>();
  for (const value of values) {
    if (value.trim() === '' || seen.has(value)) return false;
    seen.add(value);
  }
  return true;
}

function parametersAreBounded(parameters: Record<string, AiParameterValue>, allowedNames?: string[]): boolean {
  const names = Object.keys(parameters);
  if (names.length > 64) return false;
  for (const name of names) {
    if (!validIdentifier(name)) return false;
    if (allowedNames !== undefined && !allowedNames.includes(name)) return false;
    const value = parameters[name];
    if (typeof value === 'number' && !Number.isFinite(value)) return false;
    if (typeof value === 'string' && value.length > 4096) return false;
  }
  return true;
}

export function validateAiProtocolRequest(provider: AiProtocolProvider, request: AiProtocolRequest): string[] {
  const errors: string[] = [];
  if (!validIdentifier(provider.providerId) || provider.providerId !== request.providerId) {
    errors.push('AI 提供方与请求不匹配');
  }
  if (!validIdentifier(request.requestId) || !validIdentifier(request.operationId) ||
    !provider.operationIds.includes(request.operationId)) {
    errors.push('AI 操作标识无效或未由提供方声明');
  }
  if (request.projectId.trim() === '') errors.push('必须绑定真实项目');
  if (!uniqueNonEmpty(request.selectedLayerIds, 500)) errors.push('所选图层无效或超出上限');
  if (request.inputs.length === 0 || request.inputs.length > 500) {
    errors.push('AI 输入必须包含 1 到 500 个真实本地资产');
  }
  const assetIds: string[] = [];
  for (const input of request.inputs) {
    assetIds.push(input.assetId);
    if (input.localUri.trim() === '' || input.mimeType.trim() === '' ||
      !Number.isInteger(input.byteLength) || input.byteLength <= 0 || input.checksum.trim() === '') {
      errors.push(`AI 输入资产不完整：${input.assetId}`);
    }
  }
  if (!uniqueNonEmpty(assetIds, 500)) errors.push('AI 输入资产标识重复');
  if (!parametersAreBounded(request.parameters)) errors.push('AI 参数无效或超出上限');
  if (!['new-layer', 'new-mask', 'new-adjustment'].includes(request.resultPlacement)) {
    errors.push('AI 结果必须以新图层、新蒙版或新调整交付');
  }
  if (provider.executionLocation === 'remote' && !request.userConfirmedRemoteTransfer) {
    errors.push('云端 AI 在传输素材前必须获得用户明确确认');
  }
  return errors;
}

export function validateAiToolInvocation(
  descriptor: AiProtocolToolDescriptor,
  invocation: AiProtocolToolInvocation
): string[] {
  const errors: string[] = [];
  if (!validIdentifier(descriptor.toolId) || descriptor.toolId !== invocation.toolId ||
    !validIdentifier(invocation.invocationId)) {
    errors.push('Agent 工具调用标识无效');
  }
  if (invocation.projectId.trim() === '') errors.push('Agent 工具必须绑定真实项目');
  if (!uniqueNonEmpty(descriptor.parameterNames, 64) ||
    !parametersAreBounded(invocation.parameters, descriptor.parameterNames)) {
    errors.push('Agent 工具参数不符合契约');
  }
  if (descriptor.destructive && !invocation.userConfirmed) {
    errors.push('破坏性工具调用必须由用户单独确认');
  }
  return errors;
}
