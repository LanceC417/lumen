import { resolveLumenTheme } from '../constants/LumenTheme';
import { AbilityConstant, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { Configuration } from '@ohos.app.ability.Configuration';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import { NativeRawBootstrap } from '../services/raw/NativeRawBootstrap';

const LOG_DOMAIN = 0x0001;
const LOG_TAG = 'LumenEntry';
// AppStorage 中存储系统深浅色模式的键名，页面层用 @StorageProp 同名绑定。
const STORAGE_KEY_DARK_MODE = 'lumenIsDarkMode';

// EntryAbility 负责应用启动和窗口生命周期。编辑引擎初始化不要放在这里，
// 这样启动更快，也方便后续单独测试 RAW 和渲染模块。
//
// 主题采用“系统跟随”策略：启动与系统切换时把颜色模式写入 AppStorage，
// 页面层通过 @StorageProp 同步刷新主题，无需页面自行反射 Context，
// 规避 ArkTS 23 对 Context 反射访问的限制。
export default class EntryAbility extends UIAbility {
  // 持有主窗口引用，便于 onConfigurationUpdate 时刷新系统栏配色。
  private mainWindow: window.Window | null = null;

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    // 启动时优先初始化本地原生能力挂接，避免进入页面后再做一次性探测。
    NativeRawBootstrap.init();
    // 启动即把系统颜色模式写入 AppStorage，页面层首帧就能拿到正确主题。
    AppStorage.setOrCreate<boolean>(STORAGE_KEY_DARK_MODE, this.readIsDarkModeFromContext());
    hilog.info(LOG_DOMAIN, LOG_TAG, 'Lumen ability created');
  }

  // 系统切换深浅色等配置时回调，这里只关心 colorMode，实时同步到页面层。
  onConfigurationUpdate(newConfig: Configuration): void {
    const isDark = newConfig.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    AppStorage.setOrCreate<boolean>(STORAGE_KEY_DARK_MODE, isDark);
    this.applySystemBarTheme(isDark);
    hilog.info(LOG_DOMAIN, LOG_TAG, 'Configuration updated, dark mode: %{public}s', String(isDark));
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(LOG_DOMAIN, LOG_TAG, 'Lumen ability received new want: %{public}s', JSON.stringify(want));
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    this.configureMainWindow(windowStage);

    // 首页只是轻量壳层。RAW 和渲染引擎这类重模块应在用户打开或创建项目后再懒加载。
    windowStage.loadContent('pages/Index', (error) => {
      if (error.code) {
        hilog.error(LOG_DOMAIN, LOG_TAG, 'Failed to load index page: %{public}s', JSON.stringify(error));
        return;
      }

      hilog.info(LOG_DOMAIN, LOG_TAG, 'Index page loaded');
    });
  }

  onDestroy(): void {
    hilog.info(LOG_DOMAIN, LOG_TAG, 'Lumen ability destroyed');
  }

  private configureMainWindow(windowStage: window.WindowStage): void {
    // 启动时统一系统栏与底色，避免横屏和不同主题下出现窗口边缘视觉抖动。
    const isDarkMode = this.readIsDarkModeFromContext();
    windowStage.getMainWindow((error, mainWindow) => {
      if (error.code) {
        hilog.error(LOG_DOMAIN, LOG_TAG, 'Failed to get main window: %{public}s', JSON.stringify(error));
        return;
      }

      this.mainWindow = mainWindow;
      this.enterImmersiveFullScreen(mainWindow);
      this.applySystemBarTheme(isDarkMode);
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
    }).catch((layoutError: Error) => {
      hilog.error(LOG_DOMAIN, LOG_TAG, 'Failed to enter immersive full screen: %{public}s', JSON.stringify(layoutError));
    });
  }

  // 系统栏跟随主题刷新；深浅切换时不重新拿窗口，复用启动时缓存的主窗口。
  private applySystemBarTheme(isDarkMode: boolean): void {
    if (this.mainWindow === null) {
      return;
    }
    this.enterImmersiveFullScreen(this.mainWindow);
    // setWindowSystemBarProperties 在参数异常时可能同步抛错，包裹 try/catch 避免阻塞主题切换流程。
    try {
      const theme = resolveLumenTheme(isDarkMode);
      this.mainWindow.setWindowSystemBarProperties({
        statusBarColor: theme.topBar,
        navigationBarColor: theme.statusBar,
        statusBarContentColor: theme.textPrimary,
        navigationBarContentColor: theme.textPrimary
      });
    } catch (e) {
      hilog.error(LOG_DOMAIN, LOG_TAG, 'Failed to apply system bar theme: %{public}s', JSON.stringify(e));
    }
  }

  private readIsDarkModeFromContext(): boolean {
    // 通过 context.config.colorMode 读取系统颜色模式，这是 AbilityContext 的标准 API，
    // 不涉及反射，API 23 可稳定使用。
    try {
      const config = this.context?.config;
      if (config === undefined || config === null) {
        return false;
      }
      return config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    } catch (e) {
      // 读取失败时回退浅色，避免阻塞启动。
      return false;
    }
  }
}
