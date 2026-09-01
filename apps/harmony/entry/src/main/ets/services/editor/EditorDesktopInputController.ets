import { DesktopAxisMotion, resolveDesktopAxisMotion } from './DesktopInputMath';
import { EditorDesktopModifierState } from './EditorKeyboardController';
import { desktopEditorInputEnabled } from './EditorInputPolicy';

export type EditorMouseInputAction = 'none' | 'show-hint' | 'pan-start' | 'pan-update' | 'pan-end';

export interface EditorMouseInputResolution {
  action: EditorMouseInputAction;
  deltaX: number;
  deltaY: number;
  consume: boolean;
}

/**
 * 桌面鼠标、触控板和外接键盘的瞬时输入状态。
 *
 * 这些字段不属于项目文档，也不需要 ArkUI 响应式刷新；集中到控制器后，页面不会再
 * 混杂“上次指针位置”“滚轮捏合基准”等平台细节。控制器只返回语义动作，不修改会话。
 */
export class EditorDesktopInputController {
  private modifierState: EditorDesktopModifierState = { control: false, meta: false, shift: false };
  private spacePressed: boolean = false;
  private canvasPanActive: boolean = false;
  private canvasLastX: number = 0;
  private canvasLastY: number = 0;
  private axisLastPinchScale: number = 1;
  private inputHintShown: boolean = false;

  modifiers(): EditorDesktopModifierState {
    return {
      control: this.modifierState.control,
      meta: this.modifierState.meta,
      shift: this.modifierState.shift
    };
  }

  setModifiers(value: EditorDesktopModifierState): void {
    if (!desktopEditorInputEnabled()) return;
    this.modifierState = { control: value.control, meta: value.meta, shift: value.shift };
  }

  setSpacePressed(value: boolean): void {
    if (!desktopEditorInputEnabled()) return;
    this.spacePressed = value;
  }

  shiftPressed(): boolean {
    return this.modifierState.shift;
  }

  commandPressed(): boolean {
    return this.modifierState.control || this.modifierState.meta;
  }

  layerMoveBlocked(): boolean {
    return this.spacePressed || this.canvasPanActive;
  }

  private axisModifierPressed(event: AxisEvent, modifier: string): boolean {
    if (event.getModifierKeyState === undefined) return false;
    try {
      if (event.getModifierKeyState([modifier])) return true;
      return event.getModifierKeyState([modifier.toLowerCase()]);
    } catch (_error) {
      return false;
    }
  }

  resolveAxis(event: AxisEvent, blocked: boolean): DesktopAxisMotion | undefined {
    if (!desktopEditorInputEnabled()) return undefined;
    if (event.action === AxisAction.BEGIN || event.action === AxisAction.END ||
      event.action === AxisAction.CANCEL) {
      this.axisLastPinchScale = 1;
      return undefined;
    }
    if (event.action !== AxisAction.UPDATE || blocked) return undefined;
    let pinchScale = 1;
    try {
      const reported = event.getPinchAxisScaleValue();
      if (reported > 0) {
        pinchScale = reported / Math.max(0.0001, this.axisLastPinchScale);
        this.axisLastPinchScale = reported;
      }
    } catch (_error) {
    }
    return resolveDesktopAxisMotion(
      event.getVerticalAxisValue(),
      event.getHorizontalAxisValue(),
      event.scrollStep,
      this.axisModifierPressed(event, 'Ctrl') || this.commandPressed(),
      this.axisModifierPressed(event, 'Shift') || this.shiftPressed(),
      pinchScale
    );
  }

  resolveMouse(event: MouseEvent): EditorMouseInputResolution {
    if (!desktopEditorInputEnabled()) {
      return { action: 'none', deltaX: 0, deltaY: 0, consume: false };
    }
    if (event.action === MouseAction.Hover && !this.inputHintShown) {
      this.inputHintShown = true;
      return { action: 'show-hint', deltaX: 0, deltaY: 0, consume: false };
    }
    const startsPan = event.action === MouseAction.Press &&
      (event.button === MouseButton.Middle || (event.button === MouseButton.Left && this.spacePressed));
    if (startsPan) {
      this.canvasPanActive = true;
      this.canvasLastX = event.x;
      this.canvasLastY = event.y;
      return { action: 'pan-start', deltaX: 0, deltaY: 0, consume: true };
    }
    if (event.action === MouseAction.Move && this.canvasPanActive) {
      const deltaX = event.x - this.canvasLastX;
      const deltaY = event.y - this.canvasLastY;
      this.canvasLastX = event.x;
      this.canvasLastY = event.y;
      return { action: 'pan-update', deltaX, deltaY, consume: true };
    }
    if (event.action === MouseAction.Release && this.canvasPanActive) {
      this.canvasPanActive = false;
      this.canvasLastX = 0;
      this.canvasLastY = 0;
      return { action: 'pan-end', deltaX: 0, deltaY: 0, consume: true };
    }
    return { action: 'none', deltaX: 0, deltaY: 0, consume: false };
  }
}
