import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { describe, test } from 'node:test';

const pagePath = new URL('../entry/src/main/ets/pages/Index.ets', import.meta.url);

function pageSource() {
  return readFileSync(pagePath, 'utf8');
}

describe('Index 页面拆分门禁', () => {
  test('页面规模和响应式字段保持在新基线内', () => {
    const source = pageSource();
    const lines = source.split(/\r?\n/).length;
    const reactiveFields = source.match(/^\s*@(State|StorageLink|StorageProp|Prop|Link|ObjectLink)\b/gm) ?? [];
    const builders = source.match(/^\s*@Builder\b/gm) ?? [];
    assert.ok(lines <= 2_550, `Index.ets 达到 ${lines} 行，必须先拆分再新增功能`);
    assert.ok(reactiveFields.length <= 17,
      `Index.ets 响应式字段达到 ${reactiveFields.length} 个，必须归入状态域`);
    assert.ok(builders.length <= 32,
      `Index.ets Builder 达到 ${builders.length} 个，新增界面必须使用独立组件`);
  });

  test('页面持续使用状态域、查询模型和独立控制器', () => {
    const source = pageSource();
    for (const boundary of [
      'IndexPageState',
      'EditorPageQuery',
      'WorkflowPageViewModel',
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
      'WorkflowTakeoverPageController',
      'WorkflowStartPageController',
      'LayerCreationPageController',
      'EditorCanvasInteractionController',
      'EditorDocumentPageController',
      'ExternalEntryPageController',
      'EditorProjectLifecycleController',
      'TextFontPageController',
      'WorkflowHomePageController',
      'EditorCanvasPageViewModel',
      'EditorLayerPageViewModel',
      'EditorCommandPageController',
      'AppShellPageController',
      'AppDialogPageViewModel',
      'HomePageController'
    ]) {
      assert.match(source, new RegExp(`\\b${boundary}\\b`), `${boundary} 边界不得被内联回页面`);
    }
  });

  test('已迁移的高副作用方法不得回流页面', () => {
    const source = pageSource();
    for (const method of [
      'refreshWorkflowJobs',
      'executePreparedWorkflow',
      'retryWorkflowResultDelivery',
      'importFromFilePicker',
      'importFromClipboard',
      'handleImportResult',
      'confirmRawDevelopment',
      'openLayerMaskEditor',
      'handleLayerMaskTouch',
      'submitFeedback',
      'applyTemporalCandidateDecisions',
      'applyTimelapseFrameDecisions',
      'startBatchExport',
      'exportCurrentCanvas',
      'applyEditorKeyboardAction',
      'homeProjectPresentations',
      'homeWorkflowPresentations',
      'handleHomeAction',
      'editorCanvasPresentations',
      'adjustmentPreviewForLayer',
      'selectedLayerNeedsRasterAdjustmentPreview',
      'editorVisibleCanvasLayers',
      'runRawProbe',
      'loadSystemFonts',
      'importFontFile'
    ]) {
      assert.doesNotMatch(source, new RegExp(`private\\s+(async\\s+)?${method}\\s*\\(`),
        `${method} 已迁入控制器，不得回流 Index.ets`);
    }
  });
});
