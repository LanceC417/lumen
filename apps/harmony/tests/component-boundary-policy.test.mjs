import assert from 'node:assert/strict';
import { readdirSync, readFileSync, statSync } from 'node:fs';
import { join } from 'node:path';
import { describe, test } from 'node:test';

const componentRoot = new URL('../entry/src/main/ets/components/', import.meta.url);

function source(relativePath) {
  return readFileSync(new URL(relativePath, import.meta.url), 'utf8');
}

function componentFiles(directory) {
  const files = [];
  for (const name of readdirSync(directory)) {
    const child = join(directory, name);
    if (statSync(child).isDirectory()) {
      files.push(...componentFiles(child));
    } else if (name.endsWith('.ets')) {
      files.push(child);
    }
  }
  return files;
}

describe('ArkUI 组件边界', () => {
  test('展示组件不直接依赖页面或业务服务', () => {
    for (const file of componentFiles(componentRoot.pathname)) {
      const content = readFileSync(file, 'utf8');
      assert.doesNotMatch(content, /from\s+['"][^'"]*pages\//,
        `${file} 不得反向依赖页面`);
      assert.doesNotMatch(content, /from\s+['"][^'"]*services\//,
        `${file} 只能接收展示数据和动作回调，不得直接调用服务`);
    }
  });

  test('首页、画布、底栏和工作流弹窗保持独立组件', () => {
    const page = source('../entry/src/main/ets/pages/Index.ets');
    for (const componentName of [
      'LumenHomeShell',
      'LumenEditorCanvasSurface',
      'LumenEditorBottomDock'
    ]) {
      assert.match(page, new RegExp(`\\b${componentName}\\b`),
        `${componentName} 必须由页面组合，不能重新内联成巨型 Builder`);
    }
    const workflowSection = source('../entry/src/main/ets/pages/WorkflowStartPageSection.ets');
    assert.match(page, /\bWorkflowStartPageSection\b/,
      '工作流启动界面必须通过独立装配组件展示');
    assert.match(workflowSection, /\bLumenWorkflowStartDialog\b/,
      '页面装配组件必须继续组合独立的工作流展示组件');
    assert.match(workflowSection, /@ObjectLink state: WorkflowPageState/,
      '工作流装配层必须观察共享状态而不是复制页面状态');
    assert.doesNotMatch(page,
      /private\s+(homeShell|editorBottomDock|editorCanvasPanel|editorCanvasContent|workflowRecipeControls|workflowStartDialog)\s*\(/,
      '已迁移的视图不得以旧 Builder 名称回流 Index.ets');
  });

  test('新增组件保持单文件可接手规模', () => {
    for (const file of componentFiles(componentRoot.pathname)) {
      const content = readFileSync(file, 'utf8');
      const lines = content.split(/\r?\n/).length;
      assert.ok(lines <= 1_200, `${file} 达到 ${lines} 行，必须继续按职责拆分`);
    }
  });

  test('页面把高副作用状态域委派给独立控制器', () => {
    const page = source('../entry/src/main/ets/pages/Index.ets');
    for (const controllerName of [
      'ProjectPageController',
      'EditorLayerPageController',
      'EditorLibraryPageController',
      'ImportPageController',
      'RawDevelopmentPageController',
      'LayerMaskPageController',
      'SelectionToolController',
      'LocalRepairToolController',
      'SourceFrameBrushController',
      'CanvasExportPageController',
      'BatchExportPageController',
      'FeedbackPageController',
      'WorkflowJobPageController',
      'WorkflowReviewResultController',
      'EditorAdjustmentPageController',
      'EditorCanvasInteractionController',
      'EditorDocumentPageController',
      'EditorCommandPageController',
      'AppShellPageController',
      'HomePageController'
    ]) {
      assert.match(page, new RegExp(`\\b${controllerName}\\b`),
        `${controllerName} 必须保持为页面外的职责边界`);
    }
    assert.doesNotMatch(page,
      /private\s+(editorHistory|rawDevelopmentCancelToken|rawPreviewTimer|workflowPollTimer|layerMaskBrushPoints)\b/,
      '已经迁出的计时器、取消令牌和历史数组不得回流页面');
  });
});
