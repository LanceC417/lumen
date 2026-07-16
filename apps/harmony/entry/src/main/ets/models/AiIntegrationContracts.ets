/**
 * V1 只保留可插拔边界，不注册默认提供方，也不在产品中暴露无法执行的 AI 入口。
 * 后续引擎只能通过这些契约读取用户明确选择的资产，结果必须作为新图层、
 * 新蒙版或新调整记录交付，避免覆盖原始像素。
 */

export type AiParameterValue = string | number | boolean;
export type AiExecutionLocation = 'on-device' | 'remote';
export type AiResultPlacement = 'new-layer' | 'new-mask' | 'new-adjustment';
export type AiOperationStatus = 'succeeded' | 'failed' | 'cancelled';

export interface AiProviderManifest {
  providerId: string;
  displayName: string;
  version: string;
  executionLocation: AiExecutionLocation;
  operationIds: string[];
}

export interface AiInputAssetReference {
  assetId: string;
  localUri: string;
  mimeType: string;
  byteLength: number;
  checksum: string;
}

export interface AiOperationRequest {
  requestId: string;
  providerId: string;
  operationId: string;
  projectId: string;
  selectedLayerIds: string[];
  inputs: AiInputAssetReference[];
  parameters: Record<string, AiParameterValue>;
  resultPlacement: AiResultPlacement;
  userConfirmedRemoteTransfer: boolean;
}

export interface AiOutputArtifact {
  artifactId: string;
  localUri: string;
  mimeType: string;
  byteLength: number;
  checksum: string;
  placement: AiResultPlacement;
  undoLabel: string;
}

export interface AiOperationResult {
  requestId: string;
  status: AiOperationStatus;
  artifacts: AiOutputArtifact[];
  userMessage: string;
}

export interface AiEngineAdapter {
  manifest(): AiProviderManifest;
  execute(request: AiOperationRequest): Promise<AiOperationResult>;
  cancel(requestId: string): Promise<void>;
}

export interface AgentToolDescriptor {
  toolId: string;
  displayName: string;
  description: string;
  parameterNames: string[];
  destructive: boolean;
}

export interface AgentToolInvocation {
  invocationId: string;
  toolId: string;
  parameters: Record<string, AiParameterValue>;
  projectId: string;
  userConfirmed: boolean;
}

export interface AgentToolResult {
  invocationId: string;
  succeeded: boolean;
  createdArtifactIds: string[];
  userMessage: string;
}

export interface AiAgentPlanRequest {
  requestId: string;
  projectId: string;
  instruction: string;
  availableTools: AgentToolDescriptor[];
}

export interface AiAgentPlan {
  requestId: string;
  invocations: AgentToolInvocation[];
  explanation: string;
}

export interface AiAgentAdapter {
  manifest(): AiProviderManifest;
  plan(request: AiAgentPlanRequest): Promise<AiAgentPlan>;
}

/** 类 MCP 工具只能通过已注册适配器执行，不允许根据字符串反射任意函数。 */
export interface LumenToolAdapter {
  descriptor(): AgentToolDescriptor;
  invoke(invocation: AgentToolInvocation): Promise<AgentToolResult>;
}
