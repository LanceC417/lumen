import { common } from '@kit.AbilityKit';
import { EditorSession } from '../../models/EditorSession';
import { ProjectHistoryState } from '../../models/ProjectHistory';
import { ProjectMetadata } from '../../models/ProjectStorage';
import { EditorSessionService } from '../editor/EditorSessionService';
import { singlePhotoCanvasRepairLayerId } from '../editor/CanvasPresentationRepairMath';
import { ProjectWorkflowDeletionResult } from '../../models/ProjectWorkflowDeletion';
import { ProjectHistoryRepositoryService } from './ProjectHistoryRepositoryService';
import { ProjectRepositoryService } from './ProjectRepositoryService';
import { ProjectWorkflowLifecycleService } from './ProjectWorkflowLifecycleService';

export interface ProjectLibrarySaveRequest {
  session: EditorSession;
  historySnapshots: EditorSession[];
  historyCursor: number;
}

export interface ProjectLibrarySaveResult {
  session: EditorSession;
  historySaved: boolean;
}

export interface ProjectLibraryRestoreResult {
  session: EditorSession;
  history: ProjectHistoryState | undefined;
  presentationRepaired: boolean;
}

/**
 * 项目库应用控制器。
 *
 * 页面只负责决定何时显示成功、失败和确认弹窗；项目正文、撤销历史以及关联工作流
 * 的读写顺序统一收口在这里。这样新人修改首页卡片时，不需要同时理解仓储文件格式，
 * 修改仓储恢复策略时也不会碰到 ArkUI 响应式状态。
 */
export class ProjectLibraryController {
  static list(context: common.Context): ProjectMetadata[] {
    return ProjectRepositoryService.listProjects(context);
  }

  static filter(projects: ProjectMetadata[], query: string): ProjectMetadata[] {
    const normalizedQuery = query.trim().toLowerCase();
    if (normalizedQuery === '') {
      return projects;
    }
    return projects.filter((project: ProjectMetadata): boolean => {
      return project.name.toLowerCase().indexOf(normalizedQuery) >= 0;
    });
  }

  /**
   * 先保存项目正文，再尝试保存撤销历史。历史失败不会把已经落盘的项目误报为失败；
   * 调用方会通过 historySaved 给用户一条降级提示。
   */
  static save(context: common.Context, request: ProjectLibrarySaveRequest): ProjectLibrarySaveResult {
    const savedSession = EditorSessionService.markSaved(request.session);
    ProjectRepositoryService.saveProject(context, savedSession);
    let historySaved = true;
    try {
      // 历史控制器会在调用返回后更新内存节点；落盘时必须先用已保存版本替换
      // 当前游标，避免项目正文是 dirty=false、同一时刻的历史节点却仍是 dirty=true。
      const historySnapshots = request.historySnapshots.slice();
      if (request.historyCursor >= 0 && request.historyCursor < historySnapshots.length) {
        historySnapshots[request.historyCursor] = savedSession;
      }
      ProjectHistoryRepositoryService.save(
        context,
        savedSession.document.projectId,
        historySnapshots,
        request.historyCursor
      );
    } catch (_historyError) {
      historySaved = false;
    }
    return { session: savedSession, historySaved };
  }

  /**
   * 恢复时集中完成旧画布迁移、工具回退和历史快照迁移。返回值仍是普通数据，
   * 页面可以一次性发布到 ArkUI，避免恢复过程中出现横竖方向或图层状态的中间帧。
   */
  static restore(context: common.Context, projectId: string): ProjectLibraryRestoreResult | undefined {
    const storedSession = ProjectRepositoryService.loadProject(context, projectId);
    if (storedSession === undefined) {
      return undefined;
    }
    const storedViewport = storedSession.viewport;
    const viewportRepaired = Math.abs(storedViewport.zoom - 1) > 0.0001 ||
      Math.abs(storedViewport.offsetX) > 0.0001 || Math.abs(storedViewport.offsetY) > 0.0001 ||
      Math.abs(storedViewport.rotation) > 0.0001;
    const presentationRepaired = singlePhotoCanvasRepairLayerId(storedSession.document.layers) !== '' ||
      viewportRepaired;
    const migratedSession = EditorSessionService.normalizeCanvasLayout(storedSession);
    let session = migratedSession.activeTool === '移动'
      ? EditorSessionService.updateTool(migratedSession, '浏览')
      : migratedSession;
    const panel = session.activePanel === '' || session.activePanel === '属性'
      ? '检查器' : session.activePanel;
    session = EditorSessionService.updateActivePanel(session, panel);

    const storedHistory = ProjectHistoryRepositoryService.load(context, projectId);
    if (storedHistory === undefined) {
      return { session, history: undefined, presentationRepaired };
    }
    const snapshots: EditorSession[] = [];
    for (let index = 0; index < storedHistory.snapshots.length; index += 1) {
      snapshots.push(EditorSessionService.normalizeCanvasLayout(storedHistory.snapshots[index]));
    }
    return {
      session,
      history: {
        snapshots,
        cursor: storedHistory.cursor
      },
      presentationRepaired
    };
  }

  static duplicate(context: common.Context, projectId: string): ProjectMetadata | undefined {
    return ProjectRepositoryService.duplicateProject(context, projectId);
  }

  static rename(context: common.Context, projectId: string, requestedName: string): ProjectMetadata | undefined {
    const name = requestedName.trim().replace(/[\\/:*?"<>|]/g, '-').substring(0, 80);
    if (name === '') throw new Error('项目名称不能为空');
    const restored = ProjectLibraryController.restore(context, projectId);
    if (restored === undefined) return undefined;
    restored.session.document.projectName = name;
    const snapshots = restored.history === undefined ? [restored.session] : restored.history.snapshots;
    const cursor = restored.history === undefined ? 0 : restored.history.cursor;
    for (let index = 0; index < snapshots.length; index += 1) {
      snapshots[index].document.projectName = name;
    }
    ProjectLibraryController.save(context, {
      session: restored.session,
      historySnapshots: snapshots,
      historyCursor: cursor
    });
    const projects = ProjectLibraryController.list(context);
    return projects.find((project: ProjectMetadata): boolean => project.projectId === projectId);
  }

  static deleteCascade(context: common.Context,
    projectId: string): Promise<ProjectWorkflowDeletionResult> {
    return ProjectWorkflowLifecycleService.deleteProjectCascade(context, projectId);
  }

  static formatDate(isoTime: string): string {
    const timestamp = Date.parse(isoTime);
    return Number.isFinite(timestamp) ? new Date(timestamp).toLocaleDateString() : '';
  }

  static formatError(error: Error): string {
    return ProjectRepositoryService.formatError(error);
  }
}
