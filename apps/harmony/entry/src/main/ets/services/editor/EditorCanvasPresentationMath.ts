/** 画布实时代理只需要的调整字段，避免纯 Math 模块依赖 ArkTS 会话模型。 */
export interface EditorCanvasAdjustmentInput {
  exposure: number;
  contrast: number;
  highlights: number;
  shadows: number;
  whites: number;
  blacks: number;
  temperature: number;
  tint: number;
  vibrance: number;
  saturation: number;
  texture: number;
  clarity: number;
  dehaze: number;
  sharpening: number;
  noiseReduction: number;
}

export interface EditorCanvasLiveEffects {
  brightness: number;
  contrast: number;
  saturation: number;
  blur: number;
  colorMatrix: number[];
}

/** 光学精确帧尚未完成时的轻量几何代理；数值均表示相对手势起点的增量。 */
export interface EditorCanvasOpticalProxy {
  scaleX: number;
  scaleY: number;
  offsetX: number;
  offsetY: number;
  rotation: number;
}

const IDENTITY_COLOR_MATRIX: number[] = [
  1, 0, 0, 0, 0,
  0, 1, 0, 0, 0,
  0, 0, 1, 0, 0,
  0, 0, 0, 1, 0
];

function clamp(value: number, minimum: number, maximum: number): number {
  return Math.max(minimum, Math.min(maximum, Number.isFinite(value) ? value : minimum));
}

function identityLiveEffects(): EditorCanvasLiveEffects {
  return {
    brightness: 1,
    contrast: 1,
    saturation: 1,
    blur: 0,
    colorMatrix: IDENTITY_COLOR_MATRIX.slice()
  };
}

function absoluteLiveEffects(
  adjustments: EditorCanvasAdjustmentInput,
  legacyBrightness: number
): EditorCanvasLiveEffects {
  // 与最终像素管线使用相同的指数曝光/对比度标尺，避免松手精确化时大幅跳变。
  const toneGain = 1 + adjustments.shadows * 0.0014 + adjustments.highlights * 0.0011 +
    adjustments.whites * 0.0009 + adjustments.blacks * 0.0007;
  const luminanceGain = Math.pow(2, clamp(adjustments.exposure, -5, 5)) *
    Math.max(0.05, 1 + legacyBrightness / 100) * Math.max(0.2, toneGain);
  const contrast = Math.pow(2, adjustments.contrast / 100) * (1 + adjustments.clarity / 420 +
    adjustments.texture / 650 + adjustments.dehaze / 300 +
    (adjustments.whites - adjustments.blacks) / 900 + adjustments.sharpening / 850);
  const saturation = Math.max(0, 1 + adjustments.saturation / 100) *
    Math.max(0, 1 + adjustments.vibrance * 0.0065 + adjustments.dehaze * 0.0016);
  const blur = adjustments.noiseReduction / 85 +
    Math.max(0, 0 - adjustments.texture) / 260 +
    Math.max(0, 0 - adjustments.clarity) / 300;
  const redGain = clamp(luminanceGain *
    (1 + adjustments.temperature * 0.0022 + adjustments.tint * 0.0007), 0.025, 8);
  const greenGain = clamp(luminanceGain * (1 - adjustments.tint * 0.0014), 0.025, 8);
  const blueGain = clamp(luminanceGain *
    (1 - adjustments.temperature * 0.0022 + adjustments.tint * 0.0007), 0.025, 8);

  return {
    // ArkUI brightness 并非 CSS 乘法：本机 SDK 明确规定 brightness(2) 会把组件变成全白。
    // 曝光、旧亮度和色温统一放入可乘法的 4x5 ColorFilter，对应最终像素管线的通道增益。
    brightness: 1,
    contrast: clamp(contrast, 0.3, 3),
    saturation: clamp(saturation, 0, 2.5),
    blur: clamp(blur, 0, 1.4),
    colorMatrix: [
      redGain, 0, 0, 0, 0,
      0, greenGain, 0, 0, 0,
      0, 0, blueGain, 0, 0,
      0, 0, 0, 1, 0
    ]
  };
}

/**
 * 计算滑轨拖动期间的 GPU 近似效果。精确 PNG 已就绪或用户按住“查看原图”时，
 * 必须返回完全中性的参数，避免近似效果和精确结果重复叠加。
 */
export function resolveEditorCanvasLiveEffects(
  adjustments: EditorCanvasAdjustmentInput,
  legacyBrightness: number,
  neutral: boolean
): EditorCanvasLiveEffects {
  if (neutral) return identityLiveEffects();
  return absoluteLiveEffects(adjustments, legacyBrightness);
}

/**
 * 已有精确帧作为拖动底图时只叠加“新值相对已提交值”的 GPU 增量。
 * Begin 阶段新旧值相同会严格返回单位矩阵，因此按下滑块不会先闪回原始代理。
 */
export function resolveEditorCanvasLiveEffectDelta(
  baseAdjustments: EditorCanvasAdjustmentInput,
  baseBrightness: number,
  nextAdjustments: EditorCanvasAdjustmentInput,
  nextBrightness: number
): EditorCanvasLiveEffects {
  const base = absoluteLiveEffects(baseAdjustments, baseBrightness);
  const next = absoluteLiveEffects(nextAdjustments, nextBrightness);
  const safeRatio = (numerator: number, denominator: number, minimum: number, maximum: number): number =>
    clamp(numerator / Math.max(0.0001, denominator), minimum, maximum);
  return {
    brightness: 1,
    contrast: safeRatio(next.contrast, base.contrast, 0.3, 3),
    saturation: safeRatio(next.saturation, base.saturation, 0, 2.5),
    blur: clamp(next.blur - base.blur, 0, 1.4),
    colorMatrix: [
      safeRatio(next.colorMatrix[0], base.colorMatrix[0], 0.025, 8), 0, 0, 0, 0,
      0, safeRatio(next.colorMatrix[6], base.colorMatrix[6], 0.025, 8), 0, 0, 0,
      0, 0, safeRatio(next.colorMatrix[12], base.colorMatrix[12], 0.025, 8), 0, 0,
      0, 0, 0, 1, 0
    ]
  };
}

function applyInteractiveControl(
  adjustments: EditorCanvasAdjustmentInput,
  brightness: number,
  controlId: string,
  value: number
): number {
  if (controlId === 'exposure') adjustments.exposure = value;
  else if (controlId === 'brightness') return value;
  else if (controlId === 'contrast') adjustments.contrast = value;
  else if (controlId === 'highlights') adjustments.highlights = value;
  else if (controlId === 'shadows') adjustments.shadows = value;
  else if (controlId === 'whites') adjustments.whites = value;
  else if (controlId === 'blacks') adjustments.blacks = value;
  else if (controlId === 'temperature') adjustments.temperature = value;
  else if (controlId === 'tint') adjustments.tint = value;
  else if (controlId === 'vibrance') adjustments.vibrance = value;
  else if (controlId === 'saturation') adjustments.saturation = value;
  else if (controlId === 'texture') adjustments.texture = value;
  else if (controlId === 'clarity') adjustments.clarity = value;
  else if (controlId === 'dehaze') adjustments.dehaze = value;
  else if (controlId === 'sharpening') adjustments.sharpening = value;
  else if (controlId === 'noise-reduction') adjustments.noiseReduction = value;
  return brightness;
}

/**
 * 把一个滑轨样本投影成常驻 Image 节点需要的 GPU 参数。
 * 已有精确帧时输出相对增量；只有原始显示代理时输出包含全部已提交参数的绝对效果。
 */
export function resolveEditorCanvasInteractiveTransition(
  committed: EditorCanvasAdjustmentInput,
  committedBrightness: number,
  controlId: string,
  baseValue: number,
  nextValue: number,
  hasExactFrame: boolean
): EditorCanvasLiveEffects {
  const base: EditorCanvasAdjustmentInput = { ...committed };
  const next: EditorCanvasAdjustmentInput = { ...committed };
  const baseBrightness = applyInteractiveControl(base, committedBrightness, controlId, baseValue);
  const nextBrightness = applyInteractiveControl(next, committedBrightness, controlId, nextValue);
  return hasExactFrame
    ? resolveEditorCanvasLiveEffectDelta(base, baseBrightness, next, nextBrightness)
    : resolveEditorCanvasLiveEffects(next, nextBrightness, false);
}

/**
 * 光学畸变必须在手指移动的同一帧给出反馈，不能等待逐像素重采样。
 * ArkUI 常驻图像先用缩放、位移和旋转表达变化方向；松手后的精确帧仍由
 * Brown-Conrady 管线替换，因此这里始终只计算相对手势起点的代理增量。
 */
export function resolveEditorCanvasOpticalProxy(
  controlId: string,
  baseValue: number,
  nextValue: number
): EditorCanvasOpticalProxy {
  const result: EditorCanvasOpticalProxy = {
    scaleX: 1, scaleY: 1, offsetX: 0, offsetY: 0, rotation: 0
  };
  const delta = nextValue - baseValue;
  if (controlId === 'geometry-k1') {
    result.scaleX = clamp(1 + delta * 0.14, 0.76, 1.24);
    result.scaleY = result.scaleX;
  } else if (controlId === 'geometry-k2') {
    result.scaleX = clamp(1 + delta * 0.1, 0.8, 1.2);
    result.scaleY = result.scaleX;
  } else if (controlId === 'geometry-k3') {
    result.scaleX = clamp(1 + delta * 0.12, 0.82, 1.18);
    result.scaleY = result.scaleX;
  } else if (controlId === 'geometry-p1') {
    result.offsetY = clamp(delta * 0.42, -0.16, 0.16);
    result.rotation = clamp(delta * 12, -3, 3);
  } else if (controlId === 'geometry-p2') {
    result.offsetX = clamp(delta * 0.42, -0.16, 0.16);
    result.rotation = clamp(0 - delta * 12, -3, 3);
  } else if (controlId === 'geometry-red-scale' || controlId === 'geometry-blue-scale') {
    result.scaleX = clamp(1 + delta * 1.2, 0.92, 1.08);
    result.scaleY = result.scaleX;
  } else if (controlId === 'geometry-horizon') {
    result.rotation = delta;
  } else if (controlId === 'geometry-vertical-perspective') {
    result.scaleY = clamp(1 + delta / 260, 0.72, 1.28);
  } else if (controlId === 'geometry-horizontal-perspective') {
    result.scaleX = clamp(1 + delta / 260, 0.72, 1.28);
  } else if (controlId === 'geometry-scale') {
    const safeBase = Math.max(1, baseValue);
    result.scaleX = clamp(nextValue / safeBase, 0.5, 2);
    result.scaleY = result.scaleX;
  }
  return result;
}

/** 图层混合模式的中文名称也属于展示规则，集中后菜单、图层行和检查器不会漂移。 */
export function editorBlendModeLabel(mode: string): string {
  if (mode === 'screen') return '滤色';
  if (mode === 'multiply') return '正片叠底';
  if (mode === 'overlay') return '叠加';
  if (mode === 'soft-light') return '柔光';
  if (mode === 'hard-light') return '强光';
  if (mode === 'color') return '颜色';
  if (mode === 'luminosity') return '明度';
  return '正常';
}
