import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { LumenIcon } from '../components/LumenIcon';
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
import { RawExifItem, RawProbeResult } from '../models/ImageProbeContracts';
import { BackendService } from '../services/backend/BackendService';
import { ContinuationService } from '../services/editor/ContinuationService';
import { EditorSessionService } from '../services/editor/EditorSessionService';
import { ImportService } from '../services/import/ImportService';
import { TouchImportCandidate, TouchImportService } from '../services/import/TouchImportService';
import { ProjectFileService } from '../services/project/ProjectFileService';
import { RawProbeService } from '../services/raw/RawProbeService';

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
const LOCAL_DEVICE_ID = 'lumen-pcpad-fallback-id';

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

interface EditorToolDefinition {
  name: string;
  description: string;
  section: string;
}

const FEEDBACK_TYPE_OPTIONS: FeedbackTypeOption[] = [
  { value: 'bug', label: '问题' },
  { value: 'suggestion', label: '产品建议' },
  { value: 'rawCompatibility', label: 'RAW 兼容' },
  { value: 'importExport', label: '导入导出' },
  { value: 'subscription', label: '订阅' },
  { value: 'crash', label: '崩溃' },
  { value: 'other', label: '其他' }
];

const EDITOR_TOOLS: EditorToolDefinition[] = [
  {
    name: '浏览',
    description: '用于查看、缩放和拖动画布。',
    section: '浏览'
  },
  {
    name: '裁剪',
    description: '用于裁切画面和调整构图边界。',
    section: '构图'
  },
  {
    name: '污点',
    description: '用于去除传感器灰尘、小范围瑕疵和细小干扰。',
    section: '修复'
  },
  {
    name: '修复',
    description: '用于更大范围的内容修补与融合。',
    section: '修复'
  },
  {
    name: '印章',
    description: '用于复制局部纹理和细节。',
    section: '修复'
  },
  {
    name: '套索',
    description: '用于自由选择局部区域。',
    section: '选择'
  },
  {
    name: '自动选',
    description: '用于自动识别主体或区域边界。',
    section: '选择'
  },
  {
    name: '蒙版',
    description: '用于局部遮罩与非破坏编辑。',
    section: '图层'
  },
  {
    name: '钢笔',
    description: '用于精确路径与曲线选择。',
    section: '选择'
  },
  {
    name: '文字',
    description: '用于标题、注释和版式文字。',
    section: '标注'
  }
];

interface ToolQuickActionSection {
  toolName: string;
  actions: string[];
}

const EDITOR_TOOL_QUICK_ACTIONS: ToolQuickActionSection[] = [
  {
    toolName: '浏览',
    actions: ['适配窗口', '重置画布', '标注参考线']
  },
  {
    toolName: '裁剪',
    actions: ['自由裁剪', '1:1 裁剪', '16:9 裁剪', '智能边界']
  },
  {
    toolName: '污点',
    actions: ['轻度修复', '中度修复', '高强度修复', '局部重建']
  },
  {
    toolName: '修复',
    actions: ['修补缺口', '内容保持扩展', '结构修复', '自动融合']
  },
  {
    toolName: '印章',
    actions: ['新建样本', '应用样本', '渐进混合', '边界平滑']
  },
  {
    toolName: '套索',
    actions: ['新建套索', '添加锚点', '反选区', '应用选区']
  },
  {
    toolName: '自动选',
    actions: ['智能抠像', '主体识别', '背景保持', '清空选区']
  },
  {
    toolName: '蒙版',
    actions: ['新建蒙版', '刷子叠加', '反向蒙版', '羽化边缘']
  },
  {
    toolName: '钢笔',
    actions: ['开始描边', '删除锚点', '闭合路径', '平滑曲线']
  },
  {
    toolName: '文字',
    actions: ['新建文本', '字号/字重', '位置微调', '透明蒙版']
  }
];

@Entry
@Component
struct Index {
  // 跟随系统深浅色：由 EntryAbility 写入 AppStorage，@StorageProp 自动同步，无需页面手动读取。
  @StorageProp('lumenIsDarkMode') private isDarkMode: boolean = false;
  @State private currentView: string = 'home';
  @State private editorSession: EditorSession = EditorSessionService.createBlankSession();
  @State private editorStatusMessage: string = '编辑器已就绪';
  @State private entryCapabilityMessage: string = '支持图片、RAW 与跨设备接续';
  @State private continuationPayload: ContinuationPayload = EMPTY_CONTINUATION_PAYLOAD;
  @State private hasContinuationPayload: boolean = false;
  @State private continuationStatus: string = '尚未生成自由流转现场';
  @State private pendingTouchCandidate: TouchImportCandidate = EMPTY_TOUCH_IMPORT_CANDIDATE;
  @State private hasPendingTouchCandidate: boolean = false;
  @State private touchImportStatus: string = '尚未接收近场素材';
  @State private editorLastPanOffsetX: number = 0;
  @State private editorLastPanOffsetY: number = 0;
  @State private localDeviceId: string = LOCAL_DEVICE_ID;
  @State private entitlementMessage: string = '未加载';
  @State private entitlementPlanMessage: string = '未加载';
  @State private entitlementFeatureMessage: string = '未加载';
  @State private remoteConfigMessage: string = '未加载';
  @State private feedbackType: FeedbackType = 'bug';
  @State private feedbackTitleText: string = '';
  @State private feedbackDescriptionText: string = '';
  @State private feedbackContactText: string = '';
  @State private feedbackSubmitMessage: string = '未提交';
  @State private sessionRecoveredMessage: string = '未恢复会话';
  @State private sessionRecoveredPathText: string = '尚未读取';
  @State private sessionRecoveredVersionText: string = '尚未读取';
  @State private sessionRecoveredLayerCountText: string = '尚未读取';
  @State private sessionRecoveredImportedUriText: string = '尚未读取';
  @State private exportRecords: string[] = [];
  @State private canUndo: boolean = false;
  @State private canRedo: boolean = false;
  @State private importEventText: string = '未上报';
  private editorHistory: EditorSession[] = [];
  private editorHistoryCursor = -1;
  @State private importedAsset: ImportedAsset = EMPTY_IMPORTED_ASSET;
  @State private hasImportedAsset: boolean = false;
  @State private importMessage: string = '尚未导入文件';
  @State private activeImportAction: string = '';
  @State private rawProbeResult: RawProbeResult = EMPTY_RAW_RESULT;
  @State private rawProbeMessage: string = '导入素材后可读取照片信息';
  @State private rawProbeRevision: number = 0;
  @State private isEditingLayerName: boolean = false;
  @State private layerNameDraft: string = '';
  @State private activePanInputType: 'touch' | 'stylus' = 'touch';
  private lastPanOffsetX: number = 0;
  private lastPanOffsetY: number = 0;
  // 笔端位移速率优化参数：降低 M-Pencil 在高压感采样下的“跳动/过冲”。
  private readonly penPanStepLimitPx: number = 24;
  private readonly penPanScaleTouch: number = 1;
  private readonly penPanScaleStylus: number = 0.5;
  // 主题 token：通过方法实时跟随 isDarkMode 取值。ArkTS struct 不支持 getter
  // （getter 在 build 中返回 undefined），改用普通方法，每次返回对应主题 const 引用，
  // 深浅切换时 @StorageProp 触发刷新，build 重新调用方法取新值。
  private themeTokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  private onFirstAppear(): void {
    const initialSession = EditorSessionService.updateTool(EditorSessionService.createBlankSession(), '浏览');
    this.updateEditorSession(initialSession, true);
    this.writeSessionAutoSnapshot(initialSession);
    this.resetHistory(initialSession);
    this.syncSelectedLayerDraft(initialSession);
    this.refreshSystemTheme();
    void this.refreshRemoteConfig();
    void this.refreshEntitlement();
    this.feedbackSubmitMessage = '未提交';
    void this.logEvent('app_open');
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
      deviceType: this.getUiDeviceType(),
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
      return '问题';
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
    // 主题由 AppStorage 的 lumenIsDarkMode 驱动（EntryAbility 写入系统颜色模式），
    // @StorageProp 自动同步，这里无需手动读取，保留方法以兼容 onFirstAppear 调用。
  }

  private updatePanInputModeFromEvent(event: GestureEvent | TouchEvent): void {
    // 先统一按 touch 处理，避免依赖 ArkTS 23 下未稳定暴露的输入源字段。
    this.activePanInputType = 'touch';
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
    this.logEvent('project_create');
  }

  private redo(): void {
    if (!this.canRedoHistory()) {
      return;
    }
    this.restoreHistorySession(this.editorHistoryCursor + 1);
    this.logEvent('project_create');
  }

  private async refreshRemoteConfig(): Promise<void> {
    const config: RemoteConfig | undefined = await BackendService.loadRemoteConfig();
    if (config === undefined) {
      this.remoteConfigMessage = '远程配置读取失败，使用本地兜底';
      return;
    }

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
      return;
    }

    this.feedbackSubmitMessage = `反馈提交成功：${response.feedbackId}（${response.status}）`;
    this.feedbackTitleText = '';
    this.feedbackDescriptionText = '';
    this.feedbackContactText = '';
    void this.logEvent('feedback_submit');
  }

  private switchFeedbackType(nextType: FeedbackType): void {
    this.feedbackType = nextType;
    this.feedbackSubmitMessage = '未提交';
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
  }

  private openEditor(): void {
    this.currentView = 'editor';
    this.restoreSessionFromLocal();
  }

  private createBlankEditorProject(): void {
    const newSession = EditorSessionService.updateTool(EditorSessionService.createBlankSession(), '浏览');
    this.updateEditorSession(newSession, false);
    this.resetHistory(newSession);
    this.syncSelectedLayerDraft(newSession);
    this.writeSessionAutoSnapshot(newSession);
    this.editorStatusMessage = '已创建空白项目，可继续导入素材或添加图层';
    this.touchImportStatus = '尚未接收近场素材';
    this.pendingTouchCandidate = EMPTY_TOUCH_IMPORT_CANDIDATE;
    this.hasPendingTouchCandidate = false;
    this.currentView = 'editor';
    void this.saveSessionToFile();
  }

  private async importFromPrimaryEntry(): Promise<void> {
    await this.importFromFilePicker();
  }

  private createEditorProjectFromAsset(asset: ImportedAsset): void {
    const createdSession = EditorSessionService.updateTool(EditorSessionService.createSessionFromAsset(asset), '浏览');
    this.updateEditorSession(createdSession, false);
    this.resetHistory(createdSession);
    this.syncSelectedLayerDraft(createdSession);
    this.writeSessionAutoSnapshot(createdSession);
    this.editorStatusMessage = `已用 ${asset.fileName} 创建编辑项目`;
    this.currentView = 'editor';
    void this.saveSessionToFile();
  }

  private appendAssetToEditor(asset: ImportedAsset): void {
    const nextSession = EditorSessionService.appendAssetAsLayer(this.editorSession, asset);
    this.updateEditorSession(nextSession);
    this.syncSelectedLayerDraft(nextSession);
    this.editorStatusMessage = `已追加图层：${asset.fileName}`;
    this.currentView = 'editor';
  }

  private selectEditorTool(toolName: string): void {
    const tool = EDITOR_TOOLS.find((item: EditorToolDefinition) => item.name === toolName);
    if (tool === undefined) {
      this.editorStatusMessage = `工具不存在：${toolName}`;
      return;
    }

    const nextSession = EditorSessionService.updateTool(this.editorSession, toolName);
    this.updateEditorSession(nextSession, false);
    this.editorStatusMessage = `${tool.name}：${tool.description}`;
  }

  private getEditorToolDescription(toolName: string): string {
    const matched = EDITOR_TOOLS.find((item: EditorToolDefinition) => item.name === toolName);
    if (matched === undefined) {
      return '工具未定义';
    }
    return matched.description;
  }

  private selectEditorLayer(layerId: string): void {
    const nextSession = EditorSessionService.updateSelectedLayer(this.editorSession, layerId);
    this.updateEditorSession(nextSession, false);
    this.syncSelectedLayerDraft(nextSession);
    this.editorStatusMessage = `当前图层：${this.getEditorLayerName(layerId)}`;
  }

  private syncSelectedLayerDraft(session: EditorSession): void {
    this.isEditingLayerName = false;
    this.layerNameDraft = this.getEditorLayerName(session.selectedLayerId);
  }

  private selectEditorPanel(panelName: string): void {
    const nextSession = EditorSessionService.updateActivePanel(this.editorSession, this.normalizeActivePanel(panelName));
    this.updateEditorSession(nextSession, false);
  }

  private getEditorLayerName(layerId: string): string {
    const matchedLayers = this.editorSession.document.layers.filter((layer: EditorLayer) => layer.id === layerId);
    return matchedLayers.length > 0 ? matchedLayers[0].name : '未选中图层';
  }

  private getEditorLayer(layerId: string): EditorLayer | undefined {
    const matchedLayers = this.editorSession.document.layers.filter((layer: EditorLayer) => layer.id === layerId);
    if (matchedLayers.length === 0) {
      return undefined;
    }
    return matchedLayers[0];
  }

  private hasSelectedEditorLayer(): boolean {
    return this.getEditorLayer(this.editorSession.selectedLayerId) !== undefined;
  }

  private getSelectedEditorLayerVisibleText(): string {
    const layer = this.getEditorLayer(this.editorSession.selectedLayerId);
    if (layer === undefined) {
      return '未选中';
    }
    return layer.visible ? '显示' : '隐藏';
  }

  private getSelectedEditorLayerLockText(): string {
    const layer = this.getEditorLayer(this.editorSession.selectedLayerId);
    if (layer === undefined) {
      return '未选中';
    }
    return layer.locked ? '已锁定' : '可编辑';
  }

  private getSelectedEditorLayerOpacityText(): string {
    const layer = this.getEditorLayer(this.editorSession.selectedLayerId);
    if (layer === undefined) {
      return '未选中';
    }
    return `${Math.round(layer.opacity * 100)}%`;
  }

  private getSelectedEditorLayerRotationText(): string {
    const layer = this.getEditorLayer(this.editorSession.selectedLayerId);
    if (layer === undefined) {
      return '未选中';
    }
    return `${layer.rotation.toFixed(1)}°`;
  }

  private getSelectedEditorLayerScaleText(): string {
    const layer = this.getEditorLayer(this.editorSession.selectedLayerId);
    if (layer === undefined) {
      return '未选中';
    }
    return `X ${layer.scaleX.toFixed(2)} / Y ${layer.scaleY.toFixed(2)}`;
  }

  private getCurrentToolDefinition(): EditorToolDefinition {
    const matched = EDITOR_TOOLS.find((item: EditorToolDefinition) => item.name === this.editorSession.activeTool);
    if (matched !== undefined) {
      return matched;
    }
    return EDITOR_TOOLS[0];
  }

  private getToolQuickActions(): string[] {
    const matched = EDITOR_TOOL_QUICK_ACTIONS.find((item: ToolQuickActionSection) => item.toolName === this.editorSession.activeTool);
    if (matched === undefined) {
      return ['适配窗口', '重置画布'];
    }
    return matched.actions;
  }

  private applyToolQuickAction(actionText: string): void {
    if (actionText === '') {
      return;
    }

    this.editorStatusMessage = `${this.editorSession.activeTool}：${actionText}（进行中）`;
    const selectedLayerId = this.editorSession.selectedLayerId;
    const hasLayer = this.hasSelectedEditorLayer();

    if (actionText === '适配窗口' || actionText === '重置画布' || actionText === '标注参考线') {
      this.resetEditorCanvas();
      this.editorStatusMessage = `${this.editorSession.activeTool}：${actionText}已应用`;
      return;
    }

    if (actionText === '自由裁剪' || actionText === '1:1 裁剪' || actionText === '16:9 裁剪' || actionText === '智能边界') {
      if (!hasLayer) {
        this.editorStatusMessage = `${this.editorSession.activeTool}：请先选中图层后执行裁剪`;
        return;
      }

      if (actionText === '1:1 裁剪') {
        this.updateEditorSession(EditorSessionService.applyQuickCrop(this.editorSession, selectedLayerId, 'square'));
      } else if (actionText === '16:9 裁剪') {
        this.updateEditorSession(EditorSessionService.applyQuickCrop(this.editorSession, selectedLayerId, 'ratio16x9'));
      } else if (actionText === '智能边界') {
        this.updateEditorSession(EditorSessionService.applyQuickCrop(this.editorSession, selectedLayerId, 'boundary'));
      } else {
        this.updateEditorSession(EditorSessionService.applyQuickCrop(this.editorSession, selectedLayerId, 'free'));
      }
      this.editorStatusMessage = `${this.editorSession.activeTool}：已应用 ${actionText}`;
      return;
    }

    if (actionText === '放大' || actionText === '缩小') {
      if (!hasLayer) {
        this.editorStatusMessage = `${this.editorSession.activeTool}：请先选中图层后再缩放`;
        return;
      }
      if (actionText === '放大') {
        this.scaleLayer(selectedLayerId, 0.12);
      } else {
        this.scaleLayer(selectedLayerId, -0.12);
      }
      return;
    }

    if (actionText === '新建文本' || actionText === '字号/字重' || actionText === '透明蒙版') {
      const nextText = actionText === '透明蒙版' ? '透明蒙版文本' : '标题文本';
      this.updateEditorSession(EditorSessionService.addTextGuideLayer(this.editorSession, nextText), false);
      this.editorStatusMessage = `${this.editorSession.activeTool}：已添加文本图层 ${nextText}`;
      return;
    }

    if (actionText === '新建样本' || actionText === '应用样本' || actionText === '边界平滑' || actionText === '渐进混合') {
      if (!hasLayer) {
        this.editorStatusMessage = `${this.editorSession.activeTool}：请先选中图层后再执行样本操作`;
        return;
      }

      if (actionText === '新建样本') {
        this.updateEditorSession(EditorSessionService.addSampleLayer(this.editorSession, selectedLayerId));
        this.editorStatusMessage = `${this.editorSession.activeTool}：样本图层已创建`;
      } else if (actionText === '应用样本') {
        this.updateEditorSession(EditorSessionService.tagLayer(this.editorSession, selectedLayerId, '印章采样'));
        this.editorStatusMessage = `${this.editorSession.activeTool}：样本已应用`;
      } else {
        this.updateEditorSession(EditorSessionService.annotateLayerOpacityHint(this.editorSession, selectedLayerId, -0.03));
        this.editorStatusMessage = `${this.editorSession.activeTool}：${actionText}已应用`;
      }
      return;
    }

    if (actionText === '轻度修复' || actionText === '中度修复' || actionText === '高强度修复' || actionText === '局部重建') {
      if (!hasLayer) {
        this.editorStatusMessage = `${this.editorSession.activeTool}：请先选中图层后再执行修复`;
        return;
      }

      const delta = actionText === '轻度修复'
        ? 0.02
        : (actionText === '中度修复' ? 0 : -0.01);
      this.updateEditorSession(EditorSessionService.annotateLayerOpacityHint(this.editorSession, selectedLayerId, delta));
      this.editorStatusMessage = `${this.editorSession.activeTool}：${actionText}参数已应用`;
      if (actionText === '局部重建') {
        this.editorStatusMessage = `${this.editorSession.activeTool}：局部重建参数已打标`;
      }
      return;
    }

    if (
      actionText === '修补缺口' ||
      actionText === '内容保持扩展' ||
      actionText === '结构修复' ||
      actionText === '自动融合'
    ) {
      if (!hasLayer) {
        this.editorStatusMessage = `${this.editorSession.activeTool}：请先选中图层后再执行修补`;
        return;
      }
      const delta = actionText === '修补缺口' ? 0.03 : (actionText === '结构修复' ? -0.02 : 0);
      this.updateEditorSession(EditorSessionService.annotateLayerOpacityHint(this.editorSession, selectedLayerId, delta));
      this.updateEditorSession(EditorSessionService.tagLayer(this.editorSession, selectedLayerId, '修补路径'));
      this.editorStatusMessage = `${this.editorSession.activeTool}：${actionText}已应用`;
      return;
    }

    if (actionText === '新建套索' || actionText === '添加锚点' || actionText === '反选区' || actionText === '应用选区') {
      if (!hasLayer) {
        this.editorStatusMessage = `${this.editorSession.activeTool}：请先选中图层后再建立套索`;
        return;
      }
      const tag = actionText === '应用选区' ? '选区完成' : '套索选区';
      this.updateEditorSession(EditorSessionService.tagLayer(this.editorSession, selectedLayerId, tag));
      this.editorStatusMessage = `${this.editorSession.activeTool}：${actionText}已执行`;
      return;
    }

    if (actionText === '智能抠像' || actionText === '主体识别' || actionText === '背景保持' || actionText === '清空选区') {
      if (!hasLayer) {
        this.editorStatusMessage = `${this.editorSession.activeTool}：请先选中图层后再执行自动选`;
        return;
      }
      const tag = actionText === '清空选区' ? '自动选区已清空' : '自动选区';
      if (actionText === '清空选区') {
        this.updateEditorSession(EditorSessionService.annotateLayerOpacityHint(this.editorSession, selectedLayerId, 0.01));
      } else {
        this.updateEditorSession(EditorSessionService.tagLayer(this.editorSession, selectedLayerId, tag));
      }
      this.editorStatusMessage = `${this.editorSession.activeTool}：${actionText}已执行`;
      return;
    }

    if (actionText === '新建蒙版' || actionText === '刷子叠加' || actionText === '反向蒙版' || actionText === '羽化边缘') {
      if (!hasLayer) {
        this.editorStatusMessage = `${this.editorSession.activeTool}：请先选中图层后再建立蒙版`;
        return;
      }
      const maskTag = actionText === '反向蒙版' ? '反向蒙版' : '蒙版';
      this.updateEditorSession(EditorSessionService.tagLayer(this.editorSession, selectedLayerId, maskTag));
      this.editorStatusMessage = `${this.editorSession.activeTool}：${actionText}已执行`;
      return;
    }

    if (actionText === '开始描边' || actionText === '删除锚点' || actionText === '闭合路径' || actionText === '平滑曲线') {
      if (!hasLayer) {
        this.editorStatusMessage = `${this.editorSession.activeTool}：请先选中图层后再执行笔触`;
        return;
      }
      const penTag = actionText === '删除锚点' ? '笔尖删除' : '钢笔路径';
      this.updateEditorSession(EditorSessionService.tagLayer(this.editorSession, selectedLayerId, penTag));
      this.editorStatusMessage = `${this.editorSession.activeTool}：${actionText}已执行`;
      return;
    }

    if (actionText === '位置微调') {
      if (!hasLayer) {
        this.editorStatusMessage = `${this.editorSession.activeTool}：请先选中图层后再移动`;
        return;
      }
      this.moveLayer(selectedLayerId, 12, 8);
      this.editorStatusMessage = `${this.editorSession.activeTool}：已应用${actionText}`;
      return;
    }

    this.editorStatusMessage = `${this.editorSession.activeTool}：${actionText}动作执行完成`;
  }

  private normalizeActivePanel(panelName: string): string {
    return panelName === '属性' ? '检查器' : panelName;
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

  private receiveRecentCrossDeviceCandidate(): void {
    if (!this.hasImportedAsset) {
      this.touchImportStatus = '请先导入素材后再接收近场候选';
      return;
    }

    this.pendingTouchCandidate = TouchImportService.createCandidateFromAuthorizedAsset(this.importedAsset, true);
    this.hasPendingTouchCandidate = true;
    this.touchImportStatus = TouchImportService.describeCandidate(this.pendingTouchCandidate);
    this.currentView = 'editor';
  }

  private createProjectFromTouchImport(): void {
    if (!this.hasPendingTouchCandidate) {
      this.touchImportStatus = '没有可处理的近场素材';
      return;
    }

    this.createEditorProjectFromAsset(this.pendingTouchCandidate.asset);
    this.touchImportStatus = `已从近场素材创建新项目：${this.pendingTouchCandidate.asset.fileName}`;
    this.pendingTouchCandidate = EMPTY_TOUCH_IMPORT_CANDIDATE;
    this.hasPendingTouchCandidate = false;
  }

  private appendTouchImportAsLayer(): void {
    if (!this.hasPendingTouchCandidate) {
      this.touchImportStatus = '没有可处理的近场素材';
      return;
    }

    this.appendAssetToEditor(this.pendingTouchCandidate.asset);
    this.touchImportStatus = `已追加近场素材图层：${this.pendingTouchCandidate.asset.fileName}`;
    this.pendingTouchCandidate = EMPTY_TOUCH_IMPORT_CANDIDATE;
    this.hasPendingTouchCandidate = false;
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
    this.rawProbeMessage = asset.isRawCandidate ? 'RAW 已导入，可立即读取照片信息' : '图片已导入';
    this.rawProbeResult = EMPTY_RAW_RESULT;
    this.rawProbeRevision += 1;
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
    void this.saveSessionToFile();
  }

  private async runRawProbe(): Promise<void> {
    if (!this.hasImportedAsset) {
      this.rawProbeMessage = '请先导入素材后再读取照片信息';
      return;
    }

    const isNativeReady = this.hasImportedAsset && this.importedAsset.uri !== '';
    this.rawProbeMessage = isNativeReady ? '正在读取照片信息' : '正在读取照片信息';
    try {
      const result = await RawProbeService.probe(this.importedAsset);
      this.rawProbeResult = result;
      this.rawProbeMessage = result.status;
      this.rawProbeRevision += 1;
      this.logEvent('project_create');
    } catch (error) {
      this.rawProbeMessage = RawProbeService.formatError(error as Error);
    }
  }

  private toggleEditorLayerVisibility(layerId: string): void {
    if (this.isEditorLayerLocked(layerId)) {
      this.editorStatusMessage = `图层已锁定，无法修改显隐：${this.getEditorLayerName(layerId)}`;
      return;
    }

    const nextSession = EditorSessionService.updateLayerVisibility(this.editorSession, layerId);
    this.updateEditorSession(nextSession);
    this.editorStatusMessage = `图层显隐已更新：${this.getEditorLayerName(layerId)}`;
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
  }

  private enterLayerRenameMode(): void {
    const layerName = this.getEditorLayerName(this.editorSession.selectedLayerId);
    if (layerName === '未选中图层') {
      this.editorStatusMessage = '请先在图层列表选中一个图层';
      return;
    }

    this.layerNameDraft = layerName;
    this.isEditingLayerName = true;
  }

  private applyLayerRename(): void {
    if (!this.isEditingLayerName) {
      return;
    }

    const layerId = this.editorSession.selectedLayerId;
    if (layerId === '') {
      this.editorStatusMessage = '请先在图层列表选中一个图层';
      this.isEditingLayerName = false;
      this.layerNameDraft = '';
      return;
    }

    const nextSession = EditorSessionService.renameLayer(this.editorSession, layerId, this.layerNameDraft);
    if (nextSession === this.editorSession) {
      this.editorStatusMessage = '图层名称未变化';
      this.isEditingLayerName = false;
      this.layerNameDraft = this.getEditorLayerName(layerId);
      return;
    }

    this.updateEditorSession(nextSession);
    this.isEditingLayerName = false;
    this.editorStatusMessage = `图层名称已更新：${this.getEditorLayerName(layerId)}`;
  }

  private cancelLayerRename(): void {
    this.syncSelectedLayerDraft(this.editorSession);
  }

  private duplicateLayer(layerId: string): void {
    const nextSession = EditorSessionService.duplicateLayer(this.editorSession, layerId);
    if (nextSession === this.editorSession) {
      this.editorStatusMessage = '复制图层失败：当前图层不存在';
      return;
    }

    this.updateEditorSession(nextSession);
    this.syncSelectedLayerDraft(nextSession);
    this.editorStatusMessage = `已复制图层：${this.getEditorLayerName(nextSession.selectedLayerId)}`;
  }

  private deleteLayer(layerId: string): void {
    const layerName = this.getEditorLayerName(layerId);
    const nextSession = EditorSessionService.deleteLayer(this.editorSession, layerId);
    if (nextSession === this.editorSession) {
      this.editorStatusMessage = `删除失败：${layerName} 被锁定或为唯一图层`;
      return;
    }

    this.updateEditorSession(nextSession);
    this.syncSelectedLayerDraft(nextSession);
    this.editorStatusMessage = `已删除图层：${layerName}`;
  }

  private moveLayer(layerId: string, deltaX: number, deltaY: number): void {
    if (this.isEditorLayerLocked(layerId)) {
      this.editorStatusMessage = `图层已锁定，无法移动：${this.getEditorLayerName(layerId)}`;
      return;
    }

    const nextSession = EditorSessionService.moveLayerOffset(this.editorSession, layerId, deltaX, deltaY);
    if (nextSession === this.editorSession) {
      this.editorStatusMessage = `图层移动失败：${this.getEditorLayerName(layerId)}`;
      return;
    }

    this.updateEditorSession(nextSession);
    this.editorStatusMessage = `已移动图层：${this.getEditorLayerName(layerId)} (${deltaX}, ${deltaY})`;
  }

  private scaleLayer(layerId: string, deltaScale: number): void {
    if (this.isEditorLayerLocked(layerId)) {
      this.editorStatusMessage = `图层已锁定，无法缩放：${this.getEditorLayerName(layerId)}`;
      return;
    }

    const nextSession = EditorSessionService.scaleLayer(this.editorSession, layerId, deltaScale);
    if (nextSession === this.editorSession) {
      this.editorStatusMessage = `图层缩放失败：${this.getEditorLayerName(layerId)}`;
      return;
    }

    this.updateEditorSession(nextSession);
    this.editorStatusMessage = `已缩放图层：${this.getEditorLayerName(layerId)}`;
  }

  private rotateLayer(layerId: string, deltaRotation: number): void {
    if (this.isEditorLayerLocked(layerId)) {
      this.editorStatusMessage = `图层已锁定，无法旋转：${this.getEditorLayerName(layerId)}`;
      return;
    }

    const nextSession = EditorSessionService.rotateLayer(this.editorSession, layerId, deltaRotation);
    if (nextSession === this.editorSession) {
      this.editorStatusMessage = `图层旋转失败：${this.getEditorLayerName(layerId)}`;
      return;
    }

    this.updateEditorSession(nextSession);
    this.editorStatusMessage = `已旋转图层：${this.getEditorLayerName(layerId)} ${deltaRotation > 0 ? '+' : ''}${deltaRotation}°`;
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
    } catch (error) {
      this.sessionRecoveredMessage = ProjectFileService.formatError(error as Error);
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

    let normalizedSession = sessionFromFile.activeTool === '移动'
      ? EditorSessionService.updateTool(sessionFromFile, '浏览')
      : sessionFromFile;
    normalizedSession = EditorSessionService.updateActivePanel(
      normalizedSession,
      this.normalizeActivePanel(normalizedSession.activePanel)
    );

    this.updateEditorSession(normalizedSession, false);
    this.syncSelectedLayerDraft(normalizedSession);
    this.resetHistory(normalizedSession);
    this.sessionRecoveredPathText = ProjectFileService.getSessionFilePath(hostContext);
    this.sessionRecoveredMessage = `已恢复本地会话：${normalizedSession.document.projectName}`;
    this.sessionRecoveredVersionText = normalizedSession.document.documentVersion.toString();
    this.sessionRecoveredLayerCountText = normalizedSession.document.layers.length.toString();
    this.sessionRecoveredImportedUriText = normalizedSession.document.importedAsset.uri;
  }

  private exportCurrentCanvas(format: 'jpeg' | 'png'): void {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      this.editorStatusMessage = '导出失败：未拿到 Context';
      return;
    }

    try {
      const result = ProjectFileService.exportAsPreview(hostContext, this.editorSession, format);
      const newRecord = `${format.toUpperCase()} · ${result.width}x${result.height} · ${result.exportedAt} · ${result.path}`;
      const nextRecords = this.exportRecords.slice(0, 5);
      nextRecords.unshift(newRecord);
      this.exportRecords = nextRecords;
      this.editorStatusMessage = `导出成功：${result.path}`;
      this.logEvent('export_success');
    } catch (error) {
      this.editorStatusMessage = ProjectFileService.formatError(error as Error);
      this.logEvent('export_failed');
    }
  }

  build() {
    // 全屏固定工作区：不再外层 Scroll，编辑器与首页各自管理内部滚动，
    // 这样编辑器成为真正的固定五区工作区，画布不会被滚动容器挤压。
    Stack({ alignContent: Alignment.TopStart }) {
      Column() {
        if (this.currentView === 'editor') {
          this.editorShell()
        } else {
          this.homeShell()
        }
      }
      .width('100%')
      .height('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.themeTokens().background)
    .onAppear(() => {
      this.onFirstAppear();
    })
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }

  @Builder
  private appHeader(subtitle: string) {
    Row() {
      Row({ space: 10 }) {
        // 品牌标记：圆角色块 + Lumen，替代纯文字标题，提升识别度。
        Text('L')
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.themeTokens().accentText)
          .width(34)
          .height(34)
          .textAlign(TextAlign.Center)
          .borderRadius(LUMEN_METRICS.radiusMd)
          .backgroundColor(this.themeTokens().accent)

        Text('Lumen')
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.themeTokens().textPrimary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }

      Blank()

      Text(subtitle)
        .fontSize(LUMEN_METRICS.fontMd)
        .fontColor(this.themeTokens().textTertiary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: 260 })
    }
    .width('100%')
    .padding({ left: LUMEN_METRICS.spaceXl, right: LUMEN_METRICS.spaceXl, top: LUMEN_METRICS.spaceLg, bottom: LUMEN_METRICS.spaceSm })
  }

  @Builder
  private homeShell() {
    Column() {
      this.appHeader('面向鸿蒙平板的专业影像编辑器')

      Scroll() {
        Column({ space: LUMEN_METRICS.spaceXl }) {
          Row({ space: LUMEN_METRICS.spaceLg }) {
            // 左：欢迎与操作
            Column({ space: LUMEN_METRICS.spaceXl }) {
              Text('一块大屏，完成导入、图层编辑与导出。')
                .fontSize(LUMEN_METRICS.fontTitle)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.themeTokens().textPrimary)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })

              Text('统一素材导入入口，图片与 RAW 由你在系统选择器中决定。跨设备接续与碰一碰导入保留为系统级无感能力。')
                .fontSize(LUMEN_METRICS.fontLg)
                .fontColor(this.themeTokens().textSecondary)
                .maxLines(3)
                .textOverflow({ overflow: TextOverflow.Ellipsis })

              Row({ space: LUMEN_METRICS.spaceMd }) {
                this.primaryButton('导入素材（图片 / RAW）', this.activeImportAction === '', () => {
                  void this.importFromPrimaryEntry();
                })

                this.ghostButton('开始新建', () => {
                  this.createBlankEditorProject();
                })

                this.ghostButton('继续编辑', () => {
                  this.openEditor();
                })
              }

              Row({ space: LUMEN_METRICS.spaceMd }) {
                this.metricCard('当前项目', this.editorSession.document.projectName === '' ? '未命名项目' : this.editorSession.document.projectName)
                this.metricCard('图层数量', `${this.editorSession.document.layers.length} 个图层`)
                this.metricCard('工作色彩', this.editorSession.document.colorProfile)
              }
            }
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
            .padding(LUMEN_METRICS.spaceXl)
            .borderRadius(LUMEN_METRICS.radiusLg)
            .backgroundColor(this.themeTokens().panel)
            .border({ width: 1, color: this.themeTokens().borderStrong })

            // 右：工作区预览，用 workspace 衬底模拟画布氛围，颜色跟随主题而非硬编码。
            Column({ space: LUMEN_METRICS.spaceLg }) {
              Text('工作区预览')
                .fontSize(LUMEN_METRICS.fontXl)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.themeTokens().textPrimary)

              Stack() {
                Column()
                  .width('100%')
                  .height('100%')
                  .borderRadius(LUMEN_METRICS.radiusMd)
                  .backgroundColor(this.themeTokens().canvas)

                Column({ space: LUMEN_METRICS.spaceLg }) {
                  Row({ space: 10 }) {
                    Text('Lumen')
                      .fontSize(LUMEN_METRICS.fontLg)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(this.themeTokens().textPrimary)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })

                    Text(this.editorSession.dirty ? '未保存' : '已保存')
                      .fontSize(LUMEN_METRICS.fontXs)
                      .fontColor(this.editorSession.dirty ? this.themeTokens().warning : this.themeTokens().success)
                      .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                      .borderRadius(LUMEN_METRICS.radiusPill)
                      .backgroundColor(this.editorSession.dirty ? this.themeTokens().warningBg : this.themeTokens().successBg)
                  }

                  Column({ space: LUMEN_METRICS.spaceSm }) {
                    Text(this.editorSession.document.projectName === '' ? '未命名项目' : this.editorSession.document.projectName)
                      .fontSize(LUMEN_METRICS.fontXl)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(this.themeTokens().textPrimary)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })

                    Text(`${this.editorSession.document.layers.length} 个图层 · ${this.editorSession.document.colorProfile}`)
                      .fontSize(LUMEN_METRICS.fontMd)
                      .fontColor(this.themeTokens().textSecondary)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .alignItems(HorizontalAlign.Start)

                  Row({ space: 10 }) {
                    this.previewMetric('导入', this.hasImportedAsset ? this.importedAsset.fileName : '等待素材')
                    this.previewMetric('接续', '系统自动处理')
                  }

                  Blank()

                  Text('打开应用后，可直接继续编辑或接收素材接入。')
                    .fontSize(LUMEN_METRICS.fontSm)
                    .fontColor(this.themeTokens().textTertiary)
                    .maxLines(2)
                }
                .width('100%')
                .height('100%')
                .padding(LUMEN_METRICS.spaceXl)
                .alignItems(HorizontalAlign.Start)
              }
              .width('100%')
              .height('100%')
            }
            .layoutWeight(1)
            .padding(LUMEN_METRICS.spaceXl)
            .borderRadius(LUMEN_METRICS.radiusLg)
            .backgroundColor(this.themeTokens().workspace)
          }
          .width('100%')
          .alignItems(VerticalAlign.Top)

          Row({ space: LUMEN_METRICS.spaceLg }) {
            this.featureHighlightCard('统一导入', '一个素材导入入口，图片和 RAW 由你在系统选择器中直接选择。')
            this.featureHighlightCard('专业工具', '浏览、裁剪、污点修复、印章、套索、自动选择、蒙版、钢笔、文字等统一纳入工作区。')
            this.featureHighlightCard('无感接续', '碰一碰与跨设备继续编辑走系统接续能力，不在界面中单独暴露操作入口。')
          }
          .width('100%')

          Row({ space: LUMEN_METRICS.spaceXl }) {
            Column({ space: LUMEN_METRICS.spaceLg }) {
              Text('继续当前项目')
                .fontSize(LUMEN_METRICS.fontXl)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.themeTokens().textPrimary)

              this.projectCard(this.editorSession.document.projectName, `${this.editorSession.document.layers.length} 个图层 · ${this.editorSession.dirty ? '有未保存修改' : '已保存到本地'}`, '打开项目')
              this.projectCard('最近素材', this.hasImportedAsset ? this.importedAsset.fileName : '尚未导入素材', '导入素材')
            }
            .layoutWeight(1)
            .padding(LUMEN_METRICS.spaceXl)
            .borderRadius(LUMEN_METRICS.radiusLg)
            .backgroundColor(this.themeTokens().panel)
            .border({ width: 1, color: this.themeTokens().borderStrong })

            Column({ space: LUMEN_METRICS.spaceMd }) {
              Text('当前状态')
                .fontSize(LUMEN_METRICS.fontXl)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.themeTokens().textPrimary)

              this.mementoCard('导出记录', this.exportRecords.length > 0 ? `最近已有 ${this.exportRecords.length} 条导出记录` : '当前还没有导出文件')
              this.mementoCard('产品反馈', this.feedbackSubmitMessage.includes('成功') ? '最近已提交反馈' : '编辑器内已提供反馈入口')
              this.mementoCard('系统接续', '应用打开时自动等待接续与近场导入')
            }
            .layoutWeight(1)
            .padding(LUMEN_METRICS.spaceXl)
            .borderRadius(LUMEN_METRICS.radiusLg)
            .backgroundColor(this.themeTokens().panel)
            .border({ width: 1, color: this.themeTokens().borderStrong })
          }
          .width('100%')
          .alignItems(VerticalAlign.Top)
        }
        .width('100%')
        .padding({ left: LUMEN_METRICS.spaceXl, right: LUMEN_METRICS.spaceXl, bottom: LUMEN_METRICS.spaceXl })
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
  }

  // 通用强调按钮：实心强调色，用于主操作。
  @Builder
  private primaryButton(label: string, enabled: boolean, action: () => void) {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Text(label)
        .fontSize(LUMEN_METRICS.fontMd)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.themeTokens().accentText)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: 176 })
    }
      .enabled(enabled)
      .backgroundColor(this.themeTokens().accent)
      .height(40)
      .padding({ left: LUMEN_METRICS.spaceLg, right: LUMEN_METRICS.spaceLg })
      .borderRadius(LUMEN_METRICS.radiusMd)
      .constraintSize({ maxWidth: 220 })
      .onClick(() => action())
  }

  // 通用次级按钮：浅底，用于辅助操作。
  @Builder
  private ghostButton(label: string, action: () => void) {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Text(label)
        .fontSize(LUMEN_METRICS.fontMd)
        .fontColor(this.themeTokens().textPrimary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: 156 })
    }
      .backgroundColor(this.themeTokens().control)
      .height(40)
      .padding({ left: LUMEN_METRICS.spaceLg, right: LUMEN_METRICS.spaceLg })
      .borderRadius(LUMEN_METRICS.radiusMd)
      .constraintSize({ maxWidth: 200 })
      .onClick(() => action())
  }

  // 通用图标按钮：透明底图标，用于工具栏操作行。
  @Builder
  private iconButton(iconName: string, action: () => void, enabled: boolean) {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      LumenIcon({ name: iconName, iconSize: LUMEN_METRICS.iconMd, color: enabled ? this.themeTokens().icon : this.themeTokens().textDisabled })
    }
    .enabled(enabled)
    .width(36)
    .height(36)
    .borderRadius(LUMEN_METRICS.radiusSm)
    .backgroundColor(Color.Transparent)
    .onClick(() => action())
  }

  // 工具栏按钮：图标 + 小字标签，选中态高亮。
  @Builder
  private toolButton(iconName: string, label: string, active: boolean, action: () => void) {
    Column({ space: 4 }) {
      Button({ type: ButtonType.Normal, stateEffect: true }) {
        LumenIcon({ name: iconName, iconSize: LUMEN_METRICS.iconMd, color: active ? this.themeTokens().iconActive : this.themeTokens().icon })
      }
      .width(LUMEN_METRICS.toolButton)
      .height(LUMEN_METRICS.toolButton)
      .borderRadius(LUMEN_METRICS.radiusMd)
      .backgroundColor(active ? this.themeTokens().layerRowActive : Color.Transparent)

      Text(label)
        .fontSize(LUMEN_METRICS.fontXs)
        .fontColor(active ? this.themeTokens().iconActive : this.themeTokens().textTertiary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: LUMEN_METRICS.toolButton + 12 })
    }
    .onClick(() => action())
  }

  @Builder
  private projectCard(title: string, summary: string, actionText: string) {
    Row() {
      Column({ space: 6 }) {
        Text(title)
          .fontSize(LUMEN_METRICS.fontLg)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.themeTokens().textPrimary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })

        Text(summary)
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.themeTokens().textTertiary)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      this.ghostButton(actionText, () => {
        if (actionText === '新建画布') {
          this.createBlankEditorProject();
          return;
        }
        if (actionText === '导入素材') {
          void this.importFromPrimaryEntry();
          return;
        }
        this.openEditor();
      })
    }
    .width('100%')
    .padding(LUMEN_METRICS.spaceLg)
    .borderRadius(LUMEN_METRICS.radiusMd)
    .backgroundColor(this.themeTokens().panelStrong)
    .border({ width: 1, color: this.themeTokens().divider })
  }

  @Builder
  private mementoCard(title: string, detail: string) {
    Column({ space: 4 }) {
      Text(title)
        .fontSize(LUMEN_METRICS.fontSm)
        .fontColor(this.themeTokens().textTertiary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      Text(detail)
        .fontSize(LUMEN_METRICS.fontSm)
        .fontColor(this.themeTokens().textSecondary)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(LUMEN_METRICS.spaceMd)
    .borderRadius(LUMEN_METRICS.radiusMd)
    .backgroundColor(this.themeTokens().panelStrong)
    .border({ width: 1, color: this.themeTokens().divider })
  }

  @Builder
  private metricCard(title: string, detail: string) {
    Column({ space: 6 }) {
      Text(title)
        .fontSize(LUMEN_METRICS.fontSm)
        .fontColor(this.themeTokens().textTertiary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      Text(detail)
        .fontSize(LUMEN_METRICS.fontMd)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.themeTokens().textPrimary)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Start)
    .padding(LUMEN_METRICS.spaceLg)
    .borderRadius(LUMEN_METRICS.radiusMd)
    .backgroundColor(this.themeTokens().panelStrong)
    .border({ width: 1, color: this.themeTokens().divider })
  }

  @Builder
  private previewMetric(title: string, detail: string) {
    Column({ space: 6 }) {
      Text(title)
        .fontSize(LUMEN_METRICS.fontSm)
        .fontColor(this.themeTokens().textTertiary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      Text(detail)
        .fontSize(LUMEN_METRICS.fontMd)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.themeTokens().textPrimary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Start)
    .padding(LUMEN_METRICS.spaceLg)
    .borderRadius(LUMEN_METRICS.radiusMd)
    .backgroundColor(this.themeTokens().panelMuted)
  }

  @Builder
  private featureHighlightCard(title: string, detail: string) {
    Column({ space: 10 }) {
      Text(title)
        .fontSize(LUMEN_METRICS.fontXl)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.themeTokens().textPrimary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      Text(detail)
        .fontSize(LUMEN_METRICS.fontSm)
        .fontColor(this.themeTokens().textSecondary)
        .maxLines(3)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Start)
    .padding(LUMEN_METRICS.spaceXl)
    .borderRadius(LUMEN_METRICS.radiusLg)
    .backgroundColor(this.themeTokens().panel)
    .border({ width: 1, color: this.themeTokens().borderStrong })
  }

  @Builder
  private editorShell() {
    // 专业编辑器五区固定工作区：顶部栏 / 左工具栏 / 中央画布 / 右面板 / 底部状态栏。
    // 全部固定不滚动，画布获得最大空间，对标 Pixelmator Pro 工作区结构。
    Column() {
      this.editorTopBar()

      Row() {
        this.editorToolRail()
        this.editorCanvasPanel()
        this.editorSidePanel()
      }
      .width('100%')
      .layoutWeight(1)

      this.editorStatusBar()
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private editorTopBar() {
    Row() {
      // 左：返回 + 项目名 + 保存状态。
      Row({ space: LUMEN_METRICS.spaceMd }) {
        this.iconButton('back', () => {
          this.openHome();
        }, true)

        Text(this.editorSession.document.projectName === '' ? '未命名项目' : this.editorSession.document.projectName)
          .fontSize(LUMEN_METRICS.fontLg)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.themeTokens().textPrimary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: 240 })

        Text(this.editorSession.dirty ? '未保存' : '已保存')
          .fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.editorSession.dirty ? this.themeTokens().warning : this.themeTokens().success)
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .borderRadius(LUMEN_METRICS.radiusPill)
          .backgroundColor(this.editorSession.dirty ? this.themeTokens().warningBg : this.themeTokens().successBg)
      }

      Blank()

      // 中：撤销 / 重做。
      Row({ space: LUMEN_METRICS.spaceXs }) {
        this.iconButton('undo', () => {
          this.undo();
        }, this.canUndo)
        this.iconButton('redo', () => {
          this.redo();
        }, this.canRedo)
      }

      Blank()

      // 右：导入 + 保存 + 导出（原生 bindMenu 菜单）。
      Row({ space: LUMEN_METRICS.spaceSm }) {
        this.ghostButton('导入', () => {
          void this.importFromPrimaryEntry();
        })
        this.iconButton('save', () => {
          void this.saveSessionToFile();
        }, true)

        Button({ type: ButtonType.Normal, stateEffect: true }) {
          Row({ space: 6 }) {
            LumenIcon({ name: 'export', iconSize: LUMEN_METRICS.iconSm, color: this.themeTokens().accentText })
            Text('导出')
              .fontSize(LUMEN_METRICS.fontMd)
              .fontColor(this.themeTokens().accentText)
          }
        }
        .height(40)
        .padding({ left: LUMEN_METRICS.spaceLg, right: LUMEN_METRICS.spaceLg })
        .borderRadius(LUMEN_METRICS.radiusMd)
        .backgroundColor(this.themeTokens().accent)
        .bindMenu([
          { value: '导出 JPEG', action: () => {
            this.exportCurrentCanvas('jpeg');
          } },
          { value: '导出 PNG', action: () => {
            this.exportCurrentCanvas('png');
          } }
        ])
      }
    }
    .width('100%')
    .height(LUMEN_METRICS.topBarHeight)
    .padding({ left: LUMEN_METRICS.spaceLg, right: LUMEN_METRICS.spaceLg })
    .backgroundColor(this.themeTokens().topBar)
    .border({ width: { bottom: 1 }, color: this.themeTokens().divider })
  }

  // 工具中文名 → 矢量图标名映射，供工具栏渲染图标。
  private getToolIconName(toolName: string): string {
    if (toolName === '浏览') {
      return 'browse';
    }
    if (toolName === '裁剪') {
      return 'crop';
    }
    if (toolName === '污点') {
      return 'spot';
    }
    if (toolName === '修复') {
      return 'heal';
    }
    if (toolName === '印章') {
      return 'stamp';
    }
    if (toolName === '套索') {
      return 'lasso';
    }
    if (toolName === '自动选') {
      return 'magic';
    }
    if (toolName === '蒙版') {
      return 'mask';
    }
    if (toolName === '钢笔') {
      return 'pen';
    }
    if (toolName === '文字') {
      return 'text';
    }
    return 'browse';
  }

  @Builder
  private editorToolRail() {
    Column() {
      Scroll() {
        Column({ space: LUMEN_METRICS.spaceXs }) {
          ForEach(EDITOR_TOOLS, (tool: EditorToolDefinition) => {
            this.toolButton(this.getToolIconName(tool.name), tool.name, this.editorSession.activeTool === tool.name, () => {
              this.selectEditorTool(tool.name);
            })
          }, (tool: EditorToolDefinition) => `${tool.name}-${tool.section}`)
        }
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .align(Alignment.Top)

      // 当前工具说明：底部固定，与工具列表分隔。
      Column({ space: 2 }) {
        Text(this.getCurrentToolDefinition().section)
          .fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.themeTokens().textTertiary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: LUMEN_METRICS.railWidth - 12 })
        Text(this.getCurrentToolDefinition().name)
          .fontSize(LUMEN_METRICS.fontSm)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.themeTokens().textPrimary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: LUMEN_METRICS.railWidth - 12 })
      }
      .padding({ top: LUMEN_METRICS.spaceSm })
      .border({ width: { top: 1 }, color: this.themeTokens().divider })
      .width('100%')
      .alignItems(HorizontalAlign.Center)
    }
    .width(LUMEN_METRICS.railWidth)
    .height('100%')
    .padding({ top: LUMEN_METRICS.spaceSm, bottom: LUMEN_METRICS.spaceSm })
    .backgroundColor(this.themeTokens().toolBar)
    .border({ width: { right: 1 }, color: this.themeTokens().divider })
  }

  @Builder
  private editorCanvasPanel() {
    Stack({ alignContent: Alignment.TopStart }) {
      // 画布工作区：用 workspace 深衬底让画布浮起，手势直接挂在工作区上。
      Stack() {
        this.editorCanvasContent()
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.themeTokens().workspace)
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
            // 使用每次增量滑动更新，避免长时间拖拽出现累计速度放大的漂移。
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

      // 浮动缩放控制条：顶部浮层，半透明背景，对标专业编辑器的画布工具浮层。
      Row({ space: LUMEN_METRICS.spaceSm }) {
        this.iconButton('minus', () => {
          this.zoomEditorCanvas(-0.1);
        }, true)
        Text(`${Math.round(this.editorSession.viewport.zoom * 100)}%`)
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.themeTokens().textSecondary)
          .width(52)
          .textAlign(TextAlign.Center)
        this.iconButton('plus', () => {
          this.zoomEditorCanvas(0.1);
        }, true)
        this.iconButton('reset', () => {
          this.resetEditorCanvas();
        }, true)

        Blank()

        Text(this.editorSession.activeTool)
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.themeTokens().textTertiary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: 72 })
        Text(this.hasImportedAsset ? this.importedAsset.fileName : '空白项目')
          .fontSize(LUMEN_METRICS.fontXs)
          .fontColor(this.themeTokens().textDisabled)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: 180 })
      }
      .width('100%')
      .padding({ left: LUMEN_METRICS.spaceMd, right: LUMEN_METRICS.spaceMd, top: 6, bottom: 6 })
      .backgroundColor(this.themeTokens().overlayBg)
      .border({ width: 1, color: this.themeTokens().divider })
      .borderRadius(LUMEN_METRICS.radiusMd)
      .margin({ left: LUMEN_METRICS.spaceMd, right: LUMEN_METRICS.spaceMd, top: LUMEN_METRICS.spaceMd })
    }
    .width('100%')
    .layoutWeight(1)
    .height('100%')
  }

  @Builder
  private editorCanvasContent() {
    Stack() {
      // 画布纸面：scale/translate 后会露出外层 workspace 衬底，
      // 形成“画布浮在工作区”的专业效果。
      Stack() {
        ForEach(this.editorSession.document.layers, (layer: EditorLayer) => {
          if (layer.visible) {
            this.renderEditorLayer(layer)
          }
        }, (layer: EditorLayer) => `${layer.id}-${layer.visible}-${layer.opacity}-${layer.x}-${layer.y}-${layer.scaleX}-${layer.scaleY}-${layer.rotation}`)

        if (!this.editorSession.document.hasImportedAsset) {
          this.renderEmptyCanvasHint()
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.themeTokens().canvas)
      .border({ width: 1, color: this.themeTokens().border })
      .scale({ x: this.editorSession.viewport.zoom, y: this.editorSession.viewport.zoom })
      .translate({ x: this.editorSession.viewport.offsetX, y: this.editorSession.viewport.offsetY })
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private renderEmptyCanvasHint() {
    Column({ space: LUMEN_METRICS.spaceSm }) {
      Text('从这里开始')
        .fontSize(LUMEN_METRICS.fontTitle)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.themeTokens().textPrimary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      Text(`${this.editorSession.document.width} x ${this.editorSession.document.height} · ${this.editorSession.document.colorProfile}`)
        .fontSize(LUMEN_METRICS.fontMd)
        .fontColor(this.themeTokens().textSecondary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      Text('导入素材，或保持空白画布开始布局。')
        .fontSize(LUMEN_METRICS.fontSm)
        .fontColor(this.themeTokens().textTertiary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .justifyContent(FlexAlign.Center)
    .width('100%')
    .height('100%')
  }

  @Builder
  private renderEditorLayer(layer: EditorLayer) {
    // 当前素材未加载到贴图时，先用占位块保证图层层级、透明度和交互可验证。
    if (layer.assetUri === '') {
      Stack() {
        Text(layer.name)
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.themeTokens().accentText)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .padding({ left: 8, right: 8, top: 4, bottom: 4 })
          .backgroundColor(this.themeTokens().selectedTagBg)
          .borderRadius(LUMEN_METRICS.radiusSm)
          .position({ x: 8, y: 8 })

        if (this.editorSession.selectedLayerId === layer.id) {
          Text('当前操作')
            .fontSize(10)
            .fontColor(this.themeTokens().accentText)
            .padding({ left: 6, right: 6, top: 3, bottom: 3 })
            .backgroundColor(this.themeTokens().accent)
            .borderRadius(LUMEN_METRICS.radiusSm)
            .position({ x: 8, y: 30 })
        }
      }
      .width(layer.width)
      .height(layer.height)
      .backgroundColor(layer.color)
      .opacity(layer.opacity)
      .scale({ x: layer.scaleX, y: layer.scaleY })
      .rotate({ x: 0, y: 0, z: 1, angle: layer.rotation })
      .border({
        width: this.editorSession.selectedLayerId === layer.id ? 2 : 0,
        color: this.themeTokens().selectionStroke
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
        .borderRadius(LUMEN_METRICS.radiusSm)
        .opacity(layer.opacity)
        .scale({ x: layer.scaleX, y: layer.scaleY })
        .rotate({ x: 0, y: 0, z: 1, angle: layer.rotation })
        .border({
          width: this.editorSession.selectedLayerId === layer.id ? 2 : 0,
          color: this.themeTokens().selectionStroke
        })
        .position({ x: layer.x, y: layer.y })
        .onClick(() => {
          this.selectEditorLayer(layer.id);
        })
    }
  }

  // 侧边栏分段 Tab：图标 + 文字，选中态高亮，对标专业编辑器侧栏分段控件。
  @Builder
  private panelTab(iconName: string, label: string, active: boolean, action: () => void) {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Row({ space: 6 }) {
        LumenIcon({ name: iconName, iconSize: LUMEN_METRICS.iconSm, color: active ? this.themeTokens().iconActive : this.themeTokens().icon })
        Text(label)
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(active ? this.themeTokens().iconActive : this.themeTokens().textSecondary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .layoutWeight(1)
    .height(36)
    .borderRadius(LUMEN_METRICS.radiusSm)
    .backgroundColor(active ? this.themeTokens().layerRowActive : Color.Transparent)
    .onClick(() => action())
  }

  @Builder
  private editorSidePanel() {
    Column() {
      Row({ space: LUMEN_METRICS.spaceXs }) {
        this.panelTab('layers', '图层', this.editorSession.activePanel === '图层' || this.editorSession.activePanel === '', () => {
          this.selectEditorPanel('图层');
        })
        this.panelTab('slider', '检查器', this.editorSession.activePanel === '检查器', () => {
          this.selectEditorPanel('检查器');
        })
        this.panelTab('help', '帮助', this.editorSession.activePanel === '帮助', () => {
          this.selectEditorPanel('帮助');
        })
      }
      .width('100%')
      .padding(LUMEN_METRICS.spaceSm)

      // 面板内容区可滚动，避免内容超出面板高度。
      Scroll() {
        Column() {
          if (this.editorSession.activePanel === '检查器') {
            this.editorPropertiesPanel()
          } else if (this.editorSession.activePanel === '帮助') {
            this.helpPanel()
          } else {
            this.editorLayersPanel()
          }
        }
        .width('100%')
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Off)
    }
    .width(LUMEN_METRICS.sideWidth)
    .height('100%')
    .backgroundColor(this.themeTokens().sideBar)
    .border({ width: { left: 1 }, color: this.themeTokens().divider })
  }

  @Builder
  private feedbackTypeOptions() {
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach(FEEDBACK_TYPE_OPTIONS, (item: FeedbackTypeOption) => {
        Button(item.label)
          .height(32)
          .padding({ left: LUMEN_METRICS.spaceMd, right: LUMEN_METRICS.spaceMd })
          .fontSize(LUMEN_METRICS.fontSm)
          .backgroundColor(this.feedbackType === item.value ? this.themeTokens().controlActive : this.themeTokens().control)
          .fontColor(this.feedbackType === item.value ? this.themeTokens().accentText : this.themeTokens().textPrimary)
          .borderRadius(LUMEN_METRICS.radiusPill)
          .margin({ right: LUMEN_METRICS.spaceXs, bottom: LUMEN_METRICS.spaceXs })
          .onClick(() => {
            this.switchFeedbackType(item.value);
          })
      }, (item: FeedbackTypeOption) => item.value)
    }
    .width('100%')
  }

  @Builder
  private editorLayersPanel() {
    Column({ space: LUMEN_METRICS.spaceSm }) {
      Row() {
        Text('图层')
          .fontSize(LUMEN_METRICS.fontLg)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.themeTokens().textPrimary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })

        Blank()

        Text(`${this.editorSession.document.layers.length}`)
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.themeTokens().textTertiary)
      }
      .width('100%')

      // 图层行：缩略图色块 + 名称/混合 + 眼睛/锁图标，对标 Pixelmator Pro 图层面板。
      ForEach(this.editorSession.document.layers, (layer: EditorLayer) => {
        Row({ space: LUMEN_METRICS.spaceSm }) {
          Stack() {
            if (layer.assetUri === '') {
              Column()
                .width('100%')
                .height('100%')
                .backgroundColor(layer.color)
            } else {
              Image(layer.assetUri)
                .width('100%')
                .height('100%')
                .objectFit(ImageFit.Cover)
            }
          }
          .width(36)
          .height(36)
          .borderRadius(LUMEN_METRICS.radiusSm)
          .backgroundColor(this.themeTokens().layerThumb)
          .border({ width: 1, color: this.themeTokens().divider })
          .opacity(layer.visible ? 1 : 0.4)

          Column({ space: 2 }) {
            Text(layer.name)
              .fontSize(LUMEN_METRICS.fontSm)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.themeTokens().textPrimary)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })

            Text(`${Math.round(layer.opacity * 100)}% · ${layer.blendMode}`)
              .fontSize(LUMEN_METRICS.fontXs)
              .fontColor(this.themeTokens().textTertiary)
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)

          this.iconButton(layer.visible ? 'eye' : 'eyeOff', () => {
            this.toggleEditorLayerVisibility(layer.id);
          }, !layer.locked)
          this.iconButton(layer.locked ? 'lock' : 'unlock', () => {
            this.toggleEditorLayerLock(layer.id);
          }, true)
        }
        .width('100%')
        .padding({ left: LUMEN_METRICS.spaceSm, right: LUMEN_METRICS.spaceSm, top: 6, bottom: 6 })
        .borderRadius(LUMEN_METRICS.radiusSm)
        .backgroundColor(this.editorSession.selectedLayerId === layer.id ? this.themeTokens().layerRowActive : Color.Transparent)
        .onClick(() => {
          this.selectEditorLayer(layer.id);
        })
      }, (layer: EditorLayer) => `${layer.id}-${this.editorSession.selectedLayerId}-${layer.visible}-${layer.locked}-${layer.opacity}-${layer.blendMode}`)
    }
    .width('100%')
    .padding({ left: LUMEN_METRICS.spaceMd, right: LUMEN_METRICS.spaceMd, bottom: LUMEN_METRICS.spaceMd })
  }

  // 检查器小节标签。
  @Builder
  private inspectorLabel(label: string) {
    Text(label)
      .fontSize(LUMEN_METRICS.fontXs)
      .fontColor(this.themeTokens().textTertiary)
      .margin({ top: LUMEN_METRICS.spaceXs })
  }

  // 检查器图标操作按钮：图标 + 标签，均分排列。
  @Builder
  private iconActionButton(iconName: string, label: string, enabled: boolean, action: () => void) {
    Column({ space: 2 }) {
      Button({ type: ButtonType.Normal, stateEffect: true }) {
        LumenIcon({ name: iconName, iconSize: LUMEN_METRICS.iconSm, color: enabled ? this.themeTokens().icon : this.themeTokens().textDisabled })
      }
      .enabled(enabled)
      .width(40)
      .height(40)
      .borderRadius(LUMEN_METRICS.radiusSm)
      .backgroundColor(this.themeTokens().control)
      .onClick(() => action())

      Text(label)
        .fontSize(LUMEN_METRICS.fontXs)
        .fontColor(this.themeTokens().textTertiary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: 58 })
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  private editorPropertiesPanel() {
    Column({ space: LUMEN_METRICS.spaceMd }) {
      Text('检查器')
        .fontSize(LUMEN_METRICS.fontLg)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.themeTokens().textPrimary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      this.importInfoRow('当前工具', this.editorSession.activeTool)
      this.importInfoRow('已选图层', this.getEditorLayerName(this.editorSession.selectedLayerId))
      this.importInfoRow('画布', `${this.editorSession.document.width} x ${this.editorSession.document.height}`)
      this.importInfoRow('色彩', this.editorSession.document.colorProfile)

      this.toolCapabilityCard()
      this.editorToolQuickActions()

      if (this.editorSession.selectedLayerId !== '') {
        Text('图层')
          .fontSize(LUMEN_METRICS.fontMd)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.themeTokens().textPrimary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })

        if (this.isEditingLayerName) {
          TextInput({ placeholder: '输入图层名称', text: this.layerNameDraft })
            .fontSize(LUMEN_METRICS.fontSm)
            .backgroundColor(this.themeTokens().panelStrong)
            .borderRadius(LUMEN_METRICS.radiusSm)
            .onChange((value: string) => {
              this.layerNameDraft = value;
            })

          Row({ space: LUMEN_METRICS.spaceSm }) {
            this.primaryButton('确定', true, () => {
              this.applyLayerRename();
            })
            this.ghostButton('取消', () => {
              this.cancelLayerRename();
            })
          }
        } else {
          this.ghostButton('重命名', () => {
            this.enterLayerRenameMode();
          })
        }

        if (this.hasSelectedEditorLayer()) {
          this.importInfoRow('可见', this.getSelectedEditorLayerVisibleText())
          this.importInfoRow('锁定', this.getSelectedEditorLayerLockText())
          this.importInfoRow('透明度', this.getSelectedEditorLayerOpacityText())
          this.importInfoRow('混合', this.getEditorLayerBlendMode(this.editorSession.selectedLayerId))
          this.importInfoRow('旋转', this.getSelectedEditorLayerRotationText())
          this.importInfoRow('缩放', this.getSelectedEditorLayerScaleText())

          this.inspectorLabel('排序')
          Row({ space: LUMEN_METRICS.spaceXs }) {
            this.iconActionButton('up', '上移', this.canMoveLayerUp(this.editorSession.selectedLayerId), () => {
              this.moveEditorLayerUp(this.editorSession.selectedLayerId);
            })
            this.iconActionButton('down', '下移', this.canMoveLayerDown(this.editorSession.selectedLayerId), () => {
              this.moveEditorLayerDown(this.editorSession.selectedLayerId);
            })
            this.iconActionButton('copy', '复制', true, () => {
              this.duplicateLayer(this.editorSession.selectedLayerId);
            })
            this.iconActionButton('trash', '删除', this.editorSession.document.layers.length > 1 && !this.isEditorLayerLocked(this.editorSession.selectedLayerId), () => {
              this.deleteLayer(this.editorSession.selectedLayerId);
            })
          }
          .width('100%')

          this.inspectorLabel('移动')
          Row({ space: LUMEN_METRICS.spaceXs }) {
            this.iconActionButton('back', '左移', !this.isEditorLayerLocked(this.editorSession.selectedLayerId), () => {
              this.moveLayer(this.editorSession.selectedLayerId, -10, 0);
            })
            this.iconActionButton('redo', '右移', !this.isEditorLayerLocked(this.editorSession.selectedLayerId), () => {
              this.moveLayer(this.editorSession.selectedLayerId, 10, 0);
            })
            this.iconActionButton('up', '上移', !this.isEditorLayerLocked(this.editorSession.selectedLayerId), () => {
              this.moveLayer(this.editorSession.selectedLayerId, 0, -10);
            })
            this.iconActionButton('down', '下移', !this.isEditorLayerLocked(this.editorSession.selectedLayerId), () => {
              this.moveLayer(this.editorSession.selectedLayerId, 0, 10);
            })
          }
          .width('100%')

          this.inspectorLabel('缩放')
          Row({ space: LUMEN_METRICS.spaceXs }) {
            this.iconActionButton('minus', '缩小', !this.isEditorLayerLocked(this.editorSession.selectedLayerId), () => {
              this.scaleLayer(this.editorSession.selectedLayerId, -0.1);
            })
            this.iconActionButton('plus', '放大', !this.isEditorLayerLocked(this.editorSession.selectedLayerId), () => {
              this.scaleLayer(this.editorSession.selectedLayerId, 0.1);
            })
          }
          .width('100%')

          this.inspectorLabel('旋转')
          Row({ space: LUMEN_METRICS.spaceXs }) {
            this.iconActionButton('rotateLeft', '左旋', !this.isEditorLayerLocked(this.editorSession.selectedLayerId), () => {
              this.rotateLayer(this.editorSession.selectedLayerId, -10);
            })
            this.iconActionButton('rotateRight', '右旋', !this.isEditorLayerLocked(this.editorSession.selectedLayerId), () => {
              this.rotateLayer(this.editorSession.selectedLayerId, 10);
            })
          }
          .width('100%')
        }
      }
    }
    .width('100%')
    .padding({ left: LUMEN_METRICS.spaceMd, right: LUMEN_METRICS.spaceMd, bottom: LUMEN_METRICS.spaceMd })
  }

  @Builder
  private toolCapabilityCard() {
    Column({ space: 6 }) {
      Text(this.getCurrentToolDefinition().name)
        .fontSize(LUMEN_METRICS.fontMd)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.themeTokens().textPrimary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      Text(this.getCurrentToolDefinition().description)
        .fontSize(LUMEN_METRICS.fontSm)
        .fontColor(this.themeTokens().textSecondary)
        .maxLines(3)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      this.importInfoRow('类别', this.getCurrentToolDefinition().section)
      this.importInfoRow('状态', '当前可选')
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(LUMEN_METRICS.spaceMd)
    .borderRadius(LUMEN_METRICS.radiusMd)
    .backgroundColor(this.themeTokens().panelStrong)
  }

  @Builder
  private editorToolQuickActions() {
    Column({ space: LUMEN_METRICS.spaceSm }) {
      Text('工具操作')
        .fontSize(LUMEN_METRICS.fontMd)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.themeTokens().textPrimary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(this.getToolQuickActions(), (action: string) => {
          Button(action)
            .height(32)
            .padding({ left: LUMEN_METRICS.spaceMd, right: LUMEN_METRICS.spaceMd })
            .fontSize(LUMEN_METRICS.fontSm)
            .backgroundColor(this.themeTokens().control)
            .fontColor(this.themeTokens().textPrimary)
            .borderRadius(LUMEN_METRICS.radiusPill)
            .margin({ right: LUMEN_METRICS.spaceXs, bottom: LUMEN_METRICS.spaceXs })
            .onClick(() => {
              this.applyToolQuickAction(action);
            })
        }, (action: string) => action)
      }
      .width('100%')
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(LUMEN_METRICS.spaceMd)
    .borderRadius(LUMEN_METRICS.radiusMd)
    .backgroundColor(this.themeTokens().panelStrong)
  }

  @Builder
  private continuationPanel() {
    Column({ space: LUMEN_METRICS.spaceSm }) {
      Text('自由流转现场')
        .fontSize(LUMEN_METRICS.fontLg)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.themeTokens().textPrimary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      Text(this.continuationStatus)
        .fontSize(LUMEN_METRICS.fontSm)
        .fontColor(this.themeTokens().success)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      Row({ space: LUMEN_METRICS.spaceSm }) {
        this.primaryButton('保存现场', true, () => {
          this.saveContinuationSnapshot();
        })
        this.ghostButton('恢复现场', () => {
          this.restoreContinuationSnapshot();
        })
      }

      Column({ space: LUMEN_METRICS.spaceSm }) {
        this.importInfoRow('项目', this.hasContinuationPayload ? this.continuationPayload.projectName : '尚未生成')
        this.importInfoRow('工具', this.hasContinuationPayload ? this.continuationPayload.activeTool : '尚未生成')
        this.importInfoRow('面板', this.hasContinuationPayload ? this.continuationPayload.activePanel : '尚未生成')
        this.importInfoRow('素材引用', this.hasContinuationPayload ? this.continuationPayload.assetDigestHint : '尚未生成')
        this.importInfoRow('生成时间', this.hasContinuationPayload ? this.continuationPayload.createdAtText : '尚未生成')
      }
      .width('100%')
      .padding(LUMEN_METRICS.spaceMd)
      .borderRadius(LUMEN_METRICS.radiusMd)
      .backgroundColor(this.themeTokens().panelStrong)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private touchImportPanel() {
    Column({ space: LUMEN_METRICS.spaceSm }) {
      Text('近场素材')
        .fontSize(LUMEN_METRICS.fontLg)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.themeTokens().textPrimary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      Text(this.touchImportStatus)
        .fontSize(LUMEN_METRICS.fontSm)
        .fontColor(this.themeTokens().success)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      this.ghostButton('接收近场候选', () => {
        this.receiveRecentCrossDeviceCandidate();
      })

      Column({ space: LUMEN_METRICS.spaceSm }) {
        this.importInfoRow('来源设备', this.hasPendingTouchCandidate ? this.pendingTouchCandidate.sourceDevice : '尚未接收')
        this.importInfoRow('文件名', this.hasPendingTouchCandidate ? this.pendingTouchCandidate.asset.fileName : '尚未接收')
        this.importInfoRow('格式', this.hasPendingTouchCandidate ? this.pendingTouchCandidate.asset.extension : '尚未接收')
        this.importInfoRow('大小', this.hasPendingTouchCandidate ? this.pendingTouchCandidate.asset.sizeText : '尚未接收')
        this.importInfoRow('建议动作', this.hasPendingTouchCandidate ? this.pendingTouchCandidate.recommendedAction : '尚未接收')
      }
      .width('100%')
      .padding(LUMEN_METRICS.spaceMd)
      .borderRadius(LUMEN_METRICS.radiusMd)
      .backgroundColor(this.themeTokens().panelStrong)

      Row({ space: LUMEN_METRICS.spaceSm }) {
        this.primaryButton('创建新项目', true, () => {
          this.createProjectFromTouchImport();
        })
        this.ghostButton('追加为图层', () => {
          this.appendTouchImportAsLayer();
        })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private helpPanel() {
    Column({ space: LUMEN_METRICS.spaceMd }) {
      Text('支持与反馈')
        .fontSize(LUMEN_METRICS.fontLg)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.themeTokens().textPrimary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      Text('保留一条简单的支持入口，方便收集问题与产品建议。')
        .fontSize(LUMEN_METRICS.fontSm)
        .fontColor(this.themeTokens().textTertiary)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      Text('照片信息')
        .fontSize(LUMEN_METRICS.fontMd)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.themeTokens().textPrimary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      Row({ space: LUMEN_METRICS.spaceSm }) {
        this.primaryButton(this.hasImportedAsset ? '读取照片信息' : '导入后可读取', this.hasImportedAsset && this.activeImportAction === '', () => {
          if (!this.hasImportedAsset) {
            this.rawProbeMessage = '请先导入素材后再读取照片信息';
            return;
          }
          void this.runRawProbe();
        })

        Text(this.rawProbeMessage)
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.themeTokens().success)
          .layoutWeight(1)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')

      this.importInfoRow('图像信息', this.rawProbeResult.imageInfo)
      this.importInfoRow('预览状态', this.rawProbeResult.previewStatus)
      this.importInfoRow('最近导入', this.hasImportedAsset ? this.importedAsset.fileName : '尚未导入素材')

      if (this.rawProbeResult.exifItems.length > 0) {
        Scroll() {
          Column({ space: LUMEN_METRICS.spaceSm }) {
            ForEach(this.rawProbeResult.exifItems, (item: RawExifItem) => {
              this.importInfoRow(item.label, item.value)
            }, (item: RawExifItem) => `${item.label}-${item.value}-${this.rawProbeRevision}`)
          }
          .width('100%')
        }
        .width('100%')
        .height(160)
        .backgroundColor(this.themeTokens().panel)
        .padding(LUMEN_METRICS.spaceSm)
        .borderRadius(LUMEN_METRICS.radiusMd)
      } else {
        Text('导入素材后可读取基础信息。')
          .fontSize(LUMEN_METRICS.fontSm)
          .fontColor(this.themeTokens().textTertiary)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }

      Column({ space: LUMEN_METRICS.spaceSm }) {
        Text('产品反馈')
          .fontSize(LUMEN_METRICS.fontSm)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.themeTokens().textPrimary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })

        this.feedbackTypeOptions()

        TextInput({ placeholder: '反馈标题', text: this.feedbackTitleText })
          .fontSize(LUMEN_METRICS.fontSm)
          .backgroundColor(this.themeTokens().panelStrong)
          .borderRadius(LUMEN_METRICS.radiusSm)
          .onChange((value: string) => {
            this.feedbackTitleText = value;
          })

        TextInput({ placeholder: '反馈描述', text: this.feedbackDescriptionText })
          .fontSize(LUMEN_METRICS.fontSm)
          .backgroundColor(this.themeTokens().panelStrong)
          .borderRadius(LUMEN_METRICS.radiusSm)
          .onChange((value: string) => {
            this.feedbackDescriptionText = value;
          })

        TextInput({ placeholder: '联系方式（可选）', text: this.feedbackContactText })
          .fontSize(LUMEN_METRICS.fontSm)
          .backgroundColor(this.themeTokens().panelStrong)
          .borderRadius(LUMEN_METRICS.radiusSm)
          .onChange((value: string) => {
            this.feedbackContactText = value;
          })

        this.primaryButton(`提交反馈：${this.feedbackSubmitMessage}`, true, () => {
          void this.submitFeedback();
        })
      }
      .width('100%')
      .padding(LUMEN_METRICS.spaceMd)
      .backgroundColor(this.themeTokens().panelStrong)
      .borderRadius(LUMEN_METRICS.radiusMd)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  // 底部状态栏：状态消息 + 缩放 + 工具 + 图层，固定一行，对标专业编辑器底栏。
  @Builder
  private editorStatusBar() {
    Row({ space: LUMEN_METRICS.spaceMd }) {
      Text(this.editorStatusMessage)
        .fontSize(LUMEN_METRICS.fontSm)
        .fontColor(this.themeTokens().textSecondary)
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      Text(`${Math.round(this.editorSession.viewport.zoom * 100)}%`)
        .fontSize(LUMEN_METRICS.fontSm)
        .fontColor(this.themeTokens().textTertiary)

      Text(this.editorSession.activeTool)
        .fontSize(LUMEN_METRICS.fontSm)
        .fontColor(this.themeTokens().textTertiary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: 72 })

      Text(this.getEditorLayerName(this.editorSession.selectedLayerId))
        .fontSize(LUMEN_METRICS.fontSm)
        .fontColor(this.themeTokens().textTertiary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: 120 })

      Text(`${this.editorSession.document.layers.length} 图层`)
        .fontSize(LUMEN_METRICS.fontSm)
        .fontColor(this.themeTokens().textTertiary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: 72 })
    }
    .width('100%')
    .height(28)
    .padding({ left: LUMEN_METRICS.spaceLg, right: LUMEN_METRICS.spaceLg })
    .backgroundColor(this.themeTokens().statusBar)
    .border({ width: { top: 1 }, color: this.themeTokens().divider })
  }

  @Builder
  private importInfoRow(label: string, value: string) {
    Row({ space: LUMEN_METRICS.spaceSm }) {
      Text(label)
        .width(64)
        .fontSize(LUMEN_METRICS.fontSm)
        .fontColor(this.themeTokens().textTertiary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      Text(value)
        .fontSize(LUMEN_METRICS.fontSm)
        .fontColor(this.themeTokens().textSecondary)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
    }
    .width('100%')
  }
}
