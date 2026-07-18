import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { describe, test } from 'node:test';

const source = readFileSync(new URL(
  '../entry/src/main/ets/services/editor/EditorHistoryController.ets', import.meta.url
), 'utf8');
const page = readFileSync(new URL('../entry/src/main/ets/pages/Index.ets', import.meta.url), 'utf8');
const documentController = readFileSync(new URL(
  '../entry/src/main/ets/pages/EditorDocumentPageController.ets', import.meta.url
), 'utf8');

describe('编辑历史职责边界', () => {
  test('历史节点必须通过显式会话复制创建', () => {
    assert.match(source, /EditorSessionService\.cloneSession/);
    assert.doesNotMatch(source, /JSON\.parse|JSON\.stringify/);
  });

  test('页面不再直接维护历史数组和游标', () => {
    assert.doesNotMatch(page, /private editorHistory:/);
    assert.doesNotMatch(page, /private editorHistoryCursor/);
    assert.doesNotMatch(page, /EditorHistoryController/);
    assert.match(page, /EditorDocumentPageController/);
    assert.match(documentController, /private history: EditorHistoryController/);
  });
});
