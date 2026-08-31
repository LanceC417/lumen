import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test, { describe } from 'node:test';

const contracts = readFileSync(new URL(
  '../entry/src/main/ets/pages/IndexPageContracts.ets', import.meta.url
), 'utf8');
const controller = readFileSync(new URL(
  '../entry/src/main/ets/pages/EditorDocumentPageController.ets', import.meta.url
), 'utf8');
const panel = readFileSync(new URL(
  '../entry/src/main/ets/components/LumenEditorHistoryPanel.ets', import.meta.url
), 'utf8');
const topBar = readFileSync(new URL(
  '../entry/src/main/ets/components/LumenEditorTopBar.ets', import.meta.url
), 'utf8');
const page = readFileSync(new URL(
  '../entry/src/main/ets/pages/Index.ets', import.meta.url
), 'utf8');

describe('可展开历史记录', () => {
  test('保留 50 步，并通过同一个历史控制器恢复任意节点', () => {
    assert.match(contracts, /MAX_EDITOR_HISTORY_STEPS: number = 50/);
    assert.match(controller, /restoreHistoryAt[\s\S]*history\.restoreAt\(index\)/);
    assert.match(panel, /ForEach\(this\.items/);
    assert.match(panel, /onSelect\(item\.index\)/);
    assert.match(panel, /history-\$\{item\.index\}-\$\{item\.selected \? 'current' : \(item\.future \? 'future' : 'past'\)\}/,
      'history rows must be rebuilt when the current/future state changes on API 23');
  });

  test('顶栏提供明确可发现的历史入口', () => {
    assert.match(topBar, /历史 \$\{this\.historyLabel\}/);
    assert.match(topBar, /onHistory/);
  });

  test('历史分支确认区出现时为按钮预留可见高度', () => {
    assert.match(panel,
      /reservedHeight = this\.pendingBranchIndex >= 0 \? 310 : 170/,
      'branch confirmation must reduce the scroll viewport instead of being clipped below the panel');
    assert.match(panel, /constraintSize\(\{ maxHeight: this\.historyScrollMaxHeight\(\) \}\)/);
  });

  test('恢复会话后再刷新滑轨版本，画面和数值保持同一历史节点', () => {
    assert.match(page,
      /private restoreHistoryAt[\s\S]{0,220}restoreHistoryAt\(this\.editorDocumentPageBridge\(\), index\)[\s\S]{0,220}editorAdjustmentUiNonce \+= 1/);
    assert.doesNotMatch(page,
      /private restoreHistoryAt[\s\S]{0,100}editorAdjustmentUiNonce \+= 1[\s\S]{0,180}restoreHistoryAt\(/,
      'the revision must not publish before the restored session');
  });
});
