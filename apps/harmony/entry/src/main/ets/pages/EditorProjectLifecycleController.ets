import { common } from '@kit.AbilityKit';
import { EditorSession } from '../models/EditorSession';
import { ImportedAsset } from '../models/ImportedAsset';
import { EditorSessionService } from '../services/editor/EditorSessionService';
import { ImportService } from '../services/import/ImportService';
import {
  EMPTY_IMPORTED_ASSET,
  EMPTY_RAW_RESULT
} from './IndexPageContracts';
import {
  AppShellState,
  EditorChromePageState,
  ProjectPageState
} from './IndexPageState';
import { EditorPageQuery } from './EditorPageQuery';

export interface EditorProjectLifecycleBridge {
  shell: AppShellState;
  project: ProjectPageState;
  chrome: EditorChromePageState;
  getSession: () => EditorSession;
  getContext: () => common.Context | undefined;
  getView: () => string;
  setView: (view: string) => void;
  gateCreateProject: () => boolean;
  gateAddLayer: () => boolean;
  updateSession: (session: EditorSession, recordHistory?: boolean) => void;
  resetHistory: (session: EditorSession) => void;
  syncDraft: (session: EditorSession) => void;
  refreshProjects: (silent?: boolean) => void;
  repairRawCovers: () => Promise<void>;
  restoreProject: (projectId: string, preferredLayerId?: string) => boolean;
  saveProject: (silent?: boolean) => Promise<void>;
  prepareRawDisplay: (sourceUri: string, fileName: string) => Promise<void>;
  trackProjectCreate: (source: string, width: number, height: number) => void;
}

/** 项目页面路由与项目创建事务控制器。 */
export class EditorProjectLifecycleController {
  openHome(bridge: EditorProjectLifecycleBridge): void {
    if (bridge.getSession().dirty) {
      bridge.shell.showLeaveProjectDialog = true;
      return;
    }
    bridge.setView(bridge.project.projectReturnView === 'projects' ? 'projects' : 'home');
    bridge.refreshProjects(true);
    void bridge.repairRawCovers();
  }

  openProjects(bridge: EditorProjectLifecycleBridge): void {
    bridge.setView('projects');
    bridge.refreshProjects();
  }

  openRecent(bridge: EditorProjectLifecycleBridge): void {
    if (!bridge.project.hasLocalProject || bridge.project.projectSummaries.length === 0) {
      bridge.project.importMessage = '还没有最近项目，请先导入照片或新建画布';
      return;
    }
    this.openProject(bridge, bridge.project.projectSummaries[0].projectId);
  }

  openProject(bridge: EditorProjectLifecycleBridge, projectId: string, preferredLayerId?: string): boolean {
    const originView = bridge.getView();
    if (!bridge.restoreProject(projectId, preferredLayerId)) {
      bridge.project.importMessage = '项目无法打开，文件可能已移动或损坏';
      return false;
    }
    bridge.chrome.editorInspectorVisible = true;
    if (originView === 'home' || originView === 'projects') bridge.project.projectReturnView = originView;
    bridge.chrome.editorDockGroup = 'adjust';
    bridge.chrome.editorAdjustSection = 'tone';
    bridge.setView('editor');
    const session = bridge.getSession();
    const selected = EditorPageQuery.layer(session, session.selectedLayerId);
    if (selected !== undefined && selected.type === 'RAW' &&
      (selected.displayAssetUri === undefined || selected.displayAssetUri.trim() === '')) {
      void bridge.prepareRawDisplay(
        selected.assetUri,
        selected.rawSourceFileName === undefined ? selected.name : selected.rawSourceFileName
      );
    } else if (selected !== undefined && selected.type !== 'RAW' && selected.assetUri.trim() !== '') {
      void this.repairDisplayProxy(
        bridge,
        selected.id,
        selected.assetUri,
        selected.displayAssetUri === undefined ? '' : selected.displayAssetUri
      );
    }
    return true;
  }

  private async repairDisplayProxy(bridge: EditorProjectLifecycleBridge,
    layerId: string, sourceUri: string, displayUri: string): Promise<void> {
    const context = bridge.getContext();
    if (context === undefined) return;
    try {
      const upgraded = await ImportService.upgradeDisplayProxyIfNeeded(context, sourceUri, displayUri);
      if (upgraded === undefined) return;
      const current = EditorPageQuery.layer(bridge.getSession(), layerId);
      if (current === undefined || current.assetUri !== sourceUri) return;
      bridge.updateSession(EditorSessionService.setLayerDisplayAssetUri(
        bridge.getSession(), layerId, upgraded
      ), false);
      bridge.chrome.editorStatusMessage = '已升级为适配 Pad 的清晰预览';
      await bridge.saveProject(true);
    } catch (_error) {
      // 保留可用的旧代理，画质升级失败不能阻断用户继续编辑。
    }
  }

  discardAndOpenHome(bridge: EditorProjectLifecycleBridge): void {
    bridge.shell.showLeaveProjectDialog = false;
    bridge.restoreProject(bridge.getSession().document.projectId);
    bridge.setView(bridge.project.projectReturnView === 'projects' ? 'projects' : 'home');
  }

  async saveAndOpenHome(bridge: EditorProjectLifecycleBridge): Promise<void> {
    await bridge.saveProject();
    if (!bridge.getSession().dirty) {
      bridge.shell.showLeaveProjectDialog = false;
      bridge.setView(bridge.project.projectReturnView === 'projects' ? 'projects' : 'home');
    }
  }

  openNewCanvas(bridge: EditorProjectLifecycleBridge): void {
    if (!bridge.gateCreateProject()) return;
    bridge.shell.newCanvasMessage = '';
    bridge.shell.showNewCanvasDialog = true;
  }

  createBlank(bridge: EditorProjectLifecycleBridge, width: number, height: number, profile: string): void {
    try {
      const newSession = EditorSessionService.updateTool(
        EditorSessionService.createBlankSession(Math.round(width), Math.round(height), profile),
        '浏览'
      );
      bridge.updateSession(newSession, false);
      bridge.resetHistory(newSession);
      bridge.syncDraft(newSession);
      bridge.chrome.editorStatusMessage =
        `已创建 ${newSession.document.width} × ${newSession.document.height} 空白项目`;
      bridge.project.importedAsset = EMPTY_IMPORTED_ASSET;
      bridge.project.hasImportedAsset = false;
      bridge.project.importMessage = '空白项目尚未导入素材';
      bridge.project.rawProbeResult = EMPTY_RAW_RESULT;
      bridge.project.rawProbeMessage = '导入素材后可读取照片信息';
      bridge.project.hasLocalProject = true;
      bridge.shell.showNewCanvasDialog = false;
      bridge.chrome.editorInspectorVisible = true;
      bridge.chrome.editorDockGroup = 'adjust';
      bridge.project.projectReturnView = bridge.getView() === 'projects' ? 'projects' : 'home';
      bridge.setView('editor');
      void bridge.saveProject();
      bridge.trackProjectCreate('blank', newSession.document.width, newSession.document.height);
    } catch (error) {
      bridge.shell.newCanvasMessage = (error as Error).message;
    }
  }

  canImport(bridge: EditorProjectLifecycleBridge): boolean {
    if (bridge.getView() === 'home' || bridge.getView() === 'projects') return bridge.gateCreateProject();
    if (bridge.getView() === 'editor') return bridge.gateAddLayer();
    return true;
  }

  createFromAsset(bridge: EditorProjectLifecycleBridge, asset: ImportedAsset): void {
    const createdSession = EditorSessionService.updateTool(
      EditorSessionService.createSessionFromAsset(asset), '浏览'
    );
    bridge.updateSession(createdSession, false);
    bridge.resetHistory(createdSession);
    bridge.syncDraft(createdSession);
    bridge.chrome.editorStatusMessage = `已用 ${asset.fileName} 创建编辑项目`;
    bridge.project.hasLocalProject = true;
    bridge.chrome.editorInspectorVisible = true;
    bridge.chrome.editorDockGroup = 'adjust';
    bridge.project.projectReturnView = bridge.getView() === 'projects' ? 'projects' : 'home';
    bridge.setView('editor');
    void bridge.saveProject();
  }

  appendAsset(bridge: EditorProjectLifecycleBridge, asset: ImportedAsset): void {
    if (!bridge.gateAddLayer()) return;
    const nextSession = EditorSessionService.appendAssetAsLayer(bridge.getSession(), asset);
    bridge.updateSession(nextSession);
    bridge.syncDraft(nextSession);
    bridge.chrome.editorStatusMessage = `已追加图层：${asset.fileName}`;
    bridge.setView('editor');
  }
}
