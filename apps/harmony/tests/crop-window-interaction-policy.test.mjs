import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { describe, test } from 'node:test';

const root = new URL('../entry/src/main/ets/', import.meta.url);

describe('裁切窗口交互策略', () => {
  test('画布拥有遮罩、三分网格、框内移动以及四边四角热区', () => {
    const source = readFileSync(new URL('components/LumenEditorCropOverlay.ets', root), 'utf8');
    for (const handle of [
      "'move'", "'left'", "'right'", "'top'", "'bottom'",
      "'top-left'", "'top-right'", "'bottom-left'", "'bottom-right'"
    ]) assert.match(source, new RegExp(`dragTarget\\(${handle}`));
    assert.match(source, /frameWidth\(\) \/ 3/);
    assert.match(source, /#99000000/);
    assert.match(source, /position\(\{ x: this\.targetX\(handle\), y: this\.targetY\(handle\) \}\)/,
      '拖拽热区必须实时读取裁切状态，不能缓存首次 Builder 坐标');
  });

  test('裁切面板不再让用户用四条百分比滑轨猜测结果', () => {
    const source = readFileSync(new URL('components/LumenEditorAdjustmentPanel.ets', root), 'utf8');
    const basicCropStart = source.indexOf("if (this.basicOnly)");
    const advancedCropStart = source.indexOf("} else {", basicCropStart);
    const basicCropPanel = source.slice(basicCropStart, advancedCropStart);
    assert.doesNotMatch(basicCropPanel, /geometry-crop-(left|top|right|bottom)/);
    assert.match(basicCropPanel, /拖动四边或四角裁切/);
    assert.match(basicCropPanel, /恢复完整画面/);
  });

  test('拖动过程只更新轻量状态，松手才提交几何裁切', () => {
    const page = readFileSync(new URL('pages/Index.ets', root), 'utf8');
    const controller = readFileSync(new URL('pages/EditorAdjustmentPageController.ets', root), 'utf8');
    assert.match(page, /onCropFrameChange:[\s\S]*previewCropMargins/);
    assert.match(controller, /previewCropMargins[\s\S]*editorCropLeftPercent = left \* 100/);
    assert.match(page, /onCropFrameCommit:[\s\S]*commitCropMargins/);
    assert.match(controller, /if \(requestPreview\) bridge\.requestInteractiveGeometryPreview\(\)/);
  });

  test('应用和取消都结束裁切模式，应用同时同步文档边界', () => {
    const page = readFileSync(new URL('pages/Index.ets', root), 'utf8');
    const controller = readFileSync(new URL('pages/EditorAdjustmentPageController.ets', root), 'utf8');
    const canvasViewModel = readFileSync(new URL('pages/EditorCanvasPageViewModel.ets', root), 'utf8');
    const canvas = readFileSync(new URL('components/LumenEditorCanvasLayer.ets', root), 'utf8');
    const coordinator = readFileSync(new URL('services/render/EditorPreviewCoordinator.ets', root), 'utf8');
    const previewService = readFileSync(new URL('services/render/AdjustmentPreviewService.ets', root), 'utf8');
    assert.match(controller, /exitCropEditing[\s\S]*editorDockGroup = 'adjust'/);
    assert.match(page, /onApplyCrop:[^\n]*applyCropDraft\(true\)[^\n]*exitCropEditing/);
    assert.match(page, /onCancelCrop:[^\n]*cancelCropDraft\(false\)[^\n]*exitCropEditing/);
    assert.match(page, /syncSinglePhotoDocumentToCrop/);
    assert.match(controller, /setDocumentDimensions\(session, output\.width, output\.height\)/);
    assert.match(canvas, /opacity\(this\.showExactPreview \|\| this\.showCropProxy \? 0 : 1\)/,
      '精确裁切帧显示后必须隐藏完整底图，避免被裁区域从底层透出');
    assert.match(canvas, /exactPreviewWidth/);
    assert.match(canvas, /width\(this\.exactFrameWidth\(\)\)\.height\(this\.exactFrameHeight\(\)\)/,
      '裁切精确帧必须按真实输出宽高比布局，不能强制拉伸回 900×600');
    assert.match(canvas, /opacity\(this\.showCropProxy && !this\.showExactPreview \? 1 : 0\)/,
      '高清裁切帧生成期间必须立即展示轻量裁切代理，不能继续显示完整原图');
    assert.match(canvas, /this\.cropProxyContent\(\)/,
      '裁切代理必须常驻预热，不能在点击应用后才创建图像节点');
    assert.match(canvas, /Image\(this\.cropProxyUri\)/,
      '轻量裁切代理必须使用已预热的显示资源');
    assert.match(canvasViewModel, /cropProxyUri: basePreviewUri/,
      '提交裁切时必须复用已解码的完整显示代理，不能重新读取原片');
    assert.doesNotMatch(canvasViewModel, /cropProxyUri: EditorPageQuery\.displayImageUri\(source\.assetUri\)/,
      '原片解码不得阻塞裁切提交首帧');
    assert.match(previewService, /writePreviewPng[\s\S]*frameKey: `file-/,
      '精确裁切帧必须发布为 ArkUI 可稳定显示的本地 URI，不能回退到完整底图');
    assert.match(canvas, /clip\(true\)[\s\S]*proxyFrameWidth/);
    assert.match(coordinator, /adjustmentSignature\(layer: EditorLayer, _documentVersion: number\)/);
    assert.doesNotMatch(coordinator, /return `\$\{layer\.id\}-\$\{documentVersion\}`/,
      '自动保存只递增文档版本，不能让刚生成的裁切帧失效');
  });
});
