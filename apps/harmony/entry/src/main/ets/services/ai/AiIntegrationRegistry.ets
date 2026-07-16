import {
  AgentToolInvocation,
  AgentToolResult,
  AiEngineAdapter,
  AiOperationRequest,
  AiOperationResult,
  AiProviderManifest,
  LumenToolAdapter
} from '../../models/AiIntegrationContracts';
import { validateAiProtocolRequest, validateAiToolInvocation } from './AiProtocolMath';

/**
 * 产品级 AI / Agent 注册边界。V1 默认注册表为空，因此不会凭空解锁功能。
 * 后续实现必须主动注入适配器，并在每次调用前经过数据、远程传输与非破坏结果校验。
 */
export class AiIntegrationRegistry {
  private static engines: AiEngineAdapter[] = [];
  private static tools: LumenToolAdapter[] = [];

  static registerEngine(adapter: AiEngineAdapter): void {
    const manifest = adapter.manifest();
    AiIntegrationRegistry.validateManifest(manifest);
    if (AiIntegrationRegistry.engines.some((item: AiEngineAdapter) =>
      item.manifest().providerId === manifest.providerId)) {
      throw new Error(`AI 提供方已注册：${manifest.providerId}`);
    }
    AiIntegrationRegistry.engines.push(adapter);
  }

  static registerTool(adapter: LumenToolAdapter): void {
    const descriptor = adapter.descriptor();
    if (descriptor.toolId.trim() === '' || AiIntegrationRegistry.tools.some((item: LumenToolAdapter) =>
      item.descriptor().toolId === descriptor.toolId)) {
      throw new Error(`Agent 工具标识无效或已注册：${descriptor.toolId}`);
    }
    AiIntegrationRegistry.tools.push(adapter);
  }

  static availableEngineManifests(): AiProviderManifest[] {
    return AiIntegrationRegistry.engines.map((adapter: AiEngineAdapter) => adapter.manifest());
  }

  static async executeEngine(request: AiOperationRequest): Promise<AiOperationResult> {
    const adapter = AiIntegrationRegistry.engines.find((item: AiEngineAdapter) =>
      item.manifest().providerId === request.providerId);
    if (adapter === undefined) throw new Error('当前没有可用的 AI 提供方');
    const errors = validateAiProtocolRequest(adapter.manifest(), request);
    if (errors.length > 0) throw new Error(errors.join('；'));
    const result = await adapter.execute(request);
    AiIntegrationRegistry.validateResult(request, result);
    return result;
  }

  static async invokeTool(invocation: AgentToolInvocation): Promise<AgentToolResult> {
    const adapter = AiIntegrationRegistry.tools.find((item: LumenToolAdapter) =>
      item.descriptor().toolId === invocation.toolId);
    if (adapter === undefined) throw new Error('请求的 Agent 工具未注册');
    const errors = validateAiToolInvocation(adapter.descriptor(), invocation);
    if (errors.length > 0) throw new Error(errors.join('；'));
    const result = await adapter.invoke(invocation);
    if (result.invocationId !== invocation.invocationId) throw new Error('Agent 工具结果与请求不匹配');
    return result;
  }

  private static validateManifest(manifest: AiProviderManifest): void {
    if (manifest.providerId.trim() === '' || manifest.displayName.trim() === '' ||
      manifest.version.trim() === '' || manifest.operationIds.length === 0) {
      throw new Error('AI 提供方契约不完整');
    }
  }

  private static validateResult(request: AiOperationRequest, result: AiOperationResult): void {
    if (result.requestId !== request.requestId) throw new Error('AI 结果与请求不匹配');
    if (result.status === 'succeeded' && result.artifacts.length === 0) {
      throw new Error('AI 提供方没有交付可编辑结果');
    }
    for (let index = 0; index < result.artifacts.length; index += 1) {
      const artifact = result.artifacts[index];
      if (artifact.localUri.trim() === '' || artifact.mimeType.trim() === '' ||
        artifact.byteLength <= 0 || artifact.checksum.trim() === '' || artifact.undoLabel.trim() === '' ||
        artifact.placement !== request.resultPlacement) {
        throw new Error('AI 结果资产不完整或交付位置不匹配');
      }
    }
  }
}
