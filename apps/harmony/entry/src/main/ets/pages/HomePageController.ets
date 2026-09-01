import {
  LumenHomeActionId,
  LumenHomeProjectPresentation,
  LumenHomeWorkflowPresentation
} from '../components/LumenHomeComponents';
import { ProjectMetadata } from '../models/ProjectStorage';
import { LandscapeWorkflowKind } from '../models/LandscapeWorkflow';
import { WorkflowAvailabilityService } from '../services/workflow/WorkflowAvailabilityService';
import { WorkflowCatalogService } from '../services/workflow/WorkflowCatalogService';
import { EditorPageQuery } from './EditorPageQuery';
import { ProjectLibraryController } from '../services/project/ProjectLibraryController';

export const HOME_RECENT_PROJECT_LIMIT: number = 8;

export interface HomePageBridge {
  projects: () => ProjectMetadata[];
  formatProjectDate: (updatedAt: string) => string;
  duplicateProject: (projectId: string) => void;
  renameProject: (projectId: string, name: string) => void;
  requestDeleteProject: (projectId: string) => void;
  openRecent: () => void;
  openProjects: () => void;
  importFile: () => void;
  importGallery: () => void;
  importRaw: () => void;
  importClipboard: () => void;
  importClipboardAuthorized: () => void;
  openNewCanvas: () => void;
  openBatchExport: () => void;
  openServiceStatus: () => void;
  openFeedback: () => void;
}

/** 首页项目、功能入口和菜单的展示控制器。 */
export class HomePageController {
  projects(bridge: HomePageBridge, limit: number = HOME_RECENT_PROJECT_LIMIT, query: string = ''): LumenHomeProjectPresentation[] {
    // 首页限制的是展示数量，不裁剪仓储；完整项目库搜索全部摘要，保持用户名称与最近顺序。
    const filtered = ProjectLibraryController.filter(bridge.projects(), query);
    const projects = limit > 0 ? filtered.slice(0, limit) : filtered;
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
        onRename: (name: string): void => bridge.renameProject(project.projectId, name),
        onDuplicate: (): void => bridge.duplicateProject(project.projectId),
        onRequestDelete: (): void => bridge.requestDeleteProject(project.projectId)
      });
    }
    return result;
  }

  workflows(): LumenHomeWorkflowPresentation[] {
    const result: LumenHomeWorkflowPresentation[] = [];
    const contracts = WorkflowCatalogService.listContracts();
    for (let index = 0; index < contracts.length; index += 1) {
      const contract = contracts[index];
      const availability = WorkflowAvailabilityService.get(contract.workflowKind);
      if (!availability.canStart) continue;
      result.push({
        kind: contract.workflowKind,
        iconName: this.workflowIcon(contract.workflowKind),
        title: contract.displayName,
        inputLabel: this.workflowInput(contract.workflowKind),
        resultLabel: this.workflowResult(contract.workflowKind),
        routeOnly: false,
        statusLabel: availability.statusLabel,
        availabilityNotice: availability.reason
      });
    }
    return result;
  }

  private workflowIcon(kind: LandscapeWorkflowKind): string {
    if (kind === 'focus-stack') return 'spot';
    if (kind === 'panorama') return 'crop';
    if (kind === 'milky-way-star-reduction') return 'magic';
    if (kind === 'timelapse') return 'menu';
    return 'layers';
  }

  private workflowResult(kind: LandscapeWorkflowKind): string {
    if (kind === 'hdr') return '自然融合成片 · 鬼影诊断';
    if (kind === 'focus-stack') return '清晰区域融合 · 来源图';
    if (kind === 'stack') return '降噪 · 长曝光 · 去人 · 光轨';
    if (kind === 'panorama') return '宽幅拼接 · 投影与接缝';
    if (kind === 'milky-way-star-reduction') return '天空地景分离 · 缩星与轨迹';
    return '去闪短片 · 连续照片';
  }

  private workflowInput(kind: LandscapeWorkflowKind): string {
    if (kind === 'hdr') return '包围曝光照片';
    if (kind === 'focus-stack') return '不同焦点的照片';
    if (kind === 'panorama') return '互相重叠的照片';
    if (kind === 'milky-way-star-reduction') return '星空连续照片';
    if (kind === 'timelapse') return '按时间拍摄的照片序列';
    return '连续拍摄的照片';
  }

  handle(bridge: HomePageBridge, id: LumenHomeActionId): void {
    if (id === 'recent') bridge.openRecent();
    else if (id === 'projects') bridge.openProjects();
    else if (id === 'import') bridge.importFile();
    else if (id === 'gallery') bridge.importGallery();
    else if (id === 'raw') bridge.importRaw();
    else if (id === 'clipboard') bridge.importClipboard();
    else if (id === 'clipboard-authorized') bridge.importClipboardAuthorized();
    else if (id === 'new-canvas') bridge.openNewCanvas();
    else if (id === 'batch-export') bridge.openBatchExport();
    else if (id === 'service-status') bridge.openServiceStatus();
    else if (id === 'feedback') bridge.openFeedback();
  }
}
