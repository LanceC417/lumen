import assert from 'node:assert/strict';
import test, { describe } from 'node:test';
import { readFileSync } from 'node:fs';

const controller = readFileSync(new URL(
  '../entry/src/main/ets/pages/ProjectPageController.ets', import.meta.url
), 'utf8');
const home = readFileSync(new URL(
  '../entry/src/main/ets/components/LumenHomeComponents.ets', import.meta.url
), 'utf8');
const page = readFileSync(new URL('../entry/src/main/ets/pages/Index.ets', import.meta.url), 'utf8');
const dialogViewModel = readFileSync(new URL(
  '../entry/src/main/ets/pages/AppDialogPageViewModel.ets', import.meta.url
), 'utf8');

describe('project deletion safety contract', () => {
  test('确认删除后先隐藏项目并提供 8 秒撤销，再执行级联删除', () => {
    assert.match(controller, /undoDeleteProjectId = projectId/);
    assert.match(controller, /setTimeout[\s\S]*commitDelete[\s\S]*8000/);
    assert.match(controller, /undoDelete\(/);
    assert.match(controller, /原始照片不会被删除/);
    assert.match(home, /撤销删除/);
  });

  test('删除菜单将待删除项目显式接入响应式弹窗路由', () => {
    assert.match(home, /MenuItem\(\{ content: '删除项目' \}\)\.onClick\(\(\) => this\.onRequestDelete\(\)\)/,
      '删除项目必须用显式 MenuItem 点击事件和无框架冲突的回调名');
    assert.doesNotMatch(home, /^\s*onDelete: \(\) => void/m,
      '卡片回调不得命名为 onDelete，避免与 ArkUI 组件销毁语义冲突');
    assert.match(page, /pendingDeleteProjectId = projectId; this\.currentView = 'home-delete'/,
      '删除入口必须同步触发根页面响应式路由');
    assert.match(page, /if \(this\.currentView === 'home-delete'\) this\.deleteProjectDialog\(\)/,
      '删除确认必须由根页面直接渲染，不得再依赖不刷新的间接弹窗宿主');
    assert.doesNotMatch(dialogViewModel, /if \(project\.pendingDeleteProjectId !== ''\) return 'delete-project'/,
      '直接渲染删除确认时，全局宿主不得再渲染第二份弹窗');
    assert.match(page, /pendingDeleteProjectId = ''; this\.currentView = 'home'/);
  });
});
