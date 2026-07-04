import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';

const LOG_DOMAIN = 0x0001;
const LOG_TAG = 'LumenEntry';

// EntryAbility 负责应用启动和窗口生命周期。编辑引擎初始化不要放在这里，
// 这样启动更快，也方便后续单独测试 RAW 和渲染模块。
export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(LOG_DOMAIN, LOG_TAG, 'Lumen ability created');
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
    // M0 启动台先把系统栏颜色和页面底色统一，避免平板横屏时出现上下两条白边。
    // 真正编辑器阶段再根据画布模式决定是否进入完全沉浸式。
    windowStage.getMainWindow((error, mainWindow) => {
      if (error.code) {
        hilog.error(LOG_DOMAIN, LOG_TAG, 'Failed to get main window: %{public}s', JSON.stringify(error));
        return;
      }

      mainWindow.setWindowLayoutFullScreen(true).then(() => {
        hilog.info(LOG_DOMAIN, LOG_TAG, 'Window layout full screen enabled');
      }).catch((layoutError: Error) => {
        hilog.error(LOG_DOMAIN, LOG_TAG, 'Failed to enable full screen layout: %{public}s', JSON.stringify(layoutError));
      });

      mainWindow.setWindowSystemBarProperties({
        statusBarColor: '#F1F5F9',
        navigationBarColor: '#F1F5F9',
        statusBarContentColor: '#0F172A',
        navigationBarContentColor: '#0F172A'
      });
    });
  }
}
