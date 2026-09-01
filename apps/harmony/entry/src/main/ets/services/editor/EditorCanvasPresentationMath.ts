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

const TONE_LOG_TWO = Math.LN2;
const TONE_PIVOT_LOGIT = Math.log(0.18 / 0.82);

function toneSigmoid(value: number): number {
  if (value < 0) {
    const exponential = Math.exp(value);
    return exponential / (1 + exponential);
  }
  return 1 / (1 + Math.exp(-value));
}

function encodeSrgb(value: number): number {
  const normalized = clamp(value, 0, 1);
  return normalized <= 0.0031308
    ? normalized * 12.92
    : 1.055 * Math.pow(normalized, 1 / 2.4) - 0.055;
}

/**
 * 正式像素管线在 Logit 明度域计算光线参数。实时层不能再把亮度、高光等简单相加，
 * 否则极值时会在松手前后出现一明一暗。这里复用同一组标尺和作用区间，只采样中性
 * 明度而不创建 8193 点 LUT，单次滑轨事件的成本固定且足够小。
 */
function samplePhotographicDisplayLuminance(value: number,
  adjustments: EditorCanvasAdjustmentInput, brightness: number): number {
  if (value <= 0) return 0;
  const exposureGain = Math.pow(2, clamp(adjustments.exposure, -5, 5));
  const peakGain = Math.max(1, exposureGain);
  const shoulderKnee = 1 - 0.2 * (1 - 1 / peakGain);
  let exposed = value * exposureGain;
  if (exposed > shoulderKnee) {
    const width = 1 - shoulderKnee;
    exposed = width > 0
      ? shoulderKnee + width * (1 - Math.exp(-(exposed - shoulderKnee) / width))
      : Math.min(exposed, 1);
  }
  if (exposed >= 1) return 1;
  let position = Math.log(exposed / (1 - exposed));
  position = TONE_PIVOT_LOGIT + (position - TONE_PIVOT_LOGIT) *
    Math.pow(2, clamp(adjustments.contrast, -100, 100) / 100 +
      clamp(adjustments.dehaze, -100, 100) / 200);
  position += clamp(brightness, -100, 100) / 100 * TONE_LOG_TWO;
  position += clamp(adjustments.shadows, -100, 100) / 100 * 2 * TONE_LOG_TWO *
    (1 - toneSigmoid((position - Math.log(0.18 / 0.82)) / 1.25));
  position += clamp(adjustments.highlights, -100, 100) / 100 * 2 * TONE_LOG_TWO *
    toneSigmoid((position - Math.log(0.45 / 0.55)) / 1.25);
  position += clamp(adjustments.blacks, -100, 100) / 100 * 2 * TONE_LOG_TWO *
    (1 - toneSigmoid((position - Math.log(0.035 / 0.965)) / 0.85));
  position += clamp(adjustments.whites, -100, 100) / 100 * 2 * TONE_LOG_TWO *
    toneSigmoid((position - Math.log(0.8 / 0.2)) / 0.85);
  return encodeSrgb(toneSigmoid(position));
}

/**
 * 用正式曲线的 25 个显示明度样本拟合 y'=s*y+o，再把明度差等量加入 RGB。
 * 这比统一曝光倍率更接近最终曲线，同时保持 RGB 对手方向不变，避免对比度拖动偏色。
 */
function relativePhotographicToneMatrix(baseAdjustments: EditorCanvasAdjustmentInput,
  baseBrightness: number, nextAdjustments: EditorCanvasAdjustmentInput,
  nextBrightness: number): number[] {
  let sumWeight = 0;
  let sumX = 0;
  let sumY = 0;
  let sumXX = 0;
  let sumXY = 0;
  for (let index = 0; index <= 24; index += 1) {
    const encodedInput = index / 24;
    const linearInput = encodedInput <= 0.04045
      ? encodedInput / 12.92
      : Math.pow((encodedInput + 0.055) / 1.055, 2.4);
    const x = samplePhotographicDisplayLuminance(linearInput, baseAdjustments, baseBrightness);
    const y = samplePhotographicDisplayLuminance(linearInput, nextAdjustments, nextBrightness);
    // 中调承载主体观感；端点仍保留权重，防止黑白场发生明显漂移。
    const weight = 0.45 + 0.55 * Math.sin(Math.PI * encodedInput);
    sumWeight += weight;
    sumX += weight * x;
    sumY += weight * y;
    sumXX += weight * x * x;
    sumXY += weight * x * y;
  }
  const denominator = sumWeight * sumXX - sumX * sumX;
  if (Math.abs(denominator) < 0.0000001) return IDENTITY_COLOR_MATRIX.slice();
  const slope = clamp((sumWeight * sumXY - sumX * sumY) / denominator, 0.25, 4);
  const offset = clamp((sumY - slope * sumX) / sumWeight, -0.35, 0.35);
  const delta = slope - 1;
  const lr = 0.2126;
  const lg = 0.7152;
  const lb = 0.0722;
  return [
    1 + delta * lr, delta * lg, delta * lb, 0, offset,
    delta * lr, 1 + delta * lg, delta * lb, 0, offset,
    delta * lr, delta * lg, 1 + delta * lb, 0, offset,
    0, 0, 0, 1, 0
  ];
}

export function identityLiveEffects(): EditorCanvasLiveEffects {
  return {
    brightness: 1,
    contrast: 1,
    saturation: 1,
    blur: 0,
    colorMatrix: IDENTITY_COLOR_MATRIX.slice()
  };
}

/** 色调必须在统一的线性光像素管线中计算，不能用编码空间的 UI 滤镜近似。 */
export function requiresEditorRasterDraft(controlId: string): boolean {
  return controlId === 'exposure' || controlId === 'brightness' || controlId === 'contrast' ||
    controlId === 'highlights' || controlId === 'shadows' || controlId === 'whites' || controlId === 'blacks' ||
    controlId === 'temperature' || controlId === 'tint' || controlId === 'vibrance' || controlId === 'saturation' ||
    controlId === 'texture' || controlId === 'clarity' || controlId === 'dehaze' ||
    controlId === 'sharpening' || controlId === 'noise-reduction' || controlId === 'vignette' ||
    controlId.indexOf('curve-') === 0 || controlId.indexOf('hsl-') === 0 ||
    controlId.indexOf('grading-') === 0 || controlId === 'lut-strength' ||
    controlId.indexOf('geometry-') === 0;
}

function absoluteLiveEffects(
  adjustments: EditorCanvasAdjustmentInput,
  legacyBrightness: number
): EditorCanvasLiveEffects {
  // 高频代理只负责触点到精确帧之间的视觉连续性。亮度类参数通过同一份 Rec.709
  // 亮度增量同时加到 RGB，避免逐通道 contrast() 把高饱和区域推向不同色相；松手后仍由
  // 线性光像素管线给出最终结果。这里保留当前高质量底图，不生成会肉眼发虚的低清替换帧。
  // v2 亮度在 Logit 明度上以 2^(value/100) 改变中调赠益，不是线性
  // (1 + value/100)。旧算法在 -100 附近会把实时画面压到近乎全黑，
  // 而 Native 精确帧仍保留约一半的中调，因此松手时会出现明显闪变。
  const exposureGain = Math.pow(2,
    clamp(adjustments.exposure, -5, 5) + clamp(legacyBrightness, -100, 100) / 100);
  const luminanceContrast = clamp(Math.pow(2, adjustments.contrast / 150) *
    (1 + adjustments.clarity / 520 + adjustments.dehaze / 420 +
      adjustments.texture / 800 + adjustments.sharpening / 1800), 0.45, 2.4);
  const luminanceDelta = exposureGain * (luminanceContrast - 1);
  const toneOffset = clamp(
    adjustments.shadows * 0.0013 + adjustments.highlights * 0.0008 +
      adjustments.whites * 0.0007 + adjustments.blacks * 0.0009,
    -0.24, 0.24
  );
  // Native 管线在线性光中以 18% 灰为对比度支点，但 ColorFilter 作用于已编码的屏幕像素。
  // 用经 sRGB 编码后的 18% 线性灰（约 46%）作为矩阵支点，可以让拖动代理与
  // Native Logit 曲线在中调附近对齐；降低对比度时不会把蓝色暗部额外推向青色。
  const centerOffset = exposureGain * (1 - luminanceContrast) * 0.46 + toneOffset;
  const saturation = Math.max(0, 1 + adjustments.saturation / 100) *
    Math.max(0, 1 + adjustments.vibrance * 0.0065 + adjustments.dehaze * 0.0016);
  const blur = adjustments.noiseReduction / 85 +
    Math.max(0, 0 - adjustments.texture) / 260 +
    Math.max(0, 0 - adjustments.clarity) / 300;
  const redBalance = clamp(1 + adjustments.temperature * 0.0022 + adjustments.tint * 0.0007, 0.3, 2.5);
  const greenBalance = clamp(1 - adjustments.tint * 0.0014, 0.3, 2.5);
  const blueBalance = clamp(1 - adjustments.temperature * 0.0022 + adjustments.tint * 0.0007, 0.3, 2.5);
  const lr = 0.2126;
  const lg = 0.7152;
  const lb = 0.0722;

  return {
    brightness: 1,
    // 对比度已经进入保色亮度矩阵；不能再调用逐通道 contrast() 造成二次饱和与偏色。
    contrast: 1,
    saturation: clamp(saturation, 0, 2.5),
    blur: clamp(blur, 0, 1.4),
    colorMatrix: [
      redBalance * (exposureGain + luminanceDelta * lr), redBalance * luminanceDelta * lg,
      redBalance * luminanceDelta * lb, 0, redBalance * centerOffset,
      greenBalance * luminanceDelta * lr, greenBalance * (exposureGain + luminanceDelta * lg),
      greenBalance * luminanceDelta * lb, 0, greenBalance * centerOffset,
      blueBalance * luminanceDelta * lr, blueBalance * luminanceDelta * lg,
      blueBalance * (exposureGain + luminanceDelta * lb), 0, blueBalance * centerOffset,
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
 * 计算两个 RGB 仿射矩阵之间的相对变换：relative(base(pixel)) = next(pixel)。
 * 旧实现只相除三个对角元素，会丢掉保色亮度矩阵的交叉通道，从而让拖动中的对比度
 * 与松手后的精确帧出现色相跳变。这里完整求逆并组合 3×3 矩阵及偏置。
 */
function relativeColorMatrix(base: number[], next: number[]): number[] {
  const b00 = base[0]; const b01 = base[1]; const b02 = base[2];
  const b10 = base[5]; const b11 = base[6]; const b12 = base[7];
  const b20 = base[10]; const b21 = base[11]; const b22 = base[12];
  const determinant = b00 * (b11 * b22 - b12 * b21) -
    b01 * (b10 * b22 - b12 * b20) + b02 * (b10 * b21 - b11 * b20);
  if (!Number.isFinite(determinant) || Math.abs(determinant) < 0.000001) {
    return IDENTITY_COLOR_MATRIX.slice();
  }
  const inverseDeterminant = 1 / determinant;
  const inverse: number[] = [
    (b11 * b22 - b12 * b21) * inverseDeterminant,
    (b02 * b21 - b01 * b22) * inverseDeterminant,
    (b01 * b12 - b02 * b11) * inverseDeterminant,
    (b12 * b20 - b10 * b22) * inverseDeterminant,
    (b00 * b22 - b02 * b20) * inverseDeterminant,
    (b02 * b10 - b00 * b12) * inverseDeterminant,
    (b10 * b21 - b11 * b20) * inverseDeterminant,
    (b01 * b20 - b00 * b21) * inverseDeterminant,
    (b00 * b11 - b01 * b10) * inverseDeterminant
  ];
  const nextRgb: number[] = [
    next[0], next[1], next[2],
    next[5], next[6], next[7],
    next[10], next[11], next[12]
  ];
  const relative: number[] = [];
  for (let row = 0; row < 3; row += 1) {
    for (let column = 0; column < 3; column += 1) {
      relative.push(
        nextRgb[row * 3] * inverse[column] +
        nextRgb[row * 3 + 1] * inverse[3 + column] +
        nextRgb[row * 3 + 2] * inverse[6 + column]
      );
    }
  }
  const baseOffset: number[] = [base[4], base[9], base[14]];
  const nextOffset: number[] = [next[4], next[9], next[14]];
  const relativeOffset: number[] = [];
  for (let row = 0; row < 3; row += 1) {
      relativeOffset.push(nextOffset[row] -
      relative[row * 3] * baseOffset[0] -
      relative[row * 3 + 1] * baseOffset[1] -
      relative[row * 3 + 2] * baseOffset[2]);
  }
  const stable = (value: number): number => {
    if (Math.abs(value) < 0.000000000001) return 0;
    if (Math.abs(value - 1) < 0.000000000001) return 1;
    if (Math.abs(value + 1) < 0.000000000001) return -1;
    return value;
  };
  return [
    stable(relative[0]), stable(relative[1]), stable(relative[2]), 0, stable(relativeOffset[0]),
    stable(relative[3]), stable(relative[4]), stable(relative[5]), 0, stable(relativeOffset[1]),
    stable(relative[6]), stable(relative[7]), stable(relative[8]), 0, stable(relativeOffset[2]),
    0, 0, 0, 1, 0
  ];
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
    colorMatrix: relativeColorMatrix(base.colorMatrix, next.colorMatrix)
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
  const photographicToneControl = controlId === 'exposure' || controlId === 'brightness' ||
    controlId === 'contrast' || controlId === 'highlights' || controlId === 'shadows' ||
    controlId === 'whites' || controlId === 'blacks' || controlId === 'dehaze';
  if (hasExactFrame && photographicToneControl) {
    const baseEffects = absoluteLiveEffects(base, baseBrightness);
    const nextEffects = absoluteLiveEffects(next, nextBrightness);
    return {
      brightness: 1,
      contrast: 1,
      saturation: controlId === 'dehaze'
        ? clamp(nextEffects.saturation / Math.max(0.0001, baseEffects.saturation), 0, 2.5)
        : 1,
      blur: 0,
      colorMatrix: relativePhotographicToneMatrix(base, baseBrightness, next, nextBrightness)
    };
  }
  return hasExactFrame
    ? resolveEditorCanvasLiveEffectDelta(base, baseBrightness, next, nextBrightness)
    : resolveEditorCanvasLiveEffects(next, nextBrightness, false);
}

/**
 * 能由常驻高质量 Image 安全代理的全局参数。局部曲线、HSL 色段、LUT 与镜头重映射
 * 需要读取邻域或三维表，仍交给真实像素管线，不能用一个颜色矩阵冒充。
 */
export function supportsEditorRealtimeGpuProxy(controlId: string): boolean {
  return controlId === 'exposure' || controlId === 'brightness' || controlId === 'contrast' ||
    controlId === 'highlights' || controlId === 'shadows' || controlId === 'whites' || controlId === 'blacks' ||
    controlId === 'temperature' || controlId === 'tint' || controlId === 'vibrance' || controlId === 'saturation' ||
    controlId === 'texture' || controlId === 'clarity' || controlId === 'dehaze' ||
    controlId === 'sharpening' || controlId === 'noise-reduction';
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
