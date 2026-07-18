/**
 * 编辑器键盘语义决策。
 *
 * 本文件不依赖 HarmonyOS KeyCode，只接收已经归一化的按键名称，因此可以在 Node.js
 * 中做完整单元测试。平台键码映射由 EditorKeyboardController.ets 负责，页面只执行
 * 返回的业务动作，避免快捷键判断继续堆积在 Index.ets。
 */

export type EditorSemanticKey =
  'space' | 'k' | 's' | 'o' | 'v' | 'e' | 'z' | 'y' | 'd' | '0' |
  'plus' | 'minus' | 'f' | 'tab' | 'escape' | 'left' | 'right' | 'up' |
  'down' | 'delete' | 'unknown';

export type EditorKeyboardAction =
  'none' | 'space-start' | 'space-end' | 'toggle-command-palette' | 'save' |
  'import' | 'paste' | 'export' | 'undo' | 'redo' | 'duplicate-layer' |
  'fit-canvas' | 'zoom-in' | 'zoom-out' | 'toggle-chrome' |
  'toggle-inspector' | 'hide-chrome' | 'move-layer' | 'delete-layer';

export interface EditorKeyboardDecisionInput {
  key: EditorSemanticKey;
  keyDown: boolean;
  keyUp: boolean;
  commandPressed: boolean;
  shiftPressed: boolean;
  shortcutsBlocked: boolean;
  chromeVisible: boolean;
}

export interface EditorKeyboardDecision {
  handled: boolean;
  action: EditorKeyboardAction;
  moveX: number;
  moveY: number;
}

function decision(
  handled: boolean,
  action: EditorKeyboardAction = 'none',
  moveX: number = 0,
  moveY: number = 0
): EditorKeyboardDecision {
  return { handled, action, moveX, moveY };
}

/**
 * 把归一化按键解析为单一语义动作。
 * 命令面板快捷键允许在弹窗打开时再次触发，以便用户用同一组合键关闭面板。
 */
export function resolveEditorKeyboardDecision(input: EditorKeyboardDecisionInput): EditorKeyboardDecision {
  if (input.key === 'space') {
    if (input.keyUp) return decision(true, 'space-end');
    if (input.keyDown && !input.shortcutsBlocked) return decision(true, 'space-start');
    return decision(false);
  }
  if (!input.keyDown) return decision(false);
  if (input.commandPressed && input.key === 'k') {
    return decision(true, 'toggle-command-palette');
  }
  if (input.shortcutsBlocked) return decision(false);

  if (input.commandPressed && input.key === 's') return decision(true, 'save');
  if (input.commandPressed && input.key === 'o') return decision(true, 'import');
  if (input.commandPressed && input.key === 'v') return decision(true, 'paste');
  if (input.commandPressed && input.key === 'e') return decision(true, 'export');
  if (input.commandPressed && input.key === 'z') {
    return decision(true, input.shiftPressed ? 'redo' : 'undo');
  }
  if (input.commandPressed && input.key === 'y') return decision(true, 'redo');
  if (input.commandPressed && input.key === 'd') return decision(true, 'duplicate-layer');
  if (input.commandPressed && input.key === '0') return decision(true, 'fit-canvas');
  if (input.commandPressed && input.key === 'plus') return decision(true, 'zoom-in');
  if (input.commandPressed && input.key === 'minus') return decision(true, 'zoom-out');
  if (input.commandPressed && input.shiftPressed && input.key === 'f') {
    return decision(true, 'toggle-chrome');
  }
  if (!input.commandPressed && input.key === 'tab') return decision(true, 'toggle-inspector');
  if (!input.commandPressed && input.key === 'escape' && input.chromeVisible) {
    return decision(true, 'hide-chrome');
  }

  const step = input.shiftPressed ? 10 : 1;
  if (!input.commandPressed && input.key === 'left') return decision(true, 'move-layer', 0 - step, 0);
  if (!input.commandPressed && input.key === 'right') return decision(true, 'move-layer', step, 0);
  if (!input.commandPressed && input.key === 'up') return decision(true, 'move-layer', 0, 0 - step);
  if (!input.commandPressed && input.key === 'down') return decision(true, 'move-layer', 0, step);
  if (!input.commandPressed && input.key === 'delete') return decision(true, 'delete-layer');
  return decision(false);
}
