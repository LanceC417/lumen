import { lumenText } from '../constants/LumenI18n';
import {
  CropFrame,
  CropFrameHandle,
  cropFrameFromMargins,
  cropMarginsFromFrame,
  moveCropFrame,
  resizeCropFrame
} from '../models/CropFrameMath';

/**
 * 裁切模式的画布覆盖层。拖动只发布归一化轻量状态，松手后才通知页面提交几何参数，
 * 从而避免高清像素管线与每一帧触控事件争抢 UI 线程。
 */
@Component
export struct LumenEditorCropOverlay {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop leftMargin: number = 0;
  @Prop topMargin: number = 0;
  @Prop rightMargin: number = 0;
  @Prop bottomMargin: number = 0;
  @Prop contentWidth: number = 900;
  @Prop contentHeight: number = 600;
  @Prop interactionScale: number = 1;
  @Prop sourceAspect: number = 1.5;
  @Prop targetAspect: number = 0;
  @State private dragging: boolean = false;
  private gestureStart: CropFrame = { left: 0, top: 0, right: 1, bottom: 1 };
  onFrameChange: (left: number, top: number, right: number, bottom: number) => void =
    (_left: number, _top: number, _right: number, _bottom: number): void => {};
  onFrameCommit: () => void = (): void => {};

  private frame(): CropFrame {
    return cropFrameFromMargins({
      left: this.leftMargin,
      top: this.topMargin,
      right: this.rightMargin,
      bottom: this.bottomMargin
    });
  }

  private frameX(): number { return this.frame().left * this.contentWidth; }
  private frameY(): number { return this.frame().top * this.contentHeight; }
  private frameWidth(): number { return (this.frame().right - this.frame().left) * this.contentWidth; }
  private frameHeight(): number { return (this.frame().bottom - this.frame().top) * this.contentHeight; }
  private touchSize(): number {
    return Math.max(28, Math.min(72, 44 / Math.max(0.2, this.interactionScale)));
  }

  private beginDrag(): void {
    this.gestureStart = this.frame();
    this.dragging = true;
  }

  private updateDrag(handle: CropFrameHandle, event: GestureEvent): void {
    const scale = Math.max(0.2, this.interactionScale);
    const deltaX = event.offsetX / Math.max(1, this.contentWidth * scale);
    const deltaY = event.offsetY / Math.max(1, this.contentHeight * scale);
    const next = handle === 'move'
      ? moveCropFrame(this.gestureStart, deltaX, deltaY)
      : resizeCropFrame(this.gestureStart, handle, deltaX, deltaY, this.targetAspect, this.sourceAspect);
    const margins = cropMarginsFromFrame(next);
    this.onFrameChange(margins.left, margins.top, margins.right, margins.bottom);
  }

  private finishDrag(): void {
    this.dragging = false;
    this.onFrameCommit();
  }

  private targetX(handle: CropFrameHandle): number {
    if (handle === 'move' || handle === 'top' || handle === 'bottom') {
      return this.frameX() + this.touchSize() / 2;
    }
    if (handle === 'left' || handle === 'top-left' || handle === 'bottom-left') {
      return this.frameX() - this.touchSize() / 2;
    }
    return this.frame().right * this.contentWidth - this.touchSize() / 2;
  }

  private targetY(handle: CropFrameHandle): number {
    if (handle === 'move' || handle === 'left' || handle === 'right') {
      return this.frameY() + this.touchSize() / 2;
    }
    if (handle === 'top' || handle === 'top-left' || handle === 'top-right') {
      return this.frameY() - this.touchSize() / 2;
    }
    return this.frame().bottom * this.contentHeight - this.touchSize() / 2;
  }

  private targetWidth(handle: CropFrameHandle): number {
    return handle === 'move' || handle === 'top' || handle === 'bottom'
      ? this.frameWidth() - this.touchSize() : this.touchSize();
  }

  private targetHeight(handle: CropFrameHandle): number {
    return handle === 'move' || handle === 'left' || handle === 'right'
      ? this.frameHeight() - this.touchSize() : this.touchSize();
  }

  @Builder
  private dragTarget(handle: CropFrameHandle, layer: number) {
    Stack()
      // 坐标必须在 Builder 内直接读取 @Prop；若作为 number 形参传入，部分设备会复用首次构建快照。
      .width(Math.max(1, this.targetWidth(handle))).height(Math.max(1, this.targetHeight(handle)))
      .backgroundColor('#01000000').position({ x: this.targetX(handle), y: this.targetY(handle) }).zIndex(layer)
      .gesture(
        PanGesture({ fingers: 1, direction: PanDirection.All })
          .onActionStart(() => this.beginDrag())
          .onActionUpdate((event: GestureEvent) => this.updateDrag(handle, event))
          .onActionEnd(() => this.finishDrag())
          .onActionCancel(() => { this.dragging = false; })
      )
  }

  @Builder
  private cornerMark(horizontalLeft: boolean, verticalTop: boolean) {
    Stack() {
      Column().width(24).height(3).backgroundColor('#FFFFFFFF')
        .position({ x: horizontalLeft ? 0 : -21, y: verticalTop ? 0 : -3 })
      Column().width(3).height(24).backgroundColor('#FFFFFFFF')
        .position({ x: horizontalLeft ? 0 : -3, y: verticalTop ? 0 : -21 })
    }
    .width(3).height(3).position({
      x: horizontalLeft ? this.frameX() : this.frame().right * this.contentWidth,
      y: verticalTop ? this.frameY() : this.frame().bottom * this.contentHeight
    }).zIndex(12).hitTestBehavior(HitTestMode.Transparent)
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      // 裁切框外遮罩：用户在拖动时即可准确看到会保留与移除的区域。
      Column().width(this.contentWidth).height(this.frameY()).backgroundColor('#99000000')
        .position({ x: 0, y: 0 }).hitTestBehavior(HitTestMode.Transparent)
      Column().width(this.contentWidth).height(this.contentHeight - this.frame().bottom * this.contentHeight)
        .backgroundColor('#99000000').position({ x: 0, y: this.frame().bottom * this.contentHeight })
        .hitTestBehavior(HitTestMode.Transparent)
      Column().width(this.frameX()).height(this.frameHeight()).backgroundColor('#99000000')
        .position({ x: 0, y: this.frameY() }).hitTestBehavior(HitTestMode.Transparent)
      Column().width(this.contentWidth - this.frame().right * this.contentWidth).height(this.frameHeight())
        .backgroundColor('#99000000')
        .position({ x: this.frame().right * this.contentWidth, y: this.frameY() })
        .hitTestBehavior(HitTestMode.Transparent)

      Column().width(this.frameWidth()).height(this.frameHeight())
        .border({ width: 2, color: '#FFFFFFFF' }).position({ x: this.frameX(), y: this.frameY() })
        .hitTestBehavior(HitTestMode.Transparent)
      // 三分法网格只在拖动时略微增强，静止时保持克制。
      Column().width(1).height(this.frameHeight()).backgroundColor(this.dragging ? '#CCFFFFFF' : '#88FFFFFF')
        .position({ x: this.frameX() + this.frameWidth() / 3, y: this.frameY() })
        .hitTestBehavior(HitTestMode.Transparent)
      Column().width(1).height(this.frameHeight()).backgroundColor(this.dragging ? '#CCFFFFFF' : '#88FFFFFF')
        .position({ x: this.frameX() + this.frameWidth() * 2 / 3, y: this.frameY() })
        .hitTestBehavior(HitTestMode.Transparent)
      Column().width(this.frameWidth()).height(1).backgroundColor(this.dragging ? '#CCFFFFFF' : '#88FFFFFF')
        .position({ x: this.frameX(), y: this.frameY() + this.frameHeight() / 3 })
        .hitTestBehavior(HitTestMode.Transparent)
      Column().width(this.frameWidth()).height(1).backgroundColor(this.dragging ? '#CCFFFFFF' : '#88FFFFFF')
        .position({ x: this.frameX(), y: this.frameY() + this.frameHeight() * 2 / 3 })
        .hitTestBehavior(HitTestMode.Transparent)

      // 框内移动；边缘和角点拥有更高层级以及 44vp 等效触控热区。
      this.dragTarget('move', 4)
      this.dragTarget('left', 7)
      this.dragTarget('right', 7)
      this.dragTarget('top', 7)
      this.dragTarget('bottom', 7)
      this.dragTarget('top-left', 10)
      this.dragTarget('top-right', 10)
      this.dragTarget('bottom-left', 10)
      this.dragTarget('bottom-right', 10)

      this.cornerMark(true, true)
      this.cornerMark(false, true)
      this.cornerMark(true, false)
      this.cornerMark(false, false)
    }
    .width(this.contentWidth).height(this.contentHeight).clip(false)
  }
}
