/** 启动窗与首页共用同一矢量资源，系统按当前主题选择深浅版本。 */
@Component
export struct LumenBrandMark {
  @Prop markSize: number = 42;

  build() {
    Image($r('app.media.start_window_mark')).width(this.markSize).height(this.markSize)
      .objectFit(ImageFit.Contain).accessibilityLevel('no')
  }
}
