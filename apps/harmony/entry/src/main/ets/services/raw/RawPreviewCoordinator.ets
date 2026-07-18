import { common } from '@kit.AbilityKit';
import { ImportedAsset } from '../../models/ImportedAsset';
import { ImportService } from '../import/ImportService';
import { RawDevelopmentProgress } from './RawDevelopmentContracts';
import { RawPreviewError, RawPreviewResult, RawPreviewToken } from './RawPreviewContracts';
import { RawPreviewService } from './RawPreviewService';

/** RAW 调参弹窗每次渲染所需的不可变输入。 */
export interface RawDevelopmentPreviewInput {
  projectId: string;
  sourceUri: string;
  sourceFileName: string;
  exposureEv: number;
  temperatureKelvin: number;
  tint: number;
  highlightProtection: number;
  dialogOpen: boolean;
  developmentBusy: boolean;
}

/**
 * 页面只负责把结果写入响应式字段；版本、定时器和取消令牌全部留在协调器内部。
 * 新人修改 RAW 滑块节流策略时不需要同时理解首页、图层和全尺寸显影流程。
 */
export interface RawDevelopmentPreviewBridge {
  getContext: () => common.Context | undefined;
  getInput: () => RawDevelopmentPreviewInput;
  onBusy: (busy: boolean) => void;
  onProgress: (progress: number) => void;
  onPublished: (result: RawPreviewResult) => void;
  onMessage: (message: string) => void;
}

/**
 * RAW 显示代理与调参预览协调器。
 *
 * 这里解决三类容易互相污染的生命周期：
 * 1. 导入前先生成方向已复位的中性代理，避免横图闪烁；
 * 2. 编辑器后台补代理时只允许最新图层请求落地；
 * 3. 调参滑块使用 120ms 防抖并取消旧版本，避免白屏和旧结果覆盖新参数。
 */
export class RawPreviewCoordinator {
  private developmentTimer: number = -1;
  private developmentVersion: number = 0;
  private developmentToken: RawPreviewToken | undefined = undefined;
  private editorVersion: number = 0;
  private editorToken: RawPreviewToken | undefined = undefined;

  async prepareImportedAsset(context: common.Context, asset: ImportedAsset): Promise<ImportedAsset> {
    this.cancelEditorPreview();
    this.editorVersion += 1;
    const version = this.editorVersion;
    const token = RawPreviewService.createToken(`raw-import:${asset.uri}`, version);
    this.editorToken = token;
    try {
      const result = await RawPreviewService.render({
        context,
        uri: asset.uri,
        fileName: asset.fileName,
        maximumLongEdge: 2048,
        adjustments: {
          exposureEv: 0,
          temperatureKelvin: 6500,
          tint: 0,
          highlightProtection: 0.4
        }
      }, token);
      if (!this.editorRequestCurrent(token, version)) {
        throw new RawPreviewError('STALE_REQUEST', 'RAW 导入预览已被更新请求替代');
      }
      const displayUri = await ImportService.persistDisplayPreview(context, result.neutralUri);
      if (!this.editorRequestCurrent(token, version)) {
        throw new RawPreviewError('STALE_REQUEST', 'RAW 导入预览已被更新请求替代');
      }
      return {
        source: asset.source,
        originalUri: asset.originalUri,
        uri: asset.uri,
        displayUri,
        fileName: asset.fileName,
        extension: asset.extension,
        isRawCandidate: asset.isRawCandidate,
        sizeText: asset.sizeText,
        sizeBytes: asset.sizeBytes,
        modifiedTimeText: asset.modifiedTimeText,
        isOriginalPhoto: asset.isOriginalPhoto,
        pixelWidth: asset.pixelWidth === undefined || asset.pixelWidth <= 0 ? result.width : asset.pixelWidth,
        pixelHeight: asset.pixelHeight === undefined || asset.pixelHeight <= 0 ? result.height : asset.pixelHeight
      };
    } finally {
      if (this.editorToken === token) {
        this.editorToken = undefined;
      }
    }
  }

  /** 返回 undefined 表示请求已被更晚一次导入替代，不应再修改页面状态。 */
  async prepareEditorDisplay(context: common.Context, layerId: string,
    sourceUri: string, sourceName: string): Promise<string | undefined> {
    this.cancelEditorPreview();
    this.editorVersion += 1;
    const version = this.editorVersion;
    const token = RawPreviewService.createToken(`raw-editor:${layerId}`, version);
    this.editorToken = token;
    try {
      const result = await RawPreviewService.render({
        context,
        uri: sourceUri,
        fileName: sourceName,
        maximumLongEdge: 2048,
        adjustments: {
          exposureEv: 0,
          temperatureKelvin: 6500,
          tint: 0,
          highlightProtection: 0.4
        }
      }, token);
      if (!this.editorRequestCurrent(token, version)) {
        return undefined;
      }
      const displayUri = await ImportService.persistDisplayPreview(context, result.neutralUri);
      return this.editorRequestCurrent(token, version) ? displayUri : undefined;
    } catch (error) {
      const previewError = error as RawPreviewError;
      if (previewError.code === 'CANCELLED' || previewError.code === 'STALE_REQUEST') {
        return undefined;
      }
      throw error as Error;
    } finally {
      if (this.editorToken === token) {
        this.editorToken = undefined;
      }
    }
  }

  scheduleDevelopment(bridge: RawDevelopmentPreviewBridge, immediate: boolean = false): void {
    const input = bridge.getInput();
    if (!input.dialogOpen || input.developmentBusy || input.sourceUri.trim() === '') {
      return;
    }
    this.cancelDevelopment(bridge, false);
    this.developmentVersion += 1;
    const version = this.developmentVersion;
    bridge.onBusy(true);
    bridge.onProgress(0);
    this.developmentTimer = setTimeout(() => {
      this.developmentTimer = -1;
      void this.renderDevelopment(version, bridge);
    }, immediate ? 0 : 120);
  }

  cancelDevelopment(bridge: RawDevelopmentPreviewBridge, invalidate: boolean): void {
    if (this.developmentTimer >= 0) {
      clearTimeout(this.developmentTimer);
      this.developmentTimer = -1;
    }
    if (this.developmentToken !== undefined) {
      RawPreviewService.cancel(this.developmentToken);
      this.developmentToken = undefined;
    }
    if (invalidate) {
      RawPreviewService.invalidateConsumer(RawPreviewCoordinator.consumerId(bridge.getInput().projectId));
    }
    bridge.onBusy(false);
  }

  static clippingText(shadowRatio: number, highlightRatio: number): string {
    const shadow = Math.round(shadowRatio * 1000) / 10;
    const highlight = Math.round(highlightRatio * 1000) / 10;
    return `显示预览接近黑场 ${shadow.toFixed(1)}% · 接近白场 ${highlight.toFixed(1)}%`;
  }

  private async renderDevelopment(version: number, bridge: RawDevelopmentPreviewBridge): Promise<void> {
    const context = bridge.getContext();
    const input = bridge.getInput();
    if (context === undefined || !input.dialogOpen || version !== this.developmentVersion) {
      bridge.onBusy(false);
      return;
    }
    const token = RawPreviewService.createToken(RawPreviewCoordinator.consumerId(input.projectId), version);
    this.developmentToken = token;
    try {
      const result = await RawPreviewService.render({
        context,
        uri: input.sourceUri,
        fileName: input.sourceFileName,
        maximumLongEdge: 1400,
        adjustments: {
          exposureEv: input.exposureEv,
          temperatureKelvin: Math.round(input.temperatureKelvin),
          tint: input.tint,
          highlightProtection: input.highlightProtection / 100
        },
        onProgress: (progress: RawDevelopmentProgress): void => {
          if (this.developmentToken === token && !token.cancelled) {
            bridge.onProgress(progress.total <= 0 ? 0 : progress.completed / progress.total);
          }
        }
      }, token);
      const latest = bridge.getInput();
      if (this.developmentToken !== token || token.cancelled ||
        result.requestVersion !== this.developmentVersion || !latest.dialogOpen) {
        return;
      }
      bridge.onPublished(result);
    } catch (error) {
      const previewError = error as RawPreviewError;
      if (previewError.code !== 'CANCELLED' && previewError.code !== 'STALE_REQUEST' &&
        this.developmentToken === token) {
        bridge.onMessage(previewError.message === ''
          ? '暂时无法生成预览，仍可尝试全分辨率显影。'
          : `预览暂不可用：${previewError.message}`);
      }
    } finally {
      if (this.developmentToken === token) {
        this.developmentToken = undefined;
        bridge.onBusy(false);
      }
    }
  }

  private cancelEditorPreview(): void {
    if (this.editorToken !== undefined) {
      RawPreviewService.cancel(this.editorToken);
      this.editorToken = undefined;
    }
  }

  private editorRequestCurrent(token: RawPreviewToken, version: number): boolean {
    return this.editorToken === token && !token.cancelled && version === this.editorVersion;
  }

  private static consumerId(projectId: string): string {
    const normalized = projectId.trim();
    return `raw-development:${normalized === '' ? 'unsaved' : normalized}`;
  }
}
