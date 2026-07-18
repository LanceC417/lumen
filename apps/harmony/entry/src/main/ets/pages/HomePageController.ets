import {
  LumenHomeActionId,
  LumenHomeProjectPresentation,
  LumenHomeWorkflowPresentation
} from '../components/LumenHomeComponents';
import { ProjectMetadata } from '../models/ProjectStorage';
import { WORKFLOW_CARDS } from './IndexPageContracts';
import { EditorPageQuery } from './EditorPageQuery';

export interface HomePageBridge {
  projects: () => ProjectMetadata[];
  formatProjectDate: (updatedAt: string) => string;
  duplicateProject: (projectId: string) => void;
  requestDeleteProject: (projectId: string) => void;
  openRecent: () => void;
  importFile: () => void;
  importGallery: () => void;
  importClipboard: () => void;
  importClipboardAuthorized: () => void;
  openNewCanvas: () => void;
  openBatchExport: () => void;
  openServiceStatus: () => void;
  openFeedback: () => void;
}

/** 首页项目、功能入口和菜单的展示控制器。 */
export class HomePageController {
  projects(bridge: HomePageBridge): LumenHomeProjectPresentation[] {
    const projects = bridge.projects();
    const result: LumenHomeProjectPresentation[] = [];
    for (let index = 0; index < projects.length; index += 1) {
      const project = projects[index];
      result.push({
        projectId: project.projectId,
        reuseKey: `${project.projectId}:${project.updatedAt}:${project.coverAssetUri}`,
        coverAssetUri: project.coverAssetUri === ''
          ? '' : EditorPageQuery.displayImageUri(project.coverAssetUri),
        raw: project.isRaw,
        projectName: project.name,
        layerCount: project.layerCount,
        updatedLabel: bridge.formatProjectDate(project.updatedAt),
        menuItems: [
          { value: '制作副本', action: (): void => bridge.duplicateProject(project.projectId) },
          { value: '删除项目', action: (): void => bridge.requestDeleteProject(project.projectId) }
        ]
      });
    }
    return result;
  }

  workflows(): LumenHomeWorkflowPresentation[] {
    const result: LumenHomeWorkflowPresentation[] = [];
    for (let index = 0; index < WORKFLOW_CARDS.length; index += 1) {
      const item = WORKFLOW_CARDS[index];
      result.push({
        kind: item.kind,
        iconName: item.icon,
        title: item.title,
        inputLabel: item.input,
        resultLabel: item.result,
        routeOnly: item.kind === 'deep-space-info'
      });
    }
    return result;
  }

  handle(bridge: HomePageBridge, id: LumenHomeActionId): void {
    if (id === 'recent') bridge.openRecent();
    else if (id === 'import') bridge.importFile();
    else if (id === 'gallery') bridge.importGallery();
    else if (id === 'clipboard') bridge.importClipboard();
    else if (id === 'clipboard-authorized') bridge.importClipboardAuthorized();
    else if (id === 'new-canvas') bridge.openNewCanvas();
    else if (id === 'batch-export') bridge.openBatchExport();
    else if (id === 'service-status') bridge.openServiceStatus();
    else if (id === 'feedback') bridge.openFeedback();
  }
}
