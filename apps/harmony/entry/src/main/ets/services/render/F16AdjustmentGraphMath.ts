import { assertValidCubeLutData, sampleCubeLutInto } from './CubeLutMath.ts';
import type { CubeLutMathData } from './CubeLutMath.ts';
import {
  extendedSrgbToLinear,
  floatToHalf,
  halfToFloat,
  linearToExtendedSrgb,
  linearRec2020ToLinearSrgb,
  linearSrgbToLinearRec2020
} from './WorkingColorSpaceMath.ts';
import { linearSrgbToOklabD65, oklabD65ToLinearSrgb } from './OklabD65Math.ts';

export type F16AdjustmentNodeKind =
  'EXPOSURE' | 'WHITE_BALANCE' | 'BASIC_TONE' | 'MASTER_CURVE' | 'HSL' |
  'COLOR_GRADING' | 'RGB_CURVES' | 'SATURATION' | 'VIGNETTE' | 'SPATIAL_DETAIL' |
  'CUBE_LUT' | 'GRADIENT_SMOOTHING' | 'SOFT_GLOW' | 'HIGHLIGHT_BLOOM';

export type F16NodeInternalDomain =
  'SCENE_LINEAR_REC2020' | 'SRGB_TRANSFER_LUMINANCE' | 'SRGB_TRANSFER_REC2020_COMPONENTS' |
  'OKLAB_D65' | 'ENCODED_SRGB_CUBE';

export type F16NodeAlphaContract =
  'UNPREMULTIPLIED_PASSTHROUGH' | 'UNPREMULTIPLIED_ALPHA_WEIGHTED_NEIGHBORHOOD';

export type F16NodeComposition =
  'POINTWISE_TRANSFORM' | 'LUMINANCE_RESIDUAL' | 'LINEAR_INTERPOLATION' |
  'LINEAR_ADDITIVE' | 'EXPLICIT_DOMAIN_ADAPTER';

export interface F16AdjustmentNodeCapability {
  kind: F16AdjustmentNodeKind;
  inputMode: string;
  outputMode: string;
  internalDomain: F16NodeInternalDomain;
  implementation: string;
  alphaContract: F16NodeAlphaContract;
  composition: F16NodeComposition;
  haloPixels: number;
  preservesNegative: boolean;
  preservesSuperwhite: boolean;
  legacyRecipePolicy: string;
}

export interface F16CurvePoint {
  input: number;
  output: number;
}

export interface F16HslChannelAdjustment {
  hue: number;
  saturation: number;
  lightness: number;
}

export interface F16ColorGradingZone {
  hue: number;
  saturation: number;
  lightness: number;
}

export interface F16ExposureNode {
  kind: 'EXPOSURE';
  exposureEv: number;
}

export interface F16WhiteBalanceNode {
  kind: 'WHITE_BALANCE';
  temperature: number;
  tint: number;
}

export interface F16BasicToneNode {
  kind: 'BASIC_TONE';
  brightness: number;
  contrast: number;
  highlights: number;
  shadows: number;
  whites: number;
  blacks: number;
  dehaze: number;
}

export interface F16MasterCurveNode {
  kind: 'MASTER_CURVE';
  points: F16CurvePoint[];
}

export interface F16HslNode {
  kind: 'HSL';
  channels: F16HslChannelAdjustment[];
}

export interface F16ColorGradingNode {
  kind: 'COLOR_GRADING';
  shadows: F16ColorGradingZone;
  midtones: F16ColorGradingZone;
  highlights: F16ColorGradingZone;
  balance: number;
  blending: number;
}

export interface F16RgbCurvesNode {
  kind: 'RGB_CURVES';
  red: F16CurvePoint[];
  green: F16CurvePoint[];
  blue: F16CurvePoint[];
}

export interface F16SaturationNode {
  kind: 'SATURATION';
  saturation: number;
  vibrance: number;
}

export interface F16VignetteNode {
  kind: 'VIGNETTE';
  amount: number;
  midpoint: number;
  roundness: number;
}

export interface F16SpatialDetailNode {
  kind: 'SPATIAL_DETAIL';
  texture: number;
  clarity: number;
  sharpening: number;
  noiseReduction: number;
}

export interface F16CubeLutNode {
  kind: 'CUBE_LUT';
  data: CubeLutMathData;
  strength: number;
}

export interface F16LandscapeEffectNode {
  kind: 'GRADIENT_SMOOTHING' | 'SOFT_GLOW' | 'HIGHLIGHT_BLOOM';
  strength: number;
}

export type F16AdjustmentNode = F16ExposureNode | F16WhiteBalanceNode | F16BasicToneNode |
  F16MasterCurveNode | F16HslNode | F16ColorGradingNode | F16RgbCurvesNode |
  F16SaturationNode | F16VignetteNode | F16SpatialDetailNode | F16CubeLutNode |
  F16LandscapeEffectNode;

export interface F16RenderFrameContext {
  originX: number;
  originY: number;
  frameWidth: number;
  frameHeight: number;
}

const WORKING_MODE: string = 'LINEAR_REC2020_F16';
const MAXIMUM_REFERENCE_PIXELS: number = 4_000_000;
const HALF_MAXIMUM: number = 65504;
const EPSILON: number = 0.000001;
const REC2020_RED_LUMINANCE: number = 0.2627;
const REC2020_GREEN_LUMINANCE: number = 0.6780;
const REC2020_BLUE_LUMINANCE: number = 0.0593;
const HSL_HUE_CENTERS: number[] = [0, 30, 60, 120, 180, 240, 285, 330];

/**
 * M1 的 CPU 正确性权威。该模块只处理明确的 scene-linear Rec.2020 F16 合同，
 * 不接入旧 RGBA8888 预览/导出；Float32 只作为节点内部参考，节点边界重新量化为 F16。
 */
export class F16AdjustmentGraphMath {
  private static readonly CAPABILITIES: F16AdjustmentNodeCapability[] = [
    F16AdjustmentGraphMath.capability('EXPOSURE', 'SCENE_LINEAR_REC2020', 'UNPREMULTIPLIED_PASSTHROUGH',
      'POINTWISE_TRANSFORM', 0),
    F16AdjustmentGraphMath.capability('WHITE_BALANCE', 'SCENE_LINEAR_REC2020',
      'UNPREMULTIPLIED_PASSTHROUGH', 'POINTWISE_TRANSFORM', 0),
    F16AdjustmentGraphMath.capability('BASIC_TONE', 'SRGB_TRANSFER_LUMINANCE',
      'UNPREMULTIPLIED_PASSTHROUGH', 'POINTWISE_TRANSFORM', 0),
    F16AdjustmentGraphMath.capability('MASTER_CURVE', 'SRGB_TRANSFER_LUMINANCE',
      'UNPREMULTIPLIED_PASSTHROUGH', 'POINTWISE_TRANSFORM', 0),
    F16AdjustmentGraphMath.capability('HSL', 'OKLAB_D65', 'UNPREMULTIPLIED_PASSTHROUGH',
      'POINTWISE_TRANSFORM', 0),
    F16AdjustmentGraphMath.capability('COLOR_GRADING', 'OKLAB_D65',
      'UNPREMULTIPLIED_PASSTHROUGH', 'POINTWISE_TRANSFORM', 0),
    F16AdjustmentGraphMath.capability('RGB_CURVES', 'SRGB_TRANSFER_REC2020_COMPONENTS',
      'UNPREMULTIPLIED_PASSTHROUGH', 'POINTWISE_TRANSFORM', 0),
    F16AdjustmentGraphMath.capability('SATURATION', 'OKLAB_D65', 'UNPREMULTIPLIED_PASSTHROUGH',
      'POINTWISE_TRANSFORM', 0),
    F16AdjustmentGraphMath.capability('VIGNETTE', 'SCENE_LINEAR_REC2020',
      'UNPREMULTIPLIED_PASSTHROUGH', 'POINTWISE_TRANSFORM', 0),
    F16AdjustmentGraphMath.capability('SPATIAL_DETAIL', 'SCENE_LINEAR_REC2020',
      'UNPREMULTIPLIED_ALPHA_WEIGHTED_NEIGHBORHOOD', 'LUMINANCE_RESIDUAL', 2),
    F16AdjustmentGraphMath.capability('CUBE_LUT', 'ENCODED_SRGB_CUBE',
      'UNPREMULTIPLIED_PASSTHROUGH', 'EXPLICIT_DOMAIN_ADAPTER', 0),
    F16AdjustmentGraphMath.capability('GRADIENT_SMOOTHING', 'SCENE_LINEAR_REC2020',
      'UNPREMULTIPLIED_ALPHA_WEIGHTED_NEIGHBORHOOD', 'LINEAR_INTERPOLATION', 2),
    F16AdjustmentGraphMath.capability('SOFT_GLOW', 'SCENE_LINEAR_REC2020',
      'UNPREMULTIPLIED_ALPHA_WEIGHTED_NEIGHBORHOOD', 'LINEAR_ADDITIVE', 3),
    F16AdjustmentGraphMath.capability('HIGHLIGHT_BLOOM', 'SCENE_LINEAR_REC2020',
      'UNPREMULTIPLIED_ALPHA_WEIGHTED_NEIGHBORHOOD', 'LINEAR_ADDITIVE', 3)
  ];

  static nodeCapabilities(): F16AdjustmentNodeCapability[] {
    const copied: F16AdjustmentNodeCapability[] = [];
    for (let index = 0; index < F16AdjustmentGraphMath.CAPABILITIES.length; index += 1) {
      const item = F16AdjustmentGraphMath.CAPABILITIES[index];
      copied.push({
        kind: item.kind,
        inputMode: item.inputMode,
        outputMode: item.outputMode,
        internalDomain: item.internalDomain,
        implementation: item.implementation,
        alphaContract: item.alphaContract,
        composition: item.composition,
        haloPixels: item.haloPixels,
        preservesNegative: item.preservesNegative,
        preservesSuperwhite: item.preservesSuperwhite,
        legacyRecipePolicy: item.legacyRecipePolicy
      });
    }
    return copied;
  }

  /** 每个节点结束后量化一次，模拟真实 F16 Render Graph 边界。 */
  static renderF16(source: Uint16Array, width: number, height: number,
    nodes: F16AdjustmentNode[], context?: F16RenderFrameContext): Uint16Array {
    const pixels = F16AdjustmentGraphMath.decodeSource(source, width, height);
    const frame = F16AdjustmentGraphMath.resolveFrameContext(width, height, context);
    for (let index = 0; index < nodes.length; index += 1) {
      F16AdjustmentGraphMath.applyNode(pixels, width, height, nodes[index], frame);
      F16AdjustmentGraphMath.quantizeInPlace(pixels, nodes[index].kind);
    }
    return F16AdjustmentGraphMath.encodeResult(pixels);
  }

  /** 只解码输入 F16，节点之间保持 Float32；用于衡量累计边界量化误差。 */
  static renderFloat32(source: Uint16Array, width: number, height: number,
    nodes: F16AdjustmentNode[], context?: F16RenderFrameContext): Float32Array {
    const pixels = F16AdjustmentGraphMath.decodeSource(source, width, height);
    return F16AdjustmentGraphMath.renderFloat32Source(pixels, width, height, nodes, context);
  }

  /**
   * 组隔离与调整图层已经处于 tile 内部 Float32 融合域；此入口避免为了套用节点图而
   * 在同一 tile 中间落一次 F16。调用方所有权不转移，返回独立副本。
   */
  static renderFloat32Source(source: Float32Array, width: number, height: number,
    nodes: F16AdjustmentNode[], context?: F16RenderFrameContext): Float32Array {
    F16AdjustmentGraphMath.assertFloat32Source(source, width, height);
    const pixels = new Float32Array(source);
    const frame = F16AdjustmentGraphMath.resolveFrameContext(width, height, context);
    for (let index = 0; index < nodes.length; index += 1) {
      F16AdjustmentGraphMath.applyNode(pixels, width, height, nodes[index], frame);
      F16AdjustmentGraphMath.assertRepresentable(pixels, nodes[index].kind);
    }
    return pixels;
  }

  static quantizeFloat32(source: Float32Array): Uint16Array {
    F16AdjustmentGraphMath.assertRepresentable(source, 'Float32 output');
    return F16AdjustmentGraphMath.encodeResult(source);
  }

  private static capability(kind: F16AdjustmentNodeKind, internalDomain: F16NodeInternalDomain,
    alphaContract: F16NodeAlphaContract, composition: F16NodeComposition,
    haloPixels: number): F16AdjustmentNodeCapability {
    return {
      kind,
      inputMode: WORKING_MODE,
      outputMode: WORKING_MODE,
      internalDomain,
      implementation: 'CPU_FLOAT32_REFERENCE_WITH_F16_BOUNDARIES',
      alphaContract,
      composition,
      haloPixels,
      preservesNegative: true,
      preservesSuperwhite: true,
      legacyRecipePolicy: 'EXPLICIT_MIGRATION_ONLY'
    };
  }

  private static decodeSource(source: Uint16Array, width: number, height: number): Float32Array {
    F16AdjustmentGraphMath.assertDimensions(source.length, width, height);
    const pixels = new Float32Array(source.length);
    for (let offset = 0; offset < source.length; offset += 4) {
      pixels[offset] = halfToFloat(source[offset]);
      pixels[offset + 1] = halfToFloat(source[offset + 1]);
      pixels[offset + 2] = halfToFloat(source[offset + 2]);
      pixels[offset + 3] = halfToFloat(source[offset + 3]);
      if (pixels[offset + 3] < 0 || pixels[offset + 3] > 1) {
        throw new Error('F16 调整图只接受 0...1 的未预乘 alpha');
      }
    }
    return pixels;
  }

  private static assertFloat32Source(source: Float32Array, width: number, height: number): void {
    F16AdjustmentGraphMath.assertDimensions(source.length, width, height);
    for (let offset = 0; offset < source.length; offset += 4) {
      if (!Number.isFinite(source[offset]) || !Number.isFinite(source[offset + 1]) ||
        !Number.isFinite(source[offset + 2]) || !Number.isFinite(source[offset + 3]) ||
        source[offset + 3] < 0 || source[offset + 3] > 1) {
        throw new Error('F16 调整图 Float32 输入无效');
      }
    }
  }

  private static encodeResult(source: Float32Array): Uint16Array {
    const result = new Uint16Array(source.length);
    for (let index = 0; index < source.length; index += 1) {
      result[index] = floatToHalf(source[index]);
    }
    return result;
  }

  private static quantizeInPlace(pixels: Float32Array, node: string): void {
    F16AdjustmentGraphMath.assertRepresentable(pixels, node);
    for (let index = 0; index < pixels.length; index += 1) {
      pixels[index] = halfToFloat(floatToHalf(pixels[index]));
    }
  }

  private static assertRepresentable(pixels: Float32Array, node: string): void {
    for (let index = 0; index < pixels.length; index += 1) {
      if (!Number.isFinite(pixels[index]) || Math.abs(pixels[index]) > HALF_MAXIMUM) {
        throw new Error(`F16 节点 ${node} 产生无法表示的像素`);
      }
    }
  }

  private static assertDimensions(length: number, width: number, height: number): void {
    if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0 ||
      !Number.isSafeInteger(width * height) || width * height > MAXIMUM_REFERENCE_PIXELS ||
      length !== width * height * 4) {
      throw new Error('F16 调整图像素缓冲区尺寸无效');
    }
  }

  private static resolveFrameContext(width: number, height: number,
    context?: F16RenderFrameContext): F16RenderFrameContext {
    const resolved: F16RenderFrameContext = context === undefined ? {
      originX: 0,
      originY: 0,
      frameWidth: width,
      frameHeight: height
    } : context;
    if (!Number.isInteger(resolved.originX) || !Number.isInteger(resolved.originY) ||
      !Number.isInteger(resolved.frameWidth) || !Number.isInteger(resolved.frameHeight) ||
      resolved.originX < 0 || resolved.originY < 0 || resolved.frameWidth < width ||
      resolved.frameHeight < height || resolved.originX + width > resolved.frameWidth ||
      resolved.originY + height > resolved.frameHeight) {
      throw new Error('F16 调整图全局坐标上下文无效');
    }
    return resolved;
  }

  private static applyNode(pixels: Float32Array, width: number, height: number,
    node: F16AdjustmentNode, context: F16RenderFrameContext): void {
    switch (node.kind) {
      case 'EXPOSURE':
        F16AdjustmentGraphMath.applyExposure(pixels, node);
        return;
      case 'WHITE_BALANCE':
        F16AdjustmentGraphMath.applyWhiteBalance(pixels, node);
        return;
      case 'BASIC_TONE':
        F16AdjustmentGraphMath.applyBasicTone(pixels, node);
        return;
      case 'MASTER_CURVE':
        F16AdjustmentGraphMath.applyMasterCurve(pixels, node);
        return;
      case 'HSL':
        F16AdjustmentGraphMath.applyHsl(pixels, node);
        return;
      case 'COLOR_GRADING':
        F16AdjustmentGraphMath.applyColorGrading(pixels, node);
        return;
      case 'RGB_CURVES':
        F16AdjustmentGraphMath.applyRgbCurves(pixels, node);
        return;
      case 'SATURATION':
        F16AdjustmentGraphMath.applySaturation(pixels, node);
        return;
      case 'VIGNETTE':
        F16AdjustmentGraphMath.applyVignette(pixels, width, height, node, context);
        return;
      case 'SPATIAL_DETAIL':
        F16AdjustmentGraphMath.applySpatialDetail(pixels, width, height, node);
        return;
      case 'CUBE_LUT':
        F16AdjustmentGraphMath.applyCubeLut(pixels, node);
        return;
      case 'GRADIENT_SMOOTHING':
        F16AdjustmentGraphMath.applyGradientSmoothing(pixels, width, height, node);
        return;
      case 'SOFT_GLOW':
        F16AdjustmentGraphMath.applySoftGlow(pixels, width, height, node);
        return;
      case 'HIGHLIGHT_BLOOM':
        F16AdjustmentGraphMath.applyHighlightBloom(pixels, width, height, node);
        return;
      default:
        throw new Error('F16 调整图包含未知节点');
    }
  }

  private static applyExposure(pixels: Float32Array, node: F16ExposureNode): void {
    const exposure = F16AdjustmentGraphMath.bounded(node.exposureEv, -5, 5, '曝光');
    if (Math.abs(exposure) < EPSILON) return;
    const gain = Math.pow(2, exposure);
    for (let offset = 0; offset < pixels.length; offset += 4) {
      if (pixels[offset + 3] <= 0) continue;
      pixels[offset] *= gain;
      pixels[offset + 1] *= gain;
      pixels[offset + 2] *= gain;
    }
  }

  private static applyWhiteBalance(pixels: Float32Array, node: F16WhiteBalanceNode): void {
    const temperature = F16AdjustmentGraphMath.bounded(node.temperature, -100, 100, '色温') / 100;
    const tint = F16AdjustmentGraphMath.bounded(node.tint, -100, 100, '色调') / 100;
    if (Math.abs(temperature) < EPSILON && Math.abs(tint) < EPSILON) return;
    let redGain = 1 + temperature * 0.20 + tint * 0.06;
    let greenGain = 1 - tint * 0.12;
    let blueGain = 1 - temperature * 0.20 + tint * 0.06;
    const neutralGain = F16AdjustmentGraphMath.luminance(redGain, greenGain, blueGain);
    redGain /= neutralGain;
    greenGain /= neutralGain;
    blueGain /= neutralGain;
    for (let offset = 0; offset < pixels.length; offset += 4) {
      if (pixels[offset + 3] <= 0) continue;
      pixels[offset] *= redGain;
      pixels[offset + 1] *= greenGain;
      pixels[offset + 2] *= blueGain;
    }
  }

  private static applyBasicTone(pixels: Float32Array, node: F16BasicToneNode): void {
    const brightness = F16AdjustmentGraphMath.bounded(node.brightness, -100, 100, '亮度') / 100;
    const contrast = F16AdjustmentGraphMath.bounded(node.contrast, -100, 100, '对比度') / 100;
    const highlights = F16AdjustmentGraphMath.bounded(node.highlights, -100, 100, '高光') / 100;
    const shadows = F16AdjustmentGraphMath.bounded(node.shadows, -100, 100, '阴影') / 100;
    const whites = F16AdjustmentGraphMath.bounded(node.whites, -100, 100, '白色色阶') / 100;
    const blacks = F16AdjustmentGraphMath.bounded(node.blacks, -100, 100, '黑色色阶') / 100;
    const dehaze = F16AdjustmentGraphMath.bounded(node.dehaze, -100, 100, '去雾') / 100;
    if (Math.abs(brightness) < EPSILON && Math.abs(contrast) < EPSILON &&
      Math.abs(highlights) < EPSILON && Math.abs(shadows) < EPSILON &&
      Math.abs(whites) < EPSILON && Math.abs(blacks) < EPSILON && Math.abs(dehaze) < EPSILON) return;
    const contrastGain = Math.pow(2, contrast);
    const dehazeGain = Math.pow(2, dehaze / 1.3);
    for (let offset = 0; offset < pixels.length; offset += 4) {
      if (pixels[offset + 3] <= 0) continue;
      const sourceY = F16AdjustmentGraphMath.luminance(
        pixels[offset], pixels[offset + 1], pixels[offset + 2]
      );
      const encoded = F16AdjustmentGraphMath.linearToEncodedExtended(sourceY);
      const level = F16AdjustmentGraphMath.clamp(encoded, 0, 1);
      const shadowMask = (1 - level) * (1 - level);
      const highlightMask = level * level;
      let target = encoded + brightness * 0.24;
      target += shadows * 0.22 * shadowMask + highlights * 0.20 * highlightMask;
      target += blacks * 0.14 * shadowMask * (1 - level) + whites * 0.14 * highlightMask * level;
      target = (target - 0.5) * contrastGain + 0.5;
      target = (target - dehaze * 0.04) * dehazeGain;
      const targetY = F16AdjustmentGraphMath.encodedToLinearExtended(target);
      F16AdjustmentGraphMath.addLuminanceDelta(pixels, offset, targetY - sourceY);
    }
  }

  private static applyMasterCurve(pixels: Float32Array, node: F16MasterCurveNode): void {
    const points = F16AdjustmentGraphMath.normalizeCurve(node.points);
    if (F16AdjustmentGraphMath.isIdentityCurve(points)) return;
    for (let offset = 0; offset < pixels.length; offset += 4) {
      if (pixels[offset + 3] <= 0) continue;
      const sourceY = F16AdjustmentGraphMath.luminance(
        pixels[offset], pixels[offset + 1], pixels[offset + 2]
      );
      const encoded = F16AdjustmentGraphMath.linearToEncodedExtended(sourceY);
      const target = F16AdjustmentGraphMath.sampleCurveExtended(points, encoded);
      const targetY = F16AdjustmentGraphMath.encodedToLinearExtended(target);
      F16AdjustmentGraphMath.addLuminanceDelta(pixels, offset, targetY - sourceY);
    }
  }

  private static applyRgbCurves(pixels: Float32Array, node: F16RgbCurvesNode): void {
    const red = F16AdjustmentGraphMath.normalizeCurve(node.red);
    const green = F16AdjustmentGraphMath.normalizeCurve(node.green);
    const blue = F16AdjustmentGraphMath.normalizeCurve(node.blue);
    if (F16AdjustmentGraphMath.isIdentityCurve(red) && F16AdjustmentGraphMath.isIdentityCurve(green) &&
      F16AdjustmentGraphMath.isIdentityCurve(blue)) return;
    for (let offset = 0; offset < pixels.length; offset += 4) {
      if (pixels[offset + 3] <= 0) continue;
      pixels[offset] = F16AdjustmentGraphMath.encodedToLinearExtended(
        F16AdjustmentGraphMath.sampleCurveExtended(
          red, F16AdjustmentGraphMath.linearToEncodedExtended(pixels[offset])
        )
      );
      pixels[offset + 1] = F16AdjustmentGraphMath.encodedToLinearExtended(
        F16AdjustmentGraphMath.sampleCurveExtended(
          green, F16AdjustmentGraphMath.linearToEncodedExtended(pixels[offset + 1])
        )
      );
      pixels[offset + 2] = F16AdjustmentGraphMath.encodedToLinearExtended(
        F16AdjustmentGraphMath.sampleCurveExtended(
          blue, F16AdjustmentGraphMath.linearToEncodedExtended(pixels[offset + 2])
        )
      );
    }
  }

  private static applyHsl(pixels: Float32Array, node: F16HslNode): void {
    if (node.channels === undefined || node.channels.length !== HSL_HUE_CENTERS.length) {
      throw new Error('F16 HSL 节点必须提供八个色相分区');
    }
    let neutral = true;
    for (let index = 0; index < node.channels.length; index += 1) {
      const channel = node.channels[index];
      F16AdjustmentGraphMath.bounded(channel.hue, -180, 180, 'HSL 色相');
      F16AdjustmentGraphMath.bounded(channel.saturation, -100, 100, 'HSL 饱和度');
      F16AdjustmentGraphMath.bounded(channel.lightness, -100, 100, 'HSL 明度');
      neutral = neutral && Math.abs(channel.hue) < EPSILON && Math.abs(channel.saturation) < EPSILON &&
        Math.abs(channel.lightness) < EPSILON;
    }
    if (neutral) return;
    for (let offset = 0; offset < pixels.length; offset += 4) {
      if (pixels[offset + 3] <= 0) continue;
      const lab = F16AdjustmentGraphMath.toOklab(pixels[offset], pixels[offset + 1], pixels[offset + 2]);
      const chroma = Math.sqrt(lab[1] * lab[1] + lab[2] * lab[2]);
      let hue = F16AdjustmentGraphMath.normalizeHue(Math.atan2(lab[2], lab[1]) * 180 / Math.PI);
      let total = 0;
      let hueShift = 0;
      let saturationShift = 0;
      let lightnessShift = 0;
      for (let index = 0; index < HSL_HUE_CENTERS.length; index += 1) {
        const distance = F16AdjustmentGraphMath.hueDistance(hue, HSL_HUE_CENTERS[index]);
        const weight = Math.max(0, 1 - distance / 52.5);
        if (weight <= 0) continue;
        total += weight;
        hueShift += node.channels[index].hue * weight;
        saturationShift += node.channels[index].saturation * weight;
        lightnessShift += node.channels[index].lightness * weight;
      }
      if (total <= EPSILON) continue;
      const chromaPresence = F16AdjustmentGraphMath.smoothstep(
        F16AdjustmentGraphMath.clamp(chroma / 0.04, 0, 1)
      );
      hue = F16AdjustmentGraphMath.normalizeHue(hue + hueShift / total * chromaPresence);
      const chromaGain = Math.max(0, 1 + saturationShift / total / 100 * chromaPresence);
      const targetChroma = chroma * chromaGain;
      const radians = hue * Math.PI / 180;
      lab[0] += lightnessShift / total / 100 * 0.22 * chromaPresence;
      lab[1] = Math.cos(radians) * targetChroma;
      lab[2] = Math.sin(radians) * targetChroma;
      const converted = F16AdjustmentGraphMath.fromOklab(lab[0], lab[1], lab[2]);
      pixels[offset] = converted[0];
      pixels[offset + 1] = converted[1];
      pixels[offset + 2] = converted[2];
    }
  }

  private static applySaturation(pixels: Float32Array, node: F16SaturationNode): void {
    const saturation = F16AdjustmentGraphMath.bounded(node.saturation, -100, 100, '饱和度') / 100;
    const vibrance = F16AdjustmentGraphMath.bounded(node.vibrance, -100, 100, '自然饱和度') / 100;
    if (Math.abs(saturation) < EPSILON && Math.abs(vibrance) < EPSILON) return;
    for (let offset = 0; offset < pixels.length; offset += 4) {
      if (pixels[offset + 3] <= 0) continue;
      const lab = F16AdjustmentGraphMath.toOklab(pixels[offset], pixels[offset + 1], pixels[offset + 2]);
      const chroma = Math.sqrt(lab[1] * lab[1] + lab[2] * lab[2]);
      const vibranceWeight = 0.2 + 0.8 / (1 + chroma * 12);
      const gain = Math.max(0, 1 + saturation + vibrance * vibranceWeight);
      const converted = F16AdjustmentGraphMath.fromOklab(lab[0], lab[1] * gain, lab[2] * gain);
      pixels[offset] = converted[0];
      pixels[offset + 1] = converted[1];
      pixels[offset + 2] = converted[2];
    }
  }

  private static applyColorGrading(pixels: Float32Array, node: F16ColorGradingNode): void {
    const zones: F16ColorGradingZone[] = [node.shadows, node.midtones, node.highlights];
    let neutral = true;
    for (let index = 0; index < zones.length; index += 1) {
      F16AdjustmentGraphMath.bounded(zones[index].hue, 0, 360, '分级色相');
      F16AdjustmentGraphMath.bounded(zones[index].saturation, 0, 100, '分级饱和度');
      F16AdjustmentGraphMath.bounded(zones[index].lightness, -100, 100, '分级明度');
      neutral = neutral && Math.abs(zones[index].saturation) < EPSILON &&
        Math.abs(zones[index].lightness) < EPSILON;
    }
    const balance = F16AdjustmentGraphMath.bounded(node.balance, -100, 100, '分级平衡');
    const blending = F16AdjustmentGraphMath.bounded(node.blending, 0, 100, '分级混合');
    if (neutral) return;
    const weights: number[] = [0, 0, 0];
    for (let offset = 0; offset < pixels.length; offset += 4) {
      if (pixels[offset + 3] <= 0) continue;
      const sourceY = F16AdjustmentGraphMath.luminance(
        pixels[offset], pixels[offset + 1], pixels[offset + 2]
      );
      F16AdjustmentGraphMath.colorGradingWeights(sourceY, balance, blending, weights);
      const lab = F16AdjustmentGraphMath.toOklab(pixels[offset], pixels[offset + 1], pixels[offset + 2]);
      for (let index = 0; index < zones.length; index += 1) {
        const radians = F16AdjustmentGraphMath.normalizeHue(zones[index].hue) * Math.PI / 180;
        const chromaShift = zones[index].saturation / 100 * 0.10 * weights[index];
        lab[1] += Math.cos(radians) * chromaShift;
        lab[2] += Math.sin(radians) * chromaShift;
        lab[0] += zones[index].lightness / 100 * 0.16 * weights[index];
      }
      const converted = F16AdjustmentGraphMath.fromOklab(lab[0], lab[1], lab[2]);
      pixels[offset] = converted[0];
      pixels[offset + 1] = converted[1];
      pixels[offset + 2] = converted[2];
    }
  }

  private static applyVignette(pixels: Float32Array, width: number, height: number,
    node: F16VignetteNode, context: F16RenderFrameContext): void {
    const amount = F16AdjustmentGraphMath.bounded(node.amount, -100, 100, '暗角') / 100;
    const midpoint = F16AdjustmentGraphMath.bounded(node.midpoint, 0, 100, '暗角中点') / 100;
    const roundness = F16AdjustmentGraphMath.bounded(node.roundness, -100, 100, '暗角圆度') / 100;
    if (Math.abs(amount) < EPSILON) return;
    const exponent = 1.4 + midpoint * 2.2;
    const yScale = Math.pow(2, roundness * 0.5);
    for (let y = 0; y < height; y += 1) {
      const frameY = context.originY + y;
      const normalizedY = context.frameHeight <= 1 ? 0 :
        (frameY / (context.frameHeight - 1) - 0.5) * 2 * yScale;
      for (let x = 0; x < width; x += 1) {
        const offset = (y * width + x) * 4;
        if (pixels[offset + 3] <= 0) continue;
        const frameX = context.originX + x;
        const normalizedX = context.frameWidth <= 1 ? 0 :
          (frameX / (context.frameWidth - 1) - 0.5) * 2 / yScale;
        const radius = Math.min(1, Math.sqrt(normalizedX * normalizedX + normalizedY * normalizedY));
        const gain = Math.max(0.05, 1 + amount * Math.pow(radius, exponent) * 0.78);
        pixels[offset] *= gain;
        pixels[offset + 1] *= gain;
        pixels[offset + 2] *= gain;
      }
    }
  }

  private static applySpatialDetail(pixels: Float32Array, width: number, height: number,
    node: F16SpatialDetailNode): void {
    const texture = F16AdjustmentGraphMath.bounded(node.texture, -100, 100, '纹理') / 100;
    const clarity = F16AdjustmentGraphMath.bounded(node.clarity, -100, 100, '清晰度') / 100;
    const sharpening = F16AdjustmentGraphMath.bounded(node.sharpening, 0, 100, '锐化') / 100;
    const noise = F16AdjustmentGraphMath.bounded(node.noiseReduction, 0, 100, '降噪') / 100;
    if (Math.abs(texture) < EPSILON && Math.abs(clarity) < EPSILON &&
      sharpening < EPSILON && noise < EPSILON) return;
    const source = new Float32Array(pixels);
    const small = F16AdjustmentGraphMath.alphaWeightedBlur(source, width, height, 1, true);
    const large = F16AdjustmentGraphMath.alphaWeightedBlur(source, width, height, 2, true);
    for (let offset = 0; offset < pixels.length; offset += 4) {
      if (source[offset + 3] <= 0) continue;
      const sourceY = F16AdjustmentGraphMath.luminance(source[offset], source[offset + 1], source[offset + 2]);
      const smallY = F16AdjustmentGraphMath.luminance(small[offset], small[offset + 1], small[offset + 2]);
      const largeY = F16AdjustmentGraphMath.luminance(large[offset], large[offset + 1], large[offset + 2]);
      const denoisedY = sourceY + (largeY - sourceY) * noise * 0.78;
      const fine = sourceY - smallY;
      const medium = smallY - largeY;
      const targetY = denoisedY + fine * (texture * 0.48 + sharpening * 0.58) + medium * clarity * 0.64;
      F16AdjustmentGraphMath.addLuminanceDelta(pixels, offset, targetY - sourceY);
    }
  }

  private static applyCubeLut(pixels: Float32Array, node: F16CubeLutNode): void {
    const strength = F16AdjustmentGraphMath.bounded(node.strength, 0, 1, 'LUT 强度');
    if (strength <= EPSILON) return;
    assertValidCubeLutData(node.data);
    if (node.data.colorSpaceHint !== '' && node.data.colorSpaceHint.toLowerCase() !== 'srgb') {
      throw new Error('F16 LUT 节点只接受明确的 sRGB 编码 LUT');
    }
    const sampled: number[] = [0, 0, 0];
    for (let offset = 0; offset < pixels.length; offset += 4) {
      if (pixels[offset + 3] <= 0) continue;
      const linearSrgb = linearRec2020ToLinearSrgb(pixels[offset], pixels[offset + 1], pixels[offset + 2]);
      const encoded: number[] = [
        F16AdjustmentGraphMath.linearToEncodedExtended(linearSrgb[0]),
        F16AdjustmentGraphMath.linearToEncodedExtended(linearSrgb[1]),
        F16AdjustmentGraphMath.linearToEncodedExtended(linearSrgb[2])
      ];
      sampleCubeLutInto(node.data, encoded[0], encoded[1], encoded[2], sampled);
      for (let channel = 0; channel < 3; channel += 1) {
        const domainValue = F16AdjustmentGraphMath.clamp(
          encoded[channel], node.data.domainMinimum[channel], node.data.domainMaximum[channel]
        );
        encoded[channel] += (sampled[channel] - domainValue) * strength;
      }
      const converted = linearSrgbToLinearRec2020(
        F16AdjustmentGraphMath.encodedToLinearExtended(encoded[0]),
        F16AdjustmentGraphMath.encodedToLinearExtended(encoded[1]),
        F16AdjustmentGraphMath.encodedToLinearExtended(encoded[2])
      );
      pixels[offset] = converted[0];
      pixels[offset + 1] = converted[1];
      pixels[offset + 2] = converted[2];
    }
  }

  private static applyGradientSmoothing(pixels: Float32Array, width: number, height: number,
    node: F16LandscapeEffectNode): void {
    const strength = F16AdjustmentGraphMath.bounded(node.strength, 0, 100, '渐变平滑') / 100;
    if (strength <= EPSILON) return;
    const source = new Float32Array(pixels);
    const blurred = F16AdjustmentGraphMath.alphaWeightedBlur(source, width, height, 2, false);
    for (let offset = 0; offset < pixels.length; offset += 4) {
      if (source[offset + 3] <= 0) continue;
      const sourceY = F16AdjustmentGraphMath.luminance(source[offset], source[offset + 1], source[offset + 2]);
      const blurY = F16AdjustmentGraphMath.luminance(blurred[offset], blurred[offset + 1], blurred[offset + 2]);
      const flatWeight = Math.max(0, 1 - Math.abs(sourceY - blurY) / 0.08);
      const mix = strength * flatWeight * 0.65;
      for (let channel = 0; channel < 3; channel += 1) {
        pixels[offset + channel] = source[offset + channel] +
          (blurred[offset + channel] - source[offset + channel]) * mix;
      }
    }
  }

  private static applySoftGlow(pixels: Float32Array, width: number, height: number,
    node: F16LandscapeEffectNode): void {
    const strength = F16AdjustmentGraphMath.bounded(node.strength, 0, 100, '柔光') / 100;
    if (strength <= EPSILON) return;
    const source = new Float32Array(pixels);
    const blurred = F16AdjustmentGraphMath.alphaWeightedBlur(source, width, height, 3, false);
    const mix = strength * 0.42;
    for (let offset = 0; offset < pixels.length; offset += 4) {
      if (source[offset + 3] <= 0) continue;
      for (let channel = 0; channel < 3; channel += 1) {
        pixels[offset + channel] = source[offset + channel] + blurred[offset + channel] * mix;
      }
    }
  }

  private static applyHighlightBloom(pixels: Float32Array, width: number, height: number,
    node: F16LandscapeEffectNode): void {
    const strength = F16AdjustmentGraphMath.bounded(node.strength, 0, 100, '高光扩散') / 100;
    if (strength <= EPSILON) return;
    const source = new Float32Array(pixels);
    const highlights = new Float32Array(source.length);
    for (let offset = 0; offset < source.length; offset += 4) {
      highlights[offset + 3] = source[offset + 3];
      if (source[offset + 3] <= 0) continue;
      const level = F16AdjustmentGraphMath.clamp(
        (F16AdjustmentGraphMath.luminance(source[offset], source[offset + 1], source[offset + 2]) - 0.55) / 0.35,
        0, 1
      );
      const weight = F16AdjustmentGraphMath.smoothstep(level);
      highlights[offset] = source[offset] * weight;
      highlights[offset + 1] = source[offset + 1] * weight;
      highlights[offset + 2] = source[offset + 2] * weight;
    }
    const blurred = F16AdjustmentGraphMath.alphaWeightedBlur(highlights, width, height, 3, false);
    const mix = strength * 0.58;
    for (let offset = 0; offset < pixels.length; offset += 4) {
      if (source[offset + 3] <= 0) continue;
      for (let channel = 0; channel < 3; channel += 1) {
        pixels[offset + channel] = source[offset + channel] + blurred[offset + channel] * mix;
      }
    }
  }

  private static alphaWeightedBlur(source: Float32Array, width: number, height: number,
    radius: number, rangeAware: boolean): Float32Array {
    const result = new Float32Array(source.length);
    const spatialSigma = Math.max(0.75, radius * 0.8);
    for (let y = 0; y < height; y += 1) {
      for (let x = 0; x < width; x += 1) {
        const targetOffset = (y * width + x) * 4;
        const targetAlpha = source[targetOffset + 3];
        result[targetOffset + 3] = targetAlpha;
        if (targetAlpha <= 0) {
          result[targetOffset] = source[targetOffset];
          result[targetOffset + 1] = source[targetOffset + 1];
          result[targetOffset + 2] = source[targetOffset + 2];
          continue;
        }
        const targetY = F16AdjustmentGraphMath.luminance(
          source[targetOffset], source[targetOffset + 1], source[targetOffset + 2]
        );
        let red = 0;
        let green = 0;
        let blue = 0;
        let total = 0;
        for (let dy = 0 - radius; dy <= radius; dy += 1) {
          const sampleY = Math.max(0, Math.min(height - 1, y + dy));
          for (let dx = 0 - radius; dx <= radius; dx += 1) {
            const sampleX = Math.max(0, Math.min(width - 1, x + dx));
            const sampleOffset = (sampleY * width + sampleX) * 4;
            const alpha = source[sampleOffset + 3];
            if (alpha <= 0) continue;
            const distance = dx * dx + dy * dy;
            let weight = Math.exp(0 - distance / (2 * spatialSigma * spatialSigma)) * alpha;
            if (rangeAware) {
              const sampleYValue = F16AdjustmentGraphMath.luminance(
                source[sampleOffset], source[sampleOffset + 1], source[sampleOffset + 2]
              );
              const difference = sampleYValue - targetY;
              weight *= Math.exp(0 - difference * difference / (2 * 0.10 * 0.10));
            }
            red += source[sampleOffset] * weight;
            green += source[sampleOffset + 1] * weight;
            blue += source[sampleOffset + 2] * weight;
            total += weight;
          }
        }
        if (total <= EPSILON) {
          result[targetOffset] = source[targetOffset];
          result[targetOffset + 1] = source[targetOffset + 1];
          result[targetOffset + 2] = source[targetOffset + 2];
        } else {
          result[targetOffset] = red / total;
          result[targetOffset + 1] = green / total;
          result[targetOffset + 2] = blue / total;
        }
      }
    }
    return result;
  }

  private static normalizeCurve(input: F16CurvePoint[]): F16CurvePoint[] {
    if (input === undefined) throw new Error('F16 曲线节点缺少控制点');
    const points: F16CurvePoint[] = [];
    for (let index = 0; index < input.length; index += 1) {
      const point = input[index];
      if (!Number.isFinite(point.input) || !Number.isFinite(point.output)) {
        throw new Error('F16 曲线包含非有限控制点');
      }
      points.push({
        input: F16AdjustmentGraphMath.clamp(point.input, 0, 1),
        output: F16AdjustmentGraphMath.clamp(point.output, 0, 1)
      });
    }
    points.sort((left: F16CurvePoint, right: F16CurvePoint): number => left.input - right.input);
    const unique: F16CurvePoint[] = [];
    for (let index = 0; index < points.length; index += 1) {
      if (unique.length > 0 && Math.abs(unique[unique.length - 1].input - points[index].input) < EPSILON) {
        unique[unique.length - 1] = points[index];
      } else {
        unique.push(points[index]);
      }
    }
    if (unique.length === 0 || unique[0].input > EPSILON) unique.splice(0, 0, { input: 0, output: 0 });
    if (unique[unique.length - 1].input < 1 - EPSILON) unique.push({ input: 1, output: 1 });
    return unique;
  }

  private static isIdentityCurve(points: F16CurvePoint[]): boolean {
    for (let index = 0; index < points.length; index += 1) {
      if (Math.abs(points[index].input - points[index].output) >= EPSILON) return false;
    }
    return true;
  }

  private static sampleCurveExtended(points: F16CurvePoint[], value: number): number {
    if (value <= points[0].input) {
      const right = points[Math.min(1, points.length - 1)];
      return points[0].output + F16AdjustmentGraphMath.segmentSlope(points[0], right) *
        (value - points[0].input);
    }
    const last = points.length - 1;
    if (value >= points[last].input) {
      return points[last].output + F16AdjustmentGraphMath.segmentSlope(points[Math.max(0, last - 1)], points[last]) *
        (value - points[last].input);
    }
    for (let index = 0; index < last; index += 1) {
      if (value > points[index + 1].input) continue;
      const width = points[index + 1].input - points[index].input;
      const mix = width <= EPSILON ? 0 : (value - points[index].input) / width;
      return points[index].output + (points[index + 1].output - points[index].output) * mix;
    }
    return value;
  }

  private static segmentSlope(left: F16CurvePoint, right: F16CurvePoint): number {
    const width = right.input - left.input;
    return width <= EPSILON ? 1 : (right.output - left.output) / width;
  }

  private static toOklab(red: number, green: number, blue: number): number[] {
    const srgb = linearRec2020ToLinearSrgb(red, green, blue);
    return linearSrgbToOklabD65(srgb[0], srgb[1], srgb[2]);
  }

  private static fromOklab(lightness: number, a: number, b: number): number[] {
    const srgb = oklabD65ToLinearSrgb(lightness, a, b);
    return linearSrgbToLinearRec2020(
      srgb[0], srgb[1], srgb[2]
    );
  }

  private static colorGradingWeights(sourceY: number, balance: number, blending: number,
    result: number[]): void {
    const level = F16AdjustmentGraphMath.clamp(
      F16AdjustmentGraphMath.linearToEncodedExtended(sourceY), 0, 1
    );
    const pivot = 0.5 + balance / 100 * 0.18;
    const spread = 0.16 + blending / 100 * 0.24;
    const positions: number[] = [pivot - 0.34, pivot, pivot + 0.34];
    let total = 0;
    for (let index = 0; index < positions.length; index += 1) {
      const distance = (level - positions[index]) / spread;
      result[index] = Math.exp(0 - distance * distance);
      total += result[index];
    }
    total = Math.max(EPSILON, total);
    result[0] /= total;
    result[1] /= total;
    result[2] /= total;
  }

  private static addLuminanceDelta(pixels: Float32Array, offset: number, delta: number): void {
    pixels[offset] += delta;
    pixels[offset + 1] += delta;
    pixels[offset + 2] += delta;
  }

  private static luminance(red: number, green: number, blue: number): number {
    return red * REC2020_RED_LUMINANCE + green * REC2020_GREEN_LUMINANCE +
      blue * REC2020_BLUE_LUMINANCE;
  }

  private static linearToEncodedExtended(value: number): number {
    return linearToExtendedSrgb(value);
  }

  private static encodedToLinearExtended(value: number): number {
    return extendedSrgbToLinear(value);
  }

  private static normalizeHue(value: number): number {
    const normalized = value % 360;
    return normalized < 0 ? normalized + 360 : normalized;
  }

  private static hueDistance(left: number, right: number): number {
    const distance = Math.abs(left - right);
    return Math.min(distance, 360 - distance);
  }

  private static smoothstep(value: number): number {
    return value * value * (3 - 2 * value);
  }

  private static bounded(value: number, minimum: number, maximum: number, name: string): number {
    if (!Number.isFinite(value)) throw new Error(`F16 ${name} 参数无效`);
    return F16AdjustmentGraphMath.clamp(value, minimum, maximum);
  }

  private static clamp(value: number, minimum: number, maximum: number): number {
    return Math.max(minimum, Math.min(maximum, value));
  }
}
