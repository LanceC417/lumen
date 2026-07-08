// LumenIcon：纯原生矢量图标组件。
// 使用 ArkUI 内置 Shape 容器 + Path 组件 + SVG path 指令绘制，零图片资源依赖，
// 颜色由调用方传入（跟随主题 token），尺寸可缩放，线帽圆角统一。
// 对标 Pixelmator Pro 的线性图标语言：简洁、可识别、克制。
//
// 关键点：
// - 用 Shape 容器的 viewBox 把 24×24 坐标系映射到实际 iconSize，子 Path 无需单独设尺寸。
// - @Prop 命名为 iconSize 而非 size，避免与 CustomComponent 的 size 通用属性冲突。
// 最低可用 API：Shape/Path/viewBox 在 API 12+ 稳定可用，满足本项目 API 23+ 约束。

// 工具图标名称枚举（左侧工具栏）。
export type LumenToolIconName =
  | 'browse' | 'crop' | 'spot' | 'heal' | 'stamp'
  | 'lasso' | 'magic' | 'mask' | 'pen' | 'text';

// 操作图标名称枚举（顶栏、图层面板、检查器）。
export type LumenActionIconName =
  | 'eye' | 'eyeOff' | 'lock' | 'unlock' | 'up' | 'down'
  | 'undo' | 'redo' | 'export' | 'save' | 'back' | 'plus' | 'minus'
  | 'reset' | 'copy' | 'trash' | 'menu' | 'layers' | 'slider'
  | 'help' | 'folder' | 'rotateLeft' | 'rotateRight' | 'move';

export type LumenIconName = LumenToolIconName | LumenActionIconName;

@Component
export struct LumenIcon {
  // 图标名称，决定绘制哪一组 path。
  @Prop name: string = 'browse';
  // 图标尺寸（正方形边长）。命名为 iconSize 避免与组件通用属性 size 冲突。
  @Prop iconSize: number = 22;
  // 图标颜色，应由调用方传入主题 token（icon / iconActive / textSecondary 等）。
  @Prop color: string = '#3D4654';
  // 描边宽度，线性图标的笔触粗细。
  @Prop strokeWidth: number = 1.8;

  build() {
    // Shape 容器提供 viewBox，把 24×24 坐标系映射到 iconSize；子 Path 只画 commands。
    Shape() {
      if (this.name === 'browse') {
        // 浏览/移动：四向箭头，表示画布平移。
        this.strokeP('M12 3 V21 M3 12 H21')
        this.strokeP('M9 6 L12 3 L15 6 M9 18 L12 21 L15 18 M6 9 L3 12 L6 15 M18 9 L21 12 L18 15')
      } else if (this.name === 'crop') {
        // 裁剪：两个 L 形角构成裁切框。
        this.strokeP('M6 2 V16 Q6 18 8 18 H22')
        this.strokeP('M2 6 H16 Q18 6 18 8 V22')
      } else if (this.name === 'spot') {
        // 污点修复：圆环 + 中心点，表示污点。
        this.strokeP('M12 4 A8 8 0 1 0 12.01 4 Z')
        this.fillP('M12 10 A2 2 0 1 0 12.01 10 Z')
      } else if (this.name === 'heal') {
        // 修复：椭圆贴片 + 中缝，表示创可贴式修补。
        this.strokeP('M5 12 A7 4 0 0 1 19 12 A7 4 0 0 1 5 12 Z')
        this.strokeP('M9 12 H15')
      } else if (this.name === 'stamp') {
        // 印章：印章头 + 底座。
        this.strokeP('M7 13 L17 13 L15.5 8 A3.5 3.5 0 0 0 8.5 8 Z')
        this.strokeP('M6 17 H18')
      } else if (this.name === 'lasso') {
        // 套索：不规则环 + 拖绳。
        this.strokeP('M8 7 C4 8 3 14 7 17 C11 20 18 18 18 13 C18 9 14 6 10 7')
        this.strokeP('M14 16 L17 21')
      } else if (this.name === 'magic') {
        // 自动选择：五角星 + 闪光，表示智能识别。
        this.fillP('M12 3 L14 9 L20 9 L15 13 L17 19 L12 15 L7 19 L9 13 L4 9 L10 9 Z')
        this.strokeP('M4 4 L6 6 M18 4 L20 6')
      } else if (this.name === 'mask') {
        // 蒙版：圆角矩形 + 椭圆遮罩区。
        this.strokeP('M5 4 H19 A2 2 0 0 1 21 6 V18 A2 2 0 0 1 19 20 H5 A2 2 0 0 1 3 18 V6 A2 2 0 0 1 5 4 Z')
        this.strokeP('M12 8 A4 6 0 0 0 12 16 A4 6 0 0 0 12 8 Z')
      } else if (this.name === 'pen') {
        // 钢笔：笔尖三角 + 笔身，表示精确路径。
        this.strokeP('M4 20 L14 10 L18 14 L8 20 Z')
        this.strokeP('M14 10 L17 7 A2 2 0 0 0 14 4 L11 7')
        this.strokeP('M4 20 L7 17')
      } else if (this.name === 'text') {
        // 文字：T 字形 + 衬线。
        this.strokeP('M5 5 H19')
        this.strokeP('M12 5 V19')
        this.strokeP('M9 19 H15')
      } else if (this.name === 'eye') {
        // 眼睛（可见）。
        this.strokeP('M2 12 C5 7 9 5 12 5 C15 5 19 7 22 12 C19 17 15 19 12 19 C9 19 5 17 2 12 Z')
        this.strokeP('M12 9 A3 3 0 1 0 12.01 9 Z')
      } else if (this.name === 'eyeOff') {
        // 眼睛划线（隐藏）。
        this.strokeP('M2 12 C5 7 9 5 12 5 C15 5 19 7 22 12 C19 17 15 19 12 19 C9 19 5 17 2 12 Z')
        this.strokeP('M4 4 L20 20')
      } else if (this.name === 'lock') {
        // 锁定：锁钩 + 锁体。
        this.strokeP('M7 11 V7 A5 5 0 0 1 17 7 V11')
        this.strokeP('M5 11 H19 V20 H5 Z')
      } else if (this.name === 'unlock') {
        // 解锁：开口锁钩 + 锁体。
        this.strokeP('M7 11 V7 A5 5 0 0 1 16.5 4.5')
        this.strokeP('M5 11 H19 V20 H5 Z')
      } else if (this.name === 'up') {
        this.strokeP('M6 15 L12 9 L18 15')
      } else if (this.name === 'down') {
        this.strokeP('M6 9 L12 15 L18 9')
      } else if (this.name === 'undo') {
        // 撤销：左箭头 + 弧线。
        this.strokeP('M9 7 L4 12 L9 17')
        this.strokeP('M4 12 H15 A5 5 0 0 1 20 17 V18')
      } else if (this.name === 'redo') {
        // 重做：右箭头 + 弧线。
        this.strokeP('M15 7 L20 12 L15 17')
        this.strokeP('M20 12 H9 A5 5 0 0 0 4 17 V18')
      } else if (this.name === 'export') {
        // 导出/分享：上箭头 + 底板。
        this.strokeP('M12 3 V15')
        this.strokeP('M8 7 L12 3 L16 7')
        this.strokeP('M5 15 V20 H19 V15')
      } else if (this.name === 'save') {
        // 保存：磁盘形。
        this.strokeP('M5 4 H19 V20 H5 Z')
        this.strokeP('M8 4 V11 H16 V4')
        this.strokeP('M8 14 H16 V19 H8 Z')
      } else if (this.name === 'back') {
        this.strokeP('M15 6 L9 12 L15 18')
      } else if (this.name === 'plus') {
        this.strokeP('M12 5 V19 M5 12 H19')
      } else if (this.name === 'minus') {
        this.strokeP('M5 12 H19')
      } else if (this.name === 'reset') {
        // 重置/适配：环形箭头。
        this.strokeP('M20 12 A8 8 0 1 0 18 17')
        this.strokeP('M16 17 H20 V13')
      } else if (this.name === 'copy') {
        // 复制：两个叠放方块。
        this.strokeP('M9 9 H17 V17 H9 Z')
        this.strokeP('M7 7 V15 H5 V5 H13 V7')
      } else if (this.name === 'trash') {
        // 删除：垃圾桶。
        this.strokeP('M5 7 H19')
        this.strokeP('M9 7 V4 H15 V7')
        this.strokeP('M7 7 L8 20 H16 L17 7')
      } else if (this.name === 'menu') {
        this.strokeP('M4 7 H20 M4 12 H20 M4 17 H20')
      } else if (this.name === 'layers') {
        // 图层面板图标：叠层菱形。
        this.strokeP('M12 3 L22 9 L12 15 L2 9 Z')
        this.strokeP('M2 14 L12 20 L22 14')
      } else if (this.name === 'slider') {
        // 检查器图标：滑块。
        this.strokeP('M4 8 H20 M4 16 H20')
        this.strokeP('M9 5 V11 M15 13 V19')
      } else if (this.name === 'help') {
        // 帮助：圆 + 问号。
        this.strokeP('M12 4 A8 8 0 1 0 12.01 4 Z')
        this.strokeP('M9.5 10 A2.5 2.5 0 0 1 14.5 10 C14.5 12 12 12 12 14')
        this.fillP('M12 17 L12.01 17')
      } else if (this.name === 'folder') {
        this.strokeP('M3 7 V19 H21 V9 H12 L10 7 Z')
      } else if (this.name === 'rotateLeft') {
        this.strokeP('M4 9 H12 A6 6 0 1 1 6 17')
        this.strokeP('M8 5 L4 9 L8 13')
      } else if (this.name === 'rotateRight') {
        this.strokeP('M20 9 H12 A6 6 0 1 0 18 17')
        this.strokeP('M16 5 L20 9 L16 13')
      } else if (this.name === 'move') {
        // 移动：四向箭头。
        this.strokeP('M12 4 V20 M4 12 H20')
        this.strokeP('M9 7 L12 4 L15 7 M9 17 L12 20 L15 17 M7 9 L4 12 L7 15 M17 9 L20 12 L17 15')
      } else {
        // 兜底：叉号，表示未定义图标。
        this.strokeP('M6 6 L18 18 M18 6 L6 18')
      }
    }
    .width(this.iconSize)
    .height(this.iconSize)
    // Shape 与 Path 均无 viewBox 属性，改用 scale 把 24×24 坐标系缩放到 iconSize，原点左上角。
    .scale({ x: this.iconSize / 24, y: this.iconSize / 24, centerX: 0, centerY: 0 })
  }

  // 描边 path：只画线，不填充。线性图标主体。子 Path 尺寸由父 Shape viewBox 统一映射。
  @Builder
  private strokeP(commands: string) {
    Path()
      .commands(commands)
      .strokeWidth(this.strokeWidth * 24 / this.iconSize)
      .stroke(this.color)
      .strokeLineCap(LineCapStyle.Round)
      .strokeLineJoin(LineJoinStyle.Round)
      .fillOpacity(0)
  }

  // 填充 path：实心，无描边。用于点、星形等需要填色的局部。
  @Builder
  private fillP(commands: string) {
    Path()
      .commands(commands)
      .fill(this.color)
      .strokeWidth(0)
  }
}
