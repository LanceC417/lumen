import { common } from '@kit.AbilityKit';
import { EditorSession } from '../models/EditorSession';
import { WorkflowJob, WorkflowTask } from '../models/LandscapeWorkflow';
import { AnalyticsController } from '../services/backend/AnalyticsController';
import {
  AnalyticsEventName,
  AnalyticsPropertyValue,
  resolveAnalyticsFailureCategory,
  resolveAnalyticsOutputKind,
  resolveAnalyticsWorkflowStage
} from '../services/backend/AnalyticsEventMath';
import { EditorSessionService } from '../services/editor/EditorSessionService';
import { ProjectHistoryRepositoryService } from '../services/project/ProjectHistoryRepositoryService';
import { ProjectRepositoryService } from '../services/project/ProjectRepositoryService';
import { ProjectWorkflowLifecycleService } from '../services/project/ProjectWorkflowLifecycleService';
import { WorkflowExecutionService } from '../services/workflow/WorkflowExecutionService';
import { WorkflowJobService } from '../services/workflow/WorkflowJobService';
import {
  hasWorkflowImageSequence,
  primaryWorkflowImageArtifact,
  primaryWorkflowVideoArtifact
} from '../services/workflow/WorkflowPresentationMath';
import { WorkflowResultDeliveryService } from '../services/workflow/WorkflowResultDeliveryService';
import { MAX_EDITOR_HISTORY_STEPS } from './IndexPageContracts';
import { WorkflowWorkbenchPageController } from './WorkflowWorkbenchPageController';
import {
  AppShellState,
  ProjectPageState,
  WorkflowPageState
} from './IndexPageState';

export interface WorkflowJobPageBridge {
  state: WorkflowPageState;
  projectState: ProjectPageState;
  shell: AppShellState;
  getContext: () => common.Context | undefined;
  getSession: () => EditorSession;
  gateWorkflow: () => boolean;
  openWorkbench: (job: WorkflowJob) => void;
  saveCurrentProject: () => Promise<void>;
  refreshProjects: () => void;
  updateSession: (session: EditorSession, recordHistory?: boolean) => void;
  latestHistory: () => EditorSession | undefined;
  historySnapshots: () => EditorSession[];
  historyCursor: () => number;
  pushHistory: (session: EditorSession) => void;
  replaceHistory: (snapshots: EditorSession[], cursor: number, session: EditorSession) => void;
  updateHistoryState: () => void;
  syncSelectedLayerDraft: (session: EditorSession) => void;
  documentSignature: (session: EditorSession) => string;
  workflowTitle: (job: WorkflowJob) => string;
  track: (name: AnalyticsEventName, properties: Record<string, AnalyticsPropertyValue>) => void;
  trackImageDeliveryFailure: (job: WorkflowJob, error: Error) => void;
}

/**
 * 工作流任务生命周期控制器。
 *
 * 页面只负责发起用户语义动作；轮询、崩溃恢复、结果交付、项目历史合并和任务状态机
 * 必须在同一控制器内串行维护，避免多个 Builder 或弹窗分别改写任务与项目快照。
 */
export class WorkflowJobPageController {
  private pollTimer: number = -1;
  private recoveryInFlight: boolean = false;
  private reconcileInFlight: boolean = false;
  private reconcileLastAtMs: number = 0;

  dispose(): void {
    if (this.pollTimer >= 0) clearInterval(this.pollTimer);
    this.pollTimer = -1;
  }

  /** 恢复被系统中止的项目删除和结果交付，所有步骤均设计为可重复执行。 */
  async recover(bridge: WorkflowJobPageBridge): Promise<void> {
    if (this.recoveryInFlight) return;
    const context = bridge.getContext();
    if (context === undefined) return;
    this.recoveryInFlight = true;
    try {
      const deletionReport = await ProjectWorkflowLifecycleService.reconcilePendingProjectDeletions(context);
      if (bridge.getSession().dirty) await bridge.saveCurrentProject();
      if (!bridge.getSession().dirty) {
        const deliveryReport = await WorkflowResultDeliveryService.reconcileSucceededImageOutputs(context, true);
        if (deliveryReport.attachedCount > 0) {
          this.publishProjectSnapshot(bridge, context, bridge.getSession().document.projectId);
        }
        if (deliveryReport.issues.length > 0) {
          bridge.state.workflowStatusMessage =
            `${deliveryReport.issues.length} 个合成结果尚未加入项目，可在任务菜单重试`;
        }
      }
      if (deletionReport.issues.length > 0) {
        bridge.projectState.importMessage = `${deletionReport.issues.length} 个项目仍在清理，将在下次启动继续`;
      }
      bridge.refreshProjects();
      bridge.state.workflowJobs = WorkflowJobService.listJobs(context);
    } catch (error) {
      bridge.state.workflowStatusMessage = `本地任务恢复失败：${WorkflowJobService.formatError(error as Error)}`;
    } finally {
      this.recoveryInFlight = false;
    }
  }

  refresh(bridge: WorkflowJobPageBridge): void {
    const context = bridge.getContext();
    if (context === undefined) return;
    try {
      bridge.state.workflowJobs = WorkflowJobService.listJobs(context);
      if (!bridge.state.workflowInFlight && !bridge.projectState.projectDeleteBusy && !this.recoveryInFlight) {
        void this.reconcile(bridge, false, false);
      }
    } catch (error) {
      bridge.state.workflowStatusMessage = `任务列表无法读取：${WorkflowJobService.formatError(error as Error)}`;
    }
  }

  /**
   * 轮询只做轻量、节流的当前项目对账。崩溃遗留的 pending 回执会恢复，
   * failed 回执只在用户明确点击重试时再次尝试。
   */
  async reconcile(bridge: WorkflowJobPageBridge, retryFailed: boolean = false,
    force: boolean = false): Promise<void> {
    const session = bridge.getSession();
    if (this.reconcileInFlight || this.recoveryInFlight || bridge.projectState.projectDeleteBusy || session.dirty) {
      return;
    }
    const now = Date.now();
    if (!force && now - this.reconcileLastAtMs < 1500) return;
    const context = bridge.getContext();
    if (context === undefined) return;
    const projectId = session.document.projectId;
    if (ProjectRepositoryService.loadProjectSnapshot(context, projectId) === undefined) return;
    this.reconcileInFlight = true;
    this.reconcileLastAtMs = now;
    try {
      const report = await WorkflowResultDeliveryService.reconcileSucceededImageOutputs(
        context,
        retryFailed,
        projectId
      );
      if (report.attachedCount > 0) {
        this.publishProjectSnapshot(bridge, context, projectId);
        bridge.refreshProjects();
        bridge.state.workflowStatusMessage = report.attachedCount === 1
          ? '已恢复 1 个合成结果到当前项目'
          : `已恢复 ${report.attachedCount} 个合成结果到当前项目`;
      }
      if (retryFailed && report.issues.length > 0) {
        bridge.state.workflowStatusMessage = `结果交付仍失败：${report.issues[0].message}`;
      }
    } catch (error) {
      if (retryFailed) {
        bridge.state.workflowStatusMessage = `结果交付失败：${WorkflowJobService.formatError(error as Error)}`;
      }
    } finally {
      this.reconcileInFlight = false;
    }
  }

  /** 将后台交付后的磁盘快照作为一个新的撤销节点发布到当前编辑会话。 */
  private publishProjectSnapshot(bridge: WorkflowJobPageBridge, context: common.Context, projectId: string): void {
    const current = bridge.getSession();
    if (current.dirty || current.document.projectId !== projectId) return;
    const saved = ProjectRepositoryService.loadProjectSnapshot(context, projectId);
    if (saved === undefined || bridge.documentSignature(saved) === bridge.documentSignature(current)) return;
    bridge.updateSession(saved, false);
    const latest = bridge.latestHistory();
    const latestSignature = latest === undefined ? '' : bridge.documentSignature(latest);
    if (latestSignature !== bridge.documentSignature(saved)) bridge.pushHistory(saved);
    bridge.syncSelectedLayerDraft(saved);
    bridge.projectState.importedAsset = saved.document.importedAsset;
    bridge.projectState.hasImportedAsset = saved.document.hasImportedAsset;
    bridge.projectState.hasLocalProject = true;
    try {
      ProjectHistoryRepositoryService.save(
        context,
        projectId,
        bridge.historySnapshots(),
        bridge.historyCursor()
      );
    } catch (_error) {
      bridge.shell.sessionRecoveredMessage = '合成结果已恢复，但撤销历史暂时无法写入';
    }
  }

  private beginPolling(bridge: WorkflowJobPageBridge): void {
    if (this.pollTimer >= 0) clearInterval(this.pollTimer);
    this.pollTimer = setInterval(() => this.refresh(bridge), 250);
  }

  private endPolling(bridge: WorkflowJobPageBridge): void {
    if (this.pollTimer >= 0) {
      clearInterval(this.pollTimer);
      this.pollTimer = -1;
    }
    this.refresh(bridge);
  }

  /**
   * 结果交付先保存当前编辑，再将输出挂入项目，最后合并撤销历史。
   * 任一步失败都保留任务输出，用户可从任务菜单安全重试。
   */
  private async writeResultToProject(bridge: WorkflowJobPageBridge, context: common.Context,
    job: WorkflowJob): Promise<void> {
    const task: WorkflowTask | undefined = WorkflowJobService.loadTask(context, job.taskId);
    if (task === undefined) throw new Error('处理结果已生成，但关联项目无法读取');
    if (bridge.getSession().document.projectId === task.projectId && bridge.getSession().dirty) {
      await bridge.saveCurrentProject();
      if (bridge.getSession().dirty) {
        throw new Error('当前项目尚未保存，合成结果已保留在任务中，请保存项目后重试交付');
      }
    }
    const delivery = await WorkflowResultDeliveryService.ensureWorkflowOutputAttached(context, job.jobId);
    const saved = ProjectRepositoryService.loadProject(context, task.projectId);
    if (saved === undefined) throw new Error('结果交付完成，但关联项目无法重新读取');
    const existingHistory = ProjectHistoryRepositoryService.load(context, task.projectId);
    const snapshots: EditorSession[] = [];
    if (existingHistory !== undefined) {
      const retainedCount = Math.min(existingHistory.cursor + 1, existingHistory.snapshots.length);
      for (let index = 0; index < retainedCount; index += 1) {
        snapshots.push(EditorSessionService.cloneSession(existingHistory.snapshots[index]));
      }
    }
    const latestSignature = snapshots.length === 0
      ? '' : bridge.documentSignature(snapshots[snapshots.length - 1]);
    if (latestSignature !== bridge.documentSignature(saved)) {
      snapshots.push(EditorSessionService.cloneSession(saved));
    }
    while (snapshots.length > MAX_EDITOR_HISTORY_STEPS) snapshots.shift();
    if (snapshots.length > 0) {
      ProjectHistoryRepositoryService.save(context, task.projectId, snapshots, snapshots.length - 1);
    }
    if (bridge.getSession().document.projectId === task.projectId) {
      bridge.updateSession(saved, false);
      bridge.replaceHistory(snapshots, snapshots.length - 1, saved);
      bridge.updateHistoryState();
      bridge.syncSelectedLayerDraft(saved);
      bridge.projectState.hasImportedAsset = true;
      bridge.projectState.hasLocalProject = true;
      bridge.projectState.importMessage = delivery.status === 'attached'
        ? `已加入合成结果：${bridge.workflowTitle(job)}`
        : `合成结果已在项目中：${bridge.workflowTitle(job)}`;
    }
    bridge.refreshProjects();
  }

  async retryDelivery(bridge: WorkflowJobPageBridge, job: WorkflowJob): Promise<void> {
    const context = bridge.getContext();
    if (context === undefined || bridge.state.workflowDeliveryBusyJobId !== '') return;
    if (job.status !== 'succeeded' || primaryWorkflowImageArtifact(job.outputs) === undefined) {
      bridge.state.workflowStatusMessage = '这个任务没有可加入项目的最终图像';
      return;
    }
    bridge.state.workflowDeliveryBusyJobId = job.jobId;
    bridge.state.workflowStatusMessage = '正在核对并加入合成结果';
    WorkflowWorkbenchPageController.feedback(bridge.state, job.jobId, bridge.state.workflowStatusMessage);
    try {
      await this.writeResultToProject(bridge, context, job);
      bridge.state.workflowStatusMessage = '合成结果已经安全加入项目';
    } catch (error) {
      bridge.state.workflowStatusMessage = `结果交付失败：${WorkflowJobService.formatError(error as Error)}`;
      bridge.trackImageDeliveryFailure(job, error as Error);
    } finally {
      bridge.state.workflowDeliveryBusyJobId = '';
      WorkflowWorkbenchPageController.feedback(bridge.state, job.jobId, bridge.state.workflowStatusMessage);
      this.refresh(bridge);
    }
  }

  async execute(bridge: WorkflowJobPageBridge, jobId: string): Promise<void> {
    if (!bridge.gateWorkflow()) return;
    const context = bridge.getContext();
    if (context === undefined) {
      bridge.state.workflowStatusMessage = '无法访问本地任务目录';
      return;
    }
    const startingJob = WorkflowJobService.loadJob(context, jobId);
    const trackingTask = startingJob === undefined
      ? undefined : WorkflowJobService.loadTask(context, startingJob.taskId);
    const trackingStartedAt = Date.now();
    if (startingJob !== undefined) {
      bridge.openWorkbench(startingJob);
      const properties: Record<string, AnalyticsPropertyValue> = {};
      properties['workflowKind'] = startingJob.workflowKind;
      properties['stage'] = 'preflight';
      properties['sourceCount'] = Math.max(1, trackingTask?.selectedAssetIds.length ?? 1);
      properties['outputKind'] = resolveAnalyticsOutputKind(
        startingJob.workflowKind, trackingTask?.parameters.timelapseOutputFormat);
      bridge.track('workflow_start', properties);
    }
    this.beginPolling(bridge);
    try {
      const result = await WorkflowExecutionService.executeJob(context, jobId);
      if (result.status === 'succeeded') {
        if (primaryWorkflowVideoArtifact(result.outputs) !== undefined) {
          bridge.state.workflowStatusMessage = '延时视频已完成，可在任务列表保存 MP4';
        } else if (hasWorkflowImageSequence(result.outputs)) {
          bridge.state.workflowStatusMessage = '延时 PNG 序列已完成，可在任务列表保存全部帧';
        } else {
          await this.writeResultToProject(bridge, context, result);
          bridge.state.workflowStatusMessage = `${bridge.workflowTitle(result)}已完成，结果已作为新图层加入原项目`;
        }
        const properties: Record<string, AnalyticsPropertyValue> = {};
        properties['workflowKind'] = result.workflowKind;
        properties['stage'] = resolveAnalyticsWorkflowStage(result.progress.phase);
        properties['sourceCount'] = Math.max(1, trackingTask?.selectedAssetIds.length ?? 1);
        properties['durationMs'] = Math.max(0, Date.now() - trackingStartedAt);
        properties['outputKind'] = resolveAnalyticsOutputKind(
          result.workflowKind, trackingTask?.parameters.timelapseOutputFormat);
        bridge.track('workflow_success', properties);
      } else if (result.status === 'failed') {
        bridge.state.workflowStatusMessage = result.failure === undefined
          ? '本机处理失败，请检查素材' : `处理失败：${result.failure.message}`;
        const properties: Record<string, AnalyticsPropertyValue> = {};
        properties['workflowKind'] = result.workflowKind;
        properties['stage'] = resolveAnalyticsWorkflowStage(result.failure?.phase ?? result.progress.phase);
        properties['failureCategory'] = resolveAnalyticsFailureCategory(result.failure?.code ?? '');
        properties['sourceCount'] = Math.max(1, trackingTask?.selectedAssetIds.length ?? 1);
        properties['durationMs'] = Math.max(0, Date.now() - trackingStartedAt);
        properties['outputKind'] = resolveAnalyticsOutputKind(
          result.workflowKind, trackingTask?.parameters.timelapseOutputFormat);
        bridge.track('workflow_failed', properties);
      } else if (result.status === 'paused') {
        bridge.state.workflowStatusMessage = '任务已安全暂停，可稍后继续处理';
      } else if (result.status === 'cancelled') {
        bridge.state.workflowStatusMessage = '任务已停止';
      } else {
        bridge.state.workflowStatusMessage = result.progress.message;
      }
    } catch (error) {
      bridge.state.workflowStatusMessage = `处理失败：${WorkflowJobService.formatError(error as Error)}`;
      if (startingJob !== undefined) {
        const currentJob = WorkflowJobService.loadJob(context, jobId);
        if (currentJob?.status === 'succeeded') {
          const successProperties: Record<string, AnalyticsPropertyValue> = {};
          successProperties['workflowKind'] = currentJob.workflowKind;
          successProperties['stage'] = resolveAnalyticsWorkflowStage(currentJob.progress.phase);
          successProperties['sourceCount'] = Math.max(1, trackingTask?.selectedAssetIds.length ?? 1);
          successProperties['durationMs'] = Math.max(0, Date.now() - trackingStartedAt);
          successProperties['outputKind'] = resolveAnalyticsOutputKind(
            currentJob.workflowKind, trackingTask?.parameters.timelapseOutputFormat);
          bridge.track('workflow_success', successProperties);
          const deliveryProperties: Record<string, AnalyticsPropertyValue> = {};
          deliveryProperties['workflowKind'] = currentJob.workflowKind;
          deliveryProperties['outputKind'] = resolveAnalyticsOutputKind(
            currentJob.workflowKind, trackingTask?.parameters.timelapseOutputFormat);
          deliveryProperties['stage'] = 'deliver';
          deliveryProperties['failureCategory'] = AnalyticsController.failureCategory(error as Error);
          bridge.track('delivery_failed', deliveryProperties);
        } else {
          const failureProperties: Record<string, AnalyticsPropertyValue> = {};
          failureProperties['workflowKind'] = startingJob.workflowKind;
          failureProperties['stage'] = 'runtime';
          failureProperties['failureCategory'] = AnalyticsController.failureCategory(error as Error);
          failureProperties['sourceCount'] = Math.max(1, trackingTask?.selectedAssetIds.length ?? 1);
          failureProperties['durationMs'] = Math.max(0, Date.now() - trackingStartedAt);
          failureProperties['outputKind'] = resolveAnalyticsOutputKind(
            startingJob.workflowKind, trackingTask?.parameters.timelapseOutputFormat);
          bridge.track('workflow_failed', failureProperties);
        }
      }
    } finally {
      WorkflowWorkbenchPageController.feedback(bridge.state, jobId, bridge.state.workflowStatusMessage);
      this.endPolling(bridge);
    }
  }

  async resume(bridge: WorkflowJobPageBridge, jobId: string): Promise<void> {
    if (!bridge.gateWorkflow()) return;
    const context = bridge.getContext();
    if (context === undefined) return;
    if (bridge.state.workflowInFlight) {
      bridge.state.workflowStatusMessage = '已有风光任务正在处理，请等待完成或先暂停';
      return;
    }
    bridge.state.workflowInFlight = true;
    try {
      const current = WorkflowJobService.loadJob(context, jobId);
      if (current === undefined) throw new Error('任务文件不存在');
      if (current.status !== 'ready') await WorkflowJobService.resumeJob(context, jobId);
      await this.execute(bridge, jobId);
    } catch (error) {
      bridge.state.workflowStatusMessage = `任务恢复失败：${WorkflowJobService.formatError(error as Error)}`;
    } finally {
      bridge.state.workflowInFlight = false;
      this.refresh(bridge);
    }
  }

  async rerun(bridge: WorkflowJobPageBridge, job: WorkflowJob): Promise<void> {
    if (!bridge.gateWorkflow()) return;
    const context = bridge.getContext();
    if (context === undefined) return;
    if (bridge.state.workflowInFlight) {
      bridge.state.workflowStatusMessage = '已有风光任务正在处理，请等待完成或先暂停';
      return;
    }
    bridge.state.workflowInFlight = true;
    bridge.state.workflowStatusMessage = '正在按已保存的素材、参考帧与参数重新处理';
    try {
      const bundle = await WorkflowJobService.rerunTask(context, job.taskId);
      this.refresh(bridge);
      await this.execute(bridge, bundle.job.jobId);
    } catch (error) {
      bridge.state.workflowStatusMessage = `重新处理失败：${WorkflowJobService.formatError(error as Error)}`;
    } finally {
      bridge.state.workflowInFlight = false;
      this.refresh(bridge);
    }
  }

  cancel(bridge: WorkflowJobPageBridge, jobId: string): void {
    const context = bridge.getContext();
    if (context === undefined) return;
    try {
      WorkflowJobService.requestCancel(context, jobId);
      bridge.state.workflowStatusMessage = '已请求停止任务';
      this.refresh(bridge);
    } catch (error) {
      bridge.state.workflowStatusMessage = `无法停止任务：${WorkflowJobService.formatError(error as Error)}`;
    }
  }

  pause(bridge: WorkflowJobPageBridge, jobId: string): void {
    const context = bridge.getContext();
    if (context === undefined) return;
    try {
      WorkflowJobService.requestPause(context, jobId);
      bridge.state.workflowStatusMessage = '将在当前安全检查点暂停';
      this.refresh(bridge);
    } catch (error) {
      bridge.state.workflowStatusMessage = `无法暂停任务：${WorkflowJobService.formatError(error as Error)}`;
    }
  }
}
