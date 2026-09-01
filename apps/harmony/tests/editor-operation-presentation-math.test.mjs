import test, { describe } from 'node:test';
import assert from 'node:assert/strict';
import {
  formatEditorFileSize,
  localRepairPhaseLabel,
  pixelBrushPhaseLabel,
  sourceFrameBrushPhaseLabel
} from '../entry/src/main/ets/services/editor/EditorOperationPresentationMath.ts';

describe('editor operation presentation math', () => {
test('长任务阶段键映射为一致的中文说明', () => {
  assert.equal(pixelBrushPhaseLabel('painting'), '合成笔触');
  assert.equal(localRepairPhaseLabel('repairing', true), '克隆像素');
  assert.equal(localRepairPhaseLabel('repairing', false), '融合修复');
  assert.equal(sourceFrameBrushPhaseLabel('verifying'), '检查图像');
  assert.equal(sourceFrameBrushPhaseLabel('committing'), '保存编辑结果');
  assert.equal(pixelBrushPhaseLabel('unknown'), '处理中');
});

test('文件大小按 KB 和 MB 提供稳定的一位小数', () => {
  assert.equal(formatEditorFileSize(1536), '1.5 KB');
  assert.equal(formatEditorFileSize(2 * 1024 * 1024), '2.0 MB');
});
});
