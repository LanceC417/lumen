import { common } from '@kit.AbilityKit';
import { EditorSession } from '../models/EditorSession';
import { ProjectMetadata } from '../models/ProjectStorage';
import { EditorSessionService } from '../services/editor/EditorSessionService';
import {
  ProjectLibraryController,
  ProjectLibraryRestoreResult,
  ProjectLibrarySaveResult
} from '../services/project/ProjectLibraryController';
import { RawProjectCoverRepairService } from '../services/project/RawProjectCoverRepairService';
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

  async save(bridge: ProjectPageBridge, silent: boolean = false): Promise<void> {
    const context = bridge.getContext();
    if (context === undefined) {
      bridge.shell.sessionRecoveredMessage = '保存失败：暂时无法访问本地项目存储';
      if (!silent) {
        bridge.openFailure('项目保存失败',
          `项目：${bridge.getSession().document.projectName}\n问题：${bridge.shell.sessionRecoveredMessage}`);
      }
      return;
    }
    try {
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
    } catch (error) {
      bridge.shell.sessionRecoveredMessage = ProjectLibraryController.formatError(error as Error);
      if (!silent) {
        bridge.chrome.editorStatusMessage = '项目保存失败，请检查存储空间后重试';
        bridge.openFailure('项目保存失败',
          `项目：${bridge.getSession().document.projectName}\n问题：${bridge.shell.sessionRecoveredMessage}`);
      }
    }
  }

  refresh(bridge: ProjectPageBridge, publishSummaryMessage: boolean = false): void {
    const context = bridge.getContext();
    if (context === undefined) return;
    try {
      bridge.state.projectSummaries = ProjectLibraryController.list(context);
      bridge.state.hasLocalProject = bridge.state.projectSummaries.length > 0;
      if (publishSummaryMessage) {
        bridge.state.importMessage = bridge.state.projectSummaries.length === 0
          ? '尚未导入文件' : `${bridge.state.projectSummaries.length} 个本地项目`;
      }
    } catch (error) {
      bridge.state.projectSummaries = [];
      bridge.state.hasLocalProject = false;
      bridge.shell.sessionRecoveredMessage = ProjectLibraryController.formatError(error as Error);
      bridge.openFailure('本地项目读取失败',
        `项目列表暂时无法恢复。\n问题：${bridge.shell.sessionRecoveredMessage}`, true);
    }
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

  restore(bridge: ProjectPageBridge, projectId?: string): boolean {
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
    const session = restored.session;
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
    bridge.chrome.editorDockGroup = session.activePanel === '图层' ? 'organize' : 'color';
    this.refresh(bridge);
    bridge.requestPreview(0);
    return true;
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

  async deleteCascade(bridge: ProjectPageBridge, projectId: string): Promise<void> {
    const context = bridge.getContext();
    if (context === undefined) {
      bridge.state.pendingDeleteProjectId = '';
      bridge.state.importMessage = '暂时无法删除项目，请重新打开应用后重试';
      return;
    }
    bridge.state.projectDeleteBusy = true;
    bridge.state.importMessage = '正在删除项目及其关联任务';
    try {
      const result = await ProjectLibraryController.deleteCascade(context, projectId);
      bridge.state.pendingDeleteProjectId = '';
      this.refresh(bridge);
      bridge.refreshWorkflowJobs();
      bridge.state.importMessage = `项目已删除 · ${result.deletedJobCount} 个任务 · ` +
        `${result.deletedAssetSetCount} 组素材 · ${result.deletedOutputCount} 个输出`;
      if (!bridge.state.hasLocalProject) {
        const blank = EditorSessionService.updateTool(EditorSessionService.createBlankSession(), '浏览');
        bridge.updateSession(blank, false);
        bridge.resetHistory(blank);
      }
    } catch (error) {
      bridge.state.pendingDeleteProjectId = '';
      bridge.state.importMessage = `项目删除失败：${ProjectLibraryController.formatError(error as Error)}`;
    } finally {
      bridge.state.projectDeleteBusy = false;
    }
  }

  formatDate(isoTime: string): string {
    return ProjectLibraryController.formatDate(isoTime);
  }
}
