import type {
  F16AdjustmentNode,
  F16ColorGradingZone,
  F16CurvePoint,
  F16HslChannelAdjustment
} from './F16AdjustmentGraphMath.ts';
import type { CubeLutMathData } from './CubeLutMath.ts';

export const F16_LAYER_RECIPE_COMPILER_VERSION: string = 'F16_LAYER_RECIPE_V1';

const EPSILON = 0.0001;

export interface F16RecipeCurvePoint { input: number; output: number; }
export interface F16RecipeHslChannel { hue: number; saturation: number; luminance: number; }
export interface F16RecipeColorZone { hue: number; saturation: number; luminance: number; }
export interface F16RecipeLayerSource {
  brightness?: number;
  gradientSmoothing?: number;
  glow?: number;
  highlightBloom?: number;
  lut?: { strength: number };
}
export interface F16LayerRecipeAdjustments {
  toneModelVersion?: number;
  spatialModelVersion?: number;
  hslModelVersion?: number;
  exposure: number; contrast: number; highlights: number; shadows: number; whites: number; blacks: number;
  temperature: number; tint: number; vibrance: number; saturation: number; texture: number; clarity: number;
  dehaze: number; sharpening: number; noiseReduction: number; vignette: number;
  toneCurve: F16RecipeCurvePoint[];
  rgbCurves: { red: F16RecipeCurvePoint[]; green: F16RecipeCurvePoint[]; blue: F16RecipeCurvePoint[] };
  colorGrading: {
    shadows: F16RecipeColorZone; midtones: F16RecipeColorZone; highlights: F16RecipeColorZone;
    balance: number; blending: number;
  };
  hsl: {
    red: F16RecipeHslChannel; orange: F16RecipeHslChannel; yellow: F16RecipeHslChannel;
    green: F16RecipeHslChannel; aqua: F16RecipeHslChannel; blue: F16RecipeHslChannel;
    purple: F16RecipeHslChannel; magenta: F16RecipeHslChannel;
  };
}

/**
 * 把已显式迁移为 v2 的文档配方编译成 M1 节点序列。旧配方和启用中的 LUT
 * 必须在读取像素前失败；这里不以“看起来接近”的节点替换历史语义。
 */
export function compileF16LayerRecipe(layer: F16RecipeLayerSource,
  recipe: F16LayerRecipeAdjustments, lutData?: CubeLutMathData): F16AdjustmentNode[] {
  assertMigratedRecipe(recipe);
  const lutStrength = layer.lut === undefined ? 0 : finite(layer.lut.strength, 0);
  if (lutStrength > 0 && lutData === undefined) {
    throw new Error('F16 图层启用了 LUT 但没有经过仓库完整性校验的数据');
  }
  const nodes: F16AdjustmentNode[] = [];
  if (active(recipe.exposure)) {
    nodes.push({ kind: 'EXPOSURE', exposureEv: recipe.exposure });
  }
  if (active(recipe.temperature) || active(recipe.tint)) {
    nodes.push({ kind: 'WHITE_BALANCE', temperature: recipe.temperature, tint: recipe.tint });
  }
  const brightness = finite(layer.brightness, 0);
  if (active(brightness) || active(recipe.contrast) || active(recipe.highlights) ||
    active(recipe.shadows) || active(recipe.whites) || active(recipe.blacks) || active(recipe.dehaze)) {
    nodes.push({
      kind: 'BASIC_TONE', brightness, contrast: recipe.contrast,
      highlights: recipe.highlights, shadows: recipe.shadows,
      whites: recipe.whites, blacks: recipe.blacks, dehaze: recipe.dehaze
    });
  }
  if (!identityCurve(recipe.toneCurve)) {
    nodes.push({ kind: 'MASTER_CURVE', points: copyCurve(recipe.toneCurve) });
  }
  if (!neutralHsl(recipe)) {
    nodes.push({ kind: 'HSL', channels: copyHsl(recipe) });
  }
  if (!neutralColorGrading(recipe)) {
    nodes.push({
      kind: 'COLOR_GRADING',
      shadows: copyZone(recipe.colorGrading.shadows),
      midtones: copyZone(recipe.colorGrading.midtones),
      highlights: copyZone(recipe.colorGrading.highlights),
      balance: recipe.colorGrading.balance,
      blending: recipe.colorGrading.blending
    });
  }
  if (!identityCurve(recipe.rgbCurves.red) || !identityCurve(recipe.rgbCurves.green) ||
    !identityCurve(recipe.rgbCurves.blue)) {
    nodes.push({
      kind: 'RGB_CURVES', red: copyCurve(recipe.rgbCurves.red),
      green: copyCurve(recipe.rgbCurves.green), blue: copyCurve(recipe.rgbCurves.blue)
    });
  }
  if (active(recipe.saturation) || active(recipe.vibrance)) {
    nodes.push({ kind: 'SATURATION', saturation: recipe.saturation, vibrance: recipe.vibrance });
  }
  if (active(recipe.vignette)) {
    nodes.push({ kind: 'VIGNETTE', amount: recipe.vignette, midpoint: 50, roundness: 0 });
  }
  if (active(recipe.texture) || active(recipe.clarity) || active(recipe.sharpening) ||
    active(recipe.noiseReduction)) {
    nodes.push({
      kind: 'SPATIAL_DETAIL', texture: recipe.texture, clarity: recipe.clarity,
      sharpening: recipe.sharpening, noiseReduction: recipe.noiseReduction
    });
  }
  if (lutStrength > 0 && lutData !== undefined) {
    nodes.push({ kind: 'CUBE_LUT', data: lutData, strength: Math.max(0, Math.min(1, lutStrength)) });
  }
  const smoothing = finite(layer.gradientSmoothing, 0);
  const glow = finite(layer.glow, 0);
  const bloom = finite(layer.highlightBloom, 0);
  if (active(smoothing)) nodes.push({ kind: 'GRADIENT_SMOOTHING', strength: smoothing });
  if (active(glow)) nodes.push({ kind: 'SOFT_GLOW', strength: glow });
  if (active(bloom)) nodes.push({ kind: 'HIGHLIGHT_BLOOM', strength: bloom });
  return nodes;
}

/**
 * 配方身份必须有界。直接 JSON 序列化会把整张 3D LUT 的采样数组写进身份：
 * 17³ 内置 LUT 达到 17 万余字符，远超 tile 缓存文件名的身份长度上限，
 * 使"接上可选缓存"把本可渲染的配方变成硬失败。这里用固定长度的内容摘要
 * 代替采样数组，同时保留"LUT 内容变化必定使缓存失效"的合同。
 */
export function f16LayerRecipeIdentity(nodes: F16AdjustmentNode[]): string {
  const identityNodes: object[] = [];
  for (let index = 0; index < nodes.length; index += 1) {
    const node = nodes[index];
    if (node.kind !== 'CUBE_LUT') {
      identityNodes.push(node as object);
      continue;
    }
    const lut = node.data;
    identityNodes.push({
      kind: 'CUBE_LUT',
      strength: node.strength,
      lutTitle: lut.title,
      lutSize: lut.size,
      lutDomainMinimum: lut.domainMinimum,
      lutDomainMaximum: lut.domainMaximum,
      lutColorSpaceHint: lut.colorSpaceHint,
      lutSampleCount: lut.data.length,
      lutDigest: cubeLutContentDigest(lut)
    });
  }
  return `${F16_LAYER_RECIPE_COMPILER_VERSION}|${JSON.stringify(identityNodes)}`;
}

/**
 * 覆盖全部采样值的 128-bit FNV-1a 变体摘要。任意一个采样改变都会改变摘要，
 * 因此缓存仍然必定失效；长度固定，不随 LUT 维度增长。
 */
function cubeLutContentDigest(lut: CubeLutMathData): string {
  let first = 0x811c9dc5;
  let second = 0x9e3779b9;
  let third = 0x85ebca6b;
  let fourth = 0xc2b2ae35;
  // 直接混合 IEEE 754 双精度位模式，不做任何钳制或量化。解析器允许 -16…16 的
  // 采样范围，任何截断都会让合法且不同的 LUT（例如全 9 与全 10）得到相同摘要，
  // 从而复用彼此的 tile 缓存并返回错误画面。
  const bitsBuffer = new ArrayBuffer(8);
  const bitsFloat = new Float64Array(bitsBuffer);
  const bitsWords = new Uint32Array(bitsBuffer);
  for (let index = 0; index < lut.data.length; index += 1) {
    const value = lut.data[index];
    bitsFloat[0] = Number.isFinite(value) ? value : 0;
    const low = bitsWords[0];
    const high = bitsWords[1];
    first = Math.imul(first ^ (low & 0xffff), 0x01000193);
    second = Math.imul(second ^ (low >>> 16), 0x01000193);
    third = Math.imul(third ^ (high & 0xffff), 0x01000193);
    fourth = Math.imul(fourth ^ ((high >>> 16) ^ index), 0x01000193);
    // 交叉一次，避免同一通道的位模式差异被固定分配到同一个累加器。
    first = Math.imul(first ^ high, 0x01000193);
    third = Math.imul(third ^ low, 0x01000193);
  }
  return `${hex32(first)}${hex32(second)}${hex32(third)}${hex32(fourth)}`;
}

function hex32(value: number): string {
  return (value >>> 0).toString(16).padStart(8, '0');
}

function assertMigratedRecipe(recipe: F16LayerRecipeAdjustments): void {
  if (recipe.toneModelVersion !== 2 || recipe.spatialModelVersion !== 2 ||
    recipe.hslModelVersion !== 2) {
    throw new Error('F16 项目的图层配方尚未显式迁移为 tone/spatial/HSL v2');
  }
}

function copyCurve(points: F16RecipeCurvePoint[]): F16CurvePoint[] {
  const copied: F16CurvePoint[] = [];
  for (let index = 0; index < points.length; index += 1) {
    copied.push({ input: points[index].input, output: points[index].output });
  }
  return copied;
}

function copyHsl(recipe: F16LayerRecipeAdjustments): F16HslChannelAdjustment[] {
  return [
    copyHslChannel(recipe.hsl.red), copyHslChannel(recipe.hsl.orange),
    copyHslChannel(recipe.hsl.yellow), copyHslChannel(recipe.hsl.green),
    copyHslChannel(recipe.hsl.aqua), copyHslChannel(recipe.hsl.blue),
    copyHslChannel(recipe.hsl.purple), copyHslChannel(recipe.hsl.magenta)
  ];
}

function copyHslChannel(channel: F16RecipeHslChannel): F16HslChannelAdjustment {
  return { hue: channel.hue, saturation: channel.saturation, lightness: channel.luminance };
}

function copyZone(zone: F16RecipeColorZone): F16ColorGradingZone {
  return { hue: zone.hue, saturation: zone.saturation, lightness: zone.luminance };
}

function neutralHsl(recipe: F16LayerRecipeAdjustments): boolean {
  const channels: F16RecipeHslChannel[] = [
    recipe.hsl.red, recipe.hsl.orange, recipe.hsl.yellow, recipe.hsl.green,
    recipe.hsl.aqua, recipe.hsl.blue, recipe.hsl.purple, recipe.hsl.magenta
  ];
  for (let index = 0; index < channels.length; index += 1) {
    if (active(channels[index].hue) || active(channels[index].saturation) ||
      active(channels[index].luminance)) return false;
  }
  return true;
}

function neutralColorGrading(recipe: F16LayerRecipeAdjustments): boolean {
  const zones: F16RecipeColorZone[] = [
    recipe.colorGrading.shadows, recipe.colorGrading.midtones, recipe.colorGrading.highlights
  ];
  for (let index = 0; index < zones.length; index += 1) {
    if (active(zones[index].saturation) || active(zones[index].luminance)) return false;
  }
  return true;
}

function identityCurve(points: F16RecipeCurvePoint[]): boolean {
  return points.length === 2 && Math.abs(points[0].input) < EPSILON &&
    Math.abs(points[0].output) < EPSILON && Math.abs(points[1].input - 1) < EPSILON &&
    Math.abs(points[1].output - 1) < EPSILON;
}

function active(value: number): boolean {
  return Number.isFinite(value) && Math.abs(value) >= EPSILON;
}

function finite(value: number | undefined, fallback: number): number {
  return value !== undefined && Number.isFinite(value) ? value : fallback;
}
