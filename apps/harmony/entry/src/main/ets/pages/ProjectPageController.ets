import { common } from '@kit.AbilityKit';
import { EditorSession } from '../models/EditorSession';
import { ProjectMetadata } from '../models/ProjectStorage';
import { EditorSessionService } from '../services/editor/EditorSessionService';
import { GROUP_LAYER_TYPE } from '../services/editor/LayerStructureMath';
import {
  ProjectLibraryController,
  ProjectLibraryRestoreResult,
  ProjectLibrarySaveResult
} from '../services/project/ProjectLibraryController';
import { RawProjectCoverRepairService } from '../services/project/RawProjectCoverRepairService';
import { CrashRecoveryService } from '../services/project/CrashRecoveryService';
import {
  ProjectWorkflowDeletionError,
  ProjectWorkflowLifecycleService
} from '../services/project/ProjectWorkflowLifecycleService';
import { EMPTY_RAW_RESULT } from './IndexPageContracts';
import {
  AppShellState,
  EditorChromePageState,
  ProjectPageState
} from './IndexPageState';

export interface ProjectPageBridge {
  state: ProjectPageState;
  shell: AppShellState;
  chrome: EditorChromePageState;
  getContext: () => common.Context | undefined;
  getSession: () => EditorSession;
  historySnapshots: () => EditorSession[];
  historyCursor: () => number;
  updateSession: (session: EditorSession, recordHistory?: boolean) => void;
  replaceCurrentHistory: (session: EditorSession) => void;
  replaceHistory: (snapshots: EditorSession[], cursor: number, session: EditorSession) => void;
  updateHistoryState: () => void;
  resetHistory: (session: EditorSession) => void;
  syncSelectedLayerDraft: (session: EditorSession) => void;
  refreshWorkflowJobs: () => void;
  requestPreview: (delay?: number) => void;
  openFailure: (title: string, description: string, crash?: boolean) => void;
}

/**
 * 项目页面控制器。
 * 项目正文、撤销历史、首页摘要和级联删除按同一事务顺序发布，避免页面出现半恢复状态。
 */
export class ProjectPageController {
  private coverRepairInFlight: boolean = false;
  private deleteUndoTimer: number = -1;

  async save(bridge: ProjectPageBridge, silent: boolean = false): Promise<void> {
    bridge.chrome.projectSavePhase = 'saving';
    const context = bridge.getContext();
    if (context === undefined) {
      bridge.shell.sessionRecoveredMessage = '保存失败：暂时无法访问本地项目存储';
      if (!silent) {
        bridge.openFailure('项目保存失败',
          `项目：${bridge.getSession().document.projectName}\n问题：${bridge.shell.sessionRecoveredMessage}`);
      }
      bridge.chrome.projectSavePhase = 'failed';
      return;
    }
    let deletionBlocked = false;
    try {
      // 自动保存也经过此入口。删除事务未完成时，旧异步快照不可把同 ID 项目重新创建。
      deletionBlocked = ProjectWorkflowLifecycleService.isProjectSaveBlocked(context, bridge.getSession().document.projectId);
      if (deletionBlocked) {
        throw new Error('此项目已进入删除流程，不能继续保存；请重试删除或新建项目');
      }
      const result: ProjectLibrarySaveResult = ProjectLibraryController.save(context, {
        session: bridge.getSession(),
        historySnapshots: bridge.historySnapshots(),
        historyCursor: bridge.historyCursor()
      });
      bridge.updateSession(result.session, false);
      bridge.replaceCurrentHistory(result.session);
      bridge.updateHistoryState();
      bridge.shell.sessionRecoveredMessage = result.historySaved
        ? `已保存：${result.session.document.projectName}`
        : '项目已保存，但撤销历史暂时无法写入';
      this.refresh(bridge);
      if (!silent) bridge.chrome.editorStatusMessage = '项目已保存到本机';
      bridge.state.hasLocalProject = true;
      bridge.chrome.projectSavePhase = 'saved';
    } catch (error) {
      bridge.shell.sessionRecoveredMessage = ProjectLibraryController.formatError(error as Error);
      if (!silent) {
        bridge.chrome.editorStatusMessage = deletionBlocked
          ? bridge.shell.sessionRecoveredMessage : '项目保存失败，请检查存储空间后重试';
        bridge.openFailure('项目保存失败',
          `项目：${bridge.getSession().document.projectName}\n问题：${bridge.shell.sessionRecoveredMessage}`);
      }
      bridge.chrome.projectSavePhase = 'failed';
    }
  }

  refresh(bridge: ProjectPageBridge, publishSummaryMessage: boolean = false): void {
    const context = bridge.getContext();
    if (context === undefined) return;
    try {
      const summaries = ProjectLibraryController.list(context);
      bridge.state.projectSummaries = bridge.state.undoDeleteProjectId === ''
        ? summaries
        : summaries.filter((project: ProjectMetadata): boolean =>
          project.projectId !== bridge.state.undoDeleteProjectId);
      bridge.state.hasLocalProject = bridge.state.projectSummaries.length > 0;
      this.refreshCrashRecovery(bridge, context);
      if (publishSummaryMessage) {
        bridge.state.importMessage = bridge.state.projectSummaries.length === 0
          ? '尚未导入文件' : `${bridge.state.projectSummaries.length} 个本地项目`;
      }
    } catch (error) {
      bridge.state.projectSummaries = [];
      bridge.state.hasLocalProject = false;
      this.clearRecoveryState(bridge);
      bridge.shell.sessionRecoveredMessage = ProjectLibraryController.formatError(error as Error);
      bridge.openFailure('本地项目读取失败',
        `项目列表暂时无法恢复。\n问题：${bridge.shell.sessionRecoveredMessage}`, true);
    }
  }

  dismissCrashRecovery(bridge: ProjectPageBridge): void {
    const context = bridge.getContext();
    if (context !== undefined) CrashRecoveryService.clear(context);
    this.clearRecoveryState(bridge);
  }

  private refreshCrashRecovery(bridge: ProjectPageBridge, context: common.Context): void {
    const marker = CrashRecoveryService.load(context);
    const recent = bridge.state.projectSummaries.length === 0 ? undefined : bridge.state.projectSummaries[0];
    if (marker === undefined) {
      this.clearRecoveryState(bridge);
      return;
    }
    if (recent === undefined) {
      CrashRecoveryService.clear(context);
      this.clearRecoveryState(bridge);
      return;
    }
    bridge.state.recoveryProjectId = recent.projectId;
    bridge.state.recoveryProjectName = recent.name;
    bridge.state.recoveryOccurredAt = new Date(marker.occurredAt).toLocaleString();
  }

  private clearRecoveryState(bridge: ProjectPageBridge): void {
    bridge.state.recoveryProjectId = '';
    bridge.state.recoveryProjectName = '';
    bridge.state.recoveryOccurredAt = '';
  }

  async repairMissingRawCovers(bridge: ProjectPageBridge): Promise<void> {
    if (this.coverRepairInFlight) return;
    const context = bridge.getContext();
    if (context === undefined) return;
    this.coverRepairInFlight = true;
    try {
      const repaired = await RawProjectCoverRepairService.repair(context, bridge.state.projectSummaries);
      if (repaired > 0) this.refresh(bridge);
    } finally {
      this.coverRepairInFlight = false;
    }
  }

  visible(bridge: ProjectPageBridge): ProjectMetadata[] {
    return ProjectLibraryController.filter(bridge.state.projectSummaries, bridge.state.projectSearchQuery);
  }

  restore(bridge: ProjectPageBridge, projectId?: string, requestedLayerId?: string): boolean {
    const context = bridge.getContext();
    if (context === undefined) return false;
    this.refresh(bridge);
    const targetProjectId = projectId === undefined
      ? (bridge.state.projectSummaries.length > 0 ? bridge.state.projectSummaries[0].projectId : '')
      : projectId;
    if (targetProjectId === '') {
      bridge.shell.sessionRecoveredMessage = '本机还没有项目';
      return false;
    }
    const restored: ProjectLibraryRestoreResult | undefined =
      ProjectLibraryController.restore(context, targetProjectId);
    if (restored === undefined) {
      bridge.shell.sessionRecoveredMessage = '项目无法读取';
      bridge.openFailure('项目恢复失败',
        `项目标识：${targetProjectId}\n问题：${bridge.shell.sessionRecoveredMessage}`, true);
      this.refresh(bridge);
      return false;
    }
    let session = restored.session;
    if (requestedLayerId !== undefined && !session.document.layers.some((layer): boolean => layer.id === requestedLayerId)) {
      bridge.shell.sessionRecoveredMessage = '指定成片图层已不存在，请返回任务工作台重试加入项目';
      return false;
    }
    const preferredLayerId = requestedLayerId ?? ProjectPageController.preferredBasicAdjustmentLayerId(session);
    if (preferredLayerId !== session.selectedLayerId) {
      session = EditorSessionService.updateSelectedLayer(session, preferredLayerId);
    }
    bridge.updateSession(session, false);
    bridge.syncSelectedLayerDraft(session);
    if (restored.history === undefined) {
      bridge.resetHistory(session);
    } else {
      bridge.replaceHistory(restored.history.snapshots, restored.history.cursor, session);
      bridge.updateHistoryState();
    }
    bridge.shell.sessionRecoveredMessage = `已恢复本地会话：${session.document.projectName}`;
    bridge.state.hasLocalProject = true;
    bridge.state.hasImportedAsset = session.document.hasImportedAsset;
    bridge.state.importedAsset = session.document.importedAsset;
    bridge.state.importMessage = session.document.hasImportedAsset
      ? `最近素材：${session.document.importedAsset.fileName}`
      : '空白项目尚未导入素材';
    bridge.chrome.editorDockGroup = 'adjust';
    bridge.chrome.editorAdjustSection = 'tone';
    bridge.chrome.projectSavePhase = 'saved';
    this.refresh(bridge);
    bridge.requestPreview(0);
    if (restored.presentationRepaired) {
      bridge.chrome.editorStatusMessage = '已自动恢复完整画面，旧版异常视图已修复';
      void this.save(bridge, true);
    }
    return true;
  }

  private static preferredBasicAdjustmentLayerId(session: EditorSession): string {
    const selectedIndex = session.document.layers.findIndex(
      (layer): boolean => layer.id === session.selectedLayerId
    );
    if (selectedIndex >= 0) {
      const selected = session.document.layers[selectedIndex];
      if (selected.type !== GROUP_LAYER_TYPE && selected.assetUri.trim() !== '') return selected.id;
    }
    for (let index = session.document.layers.length - 1; index >= 0; index -= 1) {
      const layer = session.document.layers[index];
      if (layer.visible && layer.type !== 'RAW' && layer.type !== GROUP_LAYER_TYPE && layer.assetUri.trim() !== '') {
        return layer.id;
      }
    }
    return session.selectedLayerId;
  }

  duplicate(bridge: ProjectPageBridge, projectId: string): void {
    const context = bridge.getContext();
    if (context === undefined) {
      bridge.state.importMessage = '暂时无法复制项目，请重新打开应用后重试';
      return;
    }
    try {
      const duplicated = ProjectLibraryController.duplicate(context, projectId);
      this.refresh(bridge);
      bridge.state.importMessage = duplicated === undefined ? '项目复制失败' : `已创建“${duplicated.name}”`;
    } catch (error) {
      bridge.state.importMessage = `项目复制失败：${ProjectLibraryController.formatError(error as Error)}`;
    }
  }

  rename(bridge: ProjectPageBridge, projectId: string, name: string): void {
    const context = bridge.getContext();
    if (context === undefined) {
      bridge.state.importMessage = '暂时无法重命名项目';
      return;
    }
    try {
      const renamed = ProjectLibraryController.rename(context, projectId, name);
      this.refresh(bridge);
      bridge.state.importMessage = renamed === undefined ? '项目重命名失败' : `已重命名为“${renamed.name}”`;
    } catch (error) {
      bridge.state.importMessage = `重命名失败：${ProjectLibraryController.formatError(error as Error)}`;
    }
  }

  async deleteCascade(bridge: ProjectPageBridge, projectId: string): Promise<void> {
    if (bridge.state.projectDeleteBusy) return;
    const context = bridge.getContext();
    if (context === undefined) {
      bridge.state.pendingDeleteProjectId = '';
      bridge.state.importMessage = '暂时无法删除项目，请重新打开应用后重试';
      return;
    }
    if (bridge.state.undoDeleteProjectId !== '') this.undoDelete(bridge, false);
    const target = bridge.state.projectSummaries.find(
      (project: ProjectMetadata): boolean => project.projectId === projectId
    );
    bridge.state.pendingDeleteProjectId = '';
    bridge.state.undoDeleteProjectId = projectId;
    bridge.state.undoDeleteProjectName = target === undefined ? '项目' : target.name;
    this.refresh(bridge);
    bridge.state.importMessage = `已从项目列表移除“${bridge.state.undoDeleteProjectName}”` +
      ' · 8 秒内可撤销 · 原始照片未删除';
    const pendingId = projectId;
    this.deleteUndoTimer = setTimeout((): void => {
      void this.commitDelete(bridge, pendingId);
    }, 8000);
  }

  undoDelete(bridge: ProjectPageBridge, publishMessage: boolean = true): void {
    // 8 秒撤销窗口结束后，级联删除已经进入文件事务，不能再声称已撤销。
    if (bridge.state.undoDeleteProjectId === '' || bridge.state.projectDeleteBusy) return;
    if (this.deleteUndoTimer >= 0) clearTimeout(this.deleteUndoTimer);
    this.deleteUndoTimer = -1;
    const projectName = bridge.state.undoDeleteProjectName;
    bridge.state.undoDeleteProjectId = '';
    bridge.state.undoDeleteProjectName = '';
    this.refresh(bridge);
    if (publishMessage) {
      bridge.state.importMessage = `已撤销删除“${projectName}” · 项目和原始照片均未更改`;
    }
  }

  private async commitDelete(bridge: ProjectPageBridge, projectId: string): Promise<void> {
    if (bridge.state.undoDeleteProjectId !== projectId) return;
    const context = bridge.getContext();
    if (context === undefined) {
      bridge.state.undoDeleteProjectId = '';
      bridge.state.undoDeleteProjectName = '';
      bridge.state.importMessage = '删除未完成：暂时无法访问本地存储，项目仍然安全';
      return;
    }
    bridge.state.projectDeleteBusy = true;
    bridge.state.importMessage = '正在安全删除 Lumen 项目 · 原始照片不会被删除';
    try {
      const result = await ProjectLibraryController.deleteCascade(context, projectId);
      bridge.state.undoDeleteProjectId = '';
      bridge.state.undoDeleteProjectName = '';
      this.refresh(bridge);
      bridge.refreshWorkflowJobs();
      bridge.state.importMessage = `项目已删除 · ${result.deletedJobCount} 个任务 · ` +
        `${result.deletedAssetSetCount} 组素材 · ${result.deletedOutputCount} 个输出`;
      this.retireDeletedSession(bridge, projectId);
    } catch (error) {
      bridge.state.undoDeleteProjectId = '';
      bridge.state.undoDeleteProjectName = '';
      this.refresh(bridge);
      if (error instanceof ProjectWorkflowDeletionError && error.projectId === projectId) {
        if (error.projectState === 'deleted') this.retireDeletedSession(bridge, projectId);
        bridge.refreshWorkflowJobs();
        bridge.state.importMessage = ProjectLibraryController.formatError(error as Error);
      } else {
        bridge.state.importMessage = `项目删除失败：${ProjectLibraryController.formatError(error as Error)}`;
      }
    } finally {
      this.deleteUndoTimer = -1;
      bridge.state.projectDeleteBusy = false;
    }
  }

  private retireDeletedSession(bridge: ProjectPageBridge, projectId: string): void {
    // 等待删除时可能已打开 B 或新建未保存 C；完成/部分失败都只能收起被删 A 的会话。
    if (bridge.getSession().document.projectId !== projectId) return;
    const blank = EditorSessionService.updateTool(EditorSessionService.createBlankSession(), '浏览');
    bridge.updateSession(blank, false);
    bridge.resetHistory(blank);
    bridge.syncSelectedLayerDraft(blank);
    bridge.state.hasImportedAsset = blank.document.hasImportedAsset;
    bridge.state.importedAsset = blank.document.importedAsset;
    bridge.state.rawProbeResult = EMPTY_RAW_RESULT;
    bridge.state.rawProbeMessage = '导入素材后可读取照片信息';
    bridge.state.rawProbeRevision += 1;
    bridge.requestPreview(0);
  }

  formatDate(isoTime: string): string {
    return ProjectLibraryController.formatDate(isoTime);
  }
}
