import { M0_M1_SPIKES } from '../data/M0M1Spikes';
import { M2_ACCEPTANCE_TASKS, M2AcceptanceTask, M4_ACCEPTANCE_TASKS } from '../data/M2Acceptance';
import { M3_ACCEPTANCE_TASKS } from '../data/M3Acceptance';
import { M5_M9_ACCEPTANCE_TASKS } from '../data/M5Acceptance';
import {
  REQUIRED_HARMONY_API_LEVEL,
  TARGET_DEVICE_PROFILES,
  TARGET_DEVICE_TYPES
} from '../constants/NativePolicy';
import { LUMEN_DARK_THEME, LUMEN_LIGHT_THEME, LumenThemeTokens } from '../constants/LumenTheme';
import {
  AnalyticsEvent,
  AnalyticsEventName,
  FeedbackCreateResponse,
  FeedbackType,
  RemoteConfig,
  SignedEntitlementToken
} from '../contracts/LumenContracts';
import { ContinuationPayload, EditorLayer, EditorSession } from '../models/EditorSession';
import { ImportedAsset } from '../models/ImportedAsset';
import { LayerPreviewItem, RawExifItem, RawProbeResult } from '../models/M1SpikeResult';
import { SpikeTask } from '../models/SpikeTask';
import { BackendService } from '../services/backend/BackendService';
import { ContinuationService } from '../services/editor/ContinuationService';
import { EditorSessionService } from '../services/editor/EditorSessionService';
import { ImportService } from '../services/import/ImportService';
import { TouchImportCandidate, TouchImportService } from '../services/import/TouchImportService';
import { ProjectFileService } from '../services/project/ProjectFileService';
import { RawProbeService } from '../services/raw/RawProbeService';
import { M1_LAYER_PREVIEW_ITEMS } from '../services/render/LayerSpikeData';

const EMPTY_IMPORTED_ASSET: ImportedAsset = {
  source: '文件',
  uri: '',
  fileName: '',
  extension: '',
  isRawCandidate: false,
  sizeText: '',
  sizeBytes: 0,
  modifiedTimeText: '',
  isOriginalPhoto: false
};

const EMPTY_RAW_RESULT: RawProbeResult = {
  status: '尚未探测 RAW',
  imageInfo: '尚未读取',
  previewStatus: '尚未生成',
  exifItems: []
};

const EMPTY_CONTINUATION_PAYLOAD: ContinuationPayload = {
  schemaVersion: 1,
  projectId: '',
  projectName: '',
  documentVersion: 0,
  selectedLayerId: '',
  activeTool: '',
  activePanel: '',
  dirty: false,
  viewport: {
    zoom: 1,
    offsetX: 0,
    offsetY: 0,
    rotation: 0
  },
  assetUri: '',
  assetDigestHint: '',
  createdAtText: ''
};

const FALLBACK_APP_VERSION = 'v0.1.0';
const MAX_EDITOR_HISTORY_STEPS = 24;
const M5_LOCAL_DEVICE_ID = 'lumen-pcpad-fallback-id';

const EMPTY_TOUCH_IMPORT_CANDIDATE: TouchImportCandidate = {
  sourceDevice: '',
  asset: EMPTY_IMPORTED_ASSET,
  receivedAtText: '',
  recommendedAction: ''
};

interface FeedbackTypeOption {
  value: FeedbackType;
  label: string;
}

const FEEDBACK_TYPE_OPTIONS: FeedbackTypeOption[] = [
  { value: 'bug', label: 'Bug' },
  { value: 'suggestion', label: '产品建议' },
  { value: 'rawCompatibility', label: 'RAW 兼容' },
  { value: 'importExport', label: '导入导出' },
  { value: 'subscription', label: '订阅' },
  { value: 'crash', label: '崩溃' },
  { value: 'other', label: '其他' }
];

@Entry
@Component
struct Index {
  @State private isDarkMode: boolean = false;
  @State private currentView: string = 'home';
  @State private selectedM2TaskId: string = 'M2-001';
  @State private editorSession: EditorSession = EditorSessionService.createBlankSession();
  @State private editorStatusMessage: string = 'M2 编辑器空壳已就绪';
  @State private continuationPayload: ContinuationPayload = EMPTY_CONTINUATION_PAYLOAD;
  @State private hasContinuationPayload: boolean = false;
  @State private continuationStatus: string = '尚未生成自由流转现场';
  @State private pendingTouchCandidate: TouchImportCandidate = EMPTY_TOUCH_IMPORT_CANDIDATE;
  @State private hasPendingTouchCandidate: boolean = false;
  @State private touchImportStatus: string = '尚未接收到碰一碰素材';
  @State private editorLastPanOffsetX: number = 0;
  @State private editorLastPanOffsetY: number = 0;
  @State private localDeviceId: string = M5_LOCAL_DEVICE_ID;
  @State private entitlementMessage: string = '未加载';
  @State private entitlementPlanMessage: string = '未加载';
  @State private entitlementFeatureMessage: string = '未加载';
  @State private remoteConfigMessage: string = '未加载';
  @State private feedbackType: FeedbackType = 'bug';
  @State private feedbackTitleText: string = '';
  @State private feedbackDescriptionText: string = '';
  @State private feedbackContactText: string = '';
  @State private feedbackSubmitMessage: string = '未提交';
  @State private remoteVersionText: string = '0';
  @State private feedbackQueryStatus: string = 'all';
  @State private sessionRecoveredMessage: string = '未恢复会话';
  @State private sessionRecoveredPathText: string = '尚未读取';
  @State private sessionRecoveredVersionText: string = '尚未读取';
  @State private sessionRecoveredLayerCountText: string = '尚未读取';
  @State private sessionRecoveredImportedUriText: string = '尚未读取';
  @State private exportRecords: string[] = [];
  @State private m9ReadinessText: string = '未开始检测：请先在首页顺序执行“保存会话->恢复会话->导出->反馈->订阅刷新”。';
  @State private canUndo: boolean = false;
  @State private canRedo: boolean = false;
  @State private importEventText: string = '未上报';
  private editorHistory: EditorSession[] = [];
  private editorHistoryCursor = -1;
  @State private selectedTaskId: string = M0_M1_SPIKES[0].id;
  @State private importedAsset: ImportedAsset = EMPTY_IMPORTED_ASSET;
  @State private hasImportedAsset: boolean = false;
  @State private importMessage: string = '尚未导入文件';
  @State private activeImportAction: string = '';
  @State private rawProbeResult: RawProbeResult = EMPTY_RAW_RESULT;
  @State private rawProbeMessage: string = '导入 RAW 后点击探测';
  @State private rawImageInfoText: string = '尚未读取';
  @State private rawPreviewStatusText: string = '尚未生成';
  @State private rawProbeRevision: number = 0;
  @State private canvasScale: number = 1;
  @State private canvasOffsetX: number = 0;
  @State private canvasOffsetY: number = 0;
  @State private layerItems: LayerPreviewItem[] = M1_LAYER_PREVIEW_ITEMS;
  @State private layerProbeMessage: string = '10 个图层已载入，可切换显隐和透明度';
  @State private activePanInputType: 'touch' | 'stylus' = 'touch';
  @State private activeLayerId: string = M1_LAYER_PREVIEW_ITEMS[0].id;
  @State private layerRevision: number = 0;
  @State private projectMessage: string = '尚未保存项目 JSON';
  @State private projectVersionText: string = '尚未读取';
  @State private projectLayerCountText: string = '尚未读取';
  @State private projectPathText: string = '尚未读取';
  @State private projectImportedUriText: string = '尚未读取';
  private lastPanOffsetX: number = 0;
  private lastPanOffsetY: number = 0;
  // 笔端位移速率优化参数：降低 M-Pencil 在高压感采样下的“跳动/过冲”。
  private readonly penPanStepLimitPx: number = 24;
  private readonly penPanScaleTouch: number = 1;
  private readonly penPanScaleStylus: number = 0.5;

  private get themeTokens(): LumenThemeTokens {
    // 使用系统外观模式决定实际配色；未读到系统色值时回退浅色样式。
    return this.isDarkMode ? LUMEN_DARK_THEME : LUMEN_LIGHT_THEME;
  }

  private getSelectedTask(): SpikeTask {
    const matchedTasks: SpikeTask[] = M0_M1_SPIKES.filter((item: SpikeTask) => item.id === this.selectedTaskId);
    return matchedTasks.length > 0 ? matchedTasks[0] : M0_M1_SPIKES[0];
  }

  private getSelectedM2Task(): M2AcceptanceTask {
    const matchedTasks: M2AcceptanceTask[] = this.getAllAcceptanceTasks().filter((item: M2AcceptanceTask) => item.id === this.selectedM2TaskId);
    return matchedTasks.length > 0 ? matchedTasks[0] : M2_ACCEPTANCE_TASKS[0];
  }

  private onFirstAppear(): void {
    this.updateEditorSession(EditorSessionService.createBlankSession(), true);
    this.writeSessionAutoSnapshot(this.editorSession);
    this.resetHistory(this.editorSession);
    this.refreshSystemTheme();
    void this.refreshRemoteConfig();
    void this.refreshEntitlement();
    this.feedbackSubmitMessage = '未提交';
    this.feedbackQueryStatus = 'all';
    void this.logEvent('app_open');
    this.refreshM9Readiness();
  }

  private getUiDeviceType(): 'pc' | 'pad' | 'unknown' {
    // 当前产品阶段以平板/PC 双端发布为主，先按 pad 上报。
    return this.currentView === 'editor' ? 'pad' : 'pc';
  }

  private logEvent(name: AnalyticsEventName): void {
    const event: AnalyticsEvent = {
      name,
      anonymousDeviceId: this.getDeviceId(),
      appVersion: FALLBACK_APP_VERSION,
      deviceType: 'pad',
      occurredAt: new Date().toISOString()
    };
    void BackendService.sendEvent(event);
  }

  private getDeviceId(): string {
    return this.localDeviceId;
  }

  private getFeedbackTypeLabel(): string {
    if (this.feedbackType === 'suggestion') {
      return '产品建议';
    }
    if (this.feedbackType === 'bug') {
      return 'Bug';
    }
    if (this.feedbackType === 'crash') {
      return '崩溃';
    }
    if (this.feedbackType === 'rawCompatibility') {
      return 'RAW 兼容';
    }
    if (this.feedbackType === 'importExport') {
      return '导入导出';
    }
    if (this.feedbackType === 'subscription') {
      return '订阅';
    }
    return '其他';
  }

  private refreshSystemTheme(): void {
    this.isDarkMode = this.readSystemDarkModeFromContext();
  }

  private readSystemDarkModeFromContext(): boolean {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return false;
    }

    const hostConfig = hostContext.config as unknown as Record<string, unknown>;
    const rawColorMode = hostConfig['colorMode'];
    if (typeof rawColorMode === 'string') {
      return rawColorMode.toLowerCase() === 'dark';
    }
    if (typeof rawColorMode === 'number') {
      // API 文档里 colorMode 常见为 number 枚举，不同版本常量值可能存在差异。
      // 通过语义白名单兼容“深色”可能的取值。
      return rawColorMode === 2 || rawColorMode === 3;
    }
    return false;
  }

  private updatePanInputModeFromEvent(event: GestureEvent | TouchEvent): void {
    const rawEvent = event as unknown as Record<string, unknown>;
    const sourceValue = this.extractInputSourceValue(rawEvent);
    this.activePanInputType = this.isStylusInputSource(sourceValue) ? 'stylus' : 'touch';
  }

  private extractInputSourceValue(rawEvent: Record<string, unknown>): unknown {
    const sourceFromEvent = rawEvent['source'];
    if (sourceFromEvent !== undefined) {
      return sourceFromEvent;
    }

    const changedTouches = rawEvent['changedTouches'];
    if (Array.isArray(changedTouches) && changedTouches.length > 0) {
      const firstTouch = changedTouches[0] as Record<string, unknown>;
      const changedSource = firstTouch['sourceType'];
      if (changedSource !== undefined) {
        return changedSource;
      }
      return firstTouch['source'];
    }

    const touches = rawEvent['touches'];
    if (Array.isArray(touches) && touches.length > 0) {
      const firstTouch = touches[0] as Record<string, unknown>;
      const touchSource = firstTouch['sourceType'];
      if (touchSource !== undefined) {
        return touchSource;
      }
      return firstTouch['source'];
    }

    return undefined;
  }

  private isStylusInputSource(value: unknown): boolean {
    if (typeof value === 'string') {
      const sourceText = value.toLowerCase();
      return sourceText.includes('stylus') || sourceText.includes('pen') || sourceText.includes('pencil');
    }
    if (typeof value === 'number') {
      // 兼容常见系统枚举差异：4/5/6 常见于手写笔来源的取值候选。
      return value === 4 || value === 5 || value === 6;
    }
    return false;
  }

  // 限制每次增量步长，减少 M-Pencil 采样抖动导致的过大偏移。
  private calculatePanStep(rawDelta: number, useStylusScale: boolean): number {
    const scaledDelta = rawDelta * (useStylusScale ? this.penPanScaleStylus : this.penPanScaleTouch);
    if (!useStylusScale) {
      return scaledDelta;
    }

    const absDelta = Math.abs(scaledDelta);
    if (absDelta <= this.penPanStepLimitPx) {
      return scaledDelta;
    }
    return (scaledDelta > 0 ? 1 : -1) * this.penPanStepLimitPx;
  }

  // 同步清理两处手势偏移基准，防止切换输入设备后出现一次性漂移。
  private resetPanOffsets(): void {
    this.editorLastPanOffsetX = 0;
    this.editorLastPanOffsetY = 0;
    this.lastPanOffsetX = 0;
    this.lastPanOffsetY = 0;
  }

  private undo(): void {
    if (!this.canUndoHistory()) {
      return;
    }
    this.restoreHistorySession(this.editorHistoryCursor - 1);
    this.selectedTaskId = 'M5-002';
    this.logEvent('project_create');
  }

  private redo(): void {
    if (!this.canRedoHistory()) {
      return;
    }
    this.restoreHistorySession(this.editorHistoryCursor + 1);
    this.selectedTaskId = 'M5-002';
    this.logEvent('project_create');
  }

  private async refreshRemoteConfig(): Promise<void> {
    const config: RemoteConfig | undefined = await BackendService.loadRemoteConfig();
    if (config === undefined) {
      this.remoteConfigMessage = '远程配置读取失败，使用本地兜底';
      return;
    }

    this.remoteVersionText = config.version.toString();
    this.remoteConfigMessage = `V${config.version} 已读取，灰度项：高级调整 ${config.featureFlags.enableAdvancedAdjustments ? '开' : '关'}, 蒙版 ${config.featureFlags.enableMaskTools ? '开' : '关'}`;
  }

  private async refreshEntitlement(): Promise<void> {
    const token: SignedEntitlementToken | undefined = await BackendService.loadEntitlement(this.getDeviceId(), FALLBACK_APP_VERSION);
    if (token === undefined) {
      this.entitlementMessage = '订阅刷新失败';
      this.entitlementPlanMessage = 'free';
      this.entitlementFeatureMessage = 'basic_edit · raw_preview · jpeg_export';
      return;
    }

    this.entitlementMessage = `${token.deviceId} · ${token.expiresAt}`;
    this.entitlementPlanMessage = `${token.plan} (版本 ${token.entitlementVersion})`;
    this.entitlementFeatureMessage = token.features.length === 0 ? '无可用特性' : token.features.join(' · ');
  }

  private async submitFeedback(): Promise<void> {
    this.feedbackSubmitMessage = '提交中';
    const response: FeedbackCreateResponse | undefined = await BackendService.submitFeedback({
      type: this.feedbackType,
      title: this.feedbackTitleText.trim() || `${this.getFeedbackTypeLabel()} 提交`,
      description: this.feedbackDescriptionText.trim() || '用户未填写描述内容。',
      appVersion: FALLBACK_APP_VERSION,
      deviceType: this.getUiDeviceType(),
      systemVersion: 'HarmonyOS',
      contact: this.feedbackContactText.trim() || undefined,
      includeDiagnosticLog: false,
      includeScreenshotHint: false
    });

    if (response === undefined) {
      this.feedbackSubmitMessage = '反馈提交失败';
      this.refreshM9Readiness();
      return;
    }

    this.feedbackSubmitMessage = `反馈提交成功：${response.feedbackId}（${response.status}）`;
    this.feedbackTitleText = '';
    this.feedbackDescriptionText = '';
    this.feedbackContactText = '';
    this.refreshM9Readiness();
    void this.logEvent('feedback_submit');
  }

  private switchFeedbackType(nextType: FeedbackType): void {
    this.feedbackType = nextType;
    this.selectedTaskId = 'M7-001';
    this.feedbackSubmitMessage = '未提交';
  }

  private getAllAcceptanceTasks(): M2AcceptanceTask[] {
    // 采用 concat 组织任务列表，避免在该鸿蒙版本中触发不兼容的数组展开报错。
    return M2_ACCEPTANCE_TASKS.concat(
      M3_ACCEPTANCE_TASKS,
      M4_ACCEPTANCE_TASKS,
      M5_M9_ACCEPTANCE_TASKS
    );
  }

  private resetHistory(session: EditorSession): void {
    const snapshot = EditorSessionService.cloneSession(session);
    this.editorHistory = [snapshot];
    this.editorHistoryCursor = 0;
    this.updateHistoryState();
  }

  private pushHistory(session: EditorSession): void {
    const nextSnapshot = EditorSessionService.cloneSession(session);
    if (this.editorHistoryCursor < this.editorHistory.length - 1) {
      this.editorHistory = this.editorHistory.slice(0, this.editorHistoryCursor + 1);
    }

    this.editorHistory.push(nextSnapshot);
    if (this.editorHistory.length > MAX_EDITOR_HISTORY_STEPS) {
      const overflow = this.editorHistory.length - MAX_EDITOR_HISTORY_STEPS;
      this.editorHistory.splice(0, overflow);
    }

    this.editorHistoryCursor = this.editorHistory.length - 1;
    this.updateHistoryState();
  }

  private updateEditorSession(nextSession: EditorSession, recordHistory: boolean = true): void {
    this.editorSession = nextSession;
    if (recordHistory) {
      this.pushHistory(nextSession);
    }
    this.updateHistoryState();
  }

  private updateHistoryState(): void {
    this.canUndo = this.editorHistoryCursor > 0;
    this.canRedo = this.editorHistoryCursor < this.editorHistory.length - 1 && this.editorHistory.length > 0;
  }

  private restoreHistorySession(targetIndex: number): void {
    if (targetIndex < 0 || targetIndex >= this.editorHistory.length) {
      this.editorStatusMessage = '历史记录索引越界';
      return;
    }

    const targetSession = EditorSessionService.cloneSession(this.editorHistory[targetIndex]);
    this.editorHistoryCursor = targetIndex;
    this.editorSession = targetSession;
    this.editorStatusMessage = `已回到历史记录 ${targetIndex + 1}/${this.editorHistory.length}`;
    this.updateHistoryState();
  }

  private canUndoHistory(): boolean {
    return this.editorHistoryCursor > 0;
  }

  private canRedoHistory(): boolean {
    return this.editorHistoryCursor >= 0 && this.editorHistoryCursor < this.editorHistory.length - 1;
  }

  private openHome(): void {
    this.currentView = 'home';
    void this.refreshRemoteConfig();
    this.refreshM9Readiness();
  }

  private openM1Launchpad(): void {
    this.currentView = 'm1';
  }

  private openEditor(): void {
    this.currentView = 'editor';
    this.restoreSessionFromLocal();
    this.refreshM9Readiness();
  }

  private createBlankEditorProject(): void {
    const newSession = EditorSessionService.createBlankSession();
    this.updateEditorSession(newSession, false);
    this.resetHistory(newSession);
    this.writeSessionAutoSnapshot(newSession);
    this.editorStatusMessage = '已创建空白项目，可继续导入素材或添加图层';
    this.touchImportStatus = '尚未接收到碰一碰素材';
    this.pendingTouchCandidate = EMPTY_TOUCH_IMPORT_CANDIDATE;
    this.hasPendingTouchCandidate = false;
    this.currentView = 'editor';
    void this.saveSessionToFile();
    this.refreshM9Readiness();
  }

  private createEditorProjectFromAsset(asset: ImportedAsset): void {
    const createdSession = EditorSessionService.createSessionFromAsset(asset);
    this.updateEditorSession(createdSession, false);
    this.resetHistory(createdSession);
    this.writeSessionAutoSnapshot(createdSession);
    this.editorStatusMessage = `已用 ${asset.fileName} 创建编辑项目`;
    this.currentView = 'editor';
    void this.saveSessionToFile();
    this.refreshM9Readiness();
  }

  private appendAssetToEditor(asset: ImportedAsset): void {
    const nextSession = EditorSessionService.appendAssetAsLayer(this.editorSession, asset);
    this.updateEditorSession(nextSession);
    this.editorStatusMessage = `已追加图层：${asset.fileName}`;
    this.currentView = 'editor';
    this.refreshM9Readiness();
  }

  private selectEditorTool(toolName: string): void {
    const nextSession = EditorSessionService.updateTool(this.editorSession, toolName);
    this.updateEditorSession(nextSession, false);
    this.editorStatusMessage = `当前工具：${toolName}`;
  }

  private selectEditorLayer(layerId: string): void {
    const nextSession = EditorSessionService.updateSelectedLayer(this.editorSession, layerId);
    this.updateEditorSession(nextSession, false);
    this.editorStatusMessage = `当前图层：${this.getEditorLayerName(layerId)}`;
  }

  private selectEditorPanel(panelName: string): void {
    const nextSession = EditorSessionService.updateActivePanel(this.editorSession, panelName);
    this.updateEditorSession(nextSession, false);
  }

  private getEditorLayerName(layerId: string): string {
    const matchedLayers = this.editorSession.document.layers.filter((layer: EditorLayer) => layer.id === layerId);
    return matchedLayers.length > 0 ? matchedLayers[0].name : '未选中图层';
  }

  private zoomEditorCanvas(delta: number): void {
    const nextZoom = Math.max(0.25, Math.min(4, this.editorSession.viewport.zoom + delta));
    const nextSession = EditorSessionService.updateViewport(this.editorSession, {
      zoom: nextZoom,
      offsetX: this.editorSession.viewport.offsetX,
      offsetY: this.editorSession.viewport.offsetY,
      rotation: this.editorSession.viewport.rotation
    });
    this.updateEditorSession(nextSession);
  }

  private resetEditorCanvas(): void {
    const resetSession = EditorSessionService.updateViewport(this.editorSession, {
      zoom: 1,
      offsetX: 0,
      offsetY: 0,
      rotation: 0
    });
    this.updateEditorSession(resetSession);
    this.editorLastPanOffsetX = 0;
    this.editorLastPanOffsetY = 0;
  }

  private saveContinuationSnapshot(): void {
    const savedSession = EditorSessionService.markSaved(this.editorSession);
    this.updateEditorSession(savedSession, true);
    this.continuationPayload = ContinuationService.buildContinuationPayload(savedSession);
    this.hasContinuationPayload = true;
    this.continuationStatus = ContinuationService.describePayload(this.continuationPayload);
    this.editorStatusMessage = '自由流转现场已保存，可在目标设备恢复 UI 状态';
  }

  private restoreContinuationSnapshot(): void {
    this.continuationStatus = ContinuationService.validateProjectSnapshot(
      this.hasContinuationPayload ? this.continuationPayload : EMPTY_CONTINUATION_PAYLOAD
    );
    if (!this.hasContinuationPayload) {
      return;
    }

    const viewportSession = EditorSessionService.updateViewport(this.editorSession, this.continuationPayload.viewport);
    const toolSession = EditorSessionService.updateTool(viewportSession, this.continuationPayload.activeTool);
    const layerSession = EditorSessionService.updateSelectedLayer(toolSession, this.continuationPayload.selectedLayerId);
    const panelSession = EditorSessionService.updateActivePanel(layerSession, this.continuationPayload.activePanel);
    this.updateEditorSession(panelSession);
    this.editorStatusMessage = '已恢复自由流转现场：画布、工具、图层和面板状态已回放';
  }

  private simulateTouchImportFromLastAsset(): void {
    if (!this.hasImportedAsset) {
      this.touchImportStatus = '请先通过图库或文件入口导入一张素材，再模拟碰一碰接收';
      return;
    }

    this.pendingTouchCandidate = TouchImportService.createCandidateFromAuthorizedAsset(this.importedAsset, true);
    this.hasPendingTouchCandidate = true;
    this.touchImportStatus = TouchImportService.describeCandidate(this.pendingTouchCandidate);
    this.currentView = 'editor';
    this.refreshM9Readiness();
  }

  private createProjectFromTouchImport(): void {
    if (!this.hasPendingTouchCandidate) {
      this.touchImportStatus = '没有可处理的碰一碰素材';
      return;
    }

    this.createEditorProjectFromAsset(this.pendingTouchCandidate.asset);
    this.touchImportStatus = `已从碰一碰素材创建项目：${this.pendingTouchCandidate.asset.fileName}`;
    this.pendingTouchCandidate = EMPTY_TOUCH_IMPORT_CANDIDATE;
    this.hasPendingTouchCandidate = false;
    this.refreshM9Readiness();
  }

  private appendTouchImportAsLayer(): void {
    if (!this.hasPendingTouchCandidate) {
      this.touchImportStatus = '没有可处理的碰一碰素材';
      return;
    }

    this.appendAssetToEditor(this.pendingTouchCandidate.asset);
    this.touchImportStatus = `已追加碰一碰图层：${this.pendingTouchCandidate.asset.fileName}`;
    this.pendingTouchCandidate = EMPTY_TOUCH_IMPORT_CANDIDATE;
    this.hasPendingTouchCandidate = false;
    this.refreshM9Readiness();
  }

  private async importFromPhotoLibrary(): Promise<void> {
    if (this.activeImportAction !== '') {
      this.importMessage = '当前已有导入任务，请先完成或取消';
      return;
    }

    this.activeImportAction = 'photo';
    this.hasImportedAsset = false;
    this.importMessage = '正在打开系统图库...';
    try {
      const asset = await ImportService.pickFromPhotoLibrary();
      this.handleImportResult(asset, '图库导入已取消');
    } catch (error) {
      this.importMessage = ImportService.formatImportError(error as Error);
    } finally {
      this.activeImportAction = '';
    }
  }

  private async importFromFilePicker(): Promise<void> {
    if (this.activeImportAction !== '') {
      this.importMessage = '当前已有导入任务，请先完成或取消';
      return;
    }

    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      this.importMessage = '导入失败：未获取到 UIAbilityContext';
      return;
    }

    this.activeImportAction = 'file';
    this.hasImportedAsset = false;
    this.importMessage = '正在打开文件选择器...';
    try {
      const asset = await ImportService.pickFromFile(hostContext);
      this.handleImportResult(asset, '文件导入已取消');
    } catch (error) {
      this.importMessage = ImportService.formatImportError(error as Error);
    } finally {
      this.activeImportAction = '';
    }
  }

  private handleImportResult(asset: ImportedAsset | undefined, cancelMessage: string): void {
    if (asset === undefined) {
      this.importMessage = cancelMessage;
      this.importEventText = cancelMessage;
      return;
    }

    this.importedAsset = asset;
    this.hasImportedAsset = true;
    this.importMessage = `${asset.source}导入成功：${asset.fileName}`;
    this.rawProbeMessage = asset.isRawCandidate ? 'RAW 已导入，可进入 M1-003 探测' : '图片已导入，可继续验证项目读写';
    this.rawProbeResult = EMPTY_RAW_RESULT;
    this.rawImageInfoText = '尚未读取';
    this.rawPreviewStatusText = '尚未生成';
    this.rawProbeRevision += 1;
    this.projectMessage = '已导入新文件，请重新保存项目 JSON';
    this.projectVersionText = '尚未读取';
    this.projectLayerCountText = '尚未读取';
    this.projectPathText = '尚未读取';
    this.projectImportedUriText = '尚未读取';
    this.importEventText = `${asset.source}导入成功：${asset.fileName}`;
    this.logEvent(asset.isRawCandidate ? 'raw_import' : 'image_import');

    if (this.currentView === 'home') {
      this.createEditorProjectFromAsset(asset);
      return;
    }
    if (this.currentView === 'editor') {
      this.appendAssetToEditor(asset);
      return;
    }

    this.selectedTaskId = 'M1-002';
    void this.saveSessionToFile();
  }

  private async runRawProbe(): Promise<void> {
    if (!this.hasImportedAsset) {
      this.rawProbeMessage = '请先通过图库或文件入口导入 RAW';
      return;
    }

    this.rawProbeMessage = '正在用 ImageKit 探测 RAW...';
    try {
      const result = await RawProbeService.probe(this.importedAsset);
      this.rawProbeResult = result;
      this.rawImageInfoText = result.imageInfo;
      this.rawPreviewStatusText = result.previewStatus;
      this.rawProbeMessage = result.status;
      this.rawProbeRevision += 1;
      this.selectedTaskId = 'M1-003';
      this.logEvent('project_create');
    } catch (error) {
      this.rawProbeMessage = RawProbeService.formatError(error as Error);
    }
  }

  private resetCanvasProbe(): void {
    this.canvasScale = 1;
    this.canvasOffsetX = 0;
    this.canvasOffsetY = 0;
    this.lastPanOffsetX = 0;
    this.lastPanOffsetY = 0;
  }

  private zoomCanvas(delta: number): void {
    const nextScale = this.canvasScale + delta;
    this.canvasScale = Math.max(0.5, Math.min(3, nextScale));
    this.selectedTaskId = 'M1-004';
  }

  private toggleEditorLayerVisibility(layerId: string): void {
    if (this.isEditorLayerLocked(layerId)) {
      this.editorStatusMessage = `图层已锁定，无法修改显隐：${this.getEditorLayerName(layerId)}`;
      return;
    }

    const nextSession = EditorSessionService.updateLayerVisibility(this.editorSession, layerId);
    this.updateEditorSession(nextSession);
    this.editorStatusMessage = `图层显隐已更新：${this.getEditorLayerName(layerId)}`;
    this.selectedTaskId = 'M4-001';
  }

  private adjustEditorLayerOpacity(layerId: string, delta: number): void {
    if (this.isEditorLayerLocked(layerId)) {
      this.editorStatusMessage = `图层已锁定，无法修改透明度：${this.getEditorLayerName(layerId)}`;
      return;
    }

    const nextSession = EditorSessionService.updateLayerOpacity(this.editorSession, layerId, delta);
    this.updateEditorSession(nextSession);
    const matched = this.editorSession.document.layers.filter((layer: EditorLayer) => layer.id === layerId);
    const opacityText = matched.length > 0 ? Math.round(matched[0].opacity * 100) : 0;
    this.editorStatusMessage = `图层透明度已更新：${this.getEditorLayerName(layerId)} ${opacityText}%`;
    this.selectedTaskId = 'M4-001';
  }

  private moveEditorLayer(layerId: string, direction: 'up' | 'down'): void {
    if (this.isEditorLayerLocked(layerId)) {
      this.editorStatusMessage = `图层已锁定，无法重排：${this.getEditorLayerName(layerId)}`;
      return;
    }

    const movedSession = direction === 'up'
      ? EditorSessionService.moveLayerUp(this.editorSession, layerId)
      : EditorSessionService.moveLayerDown(this.editorSession, layerId);

    if (movedSession === this.editorSession) {
      this.editorStatusMessage = `图层已在边界，无法${direction === 'up' ? '上移' : '下移'}：${this.getEditorLayerName(layerId)}`;
      return;
    }

    this.updateEditorSession(movedSession);
    this.editorStatusMessage = `图层顺序已更新：${this.getEditorLayerName(layerId)} ${direction === 'up' ? '上移' : '下移'}`;
    this.selectedTaskId = 'M4-001';
  }

  private moveEditorLayerUp(layerId: string): void {
    this.moveEditorLayer(layerId, 'up');
  }

  private moveEditorLayerDown(layerId: string): void {
    this.moveEditorLayer(layerId, 'down');
  }

  private toggleEditorLayerLock(layerId: string): void {
    const nextSession = EditorSessionService.toggleLayerLock(this.editorSession, layerId);
    this.updateEditorSession(nextSession);
    this.editorStatusMessage = `图层锁定状态已切换：${this.getEditorLayerName(layerId)}`;
    this.selectedTaskId = 'M4-001';
  }

  private cycleEditorLayerBlendMode(layerId: string): void {
    if (this.isEditorLayerLocked(layerId)) {
      this.editorStatusMessage = `图层已锁定，无法切换混合模式：${this.getEditorLayerName(layerId)}`;
      return;
    }

    const nextSession = EditorSessionService.cycleLayerBlendMode(this.editorSession, layerId);
    this.updateEditorSession(nextSession);
    const currentLayer = this.editorSession.document.layers.filter((item: EditorLayer) => item.id === layerId);
    const currentBlendMode = currentLayer.length > 0 ? currentLayer[0].blendMode : '--';
    this.editorStatusMessage = `图层混合模式已切换：${this.getEditorLayerName(layerId)} -> ${currentBlendMode}`;
    this.selectedTaskId = 'M4-001';
  }

  private updateLayerVisibility(layerId: string): void {
    let nextVisible: boolean = true;
    const layerName = this.getLayerName(layerId);
    this.layerItems = this.layerItems.map((layer: LayerPreviewItem) => {
      if (layer.id !== layerId) {
        return layer;
      }
      nextVisible = !layer.visible;
      return {
        id: layer.id,
        name: layer.name,
        visible: nextVisible,
        opacity: layer.opacity,
        color: layer.color,
        x: layer.x,
        y: layer.y,
        width: layer.width,
        height: layer.height
      };
    });
    this.activeLayerId = layerId;
    this.layerRevision += 1;
    this.layerProbeMessage = `${nextVisible ? '已显示' : '已隐藏'}：${layerName}`;
    this.selectedTaskId = 'M1-005';
  }

  private updateLayerOpacity(layerId: string, delta: number): void {
    let nextOpacity: number = 1;
    const layerName = this.getLayerName(layerId);
    this.layerItems = this.layerItems.map((layer: LayerPreviewItem) => {
      if (layer.id !== layerId) {
        return layer;
      }
      nextOpacity = Math.max(0.1, Math.min(1, layer.opacity + delta));
      return {
        id: layer.id,
        name: layer.name,
        visible: layer.visible,
        opacity: nextOpacity,
        color: layer.color,
        x: layer.x,
        y: layer.y,
        width: layer.width,
        height: layer.height
      };
    });
    this.activeLayerId = layerId;
    this.layerRevision += 1;
    this.layerProbeMessage = `${layerName} 不透明度：${Math.round(nextOpacity * 100)}%`;
    this.selectedTaskId = 'M1-005';
  }

  private getLayerName(layerId: string): string {
    const matchedLayers = this.layerItems.filter((layer: LayerPreviewItem) => layer.id === layerId);
    return matchedLayers.length > 0 ? matchedLayers[0].name : '未知图层';
  }

  private isEditorLayerLocked(layerId: string): boolean {
    const matchedLayers = this.editorSession.document.layers.filter((layer: EditorLayer) => layer.id === layerId);
    return matchedLayers.length > 0 ? matchedLayers[0].locked : false;
  }

  private getEditorLayerBlendMode(layerId: string): string {
    const matchedLayers = this.editorSession.document.layers.filter((layer: EditorLayer) => layer.id === layerId);
    return matchedLayers.length > 0 ? matchedLayers[0].blendMode : 'normal';
  }

  private canMoveLayerUp(layerId: string): boolean {
    const layers = this.editorSession.document.layers;
    const index = layers.findIndex((item: EditorLayer) => item.id === layerId);
    return index > 0;
  }

  private canMoveLayerDown(layerId: string): boolean {
    const layers = this.editorSession.document.layers;
    const index = layers.findIndex((item: EditorLayer) => item.id === layerId);
    return index >= 0 && index < layers.length - 1;
  }

  private getLayerVisible(layerId: string): boolean {
    const matchedLayers = this.layerItems.filter((layer: LayerPreviewItem) => layer.id === layerId);
    return matchedLayers.length > 0 ? matchedLayers[0].visible : false;
  }

  private getLayerOpacityPercent(layerId: string): string {
    const matchedLayers = this.layerItems.filter((layer: LayerPreviewItem) => layer.id === layerId);
    if (matchedLayers.length === 0) {
      return '--';
    }
    return `${Math.round(matchedLayers[0].opacity * 100)}%`;
  }

  private selectLayer(layerId: string): void {
    this.activeLayerId = layerId;
    this.layerRevision += 1;
    this.layerProbeMessage = `当前操作图层：${this.getLayerName(layerId)}`;
    this.selectedTaskId = 'M1-005';
  }

  private getLayerRenderKey(layer: LayerPreviewItem): string {
    // ArkUI ForEach 会根据 key 复用子组件，M1 验收需要把显隐和透明度变化也纳入 key。
    const opacityValue = Math.round(layer.opacity * 100);
    const activeFlag = this.activeLayerId === layer.id ? 'active' : 'idle';
    return `${layer.id}-${layer.visible}-${opacityValue}-${activeFlag}-${this.layerRevision}`;
  }

  private runProjectRoundTrip(): void {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      this.projectMessage = '项目文件验证失败：未获取到 Context';
      return;
    }
    if (!this.hasImportedAsset) {
      this.projectMessage = '请先导入一张图片或 RAW，再保存项目 JSON';
      return;
    }

    try {
      const result = ProjectFileService.runRoundTrip(hostContext, this.importedAsset, this.layerItems);
      this.projectMessage = result.status;
      this.projectVersionText = result.documentVersion.toString();
      this.projectLayerCountText = result.layerCount.toString();
      this.projectPathText = result.path;
      this.projectImportedUriText = result.importedUri;
      this.resetHistory(this.editorSession);
      this.selectedTaskId = 'M1-006';
      this.logEvent('project_create');
      this.refreshM9Readiness();
    } catch (error) {
      this.projectMessage = ProjectFileService.formatError(error as Error);
      this.refreshM9Readiness();
      this.logEvent('project_create');
    }
  }

  private async saveSessionToFile(): Promise<void> {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      this.sessionRecoveredMessage = '保存会话失败：未拿到 Context';
      return;
    }

    try {
      const result = ProjectFileService.saveSession(hostContext, this.editorSession);
      this.sessionRecoveredMessage = result.status;
      this.sessionRecoveredPathText = result.path;
      this.sessionRecoveredVersionText = result.documentVersion.toString();
      this.sessionRecoveredLayerCountText = result.layerCount.toString();
      this.sessionRecoveredImportedUriText = result.importedUri;
      this.refreshM9Readiness();
    } catch (error) {
      this.sessionRecoveredMessage = ProjectFileService.formatError(error as Error);
      this.refreshM9Readiness();
      this.logEvent('project_create');
    }
  }

  private writeSessionAutoSnapshot(session: EditorSession): void {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }

    ProjectFileService.writeSessionSnapshot(hostContext, session);
  }

  private restoreSessionFromLocal(): void {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }

    const sessionFromFile = ProjectFileService.loadSession(hostContext);
    if (sessionFromFile === undefined) {
      this.sessionRecoveredMessage = '无可恢复会话';
      return;
    }

    this.updateEditorSession(sessionFromFile, false);
    this.resetHistory(sessionFromFile);
    this.sessionRecoveredPathText = ProjectFileService.getSessionFilePath(hostContext);
    this.sessionRecoveredMessage = `已恢复本地会话：${sessionFromFile.document.projectName}`;
    this.sessionRecoveredVersionText = sessionFromFile.document.documentVersion.toString();
    this.sessionRecoveredLayerCountText = sessionFromFile.document.layers.length.toString();
    this.sessionRecoveredImportedUriText = sessionFromFile.document.importedAsset.uri;
    this.refreshM9Readiness();
  }

  private exportCurrentCanvas(format: 'jpeg' | 'png'): void {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      this.projectMessage = '导出失败：未拿到 Context';
      return;
    }

    try {
      const result = ProjectFileService.exportAsPreview(hostContext, this.editorSession, format);
      const newRecord = `${format.toUpperCase()} · ${result.width}x${result.height} · ${result.exportedAt} · ${result.path}`;
      const nextRecords = this.exportRecords.slice(0, 5);
      nextRecords.unshift(newRecord);
      this.exportRecords = nextRecords;
      this.projectMessage = `导出成功：${result.path}`;
      this.selectedTaskId = 'M5-003';
      this.logEvent('export_success');
      this.refreshM9Readiness();
    } catch (error) {
      this.projectMessage = ProjectFileService.formatError(error as Error);
      this.logEvent('export_failed');
      this.refreshM9Readiness();
    }
  }

  private refreshM9Readiness(): void {
    const readiness: string[] = [];
    if (this.currentView !== 'editor') {
      readiness.push('√ 主入口可见：首页、编辑器、技术门禁按钮可切换。');
    }

    const hasSessionSave = this.sessionRecoveredMessage.includes('成功');
    readiness.push(hasSessionSave ? '√ 会话保存成功：可读取本地快照。' : '× 会话保存尚未成功：请先保存一次会话。');

    const hasSessionRestore = this.sessionRecoveredMessage.startsWith('已恢复本地会话');
    readiness.push(hasSessionRestore ? '√ 会话恢复可用。' : '× 会话恢复未执行。');

    const hasHistory = this.canUndo || this.canRedo;
    readiness.push(hasHistory ? '√ 历史记录栈已发生变化，可做撤销/重做。' : '× 历史记录未触发：建议修改图层后再重试。');

    const hasExportRecord = this.exportRecords.length > 0;
    readiness.push(hasExportRecord ? '√ 导出闭环可见，导出记录有返回。' : '× 导出记录为空：请执行一次导出。');

    const hasFeedback = this.feedbackSubmitMessage !== '未提交';
    readiness.push(hasFeedback ? '√ 反馈提交流转入口已就绪。' : '× 反馈提交尚未触发。');

    const hasEntitlement = this.entitlementPlanMessage !== '未加载' && this.entitlementPlanMessage !== '';
    readiness.push(hasEntitlement ? '√ 订阅与远程配置可刷新。' : '× 订阅/远程配置未刷新。');

    this.m9ReadinessText = readiness.join('\n');
  }

  build() {
    Row() {
      Column({ space: 18 }) {
        if (this.currentView === 'editor') {
          this.editorShell()
        } else if (this.currentView === 'm1') {
          this.m1Launchpad()
        } else {
          this.homeShell()
        }
      }
      .width('96%')
      .padding(32)
      .alignItems(HorizontalAlign.Start)
    }
    .onAppear(() => {
      this.onFirstAppear();
    })
    .width('100%')
    .height('100%')
    .backgroundColor(this.themeTokens.background)
    .justifyContent(FlexAlign.Start)
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }

  @Builder
  private appHeader(subtitle: string) {
    Row() {
      Column({ space: 8 }) {
        Text('Lumen')
          .fontSize(40)
          .fontWeight(FontWeight.Bold)

        Text(subtitle)
          .fontSize(18)
          .fontColor(this.themeTokens.textTertiary)
      }
      .alignItems(HorizontalAlign.Start)

      Blank()

      Row({ space: 8 }) {
        Button('首页')
          .onClick(() => {
            this.openHome();
          })

        Button('编辑器')
          .onClick(() => {
            this.openEditor();
          })

        Button('技术门禁')
          .onClick(() => {
            this.openM1Launchpad();
          })
      }

      Text(`API ${REQUIRED_HARMONY_API_LEVEL}+`)
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.themeTokens.textPrimary)
        .padding({ left: 12, right: 12, top: 6, bottom: 6 })
        .borderRadius(6)
        .backgroundColor(this.themeTokens.successBg)
    }
    .width('100%')

    Row({ space: 8 }) {
      ForEach(TARGET_DEVICE_TYPES, (deviceType: string) => {
        Text(deviceType)
          .fontSize(12)
          .fontColor(this.themeTokens.textSecondary)
          .padding({ left: 10, right: 10, top: 4, bottom: 4 })
          .borderRadius(6)
          .backgroundColor(this.themeTokens.control)
      }, (deviceType: string) => deviceType)
    }

    Row({ space: 8 }) {
      ForEach(TARGET_DEVICE_PROFILES, (profile: string) => {
        Text(profile)
          .fontSize(12)
          .fontColor(this.themeTokens.textSecondary)
          .padding({ left: 10, right: 10, top: 4, bottom: 4 })
          .borderRadius(6)
          .backgroundColor(this.themeTokens.panelMuted)
      }, (profile: string) => profile)
    }
  }

  @Builder
  private homeShell() {
    this.appHeader('M2 编辑器空壳')

    Row({ space: 12 }) {
      Button('新建项目')
        .onClick(() => {
          this.createBlankEditorProject();
        })

      Button('图库导入并新建')
        .enabled(this.activeImportAction !== 'photo')
        .onClick(() => {
          this.importFromPhotoLibrary();
        })

      Button('文件 / RAW 导入并新建')
        .enabled(this.activeImportAction !== 'file')
        .onClick(() => {
          this.importFromFilePicker();
        })

      Button('打开编辑器')
        .onClick(() => {
          this.openEditor();
        })
    }

    Row({ space: 18 }) {
      Column({ space: 12 }) {
        Text('最近项目')
          .fontSize(22)
          .fontWeight(FontWeight.Bold)

        this.projectCard('未命名项目', '空白画布 · Display P3 · 本地草稿', '继续编辑')
        this.projectCard(this.editorSession.document.projectName, `${this.editorSession.document.layers.length} 个图层 · ${this.editorSession.document.colorProfile}`, '打开当前')
      }
      .width('38%')
      .padding(18)
      .borderRadius(8)
      .backgroundColor(this.themeTokens.panelStrong)

      Column({ space: 12 }) {
        Row() {
            Text('M2 ~ M9 验收任务')
            .fontSize(22)
            .fontWeight(FontWeight.Bold)

          Blank()

          Text('点击任务查看步骤')
            .fontSize(12)
            .fontColor(this.themeTokens.textDisabled)
        }
        .width('100%')

        ForEach(this.getAllAcceptanceTasks(), (task: M2AcceptanceTask) => {
          Row() {
            Column({ space: 4 }) {
              Text(`${task.id} ${task.title}`)
                .fontSize(15)
                .fontWeight(FontWeight.Medium)

              Text(`${task.phase} · ${task.status}`)
                .fontSize(12)
                .fontColor(this.themeTokens.textDisabled)
            }
            .alignItems(HorizontalAlign.Start)

            Blank()

            Text(task.status)
              .fontSize(12)
              .fontColor(this.themeTokens.infoText)
              .padding({ left: 8, right: 8, top: 4, bottom: 4 })
              .borderRadius(6)
              .backgroundColor(this.themeTokens.panelMuted)
          }
          .width('100%')
          .padding(12)
          .borderRadius(8)
          .backgroundColor(this.selectedM2TaskId === task.id ? this.themeTokens.panelMuted : this.themeTokens.panel)
          .onClick(() => {
            this.selectedM2TaskId = task.id;
          })
        }, (task: M2AcceptanceTask) => task.id)

        this.m2AcceptanceDetail()
      }
      .layoutWeight(1)
      .padding(18)
      .borderRadius(8)
      .backgroundColor(this.themeTokens.panelStrong)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
  }

  @Builder
  private m2AcceptanceDetail() {
    Column({ space: 8 }) {
      Text(`${this.getSelectedM2Task().id} 操作步骤`)
        .fontSize(18)
        .fontWeight(FontWeight.Bold)

      this.acceptanceInfoBlock('入口', this.getSelectedM2Task().entry)
      this.acceptanceInfoBlock('怎么操作', this.getSelectedM2Task().operationSteps)
      this.acceptanceInfoBlock('通过标准', this.getSelectedM2Task().passCriteria)
      this.acceptanceInfoBlock('失败记录', this.getSelectedM2Task().failRecord)
    }
    .width('100%')
    .padding(14)
    .borderRadius(8)
    .backgroundColor(this.themeTokens.panel)
  }

  @Builder
  private acceptanceInfoBlock(label: string, value: string) {
    Column({ space: 4 }) {
      Text(label)
        .fontSize(12)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.themeTokens.infoText)

      Text(value)
        .fontSize(12)
        .fontColor(this.themeTokens.textSecondary)
        .lineHeight(20)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private projectCard(title: string, summary: string, actionText: string) {
    Row() {
      Column({ space: 6 }) {
        Text(title)
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.themeTokens.textPrimary)

        Text(summary)
          .fontSize(13)
          .fontColor(this.themeTokens.textDisabled)
      }
      .alignItems(HorizontalAlign.Start)

      Blank()

      Button(actionText)
        .onClick(() => {
          this.openEditor();
        })
    }
    .width('100%')
    .padding(16)
    .borderRadius(8)
    .backgroundColor(this.themeTokens.panel)
  }

  @Builder
  private m1Launchpad() {
    this.appHeader('M0 / M1 技术门禁启动台')
    this.actionBar()
    this.taskAndDetail()
  }

  @Builder
  private editorShell() {
    this.appHeader('M2 正式编辑器骨架')

    Column({ space: 10 }) {
      this.editorTopBar()

      Row({ space: 12 }) {
        this.editorToolRail()
        this.editorCanvasPanel()
        this.editorSidePanel()
      }
      .width('100%')
      .height(610)
      .alignItems(VerticalAlign.Top)

      this.editorStatusBar()
    }
    .width('100%')
  }

  @Builder
  private editorTopBar() {
    Row({ space: 10 }) {
      Button('返回首页')
        .onClick(() => {
          this.openHome();
        })

      Text(this.editorSession.document.projectName)
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.themeTokens.textPrimary)

      Text(`v${this.editorSession.document.documentVersion}`)
        .fontSize(12)
        .fontColor(this.themeTokens.textTertiary)
        .padding({ left: 8, right: 8, top: 4, bottom: 4 })
        .borderRadius(6)
        .backgroundColor(this.themeTokens.control)

      Text(this.editorSession.dirty ? '未保存' : '已保存')
        .fontSize(12)
        .fontColor(this.editorSession.dirty ? this.themeTokens.warning : this.themeTokens.success)
        .padding({ left: 8, right: 8, top: 4, bottom: 4 })
        .borderRadius(6)
        .backgroundColor(this.editorSession.dirty ? this.themeTokens.warningBg : this.themeTokens.successBg)

      Blank()

      Button('图库导入为图层')
        .enabled(this.activeImportAction !== 'photo')
        .onClick(() => {
          this.importFromPhotoLibrary();
        })

      Button('文件 / RAW 导入为图层')
        .enabled(this.activeImportAction !== 'file')
        .onClick(() => {
          this.importFromFilePicker();
        })

      Button('保存流转现场')
        .onClick(() => {
          this.saveContinuationSnapshot();
        })

      Button('保存会话')
        .onClick(() => {
          void this.saveSessionToFile();
        })

      Button('恢复会话')
        .onClick(() => {
          this.restoreSessionFromLocal();
        })

      Button('撤销')
        .enabled(this.canUndo)
        .onClick(() => {
          this.undo();
        })

      Button('重做')
        .enabled(this.canRedo)
        .onClick(() => {
          this.redo();
        })

      Button('导出 JPEG')
        .onClick(() => {
          this.exportCurrentCanvas('jpeg');
        })

      Button('导出 PNG')
        .onClick(() => {
          this.exportCurrentCanvas('png');
        })
    }
    .width('100%')
    .padding(12)
    .borderRadius(8)
    .backgroundColor(this.themeTokens.panel)
  }

  @Builder
  private editorToolRail() {
    Column({ space: 8 }) {
      ForEach(['移动', '裁剪', '画笔', '蒙版', '文字', '形状', '选区', '修复'], (toolName: string) => {
        Button(toolName)
          .width(72)
          .backgroundColor(this.editorSession.activeTool === toolName ? this.themeTokens.controlActive : this.themeTokens.control)
          .fontColor(this.editorSession.activeTool === toolName ? this.themeTokens.panel : this.themeTokens.textPrimary)
          .onClick(() => {
            this.selectEditorTool(toolName);
          })
      }, (toolName: string) => toolName)
    }
    .width(92)
    .height('100%')
    .padding(10)
    .borderRadius(8)
    .backgroundColor(this.themeTokens.panel)
  }

  @Builder
  private editorCanvasPanel() {
    Column({ space: 10 }) {
      Row({ space: 10 }) {
        Button('-')
          .width(44)
          .onClick(() => {
            this.zoomEditorCanvas(-0.1);
          })

        Text(`${Math.round(this.editorSession.viewport.zoom * 100)}%`)
          .fontSize(14)
          .fontColor(this.themeTokens.textSecondary)

        Button('+')
          .width(44)
          .onClick(() => {
            this.zoomEditorCanvas(0.1);
          })

        Button('重置画布')
          .onClick(() => {
            this.resetEditorCanvas();
          })

        Text(`当前工具：${this.editorSession.activeTool}`)
          .fontSize(13)
          .fontColor(this.themeTokens.textTertiary)
      }
      .width('100%')

      Stack() {
        this.editorCanvasContent()
      }
      .width('100%')
      .layoutWeight(1)
      .borderRadius(8)
      .clip(true)
      .backgroundColor(this.themeTokens.borderStrong)
        .onTouch((event: TouchEvent) => {
          this.updatePanInputModeFromEvent(event);
        })
        .gesture(
        PanGesture({ fingers: 1, direction: PanDirection.All })
          .onActionStart((_event: GestureEvent) => {
            this.updatePanInputModeFromEvent(_event);
            this.resetPanOffsets();
          })
          .onActionUpdate((event: GestureEvent) => {
            // 编辑器正式画布同样只消费本次增量，避免 M1 已修过的“越拖越快”问题回归。
            const isStylusPan = this.activePanInputType === 'stylus';
            const deltaX = this.calculatePanStep(event.offsetX - this.editorLastPanOffsetX, isStylusPan);
            const deltaY = this.calculatePanStep(event.offsetY - this.editorLastPanOffsetY, isStylusPan);
            const scaledDeltaX = this.editorSession.viewport.zoom <= 0 ? deltaX : deltaX / this.editorSession.viewport.zoom;
            const scaledDeltaY = this.editorSession.viewport.zoom <= 0 ? deltaY : deltaY / this.editorSession.viewport.zoom;
            this.updateEditorSession(EditorSessionService.updateViewport(this.editorSession, {
              zoom: this.editorSession.viewport.zoom,
              offsetX: this.editorSession.viewport.offsetX + scaledDeltaX,
              offsetY: this.editorSession.viewport.offsetY + scaledDeltaY,
              rotation: this.editorSession.viewport.rotation
            }), false);
            this.editorLastPanOffsetX = event.offsetX;
            this.editorLastPanOffsetY = event.offsetY;
          })
          .onActionEnd(() => {
            this.updateEditorSession(this.editorSession, true);
            this.resetPanOffsets();
          })
          .onActionCancel(() => {
            this.resetPanOffsets();
          })
      )
    }
    .layoutWeight(1)
    .height('100%')
    .padding(12)
    .borderRadius(8)
    .backgroundColor(this.themeTokens.panel)
  }

  @Builder
  private editorCanvasContent() {
    Stack() {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.themeTokens.panelStrong)

      Stack() {
        if (!this.editorSession.document.hasImportedAsset) {
          this.renderEmptyCanvasHint()
        }

        ForEach(this.editorSession.document.layers, (layer: EditorLayer) => {
          if (layer.visible) {
            this.renderEditorLayer(layer)
          }
        }, (layer: EditorLayer) => `${layer.id}-${layer.visible}-${layer.opacity}-${layer.x}-${layer.y}`)
      }
      .width(520)
      .height(360)
      .borderRadius(8)
      .clip(true)
      .backgroundColor(this.themeTokens.border)
      .border({ width: 1, color: this.themeTokens.border })
      .scale({ x: this.editorSession.viewport.zoom, y: this.editorSession.viewport.zoom })
      .translate({ x: this.editorSession.viewport.offsetX, y: this.editorSession.viewport.offsetY })

      Text(`offset: ${this.editorSession.viewport.offsetX.toFixed(0)}, ${this.editorSession.viewport.offsetY.toFixed(0)}`)
        .fontSize(12)
        .fontColor(this.themeTokens.textTertiary)
        .padding(8)
        .backgroundColor(this.themeTokens.overlayBg)
        .borderRadius(6)
        .position({ x: 14, y: 14 })
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private renderEmptyCanvasHint() {
    Column({ space: 8 }) {
      Text('空白画布')
        .fontSize(24)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.themeTokens.textPrimary)

      Text(`${this.editorSession.document.width} x ${this.editorSession.document.height} · ${this.editorSession.document.colorProfile}`)
        .fontSize(14)
        .fontColor(this.themeTokens.textTertiary)

      Text('建议先导入普通图片后再进行 M3 合成验证')
        .fontSize(12)
        .fontColor(this.themeTokens.textDisabled)
    }
    .justifyContent(FlexAlign.Center)
    .width('100%')
    .height('100%')
    .backgroundColor(this.themeTokens.infoBg)
  }

  @Builder
  private renderEditorLayer(layer: EditorLayer) {
    // 先用纯色占位层模拟真实渲染图层，确认可见性、透明度和叠加顺序。
    if (layer.assetUri === '') {
      Stack() {
        Text(layer.name)
          .fontSize(12)
          .fontColor(this.themeTokens.panel)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .padding({ left: 8, right: 8, top: 4, bottom: 4 })
          .backgroundColor(this.themeTokens.selectionOverlayBg)
          .position({ x: 8, y: 8 })

        if (this.editorSession.selectedLayerId === layer.id) {
          Text('当前操作')
            .fontSize(10)
            .fontColor(this.themeTokens.textPrimary)
            .padding({ left: 6, right: 6, top: 3, bottom: 3 })
            .backgroundColor(this.themeTokens.selectedTagBg)
            .borderRadius(4)
            .position({ x: 8, y: 30 })
        }
      }
      .width(layer.width)
      .height(layer.height)
      .backgroundColor(layer.color)
      .opacity(layer.opacity)
      .border({
        width: this.editorSession.selectedLayerId === layer.id ? 3 : 0,
        color: this.themeTokens.controlActive
      })
      .position({ x: layer.x, y: layer.y })
      .onClick(() => {
        this.selectEditorLayer(layer.id);
      })
    } else {
      Image(layer.assetUri)
        .width(layer.width)
        .height(layer.height)
        .objectFit(ImageFit.Contain)
        .opacity(layer.opacity)
        .border({
          width: this.editorSession.selectedLayerId === layer.id ? 3 : 0,
          color: this.themeTokens.controlActive
        })
        .position({ x: layer.x, y: layer.y })
        .onClick(() => {
          this.selectEditorLayer(layer.id);
        })
    }
  }

  @Builder
  private editorSidePanel() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        ForEach(['图层', '属性', '流转', '碰一碰', '帮助'], (panelName: string) => {
          Button(panelName)
            .backgroundColor(this.editorSession.activePanel === panelName ? this.themeTokens.controlActive : this.themeTokens.control)
            .fontColor(this.editorSession.activePanel === panelName ? this.themeTokens.panel : this.themeTokens.textPrimary)
            .onClick(() => {
              this.selectEditorPanel(panelName);
            })
        }, (panelName: string) => panelName)
      }

      if (this.editorSession.activePanel === '属性') {
        this.editorPropertiesPanel()
      } else if (this.editorSession.activePanel === '流转') {
        this.continuationPanel()
      } else if (this.editorSession.activePanel === '碰一碰') {
        this.touchImportPanel()
      } else if (this.editorSession.activePanel === '帮助') {
        this.helpPanel()
      } else {
        this.editorLayersPanel()
      }
    }
    .width(360)
    .height('100%')
    .padding(12)
    .borderRadius(8)
    .backgroundColor(this.themeTokens.panel)
  }

  @Builder
  private feedbackTypeOptions() {
    Row({ space: 8 }) {
      ForEach(FEEDBACK_TYPE_OPTIONS, (item: FeedbackTypeOption) => {
        Button(item.label)
          .width(88)
          .fontSize(12)
          .backgroundColor(this.feedbackType === item.value ? this.themeTokens.controlActive : this.themeTokens.control)
          .fontColor(this.feedbackType === item.value ? this.themeTokens.panel : this.themeTokens.textPrimary)
          .onClick(() => {
            this.switchFeedbackType(item.value);
          })
      }, (item: FeedbackTypeOption) => item.value)
    }
  }

  @Builder
  private editorLayersPanel() {
    Text('图层')
      .fontSize(20)
      .fontWeight(FontWeight.Bold)

    Scroll() {
      Column({ space: 8 }) {
          ForEach(this.editorSession.document.layers, (layer: EditorLayer) => {
          Row({ space: 8 }) {
            Text(layer.type)
              .fontSize(11)
              .fontColor(this.themeTokens.infoText)
              .padding({ left: 8, right: 8, top: 4, bottom: 4 })
              .borderRadius(6)
              .backgroundColor(this.themeTokens.panelMuted)

            Column({ space: 4 }) {
              Text(layer.name)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.themeTokens.textPrimary)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })

              Text(`${layer.visible ? '显示' : '隐藏'} · ${Math.round(layer.opacity * 100)}% · ${layer.locked ? '已锁' : '未锁'} · 混合:${layer.blendMode}`)
                .fontSize(11)
                .fontColor(this.themeTokens.textDisabled)
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)

            Button(layer.locked ? '解锁' : '锁定')
              .width(62)
              .onClick(() => {
                this.toggleEditorLayerLock(layer.id);
              })

            Button(layer.visible ? '隐藏' : '显示')
              .width(72)
              .onClick(() => {
                this.toggleEditorLayerVisibility(layer.id);
              })

            Button('上移')
              .width(52)
              .enabled(!layer.locked && this.canMoveLayerUp(layer.id))
              .onClick(() => {
                this.moveEditorLayerUp(layer.id);
              })

            Button('下移')
              .width(52)
              .enabled(!layer.locked && this.canMoveLayerDown(layer.id))
              .onClick(() => {
                this.moveEditorLayerDown(layer.id);
              })

            Button('-')
              .width(36)
              .onClick(() => {
                this.adjustEditorLayerOpacity(layer.id, -0.1);
              })

            Button('+')
              .width(36)
              .onClick(() => {
                this.adjustEditorLayerOpacity(layer.id, 0.1);
              })

            Button(`混合:${this.getEditorLayerBlendMode(layer.id)}`)
              .width(82)
              .onClick(() => {
                this.cycleEditorLayerBlendMode(layer.id);
              })
          }
          .width('100%')
          .padding(10)
          .borderRadius(8)
          .backgroundColor(this.editorSession.selectedLayerId === layer.id ? this.themeTokens.panelMuted : this.themeTokens.panelStrong)
          .onClick(() => {
            this.selectEditorLayer(layer.id);
          })
        }, (layer: EditorLayer) => `${layer.id}-${this.editorSession.selectedLayerId}`)
      }
      .width('100%')
    }
    .layoutWeight(1)
  }

  @Builder
  private editorPropertiesPanel() {
    Text('属性')
      .fontSize(20)
      .fontWeight(FontWeight.Bold)

    Column({ space: 8 }) {
      this.importInfoRow('项目 ID', this.editorSession.document.projectId)
      this.importInfoRow('尺寸', `${this.editorSession.document.width} x ${this.editorSession.document.height}`)
      this.importInfoRow('色彩', this.editorSession.document.colorProfile)
      this.importInfoRow('活动工具', this.editorSession.activeTool)
      this.importInfoRow('选中图层', this.getEditorLayerName(this.editorSession.selectedLayerId))
      this.importInfoRow('图层数', this.editorSession.document.layers.length.toString())
    }
    .width('100%')
    .padding(12)
    .borderRadius(8)
    .backgroundColor(this.themeTokens.panelStrong)
  }

  @Builder
  private continuationPanel() {
    Text('自由流转现场')
      .fontSize(20)
      .fontWeight(FontWeight.Bold)

    Text(this.continuationStatus)
      .fontSize(13)
      .fontColor(this.themeTokens.success)

    Row({ space: 10 }) {
      Button('保存现场')
        .onClick(() => {
          this.saveContinuationSnapshot();
        })

      Button('恢复现场')
        .onClick(() => {
          this.restoreContinuationSnapshot();
        })
    }

    Column({ space: 8 }) {
      this.importInfoRow('项目', this.hasContinuationPayload ? this.continuationPayload.projectName : '尚未生成')
      this.importInfoRow('工具', this.hasContinuationPayload ? this.continuationPayload.activeTool : '尚未生成')
      this.importInfoRow('面板', this.hasContinuationPayload ? this.continuationPayload.activePanel : '尚未生成')
      this.importInfoRow('素材引用', this.hasContinuationPayload ? this.continuationPayload.assetDigestHint : '尚未生成')
      this.importInfoRow('生成时间', this.hasContinuationPayload ? this.continuationPayload.createdAtText : '尚未生成')
    }
    .width('100%')
    .padding(12)
    .borderRadius(8)
    .backgroundColor(this.themeTokens.panelStrong)
  }

  @Builder
  private touchImportPanel() {
    Text('碰一碰导入')
      .fontSize(20)
      .fontWeight(FontWeight.Bold)

    Text(this.touchImportStatus)
      .fontSize(13)
      .fontColor(this.themeTokens.success)

    Button('模拟接收最近导入素材')
      .onClick(() => {
        this.simulateTouchImportFromLastAsset();
      })

    Column({ space: 8 }) {
      this.importInfoRow('来源设备', this.hasPendingTouchCandidate ? this.pendingTouchCandidate.sourceDevice : '尚未接收')
      this.importInfoRow('文件名', this.hasPendingTouchCandidate ? this.pendingTouchCandidate.asset.fileName : '尚未接收')
      this.importInfoRow('格式', this.hasPendingTouchCandidate ? this.pendingTouchCandidate.asset.extension : '尚未接收')
      this.importInfoRow('大小', this.hasPendingTouchCandidate ? this.pendingTouchCandidate.asset.sizeText : '尚未接收')
      this.importInfoRow('建议动作', this.hasPendingTouchCandidate ? this.pendingTouchCandidate.recommendedAction : '尚未接收')
    }
    .width('100%')
    .padding(12)
    .borderRadius(8)
    .backgroundColor(this.themeTokens.panelStrong)

    Row({ space: 10 }) {
      Button('创建新项目')
        .onClick(() => {
          this.createProjectFromTouchImport();
        })

      Button('追加为图层')
        .onClick(() => {
          this.appendTouchImportAsLayer();
        })
    }
  }

  @Builder
  private helpPanel() {
    Text('帮助')
      .fontSize(20)
      .fontWeight(FontWeight.Bold)

    Text('M7/M8 工作流入口，含反馈、配置、订阅和导出记录。')
      .fontSize(12)
      .fontColor(this.themeTokens.textDisabled)

    Button('刷新远程配置')
      .onClick(() => {
        void this.refreshRemoteConfig();
      })

    Text(`远程配置：${this.remoteConfigMessage}`)
      .fontSize(12)
      .fontColor(this.remoteConfigMessage === '未加载' ? this.themeTokens.warning : this.themeTokens.success)

    Text(`订阅：${this.entitlementMessage}`)
      .fontSize(12)
      .fontColor(this.entitlementPlanMessage === 'free' ? this.themeTokens.textDisabled : this.themeTokens.success)

    Text(`订阅权益：${this.entitlementPlanMessage}`)
      .fontSize(12)
      .fontColor(this.entitlementPlanMessage === 'free' ? this.themeTokens.textDisabled : this.themeTokens.success)

    Text(`订阅特性：${this.entitlementFeatureMessage}`)
      .fontSize(12)
      .fontColor(this.themeTokens.textTertiary)
      .maxLines(3)
      .textOverflow({ overflow: TextOverflow.Ellipsis })

    Button('刷新订阅')
      .onClick(() => {
        void this.refreshEntitlement();
      })

    Column({ space: 8 }) {
      this.importInfoRow('导入状态', this.importEventText)
      this.importInfoRow('会话恢复', this.sessionRecoveredMessage)

      Text('导出记录')
        .fontSize(12)
        .fontColor(this.themeTokens.textSecondary)

      if (this.exportRecords.length === 0) {
        Text('暂无导出记录')
          .fontSize(12)
          .fontColor(this.themeTokens.border)
      } else {
        ForEach(this.exportRecords, (record: string) => {
          Text(record)
            .fontSize(11)
            .fontColor(this.themeTokens.textTertiary)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }, (record: string) => record)
      }

      Text('反馈提交')
        .fontSize(13)
        .fontWeight(FontWeight.Medium)

      this.feedbackTypeOptions()

      TextInput({ placeholder: '反馈标题', text: this.feedbackTitleText })
        .onChange((value: string) => {
          this.feedbackTitleText = value;
        })

      TextInput({ placeholder: '反馈描述', text: this.feedbackDescriptionText })
        .onChange((value: string) => {
          this.feedbackDescriptionText = value;
        })

      TextInput({ placeholder: '联系方式（可选）', text: this.feedbackContactText })
        .onChange((value: string) => {
          this.feedbackContactText = value;
        })

      Button(`提交反馈：${this.feedbackSubmitMessage}`)
        .onClick(() => {
          void this.submitFeedback();
        })
    }
    .width('100%')
    .padding(12)
    .backgroundColor(this.themeTokens.panelStrong)
    .borderRadius(8)
  }

  @Builder
  private editorStatusBar() {
    Row({ space: 12 }) {
      Text(this.editorStatusMessage)
        .fontSize(13)
        .fontColor(this.themeTokens.textSecondary)
        .layoutWeight(1)

      Text(`${this.editorSession.document.layers.length} 图层`)
        .fontSize(12)
        .fontColor(this.themeTokens.textTertiary)

      Text(`${Math.round(this.editorSession.viewport.zoom * 100)}%`)
        .fontSize(12)
        .fontColor(this.themeTokens.textTertiary)

      Text(`${this.editorSession.document.width} x ${this.editorSession.document.height}`)
        .fontSize(12)
        .fontColor(this.themeTokens.textTertiary)
    }
    .width('100%')
    .padding(10)
    .borderRadius(8)
    .backgroundColor(this.themeTokens.panel)
  }

  @Builder
  private actionBar() {
    Row({ space: 12 }) {
      Button('新建项目')
        .onClick(() => {
          this.runProjectRoundTrip();
        })

      Button('图库导入')
        .enabled(this.activeImportAction !== 'photo')
        .onClick(() => {
          this.importFromPhotoLibrary();
        })

      Button('文件 / RAW 导入')
        .enabled(this.activeImportAction !== 'file')
        .onClick(() => {
          this.importFromFilePicker();
        })

      Button('RAW / EXIF 探测')
        .onClick(() => {
          this.runRawProbe();
        })
    }
  }

  @Builder
  private taskAndDetail() {
    Row({ space: 20 }) {
      Column({ space: 10 }) {
        Text('门禁任务')
          .fontSize(20)
          .fontWeight(FontWeight.Bold)

        ForEach(M0_M1_SPIKES, (task: SpikeTask) => {
          Row() {
            Column({ space: 4 }) {
              Text(`${task.id} ${task.title}`)
                .fontSize(15)
                .fontWeight(FontWeight.Medium)

              Text(`${task.phase} · ${task.status}`)
                .fontSize(12)
                .fontColor(this.themeTokens.textDisabled)
            }
            .alignItems(HorizontalAlign.Start)

            Blank()
          }
          .width('100%')
          .padding(12)
          .borderRadius(8)
          .backgroundColor(this.selectedTaskId === task.id ? this.themeTokens.panelMuted : this.themeTokens.panel)
          .onClick(() => {
            this.selectedTaskId = task.id;
          })
        }, (task: SpikeTask) => task.id)
      }
      .width('36%')
      .padding(16)
      .borderRadius(8)
      .backgroundColor(this.themeTokens.panelStrong)

      Column({ space: 14 }) {
        Text(this.getSelectedTask().title)
          .fontSize(24)
          .fontWeight(FontWeight.Bold)

        Text('请选择任务并执行对应真机验证。')
          .fontSize(14)
          .fontColor(this.themeTokens.textDisabled)

        Divider()

        if (this.selectedTaskId === 'M1-003') {
          this.rawProbePanel()
        } else if (this.selectedTaskId === 'M1-004') {
          this.canvasProbePanel()
        } else if (this.selectedTaskId === 'M1-005') {
          this.layerProbePanel()
        } else if (this.selectedTaskId.startsWith('M4-')) {
          this.m4AcceptancePanel()
        } else if (this.selectedTaskId === 'M1-006') {
          this.projectProbePanel()
        } else if (this.selectedTaskId.startsWith('M5-') || this.selectedTaskId.startsWith('M7-') || this.selectedTaskId.startsWith('M8-') || this.selectedTaskId.startsWith('M9-')) {
          this.m5ToM9AcceptancePanel()
        } else {
          this.importProbePanel()
        }
      }
      .width('64%')
      .padding(20)
      .borderRadius(8)
      .backgroundColor(this.themeTokens.panel)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
  }

  @Builder
  private importProbePanel() {
    Text('导入验证')
      .fontSize(16)
      .fontWeight(FontWeight.Medium)

    Text(this.importMessage)
      .fontSize(14)
      .fontColor(this.hasImportedAsset ? this.themeTokens.success : this.themeTokens.textDisabled)

    if (this.hasImportedAsset) {
      Column({ space: 8 }) {
        this.importInfoRow('来源', this.importedAsset.source)
        this.importInfoRow('文件名', this.importedAsset.fileName)
        this.importInfoRow('扩展名', this.importedAsset.extension)
        this.importInfoRow('文件大小', this.importedAsset.sizeText)
        this.importInfoRow('修改时间', this.importedAsset.modifiedTimeText)
        this.importInfoRow('RAW 候选', this.importedAsset.isRawCandidate ? '是' : '否')
        this.importInfoRow('原图选择', this.importedAsset.isOriginalPhoto ? '是' : '否')
        this.importInfoRow('URI', this.importedAsset.uri)
      }
      .width('100%')
      .padding(12)
      .borderRadius(8)
      .backgroundColor(this.themeTokens.panelStrong)
    }
  }

  @Builder
  private m4AcceptancePanel() {
    Text('M4 图层 Alpha 验收提示')
      .fontSize(16)
      .fontWeight(FontWeight.Medium)

    Text(`任务：${this.getSelectedM2Task().title}`)
      .fontSize(13)
      .fontColor(this.themeTokens.textSecondary)

    Text('操作步骤：')
      .fontSize(12)
      .fontColor(this.themeTokens.textTertiary)

    Text(this.getSelectedM2Task().operationSteps)
      .fontSize(12)
      .fontColor(this.themeTokens.textDisabled)

    Text('通过标准：')
      .fontSize(12)
      .fontColor(this.themeTokens.textTertiary)

    Text(this.getSelectedM2Task().passCriteria)
      .fontSize(12)
      .fontColor(this.themeTokens.textDisabled)

    Button('快速切到编辑器')
      .onClick(() => {
        this.openEditor();
      })
  
    Text(this.editorSession.document.layers.length > 0 ? '当前图层模型可编辑' : '暂无图层')
      .fontSize(12)
      .fontColor(this.themeTokens.success)
  }

  @Builder
  private m5ToM9AcceptancePanel() {
    Text(`验收任务：${this.getSelectedM2Task().title}`)
      .fontSize(16)
      .fontWeight(FontWeight.Medium)

    Text(`阶段：${this.getSelectedM2Task().phase}`)
      .fontSize(12)
      .fontColor(this.themeTokens.textDisabled)

    Text('操作步骤：')
      .fontSize(12)
      .fontColor(this.themeTokens.textTertiary)

    Text(this.getSelectedM2Task().operationSteps)
      .fontSize(12)
      .fontColor(this.themeTokens.textDisabled)

    Text('通过标准：')
      .fontSize(12)
      .fontColor(this.themeTokens.textTertiary)

    Text(this.getSelectedM2Task().passCriteria)
      .fontSize(12)
      .fontColor(this.themeTokens.textDisabled)

    if (this.getSelectedM2Task().id === 'M5-001') {
      Row({ space: 12 }) {
        Button('保存会话')
          .onClick(() => {
            void this.saveSessionToFile();
          })

        Button('恢复会话')
          .onClick(() => {
            this.restoreSessionFromLocal();
          })
      }
      this.acceptanceInfoBlock('会话恢复状态', this.sessionRecoveredMessage);
      this.acceptanceInfoBlock('会话存储路径', this.sessionRecoveredPathText);
      this.acceptanceInfoBlock('会话版本号', this.sessionRecoveredVersionText);
      this.acceptanceInfoBlock('会话图层数', this.sessionRecoveredLayerCountText);
      this.acceptanceInfoBlock('导入资产引用', this.sessionRecoveredImportedUriText);
    }

    if (this.getSelectedM2Task().id === 'M5-002') {
      Row({ space: 12 }) {
        Button('撤销')
          .enabled(this.canUndo)
          .onClick(() => {
            this.undo();
          })

        Button('重做')
          .enabled(this.canRedo)
          .onClick(() => {
            this.redo();
          })
      }
      this.acceptanceInfoBlock('历史状态', `${this.canUndo ? '可' : '不可'}撤销，${this.canRedo ? '可' : '不可'}重做`);
    }

    if (this.getSelectedM2Task().id === 'M5-003') {
      Row({ space: 12 }) {
        Button('导出 JPEG')
          .onClick(() => {
            this.exportCurrentCanvas('jpeg');
          })

        Button('导出 PNG')
          .onClick(() => {
            this.exportCurrentCanvas('png');
          })
      }
      this.acceptanceInfoBlock('导出记录', this.exportRecords.join('\n') || '暂无导出记录');
    }

    if (this.getSelectedM2Task().id === 'M7-001') {
      Text('反馈提交入口在编辑器右侧「帮助」面板。')
        .fontSize(12)
        .fontColor(this.themeTokens.success);
      this.acceptanceInfoBlock('反馈状态', this.feedbackSubmitMessage);
    }

    if (this.getSelectedM2Task().id === 'M7-002') {
      this.acceptanceInfoBlock('远程配置', this.remoteConfigMessage);
      this.acceptanceInfoBlock('配置版本', this.remoteVersionText);
      Row({ space: 12 }) {
        Button('刷新配置')
          .onClick(() => {
            void this.refreshRemoteConfig();
          })
      }
    }

    if (this.getSelectedM2Task().id === 'M8-001') {
      this.acceptanceInfoBlock('订阅状态', this.entitlementMessage);
      this.acceptanceInfoBlock('权益', this.entitlementPlanMessage);
      this.acceptanceInfoBlock('订阅特性', this.entitlementFeatureMessage);
      Row({ space: 12 }) {
        Button('刷新订阅')
          .onClick(() => {
            void this.refreshEntitlement();
          })
      }
    }

    if (this.getSelectedM2Task().id === 'M8-002' || this.getSelectedM2Task().id === 'M8-003' || this.getSelectedM2Task().id === 'M9-001') {
      Text('请在运维后台查看反馈流转和订阅看板。')
        .fontSize(12)
        .fontColor(this.themeTokens.textDisabled);
    }

    if (this.getSelectedM2Task().id === 'M9-001') {
      this.acceptanceInfoBlock('发布前关键环节预检', this.m9ReadinessText);

      Row({ space: 12 }) {
        Button('返回首页')
          .onClick(() => {
            this.openHome();
          })

        Button('打开编辑器')
          .onClick(() => {
            this.openEditor();
          })

        Button('重新计算预检')
          .onClick(() => {
            this.refreshM9Readiness();
          })
      }
    }
  }

  @Builder
  private rawProbePanel() {
    Row({ space: 12 }) {
      Button('执行 RAW / EXIF 探测')
        .onClick(() => {
          this.runRawProbe();
        })

      Text(this.rawProbeMessage)
        .fontSize(13)
        .fontColor(this.themeTokens.success)
    }

    Column({ space: 8 }) {
      Row({ space: 10 }) {
        Text('图像信息')
          .width(72)
          .fontSize(12)
          .fontColor(this.themeTokens.textDisabled)

        Text(this.rawImageInfoText)
          .fontSize(12)
          .fontColor(this.themeTokens.textSecondary)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      }
      .width('100%')

      Row({ space: 10 }) {
        Text('预览状态')
          .width(72)
          .fontSize(12)
          .fontColor(this.themeTokens.textDisabled)

        Text(this.rawPreviewStatusText)
          .fontSize(12)
          .fontColor(this.themeTokens.textSecondary)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      }
      .width('100%')

      ForEach(this.rawProbeResult.exifItems, (item: RawExifItem) => {
        this.importInfoRow(item.label, item.value)
      }, (item: RawExifItem) => `${item.label}-${item.value}-${this.rawProbeRevision}`)
    }
    .width('100%')
    .padding(12)
    .borderRadius(8)
    .backgroundColor(this.themeTokens.panelStrong)
  }

  @Builder
  private canvasProbePanel() {
    Row({ space: 10 }) {
      Button('-')
        .width(44)
        .onClick(() => {
          this.zoomCanvas(-0.1);
        })

      Text(`${this.canvasScale.toFixed(2)}x`)
        .fontSize(14)
        .fontColor(this.themeTokens.textSecondary)

      Button('+')
        .width(44)
        .onClick(() => {
          this.zoomCanvas(0.1);
        })

      Button('重置')
        .onClick(() => {
          this.resetCanvasProbe();
        })
    }

    Stack() {
      this.canvasPreviewContent()
    }
    .width('100%')
    .height(280)
    .borderRadius(8)
    .backgroundColor(this.themeTokens.panelStrong)
    .onTouch((event: TouchEvent) => {
      this.updatePanInputModeFromEvent(event);
    })
        .gesture(
      PanGesture({ fingers: 1, direction: PanDirection.All })
          .onActionStart((_event: GestureEvent) => {
            this.updatePanInputModeFromEvent(_event);
            this.resetPanOffsets();
          })
        .onActionUpdate((event: GestureEvent) => {
          // GestureEvent 的 offset 是本次手势累计值，需要转成增量，否则画布会越拖越快。
          const isStylusPan = this.activePanInputType === 'stylus';
          const deltaX = this.calculatePanStep(event.offsetX - this.lastPanOffsetX, isStylusPan);
          const deltaY = this.calculatePanStep(event.offsetY - this.lastPanOffsetY, isStylusPan);
          this.canvasOffsetX += deltaX;
          this.canvasOffsetY += deltaY;
          this.lastPanOffsetX = event.offsetX;
          this.lastPanOffsetY = event.offsetY;
          this.selectedTaskId = 'M1-004';
        })
        .onActionEnd(() => {
          this.resetPanOffsets();
        })
        .onActionCancel(() => {
          this.resetPanOffsets();
        })
    )
  }

  @Builder
  private canvasPreviewContent() {
    Stack() {
      if (this.hasImportedAsset && !this.importedAsset.isRawCandidate) {
        // 普通图片先走 ArkUI Image 预览，验证平移和缩放的交互链路。
        Image(this.importedAsset.uri)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
      } else {
        Column({ space: 8 }) {
          Text(this.hasImportedAsset ? 'RAW 需先完成解码预览' : '请先导入普通图片')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.themeTokens.textPrimary)
        }
        .width('100%')
        .height('100%')
        .backgroundColor(this.themeTokens.infoBg)
      }

      Text(`offset: ${this.canvasOffsetX.toFixed(0)}, ${this.canvasOffsetY.toFixed(0)}`)
        .fontSize(12)
        .fontColor(this.themeTokens.textTertiary)
        .padding(8)
        .backgroundColor(this.themeTokens.overlayBg)
        .borderRadius(6)
        .position({ x: 12, y: 12 })
    }
    .width(320)
    .height(210)
    .borderRadius(8)
    .clip(true)
    .backgroundColor(this.themeTokens.control)
    .scale({ x: this.canvasScale, y: this.canvasScale })
    .translate({ x: this.canvasOffsetX, y: this.canvasOffsetY })
  }

  @Builder
  private layerProbePanel() {
    Text(this.layerProbeMessage)
      .fontSize(14)
      .fontColor(this.themeTokens.success)

    Text('操作预期：隐藏/显示会让上方对应图层消失或恢复；淡化/加深会让对应图层变淡或变实。当前被操作图层会出现蓝色描边。')
      .fontSize(12)
      .fontColor(this.themeTokens.textDisabled)

    this.activeLayerQuickControl()

    Row({ space: 14 }) {
      Stack() {
        ForEach(this.layerItems, (layer: LayerPreviewItem) => {
          if (layer.visible) {
            this.layerPreviewItem(layer)
          }
        }, (layer: LayerPreviewItem) => this.getLayerRenderKey(layer))
      }
      .width('56%')
      .height(336)
      .borderRadius(8)
      .backgroundColor(this.themeTokens.panelStrong)

      Scroll() {
        Column({ space: 8 }) {
          ForEach(this.layerItems, (layer: LayerPreviewItem) => {
            Row({ space: 8 }) {
              Button(layer.visible ? '隐藏图层' : '显示图层')
                .width(86)
                .onClick(() => {
                  this.updateLayerVisibility(layer.id);
                })

              Column({ space: 2 }) {
                Text(layer.name)
                  .fontSize(12)
                  .fontColor(this.themeTokens.textSecondary)

                Text(layer.visible ? '当前显示' : '当前隐藏')
                  .fontSize(10)
                  .fontColor(layer.visible ? this.themeTokens.success : this.themeTokens.border)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Button('淡化')
                .width(54)
                .onClick(() => {
                  this.updateLayerOpacity(layer.id, -0.1);
                })

              Text(`${Math.round(layer.opacity * 100)}%`)
                .fontSize(12)
                .fontColor(this.themeTokens.textDisabled)
                .width(44)

              Button('加深')
                .width(54)
                .onClick(() => {
                  this.updateLayerOpacity(layer.id, 0.1);
                })
            }
            .width('100%')
            .padding(8)
            .borderRadius(8)
            .backgroundColor(this.activeLayerId === layer.id ? this.themeTokens.panelMuted : this.themeTokens.panel)
            .onClick(() => {
              this.selectLayer(layer.id);
            })
          }, (layer: LayerPreviewItem) => this.getLayerRenderKey(layer))
        }
        .width('100%')
      }
      .height(336)
      .layoutWeight(1)
      .padding(10)
      .borderRadius(8)
      .backgroundColor(this.themeTokens.panelStrong)
    }
    .width('100%')
  }

  @Builder
  private activeLayerQuickControl() {
    Row({ space: 10 }) {
      Column({ space: 2 }) {
        Text(`当前图层：${this.getLayerName(this.activeLayerId)}`)
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.themeTokens.textPrimary)

        Text(`${this.getLayerVisible(this.activeLayerId) ? '显示' : '隐藏'} · ${this.getLayerOpacityPercent(this.activeLayerId)}`)
          .fontSize(10)
          .fontColor(this.themeTokens.textDisabled)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Button(this.getLayerVisible(this.activeLayerId) ? '隐藏当前' : '显示当前')
        .width(84)
        .onClick(() => {
          this.updateLayerVisibility(this.activeLayerId);
        })

      Button('淡化当前')
        .width(78)
        .onClick(() => {
          this.updateLayerOpacity(this.activeLayerId, -0.1);
        })

      Button('加深当前')
        .width(78)
        .onClick(() => {
          this.updateLayerOpacity(this.activeLayerId, 0.1);
        })
    }
    .width('100%')
    .padding(10)
    .borderRadius(8)
    .backgroundColor(this.themeTokens.panelMuted)
  }

  @Builder
  private layerPreviewItem(layer: LayerPreviewItem) {
    Stack() {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(layer.color)

      if (this.hasImportedAsset && !this.importedAsset.isRawCandidate) {
        // M1 用同一张导入图模拟 10 个图片图层，正式版会替换为独立图层资源。
        Image(this.importedAsset.uri)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
          .opacity(0.52)
      }

      Text(layer.name)
        .fontSize(10)
        .fontColor(this.themeTokens.panel)
        .padding({ left: 6, right: 6, top: 3, bottom: 3 })
        .backgroundColor(this.themeTokens.selectionOverlayBg)
        .borderRadius(4)
        .position({ x: 8, y: 8 })

      if (this.activeLayerId === layer.id) {
        Text('当前操作')
          .fontSize(10)
          .fontColor(this.themeTokens.textPrimary)
          .padding({ left: 6, right: 6, top: 3, bottom: 3 })
          .backgroundColor(this.themeTokens.selectedTagBg)
          .borderRadius(4)
          .position({ x: 8, y: 32 })
      }
    }
    .width(layer.width)
    .height(layer.height)
    .borderRadius(8)
    .clip(true)
    .opacity(layer.opacity)
    .border({
      width: this.activeLayerId === layer.id ? 3 : 0,
      color: this.themeTokens.controlActive
    })
    .position({ x: layer.x, y: layer.y })
    .onClick(() => {
      this.selectLayer(layer.id);
    })
  }

  @Builder
  private projectProbePanel() {
    Row({ space: 12 }) {
      Button('保存并读取项目 JSON')
        .onClick(() => {
          this.runProjectRoundTrip();
        })

      Text(this.projectMessage)
        .fontSize(13)
        .fontColor(this.themeTokens.success)
    }

    Column({ space: 8 }) {
      Row({ space: 10 }) {
        Text('版本')
          .width(72)
          .fontSize(12)
          .fontColor(this.themeTokens.textDisabled)

        Text(this.projectVersionText)
          .fontSize(12)
          .fontColor(this.themeTokens.textSecondary)
          .layoutWeight(1)
      }
      .width('100%')

      Row({ space: 10 }) {
        Text('图层数')
          .width(72)
          .fontSize(12)
          .fontColor(this.themeTokens.textDisabled)

        Text(this.projectLayerCountText)
          .fontSize(12)
          .fontColor(this.themeTokens.textSecondary)
          .layoutWeight(1)
      }
      .width('100%')

      Row({ space: 10 }) {
        Text('路径')
          .width(72)
          .fontSize(12)
          .fontColor(this.themeTokens.textDisabled)

        Text(this.projectPathText)
          .fontSize(12)
          .fontColor(this.themeTokens.textSecondary)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      }
      .width('100%')

      Row({ space: 10 }) {
        Text('导入 URI')
          .width(72)
          .fontSize(12)
          .fontColor(this.themeTokens.textDisabled)

        Text(this.projectImportedUriText)
          .fontSize(12)
          .fontColor(this.themeTokens.textSecondary)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      }
      .width('100%')
    }
    .width('100%')
    .padding(12)
    .borderRadius(8)
    .backgroundColor(this.themeTokens.panelStrong)
  }

  @Builder
  private importInfoRow(label: string, value: string) {
    Row({ space: 10 }) {
      Text(label)
        .width(72)
        .fontSize(12)
        .fontColor(this.themeTokens.textDisabled)

      Text(value)
        .fontSize(12)
        .fontColor(this.themeTokens.textSecondary)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
    }
    .width('100%')
  }
}
