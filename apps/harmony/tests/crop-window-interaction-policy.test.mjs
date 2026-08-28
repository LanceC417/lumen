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
});
