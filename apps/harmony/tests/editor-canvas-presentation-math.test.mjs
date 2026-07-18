import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import {
  editorBlendModeLabel,
  resolveEditorCanvasLiveEffects
} from '../entry/src/main/ets/services/editor/EditorCanvasPresentationMath.ts';

function adjustments(overrides = {}) {
  return {
    exposure: 0, contrast: 0, highlights: 0, shadows: 0, whites: 0, blacks: 0,
    temperature: 0, tint: 0, vibrance: 0, saturation: 0, texture: 0, clarity: 0,
    dehaze: 0, sharpening: 0, noiseReduction: 0,
    ...overrides
  };
}

describe('画布实时展示计算', () => {
  test('精确帧或原图模式返回完全中性效果', () => {
    const result = resolveEditorCanvasLiveEffects(
      adjustments({ exposure: 5, saturation: 100, temperature: 100 }),
      100,
      true
    );
    assert.deepEqual(result, {
      brightness: 1,
      contrast: 1,
      saturation: 1,
      blur: 0,
      colorMatrix: [1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0]
    });
  });

  test('拖动参数产生有界且可见的近似反馈', () => {
    const result = resolveEditorCanvasLiveEffects(adjustments({
      exposure: 2,
      contrast: 70,
      vibrance: 80,
      temperature: 60,
      noiseReduction: 100
    }), 20, false);
    assert.ok(result.brightness > 1);
    assert.ok(result.contrast > 1);
    assert.ok(result.saturation > 1);
    assert.ok(result.blur > 0 && result.blur <= 1.4);
    assert.ok(result.colorMatrix[0] > result.colorMatrix[12], '暖色温必须提高红色并压低蓝色');
  });

  test('混合模式名称使用统一中文投影', () => {
    assert.equal(editorBlendModeLabel('screen'), '滤色');
    assert.equal(editorBlendModeLabel('soft-light'), '柔光');
    assert.equal(editorBlendModeLabel('unknown'), '正常');
  });
});
