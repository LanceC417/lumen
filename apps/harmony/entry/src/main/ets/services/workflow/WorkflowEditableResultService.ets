import { common } from '@kit.AbilityKit';
import { EditorLayer } from '../../models/EditorSession';
import {
  WorkflowEditableResultMetadata,
  WorkflowRecipeReopenResult
} from '../../models/WorkflowEditableResult';
import { WorkflowTaskJobBundle, WorkflowParameters } from '../../models/LandscapeWorkflow';
import { AssetSetRepositoryService } from './AssetSetRepositoryService';
import {
  assessWorkflowRecipeSources,
  buildWorkflowEditableResultMetadata,
  isValidWorkflowEditableResultMetadata
} from './WorkflowEditableResultMath';
import { WorkflowJobService } from './WorkflowJobService';

/**
 * 工作流结果的配方重开边界。
 *
 * “重开”只恢复素材选择、参考帧和算法参数；创建新版本时仍走 createTask 的
 * 素材重校验与新 job，不会修改已经成功的原任务或覆盖旧结果。
 */
export class WorkflowEditableResultService {
  static createMetadata(context: common.Context, jobId: string): WorkflowEditableResultMetadata {
    const job = WorkflowJobService.loadJob(context, jobId);
    if (job === undefined || job.status !== 'succeeded') {
      throw new Error('只有已完成的工作流结果可以保存可重开配方');
    }
    const task = WorkflowJobService.loadTask(context, job.taskId);
    if (task === undefined) {
      throw new Error('结果关联的工作流任务不存在');
    }
    const assetSet = AssetSetRepositoryService.load(context, task.assetSetId);
    if (assetSet === undefined) {
      throw new Error('结果关联的素材集不存在');
    }
    return buildWorkflowEditableResultMetadata(job, task, assetSet);
  }

  static reopenLayerRecipe(context: common.Context, layer: EditorLayer): WorkflowRecipeReopenResult {
    const metadata = WorkflowEditableResultService.resolveMetadata(context, layer);
    const assetSet = AssetSetRepositoryService.load(context, metadata.assetSetId);
    return assessWorkflowRecipeSources(metadata, assetSet);
  }

  /**
   * 按原配方创建独立 revision。调用方可传经过 UI 校验的参数副本；未传时严格复用完成快照。
   * 原 job、原输出和原图层不会被修改。
   */
  static async createRevisionFromLayer(
    context: common.Context,
    layer: EditorLayer,
    targetProjectId?: string,
    parameters?: WorkflowParameters,
    selectedAssetIds?: string[],
    referenceAssetId?: string
  ): Promise<WorkflowTaskJobBundle> {
    const reopened = WorkflowEditableResultService.reopenLayerRecipe(context, layer);
    if (!reopened.canCreateRevision) {
      throw new Error(reopened.message);
    }
    const metadata = reopened.metadata;
    const projectId = targetProjectId === undefined || targetProjectId.trim() === ''
      ? metadata.projectId : targetProjectId.trim();
    const nextParameters = parameters === undefined
      ? WorkflowEditableResultService.copyParameters(metadata.parameters)
      : WorkflowEditableResultService.copyParameters(parameters);
    const nextAssetIds = selectedAssetIds === undefined
      ? metadata.selectedAssetIds.slice() : selectedAssetIds.slice();
    const nextReferenceId = referenceAssetId === undefined || referenceAssetId.trim() === ''
      ? metadata.referenceAssetId : referenceAssetId.trim();
    return WorkflowJobService.createTask(
      context,
      projectId,
      metadata.assetSetId,
      metadata.workflowKind,
      nextParameters,
      nextAssetIds,
      nextReferenceId
    );
  }

  static copyMetadata(metadata: WorkflowEditableResultMetadata): WorkflowEditableResultMetadata {
    if (!isValidWorkflowEditableResultMetadata(metadata)) {
      throw new Error('工作流结果配方结构无效');
    }
    return JSON.parse(JSON.stringify(metadata)) as WorkflowEditableResultMetadata;
  }

  private static resolveMetadata(context: common.Context, layer: EditorLayer): WorkflowEditableResultMetadata {
    if (layer.workflowResult !== undefined) {
      return WorkflowEditableResultService.copyMetadata(layer.workflowResult);
    }
    if (layer.sourceWorkflowJobId === undefined || layer.sourceArtifactId === undefined) {
      throw new Error('当前图层不是可重开的工作流结果');
    }
    // 迁移旧项目：来源 ID 完整时从仍在本地的执行事实重建快照；不会根据图层名猜配方。
    const metadata = WorkflowEditableResultService.createMetadata(context, layer.sourceWorkflowJobId);
    let artifactFound = false;
    for (let index = 0; index < metadata.artifacts.length; index += 1) {
      if (metadata.artifacts[index].artifactId === layer.sourceArtifactId) {
        artifactFound = true;
        break;
      }
    }
    if (!artifactFound) {
      throw new Error('图层来源产物与工作流作业不一致');
    }
    return metadata;
  }

  private static copyParameters(parameters: WorkflowParameters): WorkflowParameters {
    return JSON.parse(JSON.stringify(parameters)) as WorkflowParameters;
  }
}
