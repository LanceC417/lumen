import { common } from '@kit.AbilityKit';
import { LumenHomeWorkflowKind } from '../components/LumenHomeComponents';
import { EditorSession } from '../models/EditorSession';
import { ImportedAsset } from '../models/ImportedAsset';
import {
  AssetSet,
  LandscapeWorkflowKind,
  WorkflowAsset,
  WorkflowJob,
  WorkflowTaskJobBundle
} from '../models/LandscapeWorkflow';
import { EditorSessionService } from '../services/editor/EditorSessionService';
import { formatEditorFileSize } from '../services/editor/EditorOperationPresentationMath';
import { ExternalImportService } from '../services/import/ExternalImportService';
import { ProjectRepositoryService } from '../services/project/ProjectRepositoryService';
import { AssetSetRepositoryService } from '../services/workflow/AssetSetRepositoryService';
import { WorkflowCatalogService } from '../services/workflow/WorkflowCatalogService';
import { WorkflowEditableResultService } from '../services/workflow/WorkflowEditableResultService';
import { WorkflowJobService } from '../services/workflow/WorkflowJobService';
import { EditorPageQuery } from './EditorPageQuery';
import {
  EditorChromePageState,
  ProjectPageState,
  WorkflowPageState
} from './IndexPageState';
import { WorkflowPageViewModel } from './WorkflowPageViewModel';

export interface WorkflowStartPageBridge {
  state: WorkflowPageState;
  project: ProjectPageState;
  chrome: EditorChromePageState;
  getContext: () => common.Context | undefined;
  getSession: () => EditorSession;
  getCurrentView: () => string;
  getExternalReceiptId: () => string;
  getExternalInboxUris: () => string[];
  clearExternalReceipt: () => void;
  gateWorkflow: () => boolean;
  importRaw: () => Promise<void>;
  updateSession: (session: EditorSession, recordHistory?: boolean) => void;
  resetHistory: (session: EditorSession) => void;
  saveProjectSilently: () => Promise<void>;
  refreshProjects: () => void;
  refreshJobs: () => void;
  executeJob: (jobId: string) => Promise<void>;
}

/**
 * 风光工作流启动事务控制器。
 * 从素材接收、审阅、项目落盘到任务入队必须按顺序完成，页面只负责弹窗展示和桥接其他控制器。
 */
export class WorkflowStartPageController {
  private viewModel(state: WorkflowPageState): WorkflowPageViewModel {
    return new WorkflowPageViewModel(state);
  }

  select(bridge: WorkflowStartPageBridge, kind: LumenHomeWorkflowKind): void {
    if (bridge.state.workflowInFlight) {
      bridge.state.workflowStatusMessage = '已有任务正在准备或处理，请先暂停或等待完成';
      return;
    }
    if (kind === 'deep-space-info') {
      bridge.state.showDeepSpaceInfo = true;
      return;
    }
    if (!bridge.gateWorkflow()) return;
    if (kind === 'single-raw') {
      if (bridge.getExternalReceiptId() !== '') {
        bridge.project.importMessage = '当前收到的是多张照片，请选择 HDR、景深、堆栈、全景、银河或延时';
        return;
      }
      void bridge.importRaw();
      return;
    }
    const workflowKind = kind as LandscapeWorkflowKind;
    this.viewModel(bridge.state).loadWorkflowParameterState(
      workflowKind,
      WorkflowCatalogService.createDefaultParameters(workflowKind)
    );
    bridge.state.workflowRecomputeSourceTaskId = '';
    bridge.state.workflowRecomputeSourceLayerId = '';
    bridge.state.workflowRevisionAssetSetId = '';
    bridge.state.selectedWorkflowKind = kind;
    bridge.state.workflowStatusMessage = '';
    if (bridge.getExternalReceiptId() !== '' && bridge.getExternalInboxUris().length > 1) {
      void this.prepareExternalReview(bridge, workflowKind);
    }
  }

  async prepareExternalReview(bridge: WorkflowStartPageBridge, kind: LandscapeWorkflowKind): Promise<void> {
    const receiptId = bridge.getExternalReceiptId();
    const inboxUris = bridge.getExternalInboxUris();
    if (receiptId === '' || inboxUris.length < 2 || bridge.state.workflowInFlight) return;
    const context = bridge.getContext();
    if (context === undefined) {
      bridge.state.workflowStatusMessage = '暂时无法读取已接收的照片，请重新打开应用';
      return;
    }
    bridge.state.workflowInFlight = true;
    bridge.state.workflowStatusMessage = `正在检查 ${inboxUris.length} 张已接收照片`;
    try {
      const assetSet = await AssetSetRepositoryService.createFromUris(context, kind, inboxUris);
      if (assetSet.state !== 'valid') {
        const message = assetSet.diagnostics.length === 0
          ? '已接收素材不符合该工作流要求'
          : assetSet.diagnostics[0].message;
        AssetSetRepositoryService.discardPendingReview(context, assetSet.assetSetId);
        bridge.state.workflowStatusMessage = `${message}；可保留这批照片并改选其他工作流`;
        return;
      }
      if (!this.publishReview(bridge.state, assetSet, '分享素材')) {
        AssetSetRepositoryService.discardPendingReview(context, assetSet.assetSetId);
        bridge.state.workflowStatusMessage = '已接收照片都无法解码，请检查原文件';
        return;
      }
      ExternalImportService.acknowledgeReceipt(context, receiptId);
      bridge.clearExternalReceipt();
    } catch (error) {
      bridge.state.workflowStatusMessage = `已接收素材准备失败：${WorkflowJobService.formatError(error as Error)}`;
    } finally {
      bridge.state.workflowInFlight = false;
    }
  }

  editRecipe(bridge: WorkflowStartPageBridge, job: WorkflowJob): void {
    const context = bridge.getContext();
    if (context === undefined || bridge.state.workflowInFlight) {
      bridge.state.workflowStatusMessage = bridge.state.workflowInFlight
        ? '已有风光任务正在处理，请稍后再调整配方' : '任务暂时无法读取';
      return;
    }
    const task = WorkflowJobService.loadTask(context, job.taskId);
    if (task === undefined) {
      bridge.state.workflowStatusMessage = '原始任务配方已经丢失，无法调整';
      return;
    }
    this.clearReview(bridge);
    this.viewModel(bridge.state).loadWorkflowParameterState(task.workflowKind, task.parameters);
    bridge.state.workflowRecomputeSourceTaskId = task.taskId;
    bridge.state.workflowRecomputeSourceLayerId = '';
    bridge.state.workflowRevisionAssetSetId = '';
    bridge.state.selectedWorkflowKind = task.workflowKind;
    bridge.state.workflowStatusMessage = '修改配方后会创建新任务；原结果和原任务会完整保留';
  }

  reopenSelectedRecipe(bridge: WorkflowStartPageBridge): void {
    const context = bridge.getContext();
    const session = bridge.getSession();
    const layer = EditorPageQuery.layer(session, session.selectedLayerId);
    if (context === undefined || layer === undefined || bridge.state.workflowInFlight) {
      bridge.chrome.editorStatusMessage = bridge.state.workflowInFlight
        ? '已有风光任务正在处理，请稍后再调整配方' : '当前图层无法读取配方';
      return;
    }
    try {
      const reopened = WorkflowEditableResultService.reopenLayerRecipe(context, layer);
      if (!reopened.canCreateRevision) {
        bridge.chrome.editorStatusMessage = reopened.message;
        return;
      }
      this.clearReview(bridge);
      this.viewModel(bridge.state).loadWorkflowParameterState(
        reopened.metadata.workflowKind,
        reopened.metadata.parameters
      );
      const assetSet = AssetSetRepositoryService.load(context, reopened.metadata.assetSetId);
      if (assetSet === undefined) {
        bridge.chrome.editorStatusMessage = '原素材集已不存在，当前配方只能查看';
        return;
      }
      const reviewAssets = JSON.parse(JSON.stringify(assetSet.assets)) as WorkflowAsset[];
      for (let index = 0; index < reviewAssets.length; index += 1) {
        reviewAssets[index].included = reopened.metadata.selectedAssetIds.indexOf(reviewAssets[index].assetId) >= 0 &&
          reviewAssets[index].state === 'available';
      }
      bridge.state.workflowReviewAssets = reviewAssets;
      bridge.state.workflowReviewReferenceAssetId = reopened.metadata.referenceAssetId;
      bridge.state.workflowReviewRecommendedGroupId = assetSet.recommendedGroupId ?? '';
      bridge.state.workflowReviewGroupingSummary = assetSet.groupingRecommendationSummary ?? '';
      bridge.state.workflowRevisionAssetSetId = reopened.metadata.assetSetId;
      bridge.state.workflowRecomputeSourceTaskId = '';
      bridge.state.workflowRecomputeSourceLayerId = layer.id;
      bridge.state.selectedWorkflowKind = reopened.metadata.workflowKind;
      bridge.state.workflowStatusMessage = '已恢复完成时的素材、参考帧和参数；确认后会建立独立新版本';
    } catch (error) {
      bridge.chrome.editorStatusMessage = WorkflowJobService.formatError(error as Error);
    }
  }

  async confirmRecompute(bridge: WorkflowStartPageBridge): Promise<void> {
    if (!bridge.gateWorkflow()) return;
    const state = bridge.state;
    if ((state.workflowRecomputeSourceTaskId === '' && state.workflowRecomputeSourceLayerId === '') ||
      state.selectedWorkflowKind === '' || state.workflowInFlight) return;
    const context = bridge.getContext();
    if (context === undefined) return;
    state.workflowInFlight = true;
    state.workflowStatusMessage = '正在按修改后的配方建立新任务';
    try {
      let bundle: WorkflowTaskJobBundle;
      const viewModel = this.viewModel(state);
      if (state.workflowRecomputeSourceLayerId !== '') {
        const sourceLayer = EditorPageQuery.layer(bridge.getSession(), state.workflowRecomputeSourceLayerId);
        if (sourceLayer === undefined) throw new Error('来源结果图层已不存在，请重新选择结果图层');
        bundle = await WorkflowEditableResultService.createRevisionFromLayer(
          context,
          sourceLayer,
          bridge.getSession().document.projectId,
          viewModel.buildWorkflowParameters(state.selectedWorkflowKind as LandscapeWorkflowKind),
          viewModel.workflowReviewIncludedIds(),
          state.workflowReviewReferenceAssetId
        );
      } else {
        bundle = await WorkflowJobService.rerunTaskWithParameters(
          context,
          state.workflowRecomputeSourceTaskId,
          viewModel.buildWorkflowParameters(state.selectedWorkflowKind as LandscapeWorkflowKind)
        );
      }
      state.workflowRecomputeSourceTaskId = '';
      state.workflowRecomputeSourceLayerId = '';
      this.clearReview(bridge);
      state.selectedWorkflowKind = '';
      bridge.refreshJobs();
      await bridge.executeJob(bundle.job.jobId);
    } catch (error) {
      state.workflowStatusMessage = `重新计算失败：${WorkflowJobService.formatError(error as Error)}`;
    } finally {
      state.workflowInFlight = false;
      bridge.refreshJobs();
    }
  }

  clearReview(bridge: WorkflowStartPageBridge): void {
    const pendingId = bridge.state.workflowPendingAssetSetId;
    const context = bridge.getContext();
    if (pendingId !== '' && context !== undefined) {
      try {
        AssetSetRepositoryService.discardPendingReview(context, pendingId);
      } catch (_error) {
      }
    }
    bridge.state.workflowPendingAssetSetId = '';
    bridge.state.workflowRevisionAssetSetId = '';
    bridge.state.workflowReviewAssets = [];
    bridge.state.workflowReviewReferenceAssetId = '';
    bridge.state.workflowReviewRecommendedGroupId = '';
    bridge.state.workflowReviewGroupingSummary = '';
  }

  async startSelected(bridge: WorkflowStartPageBridge): Promise<void> {
    const state = bridge.state;
    if (state.selectedWorkflowKind === '' || state.workflowInFlight) return;
    const context = bridge.getContext();
    if (context === undefined) {
      state.workflowStatusMessage = '暂时无法创建任务，请重新打开应用后再试';
      return;
    }
    const kind = state.selectedWorkflowKind as LandscapeWorkflowKind;
    state.workflowInFlight = true;
    state.workflowStatusMessage = '正在打开系统文件选择器';
    try {
      const assetSet = await AssetSetRepositoryService.pickAndCreate(context, kind);
      if (assetSet === undefined) {
        state.workflowStatusMessage = '已取消选择素材';
        return;
      }
      if (assetSet.state !== 'valid') {
        state.workflowStatusMessage = assetSet.diagnostics.length === 0
          ? '所选素材不符合工作流要求' : assetSet.diagnostics[0].message;
        AssetSetRepositoryService.discardPendingReview(context, assetSet.assetSetId);
        return;
      }
      if (!this.publishReview(state, assetSet, '素材')) {
        AssetSetRepositoryService.discardPendingReview(context, assetSet.assetSetId);
        state.workflowStatusMessage = '没有可处理的本地素材';
      }
    } catch (error) {
      state.workflowStatusMessage = `素材准备失败：${WorkflowJobService.formatError(error as Error)}`;
    } finally {
      state.workflowInFlight = false;
    }
  }

  async confirmSelected(bridge: WorkflowStartPageBridge): Promise<void> {
    const state = bridge.state;
    if (!bridge.gateWorkflow() || state.selectedWorkflowKind === '' ||
      state.workflowPendingAssetSetId === '' || state.workflowInFlight) return;
    const context = bridge.getContext();
    if (context === undefined) {
      state.workflowStatusMessage = '暂时无法创建任务，请重新打开应用后再试';
      return;
    }
    const kind = state.selectedWorkflowKind as LandscapeWorkflowKind;
    const viewModel = this.viewModel(state);
    const includedIds = viewModel.workflowReviewIncludedIds();
    state.workflowInFlight = true;
    state.workflowStatusMessage = '正在建立可恢复任务';
    try {
      const assetSet = AssetSetRepositoryService.updateReview(
        context,
        state.workflowPendingAssetSetId,
        includedIds,
        state.workflowReviewReferenceAssetId,
        state.workflowReviewAssets
      );
      const first = this.referenceAsset(assetSet, state.workflowReviewReferenceAssetId);
      if (first === undefined) throw new Error('参考帧已经不可用');
      const session = bridge.getSession();
      const reuseOpenProject = bridge.getCurrentView() === 'editor' && bridge.project.hasLocalProject &&
        session.document.projectId.trim() !== '';
      let targetProjectId = '';
      let createdHomeSession: EditorSession | undefined = undefined;
      let imported: ImportedAsset | undefined = undefined;
      if (reuseOpenProject) {
        if (session.dirty) {
          await bridge.saveProjectSilently();
          if (bridge.getSession().dirty) throw new Error('当前项目尚未保存，不能安全建立合成任务');
        }
        targetProjectId = bridge.getSession().document.projectId;
      } else {
        imported = this.importedAsset(first);
        const createdSession = EditorSessionService.createSessionFromAsset(imported);
        createdSession.document.projectName = assetSet.name;
        createdHomeSession = EditorSessionService.markSaved(createdSession);
        ProjectRepositoryService.saveProject(context, createdHomeSession);
        targetProjectId = createdHomeSession.document.projectId;
      }
      const bundle = await WorkflowJobService.createTask(
        context,
        targetProjectId,
        assetSet.assetSetId,
        kind,
        viewModel.buildWorkflowParameters(kind),
        includedIds,
        state.workflowReviewReferenceAssetId
      );
      if (createdHomeSession !== undefined && imported !== undefined) {
        bridge.updateSession(createdHomeSession, false);
        bridge.resetHistory(createdHomeSession);
        bridge.project.importedAsset = imported;
        bridge.project.hasImportedAsset = true;
      }
      bridge.project.hasLocalProject = true;
      this.clearReview(bridge);
      state.selectedWorkflowKind = '';
      bridge.refreshProjects();
      bridge.refreshJobs();
      state.workflowStatusMessage = `${WorkflowCatalogService.getContract(kind).displayName}已创建，正在本机处理`;
      await bridge.executeJob(bundle.job.jobId);
    } catch (error) {
      state.workflowStatusMessage = `任务创建失败：${WorkflowJobService.formatError(error as Error)}`;
    } finally {
      state.workflowInFlight = false;
      bridge.refreshJobs();
    }
  }

  cancelDialog(bridge: WorkflowStartPageBridge): void {
    if (bridge.state.workflowInFlight) return;
    this.clearReview(bridge);
    bridge.state.workflowRecomputeSourceTaskId = '';
    bridge.state.workflowRecomputeSourceLayerId = '';
    bridge.state.selectedWorkflowKind = '';
  }

  async reselect(bridge: WorkflowStartPageBridge): Promise<void> {
    if (bridge.state.workflowInFlight || bridge.state.workflowRecomputeSourceTaskId !== '' ||
      bridge.state.workflowRecomputeSourceLayerId !== '') return;
    this.clearReview(bridge);
    await this.startSelected(bridge);
  }

  confirmDialog(bridge: WorkflowStartPageBridge): void {
    if (bridge.state.workflowRecomputeSourceTaskId !== '' ||
      bridge.state.workflowRecomputeSourceLayerId !== '') {
      void this.confirmRecompute(bridge);
    } else if (bridge.state.workflowPendingAssetSetId === '') {
      void this.startSelected(bridge);
    } else {
      void this.confirmSelected(bridge);
    }
  }

  private publishReview(state: WorkflowPageState, assetSet: AssetSet, label: string): boolean {
    const available = assetSet.assets.filter((item: WorkflowAsset): boolean => item.state === 'available');
    if (available.length === 0) return false;
    state.workflowPendingAssetSetId = assetSet.assetSetId;
    state.workflowReviewAssets = JSON.parse(JSON.stringify(assetSet.assets)) as WorkflowAsset[];
    state.workflowReviewRecommendedGroupId = assetSet.recommendedGroupId ?? '';
    state.workflowReviewGroupingSummary = assetSet.groupingRecommendationSummary ?? '';
    state.workflowReviewReferenceAssetId = assetSet.recommendedReferenceAssetId === ''
      ? available[0].assetId : assetSet.recommendedReferenceAssetId;
    const reference = available.filter((item: WorkflowAsset): boolean =>
      item.assetId === state.workflowReviewReferenceAssetId);
    state.workflowStatusMessage = reference.length === 0
      ? `已检查 ${available.length} 张${label}，请确认参与项`
      : `已检查 ${available.length} 张${label}，建议以 ${reference[0].displayName} 为参考`;
    if (state.workflowReviewGroupingSummary !== '') {
      state.workflowStatusMessage += `；${state.workflowReviewGroupingSummary}`;
    }
    return true;
  }

  private referenceAsset(assetSet: AssetSet, assetId: string): WorkflowAsset | undefined {
    for (let index = 0; index < assetSet.assets.length; index += 1) {
      if (assetSet.assets[index].assetId === assetId) return assetSet.assets[index];
    }
    return undefined;
  }

  private importedAsset(asset: WorkflowAsset): ImportedAsset {
    return {
      source: '文件',
      originalUri: asset.sourceUri,
      uri: asset.localUri,
      fileName: asset.displayName,
      extension: asset.extension,
      isRawCandidate: asset.isRaw,
      sizeText: formatEditorFileSize(asset.sizeBytes),
      sizeBytes: asset.sizeBytes,
      modifiedTimeText: asset.modifiedTimeSeconds > 0
        ? new Date(asset.modifiedTimeSeconds * 1000).toLocaleString()
        : '暂未读取',
      isOriginalPhoto: true,
      pixelWidth: asset.pixelWidth,
      pixelHeight: asset.pixelHeight
    };
  }
}
