import { accessibility } from '@kit.AccessibilityKit';
import { resolveLumenTheme } from '../constants/LumenTheme';
import { LumenBrandMark } from './LumenBrandMark';

/**
 * 冷启动标志从画面中心连续移入首页品牌位，仅动画 opacity/scale/translate。
 * 不用视频解码、循环帧或人为等待数据；首帧后立即开始，暖启动不重播。
 */
@Component
export struct LumenLaunchTransition {
  @StorageLink('lumenLaunchActive') private active: boolean = false;
  @StorageLink('lumenIsDarkMode') private isDarkMode: boolean = true;
  @StorageLink('lumenReduceMotion') @Watch('onPresentationChanged') private reduceMotion: boolean = false;
  @Prop @Watch('onPresentationChanged') homeVisible: boolean = true;
  @State private progress: number = 0;
  @State private viewportWidth: number = 0;
  @State private viewportHeight: number = 0;
  private scheduled: boolean = false;
  private timer: number = -1;

  private finish(): void {
    if (this.timer !== -1) clearTimeout(this.timer);
    this.timer = -1;
    this.active = false;
  }

  private onPresentationChanged(): void {
    // 打开项目、设置或引导后已没有首页品牌落点，不让旧动画继续覆盖新页面。
    if (!this.homeVisible || this.reduceMotion) this.finish();
  }

  private start(): void {
    if (!this.homeVisible || this.reduceMotion) { this.finish(); return; }
    if (this.scheduled || !this.active || !Number.isFinite(this.viewportWidth) ||
      !Number.isFinite(this.viewportHeight) || this.viewportWidth <= 0 || this.viewportHeight <= 0) return;
    this.scheduled = true;
    let screenReader = false;
    try { screenReader = accessibility.isScreenReaderOpenSync(); } catch (_error) {}
    if (screenReader) { this.finish(); return; }
    // 等待首个布局提交，让动画有确定的起点；不增加定时播放或阻塞导入工作。
    this.timer = setTimeout(() => {
      this.timer = -1;
      if (!this.active || !this.homeVisible || this.reduceMotion) { this.finish(); return; }
      try {
        this.getUIContext().animateTo({ duration: 520, curve: Curve.Friction,
          onFinish: (): void => { this.finish(); } }, () => { this.progress = 1; });
      } catch (_error) {
        // 生命周期切换可能使 UIContext 失效；转场失败必须立即露出可用页面。
        this.finish();
      }
    }, 16);
  }

  aboutToDisappear(): void {
    this.finish();
  }

  build() {
    if (this.active) {
      Stack({ alignContent: Alignment.Center }) {
        Column().width('100%').height('100%')
          .backgroundColor(resolveLumenTheme(this.isDarkMode).background).opacity(1 - this.progress)
        LumenBrandMark({ markSize: 96 })
          .scale({ x: 1 - this.progress * 0.5625, y: 1 - this.progress * 0.5625 })
          .translate({ x: (45 - this.viewportWidth / 2) * this.progress,
            y: (36 - this.viewportHeight / 2) * this.progress })
      }.width('100%').height('100%').hitTestBehavior(HitTestMode.None).accessibilityLevel('no-hide-descendants')
        .onAreaChange((_old: Area, next: Area): void => {
          this.viewportWidth = Number(next.width);
          this.viewportHeight = Number(next.height);
          this.start();
        })
    }
  }
}
