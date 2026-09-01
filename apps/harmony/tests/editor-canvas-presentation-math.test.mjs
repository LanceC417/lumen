import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import {
  editorBlendModeLabel,
  resolveEditorCanvasInteractiveTransition,
  resolveEditorCanvasLiveEffectDelta,
  resolveEditorCanvasLiveEffects,
  supportsEditorRealtimeGpuProxy
} from '../entry/src/main/ets/services/editor/EditorCanvasPresentationMath.ts';

function adjustments(overrides = {}) {
  return {
    exposure: 0, contrast: 0, highlights: 0, shadows: 0, whites: 0, blacks: 0,
    temperature: 0, tint: 0, vibrance: 0, saturation: 0, texture: 0, clarity: 0,
    dehaze: 0, sharpening: 0, noiseReduction: 0,
    ...overrides
  };
}

function applyColorMatrix(matrix, color) {
  return [0, 1, 2].map((row) =>
    matrix[row * 5] * color[0] + matrix[row * 5 + 1] * color[1] +
    matrix[row * 5 + 2] * color[2] + matrix[row * 5 + 4]);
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
    assert.equal(result.contrast, 1, '对比度必须由保色亮度矩阵表达，不能再走逐通道 UI contrast');
    assert.ok(result.saturation > 1);
    assert.ok(result.blur > 0 && result.blur <= 1.4);
    assert.ok(result.colorMatrix[0] > result.colorMatrix[12], '暖色温必须提高红色并压低蓝色');
    assert.notDeepEqual(result.colorMatrix, resolveEditorCanvasLiveEffects(adjustments(), 0, true).colorMatrix);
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
  const relativeMid = applyColorMatrix(relative.colorMatrix, [0.5, 0.5, 0.5]);
  assert.ok(relativeMid[0] > 0.5, '正式曲线拟合后的 +1 EV 必须提亮中灰');
  assert.ok(relativeMid[0] <= 1, '高光肩部会约束显示代理，不能用无界的 2x 倍率');
  const absolute = resolveEditorCanvasInteractiveTransition(
    committed, 23, 'exposure', -0.5, 0.5, false
  );
  assert.ok(Math.abs(absolute.colorMatrix[0] - Math.pow(2, 0.5 + 0.23)) < 1e-9);
});

test('亮度极值按正式 Logit 色调曲线拟合，不会在松手前把画面压黑', () => {
  const base = adjustments({ exposure: 1.6 });
  const moving = resolveEditorCanvasInteractiveTransition(base, -41, 'brightness', -41, -94, true);
  const neutralMid = applyColorMatrix(moving.colorMatrix, [0.5, 0.5, 0.5]);
  assert.ok(neutralMid[0] > 0.4 && neutralMid[0] < 0.5,
    'brightness -94 is an odds-space shift, not an almost-black exposure multiplier');
  assert.ok(Math.abs(neutralMid[0] - neutralMid[1]) < 1e-9);
  assert.ok(Math.abs(neutralMid[1] - neutralMid[2]) < 1e-9);
});

test('高光与阴影实时代理保持中性灰，不因逐通道运算产生色偏', () => {
  const base = adjustments({ exposure: 0.7, contrast: 18, highlights: -20, shadows: 15 });
  for (const [id, from, to] of [['highlights', -20, 75], ['shadows', 15, -65],
    ['contrast', 18, -70]]) {
    const moving = resolveEditorCanvasInteractiveTransition(base, 0, id, from, to, true);
    const neutral = applyColorMatrix(moving.colorMatrix, [0.42, 0.42, 0.42]);
    assert.ok(Math.abs(neutral[0] - neutral[1]) < 1e-9, id);
    assert.ok(Math.abs(neutral[1] - neutral[2]) < 1e-9, id);
  }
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
  assert.notDeepEqual(texture.colorMatrix, resolveEditorCanvasLiveEffects(adjustments(), 0, true).colorMatrix);
  assert.notDeepEqual(clarity.colorMatrix, resolveEditorCanvasLiveEffects(adjustments(), 0, true).colorMatrix);
  assert.equal(dehaze.contrast, 1);
  assert.ok(dehaze.saturation > 1);
  assert.ok(denoise.blur > 0);
});

test('相对矩阵完整组合后与下一绝对状态一致，避免松手时偏色', () => {
  const base = adjustments({ exposure: -0.4, contrast: 32, temperature: 18, tint: -7 });
  const next = adjustments({ exposure: 0.7, contrast: 68, temperature: 18, tint: -7 });
  const baseEffect = resolveEditorCanvasLiveEffects(base, 0, false);
  const nextEffect = resolveEditorCanvasLiveEffects(next, 0, false);
  const relative = resolveEditorCanvasLiveEffectDelta(base, 0, next, 0);
  for (const color of [[0.1, 0.25, 0.8], [0.7, 0.45, 0.15], [0.5, 0.5, 0.5]]) {
    const composed = applyColorMatrix(relative.colorMatrix, applyColorMatrix(baseEffect.colorMatrix, color));
    const expected = applyColorMatrix(nextEffect.colorMatrix, color);
    for (let channel = 0; channel < 3; channel += 1) {
      assert.ok(Math.abs(composed[channel] - expected[channel]) < 1e-8);
    }
  }
});

test('普通光线与色彩控件均走常驻高质量 GPU 代理，局部与光学仍走真实像素草稿', () => {
  for (const id of ['exposure', 'brightness', 'contrast', 'highlights', 'shadows', 'whites', 'blacks',
    'temperature', 'tint', 'vibrance', 'saturation', 'texture', 'clarity', 'dehaze',
    'sharpening', 'noise-reduction']) {
    assert.equal(supportsEditorRealtimeGpuProxy(id), true, id);
  }
  for (const id of ['vignette', 'curve-master', 'hsl-red-hue', 'lut-strength', 'geometry-k1']) {
    assert.equal(supportsEditorRealtimeGpuProxy(id), false, id);
  }
});
