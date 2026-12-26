import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';

/** 品牌开屏统一标准：首屏完成后异步保留 1 秒；窗口销毁自动作废旧回调。 */
export class StartupWindow {
  private stage?: window.WindowStage;
  private timer: number = -1;
  private completed: boolean = false;

  begin(stage: window.WindowStage): void {
    this.dispose();
    this.stage = stage;
    this.completed = false;
  }

  contentLoaded(stage: window.WindowStage, succeeded: boolean): void {
    if (this.stage !== stage || this.completed) return;
    this.completed = true;
    if (!succeeded) {
      this.remove(stage);
      return;
    }
    this.timer = setTimeout(() => {
      this.timer = -1;
      if (this.stage === stage) this.remove(stage);
    }, 1000);
  }

  dispose(): void {
    if (this.timer !== -1) {
      clearTimeout(this.timer);
      this.timer = -1;
    }
    this.stage = undefined;
  }

  private remove(stage: window.WindowStage): void {
    try {
      stage.removeStartingWindow().catch(() => {
        hilog.warn(0, 'StartupWindow', '系统启动窗关闭失败，交由系统超时机制处理');
      });
    } catch (_) {
      hilog.warn(0, 'StartupWindow', '系统启动窗关闭不可用');
    }
  }
}
