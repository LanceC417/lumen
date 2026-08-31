import test, { describe } from 'node:test';
import assert from 'node:assert/strict';
import { resolveEditorBackAction } from '../entry/src/main/ets/services/editor/EditorBackNavigationMath.ts';

const empty = {
  rawDevelopment: false, contextualFailure: false, feedback: false, serviceStatus: false,
  leaveProject: false, exportDialog: false, exportDelivery: false, newCanvas: false,
  deleteProject: false, editorToolDialog: false, businessDialog: false, historyPanel: false, editorView: false
};

describe('editor back navigation math', () => {
test('返回键一次只关闭最上层弹层', () => {
  assert.equal(resolveEditorBackAction({ ...empty, rawDevelopment: true, feedback: true }), 'cancel-raw');
  assert.equal(resolveEditorBackAction({ ...empty, exportDelivery: true }), 'close-export');
  assert.equal(resolveEditorBackAction({ ...empty, deleteProject: true }), 'close-delete-project');
  assert.equal(resolveEditorBackAction({ ...empty, businessDialog: true }), 'close-business-dialog');
  assert.equal(resolveEditorBackAction({ ...empty, editorToolDialog: true, editorView: true }), 'close-editor-tool');
  assert.equal(resolveEditorBackAction({ ...empty, historyPanel: true, editorView: true }), 'close-history');
});

test('编辑器返回项目首页，首页再交给系统退出', () => {
  assert.equal(resolveEditorBackAction({ ...empty, editorView: true }), 'open-home');
  assert.equal(resolveEditorBackAction(empty), 'system');
});
});
