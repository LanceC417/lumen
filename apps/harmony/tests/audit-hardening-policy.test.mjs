import assert from 'node:assert/strict';
import fs from 'node:fs';
import test, { describe } from 'node:test';

function source(relativePath) {
  return fs.readFileSync(new URL(relativePath, import.meta.url), 'utf8');
}

describe('full-audit hardening policy', () => {
  test('蒙版跟随几何映射，并在预览、直方图和导出使用同一管线', () => {
    const geometryMath = source('../entry/src/main/ets/services/render/GeometryMath.ts');
    const geometryService = source('../entry/src/main/ets/services/render/GeometryPipelineService.ets');
    const preview = source('../entry/src/main/ets/services/render/AdjustmentPreviewService.ets');
    const histogram = source('../entry/src/main/ets/services/render/EditorHistogramService.ets');
    const canvasExport = source('../entry/src/main/ets/services/render/CanvasExportService.ets');

    assert.match(geometryMath, /export function transformMaskCoverage/);
    assert.match(geometryMath, /mapOutputPixelToSourceInto\(x, y, mappingState, coordinate\)/);
    assert.match(geometryService, /static transformMask\(/);
    for (const consumer of [preview, histogram, canvasExport]) {
      assert.match(consumer, /GeometryPipelineService\.transformMask\(/);
    }
  });

  test('蒙版编辑进入主画布与右侧检查器，且生成动作仍先建立可见编辑状态', () => {
    const page = source('../entry/src/main/ets/pages/LayerMaskPageController.ets');
    const canvas = source('../entry/src/main/ets/components/LumenEditorCanvasLayer.ets');
    const index = source('../entry/src/main/ets/pages/Index.ets');
    const dialogHost = source('../entry/src/main/ets/pages/AppDialogPageViewModel.ets');

    assert.match(page, /private preferredMaskSize\(/);
    assert.match(page, /openAndRunAction/);
    assert.match(page, /await this\.open\(bridge, false\);[\s\S]{0,120}showLayerMaskDialog/);
    assert.match(page, /bridge\.chrome\.editorDockGroup = 'local'/);
    assert.match(page, /bridge\.chrome\.editorInspectorVisible = true/);
    assert.match(canvas, /export struct LumenEditorMaskOverlay/);
    assert.match(canvas, /!this\.state\.cropEditing && !this\.state\.maskEditing/);
    assert.match(index, /if \(this\.maskState\.showLayerMaskDialog\) this\.layerMaskDialog\(\)/);
    assert.doesNotMatch(index, /activeGlobalDialog\(\) === 'layer-mask'/);
    assert.doesNotMatch(dialogHost, /if \(mask\.showLayerMaskDialog\) return 'layer-mask'/);
  });

  test('会话派生预览更新不会反向修改历史快照', () => {
    const session = source('../entry/src/main/ets/services/editor/EditorSessionService.ets');

    assert.match(session,
      /if \(next\.document\.importedAsset\.uri === sourceAssetUri\) \{[\s\S]{0,180}copyImportedAsset/);
    assert.match(session,
      /private static copyDocument[\s\S]{0,420}importedAsset: EditorSessionService\.copyImportedAsset/);
  });

  test('异步结果和轮询任务具备显式回收路径', () => {
    const previewService = source('../entry/src/main/ets/services/render/AdjustmentPreviewService.ets');
    const coordinator = source('../entry/src/main/ets/services/render/EditorPreviewCoordinator.ets');
    const workflow = source('../entry/src/main/ets/pages/WorkflowJobPageController.ets');
    const page = source('../entry/src/main/ets/pages/Index.ets');

    assert.match(previewService, /static discardUnpublishedPreview\(/);
    assert.match(coordinator, /AdjustmentPreviewService\.discardUnpublishedPreview\(result\)/);
    assert.match(workflow, /dispose\(\): void[\s\S]{0,180}clearInterval/);
    assert.match(page, /aboutToDisappear\(\)[\s\S]{0,240}workflowJobPageController\.dispose\(\)/);
  });

  test('反向代理不信任客户端伪造的转发链', () => {
    const nginx = source('../../../infra/nginx.conf');
    assert.match(nginx, /proxy_set_header X-Forwarded-For \$remote_addr;/);
    assert.doesNotMatch(nginx, /proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;/);
  });
});
