import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import {
  editorBlendModeLabel,
  resolveEditorCanvasOpticalProxy,
  resolveEditorCanvasInteractiveTransition,
  resolveEditorCanvasLiveEffectDelta,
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
    assert.equal(result.brightness, 1, 'ArkUI brightness(2) 会直接变白，曝光不能走该修饰器');
    assert.ok(result.contrast > 1);
    assert.ok(result.saturation > 1);
    assert.ok(result.blur > 0 && result.blur <= 1.4);
    assert.ok(result.colorMatrix[0] > result.colorMatrix[12], '暖色温必须提高红色并压低蓝色');
  });

test('实时代理和最终像素管线使用同一指数曝光标尺', () => {
    const plusOne = resolveEditorCanvasLiveEffects(adjustments({ exposure: 1 }), 0, false);
    const plusTwo = resolveEditorCanvasLiveEffects(adjustments({ exposure: 2 }), 0, false);
    const minusOne = resolveEditorCanvasLiveEffects(adjustments({ exposure: -1 }), 0, false);
    assert.equal(plusOne.brightness, 1);
    assert.equal(plusTwo.brightness, 1);
    assert.equal(minusOne.brightness, 1);
    assert.equal(plusOne.colorMatrix[0], 2);
    assert.equal(plusTwo.colorMatrix[0], 4);
    assert.equal(minusOne.colorMatrix[0], 0.5);
  });

  test('混合模式名称使用统一中文投影', () => {
    assert.equal(editorBlendModeLabel('screen'), '滤色');
    assert.equal(editorBlendModeLabel('soft-light'), '柔光');
    assert.equal(editorBlendModeLabel('unknown'), '正常');
  });
});

test('已有精确帧时 Begin 为单位增量，拖动只叠加相对曝光', () => {
  const base = adjustments({ exposure: -0.5 });
  const begin = resolveEditorCanvasLiveEffectDelta(base, 23, base, 23);
  assert.deepEqual(begin.colorMatrix, [
    1, 0, 0, 0, 0,
    0, 1, 0, 0, 0,
    0, 0, 1, 0, 0,
    0, 0, 0, 1, 0
  ]);
  assert.equal(begin.contrast, 1);
  assert.equal(begin.saturation, 1);

  const next = { ...base, exposure: 0.5 };
  const moving = resolveEditorCanvasLiveEffectDelta(base, 23, next, 23);
  assert.ok(Math.abs(moving.colorMatrix[0] - 2) < 1e-9);
  assert.ok(Math.abs(moving.colorMatrix[6] - 2) < 1e-9);
  assert.ok(Math.abs(moving.colorMatrix[12] - 2) < 1e-9);
});

test('常驻画布状态按精确帧存在与否选择相对或绝对 GPU 效果', () => {
  const committed = adjustments({ exposure: -0.5 });
  const relative = resolveEditorCanvasInteractiveTransition(
    committed, 23, 'exposure', -0.5, 0.5, true
  );
  assert.ok(Math.abs(relative.colorMatrix[0] - 2) < 1e-9);
  const absolute = resolveEditorCanvasInteractiveTransition(
    committed, 23, 'exposure', -0.5, 0.5, false
  );
  assert.ok(Math.abs(absolute.colorMatrix[0] - Math.pow(2, 0.5) * 1.23) < 1e-9);
});

test('细节参数拖动使用轻量 GPU 增量并保持画面即时变化', () => {
  const committed = adjustments({ texture: 8, clarity: 5, dehaze: 2, sharpening: 10 });
  const texture = resolveEditorCanvasInteractiveTransition(
    committed, 0, 'texture', 8, 70, true
  );
  const clarity = resolveEditorCanvasInteractiveTransition(
    committed, 0, 'clarity', 5, 65, true
  );
  const dehaze = resolveEditorCanvasInteractiveTransition(
    committed, 0, 'dehaze', 2, 60, true
  );
  const denoise = resolveEditorCanvasInteractiveTransition(
    committed, 0, 'noise-reduction', 0, 80, true
  );
  assert.ok(texture.contrast > 1);
  assert.ok(clarity.contrast > 1);
  assert.ok(dehaze.contrast > 1 && dehaze.saturation > 1);
  assert.ok(denoise.blur > 0);
});

test('光学参数拖动先产生连续 GPU 几何代理', () => {
  const begin = resolveEditorCanvasOpticalProxy('geometry-k1', -0.4, -0.4);
  const moving = resolveEditorCanvasOpticalProxy('geometry-k1', -0.4, 0.6);
  const horizon = resolveEditorCanvasOpticalProxy('geometry-horizon', 2, 17);
  const perspective = resolveEditorCanvasOpticalProxy('geometry-vertical-perspective', 0, 60);
  assert.deepEqual(begin, { scaleX: 1, scaleY: 1, offsetX: 0, offsetY: 0, rotation: 0 });
  assert.ok(moving.scaleX > 1 && moving.scaleY > 1);
  assert.equal(horizon.rotation, 15);
  assert.ok(perspective.scaleY > 1);
});
