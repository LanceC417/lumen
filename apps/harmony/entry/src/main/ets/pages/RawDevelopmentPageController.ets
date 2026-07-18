import { common } from '@kit.AbilityKit';
import { EditorSession } from '../models/EditorSession';
import { ImportedAsset } from '../models/ImportedAsset';
import { EditorSessionService } from '../services/editor/EditorSessionService';
import { RawDevelopmentController } from '../services/raw/RawDevelopmentController';
import { RawProbeService } from '../services/raw/RawProbeService';
import { RawPreviewResult } from '../services/raw/RawPreviewContracts';
import {
  RawDevelopmentPreviewBridge,
  RawPreviewCoordinator
} from '../services/raw/RawPreviewCoordinator';
import {
  EditorChromePageState,
  ProjectPageState,
  RawDevelopmentPageState
} from './IndexPageState';
import { EditorPageQuery } from './EditorPageQuery';

export interface RawDevelopmentPageBridge {
  state: RawDevelopmentPageState;
  projectState: ProjectPageState;
  chrome: EditorChromePageState;
  getContext: () => common.Context | undefined;
  getSession: () => EditorSession;
  gateWorkflow: () => boolean;
  updateSession: (session: EditorSession, recordHistory?: boolean) => void;
  syncSelectedLayerDraft: (session: EditorSession) => void;
  saveProject: () => Promise<void>;
  openFailure: (title: string, description: string) => void;
  trackRawFailure: (stage: string, error: Error) => void;
}

/**
 * RAW 页面控制器。
 * 中性导入代理、可调预览和全分辨率显影共享同一个源文件身份与取消边界，
 * 避免弹窗关闭后旧任务把结果发布到新打开的 RAW 图层。
 */
export class RawDevelopmentPageController {
  private sourceUri: string = '';
  private sourceFileName: string = '';
  private developmentController: RawDevelopmentController = new RawDevelopmentController();
  private previewCoordinator: RawPreviewCoordinator = new RawPreviewCoordinator();

  sourceName(): string {
    return this.sourceFileName;
  }

  supportsTiff(): boolean {
    return RawDevelopmentController.capability().supportsTiffOutput;
  }

  async probeImportedAsset(bridge: RawDevelopmentPageBridge): Promise<void> {
    if (!bridge.projectState.hasImportedAsset) {
      bridge.projectState.rawProbeMessage = '请先导入素材后再读取照片信息';
      return;
    }
    bridge.projectState.rawProbeMessage = '正在读取照片信息';
    try {
      const result = await RawProbeService.probe(bridge.projectState.importedAsset);
      bridge.projectState.rawProbeResult = result;
      bridge.projectState.rawProbeMessage = result.status;
      bridge.projectState.rawProbeRevision += 1;
    } catch (error) {
      bridge.projectState.rawProbeMessage = RawProbeService.formatError(error as Error);
    }
  }

  async prepareImportedAsset(bridge: RawDevelopmentPageBridge, asset: ImportedAsset): Promise<ImportedAsset> {
    const context = bridge.getContext();
    if (context === undefined) throw new Error('RAW 导入失败：当前页面无法创建中性显示预览');
    bridge.projectState.importMessage = `正在准备 ${asset.fileName} 的中性预览…`;
    return this.previewCoordinator.prepareImportedAsset(context, asset);
  }

  async prepareEditorDisplay(bridge: RawDevelopmentPageBridge, sourceUri: string,
    sourceName: string): Promise<void> {
    const session = bridge.getSession();
    let layerId = '';
    for (let index = session.document.layers.length - 1; index >= 0; index -= 1) {
      const layer = session.document.layers[index];
      if (layer.type === 'RAW' && (layer.assetUri === sourceUri || layer.rawSourceUri === sourceUri)) {
        layerId = layer.id;
        break;
      }
    }
    if (layerId === '') return;
    const context = bridge.getContext();
    if (context === undefined) return;
    bridge.chrome.editorStatusMessage = 'RAW 已导入，正在后台准备中性编辑预览…';
    try {
      const displayUri = await this.previewCoordinator.prepareEditorDisplay(
        context,
        layerId,
        sourceUri,
        sourceName
      );
      if (displayUri === undefined) return;
      const currentSession = bridge.getSession();
      const current = EditorPageQuery.layer(currentSession, layerId);
      if (current === undefined || current.type !== 'RAW' || current.assetUri !== sourceUri) return;
      bridge.updateSession(EditorSessionService.setLayerDisplayAssetUri(
        currentSession,
        layerId,
        displayUri
      ), false);
      // 代理就绪后立即固化项目引用，旧项目下次打开不再重复出现空封面。
      void bridge.saveProject();
      bridge.chrome.editorStatusMessage = 'RAW 中性预览已就绪；需要全分辨率输出时再使用“RAW 显影”';
    } catch (_error) {
      bridge.chrome.editorStatusMessage = '当前 RAW 暂时无法生成编辑预览，可使用“RAW 显影”重试';
    }
  }

  open(bridge: RawDevelopmentPageBridge, asset?: ImportedAsset): void {
    const session = bridge.getSession();
    const selected = EditorPageQuery.layer(session, session.selectedLayerId);
    const sourceUri = asset !== undefined
      ? asset.uri
      : (selected?.type === 'RAW'
        ? selected.assetUri
        : (selected?.rawSourceUri ?? bridge.projectState.importedAsset.uri));
    const sourceName = asset !== undefined
      ? asset.fileName
      : (selected?.rawSourceFileName ??
        (bridge.projectState.importedAsset.isRawCandidate ? bridge.projectState.importedAsset.fileName : 'RAW-原片'));
    if (sourceUri === '') {
      bridge.chrome.editorStatusMessage = '当前项目没有可重新显影的 RAW 原片';
      return;
    }
    this.sourceUri = sourceUri;
    this.sourceFileName = sourceName;
    bridge.state.rawDevelopmentExposure = selected?.rawExposureEv ?? 0;
    bridge.state.rawDevelopmentTemperature = selected?.rawTemperatureKelvin ?? 6500;
    bridge.state.rawDevelopmentTint = selected?.rawTint ?? 0;
    bridge.state.rawDevelopmentHighlightProtection = (selected?.rawHighlightProtection ?? 0.4) * 100;
    bridge.state.rawDevelopmentOutputFormat = 'PNG';
    bridge.state.rawDevelopmentProgress = 0;
    bridge.state.rawDevelopmentPreviewUriValue = '';
    bridge.state.rawDevelopmentNeutralPreviewUri = '';
    bridge.state.rawDevelopmentPreviewProgress = 0;
    bridge.state.rawDevelopmentPreviewShadowClip = 0;
    bridge.state.rawDevelopmentPreviewHighlightClip = 0;
    bridge.state.rawDevelopmentMessage = '正在生成可调节预览；原片不会被覆盖。';
    bridge.state.showRawDevelopmentDialog = true;
    this.schedulePreview(bridge, true);
  }

  previewUri(bridge: RawDevelopmentPageBridge): string {
    if (bridge.state.rawDevelopmentPreviewUriValue !== '') {
      return bridge.state.rawDevelopmentPreviewUriValue;
    }
    const session = bridge.getSession();
    const selected = EditorPageQuery.layer(session, session.selectedLayerId);
    if (selected !== undefined && selected.rawSourceUri === this.sourceUri && selected.assetUri.trim() !== '') {
      return selected.assetUri;
    }
    return bridge.state.rawDevelopmentNeutralPreviewUri;
  }

  private previewBridge(bridge: RawDevelopmentPageBridge): RawDevelopmentPreviewBridge {
    return {
      getContext: (): common.Context | undefined => bridge.getContext(),
      getInput: () => ({
        projectId: bridge.getSession().document.projectId,
        sourceUri: this.sourceUri,
        sourceFileName: this.sourceFileName,
        exposureEv: bridge.state.rawDevelopmentExposure,
        temperatureKelvin: bridge.state.rawDevelopmentTemperature,
        tint: bridge.state.rawDevelopmentTint,
        highlightProtection: bridge.state.rawDevelopmentHighlightProtection,
        dialogOpen: bridge.state.showRawDevelopmentDialog,
        developmentBusy: bridge.state.rawDevelopmentBusy
      }),
      onBusy: (busy: boolean): void => {
        bridge.state.rawDevelopmentPreviewBusy = busy;
      },
      onProgress: (progress: number): void => {
        bridge.state.rawDevelopmentPreviewProgress = progress;
      },
      onPublished: (result: RawPreviewResult): void => {
        bridge.state.rawDevelopmentPreviewUriValue = result.uri;
        bridge.state.rawDevelopmentNeutralPreviewUri = result.neutralUri;
        bridge.state.rawDevelopmentPreviewShadowClip = result.shadowClippingRatio;
        bridge.state.rawDevelopmentPreviewHighlightClip = result.highlightClippingRatio;
        bridge.state.rawDevelopmentPreviewProgress = 1;
        bridge.state.rawDevelopmentMessage = '预览已更新；开始显影时会重新处理全分辨率原片。';
      },
      onMessage: (message: string): void => {
        bridge.state.rawDevelopmentMessage = message;
      }
    };
  }

  cancelPreview(bridge: RawDevelopmentPageBridge, invalidate: boolean): void {
    this.previewCoordinator.cancelDevelopment(this.previewBridge(bridge), invalidate);
  }

  schedulePreview(bridge: RawDevelopmentPageBridge, immediate: boolean = false): void {
    this.previewCoordinator.scheduleDevelopment(this.previewBridge(bridge), immediate);
  }

  clippingText(bridge: RawDevelopmentPageBridge): string {
    return RawPreviewCoordinator.clippingText(
      bridge.state.rawDevelopmentPreviewShadowClip,
      bridge.state.rawDevelopmentPreviewHighlightClip
    );
  }

  close(bridge: RawDevelopmentPageBridge): void {
    this.cancelPreview(bridge, true);
    bridge.state.showRawDevelopmentDialog = false;
  }

  cancel(bridge: RawDevelopmentPageBridge): void {
    if (this.developmentController.cancel()) {
      bridge.state.rawDevelopmentMessage = '正在安全停止显影';
      return;
    }
    this.close(bridge);
  }

  async confirm(bridge: RawDevelopmentPageBridge): Promise<void> {
    if (!bridge.gateWorkflow() || bridge.state.rawDevelopmentBusy || this.sourceUri === '') return;
    const context = bridge.getContext();
    if (context === undefined) {
      bridge.state.rawDevelopmentMessage = '无法访问本地显影目录';
      bridge.openFailure(
        'RAW 显影失败',
        `文件：${this.sourceFileName}\n问题：${bridge.state.rawDevelopmentMessage}`
      );
      return;
    }
    this.cancelPreview(bridge, false);
    bridge.state.rawDevelopmentBusy = true;
    bridge.state.rawDevelopmentProgress = 0;
    try {
      const outcome = await this.developmentController.develop(context, bridge.getSession(), {
        sourceUri: this.sourceUri,
        sourceFileName: this.sourceFileName,
        outputFormat: bridge.state.rawDevelopmentOutputFormat,
        exposureEv: bridge.state.rawDevelopmentExposure,
        temperatureKelvin: bridge.state.rawDevelopmentTemperature,
        tint: bridge.state.rawDevelopmentTint,
        highlightProtection: bridge.state.rawDevelopmentHighlightProtection
      }, (progress: number, message: string): void => {
        bridge.state.rawDevelopmentProgress = progress;
        bridge.state.rawDevelopmentMessage = message;
      });
      bridge.updateSession(outcome.session);
      bridge.syncSelectedLayerDraft(outcome.session);
      bridge.chrome.editorStatusMessage = outcome.statusMessage;
      bridge.state.rawDevelopmentMessage = outcome.dialogMessage;
      bridge.state.rawDevelopmentProgress = 1;
      this.close(bridge);
      void bridge.saveProject();
    } catch (error) {
      bridge.state.rawDevelopmentMessage = (error as Error).message;
      bridge.openFailure(
        'RAW 显影失败',
        `文件：${this.sourceFileName}\n问题：${bridge.state.rawDevelopmentMessage}`
      );
      bridge.trackRawFailure('develop', error as Error);
    } finally {
      bridge.state.rawDevelopmentBusy = false;
    }
  }
}
