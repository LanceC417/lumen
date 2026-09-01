import { common } from '@kit.AbilityKit';
import { EditorSession } from '../models/EditorSession';
import { ImportedAsset } from '../models/ImportedAsset';
import { AnalyticsController } from '../services/backend/AnalyticsController';
import {
  AnalyticsEventName,
  AnalyticsEventSource,
  AnalyticsPropertyValue,
  resolveAnalyticsMediaFormat
} from '../services/backend/AnalyticsEventMath';
import { ClipboardImageImportService } from '../services/import/ClipboardImageImportService';
import { ImportProcessingStage, ImportService } from '../services/import/ImportService';
import { EMPTY_RAW_RESULT } from './IndexPageContracts';
import {
  EditorChromePageState,
  ProjectPageState
} from './IndexPageState';

export interface ImportPageBridge {
  state: ProjectPageState;
  chrome: EditorChromePageState;
  getContext: () => common.Context | undefined;
  getCurrentView: () => string;
  setCurrentView: (view: string) => void;
  getSession: () => EditorSession;
  canImport: () => boolean;
  prepareRawAsset: (asset: ImportedAsset) => Promise<ImportedAsset>;
  createProjectFromAsset: (asset: ImportedAsset) => void;
  appendAsset: (asset: ImportedAsset) => void;
  saveProject: () => Promise<void>;
  applyPendingExternalImport: () => void;
  openRawFailure: (title: string, description: string) => void;
  track: (name: AnalyticsEventName, properties: Record<string, AnalyticsPropertyValue>) => void;
}

/** 图库、文件、RAW 与剪贴板导入的统一页面控制器。 */
export class ImportPageController {
  private fiveSecondTimer: number = -1;
  private fifteenSecondTimer: number = -1;
  private taskGeneration: number = 0;
  private cancelRequested: boolean = false;
  private taskOriginView: string = 'home';

  private canStart(bridge: ImportPageBridge): boolean {
    if (bridge.state.activeImportAction !== '') {
      bridge.state.importMessage = '当前已有导入任务，请先完成或取消';
      return false;
    }
    return bridge.canImport();
  }

  async photo(bridge: ImportPageBridge): Promise<void> {
    if (!this.canStart(bridge)) return;
    const context = bridge.getContext();
    if (context === undefined) {
      bridge.state.importMessage = '暂时无法打开图库，请重新进入项目后再试';
      return;
    }
    bridge.state.activeImportAction = 'photo';
    bridge.state.importMessage = '正在打开系统图库...';
    try {
      const asset = await ImportService.pickFromPhotoLibrary(context);
      await this.publishResult(bridge, asset, '图库导入已取消', 'gallery');
    } catch (error) {
      bridge.state.importMessage = ImportService.formatImportError(error as Error);
    } finally {
      bridge.state.activeImportAction = '';
      bridge.applyPendingExternalImport();
    }
  }

  async file(bridge: ImportPageBridge): Promise<void> {
    if (!this.canStart(bridge)) return;
    const context = bridge.getContext();
    if (context === undefined) {
      bridge.state.importMessage = '暂时无法打开文件，请重新进入项目后再试';
      return;
    }
    bridge.state.activeImportAction = 'file';
    bridge.state.importMessage = '正在打开文件选择器...';
    const generation = this.beginFileTask(bridge);
    try {
      const asset = await ImportService.pickFromFile(
        context,
        (stage: ImportProcessingStage): void => this.publishFileStage(bridge, generation, stage),
        (): boolean => this.cancelRequested || generation !== this.taskGeneration
      );
      if (this.cancelRequested) {
        ImportService.discardManagedAsset(asset);
        throw new Error('IMPORT_CANCELLED');
      }
      // 处理进度可以临时借用编辑画布，但导入归属必须取实际入口，不能追加到上次会话。
      if (this.taskOriginView === 'home' || this.taskOriginView === 'projects') {
        bridge.setCurrentView(this.taskOriginView);
      }
      await this.publishResult(bridge, asset, '文件导入已取消', 'file_picker');
    } catch (error) {
      if ((error as Error).message === 'IMPORT_CANCELLED') {
        bridge.state.importMessage = '已取消导入，未创建项目，原始照片未被修改';
      } else {
        bridge.state.importMessage = ImportService.formatImportError(error as Error);
      }
      if (this.taskOriginView === 'home' || this.taskOriginView === 'projects') bridge.setCurrentView(this.taskOriginView);
    } finally {
      this.finishFileTask(bridge, generation);
      bridge.state.activeImportAction = '';
      bridge.applyPendingExternalImport();
    }
  }

  cancelFile(bridge: ImportPageBridge, returnToOrigin: boolean = true): void {
    if (bridge.state.activeImportAction !== 'file' || bridge.state.importStage === '') return;
    this.cancelRequested = true;
    bridge.state.importCancelRequested = true;
    bridge.state.importCanCancel = false;
    bridge.state.importCanChooseWait = false;
    bridge.state.importMessage = '正在安全取消并清理本次临时资源…';
    bridge.chrome.editorStatusMessage = '正在取消导入';
    if (returnToOrigin) bridge.setCurrentView(this.taskOriginView);
  }

  continueWaiting(bridge: ImportPageBridge): void {
    if (bridge.state.activeImportAction !== 'file' || bridge.state.importStage === '') return;
    bridge.state.importCanChooseWait = false;
    bridge.state.importCanCancel = true;
    bridge.state.importMessage = `${bridge.state.importStage} · 已继续等待，可随时取消`;
  }

  private beginFileTask(bridge: ImportPageBridge): number {
    this.clearFileTimers();
    this.taskGeneration += 1;
    this.cancelRequested = false;
    this.taskOriginView = bridge.getCurrentView();
    bridge.state.importStage = '';
    bridge.state.importCanCancel = false;
    bridge.state.importCanChooseWait = false;
    bridge.state.importCancelRequested = false;
    return this.taskGeneration;
  }

  private publishFileStage(bridge: ImportPageBridge, generation: number, stage: ImportProcessingStage): void {
    if (generation !== this.taskGeneration || this.cancelRequested) return;
    const firstStage = bridge.state.importStage === '';
    bridge.state.importStage = stage;
    bridge.state.importMessage = stage;
    bridge.chrome.editorStatusMessage = stage;
    if (this.taskOriginView === 'home' || this.taskOriginView === 'projects') bridge.setCurrentView('editor');
    if (!firstStage) return;
    this.fiveSecondTimer = setTimeout((): void => {
      if (generation !== this.taskGeneration || this.cancelRequested) return;
      bridge.state.importCanCancel = true;
      bridge.state.importMessage = `${bridge.state.importStage} · 处理时间较长，可安全取消`;
    }, 5000);
    this.fifteenSecondTimer = setTimeout((): void => {
      if (generation !== this.taskGeneration || this.cancelRequested) return;
      bridge.state.importCanCancel = true;
      bridge.state.importCanChooseWait = true;
      bridge.state.importMessage = `${bridge.state.importStage} · 已超过 15 秒，可继续等待或取消并返回`;
    }, 15000);
  }

  private finishFileTask(bridge: ImportPageBridge, generation: number): void {
    if (generation !== this.taskGeneration) return;
    this.clearFileTimers();
    bridge.state.importStage = '';
    bridge.state.importCanCancel = false;
    bridge.state.importCanChooseWait = false;
    bridge.state.importCancelRequested = false;
  }

  private clearFileTimers(): void {
    if (this.fiveSecondTimer >= 0) clearTimeout(this.fiveSecondTimer);
    if (this.fifteenSecondTimer >= 0) clearTimeout(this.fifteenSecondTimer);
    this.fiveSecondTimer = -1;
    this.fifteenSecondTimer = -1;
  }

  async raw(bridge: ImportPageBridge): Promise<void> {
    if (!this.canStart(bridge)) return;
    const context = bridge.getContext();
    if (context === undefined) {
      bridge.state.importMessage = '暂时无法打开 RAW 文件选择器';
      bridge.openRawFailure('RAW 导入失败', `${bridge.state.importMessage}\n文件：尚未选择`);
      return;
    }
    bridge.state.activeImportAction = 'raw';
    bridge.state.importMessage = '请选择一张相机 RAW 原片';
    try {
      const asset = await ImportService.pickRawFromFile(context);
      await this.publishResult(bridge, asset, 'RAW 导入已取消', 'file_picker');
    } catch (error) {
      bridge.state.importMessage = ImportService.formatImportError(error as Error);
      bridge.chrome.editorStatusMessage = bridge.state.importMessage;
      bridge.openRawFailure(
        'RAW 导入失败',
        `文件选择或导入阶段未完成。\n问题：${bridge.state.importMessage}`
      );
      const properties: Record<string, AnalyticsPropertyValue> = {};
      properties['stage'] = 'import';
      properties['failureCategory'] = AnalyticsController.failureCategory(error as Error);
      properties['format'] = 'raw';
      bridge.track('raw_import_failed', properties);
    } finally {
      bridge.state.activeImportAction = '';
      bridge.applyPendingExternalImport();
    }
  }

  async clipboard(bridge: ImportPageBridge, temporarilyAuthorized: boolean = false): Promise<void> {
    if (!this.canStart(bridge)) return;
    const context = bridge.getContext();
    if (context === undefined) {
      bridge.state.importMessage = '无法访问系统剪贴板，请重新打开应用后再试';
      return;
    }
    bridge.state.activeImportAction = 'clipboard';
    bridge.state.importMessage = '正在读取剪贴板图片…';
    try {
      const abilityContext = context as common.UIAbilityContext;
      const asset = temporarilyAuthorized
        ? await ClipboardImageImportService.importFirstImageWithTemporaryAuthorization(abilityContext)
        : await ClipboardImageImportService.importFirstImage(abilityContext);
      await this.publishResult(bridge, asset, '剪贴板导入已取消', 'clipboard');
    } catch (error) {
      bridge.state.importMessage = (error as Error).message;
      bridge.chrome.editorStatusMessage = bridge.state.importMessage;
    } finally {
      bridge.state.activeImportAction = '';
      bridge.applyPendingExternalImport();
    }
  }

  async publishResult(bridge: ImportPageBridge, asset: ImportedAsset | undefined,
    cancelMessage: string, source: AnalyticsEventSource): Promise<void> {
    if (asset === undefined) {
      bridge.state.importMessage = cancelMessage;
      return;
    }
    // RAW 必须先准备方向归一的中性代理，代理成功后才允许创建图层。
    const ready = asset.isRawCandidate &&
      (asset.displayUri === undefined || asset.displayUri.trim() === '')
      ? await bridge.prepareRawAsset(asset)
      : asset;
    bridge.state.importedAsset = ready;
    bridge.state.hasImportedAsset = true;
    bridge.state.importMessage = `${ready.source}导入成功：${ready.fileName}`;
    bridge.state.rawProbeMessage = ready.isRawCandidate ? 'RAW 已导入，可立即读取照片信息' : '图片已导入';
    bridge.state.rawProbeResult = EMPTY_RAW_RESULT;
    bridge.state.rawProbeRevision += 1;
    const createdProject = bridge.getCurrentView() === 'home' || bridge.getCurrentView() === 'projects';
    if (createdProject) bridge.createProjectFromAsset(ready);
    else if (bridge.getCurrentView() === 'editor') bridge.appendAsset(ready);
    else void bridge.saveProject();
    const importProperties: Record<string, AnalyticsPropertyValue> = {};
    importProperties['source'] = source;
    importProperties['format'] = resolveAnalyticsMediaFormat(ready.extension);
    importProperties['createdProject'] = createdProject;
    bridge.track(ready.isRawCandidate ? 'raw_import' : 'image_import', importProperties);
    if (createdProject) {
      const session = bridge.getSession();
      const projectProperties: Record<string, AnalyticsPropertyValue> = {};
      projectProperties['source'] = source;
      projectProperties['width'] = Math.max(1, session.document.width);
      projectProperties['height'] = Math.max(1, session.document.height);
      bridge.track('project_create', projectProperties);
    }
  }
}
