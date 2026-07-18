import { common } from '@kit.AbilityKit';
import { LumenBatchExportQueueAction } from '../components/LumenBatchExportDialog';
import { BatchExportProgressUpdate, BatchExportQueue } from '../models/BatchExportContracts';
import { CanvasExportSettings } from '../models/CanvasExportContracts';
import { EditorSession } from '../models/EditorSession';
import { ImportService } from '../services/import/ImportService';
import { BatchExportService } from '../services/render/BatchExportService';
import {
  batchFailureDescription,
  batchProjectSelected,
  batchRequestedNames,
  selectedBatchProjects,
  upsertBatchQueue
} from '../services/render/BatchExportPresentationMath';
import {
  BatchExportPageState,
  ExportPageState,
  ProjectPageState
} from './IndexPageState';

export interface BatchExportPageBridge {
  state: BatchExportPageState;
  exportState: ExportPageState;
  projectState: ProjectPageState;
  getContext: () => common.Context | undefined;
  getSession: () => EditorSession;
  gate: () => boolean;
  refreshProjects: () => void;
  saveCurrentProject: () => Promise<void>;
  reportIssue: (title: string, description: string) => void;
}

/**
 * 批量导出页面控制器。
 * 队列的创建、恢复、暂停和删除形成一个完整生命周期，统一放在这里可避免页面遗漏刷新持久化状态。
 */
export class BatchExportPageController {
  refresh(bridge: BatchExportPageBridge): void {
    const context = bridge.getContext();
    if (context === undefined) {
      return;
    }
    try {
      bridge.state.batchExportQueues = BatchExportService.listQueues(context);
    } catch (error) {
      bridge.state.batchExportMessage = BatchExportService.formatError(error as Error);
    }
  }

  open(bridge: BatchExportPageBridge): void {
    if (!bridge.gate()) {
      return;
    }
    bridge.refreshProjects();
    this.refresh(bridge);
    bridge.state.batchExportMessage = '';
    const selected: string[] = [];
    const currentId = bridge.getSession().document.projectId;
    for (let index = 0; index < bridge.projectState.projectSummaries.length; index += 1) {
      if (bridge.projectState.projectSummaries[index].projectId === currentId) {
        selected.push(currentId);
        break;
      }
    }
    bridge.state.batchExportSelectedProjectIds = selected;
    bridge.state.showBatchExportDialog = true;
  }

  async start(bridge: BatchExportPageBridge): Promise<void> {
    if (!bridge.gate()) {
      return;
    }
    const context = bridge.getContext();
    if (context === undefined || bridge.state.batchExportBusy) {
      return;
    }
    const projects = selectedBatchProjects(
      bridge.projectState.projectSummaries,
      bridge.state.batchExportSelectedProjectIds
    );
    if (projects.length === 0) {
      bridge.state.batchExportMessage = '请至少选择一个已保存项目';
      return;
    }
    let currentSession = bridge.getSession();
    if (currentSession.dirty && batchProjectSelected(
      bridge.state.batchExportSelectedProjectIds, currentSession.document.projectId
    )) {
      await bridge.saveCurrentProject();
      currentSession = bridge.getSession();
      if (currentSession.dirty) {
        bridge.state.batchExportMessage = '当前项目尚未成功保存，不能加入批量导出';
        return;
      }
    }
    bridge.state.batchExportBusy = true;
    bridge.state.batchExportMessage = '请选择批量输出位置';
    try {
      const projectNames: string[] = [];
      const projectIds: string[] = [];
      for (let index = 0; index < projects.length; index += 1) {
        projectNames.push(projects[index].name);
        projectIds.push(projects[index].projectId);
      }
      const destinationUris = await ImportService.pickBatchExportDestinations(
        context, projectNames, bridge.state.batchExportFormat
      );
      if (destinationUris === undefined) {
        bridge.state.batchExportMessage = '已取消批量导出';
        return;
      }
      const settings: CanvasExportSettings = {
        format: bridge.state.batchExportFormat,
        quality: bridge.state.batchExportQuality,
        transparentBackground: bridge.state.batchExportFormat !== 'JPEG' &&
          bridge.exportState.exportTransparentBackground,
        metadataPolicy: bridge.exportState.exportKeepMetadata ? '保留基础信息' : '移除全部信息',
        colorProfile: bridge.state.batchExportFormat === 'TIFF' ? 'sRGB' : bridge.exportState.exportColorProfile,
        outputSharpening: bridge.exportState.exportOutputSharpening
      };
      const queue = BatchExportService.createQueueForProjectIds(
        context,
        projectIds,
        destinationUris,
        settings,
        batchRequestedNames(projects, bridge.state.batchExportFormat)
      );
      this.refresh(bridge);
      bridge.state.batchExportBusy = false;
      await this.run(bridge, queue.queueId, false);
    } catch (error) {
      bridge.state.batchExportMessage = BatchExportService.formatError(error as Error);
    } finally {
      bridge.state.batchExportBusy = false;
      this.refresh(bridge);
    }
  }

  private publishProgress(bridge: BatchExportPageBridge, progress: BatchExportProgressUpdate): void {
    bridge.state.batchExportMessage = progress.message;
    const context = bridge.getContext();
    if (context === undefined) {
      return;
    }
    const queue = BatchExportService.loadQueue(context, progress.queueId);
    if (queue !== undefined) {
      bridge.state.batchExportQueues = upsertBatchQueue(bridge.state.batchExportQueues, queue);
    }
  }

  async run(bridge: BatchExportPageBridge, queueId: string, resume: boolean): Promise<void> {
    const context = bridge.getContext();
    if (context === undefined) {
      return;
    }
    if (bridge.state.batchExportRunningQueueId !== '') {
      bridge.state.batchExportMessage = '已有批量队列正在执行，请等待完成或先暂停；同一时间只处理一个队列';
      return;
    }
    bridge.state.batchExportRunningQueueId = queueId;
    bridge.state.batchExportBusy = true;
    try {
      const finished = resume
        ? await BatchExportService.resumeQueue(context, queueId, (progress: BatchExportProgressUpdate): void => {
          this.publishProgress(bridge, progress);
        })
        : await BatchExportService.executeQueue(context, queueId, (progress: BatchExportProgressUpdate): void => {
          this.publishProgress(bridge, progress);
        });
      bridge.state.batchExportMessage = finished.progress.message;
    } catch (error) {
      bridge.state.batchExportMessage = BatchExportService.formatError(error as Error);
    } finally {
      bridge.state.batchExportRunningQueueId = '';
      bridge.state.batchExportBusy = false;
      this.refresh(bridge);
    }
  }

  private pause(bridge: BatchExportPageBridge, queueId: string): void {
    const context = bridge.getContext();
    if (context === undefined) return;
    try {
      const queue = BatchExportService.requestPause(context, queueId);
      bridge.state.batchExportMessage = `${queue.progress.message}；当前大文件完成后暂停`;
      this.refresh(bridge);
    } catch (error) {
      bridge.state.batchExportMessage = BatchExportService.formatError(error as Error);
    }
  }

  private cancel(bridge: BatchExportPageBridge, queueId: string): void {
    const context = bridge.getContext();
    if (context === undefined) return;
    try {
      const queue = BatchExportService.requestCancel(context, queueId);
      bridge.state.batchExportMessage = `${queue.progress.message}；当前大文件完成后停止`;
      this.refresh(bridge);
    } catch (error) {
      bridge.state.batchExportMessage = BatchExportService.formatError(error as Error);
    }
  }

  private retry(bridge: BatchExportPageBridge, queueId: string): void {
    const context = bridge.getContext();
    if (context === undefined || bridge.state.batchExportBusy) return;
    try {
      BatchExportService.retryIncomplete(context, queueId);
      void this.run(bridge, queueId, false);
    } catch (error) {
      bridge.state.batchExportMessage = BatchExportService.formatError(error as Error);
    }
  }

  private deleteQueue(bridge: BatchExportPageBridge, queueId: string): void {
    const context = bridge.getContext();
    if (context === undefined || bridge.state.batchExportBusy) return;
    try {
      BatchExportService.deleteQueue(context, queueId);
      this.refresh(bridge);
      bridge.state.batchExportMessage = '批量记录已删除，已生成的照片不会被删除';
    } catch (error) {
      bridge.state.batchExportMessage = BatchExportService.formatError(error as Error);
    }
  }

  handleQueueAction(bridge: BatchExportPageBridge, action: LumenBatchExportQueueAction,
    queueId: string): void {
    if (action === 'run') void this.run(bridge, queueId, false);
    else if (action === 'resume') void this.run(bridge, queueId, true);
    else if (action === 'pause') this.pause(bridge, queueId);
    else if (action === 'retry') this.retry(bridge, queueId);
    else if (action === 'cancel') this.cancel(bridge, queueId);
    else if (action === 'delete') this.deleteQueue(bridge, queueId);
    else {
      for (let index = 0; index < bridge.state.batchExportQueues.length; index += 1) {
        const queue: BatchExportQueue = bridge.state.batchExportQueues[index];
        if (queue.queueId === queueId) {
          bridge.reportIssue('批量导出失败', batchFailureDescription(queue.items));
          return;
        }
      }
    }
  }
}
