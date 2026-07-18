import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import {
  editorToolImagePoint,
  editorToolPreviewPoint,
  editorToolPreviewRect,
  LOCAL_REPAIR_TOOL_VIEWPORT,
  resolveEditorToolViewport,
  SELECTION_TOOL_VIEWPORT,
  SOURCE_FRAME_TOOL_VIEWPORT
} from '../entry/src/main/ets/services/editor/EditorToolViewportMath.ts';

describe('像素工具预览窗口', () => {
  test('三类工具遵守各自的横屏尺寸边界', () => {
    const selection = resolveEditorToolViewport(1400, 900, 4000, 2000, SELECTION_TOOL_VIEWPORT);
    const repair = resolveEditorToolViewport(1400, 900, 4000, 2000, LOCAL_REPAIR_TOOL_VIEWPORT);
    const source = resolveEditorToolViewport(1400, 900, 4000, 2000, SOURCE_FRAME_TOOL_VIEWPORT);
    assert.deepEqual([selection.previewWidth, selection.previewHeight], [700, 620]);
    assert.deepEqual([repair.previewWidth, repair.previewHeight], [700, 480]);
    assert.deepEqual([source.previewWidth, source.previewHeight], [760, 650]);
  });

  test('横图在预览区等比居中且坐标可逆', () => {
    const view = resolveEditorToolViewport(1200, 800, 6000, 4000, SELECTION_TOOL_VIEWPORT);
    const preview = editorToolPreviewPoint(view, 3000, 2000);
    const restored = editorToolImagePoint(view, preview.x, preview.y);
    assert.ok(restored);
    assert.ok(Math.abs(restored.x - 3000) < 1e-9);
    assert.ok(Math.abs(restored.y - 2000) < 1e-9);
  });

  test('留白区域不会被映射成原图边缘笔触', () => {
    const view = resolveEditorToolViewport(1200, 800, 1000, 3000, SOURCE_FRAME_TOOL_VIEWPORT);
    assert.equal(editorToolImagePoint(view, 0, view.previewHeight / 2), undefined);
  });

  test('拖拽矩形不依赖起止方向', () => {
    const view = resolveEditorToolViewport(1200, 800, 1000, 500, LOCAL_REPAIR_TOOL_VIEWPORT);
    const rect = editorToolPreviewRect(view, 800, 400, 200, 100);
    assert.ok(rect.width > 0 && rect.height > 0);
    assert.equal(rect.left, editorToolPreviewPoint(view, 200, 100).x);
    assert.equal(rect.top, editorToolPreviewPoint(view, 200, 100).y);
  });
});
