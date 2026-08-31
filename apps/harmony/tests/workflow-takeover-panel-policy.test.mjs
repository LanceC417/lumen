import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { describe, test } from 'node:test';

const source = readFileSync(new URL(
  '../entry/src/main/ets/components/LumenWorkflowTakeoverPanel.ets', import.meta.url), 'utf8');

describe('风光结果检查器接管卡', () => {
  test('默认轻量折叠，复用现有编辑器而不是新增导航', () => {
    assert.ok(source.split('\n').length < 150);
    assert.match(source, /private expanded: boolean = false/);
    assert.match(source, /第 5 步 · 精调与导出/);
    assert.doesNotMatch(source, /from .*services\/|from .*pages\//);
  });

  test('全部操作委托真实回调，来源刷依据显式能力显示', () => {
    for (const callback of [
      'onPrepare', 'onToggleDiagnostics', 'onSourceBrush', 'onEditMask',
      'onHeal', 'onClone', 'onReopenRecipe', 'onOpenWorkbench'
    ]) {
      assert.match(source, new RegExp(`this\\.${callback}\\b`));
    }
    assert.match(source, /if \(this\.supportsSourceBrush\)/);
    assert.match(source, /\.enabled\(!this\.busy\)/);
  });
});
