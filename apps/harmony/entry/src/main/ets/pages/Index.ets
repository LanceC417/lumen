import { LUMEN_METRICS, LumenThemeTokens, resolveLumenTheme } from '../constants/LumenTheme';
import { LumenGhostButton, LumenPrimaryButton } from '../components/LumenControls';
import { LumenHomeActionId, LumenHomeJobActionId, LumenHomeShell,
  LumenHomeWorkflowKind } from '../components/LumenHomeComponents';
import { LumenProjectLibraryPage } from '../components/LumenProjectLibraryPage';
import { LumenDeepSpaceInfoDialog, LumenDeleteProjectDialog,
  LumenLeaveProjectDialog } from '../components/LumenProjectDialogs';
import { LumenContextualFailureDialog, LumenServiceStatusDialog } from '../components/LumenStatusDialogs';
import { LumenFeedbackDialog } from '../components/LumenFeedbackDialog';
import { LumenRawDevelopmentDialog } from '../components/LumenRawDevelopmentDialog';
import { LumenNewCanvasDialog } from '../components/LumenNewCanvasDialog';
import { LumenExportDeliveryDialog } from '../components/LumenExportDeliveryDialog';
import {
  LumenAdjustmentControlId,
  LumenEditorAdjustmentPanel,
  LumenEditorAdjustmentValues
} from '../components/LumenEditorAdjustmentPanel';
import {
  LumenLayerMaskAction,
  LumenLayerMaskDialog,
  LumenLayerMaskParameterId
} from '../components/LumenLayerMaskDialog';
import {
  LumenBatchExportDialog,
  LumenBatchExportQueueAction
} from '../components/LumenBatchExportDialog';
import {
  LumenGeneralLayerDialog,
  LumenGeneralLayerDraft
} from '../components/LumenGeneralLayerDialog';
import {
  createLumenEditorExportDraft,
  LumenEditorExportDialog,
  LumenEditorExportDraft
} from '../components/LumenEditorExportDialog';
import { LumenEditorLayersPanel } from '../components/LumenEditorLayersPanel';
import { LumenWorkflowTakeoverPanel } from '../components/LumenWorkflowTakeoverPanel';
import { LumenEditorTopBar } from '../components/LumenEditorTopBar';
import { SettingsPageSection } from './SettingsPageSection';
import { LumenLaunchTransition } from '../components/LumenLaunchTransition';
import { LumenEditorInspectorHeader } from '../components/LumenEditorInspectorHeader';
import { LumenEditorHistoryPanel } from '../components/LumenEditorHistoryPanel';
import {
  LumenCommandActionId,
  LumenEditorCommandPalette
} from '../components/LumenEditorCommandPalette';
import {
  LumenEditorBottomDock,
  LumenEditorDockActionId,
  LumenEditorDockGroup
} from '../components/LumenEditorBottomDock';
import {
  LumenEditorCanvasActions,
  LumenEditorCanvasSurface,
  LumenEditorCanvasSurfaceState
} from '../components/LumenEditorCanvasLayer';
import { LumenEditorFloatingStatus, LumenEditorInspectorRevealButton } from '../components/LumenEditorAmbientChrome';
import { LumenEditorAdjustmentToolsPanel, LumenEditorLocalPanel } from '../components/LumenEditorFoundationPanels';
import { LumenGlobalDialogId } from '../components/LumenGlobalDialogHost';
import {
  LumenSelectionBrushDialog,
  LumenSelectionBrushNumberId
} from '../components/LumenSelectionBrushDialog';
import {
  LumenLocalRepairDialog,
  LumenLocalRepairMode,
  LumenLocalRepairNumberId
} from '../components/LumenLocalRepairDialog';
import {
  LumenSourceFrameBrushDialog,
  LumenSourceFrameBrushNumberId
} from '../components/LumenSourceFrameBrushDialog';
import { LumenTemporalCandidateDialog } from '../components/LumenTemporalCandidateDialog';
import { LumenTimelapseReviewDialog } from '../components/LumenTimelapseReviewDialog';
import {
  LumenAdjustmentPresetDialog,
  LumenLutLibraryDialog,
  LumenParameterSyncCategoryId,
  LumenParameterSyncDialog
} from '../components/LumenEditorLibraryDialogs';
import { OnboardingGuide } from '../components/OnboardingGuide';
import { common } from '@kit.AbilityKit';
import { FeedbackType } from '../contracts/LumenContracts';
import { deviceInfo } from '@kit.BasicServicesKit';
import { EditorLayer, EditorSession } from '../models/EditorSession';
import { ImportedAsset } from '../models/ImportedAsset';
import { CubeLutDescriptor } from '../models/CubeLut';
import { SourceFrameBrushSource } from '../models/SourceFrameBrushContracts';
import { SelectionCombineMode } from '../models/SelectionContracts';
import { BackendService } from '../services/backend/BackendService';
import { AnalyticsController } from '../services/backend/AnalyticsController';
import {
  AnalyticsEventName,
  AnalyticsOutputKind,
  AnalyticsPropertyValue
} from '../services/backend/AnalyticsEventMath';
import { FeatureGateService } from '../services/backend/FeatureGateService';
import {
  FeatureGateDecision,
  RemoteAccessPresentation
} from '../services/backend/RemoteAccessMath';
import { EditorSessionService } from '../services/editor/EditorSessionService';
import { EditorDesktopModifierState } from '../services/editor/EditorKeyboardController';
import {
  LayerAlignment,
  LayerDistribution
} from '../services/editor/LayerLayoutMath';
import { resolveEditorBackAction } from '../services/editor/EditorBackNavigationMath';
import { EditorCanvasFrame, resolveEditorCanvasFrame, resolveEditorDockWidth,
  resolveEditorInspectorWidth,
  resolveResponsiveModalDimension
} from '../services/editor/DesktopInputMath';
import {
  editorBlendModeLabel
} from '../services/editor/EditorCanvasPresentationMath';
import {
  editorToolPreviewPoint
} from '../services/editor/EditorToolViewportMath';
import { FontChoice } from '../models/FontContracts';
import {
  HdrMergeMode,
  PanoramaProjection,
  StackIntent,
  TimelapseBadFramePolicy,
  WorkflowJob
} from '../models/LandscapeWorkflow';
import { TemporalCandidateManifestAction } from '../models/TemporalCandidateContracts';
import { RawOutputFormat } from '../models/RawOutputContracts';
import { CanvasExportFormat } from '../services/render/CanvasExportService';
import { OutputColorProfile } from '../services/render/ColorProfileMath';
import { WorkflowJobService } from '../services/workflow/WorkflowJobService';
import { WorkflowStartPageSection } from './WorkflowStartPageSection';
import { WorkflowRunPageSection } from './WorkflowRunPageSection';
import { WorkflowWorkbenchPageBridge, WorkflowWorkbenchPageController } from './WorkflowWorkbenchPageController';
import { WorkflowManualTakeoverResult } from '../services/workflow/WorkflowManualTakeoverService';
import { LayerDisplayItem, LUMEN_APP_VERSION, MAX_EDITOR_HISTORY_STEPS } from './IndexPageContracts';
import {
  AppShellState,
  BatchExportPageState,
  EditorChromePageState,
  EditorPreviewPageState,
  ExportPageState,
  FeedbackPageState,
  LayerCreationPageState,
  LayerMaskPageState,
  LocalRepairPageState,
  ProjectPageState,
  RawDevelopmentPageState,
  SelectionPageState,
  SourceFrameBrushPageState,
  WorkflowPageState
} from './IndexPageState';
import { EditorPageQuery } from './EditorPageQuery';
import { EditorHistoryPageViewModel } from './EditorHistoryPageViewModel';
import { WorkflowPageViewModel } from './WorkflowPageViewModel';
import {
  SelectionToolBridge,
  SelectionToolController
} from './SelectionToolController';
import {
  LocalRepairToolBridge,
  LocalRepairToolController
} from './LocalRepairToolController';
import {
  SourceFrameBrushBridge,
  SourceFrameBrushController
} from './SourceFrameBrushController';
import {
  BatchExportPageBridge,
  BatchExportPageController
} from './BatchExportPageController';
import {
  CanvasExportPageBridge,
  CanvasExportPageController
} from './CanvasExportPageController';
import {
  ProjectPageBridge,
  ProjectPageController
} from './ProjectPageController';
import {
  EditorLayerPageBridge,
  EditorLayerPageController
} from './EditorLayerPageController';
import {
  WorkflowJobPageBridge,
  WorkflowJobPageController
} from './WorkflowJobPageController';
import {
  EditorLibraryPageBridge,
  EditorLibraryPageController
} from './EditorLibraryPageController';
import {
  RawDevelopmentPageBridge,
  RawDevelopmentPageController
} from './RawDevelopmentPageController';
import {
  ImportPageBridge,
  ImportPageController
} from './ImportPageController';
import {
  LayerMaskPageBridge,
  LayerMaskPageController
} from './LayerMaskPageController';
import {
  FeedbackPageBridge,
  FeedbackPageController
} from './FeedbackPageController';
import {
  WorkflowReviewResultBridge,
  WorkflowReviewResultController
} from './WorkflowReviewResultController';
import {
  EditorAdjustmentPageBridge,
  EditorAdjustmentPageController
} from './EditorAdjustmentPageController';
import { EditorColorMigrationPageBridge } from './EditorColorMigrationPageController';
import { EditorColorMigrationPageSection } from './EditorColorMigrationPageSection';
import {
  WorkflowTakeoverPageBridge,
  WorkflowTakeoverPageController
} from './WorkflowTakeoverPageController';
import {
  WorkflowStartPageBridge,
  WorkflowStartPageController
} from './WorkflowStartPageController';
import {
  LayerCreationPageBridge,
  LayerCreationPageController
} from './LayerCreationPageController';
import {
  EditorCanvasInteractionBridge,
  EditorCanvasInteractionController
} from './EditorCanvasInteractionController';
import {
  EditorDocumentPageBridge,
  EditorDocumentPageController
} from './EditorDocumentPageController';
import {
  ExternalEntryPageBridge,
  ExternalEntryPageController
} from './ExternalEntryPageController';
import {
  EditorProjectLifecycleBridge,
  EditorProjectLifecycleController
} from './EditorProjectLifecycleController';
import { TextFontPageController } from './TextFontPageController';
import {
  WorkflowHomePageBridge,
  WorkflowHomePageController
} from './WorkflowHomePageController';
import { EditorCanvasPageViewModel } from './EditorCanvasPageViewModel';
import {
  AppShellPageController,
  ContextualFailureDraft
} from './AppShellPageController';
import {
  EditorCommandPageBridge,
  EditorCommandPageController
} from './EditorCommandPageController';
import { EditorLayerPageViewModel } from './EditorLayerPageViewModel';
import { AppDialogPageViewModel } from './AppDialogPageViewModel';
import {
  HomePageBridge,
  HomePageController
} from './HomePageController';
@Entry
@Component
struct Index {
  @StorageLink('lumenIsDarkMode') private isDarkMode: boolean = true;
  @State private currentView: string = 'home';
  @State private editorSession: EditorSession = EditorSessionService.createBlankSession();
  @State private shellState: AppShellState = new AppShellState();
  @State private feedbackState: FeedbackPageState = new FeedbackPageState();
  @State private exportState: ExportPageState = new ExportPageState();
  @State private workflowState: WorkflowPageState = new WorkflowPageState();
  @State private rawState: RawDevelopmentPageState = new RawDevelopmentPageState();
  @State private layerCreationState: LayerCreationPageState = new LayerCreationPageState();
  @State private projectState: ProjectPageState = new ProjectPageState();
  @State private chromeState: EditorChromePageState = new EditorChromePageState();
  @State private selectionState: SelectionPageState = new SelectionPageState();
  @State private maskState: LayerMaskPageState = new LayerMaskPageState();
  @State private repairState: LocalRepairPageState = new LocalRepairPageState();
  @State private sourceFrameState: SourceFrameBrushPageState = new SourceFrameBrushPageState();
  @State private batchState: BatchExportPageState = new BatchExportPageState();
  @State private previewState: EditorPreviewPageState = new EditorPreviewPageState();
  private selectionToolController: SelectionToolController = new SelectionToolController();
  private localRepairToolController: LocalRepairToolController = new LocalRepairToolController();
  private sourceFrameBrushController: SourceFrameBrushController = new SourceFrameBrushController();
  private batchExportPageController: BatchExportPageController = new BatchExportPageController();
  private canvasExportPageController: CanvasExportPageController = new CanvasExportPageController();
  private projectPageController: ProjectPageController = new ProjectPageController();
  private editorLayerPageController: EditorLayerPageController = new EditorLayerPageController();
  private workflowJobPageController: WorkflowJobPageController = new WorkflowJobPageController();
  private editorLibraryPageController: EditorLibraryPageController = new EditorLibraryPageController();
  private rawDevelopmentPageController: RawDevelopmentPageController = new RawDevelopmentPageController();
  private importPageController: ImportPageController = new ImportPageController();
  private layerMaskPageController: LayerMaskPageController = new LayerMaskPageController();
  private feedbackPageController: FeedbackPageController = new FeedbackPageController();
  private workflowReviewResultController: WorkflowReviewResultController = new WorkflowReviewResultController();
  private editorAdjustmentPageController: EditorAdjustmentPageController = new EditorAdjustmentPageController();
  private workflowTakeoverPageController: WorkflowTakeoverPageController = new WorkflowTakeoverPageController();
  private workflowStartPageController: WorkflowStartPageController = new WorkflowStartPageController();
  private layerCreationPageController: LayerCreationPageController = new LayerCreationPageController();
  private editorCanvasInteractionController: EditorCanvasInteractionController =
    new EditorCanvasInteractionController();
  private editorDocumentPageController: EditorDocumentPageController = new EditorDocumentPageController();
  private externalEntryPageController: ExternalEntryPageController = new ExternalEntryPageController();
  private editorProjectLifecycleController: EditorProjectLifecycleController =
    new EditorProjectLifecycleController();
  private textFontPageController: TextFontPageController = new TextFontPageController();
  private workflowHomePageController: WorkflowHomePageController = new WorkflowHomePageController();
  private appShellPageController: AppShellPageController = new AppShellPageController();
  private editorCommandPageController: EditorCommandPageController = new EditorCommandPageController();
  private homePageController: HomePageController = new HomePageController();
  private cropDraftBase: EditorSession | undefined = undefined;

  /** ViewModel 不持有页面生命周期，每次仅绑定当前可观察工作流状态。 */
  private workflowViewModel(): WorkflowPageViewModel {
    return new WorkflowPageViewModel(this.workflowState);
  }

  /** 选区工具通过显式桥接访问页面，会话写入仍统一经过 updateEditorSession。 */
  private selectionToolBridge(): SelectionToolBridge {
    return {
      state: this.selectionState,
      chrome: this.chromeState,
      getContext: (): common.Context | undefined => this.getUIContext().getHostContext(),
      getSession: (): EditorSession => this.editorSession,
      updateSession: (session: EditorSession, recordHistory?: boolean): void => {
        this.updateEditorSession(session, recordHistory === undefined ? true : recordHistory);
      },
      requestPreview: (delay?: number): void => {
        this.requestSelectedAdjustmentPreview(delay === undefined ? 0 : delay);
      }
    };
  }

  /** 局部修复只通过统一会话写入口落盘，控制器自行管理笔触和取消令牌。 */
  private localRepairToolBridge(): LocalRepairToolBridge {
    return {
      state: this.repairState,
      chrome: this.chromeState,
      getContext: (): common.Context | undefined => this.getUIContext().getHostContext(),
      getSession: (): EditorSession => this.editorSession,
      updateSession: (session: EditorSession, recordHistory?: boolean): void => {
        this.updateEditorSession(session, recordHistory === undefined ? true : recordHistory);
      },
      removePreview: (layerId: string): void => this.removeAdjustmentPreview(layerId),
      requestPreview: (delay?: number): void => {
        this.requestSelectedAdjustmentPreview(delay === undefined ? 0 : delay);
      }
    };
  }

  /** 来源帧画笔的暂存文件生命周期由控制器集中管理，页面只提供工作流接管入口。 */
  private sourceFrameBrushBridge(): SourceFrameBrushBridge {
    return {
      state: this.sourceFrameState,
      chrome: this.chromeState,
      getContext: (): common.Context | undefined => this.getUIContext().getHostContext(),
      getSession: (): EditorSession => this.editorSession,
      updateSession: (session: EditorSession, recordHistory?: boolean): void => {
        this.updateEditorSession(session, recordHistory === undefined ? true : recordHistory);
      },
      removePreview: (layerId: string): void => this.removeAdjustmentPreview(layerId),
      requestPreview: (delay?: number): void => {
        this.requestSelectedAdjustmentPreview(delay === undefined ? 0 : delay);
      },
      prepareTakeover: (): Promise<WorkflowManualTakeoverResult | undefined> =>
        this.workflowTakeoverPageController.prepare(this.workflowTakeoverPageBridge())
    };
  }

  /** 批量导出控制器通过回调复用当前项目保存、权限门禁和反馈入口。 */
  private batchExportPageBridge(): BatchExportPageBridge {
    return {
      state: this.batchState,
      exportState: this.exportState,
      projectState: this.projectState,
      getContext: (): common.Context | undefined => this.getUIContext().getHostContext(),
      getSession: (): EditorSession => this.editorSession,
      gate: (): boolean => this.presentGateDecision(
        FeatureGateService.batchExport(this.shellState.remoteAccessState)
      ),
      refreshProjects: (): void => this.projectPageController.refresh(this.projectPageBridge()),
      saveCurrentProject: (): Promise<void> => this.projectPageController.save(this.projectPageBridge(), true),
      reportIssue: (title: string, description: string): void =>
        this.feedbackPageController.openIssue(this.feedbackState, title, description, 'importExport')
    };
  }

  /** 单张导出复用页面现有权限、反馈和分析入口，编码流程由控制器闭环。 */
  private canvasExportPageBridge(): CanvasExportPageBridge {
    return {
      state: this.exportState,
      chrome: this.chromeState,
      getContext: (): common.Context | undefined => this.getUIContext().getHostContext(),
      getSession: (): EditorSession => this.editorSession,
      // S0 的单张 JPEG/PNG 导出是产品闭环，不接付费门禁。
      gate: (_format: CanvasExportFormat, _width: number, _height: number): boolean => true,
      openFailure: (title: string, description: string): void =>
        this.openContextualFailure(title, description, 'importExport'),
      track: (name: AnalyticsEventName, properties: Record<string, AnalyticsPropertyValue>): void =>
        this.trackAnalytics(name, properties)
    };
  }

  /** 项目正文和撤销历史必须一起发布，所有页面回调在此集中桥接。 */
  private projectPageBridge(): ProjectPageBridge {
    return {
      state: this.projectState,
      shell: this.shellState,
      chrome: this.chromeState,
      getContext: (): common.Context | undefined => this.getUIContext().getHostContext(),
      getSession: (): EditorSession => this.editorSession,
      historySnapshots: (): EditorSession[] => this.editorDocumentPageController.historySnapshots(),
      historyCursor: (): number => this.editorDocumentPageController.historyCursor(),
      updateSession: (session: EditorSession, recordHistory?: boolean): void =>
        this.updateEditorSession(session, recordHistory === undefined ? true : recordHistory),
      replaceCurrentHistory: (session: EditorSession): void =>
        this.editorDocumentPageController.replaceCurrentHistory(session),
      replaceHistory: (snapshots: EditorSession[], cursor: number, session: EditorSession): void =>
        this.editorDocumentPageController.replaceHistory(snapshots, cursor, session),
      updateHistoryState: (): void => this.updateHistoryState(),
      resetHistory: (session: EditorSession): void => this.resetHistory(session),
      syncSelectedLayerDraft: (session: EditorSession): void => this.syncSelectedLayerDraft(session),
      refreshWorkflowJobs: (): void => this.workflowJobPageController.refresh(this.workflowJobPageBridge()),
      requestPreview: (delay?: number): void =>
        this.requestSelectedAdjustmentPreview(delay === undefined ? 0 : delay),
      openFailure: (title: string, description: string, crash?: boolean): void =>
        this.openContextualFailure(title, description, crash === true ? 'crash' : 'bug')
    };
  }

  /** 图层树的所有入口共享同一组锁定、权益和会话发布规则。 */
  private editorLayerPageBridge(): EditorLayerPageBridge {
    return {
      state: this.projectState,
      chrome: this.chromeState,
      getSession: (): EditorSession => this.editorSession,
      updateSession: (session: EditorSession, recordHistory?: boolean): void =>
        this.updateEditorSession(session, recordHistory === undefined ? true : recordHistory),
      syncDraft: (session: EditorSession): void => this.syncSelectedLayerDraft(session),
      gateAddLayer: (): boolean => true,
      gateAdvancedAdjustment: (): boolean => true,
      selectPanel: (panel: string): void => this.selectEditorPanel(panel),
      displayItems: (): LayerDisplayItem[] => this.editorLayerDisplayItems(),
      removePreview: (layerId: string): void => this.removeAdjustmentPreview(layerId)
    };
  }

  /** 调整控件只向控制器提交命令，页面不再直接编排参数写入和几何校正。 */
  private editorAdjustmentPageBridge(): EditorAdjustmentPageBridge {
    return {
      chrome: this.chromeState,
      getSession: (): EditorSession => this.editorSession,
      updateSession: (session: EditorSession, recordHistory?: boolean): void =>
        this.updateEditorSession(session, recordHistory === undefined ? true : recordHistory),
      pushHistory: (): void => this.pushHistory(this.editorSession),
      gateAdvancedAdjustment: (): boolean => true,
      setLutStrength: (value: number): void =>
        this.editorLibraryPageController.setLutStrength(this.editorLibraryPageBridge(), value),
      requestFinalPreview: (delay?: number): void =>
        this.requestSelectedAdjustmentPreview(delay === undefined ? 120 : delay),
      requestInteractivePreview: (): void => this.requestInteractiveAdjustmentPreview(),
      requestInteractiveGeometryPreview: (): void => this.requestInteractiveGeometryPreview(),
      requestInteractiveDraftPreview: (session: EditorSession, controlId: string, baseValue: number, value: number,
        begin: boolean): void => this.editorDocumentPageController.previewInteractiveAdjustment(this.editorDocumentPageBridge(), controlId, baseValue, value, begin, session),
      resetNeutralPreview: (layerId: string, session: EditorSession): void => this.editorDocumentPageController.resetNeutralAdjustmentPreview(this.editorDocumentPageBridge(), layerId, session),
      resetSectionPreview: (layerId: string, session: EditorSession): boolean => this.editorDocumentPageController.resetAdjustmentSectionPreview(this.editorDocumentPageBridge(), layerId, session),
      selectedNeedsRasterPreview: (): boolean => EditorCanvasPageViewModel.selectedNeedsRasterPreview(this.editorSession)
    };
  }

  private editorColorMigrationPageBridge(): EditorColorMigrationPageBridge { return {
      chrome: this.chromeState, getSession: (): EditorSession => this.editorSession,
      updateSession: (session: EditorSession, recordHistory?: boolean): void =>
        this.updateEditorSession(session, recordHistory === undefined ? true : recordHistory),
      syncDraft: (session: EditorSession): void => this.syncSelectedLayerDraft(session), requestPreview: (): void => this.requestCanvasCompositePreview(this.editorSession, 0, true),
      saveProject: (): Promise<void> => this.projectPageController.save(this.projectPageBridge(), true)
    }; }
  /** 工作流手动接管只通过显式桥接调用遮罩与修复工具，避免控制器形成循环依赖。 */
  private workflowTakeoverPageBridge(): WorkflowTakeoverPageBridge {
    return {
      state: this.workflowState,
      chrome: this.chromeState,
      getContext: (): common.Context | undefined => this.getUIContext().getHostContext(),
      getSession: (): EditorSession => this.editorSession,
      pixelOperationBusy: (): boolean => this.maskState.layerMaskBusy || this.repairState.localRepairBusy,
      updateSession: (session: EditorSession, recordHistory?: boolean): void =>
        this.updateEditorSession(session, recordHistory === undefined ? true : recordHistory),
      syncDraft: (session: EditorSession): void => this.syncSelectedLayerDraft(session),
      selectInspector: (): void => this.selectEditorPanel('检查器'),
      openMask: (): Promise<void> => this.layerMaskPageController.open(this.layerMaskPageBridge()),
      openRepair: (mode: string): Promise<void> =>
        this.localRepairToolController.open(this.localRepairToolBridge(), mode)
    };
  }

  /** 工作流启动事务通过回调复用项目与任务控制器，不跨层直接持有页面实例。 */
  private workflowStartPageBridge(): WorkflowStartPageBridge {
    return {
      state: this.workflowState,
      project: this.projectState,
      chrome: this.chromeState,
      getContext: (): common.Context | undefined => this.getUIContext().getHostContext(),
      getSession: (): EditorSession => this.editorSession,
      getCurrentView: (): string => this.currentView,
      getExternalReceiptId: (): string => this.externalEntryPageController.workflowReceipt(),
      getExternalInboxUris: (): string[] => this.externalEntryPageController.workflowUris(),
      clearExternalReceipt: (): void => this.externalEntryPageController.clearWorkflowReceipt(),
      gateWorkflow: (): boolean => this.presentGateDecision(
        FeatureGateService.landscapeWorkflow(this.shellState.remoteAccessState)
      ),
      importRaw: (): Promise<void> => this.importPageController.raw(this.importPageBridge()),
      updateSession: (session: EditorSession, recordHistory?: boolean): void =>
        this.updateEditorSession(session, recordHistory === undefined ? true : recordHistory),
      resetHistory: (session: EditorSession): void => this.resetHistory(session),
      saveProjectSilently: (): Promise<void> => this.projectPageController.save(this.projectPageBridge(), true),
      refreshProjects: (): void => this.projectPageController.refresh(this.projectPageBridge()),
      refreshJobs: (): void => this.workflowJobPageController.refresh(this.workflowJobPageBridge()),
      executeJob: (jobId: string): Promise<void> =>
        this.workflowJobPageController.execute(this.workflowJobPageBridge(), jobId)
    };
  }

  /** 字体枚举依赖 UIContext，栅格图层事务则全部委派给创建控制器。 */
  private layerCreationPageBridge(): LayerCreationPageBridge {
    return {
      state: this.layerCreationState,
      chrome: this.chromeState,
      getContext: (): common.Context | undefined => this.getUIContext().getHostContext(),
      getSession: (): EditorSession => this.editorSession,
      gateAddLayer: (): boolean => true,
      updateSession: (session: EditorSession, recordHistory?: boolean): void =>
        this.updateEditorSession(session, recordHistory === undefined ? true : recordHistory),
      syncDraft: (session: EditorSession): void => this.syncSelectedLayerDraft(session),
      collectFontChoices: (draft: LumenGeneralLayerDraft): FontChoice[] =>
        this.textFontPageController.collect(this.getUIContext(), draft),
      registerFont: (family: string, uri: string): void => {
        try {
          this.getUIContext().getFont().registerFont({ familyName: family, familySrc: uri });
        } catch (_error) {
          // 文字栅格服务会再次验证字体；UI 注册失败不影响项目文档和导出。
        }
      }
    };
  }

  /** 画布控制器只接收会话发布入口和当前可观察状态，不直接依赖页面组件。 */
  private editorCanvasInteractionBridge(): EditorCanvasInteractionBridge {
    return {
      chrome: this.chromeState,
      getSession: (): EditorSession => this.editorSession,
      updateSession: (session: EditorSession, recordHistory?: boolean): void =>
        this.updateEditorSession(session, recordHistory === undefined ? true : recordHistory),
      syncDraft: (session: EditorSession): void => this.syncSelectedLayerDraft(session),
      pushHistory: (session: EditorSession): void => this.pushHistory(session),
      fitScale: (): number => this.editorCanvasFrame().fitScale,
      shortcutBlocked: (): boolean => this.editorShortcutBlocked(),
      isLayerSelected: (layerId: string): boolean =>
        this.editorLayerPageController.isSelected(this.editorLayerPageBridge(), layerId)
    };
  }

  /** 键盘和 Pad Dock 只通过语义动作桥接现有领域控制器。 */
  private editorCommandPageBridge(): EditorCommandPageBridge {
    return {
      currentView: (): string => this.currentView,
      shortcutBlocked: (): boolean => this.editorShortcutBlocked(),
      chromeVisible: (): boolean => this.chromeState.editorChromeVisible,
      modifiers: (): EditorDesktopModifierState => this.editorCanvasInteractionController.modifiers(),
      setModifiers: (value: EditorDesktopModifierState): void =>
        this.editorCanvasInteractionController.setModifiers(value),
      setSpacePressed: (pressed: boolean): void => this.editorCanvasInteractionController.setSpacePressed(pressed),
      setStatus: (message: string): void => { this.chromeState.editorStatusMessage = message; },
      toggleCommandPalette: (): void => {
        this.shellState.showCommandPalette = !this.shellState.showCommandPalette;
      },
      save: (): void => this.saveEditorDocument(),
      importFile: (): void => { void this.importPageController.file(this.importPageBridge()); },
      importClipboard: (): void => { void this.importPageController.clipboard(this.importPageBridge()); },
      openExport: (): void => this.openEditorExport(),
      undo: (): void => this.undo(),
      redo: (): void => this.redo(),
      duplicateLayer: (): void => this.editorLayerPageController.duplicate(
        this.editorLayerPageBridge(), this.editorSession.selectedLayerId
      ),
      resetCanvas: (): void => this.editorCanvasInteractionController.reset(this.editorCanvasInteractionBridge()),
      zoom: (delta: number): void => this.editorCanvasInteractionController.zoom(
        this.editorCanvasInteractionBridge(), delta
      ),
      toggleChrome: (): void => {
        this.chromeState.editorChromeVisible = !this.chromeState.editorChromeVisible;
      },
      toggleInspector: (): void => {
        this.chromeState.editorInspectorVisible = !this.chromeState.editorInspectorVisible;
        this.chromeState.editorStatusMessage = this.chromeState.editorInspectorVisible
          ? '已显示检查器' : '已隐藏检查器';
      },
      hideChrome: (): void => { this.chromeState.editorChromeVisible = false; },
      moveLayer: (deltaX: number, deltaY: number): void => this.moveSelectedLayerFromKeyboard(deltaX, deltaY),
      deleteLayer: (): void => this.editorLayerPageController.delete(
        this.editorLayerPageBridge(), this.editorSession.selectedLayerId
      ),
      selectWorkflow: (kind: LumenHomeWorkflowKind): void =>
        this.workflowStartPageController.select(this.workflowStartPageBridge(), kind),
      activateAdjustment: (section: string): void => this.activateEditorAdjustmentSection(section),
      openLut: (): void => this.editorLibraryPageController.openLutLibrary(this.editorLibraryPageBridge()),
      openParameterSync: (): void =>
        this.editorLibraryPageController.openParameterSync(this.editorLibraryPageBridge()),
      openRawDevelopment: (): void => this.rawDevelopmentPageController.open(this.rawDevelopmentPageBridge()),
      openSelectionBrush: (): void => {
        void this.selectionToolController.openSelectionBrushEditor(this.selectionToolBridge(), 'rectangle');
      },
      openHeal: (): void => { void this.localRepairToolController.open(this.localRepairToolBridge(), 'heal'); },
      openClone: (): void => { void this.localRepairToolController.open(this.localRepairToolBridge(), 'clone'); },
      openMask: (): void => { void this.layerMaskPageController.open(this.layerMaskPageBridge()); },
      maskAction: (action: LumenLayerMaskAction): void =>
        this.layerMaskPageController.dockAction(this.layerMaskPageBridge(), action),
      rotateLayer: (delta: number): void => this.rotateSelectedLayerBy(delta),
      createBlankLayer: (): void => {
        void this.layerCreationPageController.createBlank(this.layerCreationPageBridge());
      },
      openTextLayer: (): void => this.layerCreationPageController.openText(this.layerCreationPageBridge(), false),
      openShapeLayer: (): void => this.layerCreationPageController.openShape(this.layerCreationPageBridge(), false),
      alignLayers: (alignment: LayerAlignment, label: string): void =>
        this.editorLayerPageController.align(this.editorLayerPageBridge(), alignment, label),
      distributeLayers: (direction: LayerDistribution, label: string): void =>
        this.editorLayerPageController.distribute(this.editorLayerPageBridge(), direction, label),
      openBatchExport: (): void => this.batchExportPageController.open(this.batchExportPageBridge())
    };
  }

  /** 文档控制器集中管理历史、自动保存、自由流转发布和预览任务。 */
  private editorDocumentPageBridge(): EditorDocumentPageBridge {
    return {
      chrome: this.chromeState,
      preview: this.previewState,
      getSession: (): EditorSession => this.editorSession,
      setSession: (session: EditorSession): void => { this.editorSession = session; },
      getContext: (): common.Context | undefined => this.getUIContext().getHostContext(),
      getDeviceType: (): 'pc' | 'pad' | 'unknown' => this.getUiDeviceType(),
      autoSaveSuppressed: (): boolean => this.cropDraftBase !== undefined,
      saveSilently: (): Promise<void> => this.projectPageController.save(this.projectPageBridge(), true)
    };
  }

  /** 系统分享和自由流转只通过持久回执进入现有导入、项目恢复链路。 */
  private externalEntryPageBridge(): ExternalEntryPageBridge {
    return {
      project: this.projectState,
      workflow: this.workflowState,
      chrome: this.chromeState,
      getContext: (): common.Context | undefined => this.getUIContext().getHostContext(),
      restoreProject: (projectId: string): boolean =>
        this.projectPageController.restore(this.projectPageBridge(), projectId),
      enterEditor: (): void => { this.currentView = 'editor'; },
      publishAsset: (asset: ImportedAsset, message: string): Promise<void> =>
        this.importPageController.publishResult(this.importPageBridge(), asset, message, 'external')
    };
  }

  /** 项目路由控制器复用现有项目仓储、RAW 代理和统一会话发布入口。 */
  private editorProjectLifecycleBridge(): EditorProjectLifecycleBridge {
    return {
      shell: this.shellState,
      project: this.projectState,
      chrome: this.chromeState, getSession: (): EditorSession => this.editorSession,
      getContext: (): common.Context | undefined => this.getUIContext().getHostContext(), getView: (): string => this.currentView,
      setView: (view: string): void => { this.currentView = view; },
      // S0 的打开照片/创建项目是核心路径，不接付费门禁。
      gateCreateProject: (): boolean => true,
      gateAddLayer: (): boolean => true,
      updateSession: (session: EditorSession, recordHistory?: boolean): void =>
        this.updateEditorSession(session, recordHistory === undefined ? true : recordHistory),
      resetHistory: (session: EditorSession): void => this.resetHistory(session),
      syncDraft: (session: EditorSession): void => this.syncSelectedLayerDraft(session),
      refreshProjects: (silent?: boolean): void =>
        this.projectPageController.refresh(this.projectPageBridge(), silent === true),
      repairRawCovers: (): Promise<void> =>
        this.projectPageController.repairMissingRawCovers(this.projectPageBridge()),
      restoreProject: (projectId: string, preferredLayerId?: string): boolean =>
        this.projectPageController.restore(this.projectPageBridge(), projectId, preferredLayerId),
      saveProject: (silent?: boolean): Promise<void> =>
        this.projectPageController.save(this.projectPageBridge(), silent === true),
      prepareRawDisplay: (sourceUri: string, fileName: string): Promise<void> =>
        this.rawDevelopmentPageController.prepareEditorDisplay(
          this.rawDevelopmentPageBridge(), sourceUri, fileName
        ),
      trackProjectCreate: (source: string, width: number, height: number): void => {
        const properties: Record<string, AnalyticsPropertyValue> = {};
        properties['source'] = source;
        properties['width'] = width;
        properties['height'] = height;
        this.trackAnalytics('project_create', properties);
      }
    };
  }

  /** 工作流控制器通过桥接统一访问项目历史、权益门禁与分析事件。 */
  private workflowJobPageBridge(): WorkflowJobPageBridge {
    return {
      state: this.workflowState,
      projectState: this.projectState,
      shell: this.shellState,
      getContext: (): common.Context | undefined => this.getUIContext().getHostContext(),
      getSession: (): EditorSession => this.editorSession,
      gateWorkflow: (): boolean => this.presentGateDecision(
        FeatureGateService.landscapeWorkflow(this.shellState.remoteAccessState)
      ),
      openWorkbench: (job: WorkflowJob): void => WorkflowWorkbenchPageController.open(
        this.getUIContext().getHostContext(), this.workflowState, job),
      saveCurrentProject: (): Promise<void> => this.projectPageController.save(this.projectPageBridge(), true),
      refreshProjects: (): void => this.projectPageController.refresh(this.projectPageBridge()),
      updateSession: (session: EditorSession, recordHistory?: boolean): void =>
        this.updateEditorSession(session, recordHistory === undefined ? true : recordHistory),
      latestHistory: (): EditorSession | undefined => this.editorDocumentPageController.latestHistory(),
      historySnapshots: (): EditorSession[] => this.editorDocumentPageController.historySnapshots(),
      historyCursor: (): number => this.editorDocumentPageController.historyCursor(),
      pushHistory: (session: EditorSession): void => this.pushHistory(session),
      replaceHistory: (snapshots: EditorSession[], cursor: number, session: EditorSession): void =>
        this.editorDocumentPageController.replaceHistory(snapshots, cursor, session),
      updateHistoryState: (): void => this.updateHistoryState(),
      syncSelectedLayerDraft: (session: EditorSession): void => this.syncSelectedLayerDraft(session),
      documentSignature: (session: EditorSession): string =>
        this.editorDocumentPageController.documentSignature(session),
      workflowTitle: (job: WorkflowJob): string => this.workflowHomePageController.title(job),
      track: (name: AnalyticsEventName, properties: Record<string, AnalyticsPropertyValue>): void =>
        this.trackAnalytics(name, properties),
      trackImageDeliveryFailure: (job: WorkflowJob, error: Error): void =>
        this.trackDeliveryFailure(job, 'image', error)
    };
  }

  /** 首页任务只负责展示与交付，执行状态机仍由 WorkflowJobPageController 维护。 */
  private workflowHomePageBridge(): WorkflowHomePageBridge {
    return {
      state: this.workflowState,
      getContext: (): common.Context | undefined => this.getUIContext().getHostContext(),
      openWorkbench: (job: WorkflowJob): void => WorkflowWorkbenchPageController.open(
        this.getUIContext().getHostContext(), this.workflowState, job),
      openProject: (projectId: string, preferredLayerId?: string): boolean => this.editorProjectLifecycleController.openProject(
        this.editorProjectLifecycleBridge(), projectId, preferredLayerId),
      openTemporal: (job: WorkflowJob): void =>
        this.workflowReviewResultController.openTemporal(this.workflowReviewResultBridge(), job),
      openTimelapse: (job: WorkflowJob): void =>
        this.workflowReviewResultController.openTimelapse(this.workflowReviewResultBridge(), job),
      hasTemporalManifest: (job: WorkflowJob): boolean =>
        this.workflowReviewResultController.hasTemporalManifest(job),
      hasTimelapseManifest: (job: WorkflowJob): boolean =>
        this.workflowReviewResultController.hasTimelapseManifest(job),
      temporalKind: (job: WorkflowJob): string =>
        this.workflowReviewResultController.temporalKind(this.workflowReviewResultBridge(), job),
      rerun: (job: WorkflowJob): Promise<void> =>
        this.workflowJobPageController.rerun(this.workflowJobPageBridge(), job),
      resume: (jobId: string): Promise<void> =>
        this.workflowJobPageController.resume(this.workflowJobPageBridge(), jobId),
      pause: (jobId: string): void => this.workflowJobPageController.pause(this.workflowJobPageBridge(), jobId),
      cancel: (jobId: string): void => this.workflowJobPageController.cancel(this.workflowJobPageBridge(), jobId),
      retryDelivery: (job: WorkflowJob): Promise<void> =>
        this.workflowJobPageController.retryDelivery(this.workflowJobPageBridge(), job),
      editRecipe: (job: WorkflowJob): void =>
        this.workflowStartPageController.editRecipe(this.workflowStartPageBridge(), job),
      reportFailure: (title: string, description: string): void =>
        this.feedbackPageController.openIssue(this.feedbackState, title, description),
      trackDeliveryFailure: (job: WorkflowJob, kind: AnalyticsOutputKind, error: Error): void =>
        this.trackDeliveryFailure(job, kind, error),
      trackDeliveryFailureCode: (job: WorkflowJob, kind: AnalyticsOutputKind, code?: string): void =>
        this.trackDeliveryFailureCode(job, kind, code)
    };
  }

  /** 首页只接收项目投影与语义动作，文件选择和项目仓储仍由各自控制器负责。 */
  private homePageBridge(): HomePageBridge {
    return {
      projects: () => this.projectState.projectSummaries,
      formatProjectDate: (updatedAt: string): string => this.projectPageController.formatDate(updatedAt),
      duplicateProject: (projectId: string): void =>
        this.projectPageController.duplicate(this.projectPageBridge(), projectId),
      renameProject: (projectId: string, name: string): void => this.projectPageController.rename(
        this.projectPageBridge(), projectId, name),
      requestDeleteProject: (projectId: string): void => { this.projectState.pendingDeleteProjectId = projectId; },
      openRecent: (): void => this.editorProjectLifecycleController.openRecent(this.editorProjectLifecycleBridge()),
      openProjects: (): void => this.editorProjectLifecycleController.openProjects(this.editorProjectLifecycleBridge()),
      importFile: (): void => { void this.importPageController.file(this.importPageBridge()); },
      importGallery: (): void => { void this.importPageController.photo(this.importPageBridge()); },
      importRaw: (): void => { void this.importPageController.raw(this.importPageBridge()); },
      importClipboard: (): void => { void this.importPageController.clipboard(this.importPageBridge()); },
      importClipboardAuthorized: (): void => {
        void this.importPageController.clipboard(this.importPageBridge(), true);
      },
      openNewCanvas: (): void =>
        this.editorProjectLifecycleController.openNewCanvas(this.editorProjectLifecycleBridge()),
      openBatchExport: (): void => this.batchExportPageController.open(this.batchExportPageBridge()),
      openServiceStatus: (): void => {
        this.shellState.remoteAccessGateMessage = '';
        this.shellState.showServiceStatusDialog = true;
      },
      openFeedback: (): void => { this.feedbackState.showFeedbackDialog = true; }
    };
  }

  /** 预设、LUT 与参数同步均通过独立控制器访问本地仓储。 */
  private editorLibraryPageBridge(): EditorLibraryPageBridge {
    return {
      state: this.chromeState,
      getContext: (): common.Context | undefined => this.getUIContext().getHostContext(),
      getSession: (): EditorSession => this.editorSession,
      gateAdvancedAdjustment: (): boolean => true,
      updateSession: (session: EditorSession, recordHistory?: boolean): void =>
        this.updateEditorSession(session, recordHistory === undefined ? true : recordHistory),
      requestPreview: (delay?: number): void =>
        this.requestSelectedAdjustmentPreview(delay === undefined ? 0 : delay),
      removePreview: (layerId: string): void => this.removeAdjustmentPreview(layerId)
    };
  }

  /** RAW 导入代理、预览和显影共享一个页面控制器，防止跨任务发布旧结果。 */
  private rawDevelopmentPageBridge(): RawDevelopmentPageBridge {
    return {
      state: this.rawState,
      projectState: this.projectState,
      chrome: this.chromeState,
      getContext: (): common.Context | undefined => this.getUIContext().getHostContext(),
      getSession: (): EditorSession => this.editorSession,
      gateWorkflow: (): boolean => true,
      updateSession: (session: EditorSession, recordHistory?: boolean): void =>
        this.updateEditorSession(session, recordHistory === undefined ? true : recordHistory),
      syncSelectedLayerDraft: (session: EditorSession): void => this.syncSelectedLayerDraft(session),
      saveProject: (): Promise<void> => this.projectPageController.save(this.projectPageBridge(), true),
      openFailure: (title: string, description: string): void =>
        this.openContextualFailure(title, description, 'rawCompatibility', '提交 RAW 兼容反馈'),
      trackRawFailure: (stage: string, error: Error): void => {
        const properties: Record<string, AnalyticsPropertyValue> = {};
        properties['stage'] = stage;
        properties['failureCategory'] = AnalyticsController.failureCategory(error);
        properties['format'] = 'raw';
        this.trackAnalytics('raw_import_failed', properties);
      }
    };
  }

  /** 四类导入入口共享同一 busy、权益、RAW 代理和项目发布规则。 */
  private importPageBridge(): ImportPageBridge {
    return {
      state: this.projectState,
      chrome: this.chromeState,
      getContext: (): common.Context | undefined => this.getUIContext().getHostContext(),
      getCurrentView: (): string => this.currentView,
      setCurrentView: (view: string): void => { this.currentView = view; },
      getSession: (): EditorSession => this.editorSession,
      canImport: (): boolean =>
        this.editorProjectLifecycleController.canImport(this.editorProjectLifecycleBridge()),
      prepareRawAsset: (asset: ImportedAsset): Promise<ImportedAsset> =>
        this.rawDevelopmentPageController.prepareImportedAsset(this.rawDevelopmentPageBridge(), asset),
      createProjectFromAsset: (asset: ImportedAsset): void =>
        this.editorProjectLifecycleController.createFromAsset(this.editorProjectLifecycleBridge(), asset),
      appendAsset: (asset: ImportedAsset): void =>
        this.editorProjectLifecycleController.appendAsset(this.editorProjectLifecycleBridge(), asset),
      saveProject: (): Promise<void> => this.projectPageController.save(this.projectPageBridge(), true),
      applyPendingExternalImport: (): void => {
        this.externalEntryPageController.applyExternalImport(this.externalEntryPageBridge());
      },
      openRawFailure: (title: string, description: string): void =>
        this.openContextualFailure(title, description, 'rawCompatibility', '提交 RAW 兼容反馈'),
      track: (name: AnalyticsEventName, properties: Record<string, AnalyticsPropertyValue>): void =>
        this.trackAnalytics(name, properties)
    };
  }

  /** 蒙版控制器统一持有手势缓存与像素服务，页面只发布会话和预览结果。 */
  private layerMaskPageBridge(): LayerMaskPageBridge {
    return {
      state: this.maskState,
      chrome: this.chromeState,
      preview: this.previewState,
      getContext: (): common.Context | undefined => this.getUIContext().getHostContext(),
      getSession: (): EditorSession => this.editorSession,
      gateMaskTools: (): boolean => true,
      updateSession: (session: EditorSession, recordHistory?: boolean): void =>
        this.updateEditorSession(session, recordHistory === undefined ? true : recordHistory),
      removeAdjustmentPreview: (layerId: string): void => this.removeAdjustmentPreview(layerId),
      requestAdjustmentPreview: (delay?: number): void =>
        this.requestSelectedAdjustmentPreview(delay === undefined ? 0 : delay),
      requestCanvasPreview: (session: EditorSession): void => this.requestCanvasCompositePreview(session, 0, true),
      pushHistory: (session: EditorSession): void => this.pushHistory(session)
    };
  }

  /** 反馈控制器获取只读诊断快照，不能直接改写编辑会话。 */
  private feedbackPageBridge(): FeedbackPageBridge {
    return {
      state: this.feedbackState,
      getContext: (): common.Context | undefined => this.getUIContext().getHostContext(),
      getUIContext: (): UIContext => this.getUIContext(),
      getViewName: (): string => this.currentView === 'editor' ? '编辑器' : '项目主页',
      getDeviceType: (): 'pc' | 'pad' | 'unknown' => this.getUiDeviceType(),
      getSystemVersion: (): string => deviceInfo.osFullName,
      getAppVersion: (): string => LUMEN_APP_VERSION,
      diagnosticInput: () => ({
        appVersion: LUMEN_APP_VERSION,
        deviceType: this.getUiDeviceType(),
        systemVersion: deviceInfo.osFullName,
        viewLabel: this.currentView === 'editor' ? '编辑器' : '项目主页',
        viewportWidth: this.chromeState.viewportWidth,
        viewportHeight: this.chromeState.viewportHeight,
        projectName: this.currentView === 'editor' ? this.editorSession.document.projectName : '',
        documentWidth: this.editorSession.document.width,
        documentHeight: this.editorSession.document.height,
        layerCount: this.editorSession.document.layers.length,
        editorStatus: this.chromeState.editorStatusMessage,
        workflowStatus: this.workflowState.workflowStatusMessage
      }),
      track: (name: AnalyticsEventName, properties: Record<string, AnalyticsPropertyValue>): void =>
        this.trackAnalytics(name, properties)
    };
  }

  /** 候选轨迹与延时坏帧复核通过工作流任务控制器建立独立重算任务。 */
  private workflowWorkbenchPageBridge(): WorkflowWorkbenchPageBridge {
    return {
      state: this.workflowState,
      presentations: () => this.workflowHomePageController.presentations(this.workflowHomePageBridge()),
      homeAction: (id: LumenHomeJobActionId, job: WorkflowJob): void =>
        this.workflowHomePageController.handleAction(this.workflowHomePageBridge(), id, job),
      hasTimelapseReview: (job: WorkflowJob): boolean => this.workflowReviewResultController.hasTimelapseManifest(job),
      openTimelapseReview: (job: WorkflowJob): void =>
        this.workflowReviewResultController.openTimelapse(this.workflowReviewResultBridge(), job),
      editRecipe: (job: WorkflowJob): void => this.workflowStartPageController.editRecipe(this.workflowStartPageBridge(), job)
    };
  }

  private openSelectedWorkflowWorkbench(): void {
    const context = this.getUIContext().getHostContext();
    const id = EditorPageQuery.layer(this.editorSession, this.editorSession.selectedLayerId)?.sourceWorkflowJobId;
    if (context === undefined || id === undefined) return;
    const job = WorkflowJobService.loadJob(context, id);
    if (job !== undefined) WorkflowWorkbenchPageController.open(context, this.workflowState, job);
  }

  private workflowReviewResultBridge(): WorkflowReviewResultBridge {
    return {
      state: this.workflowState,
      getContext: (): common.Context | undefined => this.getUIContext().getHostContext(),
      gateWorkflow: (): boolean => this.presentGateDecision(
        FeatureGateService.landscapeWorkflow(this.shellState.remoteAccessState)
      ),
      refreshJobs: (): void => this.workflowJobPageController.refresh(this.workflowJobPageBridge()),
      executeJob: (jobId: string): Promise<void> =>
        this.workflowJobPageController.execute(this.workflowJobPageBridge(), jobId)
    };
  }

  // 主题 token：通过方法实时跟随 isDarkMode 取值。ArkTS struct 不支持 getter
  // （getter 在 build 中返回 undefined），改用普通方法，每次返回对应主题 const 引用，
  // 深浅切换时 @StorageProp 触发刷新，build 重新调用方法取新值。
  private themeTokens(): LumenThemeTokens {
    return resolveLumenTheme(this.isDarkMode);
  }

  private editorShortcutBlocked(): boolean {
    return AppDialogPageViewModel.shortcutBlocked(
      this.shellState, this.feedbackState, this.rawState, this.projectState, this.workflowState,
      this.layerCreationState, this.exportState, this.chromeState, this.maskState, this.repairState,
      this.sourceFrameState, this.batchState, this.selectionState
    );
  }

  private moveSelectedLayerFromKeyboard(deltaX: number, deltaY: number): void {
    const layer = EditorPageQuery.layer(this.editorSession, this.editorSession.selectedLayerId);
    if (layer === undefined || EditorPageQuery.layerLocked(this.editorSession, layer.id)) {
      this.chromeState.editorStatusMessage = '请先选择并解锁要移动的图层';
      return;
    }
    const move = EditorSessionService.moveSelectedLayersWithSnap(this.editorSession, deltaX, deltaY, 6);
    this.updateEditorSession(move.session);
    const selectedCount = EditorPageQuery.selectedCount(this.editorSession);
    this.chromeState.editorStatusMessage = `${move.snappedX || move.snappedY ? '已吸附 · ' : ''}${
      selectedCount > 1 ? `已移动 ${selectedCount} 个图层` : `已移动“${layer.name}”`}`;
  }

  private handleEditorKeyEvent(event: KeyEvent): boolean {
    return this.editorCommandPageController.handleKey(event, this.editorCommandPageBridge());
  }

  private editorCanvasFrame(): EditorCanvasFrame {
    return resolveEditorCanvasFrame(this.chromeState.viewportWidth, this.chromeState.viewportHeight,
      this.inspectorWidth(), this.chromeState.editorInspectorVisible && this.chromeState.viewportWidth >= 760);
  }

  private inspectorWidth(): number {
    return resolveEditorInspectorWidth(this.chromeState.viewportWidth);
  }

  private editorDockWidth(): number {
    return Math.min(340, Math.max(304, this.chromeState.viewportWidth - 24));
  }

  private responsiveModalWidth(preferred: number, margin: number = 32): number {
    return resolveResponsiveModalDimension(preferred, this.chromeState.viewportWidth, margin, 240);
  }

  private responsiveModalHeight(preferred: number, margin: number = 32): number {
    return resolveResponsiveModalDimension(preferred, this.chromeState.viewportHeight, margin, 320);
  }

  private activateEditorAdjustmentSection(section: string): void {
    if (this.chromeState.editorDockGroup === 'crop' && section !== 'geometry') {
      this.cancelCropDraft(false);
    }
    this.chromeState.editorAdjustSection = section;
    this.chromeState.editorDockGroup = section === 'geometry' ? 'crop' : 'adjust';
    this.chromeState.editorInspectorVisible = true;
    this.chromeState.editorDockExpanded = false;
    this.selectEditorPanel('检查器');
  }

  private rotateSelectedLayerBy(delta: number): void {
    if (!EditorPageQuery.hasSelectedLayer(this.editorSession) || EditorPageQuery.layerLocked(this.editorSession, this.editorSession.selectedLayerId)) {
      return;
    }
    this.editorLayerPageController.setRotation(this.editorLayerPageBridge(),
      this.editorSession.selectedLayerId,
      EditorPageQuery.selectedNumber(this.editorSession, 'rotation') + delta
    );
    this.pushHistory(this.editorSession);
  }

  /**
   * Dock 组件只负责工具分组和触摸命中；页面在这里统一决定打开哪个业务流程。
   * 这样新增按钮不会把视觉布局与 Service 调用重新揉进同一个 Builder。
   */
  private selectEditorDockGroup(group: LumenEditorDockGroup, repeated: boolean): void {
    if (this.maskState.showLayerMaskDialog && group !== 'local') {
      this.layerMaskPageController.action(this.layerMaskPageBridge(), 'close');
    }
    if (repeated && group === this.chromeState.editorDockGroup) {
      this.chromeState.editorInspectorVisible = !this.chromeState.editorInspectorVisible;
      this.chromeState.editorStatusMessage = this.chromeState.editorInspectorVisible
        ? '已展开检查器' : '已收起检查器';
      return;
    }
    if (this.chromeState.editorDockGroup === 'crop' && group !== 'crop') {
      this.cancelCropDraft(false);
    }
    if (group === 'crop') { this.ensureCropDraft(); this.chromeState.editorCropAspectRatio = 0; }
    this.chromeState.editorDockGroup = group;
    this.chromeState.editorDockExpanded = false;
    if (group === 'crop') this.chromeState.editorAdjustSection = 'geometry';
    else if (group === 'adjust' && this.chromeState.editorAdjustSection === 'geometry') {
      this.chromeState.editorAdjustSection = 'tone';
    }
    if (group === 'crop') this.editorAdjustmentPageController.syncCropValues(this.editorAdjustmentPageBridge());
    this.chromeState.editorInspectorVisible = true;
    this.selectEditorPanel(group === 'layers' ? '图层' : '检查器');
  }
  private ensureCropDraft(): void {
    if (this.cropDraftBase === undefined) {
      this.cropDraftBase = EditorSessionService.cloneSession(this.editorSession);
    }
  }
  private applyCropDraft(persist: boolean = true): void {
    const base = this.cropDraftBase;
    if (base === undefined) return;
    this.editorAdjustmentPageController.syncSinglePhotoDocumentToCrop(this.editorAdjustmentPageBridge());
    this.cropDraftBase = undefined;
    if (this.editorDocumentPageController.documentSignature(this.editorSession) ===
      this.editorDocumentPageController.documentSignature(base)) {
      this.chromeState.editorStatusMessage = '裁切未变更';
      return;
    }
    this.pushHistory(this.editorSession);
    this.chromeState.editorStatusMessage = '已应用裁切';
    this.requestSelectedAdjustmentPreview(0); this.requestCanvasCompositePreview(this.editorSession, 0, true);
    if (persist) void this.projectPageController.save(this.projectPageBridge(), true);
  }
  private cancelCropDraft(continueEditing: boolean): void {
    const base = this.cropDraftBase;
    if (base === undefined) return;
    this.cropDraftBase = undefined;
    this.updateEditorSession(EditorSessionService.cloneSession(base), false);
    this.editorAdjustmentPageController.syncCropValues(this.editorAdjustmentPageBridge());
    this.chromeState.editorAdjustmentUiNonce += 1; this.chromeState.editorCropAspectRatio = 0;
    this.requestSelectedAdjustmentPreview(0);
    this.requestCanvasCompositePreview(this.editorSession, 0, true);
    this.chromeState.editorStatusMessage = '已取消本次裁切，项目未更改';
    if (continueEditing) this.ensureCropDraft();
  }
  private saveEditorDocument(): void {
    this.applyCropDraft(false);
    void this.projectPageController.save(this.projectPageBridge());
  }
  private openEditorExport(): void {
    this.applyCropDraft(true);
    this.exportState.showExportDialog = true;
  }
  private handleEditorDockAction(id: LumenEditorDockActionId): void {
    this.editorCommandPageController.handleDock(id, this.editorCommandPageBridge());
  }

  private onFirstAppear(): void {
    const initialSession = EditorSessionService.updateTool(EditorSessionService.createBlankSession(), '浏览');
    this.updateEditorSession(initialSession, true);
    this.resetHistory(initialSession);
    this.syncSelectedLayerDraft(initialSession);
    this.refreshSystemTheme();
    this.feedbackState.feedbackSubmitMessage = '';
    this.externalEntryPageController.subscribe(this.externalEntryPageBridge());
    if (!this.externalEntryPageController.applyContinuation(this.externalEntryPageBridge())) {
      // 冷启动先展示项目库，用户真正打开项目时再读取完整会话、撤销历史和预览。
      // 旧实现会在首页首帧前恢复最近项目并启动像素预览，即使编辑器尚未显示，
      // API 23 真机也可能因此触发 APP_INPUT_BLOCK。
      this.projectPageController.refresh(this.projectPageBridge(), true);
      void this.projectPageController.repairMissingRawCovers(this.projectPageBridge());
    }
    this.externalEntryPageController.applyExternalImport(this.externalEntryPageBridge());
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext !== undefined) {
      this.appShellPageController.initializeLocal(hostContext, this.shellState, this.feedbackState);
      if (this.feedbackState.feedbackPendingCount > 0 && BackendService.isConfigured()) {
        void this.feedbackPageController.flushOutbox(this.feedbackPageBridge(), false);
      }
      if (BackendService.isConfigured()) void this.refreshRemoteAccess();
      void this.workflowJobPageController.recover(this.workflowJobPageBridge());
    }
    this.workflowJobPageController.refresh(this.workflowJobPageBridge());
  }

  aboutToDisappear(): void {
    this.editorCanvasInteractionController.dispose(this.chromeState);
    this.editorDocumentPageController.dispose(this.editorDocumentPageBridge());
    this.workflowJobPageController.dispose();
  }
  private openOnboardingGuide(): void {
    this.shellState.showOnboardingGuide = true;
  }

  private completeOnboardingGuide(): void {
    this.appShellPageController.completeOnboarding(
      this.getUIContext().getHostContext(), this.shellState, this.chromeState
    );
  }

  private async refreshRemoteAccess(): Promise<void> {
    await this.appShellPageController.refreshRemoteAccess(
      this.getUIContext().getHostContext(), this.shellState
    );
  }

  private async loginHuaweiAccount(): Promise<void> {
    await this.appShellPageController.login(this.getUIContext().getHostContext(), this.shellState);
  }

  private async subscribePro(period: 'monthly' | 'yearly'): Promise<void> {
    await this.appShellPageController.purchase(this.getUIContext().getHostContext(), this.shellState, period);
  }

  private async restoreProPurchases(): Promise<void> {
    await this.appShellPageController.restorePurchases(this.getUIContext().getHostContext(), this.shellState);
  }

  private presentGateDecision(decision: FeatureGateDecision): boolean {
    return this.appShellPageController.presentGate(this.shellState, decision);
  }

  private remoteAccessPresentation(): RemoteAccessPresentation {
    return this.appShellPageController.presentation(this.shellState);
  }

  private getUiDeviceType(): 'pc' | 'pad' | 'unknown' {
    return this.appShellPageController.deviceType();
  }

  private trackAnalytics(
    name: AnalyticsEventName,
    properties?: Record<string, AnalyticsPropertyValue>
  ): void {
    this.appShellPageController.track(
      this.getUIContext().getHostContext(), this.shellState, name, properties
    );
  }

  private setAnalyticsCollectionEnabled(enabled: boolean): void {
    this.appShellPageController.setAnalyticsEnabled(
      this.getUIContext().getHostContext(), this.shellState, enabled
    );
  }

  private trackDeliveryFailure(job: WorkflowJob, outputKind: AnalyticsOutputKind, error: Error): void {
    this.appShellPageController.trackDeliveryFailure(
      this.getUIContext().getHostContext(), this.shellState, job, outputKind, error
    );
  }

  private trackDeliveryFailureCode(job: WorkflowJob, outputKind: AnalyticsOutputKind,
    code?: string): void {
    this.appShellPageController.trackDeliveryFailureCode(
      this.getUIContext().getHostContext(), this.shellState, job, outputKind, code
    );
  }

  /**
   * 失败页只在真实操作失败后出现，常态编辑界面不增加固定入口。
   * 用户可以先关闭并继续工作，也可以把已经整理好的现场信息带入反馈表单。
   */
  private openContextualFailure(title: string, description: string, type: FeedbackType = 'bug',
    feedbackLabel: string = '反馈此问题'): void {
    this.appShellPageController.openFailure(this.shellState, title, description, type, feedbackLabel);
  }

  private reportContextualFailure(): void {
    const draft: ContextualFailureDraft = this.appShellPageController.takeFailure(this.shellState);
    this.feedbackPageController.openIssue(this.feedbackState, draft.title, draft.description, draft.type);
  }

  private refreshSystemTheme(): void {
    // 主题由 AppStorage 的 lumenIsDarkMode 驱动（EntryAbility 写入系统颜色模式），
    // @StorageProp 自动同步，这里无需手动读取，保留方法以兼容 onFirstAppear 调用。
  }

  private undo(): void {
    this.editorDocumentPageController.undo(this.editorDocumentPageBridge());
    this.editorAdjustmentPageController.syncCropValues(this.editorAdjustmentPageBridge());
    // 会话必须先切到目标历史节点，再递增标量版本；反过来会让子面板用旧会话
    // 消费新版本，出现画面已恢复而滑轨仍显示上一个节点的值。
    this.chromeState.editorAdjustmentUiNonce += 1;
  }
  private redo(): void {
    this.editorDocumentPageController.redo(this.editorDocumentPageBridge());
    this.editorAdjustmentPageController.syncCropValues(this.editorAdjustmentPageBridge());
    this.chromeState.editorAdjustmentUiNonce += 1;
  }
  private restoreHistoryAt(index: number): void {
    this.editorDocumentPageController.restoreHistoryAt(this.editorDocumentPageBridge(), index);
    this.editorAdjustmentPageController.syncCropValues(this.editorAdjustmentPageBridge());
    this.chromeState.editorAdjustmentUiNonce += 1;
  }

  private resetHistory(session: EditorSession): void {
    this.editorDocumentPageController.resetHistory(this.editorDocumentPageBridge(), session);
  }

  private pushHistory(session: EditorSession): void {
    this.editorDocumentPageController.pushHistory(this.editorDocumentPageBridge(), session);
  }

  private updateHistoryState(): void {
    this.editorDocumentPageController.updateHistoryState(this.editorDocumentPageBridge());
  }

  private updateEditorSession(nextSession: EditorSession, recordHistory: boolean = true): void {
    const selectedSourceChanged = this.editorSession.selectedLayerId !== nextSession.selectedLayerId ||
      this.editorSession.document.projectId !== nextSession.document.projectId;
    this.editorDocumentPageController.update(this.editorDocumentPageBridge(), nextSession, recordHistory);
    // 点选、新增、复制和删除统一在会话发布后刷新控件来源；同层滑动不递增版本。
    if (selectedSourceChanged) this.chromeState.editorAdjustmentUiNonce += 1;
  }
  private requestCanvasCompositePreview(session: EditorSession, delay: number = 160, force: boolean = false): void {
    this.editorDocumentPageController.requestCanvasPreview(
      this.editorDocumentPageBridge(), session, delay, force
    );
  }

  private requestSelectedAdjustmentPreview(delay: number = 120): void {
    this.editorDocumentPageController.requestAdjustmentPreview(this.editorDocumentPageBridge(), delay);
  }

  private requestInteractiveGeometryPreview(): void {
    this.editorDocumentPageController.requestInteractivePreview(this.editorDocumentPageBridge());
  }
  private requestInteractiveAdjustmentPreview(): void {
    this.editorDocumentPageController.requestInteractivePreview(this.editorDocumentPageBridge());
  }

  private removeAdjustmentPreview(layerId: string, removeFile: boolean = true): void {
    this.editorDocumentPageController.removeAdjustmentPreview(
      this.editorDocumentPageBridge(), layerId, removeFile
    );
  }
  private selectEditorLayer(layerId: string): void {
    const mode = this.editorCanvasInteractionController.shiftPressed() ? 'range' :
      (this.editorCanvasInteractionController.commandPressed() ? 'toggle' : 'replace');
    this.editorLayerPageController.select(this.editorLayerPageBridge(), layerId, mode);
  }

  private syncSelectedLayerDraft(session: EditorSession): void {
    this.projectState.isEditingLayerName = false;
    this.projectState.layerNameDraft = EditorPageQuery.layerName(this.editorSession, session.selectedLayerId);
  }

  private selectEditorPanel(panelName: string): void {
    const normalizedPanel = EditorPageQuery.normalizePanel(panelName);
    const nextSession = EditorSessionService.updateActivePanel(this.editorSession, normalizedPanel);
    this.updateEditorSession(nextSession, false);
  }
  private getExportPreviewUri(): string {
    return EditorCanvasPageViewModel.exportPreviewUri(this.editorSession, this.previewState);
  }
  private editorAdjustmentPanelValues(): LumenEditorAdjustmentValues {
    return this.editorAdjustmentPageController.values(
      this.editorAdjustmentPageBridge(),
      this.editorLibraryPageController.selectedLut(this.editorLibraryPageBridge())
    );
  }

  private confirmDeleteProject(): void {
    if (this.projectState.pendingDeleteProjectId === '' || this.projectState.projectDeleteBusy) return;
    void this.projectPageController.deleteCascade(this.projectPageBridge(), this.projectState.pendingDeleteProjectId);
  }

  onBackPress(): boolean {
    if (this.shellState.showOnboardingGuide) { this.completeOnboardingGuide(); return true; }
    if (this.shellState.showSettings && this.shellState.showFormatCompatibility && !this.feedbackState.showFeedbackDialog) {
      this.shellState.showFormatCompatibility = false;
      return true;
    }
    if (this.shellState.showSettings && !this.feedbackState.showFeedbackDialog && !this.shellState.showOnboardingGuide) {
      this.shellState.showSettings = false;
      this.shellState.showFormatCompatibility = false;
      return true;
    }
    const action = resolveEditorBackAction({
      rawDevelopment: this.rawState.showRawDevelopmentDialog,
      contextualFailure: this.shellState.showContextualFailureDialog,
      feedback: this.feedbackState.showFeedbackDialog,
      serviceStatus: this.shellState.showServiceStatusDialog,
      leaveProject: this.shellState.showLeaveProjectDialog,
      exportDialog: this.exportState.showExportDialog,
      exportDelivery: this.exportState.showExportDeliveryDialog,
      newCanvas: this.shellState.showNewCanvasDialog,
      deleteProject: this.projectState.pendingDeleteProjectId !== '',
      editorToolDialog: this.shellState.showCommandPalette || this.maskState.showLayerMaskDialog || this.selectionState.showSelectionBrushDialog || this.repairState.showLocalRepairDialog || this.sourceFrameState.showSourceFrameBrushDialog || this.chromeState.showAdjustmentPresetDialog || this.chromeState.showLutDialog || this.chromeState.showParameterSyncDialog || this.chromeState.showColorMigrationDialog,
      businessDialog: this.batchState.showBatchExportDialog || this.workflowState.selectedWorkflowKind !== '' || this.workflowState.workflowWorkbenchJobId !== '' || this.workflowState.showTemporalCandidateDialog || this.workflowState.showTimelapseReviewDialog || this.layerCreationState.generalLayerDialogMode !== '',
      historyPanel: this.currentView === 'editor' && this.chromeState.editorHistoryVisible, editorView: this.currentView === 'editor'
    });
    if (action === 'cancel-raw') this.rawDevelopmentPageController.cancel(this.rawDevelopmentPageBridge());
    else if (action === 'close-contextual-failure') this.shellState.showContextualFailureDialog = false;
    else if (action === 'close-feedback') this.feedbackState.showFeedbackDialog = false;
    else if (action === 'close-service-status') this.shellState.showServiceStatusDialog = false;
    else if (action === 'close-leave-project') this.shellState.showLeaveProjectDialog = false;
    else if (action === 'close-export') {
      this.exportState.showExportDialog = false;
      this.exportState.showExportDeliveryDialog = false;
    } else if (action === 'close-new-canvas') this.shellState.showNewCanvasDialog = false;
    else if (action === 'close-delete-project') this.projectState.pendingDeleteProjectId = '';
    else if (action === 'close-editor-tool') AppDialogPageViewModel.dismissEditorTools(this.shellState, this.chromeState, this.maskState, this.repairState, this.sourceFrameState, this.selectionState);
    else if (action === 'close-history') this.chromeState.editorHistoryVisible = false;
    else if (action === 'close-business-dialog') {
      if (this.batchState.showBatchExportDialog) this.batchState.showBatchExportDialog = false;
      else if (this.workflowState.showTimelapseReviewDialog) this.workflowReviewResultController.resetTimelapse(this.workflowState);
      else if (this.workflowState.showTemporalCandidateDialog) this.workflowReviewResultController.resetTemporal(this.workflowState);
      else if (this.workflowState.selectedWorkflowKind !== '') this.workflowStartPageController.cancelDialog(this.workflowStartPageBridge());
      else if (this.workflowState.workflowWorkbenchJobId !== '') WorkflowWorkbenchPageController.close(this.workflowState);
      else this.layerCreationState.generalLayerDialogMode = '';
    } else if (action === 'open-home') {
      this.cancelCropDraft(false);
      this.editorProjectLifecycleController.openHome(this.editorProjectLifecycleBridge());
    }
    if (action === 'system' && this.currentView === 'projects') { this.currentView = 'home'; return true; }
    return action !== 'system';
  }

  private activeGlobalDialog(): LumenGlobalDialogId {
    return AppDialogPageViewModel.active(this.shellState, this.feedbackState, this.batchState, this.sourceFrameState, this.repairState, this.maskState, this.selectionState, this.chromeState, this.exportState, this.layerCreationState, this.workflowState, this.rawState);
  }
  build() {
    Stack() {
      Stack() {
        if (this.currentView === 'editor') {
          this.editorShell()
        } else if (this.currentView === 'projects') {
          LumenProjectLibraryPage({ isDarkMode: this.isDarkMode,
            searchQuery: this.projectState.projectSearchQuery, totalProjectCount: this.projectState.projectSummaries.length,
            statusMessage: this.projectState.importMessage, canUndoDelete: this.projectState.undoDeleteProjectId !== '' && !this.projectState.projectDeleteBusy,
            projects: this.homePageController.projects(this.homePageBridge(), 0, this.projectState.projectSearchQuery),
            onSearchChange: (value: string): void => { this.projectState.projectSearchQuery = value; },
            onBack: (): void => { this.currentView = 'home'; },
            onOpenProject: (projectId: string): void => { this.editorProjectLifecycleController.openProject(this.editorProjectLifecycleBridge(), projectId); },
            onBatchExport: (): void => this.batchExportPageController.open(this.batchExportPageBridge()),
            onUndoDelete: (): void => this.projectPageController.undoDelete(this.projectPageBridge()),
            onOpenSettings: (): void => { this.shellState.showSettings = true; } })
        } else {
          // 首页已经是完整组件；页面只负责把仓储状态投影为数据和语义动作。
          LumenHomeShell({
            isDarkMode: this.isDarkMode, importMessage: this.projectState.importMessage,
            totalProjectCount: this.projectState.projectSummaries.length, importEnabled: this.projectState.activeImportAction === '',
            workflowStatusMessage: this.workflowState.workflowStatusMessage,
            canUndoDelete: this.projectState.undoDeleteProjectId !== '' && !this.projectState.projectDeleteBusy,
            recoveryProjectName: this.projectState.recoveryProjectName, recoveryOccurredAt: this.projectState.recoveryOccurredAt,
            projects: this.homePageController.projects(this.homePageBridge()), workflows: this.homePageController.workflows(),
            jobs: this.workflowHomePageController.presentations(this.workflowHomePageBridge()),
            onAction: (id: LumenHomeActionId): void => this.homePageController.handle(this.homePageBridge(), id),
            onOpenProject: (projectId: string): void => { this.editorProjectLifecycleController.openProject(
              this.editorProjectLifecycleBridge(), projectId); },
            onSelectWorkflow: (kind: LumenHomeWorkflowKind): void =>
              this.workflowStartPageController.select(this.workflowStartPageBridge(), kind),
            onJobAction: (id: LumenHomeJobActionId, job: WorkflowJob): void =>
              this.workflowHomePageController.handleAction(this.workflowHomePageBridge(), id, job),
            onUndoDelete: (): void => this.projectPageController.undoDelete(this.projectPageBridge()),
            onOpenSettings: (): void => { this.shellState.showSettings = true; },
            onRecover: (): void => { if (this.editorProjectLifecycleController.openProject(this.editorProjectLifecycleBridge(),
              this.projectState.recoveryProjectId)) this.projectPageController.dismissCrashRecovery(this.projectPageBridge()); },
            onIgnoreRecovery: (): void => this.projectPageController.dismissCrashRecovery(this.projectPageBridge())
          })
        }
      }
      .id('lumen-feedback-capture')
      .width('100%')
      .height('100%')

      if (this.shellState.showSettings) {
        SettingsPageSection({ showCompatibility: this.shellState.showFormatCompatibility,
          onOpenCompatibility: (): void => { this.shellState.showFormatCompatibility = true; },
          onCloseCompatibility: (): void => { this.shellState.showFormatCompatibility = false; },
          onClose: (): void => { this.shellState.showSettings = false; this.shellState.showFormatCompatibility = false; },
          onFeedback: (): void => { this.feedbackState.showFeedbackDialog = true; },
          onGuide: (): void => { this.shellState.showOnboardingGuide = true; } })
      }
      if (this.projectState.pendingDeleteProjectId !== '') this.deleteProjectDialog()
      else if (this.activeGlobalDialog() === 'new-canvas') this.newCanvasDialog()
      else if (this.activeGlobalDialog() === 'raw-development') this.rawDevelopmentDialog()
      else if (this.activeGlobalDialog() === 'leave-project') this.leaveProjectDialog()
      else if (this.activeGlobalDialog() === 'general-layer') this.generalLayerDialog()
      else if (this.activeGlobalDialog() === 'workflow-start') {
        WorkflowStartPageSection({ state: this.workflowState, isDarkMode: this.isDarkMode,
          viewportWidth: this.chromeState.viewportWidth, viewportHeight: this.chromeState.viewportHeight,
          bridgeProvider: (): WorkflowStartPageBridge => this.workflowStartPageBridge() })
      } else if (this.activeGlobalDialog() === 'workflow-run') {
        WorkflowRunPageSection({ state: this.workflowState, isDarkMode: this.isDarkMode,
          viewportWidth: this.chromeState.viewportWidth, viewportHeight: this.chromeState.viewportHeight,
          bridgeProvider: (): WorkflowWorkbenchPageBridge => this.workflowWorkbenchPageBridge() })
      }
      else if (this.activeGlobalDialog() === 'deep-space-info') this.deepSpaceInfoDialog()
      else if (this.activeGlobalDialog() === 'temporal-candidate') this.temporalCandidateDialog()
      else if (this.activeGlobalDialog() === 'timelapse-review') this.timelapseReviewDialog()
      else if (this.activeGlobalDialog() === 'batch-export') this.batchExportDialog()
      else if (this.activeGlobalDialog() === 'color-migration') {
        EditorColorMigrationPageSection({ chrome: this.chromeState, isDarkMode: this.isDarkMode,
          viewportWidth: this.chromeState.viewportWidth, viewportHeight: this.chromeState.viewportHeight, bridgeProvider: (): EditorColorMigrationPageBridge => this.editorColorMigrationPageBridge() })
      }
      else if (this.activeGlobalDialog() === 'adjustment-preset') this.adjustmentPresetDialog()
      else if (this.activeGlobalDialog() === 'lut-library') this.lutLibraryDialog()
      else if (this.activeGlobalDialog() === 'parameter-sync') this.parameterSyncDialog()
      else if (this.activeGlobalDialog() === 'selection-brush') this.selectionBrushDialog()
      else if (this.activeGlobalDialog() === 'local-repair') this.localRepairDialog()
      else if (this.activeGlobalDialog() === 'source-frame-brush') this.sourceFrameBrushDialog()
      else if (this.activeGlobalDialog() === 'service-status') this.serviceStatusDialog()
      else if (this.activeGlobalDialog() === 'onboarding') this.onboardingGuide()
      else if (this.activeGlobalDialog() === 'contextual-failure') this.contextualFailureDialog()
      else if (this.activeGlobalDialog() === 'feedback') this.feedbackDialog()
      LumenLaunchTransition({ homeVisible: this.currentView === 'home' && !this.shellState.showSettings && !this.shellState.showOnboardingGuide })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.themeTokens().background)
    .focusable(true)
    .defaultFocus(true)
    .onAppear(() => {
      this.onFirstAppear();
    })
    .onAreaChange((_oldValue: Area, newValue: Area) => {
      this.chromeState.viewportWidth = Number(newValue.width);
      this.chromeState.viewportHeight = Number(newValue.height);
    })
  }

  /** 时序候选弹窗只做页面状态接线；分析结果的展示细节由独立组件维护。 */
  @Builder
  private temporalCandidateDialog() {
    LumenTemporalCandidateDialog({
      isDarkMode: this.isDarkMode,
      modalWidth: this.responsiveModalWidth(900, 48),
      modalHeight: this.responsiveModalHeight(640, 32),
      manifest: this.workflowState.temporalCandidateManifest,
      candidates: this.workflowState.temporalCandidateDraft,
      baseImageUri: EditorPageQuery.displayImageUri(this.workflowState.temporalCandidateBaseUri),
      overlayImageUri: EditorPageQuery.displayImageUri(this.workflowState.temporalCandidateOverlayUri),
      busy: this.workflowState.temporalCandidateBusy,
      message: this.workflowState.temporalCandidateMessage,
      onClose: (): void => this.workflowReviewResultController.resetTemporal(this.workflowState),
      onDecisionChange: (candidateId: string, action: TemporalCandidateManifestAction): void =>
        this.workflowReviewResultController.setTemporalDecision(this.workflowState, candidateId, action),
      onApply: (): void => { void this.workflowReviewResultController.applyTemporal(this.workflowReviewResultBridge()); }
    })
  }

  /** 延时复核弹窗只编排重算动作；趋势图与异常原因文案由组件自行解释。 */
  @Builder
  private timelapseReviewDialog() {
    LumenTimelapseReviewDialog({
      isDarkMode: this.isDarkMode,
      modalWidth: this.responsiveModalWidth(980, 48),
      modalHeight: this.responsiveModalHeight(720, 32),
      manifest: this.workflowState.timelapseReviewManifest,
      frames: this.workflowState.timelapseReviewDraft,
      busy: this.workflowState.timelapseReviewBusy,
      message: this.workflowState.timelapseReviewMessage,
      onClose: (): void => this.workflowReviewResultController.resetTimelapse(this.workflowState),
      onFrameIncludedChange: (assetId: string, included: boolean): void =>
        this.workflowReviewResultController.setTimelapseIncluded(this.workflowState, assetId, included),
      onApply: (): void => { void this.workflowReviewResultController.applyTimelapse(this.workflowReviewResultBridge()); }
    })
  }

  // 通用强调按钮：实心强调色，用于主操作。
  @Builder
  private primaryButton(label: string, enabled: boolean, action: () => void) {
    LumenPrimaryButton({ isDarkMode: this.isDarkMode, label, isEnabled: enabled, action })
  }

  // 通用次级按钮：浅底，用于辅助操作。
  @Builder
  private ghostButton(label: string, action: () => void) {
    LumenGhostButton({ isDarkMode: this.isDarkMode, label, action })
  }

  /** 页面在一次刷新中生成画布快照，组件不再接收几十个零散展示参数。 */
  private editorCanvasSurfaceState(): LumenEditorCanvasSurfaceState {
    const frame = this.editorCanvasFrame();
    return EditorCanvasPageViewModel.surfaceState(
      this.isDarkMode,
      this.editorSession,
      this.projectState,
      this.chromeState,
      this.previewState,
      frame.fitScale, frame.centerOffsetX, frame.centerOffsetY,
      this.workflowTakeoverPageController.hasRecipe(this.workflowTakeoverPageBridge()),
      this.workflowTakeoverPageController.plan(this.workflowTakeoverPageBridge()) !== undefined,
      this.maskState
    );
  }

  /** 触控、手写笔和桌面输入统一通过语义动作对象进入页面协调层。 */
  private editorCanvasActions(): LumenEditorCanvasActions {
    const bridge = this.editorCanvasInteractionBridge();
    return {
      onCanvasClick: (): void => {},
      onCanvasTouch: (event: TouchEvent): void =>
        this.editorCanvasInteractionController.updateInputMode(this.chromeState, event),
      onCanvasMouse: (event: MouseEvent): void => this.editorCanvasInteractionController.handleMouse(bridge, event),
      onCanvasAxis: (event: AxisEvent): void => this.editorCanvasInteractionController.handleAxis(bridge, event),
      onPanStart: (event: GestureEvent): void => this.editorCanvasInteractionController.beginPan(bridge, event),
      onPanUpdate: (event: GestureEvent): void => this.editorCanvasInteractionController.updatePan(bridge, event),
      onPanEnd: (): void => this.editorCanvasInteractionController.finishPan(bridge),
      onPanCancel: (): void => this.editorCanvasInteractionController.cancelPan(bridge),
      onPinchStart: (event: GestureEvent, translateCenter: boolean): void =>
        this.editorCanvasInteractionController.startPinch(bridge, event, translateCenter),
      onPinchUpdate: (event: GestureEvent): void => this.editorCanvasInteractionController.updatePinch(bridge, event),
      onPinchEnd: (): void => this.editorCanvasInteractionController.finishPinch(bridge),
      onDoubleTap: (): void => this.editorCanvasInteractionController.reset(bridge),
      onLayerMouseSelect: (layer: EditorLayer, event: MouseEvent): void =>
        this.editorCanvasInteractionController.selectFromDesktopContext(bridge, layer.id, event),
      onLayerSelect: (layer: EditorLayer): void => this.selectEditorLayer(layer.id),
      onLayerMoveStart: (layer: EditorLayer, event: GestureEvent): void =>
        this.editorCanvasInteractionController.startLayerMove(bridge, layer, event),
      onLayerMoveUpdate: (layer: EditorLayer, event: GestureEvent): void =>
        this.editorCanvasInteractionController.updateLayerMove(bridge, layer, event),
      onLayerMoveFinish: (layer: EditorLayer): void =>
        this.editorCanvasInteractionController.finishLayerMove(bridge, layer),
      onLayerInspect: (layer: EditorLayer): void =>
        this.editorCanvasInteractionController.inspectLayer(bridge, layer.id),
      onLayerLongPress: (layer: EditorLayer): void =>
        this.editorCanvasInteractionController.focusLayer(bridge, layer.id),
      onFitCanvas: (): void => this.editorCanvasInteractionController.reset(bridge),
      onZoomIn: (): void => this.editorCanvasInteractionController.zoom(bridge, 0.1),
      onZoomOut: (): void => this.editorCanvasInteractionController.zoom(bridge, -0.1),
      onToggleInspector: (): void => { this.chromeState.editorInspectorVisible = true; },
      onToggleChrome: (): void => { this.chromeState.editorChromeVisible = true; },
      onOpenInspector: (): void =>
        this.editorCanvasInteractionController.inspectLayer(bridge, this.editorSession.selectedLayerId),
      onManualTakeover: (): void => { void this.workflowTakeoverPageController.prepare(
        this.workflowTakeoverPageBridge()); },
      onReopenRecipe: (): void =>
        this.workflowStartPageController.reopenSelectedRecipe(this.workflowStartPageBridge()),
      onDuplicateLayer: (): void => this.editorLayerPageController.duplicate(this.editorLayerPageBridge(), this.editorSession.selectedLayerId),
      onDeleteLayer: (): void => this.editorLayerPageController.delete(this.editorLayerPageBridge(), this.editorSession.selectedLayerId),
      onRetryPreview: (): void => this.editorDocumentPageController.requestCanvasPreview(
        this.editorDocumentPageBridge(), this.editorSession, 0, true),
      onCancelPreview: (): void => this.editorDocumentPageController.cancelCanvasPreview(
        this.editorDocumentPageBridge()),
      onCancelImport: (): void => this.importPageController.cancelFile(this.importPageBridge()),
      onContinueImport: (): void => this.importPageController.continueWaiting(this.importPageBridge()),
      onImportImageLayer: (): void => { void this.importPageController.file(this.importPageBridge()); },
      onAddTextLayer: (): void => this.layerCreationPageController.openText(this.layerCreationPageBridge()),
      onAddShapeLayer: (): void => this.layerCreationPageController.openShape(this.layerCreationPageBridge()),
      onAddPixelLayer: (): void => { void this.layerCreationPageController.createBlank(this.layerCreationPageBridge()); },
      onCropFrameChange: (left: number, top: number, right: number, bottom: number): void =>
        this.editorAdjustmentPageController.previewCropMargins(this.chromeState, left, top, right, bottom),
      onCropFrameCommit: (): void => { this.ensureCropDraft(); this.editorAdjustmentPageController.commitCropMargins(this.editorAdjustmentPageBridge()); },
      onMaskTouch: (event: TouchEvent): void => {
        const frame = this.editorCanvasFrame();
        this.layerMaskPageController.canvasTouch(
          this.layerMaskPageBridge(), event, frame.fitScale * this.editorSession.viewport.zoom
        );
      }
    };
  }

  @Builder
  private editorShell() {
    // 横屏编辑：画布铺满窗口，顶部栏保持可见，检查器固定从右上向下展开。
    Stack({ alignContent: Alignment.TopStart }) {
      LumenEditorCanvasSurface({
        interactiveState: this.previewState.canvasInteractiveState, state: this.editorCanvasSurfaceState(),
        actions: this.editorCanvasActions()
      })
      this.editorTopBar()
      if (this.chromeState.editorHistoryVisible) {
        LumenEditorHistoryPanel({
          isDarkMode: this.isDarkMode, items: EditorHistoryPageViewModel.items(this.editorDocumentPageController.historySnapshots(),
            this.editorDocumentPageController.historyCursor()),
          currentIndex: this.editorDocumentPageController.historyCursor(), maximumSteps: MAX_EDITOR_HISTORY_STEPS,
          viewportWidth: this.chromeState.viewportWidth, viewportHeight: this.chromeState.viewportHeight,
          onSelect: (index: number): void => this.restoreHistoryAt(index),
          onConfirmBranch: (): void => this.editorDocumentPageController.confirmHistoryBranch(this.editorDocumentPageBridge()),
          onClose: (): void => { this.chromeState.editorHistoryVisible = false; }
        })
      }
      if (this.chromeState.editorInspectorVisible && this.chromeState.viewportWidth >= 760) {
        this.editorPropertiesPanel()
      }
      if (!this.chromeState.editorInspectorVisible && this.chromeState.viewportWidth >= 760) {
        LumenEditorInspectorRevealButton({ isDarkMode: this.isDarkMode, viewportWidth: this.chromeState.viewportWidth,
          label: this.chromeState.editorDockGroup === 'crop' ? '裁切' :
            (this.chromeState.editorDockGroup === 'local' ? '局部' :
              (this.chromeState.editorDockGroup === 'layers' ? '图层' : '调整')),
          onReveal: (): void => { this.chromeState.editorInspectorVisible = true; } })
      }
      LumenEditorBottomDock({
        isDarkMode: this.isDarkMode,
        group: this.chromeState.editorDockGroup,
        expanded: this.chromeState.editorDockExpanded,
        dockWidth: this.editorDockWidth(),
        viewportWidth: this.chromeState.viewportWidth,
        viewportHeight: this.chromeState.viewportHeight,
        inspectorVisible: this.chromeState.editorInspectorVisible,
        hasRawSource: EditorPageQuery.hasRawSource(this.editorSession, this.projectState.hasImportedAsset, this.projectState.importedAsset.isRawCandidate),
        supportsPixelRangeMask: EditorPageQuery.selectedSupportsPixelRangeMask(this.editorSession),
        hasMask: EditorPageQuery.selectedHasMask(this.editorSession),
        maskEnabled: EditorPageQuery.selectedMaskEnabled(this.editorSession),
        selectedLayerCount: EditorPageQuery.selectedCount(this.editorSession),
        onGroupSelect: (group: LumenEditorDockGroup, repeated: boolean): void =>
          this.selectEditorDockGroup(group, repeated),
        onAction: (id: LumenEditorDockActionId): void => this.handleEditorDockAction(id),
        onToggleInspector: (): void => { this.chromeState.editorInspectorVisible = true; }
      })
      if ((this.chromeState.editorChromeVisible || this.chromeState.desktopInputHintVisible) &&
        this.chromeState.editorStatusMessage.trim() !== '') {
        LumenEditorFloatingStatus({
          isDarkMode: this.isDarkMode,
          message: this.chromeState.editorStatusMessage,
          viewportHeight: this.chromeState.viewportHeight
        })
      }
      if (this.exportState.showExportDialog) {
        this.editorExportDialog()
      }
      if (this.exportState.showExportDeliveryDialog) {
        this.exportDeliveryDialog()
      }
      if (this.shellState.showCommandPalette) {
        LumenEditorCommandPalette({
          isDarkMode: this.isDarkMode,
          modalWidth: this.responsiveModalWidth(480),
          inspectorVisible: this.chromeState.editorInspectorVisible,
          onClose: (): void => { this.shellState.showCommandPalette = false; },
          onAction: (id: LumenCommandActionId): void => this.handleCommandPaletteAction(id)
        })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.themeTokens().workspace)
  }
  /** 命令面板只返回语义动作，避免组件知道文件选择器、项目仓储和工作流服务。 */
  private handleCommandPaletteAction(id: LumenCommandActionId): void {
    if (id === 'import') void this.importPageController.file(this.importPageBridge());
    else if (id === 'save') this.saveEditorDocument();
    else if (id === 'export') this.openEditorExport();
    else if (id === 'fit-canvas')
      this.editorCanvasInteractionController.reset(this.editorCanvasInteractionBridge());
    else if (id === 'toggle-inspector') this.chromeState.editorInspectorVisible = true;
    else if (id === 'new-pixel-layer')
      void this.layerCreationPageController.createBlank(this.layerCreationPageBridge());
    else if (id === 'workflow-hdr')
      this.workflowStartPageController.select(this.workflowStartPageBridge(), 'hdr');
    else if (id === 'workflow-panorama')
      this.workflowStartPageController.select(this.workflowStartPageBridge(), 'panorama');
    else if (id === 'workflow-milky-way')
      this.workflowStartPageController.select(this.workflowStartPageBridge(), 'milky-way-star-reduction');
    else if (id === 'workflow-timelapse')
      this.workflowStartPageController.select(this.workflowStartPageBridge(), 'timelapse');
  }
  /** 顶栏布局下沉后，页面只映射编辑会话状态与业务动作。 */
  @Builder
  private editorTopBar() {
    LumenEditorTopBar({
      isDarkMode: this.isDarkMode,
      projectName: this.editorSession.document.projectName,
      dirty: this.editorSession.dirty,
      savePhase: this.chromeState.projectSavePhase,
      previewUnadjusted: this.previewState.previewUnadjustedColor,
      canUndo: this.chromeState.canUndo,
      canRedo: this.chromeState.canRedo,
      historyLabel: `${this.editorDocumentPageController.historyCursor() + 1}/${this.editorDocumentPageController.historyLength()}`,
      zoomPercent: Math.round(this.editorSession.viewport.zoom * 100),
      onBack: (): void => {
        this.cancelCropDraft(false);
        this.editorProjectLifecycleController.openHome(this.editorProjectLifecycleBridge());
      },
      onUndo: (): void => this.undo(),
      onRedo: (): void => this.redo(),
      onHistory: (): void => { this.chromeState.editorHistoryVisible = !this.chromeState.editorHistoryVisible;
        if (this.chromeState.editorHistoryVisible) this.chromeState.editorInspectorVisible = false; },
      onZoomOut: (): void => this.editorCanvasInteractionController.zoom(this.editorCanvasInteractionBridge(), -0.1),
      onZoomIn: (): void => this.editorCanvasInteractionController.zoom(this.editorCanvasInteractionBridge(), 0.1),
      onFit: (): void => this.editorCanvasInteractionController.reset(this.editorCanvasInteractionBridge()),
      onSave: (): void => this.saveEditorDocument(),
      onExport: (): void => this.openEditorExport(),
      onOpenSettings: (): void => { this.shellState.showSettings = true; },
      onPreviewUnadjusted: (visible: boolean): void => {
        this.previewState.previewUnadjustedColor = visible;
      }
    })
  }
  private editorLayerDisplayItems(): LayerDisplayItem[] {
    return EditorLayerPageViewModel.displayItems(this.editorSession);
  }
  private editEditorLayer(layer: EditorLayer): void {
    this.editorLayerPageController.select(this.editorLayerPageBridge(), layer.id, 'replace');
    if (layer.type === '文字') this.layerCreationPageController.openText(this.layerCreationPageBridge(), true);
    else if (layer.type === '形状') this.layerCreationPageController.openShape(this.layerCreationPageBridge(), true);
    else this.editorLayerPageController.enterRename(this.editorLayerPageBridge());
  }
  /** 图层列表的临时展开和侧滑状态由子组件持有，页面只处理会话动作。 */
  @Builder
  private editorLayersPanel() {
    LumenEditorLayersPanel({
      isDarkMode: this.isDarkMode,
      layers: EditorLayerPageViewModel.displayLayers(this.editorSession),
      selectedLayerIds: EditorSessionService.getSelectedLayerIds(this.editorSession),
      selectedOpacity: EditorPageQuery.selectedOpacityPercent(this.editorSession),
      selectedBlendModeLabel: editorBlendModeLabel(EditorPageQuery.blendMode(this.editorSession, this.editorSession.selectedLayerId)),
      selectedLocked: EditorPageQuery.layerLocked(this.editorSession, this.editorSession.selectedLayerId),
      layerDepth: (layerId: string): number => EditorLayerPageViewModel.depth(this.editorSession, layerId),
      layerSummary: (layer: EditorLayer): string => EditorLayerPageViewModel.summary(this.editorSession, layer),
      layerPreviewUri: (layer: EditorLayer): string => EditorCanvasPageViewModel.basePreviewUri(this.editorSession, layer),
      layerLocked: (layerId: string): boolean => EditorPageQuery.layerLocked(this.editorSession, layerId),
      onAddPixel: (): void => { void this.layerCreationPageController.createBlank(this.layerCreationPageBridge()); },
      onAddImage: (): void => { void this.importPageController.file(this.importPageBridge()); },
      onAddText: (): void => this.layerCreationPageController.openText(this.layerCreationPageBridge()),
      onAddShape: (): void => this.layerCreationPageController.openShape(this.layerCreationPageBridge()),
      onAddAdjustment: (): void => this.editorLayerPageController.createAdjustmentLayer(this.editorLayerPageBridge()),
      onAddGroup: (): void => this.editorLayerPageController.createGroup(this.editorLayerPageBridge()),
      onDelete: (layerId: string): void => this.editorLayerPageController.delete(this.editorLayerPageBridge(), layerId),
      onDuplicate: (layerId: string): void => this.editorLayerPageController.duplicate(this.editorLayerPageBridge(), layerId),
      onSelect: (layerId: string): void => this.selectEditorLayer(layerId),
      onToggleVisible: (layerId: string): void => this.editorLayerPageController.toggleVisibility(this.editorLayerPageBridge(), layerId),
      onToggleLock: (layerId: string): void => this.editorLayerPageController.toggleLock(this.editorLayerPageBridge(), layerId),
      onToggleGroup: (layerId: string): void => this.editorLayerPageController.toggleGroupCollapsed(this.editorLayerPageBridge(), layerId),
      onEdit: (layer: EditorLayer): void => this.editEditorLayer(layer),
      onSelectedOpacityChange: (value: number): void => this.editorLayerPageController.setOpacity(this.editorLayerPageBridge(), this.editorSession.selectedLayerId, value),
      onSelectedOpacityCommit: (): void => this.pushHistory(this.editorSession),
      onCycleSelectedBlendMode: (): void => this.editorLayerPageController.cycleBlendMode(this.editorLayerPageBridge(), this.editorSession.selectedLayerId),
      onRowPan: (layer: EditorLayer, offsetX: number, offsetY: number): boolean => this.editorLayerPageController.finishRowPan(this.editorLayerPageBridge(), layer, offsetX, offsetY)
    })
  }
  /** 独立调色检查器的页面适配层：只做数据投影和动作转发。 */ @Builder
  private editorSelectedAdjustmentPanel() {
    LumenEditorAdjustmentPanel({
      isDarkMode: this.isDarkMode,
      section: this.chromeState.editorAdjustSection,
      curveChannel: this.chromeState.editorCurveChannel,
      toneModelVersion: EditorSessionService.getLayerAdjustments(this.editorSession, this.editorSession.selectedLayerId).toneModelVersion ?? 1,
      hasLegacyAdjustments: this.editorAdjustmentPageController.hasLegacyAdjustments(this.editorAdjustmentPageBridge()),
      showProjectColorMigration: !(this.editorSession.document.colorPipeline?.mode === 'LINEAR_REC2020_F16' &&
        this.editorSession.document.colorPipeline?.version === 2),
      hslChannel: this.chromeState.editorHslChannel,
      gradingZone: this.chromeState.editorColorGradingZone,
      locked: EditorPageQuery.layerLocked(this.editorSession, this.editorSession.selectedLayerId),
      isAdjustmentLayer: EditorPageQuery.selectedIsAdjustment(this.editorSession),
      available: EditorPageQuery.hasSelectedLayer(this.editorSession) &&
        !EditorPageQuery.selectedIsGroup(this.editorSession),
      basicOnly: this.chromeState.editorDockGroup === 'crop',
      valueRevision: this.editorSession.document.documentVersion,
      externalValueRevision: this.chromeState.editorAdjustmentUiNonce, neutralResetRevision: this.chromeState.editorAdjustmentNeutralResetRevision,
      cropLeftValue: this.chromeState.editorCropLeftPercent,
      cropTopValue: this.chromeState.editorCropTopPercent,
      cropRightValue: this.chromeState.editorCropRightPercent,
      cropBottomValue: this.chromeState.editorCropBottomPercent, cropRotationValue: this.chromeState.editorCropRotationDegrees, cropAspectRatioValue: this.chromeState.editorCropAspectRatio,
      histogramBins: this.previewState.histogramBins,
      histogramRedBins: this.previewState.histogramRedBins, histogramGreenBins: this.previewState.histogramGreenBins,
      histogramBlueBins: this.previewState.histogramBlueBins, histogramRedMean: this.previewState.histogramRedMean,
      histogramGreenMean: this.previewState.histogramGreenMean, histogramBlueMean: this.previewState.histogramBlueMean,
      histogramBusy: this.previewState.histogramBusy,
      shadowClippingRatio: this.previewState.histogramShadowClipping,
      highlightClippingRatio: this.previewState.histogramHighlightClipping,
      showShadowClippingWarning: this.chromeState.showShadowClippingWarning,
      showHighlightClippingWarning: this.chromeState.showHighlightClippingWarning,
      previewUnadjusted: this.previewState.previewUnadjustedColor,
      clipEnabled: EditorPageQuery.selectedClipEnabled(this.editorSession),
      clipBaseName: EditorPageQuery.clippingBaseName(this.editorSession),
      canClip: EditorPageQuery.canClipSelectedToBelow(this.editorSession),
      blendModeLabel: editorBlendModeLabel(
        EditorPageQuery.blendMode(this.editorSession, this.editorSession.selectedLayerId)
      ),
      exposureValue: EditorPageQuery.selectedNumber(this.editorSession, 'exposure'), brightnessValue: EditorPageQuery.selectedNumber(this.editorSession, 'brightness'), contrastValue: EditorPageQuery.selectedNumber(this.editorSession, 'contrast'),
      highlightsValue: this.editorAdjustmentPageController.values(this.editorAdjustmentPageBridge()).highlights, shadowsValue: this.editorAdjustmentPageController.values(this.editorAdjustmentPageBridge()).shadows,
      whitesValue: this.editorAdjustmentPageController.values(this.editorAdjustmentPageBridge()).whites, blacksValue: this.editorAdjustmentPageController.values(this.editorAdjustmentPageBridge()).blacks,
      temperatureValue: EditorPageQuery.selectedNumber(this.editorSession, 'temperature'), tintValue: EditorPageQuery.selectedNumber(this.editorSession, 'tint'), vibranceValue: this.editorAdjustmentPageController.values(this.editorAdjustmentPageBridge()).vibrance, saturationValue: EditorPageQuery.selectedNumber(this.editorSession, 'saturation'),
      textureValue: this.editorAdjustmentPageController.values(this.editorAdjustmentPageBridge()).texture, clarityValue: this.editorAdjustmentPageController.values(this.editorAdjustmentPageBridge()).clarity, dehazeValue: this.editorAdjustmentPageController.values(this.editorAdjustmentPageBridge()).dehaze,
      sharpeningValue: this.editorAdjustmentPageController.values(this.editorAdjustmentPageBridge()).sharpening, noiseReductionValue: this.editorAdjustmentPageController.values(this.editorAdjustmentPageBridge()).noiseReduction, vignetteValue: this.editorAdjustmentPageController.values(this.editorAdjustmentPageBridge()).vignette,
      glowValue: EditorPageQuery.selectedNumber(this.editorSession, 'glow'), highlightBloomValue: EditorPageQuery.selectedNumber(this.editorSession, 'highlightBloom'), gradientSmoothingValue: EditorPageQuery.selectedNumber(this.editorSession, 'gradientSmoothing'),
      geometryK1Value: this.editorAdjustmentPageController.values(this.editorAdjustmentPageBridge()).geometryK1, geometryK2Value: this.editorAdjustmentPageController.values(this.editorAdjustmentPageBridge()).geometryK2, geometryK3Value: this.editorAdjustmentPageController.values(this.editorAdjustmentPageBridge()).geometryK3,
      geometryP1Value: this.editorAdjustmentPageController.values(this.editorAdjustmentPageBridge()).geometryP1, geometryP2Value: this.editorAdjustmentPageController.values(this.editorAdjustmentPageBridge()).geometryP2, geometryRedScaleValue: this.editorAdjustmentPageController.values(this.editorAdjustmentPageBridge()).geometryRedScale,
      geometryBlueScaleValue: this.editorAdjustmentPageController.values(this.editorAdjustmentPageBridge()).geometryBlueScale, geometryVignetteAmountValue: this.editorAdjustmentPageController.values(this.editorAdjustmentPageBridge()).geometryVignetteAmount, geometryVignetteFalloffValue: this.editorAdjustmentPageController.values(this.editorAdjustmentPageBridge()).geometryVignetteFalloff, geometryHorizonValue: this.editorAdjustmentPageController.values(this.editorAdjustmentPageBridge()).geometryHorizon,
      geometryVerticalPerspectiveValue: this.editorAdjustmentPageController.values(this.editorAdjustmentPageBridge()).geometryVerticalPerspective, geometryHorizontalPerspectiveValue: this.editorAdjustmentPageController.values(this.editorAdjustmentPageBridge()).geometryHorizontalPerspective,
      geometryScaleValue: this.editorAdjustmentPageController.values(this.editorAdjustmentPageBridge()).geometryScale, layerXValue: EditorPageQuery.selectedNumber(this.editorSession, 'x'), layerYValue: EditorPageQuery.selectedNumber(this.editorSession, 'y'),
      layerScaleValue: EditorPageQuery.selectedNumber(this.editorSession, 'scalePercent'), layerRotationValue: EditorPageQuery.selectedNumber(this.editorSession, 'rotation'),
      values: this.editorAdjustmentPanelValues(),
      onSelectSection: (section: string) => { if (this.chromeState.editorAdjustSection !== section) { this.editorDocumentPageController.cancelInteractiveAdjustment(this.editorDocumentPageBridge()); this.chromeState.editorAdjustSection = section; this.chromeState.editorAdjustmentUiNonce += 1; } },
      onSelectCurveChannel: (channel: string) => { if (this.chromeState.editorCurveChannel !== channel) { this.editorDocumentPageController.cancelInteractiveAdjustment(this.editorDocumentPageBridge()); this.chromeState.editorCurveChannel = channel; this.chromeState.editorAdjustmentUiNonce += 1; } },
      onSelectHslChannel: (channel: string) => { if (this.chromeState.editorHslChannel !== channel) { this.editorDocumentPageController.cancelInteractiveAdjustment(this.editorDocumentPageBridge()); this.chromeState.editorHslChannel = channel; this.chromeState.editorAdjustmentUiNonce += 1; } },
      onConstrainValue: (id: LumenAdjustmentControlId, value: number) => this.editorAdjustmentPageController.constrainValue(this.editorAdjustmentPageBridge(), id, value),
      onUpgradeToneModel: () => this.editorAdjustmentPageController.upgradeToneModel(this.editorAdjustmentPageBridge()),
      onOpenProjectColorMigration: () => { this.chromeState.colorMigrationReference = 'DISPLAY_REFERRED'; this.chromeState.colorMigrationMessage = ''; this.chromeState.showColorMigrationDialog = true; },
      onSelectGradingZone: (zone: string) => { if (this.chromeState.editorColorGradingZone !== zone) { this.editorDocumentPageController.cancelInteractiveAdjustment(this.editorDocumentPageBridge()); this.chromeState.editorColorGradingZone = zone; this.chromeState.editorAdjustmentUiNonce += 1; } },
      onValueChange: (id: LumenAdjustmentControlId, value: number) => {
        if (this.chromeState.editorDockGroup === 'crop') this.ensureCropDraft();
        this.editorAdjustmentPageController.apply(this.editorAdjustmentPageBridge(), id, value);
      },
      onLiveValueChange: (id: LumenAdjustmentControlId, value: number, baseValue: number, begin: boolean) => {
        if (this.editorAdjustmentPageController.requiresSessionDraft(id)) {
          this.editorAdjustmentPageController.previewInteractive(this.editorAdjustmentPageBridge(), id, value, baseValue, begin);
        } else {
          this.editorDocumentPageController.previewInteractiveAdjustment(this.editorDocumentPageBridge(), id, baseValue, value, begin);
        }
      },
      onCommit: (id: LumenAdjustmentControlId, rasterPreviewOnCommit: boolean) => {
        if (this.chromeState.editorDockGroup === 'crop' && this.cropDraftBase !== undefined) {
          this.requestSelectedAdjustmentPreview(0);
        } else {
          this.editorAdjustmentPageController.commit(this.editorAdjustmentPageBridge(), id, rasterPreviewOnCommit,
            this.previewState.interactiveAdjustmentActive);
        }
        this.editorDocumentPageController.settleInteractiveAdjustment(this.editorDocumentPageBridge());
      },
      onInteractivePreview: () => this.editorAdjustmentPageController.requestInteractive(this.editorAdjustmentPageBridge()),
      onFinishLivePreview: () => this.editorDocumentPageController.cancelInteractiveAdjustment(this.editorDocumentPageBridge()),
      onPreviewUnadjusted: (visible: boolean) => { this.previewState.previewUnadjustedColor = visible; },
      onToggleShadowClippingWarning: () => { this.chromeState.showShadowClippingWarning =
        !this.chromeState.showShadowClippingWarning; },
      onToggleHighlightClippingWarning: () => { this.chromeState.showHighlightClippingWarning =
        !this.chromeState.showHighlightClippingWarning; },
      onOpenLut: () => this.editorLibraryPageController.openLutLibrary(this.editorLibraryPageBridge()),
      onClearLut: () => this.editorLibraryPageController.clearSelectedLut(this.editorLibraryPageBridge()),
      onToggleClip: () =>
        this.editorAdjustmentPageController.toggleClipToBelow(this.editorAdjustmentPageBridge()),
      onCycleBlendMode: () => this.editorLayerPageController.cycleBlendMode(
        this.editorLayerPageBridge(), this.editorSession.selectedLayerId
      ),
      onResetSection: () => {
        if (this.chromeState.editorDockGroup === 'crop') this.ensureCropDraft();
        this.editorAdjustmentPageController.resetSection(
          this.editorAdjustmentPageBridge(), this.chromeState.editorDockGroup !== 'crop'
        );
        this.chromeState.editorAdjustmentUiNonce += 1; if (this.chromeState.editorDockGroup === 'crop') this.chromeState.editorCropAspectRatio = 0;
      },
      onResetAll: () => this.editorAdjustmentPageController.resetAll(this.editorAdjustmentPageBridge()),
      onApplyCropRatio: (width: number, height: number) => {
        this.ensureCropDraft(); this.chromeState.editorCropAspectRatio = width > 0 && height > 0 ? width / height : 0;
        this.editorAdjustmentPageController.applyCropRatio(this.editorAdjustmentPageBridge(), width, height); this.chromeState.editorAdjustmentUiNonce += 1;
      },
      onSetCropFree: () => { this.chromeState.editorCropAspectRatio = 0; this.chromeState.editorStatusMessage = '已切换为自由裁切'; },
      onApplyCrop: () => { this.applyCropDraft(true); this.editorAdjustmentPageController.exitCropEditing(this.editorAdjustmentPageBridge()); }, onCancelCrop: () => { this.cancelCropDraft(false); this.editorAdjustmentPageController.exitCropEditing(this.editorAdjustmentPageBridge()); }
    })
  }
  /** 调整与裁切复用同一参数面板；基础专业能力开放后只改变披露层级，不复制渲染链路。 */
  @Builder
  private editorPropertiesPanel() {
    Column() {
      LumenEditorInspectorHeader({ isDarkMode: this.isDarkMode, group: this.chromeState.editorDockGroup,
        onCollapse: (): void => {
          if (this.maskState.showLayerMaskDialog) {
            this.layerMaskPageController.action(this.layerMaskPageBridge(), 'close');
          } else {
            this.chromeState.editorInspectorVisible = false;
          }
        } })
      Scroll() {
        Column() {
          if (this.workflowTakeoverPageController.plan(this.workflowTakeoverPageBridge()) !== undefined) {
            LumenWorkflowTakeoverPanel({ isDarkMode: this.isDarkMode,
              title: this.workflowTakeoverPageController.title(this.workflowTakeoverPageBridge()),
              guidance: this.workflowTakeoverPageController.guidance(this.workflowTakeoverPageBridge()),
              diagnosticsVisible: this.workflowTakeoverPageController.diagnosticsVisible(this.workflowTakeoverPageBridge()),
              supportsSourceBrush: this.sourceFrameBrushController.supports(this.workflowTakeoverPageController.plan(this.workflowTakeoverPageBridge())),
              busy: this.workflowState.workflowInFlight || this.maskState.layerMaskBusy || this.repairState.localRepairBusy || this.sourceFrameState.sourceFrameBrushBusy,
              maskLabel: this.workflowTakeoverPageController.maskActionLabel(this.workflowTakeoverPageBridge()),
              onPrepare: (): void => { void this.workflowTakeoverPageController.prepare(this.workflowTakeoverPageBridge()); },
              onToggleDiagnostics: (): void => this.workflowTakeoverPageController.toggleDiagnostics(this.workflowTakeoverPageBridge()),
              onSourceBrush: (): void => { void this.sourceFrameBrushController.open(this.sourceFrameBrushBridge()); },
              onEditMask: (): void => { void this.workflowTakeoverPageController.editMask(this.workflowTakeoverPageBridge()); },
              onHeal: (): void => { void this.workflowTakeoverPageController.openRepair(this.workflowTakeoverPageBridge(), 'heal'); },
              onClone: (): void => { void this.workflowTakeoverPageController.openRepair(this.workflowTakeoverPageBridge(), 'clone'); },
              onReopenRecipe: (): void => this.workflowStartPageController.reopenSelectedRecipe(this.workflowStartPageBridge()),
              onOpenWorkbench: (): void => this.openSelectedWorkflowWorkbench()
            })
          }
          if (this.maskState.showLayerMaskDialog) this.layerMaskDialog()
          else if (this.chromeState.editorDockGroup === 'local') this.editorLocalToolsPanel()
          else if (this.chromeState.editorDockGroup === 'layers') this.editorLayersPanel()
          else {
            if (this.chromeState.editorDockGroup === 'adjust') {
              LumenEditorAdjustmentToolsPanel({ isDarkMode: this.isDarkMode, hasRawSource: EditorPageQuery.hasRawSource(
                this.editorSession, this.projectState.hasImportedAsset, this.projectState.importedAsset.isRawCandidate),
                canSyncParameters: this.editorLibraryPageController.canSynchronizeParameters(this.editorLibraryPageBridge()),
                onOpenPresets: (): void => this.editorLibraryPageController.openPresets(this.editorLibraryPageBridge()),
                onOpenLut: (): void => this.editorLibraryPageController.openLutLibrary(this.editorLibraryPageBridge()), onOpenSync: (): void =>
                  this.editorLibraryPageController.openParameterSync(this.editorLibraryPageBridge()),
                onOpenRaw: (): void => this.rawDevelopmentPageController.open(this.rawDevelopmentPageBridge()) })
            }
            this.editorSelectedAdjustmentPanel()
          }
        }.width('100%').padding({ left: 14, right: 14, top: 12, bottom: 18 }).alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.TopStart).scrollBar(BarState.Off)
    }
    .width(this.inspectorWidth()).height(Math.max(420, this.chromeState.viewportHeight - 88)).borderRadius(14).zIndex(1)
    .backgroundColor(this.themeTokens().panelElevated).border({ width: 1, color: this.themeTokens().border })
    .shadow({ radius: 10, color: this.themeTokens().shadow, offsetX: 0, offsetY: 4 }).clip(true).position({
      x: Math.max(12, this.chromeState.viewportWidth - this.inspectorWidth() - 12), y: 72 })
  }
  @Builder
  private editorLocalToolsPanel() {
    LumenEditorLocalPanel({
      isDarkMode: this.isDarkMode, selected: EditorPageQuery.hasSelectedLayer(this.editorSession) &&
        !EditorPageQuery.selectedIsGroup(this.editorSession),
      supportsPixelRangeMask: EditorPageQuery.selectedSupportsPixelRangeMask(this.editorSession), hasMask: EditorPageQuery.selectedHasMask(this.editorSession),
      maskEnabled: EditorPageQuery.selectedMaskEnabled(this.editorSession), maskKindLabel: EditorPageQuery.maskKindLabel(this.editorSession),
      onAction: (id: LumenEditorDockActionId): void => this.handleEditorDockAction(id)
    })
  }
  @Builder
  private serviceStatusDialog() {
    LumenServiceStatusDialog({
      isDarkMode: this.isDarkMode,
      modalWidth: this.responsiveModalWidth(600),
      refreshing: this.shellState.remoteAccessRefreshing,
      planLabel: this.remoteAccessPresentation().planLabel,
      statusLabel: this.remoteAccessPresentation().statusLabel,
      status: this.shellState.remoteAccessState.status,
      sourceLabel: this.remoteAccessPresentation().sourceLabel,
      expiryLabel: this.remoteAccessPresentation().expiryLabel,
      configLabel: this.remoteAccessPresentation().configLabel,
      timestampLabel: this.remoteAccessPresentation().timestampLabel,
      analyticsEnabled: this.shellState.analyticsCollectionEnabled,
      detailMessage: this.remoteAccessPresentation().detailMessage,
      gated: this.shellState.remoteAccessGateMessage.length > 0,
      commerceBusy: this.shellState.commerceBusy,
      signedIn: this.shellState.signedInUserId !== '',
      accountLabel: this.shellState.signedInUserId === ''
        ? '' : `已登录 · ${this.shellState.signedInUserId}`,
      commerceConfigured: this.shellState.remoteAccessState.config !== undefined &&
        this.shellState.remoteAccessState.config.commerce.monthlyProductId !== '' &&
        this.shellState.remoteAccessState.config.commerce.yearlyProductId !== '',
      onClose: () => {
        this.shellState.showServiceStatusDialog = false;
        this.shellState.remoteAccessGateMessage = "";
      },
      onAnalyticsChange: (enabled: boolean) => this.setAnalyticsCollectionEnabled(enabled),
      onRefresh: () => {
        void this.refreshRemoteAccess();
      },
      onLogin: () => {
        void this.loginHuaweiAccount();
      },
      onSubscribeMonthly: () => {
        void this.subscribePro('monthly');
      },
      onSubscribeYearly: () => {
        void this.subscribePro('yearly');
      },
      onRestore: () => {
        void this.restoreProPurchases();
      }
    })
  }

  /** 新手引导也通过全局弹层宿主排序，避免在 build() 中维护特殊分支。 */
  @Builder
  private onboardingGuide() {
    OnboardingGuide({
      isDarkMode: this.isDarkMode,
      onFinish: (): void => this.completeOnboardingGuide()
    })
  }

  @Builder
  private contextualFailureDialog() {
    LumenContextualFailureDialog({
      isDarkMode: this.isDarkMode,
      modalWidth: this.responsiveModalWidth(520),
      title: this.shellState.contextualFailureTitle,
      description: this.shellState.contextualFailureDescription,
      feedbackLabel: this.shellState.contextualFailureFeedbackLabel,
      onClose: () => {
        this.shellState.showContextualFailureDialog = false;
      },
      onFeedback: () => this.reportContextualFailure()
    })
  }

  // 产品反馈属于全局能力，不依赖当前是否打开项目。
  @Builder
  private feedbackDialog() {
    LumenFeedbackDialog({
      isDarkMode: this.isDarkMode,
      modalWidth: Math.min(540, Math.max(320, this.chromeState.viewportWidth - 32)),
      feedbackType: this.feedbackState.feedbackType,
      titleText: this.feedbackState.feedbackTitleText,
      descriptionText: this.feedbackState.feedbackDescriptionText,
      contactText: this.feedbackState.feedbackContactText,
      submitMessage: this.feedbackState.feedbackSubmitMessage,
      includeDiagnostics: this.feedbackState.feedbackIncludeDiagnostics,
      attachmentBusy: this.feedbackState.feedbackAttachmentBusy,
      attachments: this.feedbackState.feedbackAttachments,
      pendingCount: this.feedbackState.feedbackPendingCount,
      outboxBusy: this.feedbackState.feedbackOutboxBusy,
      canSubmit: this.feedbackState.feedbackSubmitMessage !== "提交中" &&
        this.feedbackState.feedbackTitleText.trim().length > 0 && this.feedbackState.feedbackDescriptionText.trim().length > 0,
      onClose: () => {
        this.feedbackState.showFeedbackDialog = false;
      },
      onTypeChange: (value: FeedbackType) => this.feedbackPageController.switchType(this.feedbackState, value),
      onTitleChange: (value: string) => {
        this.feedbackState.feedbackTitleText = value;
      },
      onDescriptionChange: (value: string) => {
        this.feedbackState.feedbackDescriptionText = value;
      },
      onContactChange: (value: string) => {
        this.feedbackState.feedbackContactText = value;
      },
      onToggleDiagnostics: () => {
        this.feedbackState.feedbackIncludeDiagnostics = !this.feedbackState.feedbackIncludeDiagnostics;
      },
      onCaptureScreenshot: () => {
        void this.feedbackPageController.captureScreenshot(this.feedbackPageBridge());
      },
      onPickImages: () => {
        void this.feedbackPageController.pickImages(this.feedbackPageBridge());
      },
      onRemoveAttachment: (clientAttachmentId: string) => {
        this.feedbackPageController.removeAttachment(this.feedbackState, clientAttachmentId);
      },
      onFlushOutbox: () => {
        void this.feedbackPageController.flushOutbox(this.feedbackPageBridge(), true);
      },
      onSubmit: () => {
        void this.feedbackPageController.submit(this.feedbackPageBridge());
      }
    })
  }

  @Builder
  private rawDevelopmentDialog() {
    LumenRawDevelopmentDialog({
      isDarkMode: this.isDarkMode,
      modalWidth: this.responsiveModalWidth(940, 56),
      sourceFileName: this.rawDevelopmentPageController.sourceName(),
      adjustedPreviewUri: this.rawDevelopmentPageController.previewUri(this.rawDevelopmentPageBridge()).length === 0
        ? "" : EditorPageQuery.displayImageUri(
          this.rawDevelopmentPageController.previewUri(this.rawDevelopmentPageBridge())),
      neutralPreviewUri: this.rawState.rawDevelopmentNeutralPreviewUri.length === 0
        ? "" : EditorPageQuery.displayImageUri(this.rawState.rawDevelopmentNeutralPreviewUri),
      busy: this.rawState.rawDevelopmentBusy,
      progress: this.rawState.rawDevelopmentProgress,
      previewBusy: this.rawState.rawDevelopmentPreviewBusy,
      previewProgress: this.rawState.rawDevelopmentPreviewProgress,
      highlightClip: this.rawState.rawDevelopmentPreviewHighlightClip,
      clippingText: this.rawDevelopmentPageController.clippingText(this.rawDevelopmentPageBridge()),
      exposure: this.rawState.rawDevelopmentExposure,
      temperature: this.rawState.rawDevelopmentTemperature,
      tint: this.rawState.rawDevelopmentTint,
      highlightProtection: this.rawState.rawDevelopmentHighlightProtection,
      outputFormat: this.rawState.rawDevelopmentOutputFormat,
      supportsTiff: this.rawDevelopmentPageController.supportsTiff(),
      message: this.rawState.rawDevelopmentMessage,
      onClose: () => this.rawDevelopmentPageController.close(this.rawDevelopmentPageBridge()),
      onCancel: () => this.rawDevelopmentPageController.cancel(this.rawDevelopmentPageBridge()),
      onConfirm: () => {
        void this.rawDevelopmentPageController.confirm(this.rawDevelopmentPageBridge());
      },
      onExposureChange: (value: number) => {
        this.rawState.rawDevelopmentExposure = value;
        this.rawDevelopmentPageController.schedulePreview(this.rawDevelopmentPageBridge());
      },
      onTemperatureChange: (value: number) => {
        this.rawState.rawDevelopmentTemperature = value;
        this.rawDevelopmentPageController.schedulePreview(this.rawDevelopmentPageBridge());
      },
      onTintChange: (value: number) => {
        this.rawState.rawDevelopmentTint = value;
        this.rawDevelopmentPageController.schedulePreview(this.rawDevelopmentPageBridge());
      },
      onHighlightProtectionChange: (value: number) => {
        this.rawState.rawDevelopmentHighlightProtection = value;
        this.rawDevelopmentPageController.schedulePreview(this.rawDevelopmentPageBridge());
      },
      onFormatChange: (value: RawOutputFormat) => {
        if (!this.rawState.rawDevelopmentBusy) {
          this.rawState.rawDevelopmentOutputFormat = value;
        }
      }
    })
  }

  @Builder
  private newCanvasDialog() {
    LumenNewCanvasDialog({
      isDarkMode: this.isDarkMode,
      modalWidth: this.responsiveModalWidth(520),
      errorMessage: this.shellState.newCanvasMessage,
      onClose: () => {
        this.shellState.showNewCanvasDialog = false;
      },
      onCreate: (width: number, height: number, profile: string) => {
        this.editorProjectLifecycleController.createBlank(
          this.editorProjectLifecycleBridge(), width, height, profile
        );
      }
    })
  }

  @Builder
  private generalLayerDialog() {
    LumenGeneralLayerDialog({
      isDarkMode: this.isDarkMode,
      modalWidth: this.responsiveModalWidth(640),
      mode: this.layerCreationState.generalLayerDialogMode === 'shape' ? 'shape' : 'text',
      editing: this.layerCreationState.generalLayerEditingId !== '',
      busy: this.layerCreationState.generalLayerBusy,
      message: this.layerCreationState.generalLayerMessage,
      initialDraft: this.layerCreationState.generalLayerDraft,
      initialFontChoices: this.layerCreationState.textLayerFontChoices,
      onClose: () => {
        if (!this.layerCreationState.generalLayerBusy) {
          this.layerCreationState.generalLayerDialogMode = '';
          this.layerCreationState.generalLayerEditingId = '';
        }
      },
      onConfirm: (draft: LumenGeneralLayerDraft) => {
        void this.layerCreationPageController.confirm(this.layerCreationPageBridge(), draft);
      },
      onImportFont: () => this.textFontPageController.importFont(
        this.getUIContext(), this.layerCreationState
      )
    })
  }

  @Builder
  private leaveProjectDialog() {
    LumenLeaveProjectDialog({
      isDarkMode: this.isDarkMode,
      modalWidth: this.responsiveModalWidth(520),
      onContinue: () => {
        this.shellState.showLeaveProjectDialog = false;
      },
      onDiscard: () =>
        this.editorProjectLifecycleController.discardAndOpenHome(this.editorProjectLifecycleBridge()),
      onSave: () => {
        void this.editorProjectLifecycleController.saveAndOpenHome(this.editorProjectLifecycleBridge());
      }
    })
  }


  @Builder
  private deepSpaceInfoDialog() {
    LumenDeepSpaceInfoDialog({
      isDarkMode: this.isDarkMode,
      modalWidth: this.responsiveModalWidth(560),
      onClose: () => {
        this.workflowState.showDeepSpaceInfo = false;
      }
    })
  }

  @Builder
  private deleteProjectDialog() {
    LumenDeleteProjectDialog({
      isDarkMode: this.isDarkMode,
      modalWidth: this.responsiveModalWidth(460),
      busy: this.projectState.projectDeleteBusy,
      onCancel: () => {
        if (!this.projectState.projectDeleteBusy) {
          this.projectState.pendingDeleteProjectId = '';
        }
      },
      onConfirm: () => this.confirmDeleteProject()
    })
  }

  @Builder
  private exportDeliveryDialog() {
    LumenExportDeliveryDialog({
      isDarkMode: this.isDarkMode,
      modalWidth: this.responsiveModalWidth(470),
      projectName: this.editorSession.document.projectName,
      format: this.exportState.lastExportFormat,
      resultWidth: this.exportState.lastExportWidth, resultHeight: this.exportState.lastExportHeight, effectiveBits: this.exportState.lastExportEffectiveBits,
      initialMessage: this.exportState.exportDeliveryMessage,
      onClose: () => {
        this.exportState.showExportDeliveryDialog = false;
      },
      onOpenFile: () => this.canvasExportPageController.viewLast(this.canvasExportPageBridge()),
      onShare: () => this.canvasExportPageController.shareLast(this.canvasExportPageBridge()),
      onSaveToGallery: () => this.canvasExportPageController.saveLastToGallery(this.canvasExportPageBridge()),
      onReportFailure: (title: string, description: string) => {
        this.feedbackPageController.openIssue(this.feedbackState, title, description, 'importExport');
      }
    })
  }

  @Builder
  private editorExportDialog() {
    LumenEditorExportDialog({
      isDarkMode: this.isDarkMode,
      modalWidth: this.responsiveModalWidth(620),
      projectName: this.editorSession.document.projectName,
      documentSizeText: EditorPageQuery.documentSizeText(this.editorSession),
      documentWidth: this.editorSession.document.width, documentHeight: this.editorSession.document.height,
      previewUri: this.getExportPreviewUri() === '' ? '' : EditorPageQuery.displayImageUri(this.getExportPreviewUri()),
      hasRenderableImage: EditorPageQuery.hasRenderableImage(this.editorSession),
      hasGeometryAdjustment: EditorPageQuery.hasVisibleGeometryAdjustment(this.editorSession),
      exporting: this.exportState.isExporting,
      progress: this.exportState.exportProgress,
      progressMessage: this.exportState.exportProgressMessage,
      cancelRequested: this.exportState.exportCancelRequested,
      initialDraft: createLumenEditorExportDraft(
        this.exportState.exportFormat,
        this.exportState.exportQuality,
        this.exportState.exportTransparentBackground,
        this.exportState.exportKeepMetadata,
        this.exportState.exportColorProfile,
        this.exportState.exportOutputSharpening
      ),
      onClose: () => { if (!this.exportState.isExporting) this.exportState.showExportDialog = false; },
      onCancelExport: () => this.canvasExportPageController.cancel(this.canvasExportPageBridge()),
      onConfirm: (draft: LumenEditorExportDraft) => this.canvasExportPageController.confirm(this.canvasExportPageBridge(), draft)
    })
  }

  /** 预设库只做状态接线，仓库读写仍由页面控制器处理。 */
  @Builder
  private adjustmentPresetDialog() {
    LumenAdjustmentPresetDialog({
      isDarkMode: this.isDarkMode,
      modalWidth: this.responsiveModalWidth(560),
      modalHeight: this.responsiveModalHeight(660, 48),
      nameDraft: this.chromeState.adjustmentPresetName,
      presets: this.chromeState.adjustmentPresets,
      busy: this.chromeState.adjustmentPresetBusy,
      message: this.chromeState.adjustmentPresetMessage,
      onClose: (): void => { this.chromeState.showAdjustmentPresetDialog = false; },
      onNameDraftChange: (value: string): void => { this.chromeState.adjustmentPresetName = value; },
      onSave: (): void => this.editorLibraryPageController.savePreset(this.editorLibraryPageBridge()),
      onImport: (): void => { void this.editorLibraryPageController.importPreset(this.editorLibraryPageBridge()); },
      onApply: (presetId: string): void => this.editorLibraryPageController.applyPreset(this.editorLibraryPageBridge(), presetId),
      onExport: (presetId: string): void => {
        void this.editorLibraryPageController.exportPreset(this.editorLibraryPageBridge(), presetId);
      },
      onDelete: (presetId: string): void => this.editorLibraryPageController.deletePreset(this.editorLibraryPageBridge(), presetId)
    })
  }

  /** LUT 库组件不接触文件选择器，只回传导入和应用意图。 */
  @Builder
  private lutLibraryDialog() {
    LumenLutLibraryDialog({
      isDarkMode: this.isDarkMode,
      modalWidth: this.responsiveModalWidth(580),
      luts: this.chromeState.cubeLuts,
      selectedLutId: this.editorLibraryPageController.selectedLut(this.editorLibraryPageBridge())?.lutId ?? "",
      busy: this.chromeState.lutBusy,
      message: this.chromeState.lutMessage,
      onClose: (): void => { if (!this.chromeState.lutBusy) this.chromeState.showLutDialog = false; },
      onImport: (): void => { void this.editorLibraryPageController.importCubeLut(this.editorLibraryPageBridge()); },
      onApply: (lut: CubeLutDescriptor): void => this.editorLibraryPageController.applyCubeLut(this.editorLibraryPageBridge(), lut)
    })
  }

  /** 同组同步弹窗只选择类别，真正的图层同步由页面服务编排完成。 */
  @Builder
  private parameterSyncDialog() {
    LumenParameterSyncDialog({
      isDarkMode: this.isDarkMode,
      modalWidth: this.responsiveModalWidth(600),
      sourceLayerName: EditorPageQuery.layerName(this.editorSession, this.editorSession.selectedLayerId),
      selection: this.chromeState.parameterSyncSelection,
      targets: this.editorLibraryPageController.parameterSyncTargets(this.editorLibraryPageBridge()),
      message: this.chromeState.parameterSyncMessage,
      onClose: (): void => { this.chromeState.showParameterSyncDialog = false; },
      onToggleCategory: (id: LumenParameterSyncCategoryId): void =>
        this.editorLibraryPageController.toggleParameterSyncCategory(this.editorLibraryPageBridge(), id),
      onToggleTarget: (layerId: string): void =>
        this.editorLibraryPageController.toggleParameterSyncTarget(this.editorLibraryPageBridge(), layerId),
      onApply: (): void => this.editorLibraryPageController.applyParameterSync(this.editorLibraryPageBridge())
    })
  }

  @Builder
  private selectionBrushDialog() {
    LumenSelectionBrushDialog({
      isDarkMode: this.isDarkMode,
      modalWidth: Math.min(1100, this.selectionToolController.selectionToolViewport(this.selectionToolBridge()).previewWidth + 362),
      previewWidth: this.selectionToolController.selectionToolViewport(this.selectionToolBridge()).previewWidth,
      previewHeight: this.selectionToolController.selectionToolViewport(this.selectionToolBridge()).previewHeight,
      imageUri: EditorPageQuery.displayImageUri(EditorPageQuery.selectedAssetUri(this.editorSession)),
      imageWidth: this.selectionState.selectionBrushImageWidth,
      imageHeight: this.selectionState.selectionBrushImageHeight,
      renderedWidth: this.selectionToolController.selectionToolViewport(this.selectionToolBridge()).renderedWidth,
      renderedHeight: this.selectionToolController.selectionToolViewport(this.selectionToolBridge()).renderedHeight,
      imageOffsetX: this.selectionToolController.selectionToolViewport(this.selectionToolBridge()).offsetX,
      imageOffsetY: this.selectionToolController.selectionToolViewport(this.selectionToolBridge()).offsetY,
      tool: this.selectionState.selectionBrushTool,
      combineMode: this.selectionState.selectionCombineMode,
      feather: this.selectionState.selectionFeather,
      brushRadius: this.selectionState.selectionBrushRadius,
      brushHardness: this.selectionState.selectionBrushHardness,
      brushFlow: this.selectionState.selectionBrushFlow,
      useSelection: this.selectionState.selectionBrushUseSelection,
      brushRed: this.selectionState.selectionBrushRed,
      brushGreen: this.selectionState.selectionBrushGreen,
      brushBlue: this.selectionState.selectionBrushBlue,
      busy: this.selectionState.selectionBrushBusy,
      cancellable: this.selectionToolController.cancellable(),
      progress: this.selectionState.selectionBrushProgress,
      phase: this.selectionState.selectionBrushPhase,
      message: this.selectionState.selectionBrushMessage,
      selectionOperationCount: this.editorSession.document.selection === undefined
        ? -1 : this.editorSession.document.selection.operations.length,
      shapeActive: this.selectionState.selectionShapeActive,
      shapeLeft: this.selectionToolController.selectionShapePreviewRect(this.selectionToolBridge()).left,
      shapeTop: this.selectionToolController.selectionShapePreviewRect(this.selectionToolBridge()).top,
      shapeWidth: this.selectionToolController.selectionShapePreviewRect(this.selectionToolBridge()).width,
      shapeHeight: this.selectionToolController.selectionShapePreviewRect(this.selectionToolBridge()).height,
      polygonPoints: this.selectionState.selectionPolygonPreviewPoints,
      cursorVisible: this.selectionState.selectionBrushCursorVisible,
      cursorX: this.selectionState.selectionBrushCursorX,
      cursorY: this.selectionState.selectionBrushCursorY,
      onClose: () => this.selectionToolController.closeSelectionBrushEditor(this.selectionToolBridge()),
      onCancelTask: () => this.selectionToolController.cancelSelectionBrushTask(this.selectionToolBridge()),
      onPreviewTouch: (event: TouchEvent) => this.selectionToolController.handleSelectionBrushTouch(this.selectionToolBridge(), event),
      onToolChange: (tool: string) => this.selectionToolController.selectSelectionBrushTool(this.selectionToolBridge(), tool),
      onCombineModeChange: (mode: SelectionCombineMode) => { this.selectionState.selectionCombineMode = mode; },
      onNumberChange: (id: LumenSelectionBrushNumberId, value: number) =>
        this.selectionToolController.updateSelectionBrushNumber(this.selectionToolBridge(), id, value),
      onFinishPolygon: () => this.selectionToolController.finishPolygonSelection(this.selectionToolBridge()),
      onUndoPolygonPoint: () => {
        const next = this.selectionState.selectionPolygonPreviewPoints.slice();
        next.pop();
        this.selectionState.selectionPolygonPreviewPoints = next;
      },
      onInvertSelection: () => this.selectionToolController.invertActiveSelection(this.selectionToolBridge()),
      onClearSelection: () => this.selectionToolController.clearActiveSelection(this.selectionToolBridge()),
      onColorChange: (red: number, green: number, blue: number) => {
        this.selectionState.selectionBrushRed = red;
        this.selectionState.selectionBrushGreen = green;
        this.selectionState.selectionBrushBlue = blue;
      },
      onUseSelectionChange: (enabled: boolean) => { this.selectionState.selectionBrushUseSelection = enabled; }
    })
  }

  @Builder
  private localRepairDialog() {
    LumenLocalRepairDialog({
      isDarkMode: this.isDarkMode,
      modalWidth: Math.min(1060, this.localRepairToolController.viewport(this.localRepairToolBridge()).previewWidth + 332),
      previewWidth: this.localRepairToolController.viewport(this.localRepairToolBridge()).previewWidth,
      previewHeight: this.localRepairToolController.viewport(this.localRepairToolBridge()).previewHeight,
      imageUri: EditorPageQuery.displayImageUri(EditorPageQuery.selectedAssetUri(this.editorSession)),
      imageWidth: this.repairState.localRepairImageWidth,
      imageHeight: this.repairState.localRepairImageHeight,
      renderedWidth: this.localRepairToolController.viewport(this.localRepairToolBridge()).renderedWidth,
      renderedHeight: this.localRepairToolController.viewport(this.localRepairToolBridge()).renderedHeight,
      imageOffsetX: this.localRepairToolController.viewport(this.localRepairToolBridge()).offsetX,
      imageOffsetY: this.localRepairToolController.viewport(this.localRepairToolBridge()).offsetY,
      mode: this.repairState.localRepairMode === 'clone' ? 'clone' : 'heal',
      busy: this.repairState.localRepairBusy,
      cancellable: this.localRepairToolController.cancellable(),
      progress: this.repairState.localRepairProgress,
      phase: this.repairState.localRepairPhase,
      message: this.repairState.localRepairMessage,
      pickingSource: this.repairState.localRepairPickingSource,
      sourceReady: this.repairState.localRepairSourceReady,
      sourceX: this.repairState.localRepairSourceX,
      sourceY: this.repairState.localRepairSourceY,
      sourcePreviewX: editorToolPreviewPoint(
        this.localRepairToolController.viewport(this.localRepairToolBridge()), this.repairState.localRepairSourceX, this.repairState.localRepairSourceY
      ).x,
      sourcePreviewY: editorToolPreviewPoint(
        this.localRepairToolController.viewport(this.localRepairToolBridge()), this.repairState.localRepairSourceX, this.repairState.localRepairSourceY
      ).y,
      cursorVisible: this.repairState.localRepairCursorVisible,
      cursorX: this.repairState.localRepairCursorX,
      cursorY: this.repairState.localRepairCursorY,
      brushPreviewDiameter: Math.max(10,
        this.repairState.localRepairBrushRadius * 2 * this.localRepairToolController.viewport(this.localRepairToolBridge()).scale),
      brushRadius: this.repairState.localRepairBrushRadius,
      brushHardness: this.repairState.localRepairBrushHardness,
      brushOpacity: this.repairState.localRepairBrushOpacity,
      onClose: () => this.localRepairToolController.close(this.localRepairToolBridge()),
      onCancelTask: () => this.localRepairToolController.cancel(this.localRepairToolBridge()),
      onPreviewTouch: (event: TouchEvent) => this.localRepairToolController.handleTouch(this.localRepairToolBridge(), event),
      onModeChange: (mode: LumenLocalRepairMode) => this.localRepairToolController.setMode(this.localRepairToolBridge(), mode),
      onBeginSourcePick: () => this.localRepairToolController.beginSourcePick(this.localRepairToolBridge()),
      onNumberChange: (id: LumenLocalRepairNumberId, value: number) =>
        this.localRepairToolController.updateNumber(this.localRepairToolBridge(), id, value)
    })
  }

  @Builder
  private sourceFrameBrushDialog() {
    LumenSourceFrameBrushDialog({
      isDarkMode: this.isDarkMode,
      modalWidth: Math.min(1120, this.sourceFrameBrushController.viewport(this.sourceFrameBrushBridge()).previewWidth + 352),
      previewWidth: this.sourceFrameBrushController.viewport(this.sourceFrameBrushBridge()).previewWidth,
      previewHeight: this.sourceFrameBrushController.viewport(this.sourceFrameBrushBridge()).previewHeight,
      imageUri: EditorPageQuery.displayImageUri(this.sourceFrameState.sourceFrameBrushStagedUri),
      imageWidth: this.sourceFrameState.sourceFrameBrushImageWidth,
      imageHeight: this.sourceFrameState.sourceFrameBrushImageHeight,
      renderedWidth: this.sourceFrameBrushController.viewport(this.sourceFrameBrushBridge()).renderedWidth,
      renderedHeight: this.sourceFrameBrushController.viewport(this.sourceFrameBrushBridge()).renderedHeight,
      imageOffsetX: this.sourceFrameBrushController.viewport(this.sourceFrameBrushBridge()).offsetX,
      imageOffsetY: this.sourceFrameBrushController.viewport(this.sourceFrameBrushBridge()).offsetY,
      imageScale: this.sourceFrameBrushController.viewport(this.sourceFrameBrushBridge()).scale,
      busy: this.sourceFrameState.sourceFrameBrushBusy,
      cancellable: this.sourceFrameBrushController.cancellable(),
      progress: this.sourceFrameState.sourceFrameBrushProgress,
      phase: this.sourceFrameState.sourceFrameBrushPhase,
      message: this.sourceFrameState.sourceFrameBrushMessage,
      sources: this.sourceFrameState.sourceFrameBrushSources,
      selectedAssetId: this.sourceFrameState.sourceFrameBrushSelectedAssetId,
      strokeCount: this.sourceFrameState.sourceFrameBrushStrokeCount,
      cursorVisible: this.sourceFrameState.sourceFrameBrushCursorVisible,
      cursorX: this.sourceFrameState.sourceFrameBrushCursorX,
      cursorY: this.sourceFrameState.sourceFrameBrushCursorY,
      brushRadius: this.sourceFrameState.sourceFrameBrushRadius,
      brushHardness: this.sourceFrameState.sourceFrameBrushHardness,
      brushFlow: this.sourceFrameState.sourceFrameBrushFlow,
      useSelection: this.sourceFrameState.sourceFrameBrushUseSelection,
      onClose: () => this.sourceFrameBrushController.close(this.sourceFrameBrushBridge()),
      onCancelTask: () => this.sourceFrameBrushController.cancel(this.sourceFrameBrushBridge()),
      onPreviewTouch: (event: TouchEvent) => this.sourceFrameBrushController.handleTouch(this.sourceFrameBrushBridge(), event),
      onSelectSource: (selected: SourceFrameBrushSource) =>
        this.sourceFrameBrushController.selectSource(this.sourceFrameBrushBridge(), selected),
      onNumberChange: (id: LumenSourceFrameBrushNumberId, value: number) =>
        this.sourceFrameBrushController.updateNumber(this.sourceFrameBrushBridge(), id, value),
      onUseSelectionChange: (enabled: boolean) => { this.sourceFrameState.sourceFrameBrushUseSelection = enabled; },
      onUndo: () => this.sourceFrameBrushController.undo(this.sourceFrameBrushBridge()),
      onCommit: () => this.sourceFrameBrushController.commit(this.sourceFrameBrushBridge())
    })
  }

  @Builder
  private layerMaskDialog() {
    LumenLayerMaskDialog({
      isDarkMode: this.isDarkMode,
      panelHeight: Math.max(420, this.chromeState.viewportHeight - 110),
      busy: this.maskState.layerMaskBusy,
      message: this.maskState.layerMaskMessage,
      maskDensity: EditorPageQuery.selectedMaskDensity(this.editorSession),
      maskEnabled: EditorPageQuery.selectedMaskEnabled(this.editorSession),
      paintMode: this.maskState.layerMaskPaintMode,
      combineMode: this.maskState.layerMaskCombineMode,
      brushRadius: this.maskState.layerMaskBrushRadius,
      brushHardness: this.maskState.layerMaskBrushHardness,
      brushFlow: this.maskState.layerMaskBrushFlow,
      gradientMode: this.maskState.layerMaskGradientMode,
      gradientHardness: this.maskState.layerMaskGradientHardness,
      supportsPixelRange: EditorPageQuery.selectedSupportsPixelRangeMask(this.editorSession),
      semanticRunning: this.layerMaskPageController.semanticRunning(),
      semanticProgress: this.maskState.layerMaskSemanticProgress,
      skySensitivity: this.maskState.layerMaskSkySensitivity,
      skyFeather: this.maskState.layerMaskSkyFeather,
      skyEdgeProtection: this.maskState.layerMaskSkyEdgeProtection,
      starSensitivity: this.maskState.layerMaskStarSensitivity,
      starRadius: this.maskState.layerMaskStarRadius,
      starMinimumBrightness: this.maskState.layerMaskStarMinimumBrightness,
      luminanceMinimum: this.maskState.layerMaskLuminanceMinimum,
      luminanceMaximum: this.maskState.layerMaskLuminanceMaximum,
      luminanceFeather: this.maskState.layerMaskLuminanceFeather,
      targetRed: this.maskState.layerMaskTargetRed,
      targetGreen: this.maskState.layerMaskTargetGreen,
      targetBlue: this.maskState.layerMaskTargetBlue,
      colorTolerance: this.maskState.layerMaskColorTolerance,
      colorFeather: this.maskState.layerMaskColorFeather,
      hasCopiedMask: this.maskState.hasCopiedLayerMask,
      overlayVisible: this.maskState.layerMaskOverlayVisible,
      onAction: (action: LumenLayerMaskAction) => this.layerMaskPageController.action(this.layerMaskPageBridge(), action),
      onPaintModeChange: (mode: string) => {
        this.layerMaskPageController.setPaintMode(this.layerMaskPageBridge(), mode);
      },
      onCombineModeChange: (mode: string) => {
        this.maskState.layerMaskCombineMode = mode;
      },
      onParameterChange: (id: LumenLayerMaskParameterId, value: number) => {
        this.layerMaskPageController.parameter(this.layerMaskPageBridge(), id, value);
      },
      onDensityChange: (value: number) => this.layerMaskPageController.setDensity(this.layerMaskPageBridge(), value),
      onDensityCommit: () => this.layerMaskPageController.commitDensity(this.layerMaskPageBridge()),
      onGradientHardnessCommit: () =>
        this.layerMaskPageController.commitGradientHardness(this.layerMaskPageBridge()),
      onOverlayVisibleChange: (visible: boolean) => { this.maskState.layerMaskOverlayVisible = visible; }
    })
  }

  @Builder
  private batchExportDialog() {
    LumenBatchExportDialog({
      isDarkMode: this.isDarkMode,
      modalWidth: this.responsiveModalWidth(900, 40),
      modalHeight: this.responsiveModalHeight(650, 40),
      busy: this.batchState.batchExportBusy,
      message: this.batchState.batchExportMessage,
      projects: this.projectState.projectSummaries,
      selectedProjectIds: this.batchState.batchExportSelectedProjectIds,
      queues: this.batchState.batchExportQueues,
      format: this.batchState.batchExportFormat,
      quality: this.batchState.batchExportQuality,
      transparentBackground: this.exportState.exportTransparentBackground,
      keepMetadata: this.exportState.exportKeepMetadata,
      onClose: () => { this.batchState.showBatchExportDialog = false; },
      onRefresh: () => this.batchExportPageController.refresh(this.batchExportPageBridge()),
      onStart: () => { void this.batchExportPageController.start(this.batchExportPageBridge()); },
      onSelectedProjectIdsChange: (ids: string[]) => { this.batchState.batchExportSelectedProjectIds = ids; },
      onFormatChange: (format: CanvasExportFormat) => { this.batchState.batchExportFormat = format; },
      onQualityChange: (quality: number) => { this.batchState.batchExportQuality = quality; },
      onTransparentBackgroundChange: (enabled: boolean) => { this.exportState.exportTransparentBackground = enabled; },
      onKeepMetadataChange: (enabled: boolean) => { this.exportState.exportKeepMetadata = enabled; },
      onQueueAction: (action: LumenBatchExportQueueAction, queueId: string) =>
        this.batchExportPageController.handleQueueAction(this.batchExportPageBridge(), action, queueId)
    })
  }

}
