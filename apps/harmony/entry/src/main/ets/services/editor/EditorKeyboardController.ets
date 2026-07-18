import { KeyCode } from '@kit.InputKit';
import {
  EditorKeyboardDecision,
  EditorSemanticKey,
  resolveEditorKeyboardDecision
} from './EditorKeyboardMath';

/** 页面保留的修饰键兜底状态，用于部分外接键盘未上报 modifier 集合的设备。 */
export interface EditorDesktopModifierState {
  control: boolean;
  meta: boolean;
  shift: boolean;
}

export interface EditorKeyboardResolution {
  modifiers: EditorDesktopModifierState;
  decision: EditorKeyboardDecision;
}

/**
 * HarmonyOS 键盘适配器。
 *
 * 这里只认识平台 KeyCode，并把它转换成 EditorKeyboardMath 的语义键；不调用项目、
 * 文件选择器或图层服务。这样后续更换键盘布局时，不需要修改页面业务分发。
 */
export class EditorKeyboardController {
  private static modifierPressed(event: KeyEvent, modifier: string): boolean {
    if (event.getModifierKeyState === undefined) return false;
    try {
      return event.getModifierKeyState([modifier]);
    } catch (_error) {
      return false;
    }
  }

  private static semanticKey(keyCode: number): EditorSemanticKey {
    if (keyCode === KeyCode.KEYCODE_SPACE) return 'space';
    if (keyCode === KeyCode.KEYCODE_K) return 'k';
    if (keyCode === KeyCode.KEYCODE_S) return 's';
    if (keyCode === KeyCode.KEYCODE_O) return 'o';
    if (keyCode === KeyCode.KEYCODE_V) return 'v';
    if (keyCode === KeyCode.KEYCODE_E) return 'e';
    if (keyCode === KeyCode.KEYCODE_Z) return 'z';
    if (keyCode === KeyCode.KEYCODE_Y) return 'y';
    if (keyCode === KeyCode.KEYCODE_D) return 'd';
    if (keyCode === KeyCode.KEYCODE_0) return '0';
    if (keyCode === KeyCode.KEYCODE_PLUS || keyCode === KeyCode.KEYCODE_EQUALS ||
      keyCode === KeyCode.KEYCODE_NUMPAD_ADD) return 'plus';
    if (keyCode === KeyCode.KEYCODE_MINUS || keyCode === KeyCode.KEYCODE_NUMPAD_SUBTRACT) return 'minus';
    if (keyCode === KeyCode.KEYCODE_F) return 'f';
    if (keyCode === KeyCode.KEYCODE_TAB) return 'tab';
    if (keyCode === KeyCode.KEYCODE_ESCAPE) return 'escape';
    if (keyCode === KeyCode.KEYCODE_DPAD_LEFT) return 'left';
    if (keyCode === KeyCode.KEYCODE_DPAD_RIGHT) return 'right';
    if (keyCode === KeyCode.KEYCODE_DPAD_UP) return 'up';
    if (keyCode === KeyCode.KEYCODE_DPAD_DOWN) return 'down';
    if (keyCode === KeyCode.KEYCODE_DEL || keyCode === KeyCode.KEYCODE_FORWARD_DEL) return 'delete';
    return 'unknown';
  }

  private static updatedModifiers(
    event: KeyEvent,
    current: EditorDesktopModifierState
  ): EditorDesktopModifierState {
    const next: EditorDesktopModifierState = {
      control: current.control,
      meta: current.meta,
      shift: current.shift
    };
    const pressed = event.type === KeyType.Down;
    if (event.keyCode === KeyCode.KEYCODE_CTRL_LEFT || event.keyCode === KeyCode.KEYCODE_CTRL_RIGHT) {
      next.control = pressed;
    } else if (event.keyCode === KeyCode.KEYCODE_META_LEFT || event.keyCode === KeyCode.KEYCODE_META_RIGHT) {
      next.meta = pressed;
    } else if (event.keyCode === KeyCode.KEYCODE_SHIFT_LEFT || event.keyCode === KeyCode.KEYCODE_SHIFT_RIGHT) {
      next.shift = pressed;
    }
    return next;
  }

  static resolve(
    event: KeyEvent,
    current: EditorDesktopModifierState,
    shortcutsBlocked: boolean,
    chromeVisible: boolean
  ): EditorKeyboardResolution {
    const modifiers = EditorKeyboardController.updatedModifiers(event, current);
    const commandPressed = EditorKeyboardController.modifierPressed(event, 'ctrl') ||
      modifiers.control || modifiers.meta;
    const shiftPressed = EditorKeyboardController.modifierPressed(event, 'shift') || modifiers.shift;
    return {
      modifiers,
      decision: resolveEditorKeyboardDecision({
        key: EditorKeyboardController.semanticKey(event.keyCode),
        keyDown: event.type === KeyType.Down,
        keyUp: event.type === KeyType.Up,
        commandPressed,
        shiftPressed,
        shortcutsBlocked,
        chromeVisible
      })
    };
  }
}
