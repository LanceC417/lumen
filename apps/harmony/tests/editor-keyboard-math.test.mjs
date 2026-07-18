import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import { resolveEditorKeyboardDecision } from
  '../entry/src/main/ets/services/editor/EditorKeyboardMath.ts';

function input(overrides = {}) {
  return {
    key: 'unknown',
    keyDown: true,
    keyUp: false,
    commandPressed: false,
    shiftPressed: false,
    shortcutsBlocked: false,
    chromeVisible: true,
    ...overrides
  };
}

describe('编辑器快捷键语义决策', () => {
  test('弹窗阻塞期间只允许命令面板开关和空格抬起', () => {
    assert.equal(resolveEditorKeyboardDecision(input({ key: 's', commandPressed: true,
      shortcutsBlocked: true })).handled, false);
    assert.equal(resolveEditorKeyboardDecision(input({ key: 'k', commandPressed: true,
      shortcutsBlocked: true })).action, 'toggle-command-palette');
    assert.equal(resolveEditorKeyboardDecision(input({ key: 'space', keyDown: false, keyUp: true,
      shortcutsBlocked: true })).action, 'space-end');
  });

  test('撤销重做和画布缩放保持原快捷键约定', () => {
    assert.equal(resolveEditorKeyboardDecision(input({ key: 'z', commandPressed: true })).action, 'undo');
    assert.equal(resolveEditorKeyboardDecision(input({ key: 'z', commandPressed: true,
      shiftPressed: true })).action, 'redo');
    assert.equal(resolveEditorKeyboardDecision(input({ key: 'plus', commandPressed: true })).action, 'zoom-in');
    assert.equal(resolveEditorKeyboardDecision(input({ key: 'minus', commandPressed: true })).action, 'zoom-out');
  });

  test('方向键位移按 Shift 从 1 像素提升到 10 像素', () => {
    const normal = resolveEditorKeyboardDecision(input({ key: 'left' }));
    const fast = resolveEditorKeyboardDecision(input({ key: 'down', shiftPressed: true }));
    assert.deepEqual({ x: normal.moveX, y: normal.moveY }, { x: -1, y: 0 });
    assert.deepEqual({ x: fast.moveX, y: fast.moveY }, { x: 0, y: 10 });
  });

  test('Escape 只在顶栏可见时消费事件', () => {
    assert.equal(resolveEditorKeyboardDecision(input({ key: 'escape', chromeVisible: true })).action,
      'hide-chrome');
    assert.equal(resolveEditorKeyboardDecision(input({ key: 'escape', chromeVisible: false })).handled, false);
  });
});
