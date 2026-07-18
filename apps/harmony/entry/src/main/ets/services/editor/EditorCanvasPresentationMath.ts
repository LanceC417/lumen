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

const IDENTITY_COLOR_MATRIX: number[] = [
  1, 0, 0, 0, 0,
  0, 1, 0, 0, 0,
  0, 0, 1, 0, 0,
  0, 0, 0, 1, 0
];

function clamp(value: number, minimum: number, maximum: number): number {
  return Math.max(minimum, Math.min(maximum, Number.isFinite(value) ? value : minimum));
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
  if (neutral) {
    return {
      brightness: 1,
      contrast: 1,
      saturation: 1,
      blur: 0,
      colorMatrix: IDENTITY_COLOR_MATRIX.slice()
    };
  }

  const brightness = 1 + adjustments.exposure * 0.2 + legacyBrightness * 0.0035 +
    adjustments.shadows * 0.0014 + adjustments.highlights * 0.0011 +
    adjustments.whites * 0.0009 + adjustments.blacks * 0.0007;
  const contrast = 1 + adjustments.contrast / 180 + adjustments.clarity / 420 +
    adjustments.texture / 650 + adjustments.dehaze / 300 +
    (adjustments.whites - adjustments.blacks) / 900 + adjustments.sharpening / 850;
  const saturation = 1 + (adjustments.saturation + adjustments.vibrance * 0.65 +
    adjustments.dehaze * 0.16) / 140;
  const blur = adjustments.noiseReduction / 85 +
    Math.max(0, 0 - adjustments.texture) / 260 +
    Math.max(0, 0 - adjustments.clarity) / 300;
  const redGain = clamp(1 + adjustments.temperature * 0.0018 + adjustments.tint * 0.0007, 0.72, 1.28);
  const greenGain = clamp(1 - adjustments.tint * 0.0015, 0.72, 1.28);
  const blueGain = clamp(1 - adjustments.temperature * 0.0018 + adjustments.tint * 0.0007, 0.72, 1.28);

  return {
    brightness: clamp(brightness, 0.28, 2.1),
    contrast: clamp(contrast, 0.4, 2.15),
    saturation: clamp(saturation, 0, 2.35),
    blur: clamp(blur, 0, 1.4),
    colorMatrix: [
      redGain, 0, 0, 0, 0,
      0, greenGain, 0, 0, 0,
      0, 0, blueGain, 0, 0,
      0, 0, 0, 1, 0
    ]
  };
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
