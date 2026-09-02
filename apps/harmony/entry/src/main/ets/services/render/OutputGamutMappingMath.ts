import {
  linearRec2020ToLinearDisplayP3,
  linearRec2020ToLinearSrgb,
  linearSrgbToLinearDisplayP3
} from './WorkingColorSpaceMath.ts';
import { linearSrgbToOklabD65, oklabD65ToLinearSrgb } from './OklabD65Math.ts';
import { applyRecipeToneShoulder, recipeToneShoulderKnee } from './ToneShoulderMath.ts';

export type FiniteOutputColorSpace = 'SRGB_D65' | 'DISPLAY_P3_D65';
export type FiniteOutputReference = 'DISPLAY_REFERRED' | 'SCENE_REFERRED';

export interface FiniteOutputTonePolicy {
  reference: FiniteOutputReference;
  recipePeakGain: number;
}

/** 修改曲线、感知域或搜索边界时必须升级；缓存和 M4 迁移将依赖该身份。 */
export const OUTPUT_GAMUT_MAPPING_VERSION: string = 'OKLAB_CHROMA_SHOULDER_V3';
export const OUTPUT_TONE_KNEE: number = 0.6;
export const OUTPUT_GAMUT_SOFTNESS: number = 0.15;

const REC2020_RED_LUMINANCE = 0.2627002120112671;
const REC2020_GREEN_LUMINANCE = 0.6779980715188708;
const REC2020_BLUE_LUMINANCE = 0.0593017164698620;
const CHROMA_SEARCH_MAXIMUM = 1.5;
const CHROMA_SEARCH_STEPS = 32;
const NEUTRAL_EPSILON = 1e-12;
const GAMUT_EPSILON = 1e-12;
const MAXIMUM_REFERENCE_PIXELS = 4_194_304;

export class FiniteOutputMappingEvidence {
  target: FiniteOutputColorSpace = 'SRGB_D65';
  reference: FiniteOutputReference = 'SCENE_REFERRED';
  recipePeakGain: number = 1;
  toneShoulderKnee: number = OUTPUT_TONE_KNEE;
  mappingVersion: string = OUTPUT_GAMUT_MAPPING_VERSION;
  sourceLuminance: number = 0;
  toneMappedLuminance: number = 0;
  sourceOklabChroma: number = 0;
  mappedOklabChroma: number = 0;
  gamutCompressed: boolean = false;
}

/**
 * scene-referred：0...0.6 保持线性，之后使用一阶连续、趋近 1 的亮度肩部。
 * display-referred：无增益时 0...1 保持参考白；有增益时使用仅由配方决定的肩部。
 * 来源和增益必须显式给出，禁止从图像最大值、裁剪或 tile 内容猜测。
 */
export function toneMapFiniteOutputLuminance(value: number, policy: FiniteOutputTonePolicy): number {
  assertPolicy(policy);
  const safe = Math.max(0, finite(value));
  if (policy.reference === 'DISPLAY_REFERRED') {
    const knee = displayToneShoulderKnee(policy.recipePeakGain);
    return applyRecipeToneShoulder(safe, knee);
  }
  if (safe <= OUTPUT_TONE_KNEE) return safe;
  const width = 1 - OUTPUT_TONE_KNEE;
  const excess = safe - OUTPUT_TONE_KNEE;
  return OUTPUT_TONE_KNEE + width * excess / (excess + width);
}

/**
 * scene-linear Rec.2020 → 有限目标线性 RGB。先统一映射 Y，再在 OKLab 中沿同一
 * 感知色相方向压缩色度；只有完成映射后才消除浮点边界噪声，不以逐通道 clamp
 * 充当 gamut mapping。result 至少提供 3 个槽位。
 */
export function mapLinearRec2020ToFiniteOutput(red: number, green: number, blue: number,
  target: FiniteOutputColorSpace, policy: FiniteOutputTonePolicy, result: number[],
  evidence?: FiniteOutputMappingEvidence): void {
  assertTarget(target);
  assertPolicy(policy);
  assertFinite(red, green, blue);
  const sourceY = rec2020Luminance(red, green, blue);
  const targetY = toneMapFiniteOutputLuminance(sourceY, policy);
  if (sourceY <= 0) {
    writeResult(result, 0, 0, 0);
    writeEvidence(evidence, target, policy, sourceY, targetY, 0, 0, false);
    return;
  }
  if (Math.max(red, green, blue) - Math.min(red, green, blue) <= NEUTRAL_EPSILON) {
    writeResult(result, targetY, targetY, targetY);
    writeEvidence(evidence, target, policy, sourceY, targetY, 0, 0, false);
    return;
  }

  const gain = targetY / sourceY;
  const tonedRed = red * gain;
  const tonedGreen = green * gain;
  const tonedBlue = blue * gain;
  const direct = rec2020ToTarget(tonedRed, tonedGreen, tonedBlue, target);
  const sourceSrgb = linearRec2020ToLinearSrgb(tonedRed, tonedGreen, tonedBlue);
  const lab = linearSrgbToOklab(sourceSrgb[0], sourceSrgb[1], sourceSrgb[2]);
  const sourceChroma = Math.hypot(lab[1], lab[2]);
  const lightness = clamp(lab[0], 0, 1);
  if (sourceChroma <= NEUTRAL_EPSILON) {
    const neutral = oklabToTargetLinear(lightness, 0, 0, target);
    writeBoundedResult(result, neutral);
    writeEvidence(evidence, target, policy, sourceY, targetY, sourceChroma, 0, true);
    return;
  }
  const directionA = lab[1] / sourceChroma;
  const directionB = lab[2] / sourceChroma;
  const boundary = findGamutChromaBoundary(lightness, directionA, directionB, target);
  const knee = boundary * (1 - OUTPUT_GAMUT_SOFTNESS);
  if (sourceChroma <= knee && lightness === lab[0] && isInGamut(direct)) {
    writeResult(result, direct[0], direct[1], direct[2]);
    writeEvidence(evidence, target, policy, sourceY, targetY, sourceChroma, sourceChroma, false);
    return;
  }
  let mappedChroma = Math.min(sourceChroma, boundary);
  if (sourceChroma > knee) {
    const width = boundary - knee;
    mappedChroma = width > NEUTRAL_EPSILON
      ? knee + width * (1 - Math.exp(-(sourceChroma - knee) / width))
      : 0;
  }
  const mapped = oklabToTargetLinear(
    lightness, directionA * mappedChroma, directionB * mappedChroma, target
  );
  writeBoundedResult(result, mapped);
  writeEvidence(evidence, target, policy, sourceY, targetY, sourceChroma, mappedChroma,
    sourceChroma > knee || lightness !== lab[0] || !isInGamut(direct));
}

/** sRGB 与 Display P3 均使用 IEC 61966-2-1 形状的编码曲线。 */
export function encodeFiniteOutputComponent(value: number): number {
  const linear = clamp(finite(value), 0, 1);
  return linear <= 0.0031308 ? linear * 12.92 : 1.055 * Math.pow(linear, 1 / 2.4) - 0.055;
}

/** M3A CPU 参考批处理；不接入旧画布，alpha 逐值保留，来源语义必须显式。 */
export function mapLinearRec2020RgbaToFiniteOutput(source: Float32Array, width: number,
  height: number, target: FiniteOutputColorSpace,
  policy: FiniteOutputTonePolicy): Float32Array {
  assertDimensions(source.length, width, height);
  assertTarget(target);
  assertPolicy(policy);
  const output = new Float32Array(source.length);
  const mapped: number[] = [0, 0, 0];
  for (let offset = 0; offset < source.length; offset += 4) {
    if (!Number.isFinite(source[offset + 3]) || source[offset + 3] < 0 || source[offset + 3] > 1) {
      throw new Error('M3A 参考输出只接受 0...1 的未预乘 alpha');
    }
    mapLinearRec2020ToFiniteOutput(
      source[offset], source[offset + 1], source[offset + 2], target, policy, mapped
    );
    output[offset] = encodeFiniteOutputComponent(mapped[0]);
    output[offset + 1] = encodeFiniteOutputComponent(mapped[1]);
    output[offset + 2] = encodeFiniteOutputComponent(mapped[2]);
    output[offset + 3] = source[offset + 3];
  }
  return output;
}

/** OKLab D65；公开给 M3A 指标门禁，不作为另一条渲染路径。 */
export function linearSrgbToOklab(red: number, green: number, blue: number): number[] {
  return linearSrgbToOklabD65(red, green, blue);
}

export function oklabToLinearSrgb(lightness: number, a: number, b: number): number[] {
  return oklabD65ToLinearSrgb(lightness, a, b);
}

function findGamutChromaBoundary(lightness: number, directionA: number, directionB: number,
  target: FiniteOutputColorSpace): number {
  let lower = 0;
  let upper = CHROMA_SEARCH_MAXIMUM;
  for (let iteration = 0; iteration < CHROMA_SEARCH_STEPS; iteration += 1) {
    const candidate = (lower + upper) / 2;
    const rgb = oklabToTargetLinear(lightness, directionA * candidate, directionB * candidate, target);
    if (isInGamut(rgb)) lower = candidate;
    else upper = candidate;
  }
  return lower;
}

function oklabToTargetLinear(lightness: number, a: number, b: number,
  target: FiniteOutputColorSpace): number[] {
  const srgb = oklabToLinearSrgb(lightness, a, b);
  return target === 'SRGB_D65' ? srgb : linearSrgbToLinearDisplayP3(srgb[0], srgb[1], srgb[2]);
}

function rec2020ToTarget(red: number, green: number, blue: number,
  target: FiniteOutputColorSpace): number[] {
  return target === 'SRGB_D65'
    ? linearRec2020ToLinearSrgb(red, green, blue)
    : linearRec2020ToLinearDisplayP3(red, green, blue);
}

function isInGamut(rgb: number[]): boolean {
  return rgb[0] >= -GAMUT_EPSILON && rgb[0] <= 1 + GAMUT_EPSILON &&
    rgb[1] >= -GAMUT_EPSILON && rgb[1] <= 1 + GAMUT_EPSILON &&
    rgb[2] >= -GAMUT_EPSILON && rgb[2] <= 1 + GAMUT_EPSILON;
}

function rec2020Luminance(red: number, green: number, blue: number): number {
  return red * REC2020_RED_LUMINANCE + green * REC2020_GREEN_LUMINANCE +
    blue * REC2020_BLUE_LUMINANCE;
}

function writeResult(result: number[], red: number, green: number, blue: number): void {
  if (result.length < 3) throw new Error('M3A 输出数组至少需要三个槽位');
  result[0] = red;
  result[1] = green;
  result[2] = blue;
}

function writeBoundedResult(result: number[], rgb: number[]): void {
  writeResult(result, clamp(rgb[0], 0, 1), clamp(rgb[1], 0, 1), clamp(rgb[2], 0, 1));
}

function writeEvidence(evidence: FiniteOutputMappingEvidence | undefined,
  target: FiniteOutputColorSpace, policy: FiniteOutputTonePolicy,
  sourceY: number, mappedY: number,
  sourceChroma: number, mappedChroma: number, compressed: boolean): void {
  if (evidence === undefined) return;
  evidence.target = target;
  evidence.reference = policy.reference;
  evidence.recipePeakGain = policy.recipePeakGain;
  evidence.toneShoulderKnee = policy.reference === 'DISPLAY_REFERRED'
    ? displayToneShoulderKnee(policy.recipePeakGain) : OUTPUT_TONE_KNEE;
  evidence.mappingVersion = OUTPUT_GAMUT_MAPPING_VERSION;
  evidence.sourceLuminance = sourceY;
  evidence.toneMappedLuminance = mappedY;
  evidence.sourceOklabChroma = sourceChroma;
  evidence.mappedOklabChroma = mappedChroma;
  evidence.gamutCompressed = compressed;
}

function finite(value: number): number {
  return Number.isFinite(value) ? value : 0;
}

function clamp(value: number, minimum: number, maximum: number): number {
  return Math.max(minimum, Math.min(maximum, value));
}

function assertFinite(red: number, green: number, blue: number): void {
  if (!Number.isFinite(red) || !Number.isFinite(green) || !Number.isFinite(blue)) {
    throw new Error('M3A 色彩映射只接受有限 RGB 分量');
  }
}

function assertTarget(target: FiniteOutputColorSpace): void {
  if (target !== 'SRGB_D65' && target !== 'DISPLAY_P3_D65') {
    throw new Error('M3A 色彩映射目标 profile 无效');
  }
}

function assertPolicy(policy: FiniteOutputTonePolicy): void {
  if (policy.reference !== 'DISPLAY_REFERRED' && policy.reference !== 'SCENE_REFERRED') {
    throw new Error('M3A 色彩映射来源语义无效');
  }
  if (!Number.isFinite(policy.recipePeakGain) || policy.recipePeakGain < 1 ||
    policy.recipePeakGain > 65504 ||
    (policy.reference === 'SCENE_REFERRED' && policy.recipePeakGain !== 1)) {
    throw new Error('M3A 色彩映射配方峰值增益无效');
  }
}

export function displayToneShoulderKnee(recipePeakGain: number): number {
  return recipeToneShoulderKnee(recipePeakGain);
}

function assertDimensions(length: number, width: number, height: number): void {
  if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0 ||
    !Number.isSafeInteger(width * height) || width * height > MAXIMUM_REFERENCE_PIXELS ||
    length !== width * height * 4) {
    throw new Error('M3A 参考输出缓冲区尺寸无效');
  }
}
