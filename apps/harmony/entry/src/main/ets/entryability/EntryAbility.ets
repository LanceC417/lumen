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
}
