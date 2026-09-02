import {
  extendedSrgbToLinear,
  linearRec2020ToLinearSrgbInto,
  linearSrgbToLinearRec2020Into,
  linearToExtendedSrgb
} from './WorkingColorSpaceMath.ts';

export type F16BlendMode =
  'normal' | 'multiply' | 'screen' | 'overlay' | 'hard-light' | 'soft-light' |
  'color' | 'luminosity';

export const F16_BLEND_ADAPTER_VERSION: string = 'EXTENDED_SRGB_FINITE_GAIN_V1';
export const F16_BLEND_MAXIMUM_LINEAR_GAIN: number = 16;
export const F16_BLEND_MODES: string[] = [
  'normal', 'multiply', 'screen', 'overlay', 'hard-light', 'soft-light', 'color', 'luminosity'
];

const LEGACY_RED_LUMINANCE = 0.3;
const LEGACY_GREEN_LUMINANCE = 0.59;
const LEGACY_BLUE_LUMINANCE = 0.11;
// 旧输入是整数 byte：127 走低支、128 走高支；连续域阈值取两者量化边界 127.5/255。
const LEGACY_BYTE_BRANCH_MIDPOINT = 0.5;

/** 每个 tile 只创建一次；像素循环复用所有暂存数组。 */
export class F16BlendWorkspace {
  destinationLinearSrgb: number[] = [0, 0, 0];
  sourceLinearSrgb: number[] = [0, 0, 0];
  destinationEncodedSrgb: number[] = [0, 0, 0];
  sourceEncodedSrgb: number[] = [0, 0, 0];
  blendedEncodedSrgb: number[] = [0, 0, 0];
  blendedLinearSrgb: number[] = [0, 0, 0];
  boundedDestination: number[] = [0, 0, 0];
  boundedSource: number[] = [0, 0, 0];
  boundedBlend: number[] = [0, 0, 0];
}

/**
 * scene-linear Rec.2020 的创意混合适配器。0...1 内严格复用旧 encoded-sRGB 方程；
 * 负值/超白使用连续的有限增益乘积扩展，防止 screen/overlay 出现二次发散。
 */
export function blendLinearRec2020Into(destinationRed: number, destinationGreen: number,
  destinationBlue: number, sourceRed: number, sourceGreen: number, sourceBlue: number,
  mode: F16BlendMode, result: number[], workspace: F16BlendWorkspace): void {
  assertResult(result);
  assertFiniteColors(destinationRed, destinationGreen, destinationBlue,
    sourceRed, sourceGreen, sourceBlue);
  assertMode(mode);
  if (mode === 'normal') {
    result[0] = sourceRed;
    result[1] = sourceGreen;
    result[2] = sourceBlue;
    return;
  }

  linearRec2020ToLinearSrgbInto(destinationRed, destinationGreen, destinationBlue,
    workspace.destinationLinearSrgb);
  linearRec2020ToLinearSrgbInto(sourceRed, sourceGreen, sourceBlue,
    workspace.sourceLinearSrgb);
  for (let channel = 0; channel < 3; channel += 1) {
    workspace.destinationEncodedSrgb[channel] = linearToExtendedSrgb(
      workspace.destinationLinearSrgb[channel]
    );
    workspace.sourceEncodedSrgb[channel] = linearToExtendedSrgb(
      workspace.sourceLinearSrgb[channel]
    );
  }

  if (mode === 'color' || mode === 'luminosity') {
    blendNonSeparable(workspace, mode);
  } else {
    for (let channel = 0; channel < 3; channel += 1) {
      workspace.blendedEncodedSrgb[channel] = blendChannel(
        workspace.destinationEncodedSrgb[channel], workspace.sourceEncodedSrgb[channel], mode
      );
    }
  }
  for (let channel = 0; channel < 3; channel += 1) {
    workspace.blendedLinearSrgb[channel] = extendedSrgbToLinear(
      workspace.blendedEncodedSrgb[channel]
    );
  }
  linearSrgbToLinearRec2020Into(
    workspace.blendedLinearSrgb[0], workspace.blendedLinearSrgb[1],
    workspace.blendedLinearSrgb[2], result
  );
  if (!Number.isFinite(result[0]) || !Number.isFinite(result[1]) ||
    !Number.isFinite(result[2])) {
    throw new Error('F16 创意混合产生非有限颜色');
  }
  // 编码域的有限值经 EOTF 仍可能产生超线性线性值（例如两个负分量相乘后转正）。
  // 在 scene-linear 边界施加模式统一的有限增益上界；0...1 旧语义远低于该上界。
  const inputMaximum = Math.max(1, Math.abs(destinationRed), Math.abs(destinationGreen),
    Math.abs(destinationBlue), Math.abs(sourceRed), Math.abs(sourceGreen), Math.abs(sourceBlue));
  const outputMaximum = Math.max(Math.abs(result[0]), Math.abs(result[1]), Math.abs(result[2]));
  const outputLimit = inputMaximum * F16_BLEND_MAXIMUM_LINEAR_GAIN;
  if (outputMaximum > outputLimit) {
    const scale = outputLimit / outputMaximum;
    result[0] *= scale;
    result[1] *= scale;
    result[2] *= scale;
  }
}

function blendChannel(destination: number, source: number, mode: F16BlendMode): number {
  if (mode === 'multiply') return finiteProduct(destination, source);
  if (mode === 'screen') return destination + source - finiteProduct(destination, source);
  if (mode === 'overlay') {
    return destination < LEGACY_BYTE_BRANCH_MIDPOINT
      ? 2 * finiteProduct(destination, source)
      : 1 - 2 * finiteProduct(1 - destination, 1 - source);
  }
  if (mode === 'hard-light') {
    return source < LEGACY_BYTE_BRANCH_MIDPOINT
      ? 2 * finiteProduct(destination, source)
      : 1 - 2 * finiteProduct(1 - destination, 1 - source);
  }
  if (mode === 'soft-light') return softLight(destination, source);
  return source;
}

function softLight(destination: number, source: number): number {
  if (source <= 0.5) {
    const curvature = finiteProduct(destination, 1 - destination);
    return destination - finiteProduct(1 - 2 * source, curvature);
  }
  const bounded = clamp01(destination);
  const boundedCurve = bounded <= 0.25
    ? ((16 * bounded - 12) * bounded + 4) * bounded
    : Math.sqrt(bounded);
  // 有界区间严格等于旧曲线；区间外只叠加同一有界残差，不生成平方增长。
  const extendedCurve = destination + boundedCurve - bounded;
  return destination + finiteProduct(2 * source - 1, extendedCurve - destination);
}

function blendNonSeparable(workspace: F16BlendWorkspace,
  mode: 'color' | 'luminosity'): void {
  for (let channel = 0; channel < 3; channel += 1) {
    workspace.boundedDestination[channel] = clamp01(workspace.destinationEncodedSrgb[channel]);
    workspace.boundedSource[channel] = clamp01(workspace.sourceEncodedSrgb[channel]);
  }
  if (mode === 'color') {
    setLum(workspace.boundedSource, lum(workspace.boundedDestination), workspace.boundedBlend);
    for (let channel = 0; channel < 3; channel += 1) {
      workspace.blendedEncodedSrgb[channel] = workspace.sourceEncodedSrgb[channel] +
        workspace.boundedBlend[channel] - workspace.boundedSource[channel];
    }
    return;
  }
  setLum(workspace.boundedDestination, lum(workspace.boundedSource), workspace.boundedBlend);
  for (let channel = 0; channel < 3; channel += 1) {
    workspace.blendedEncodedSrgb[channel] = workspace.destinationEncodedSrgb[channel] +
      workspace.boundedBlend[channel] - workspace.boundedDestination[channel];
  }
}

function setLum(color: number[], targetLum: number, result: number[]): void {
  const difference = targetLum - lum(color);
  result[0] = color[0] + difference;
  result[1] = color[1] + difference;
  result[2] = color[2] + difference;
  clipColor(result);
}

function clipColor(color: number[]): void {
  const lightness = lum(color);
  const minimum = Math.min(color[0], color[1], color[2]);
  const maximum = Math.max(color[0], color[1], color[2]);
  if (minimum < 0 && lightness !== minimum) {
    for (let channel = 0; channel < 3; channel += 1) {
      color[channel] = lightness + (color[channel] - lightness) * lightness /
        (lightness - minimum);
    }
  }
  if (maximum > 1 && maximum !== lightness) {
    for (let channel = 0; channel < 3; channel += 1) {
      color[channel] = lightness + (color[channel] - lightness) * (1 - lightness) /
        (maximum - lightness);
    }
  }
  color[0] = clamp01(color[0]);
  color[1] = clamp01(color[1]);
  color[2] = clamp01(color[2]);
}

function lum(color: number[]): number {
  return color[0] * LEGACY_RED_LUMINANCE + color[1] * LEGACY_GREEN_LUMINANCE +
    color[2] * LEGACY_BLUE_LUMINANCE;
}

/** 在 |a*b| 超过较大操作数时平滑压缩；有界区间和单元元严格保持普通乘法。 */
function finiteProduct(left: number, right: number): number {
  const product = left * right;
  const scale = Math.max(1, Math.abs(left), Math.abs(right));
  return product / Math.max(1, Math.abs(product) / scale);
}

function clamp01(value: number): number {
  return Math.max(0, Math.min(1, value));
}

function assertMode(mode: string): void {
  if (F16_BLEND_MODES.indexOf(mode) < 0) throw new Error(`F16 不支持的图层混合模式：${mode}`);
}

function assertResult(result: number[]): void {
  if (result.length < 3) throw new Error('F16 混合结果数组至少需要三个槽位');
}

function assertFiniteColors(destinationRed: number, destinationGreen: number,
  destinationBlue: number, sourceRed: number, sourceGreen: number, sourceBlue: number): void {
  if (!Number.isFinite(destinationRed) || !Number.isFinite(destinationGreen) ||
    !Number.isFinite(destinationBlue) || !Number.isFinite(sourceRed) ||
    !Number.isFinite(sourceGreen) || !Number.isFinite(sourceBlue)) {
    throw new Error('F16 创意混合只接受有限颜色');
  }
}
