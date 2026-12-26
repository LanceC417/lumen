import { StartupWindow } from './StartupWindow';
import { resolveLumenTheme } from '../constants/LumenTheme';
import { AbilityConstant, errorManager, UIAbility, Want } from '@kit.AbilityKit';
import { Configuration } from '@ohos.app.ability.Configuration';
import { deviceInfo } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import { WorkflowJobService } from '../services/workflow/WorkflowJobService';
import { BackendService } from '../services/backend/BackendService';
import { BatchExportService } from '../services/render/BatchExportService';
import { WorkflowResultDeliveryService } from '../services/workflow/WorkflowResultDeliveryService';
import { ProjectWorkflowLifecycleService } from '../services/project/ProjectWorkflowLifecycleService';
import { RawPreviewService } from '../services/raw/RawPreviewService';
import { NativeRawEngineService } from '../services/raw/NativeRawEngineService';
import { EditorHistogramService } from '../services/render/EditorHistogramService';
import { F16TileCacheService } from '../services/render/F16TileCacheService';
import { ContinuationService } from '../services/continuation/ContinuationService';
import { LUMEN_CONTINUATION_EVENT } from '../services/continuation/ContinuationMath';
import { ExternalImportService } from '../services/import/ExternalImportService';
import { LUMEN_EXTERNAL_IMPORT_EVENT } from '../services/import/ExternalImportMath';
import { AnalyticsOutboxService } from '../services/backend/AnalyticsOutboxService';
import { AnalyticsDeviceType } from '../services/backend/AnalyticsEventMath';
import { RemoteAccessRepositoryService } from '../services/backend/RemoteAccessRepositoryService';
import { CrashRecoveryService } from '../services/project/CrashRecoveryService';
import { WorkflowNativeSmokeService } from '../services/dev/WorkflowNativeSmokeService';
import { AppPreferencesService } from '../services/settings/AppPreferencesService';

const LOG_DOMAIN = 0x0001;
const LOG_TAG = 'LumenEntry';
// 应用偏好在首页首帧前恢复；只在“跟随系统”时接受设备颜色变化。
const STORAGE_KEY_DARK_MODE = 'lumenIsDarkMode';
const PRODUCT_DEFAULT_DARK_MODE = true;
const APP_VERSION = '0.2.0';

// EntryAbility 负责应用启动和窗口生命周期。编辑引擎初始化不要放在这里，
// 这样启动更快，也方便后续单独测试 RAW 和渲染模块。
//
// UI 主题与照片色彩管线相互独立，不因界面外观改变工作像素。
export default class EntryAbility extends UIAbility {
  onWindowStageDestroy(): void {
    this.startupWindow.dispose();
  }

  private startupWindow: StartupWindow = new StartupWindow();
  // 持有主窗口引用，便于 onConfigurationUpdate 时刷新系统栏配色。
  private mainWindow: window.Window | null = null;
  // WindowStage 取得主窗口不代表 ArkUI 内容已经挂载。模拟器会在 uiContent 为空时
  // 拒绝设置窗口背景，因此必须等 loadContent 成功后再应用窗口主题。
  private pageContentLoaded: boolean = false;
  private runtimeErrorObserverId: number = -1;

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    // 启动时优先初始化本地原生能力挂接，避免进入页面后再做一次性探测。
    AppPreferencesService.initialize(this.context);
    this.configureBackendEndpoint();
    this.registerRuntimeErrorObserver();
    void this.startAnalyticsSession();
    ExternalImportService.recoverPendingReceipts(this.context);
    try {
      NativeRawEngineService.cleanupAbandonedOutputs(this.context.cacheDir);
      EditorHistogramService.cleanupAbandonedWarningOverlays(this.context.cacheDir);
      F16TileCacheService.cleanupAbandoned(this.context);
    } catch (_error) {
      // 缓存回收失败不阻断启动；下一次受管任务仍会再次执行安全清理。
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'Managed image cache cleanup deferred [cache_cleanup_deferred]');
    }
    const continuationRestored = this.restoreContinuationIfPresent(want, false);
    if (!continuationRestored) {
      this.receiveExternalImportIfPresent(want, false);
    }
    this.context.setMissionContinueState(AbilityConstant.ContinueState.ACTIVE).then(() => {
      hilog.info(LOG_DOMAIN, LOG_TAG, 'Mission continuation enabled');
    }).catch((_error: Error) => {
      // 不支持自由流转的系统版本仍可正常使用本地编辑。
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'Mission continuation is unavailable [continuation_unavailable]');
    });
    try {
      // 把进程异常中断的真实工作流作业恢复为可继续状态，保留其落盘 checkpoint。
      WorkflowJobService.recoverInterruptedJobs(this.context);
    } catch (_error) {
      // 恢复失败不能阻断主编辑器启动；损坏记录会由工作流仓储隔离。
      hilog.error(LOG_DOMAIN, LOG_TAG, 'Failed to recover workflow jobs [workflow_recovery_failed]');
    }
    try {
      // 批量导出同样以本地队列为准：启动时校验已完成输出，并恢复异常中断的待处理项。
      BatchExportService.listQueues(this.context);
    } catch (_error) {
      hilog.error(LOG_DOMAIN, LOG_TAG, 'Failed to recover batch exports [batch_recovery_failed]');
    }
    this.reconcileWorkflowStorage();
    WorkflowNativeSmokeService.startIfRequested(this.context, want);
    hilog.info(LOG_DOMAIN, LOG_TAG, 'Lumen ability created');
  }

  // 系统配置回调也包含应用主动切换；由偏好策略决定是否采用系统主题，避免互相覆盖。
  onConfigurationUpdate(_newConfig: Configuration): void {
    AppPreferencesService.refreshSystemTheme();
    const isDark = AppStorage.get<boolean>(STORAGE_KEY_DARK_MODE) ?? PRODUCT_DEFAULT_DARK_MODE;
    this.applySystemBarTheme(isDark);
    hilog.info(LOG_DOMAIN, LOG_TAG, 'Configuration updated, product dark mode: %{public}s', String(isDark));
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    // 不记录分享 URI 或 WantParams，避免用户文件路径进入运行日志。
    hilog.info(LOG_DOMAIN, LOG_TAG, 'Lumen ability received a new Want [want_received]');
    const continuationRestored = this.restoreContinuationIfPresent(want, true);
    if (!continuationRestored) {
      this.receiveExternalImportIfPresent(want, true);
    }
    WorkflowNativeSmokeService.startIfRequested(this.context, want);
  }

  onContinue(wantParam: Record<string, Object>): AbilityConstant.OnContinueResult {
    const result = ContinuationService.prepareContinuation(this.context, wantParam);
    if (!result.accepted) {
      hilog.error(LOG_DOMAIN, LOG_TAG, 'Continuation rejected [continuation_rejected]');
      return AbilityConstant.OnContinueResult.REJECT;
    }
    hilog.info(LOG_DOMAIN, LOG_TAG, 'Continuation snapshot ready [continuation_ready]');
    return AbilityConstant.OnContinueResult.AGREE;
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    this.startupWindow.begin(windowStage);
    this.configureMainWindow(windowStage);

    // 首页只是轻量壳层。RAW 和渲染引擎这类重模块应在用户打开或创建项目后再懒加载。
    windowStage.loadContent('pages/Index', (error) => {
      this.startupWindow.contentLoaded(windowStage, !error.code);
      if (error.code) {
        hilog.error(LOG_DOMAIN, LOG_TAG, 'Failed to load index page [page_load_failed]');
        return;
      }

      this.pageContentLoaded = true;
      this.applySystemBarTheme(AppStorage.get<boolean>(STORAGE_KEY_DARK_MODE) ?? PRODUCT_DEFAULT_DARK_MODE);
      hilog.info(LOG_DOMAIN, LOG_TAG, 'Index page loaded');
    });
  }

  onBackground(): void {
    // 不等待页面 1.2 秒防抖：系统进入后台时立刻原子落盘最新项目，降低进程被回收时丢失最后一步的风险。
    try {
      const saved = ContinuationService.flushActiveSession(this.context);
      hilog.info(LOG_DOMAIN, LOG_TAG, 'Background project flush completed: %{public}s', String(saved));
    } catch (_error) {
      // 后台保存失败不结束进程；页面定时保存与下次前台操作仍会继续重试。
      hilog.error(LOG_DOMAIN, LOG_TAG, 'Background project flush failed [project_flush_failed]');
    }
    try {
      void AnalyticsOutboxService.flush(this.context);
    } catch (_error) {
    }
  }

  onDestroy(): void {
    this.startupWindow.dispose();
    this.unregisterRuntimeErrorObserver();
    try {
      // 预览属于可再生缓存；Ability 销毁时取消仍在执行的 RAW 预览并清理临时 PNG。
      RawPreviewService.clearCache(this.context);
    } catch (_error) {
    }
    hilog.info(LOG_DOMAIN, LOG_TAG, 'Lumen ability destroyed');
  }

  private configureMainWindow(windowStage: window.WindowStage): void {
    // 启动时统一系统栏与底色，避免横屏和不同主题下出现窗口边缘视觉抖动。
    const isDarkMode = AppStorage.get<boolean>(STORAGE_KEY_DARK_MODE) ?? PRODUCT_DEFAULT_DARK_MODE;
    windowStage.getMainWindow((error, mainWindow) => {
      if (error.code) {
        hilog.error(LOG_DOMAIN, LOG_TAG, 'Failed to get main window [main_window_unavailable]');
        return;
      }

      this.mainWindow = mainWindow;
      if (this.pageContentLoaded) {
        this.applySystemBarTheme(isDarkMode);
      }
    });
  }

  private enterImmersiveFullScreen(mainWindow: window.Window): void {
    // setWindowLayoutFullScreen 只让内容延伸到系统栏区域，不会主动隐藏状态栏。
    // Lumen 是专业编辑器工作区，进入应用后应完整占用屏幕，因此这里同步隐藏状态栏和导航栏。
    const hiddenSystemBars: Array<'status' | 'navigation'> = [];
    mainWindow.setWindowLayoutFullScreen(true).then(() => {
      hilog.info(LOG_DOMAIN, LOG_TAG, 'Window layout full screen enabled');
      return mainWindow.setWindowSystemBarEnable(hiddenSystemBars);
    }).then(() => {
      hilog.info(LOG_DOMAIN, LOG_TAG, 'System bars hidden for immersive editor shell');
    }).catch((_layoutError: Error) => {
      hilog.error(LOG_DOMAIN, LOG_TAG, 'Failed to enter immersive full screen [immersive_layout_failed]');
    });
  }

  // 系统栏跟随主题刷新；深浅切换时不重新拿窗口，复用启动时缓存的主窗口。
  private applySystemBarTheme(isDarkMode: boolean): void {
    if (this.mainWindow === null || !this.pageContentLoaded) {
      return;
    }
    const theme = resolveLumenTheme(isDarkMode);
    // 启动图退出、页面首帧尚未提交或系统切换主题时，窗口自身底色必须与
    // ArkUI 根容器一致，否则深色模式会短暂露出系统默认白底。
    try {
      this.mainWindow.setWindowBackgroundColor(theme.background);
    } catch (_error) {
      hilog.error(LOG_DOMAIN, LOG_TAG, 'Failed to apply window background [window_background_failed]');
    }
    this.enterImmersiveFullScreen(this.mainWindow);
    // setWindowSystemBarProperties 在参数异常时可能同步抛错，包裹 try/catch 避免阻塞主题切换流程。
    try {
      this.mainWindow.setWindowSystemBarProperties({
        statusBarColor: theme.topBar,
        navigationBarColor: theme.statusBar,
        statusBarContentColor: theme.textPrimary,
        navigationBarContentColor: theme.textPrimary
      });
    } catch (_error) {
      hilog.error(LOG_DOMAIN, LOG_TAG, 'Failed to apply system bar theme [system_bar_theme_failed]');
    }
  }

  private configureBackendEndpoint(): void {
    try {
      const endpoint = this.context.resourceManager.getStringByNameSync('backend_base_url');
      BackendService.configureBaseUrl(endpoint);
      hilog.info(LOG_DOMAIN, LOG_TAG, 'Backend endpoint configured: %{public}s', String(endpoint.trim() !== ''));
    } catch (_error) {
      BackendService.configureBaseUrl('');
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'Backend endpoint is unavailable; feedback will use the local outbox');
    }
  }

  private analyticsDeviceType(): AnalyticsDeviceType {
    if (deviceInfo.deviceType === 'tablet') {
      return 'pad';
    }
    return 'unknown';
  }

  private async startAnalyticsSession(): Promise<void> {
    try {
      const identity = RemoteAccessRepositoryService.load(this.context, BackendService.isConfigured());
      await AnalyticsOutboxService.flush(this.context);
      await AnalyticsOutboxService.recordAppOpenOnce(
        this.context,
        identity.deviceId,
        APP_VERSION,
        this.analyticsDeviceType()
      );
    } catch (_error) {
      // 产品事件永远不能阻塞离线编辑或启动首帧。
    }
  }

  private registerRuntimeErrorObserver(): void {
    try {
      const identity = RemoteAccessRepositoryService.load(this.context, BackendService.isConfigured());
      const context = this.context;
      const type = this.analyticsDeviceType();
      const observer: errorManager.ErrorObserver = {
        onUnhandledException: (_message: string): void => {
          try {
            // 明确丢弃 message/stack；只落固定 stage 与 failureCategory。
            CrashRecoveryService.mark(context);
            AnalyticsOutboxService.recordCrashMarker(context, identity.deviceId, APP_VERSION, type);
          } catch (_error) {
          }
        },
        onException: (_errorObject: Error): void => {
          try {
            CrashRecoveryService.mark(context);
            AnalyticsOutboxService.recordCrashMarker(context, identity.deviceId, APP_VERSION, type);
          } catch (_error) {
          }
        }
      };
      this.runtimeErrorObserverId = errorManager.on('error', observer);
    } catch (_error) {
      this.runtimeErrorObserverId = -1;
    }
  }

  private unregisterRuntimeErrorObserver(): void {
    if (this.runtimeErrorObserverId < 0) {
      return;
    }
    const observerId = this.runtimeErrorObserverId;
    this.runtimeErrorObserverId = -1;
    void errorManager.off('error', observerId).catch((_error: Error) => {
    });
  }

  private restoreContinuationIfPresent(want: Want, notifyPage: boolean): boolean {
    const result = ContinuationService.restoreFromWant(this.context, want);
    if (!result.restored || result.notice === undefined) {
      return false;
    }
    hilog.info(LOG_DOMAIN, LOG_TAG, 'Continuation restored with %{public}d missing asset(s)',
      result.notice.missingAssetLabels.length);
    if (notifyPage) {
      // 热接续时页面已存在；冷启动则由 AppStorage 中的待消费通知在首帧恢复。
      this.context.eventHub.emit(LUMEN_CONTINUATION_EVENT, JSON.stringify(result.notice));
    }
    return true;
  }

  private receiveExternalImportIfPresent(want: Want, notifyPage: boolean): void {
    void ExternalImportService.receiveWant(this.context, want).then((result) => {
      if (!result.handled) {
        return;
      }
      hilog.info(LOG_DOMAIN, LOG_TAG, 'External import accepted %{public}d local file(s)', result.acceptedCount);
      // 无论冷/热启动都可发送事件：页面未加载时回执仍保留在
      // 持久收件箱，首帧会主动消费；页面已存在时则立即响应。
      this.context.eventHub.emit(LUMEN_EXTERNAL_IMPORT_EVENT, result.acceptedCount);
    }).catch((_error: Error) => {
      hilog.error(LOG_DOMAIN, LOG_TAG, 'External import failed before receipt [external_import_failed]');
      if (notifyPage) {
        this.context.eventHub.emit(LUMEN_EXTERNAL_IMPORT_EVENT, 0);
      }
    });
  }

  private async reconcileWorkflowStorage(): Promise<void> {
    try {
      // 先完成用户已经确认的删除日志，再补交付成功任务，避免把待删除项目重新写活。
      const deletionReport = await ProjectWorkflowLifecycleService.reconcilePendingProjectDeletions(this.context);
      if (deletionReport.issues.length > 0) {
        hilog.error(LOG_DOMAIN, LOG_TAG, 'Workflow deletion reconcile has %{public}d issue(s)',
          deletionReport.issues.length);
      }
      const deliveryReport = await WorkflowResultDeliveryService.reconcileSucceededImageOutputs(this.context, true);
      if (deliveryReport.issues.length > 0) {
        hilog.warn(LOG_DOMAIN, LOG_TAG, 'Workflow output reconcile has %{public}d issue(s)',
          deliveryReport.issues.length);
      }
    } catch (_error) {
      // 后台对账失败保留日志/回执供任务页重试，不阻塞首帧。
      hilog.error(LOG_DOMAIN, LOG_TAG, 'Failed to reconcile workflow storage [workflow_reconcile_failed]');
    }
  }
}
