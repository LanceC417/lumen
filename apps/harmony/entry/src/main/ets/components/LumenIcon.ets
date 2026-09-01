// LumenIcon：统一的 HarmonyOS 原生 Symbol 图标组件。
//
// 旧版使用 Shape/Path 手工绘制 24×24 路径，真机对 Path 的布局与缩放处理会造成
// 图标偏小、基线不齐和局部笔画缺失。API 23 已完整支持 SymbolGlyph，因此这里直接
// 使用系统 Symbol 资源，让首页、工具栏和操作按钮共享同一套视觉中心与笔画语言。

// 工具图标名称枚举（左侧工具栏）。
export type LumenToolIconName =
  | 'browse' | 'crop' | 'spot' | 'heal' | 'stamp'
  | 'lasso' | 'magic' | 'mask' | 'pen' | 'text';

// 操作图标名称枚举（顶栏、图层面板、检查器）。
export type LumenActionIconName =
  | 'eye' | 'eyeOff' | 'lock' | 'unlock' | 'up' | 'down'
  | 'undo' | 'redo' | 'export' | 'save' | 'back' | 'plus' | 'minus'
  | 'reset' | 'copy' | 'trash' | 'menu' | 'layers' | 'slider'
  | 'help' | 'settings' | 'next' | 'folder' | 'rotateLeft' | 'rotateRight' | 'move';

export type LumenIconName = LumenToolIconName | LumenActionIconName;

/**
 * 三点菜单不使用文字省略号。文字字形受字体基线影响，在圆形按钮中会视觉偏下；
 * 三个等大的圆点按几何中心排列，确保首页卡片、项目库和任务菜单保持一致。
 */
@Component
export struct LumenOverflowIcon {
  @Prop iconSize: number = 20;
  @Prop color: string = '#ACB0B2';

  build() {
    Row({ space: 3 }) {
      Circle({ width: 3, height: 3 }).fill(this.color)
      Circle({ width: 3, height: 3 }).fill(this.color)
      Circle({ width: 3, height: 3 }).fill(this.color)
    }
    .width(this.iconSize)
    .height(this.iconSize)
    .justifyContent(FlexAlign.Center)
    .alignItems(VerticalAlign.Center)
  }
}

@Component
export struct LumenIcon {
  // 图标名称由业务层传入，组件内部负责映射到系统 Symbol。
  @Prop name: string = 'browse';
  // 图标视觉尺寸。外层按钮另行提供不小于 44vp 的点击热区。
  @Prop iconSize: number = 24;
  // 图标颜色统一来自主题 token。
  @Prop color: string = '#ACB0B2';

  build() {
    Stack({ alignContent: Alignment.Center }) {
      SymbolGlyph(this.resolveSymbol())
        .fontSize(this.iconSize)
        .fontColor([this.color])
        .fontWeight(FontWeight.Medium)
    }
    .width(this.iconSize)
    .height(this.iconSize)
  }

  // 选用 HarmonyOS Symbol 库中的语义图标；所有名称均来自 API 23 SDK 资源表。
  private resolveSymbol(): Resource {
    if (this.name === 'settings') {
      return $r('sys.symbol.gearshape');
    }
    if (this.name === 'next') {
      return $r('sys.symbol.chevron_forward');
    }
    if (this.name === 'browse') {
      return $r('sys.symbol.hand_draw');
    }
    if (this.name === 'crop') {
      return $r('sys.symbol.crop_rotate');
    }
    if (this.name === 'spot') {
      return $r('sys.symbol.scope');
    }
    if (this.name === 'heal') {
      return $r('sys.symbol.paintbrush_pointed_drop');
    }
    if (this.name === 'stamp') {
      return $r('sys.symbol.seal_carving');
    }
    if (this.name === 'lasso') {
      return $r('sys.symbol.circle_dashed');
    }
    if (this.name === 'magic') {
      return $r('sys.symbol.wand_and_stars');
    }
    if (this.name === 'mask') {
      return $r('sys.symbol.mask_fill');
    }
    if (this.name === 'pen') {
      return $r('sys.symbol.pencil_line_1');
    }
    if (this.name === 'text') {
      return $r('sys.symbol.textformat_size_square');
    }
    if (this.name === 'eye') {
      return $r('sys.symbol.eye');
    }
    if (this.name === 'eyeOff') {
      return $r('sys.symbol.eye_slash');
    }
    if (this.name === 'lock') {
      return $r('sys.symbol.lock');
    }
    if (this.name === 'unlock') {
      return $r('sys.symbol.lock_open');
    }
    if (this.name === 'up') {
      return $r('sys.symbol.chevron_up');
    }
    if (this.name === 'down') {
      return $r('sys.symbol.chevron_down');
    }
    if (this.name === 'undo') {
      return $r('sys.symbol.undo');
    }
    if (this.name === 'redo') {
      return $r('sys.symbol.redo');
    }
    if (this.name === 'export') {
      return $r('sys.symbol.arrow_up_and_rectangle_on_rectangle');
    }
    if (this.name === 'save') {
      return $r('sys.symbol.save');
    }
    if (this.name === 'back') {
      return $r('sys.symbol.chevron_backward');
    }
    if (this.name === 'plus') {
      return $r('sys.symbol.plus');
    }
    if (this.name === 'minus') {
      return $r('sys.symbol.minus');
    }
    if (this.name === 'reset') {
      return $r('sys.symbol.arrow_counterclockwise');
    }
    if (this.name === 'copy') {
      return $r('sys.symbol.rectangle_on_rectangle');
    }
    if (this.name === 'trash') {
      return $r('sys.symbol.trash');
    }
    if (this.name === 'menu') {
      return $r('sys.symbol.list_bullet');
    }
    if (this.name === 'layers') {
      return $r('sys.symbol.local_layer');
    }
    if (this.name === 'slider') {
      return $r('sys.symbol.slider_horizontal_2');
    }
    if (this.name === 'help') {
      return $r('sys.symbol.questionmark_circle');
    }
    if (this.name === 'folder') {
      return $r('sys.symbol.folder');
    }
    if (this.name === 'rotateLeft') {
      return $r('sys.symbol.rotate_left');
    }
    if (this.name === 'rotateRight') {
      return $r('sys.symbol.arrow_clockwise');
    }
    if (this.name === 'move') {
      return $r('sys.symbol.arrow_up_left_and_arrow_down_right');
    }
    return $r('sys.symbol.questionmark_circle');
  }
}
