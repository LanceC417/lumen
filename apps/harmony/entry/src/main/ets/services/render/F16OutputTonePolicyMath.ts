import { F16AdjustmentGraphMath } from './F16AdjustmentGraphMath.ts';
import type { F16AdjustmentNode } from './F16AdjustmentGraphMath.ts';
import type {
  FiniteOutputReference,
  FiniteOutputTonePolicy
} from './OutputGamutMappingMath.ts';
import { floatToHalf } from './WorkingColorSpaceMath.ts';

export const F16_DISPLAY_RECIPE_PROBE_VERSION: string = 'DISPLAY_RECIPE_PEAK_PROBE_V1';

const PROBE_WIDTH = 33;
const PROBE_HEIGHT = 33;
const REC2020_RED_LUMINANCE = 0.2627002120112671;
const REC2020_GREEN_LUMINANCE = 0.6779980715188708;
const REC2020_BLUE_LUMINANCE = 0.0593017164698620;

/**
 * 把来源语义与配方编译成帧级输出策略。display peak 来自固定合成探针和节点参数，
 * 不读取用户像素、直方图、裁剪或 tile，因此每块得到完全相同的肩部。
 */
export function compileF16OutputTonePolicy(reference: FiniteOutputReference,
  nodes: F16AdjustmentNode[]): FiniteOutputTonePolicy {
  if (reference === 'SCENE_REFERRED') {
    return { reference, recipePeakGain: 1 };
  }
  if (reference !== 'DISPLAY_REFERRED') throw new Error('F16 输出配方来源语义无效');
  const probe = createDisplayRecipeProbe();
  const rendered = F16AdjustmentGraphMath.renderFloat32(probe, PROBE_WIDTH, PROBE_HEIGHT, nodes);
  let maximumLuminance = 1;
  for (let offset = 0; offset < rendered.length; offset += 4) {
    if (rendered[offset + 3] <= 0) continue;
    const luminance = rendered[offset] * REC2020_RED_LUMINANCE +
      rendered[offset + 1] * REC2020_GREEN_LUMINANCE +
      rendered[offset + 2] * REC2020_BLUE_LUMINANCE;
    maximumLuminance = Math.max(maximumLuminance, luminance);
  }
  if (!Number.isFinite(maximumLuminance) || maximumLuminance > 65504) {
    throw new Error('F16 输出配方峰值无法由 F16 表示');
  }
  return { reference, recipePeakGain: maximumLuminance };
}

function createDisplayRecipeProbe(): Uint16Array {
  const result = new Uint16Array(PROBE_WIDTH * PROBE_HEIGHT * 4);
  for (let y = 0; y < PROBE_HEIGHT; y += 1) {
    for (let x = 0; x < PROBE_WIDTH; x += 1) {
      const offset = (y * PROBE_WIDTH + x) * 4;
      const ramp = x / (PROBE_WIDTH - 1);
      const checker = (x + y) % 2 === 0 ? 1 : 0;
      const mode = y % 6;
      let red = ramp;
      let green = ramp;
      let blue = ramp;
      if (y >= 24) red = green = blue = 1;
      else if (mode === 1) red = green = blue = checker;
      else if (mode === 2) { red = ramp; green = 0; blue = 0; }
      else if (mode === 3) { red = 0; green = ramp; blue = 0; }
      else if (mode === 4) { red = 0; green = 0; blue = ramp; }
      else if (mode === 5) red = green = blue = x === PROBE_WIDTH / 2 - 0.5 ? 0 : 1;
      result[offset] = floatToHalf(red);
      result[offset + 1] = floatToHalf(green);
      result[offset + 2] = floatToHalf(blue);
      result[offset + 3] = floatToHalf(1);
    }
  }
  return result;
}
