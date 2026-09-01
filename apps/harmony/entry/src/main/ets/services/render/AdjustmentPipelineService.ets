import {
  ColorGradingAdjustments,
  ColorGradingZoneAdjustment,
  EditorLayer,
  HslAdjustments,
  HslChannelAdjustment,
  LayerAdjustments,
  RgbCurveAdjustments,
  ToneCurvePoint
} from '../../models/EditorSession';
import { CubeLutRenderService } from './CubeLutRenderService';
import {
  AdjustmentGlobalToneInput,
  applyAdjustmentGlobalTone,
  applyThreeWayColorGrading,
  createAdjustmentGlobalToneKernel,
  createAdjustmentCurveLutFloat,
  createLinearToSrgbLut,
  createSrgbToLinearByteLut,
  isAdjustmentCurveIdentity,
  isAdjustmentRgbCurvesNeutral,
  isThreeWayColorGradingNeutral,
  sampleAdjustmentCurveLut,
  sampleAdjustmentCurveLutExtended,
  srgbToLinearChannel
} from './AdjustmentColorMath';
import { applyPhotographicTone, createPhotographicToneKernel,
  remapPhotographicLuminance } from './PhotographicToneMath';
import { createPhotographicCurveLut, normalizePhotographicMasterCurve } from './PhotographicCurveMath';
import {
  AdjustmentSpatialKernel,
  createAdjustmentSpatialKernel,
  resolveAdjustmentSpatialChannel
} from './AdjustmentSpatialMath';
import { photographicSpatialScale } from './PhotographicSpatialMath';
import {
  AdjustmentPriorityRegion,
  AdjustmentTile,
  createAdjustmentTilePlan
} from './AdjustmentTileMath';
import { NativeAdjustmentRenderService } from './NativeAdjustmentRenderService';
import { LuminanceHistogram } from './HistogramMath';
import {
  gradientDither,
  gradientSmoothingWeight,
  highlightBloomWeight,
  landscapeEffectPixelRadius,
  normalizeLandscapeEffectStrength
} from './LandscapeEffectMath';

const ROWS_PER_YIELD: number = 8;
const EPSILON: number = 0.0001;

export type AdjustmentPipelineCheckpoint = () => void;

export interface AdjustmentPipelineExecutionOptions {
  tileSize?: number;
  priorityRegion?: AdjustmentPriorityRegion;
  /** 解码后、裁切前长边 / 1024；缓存命中时仍必须使用原解码尺寸计算的倍率。 */
  spatialScale?: number;
}

interface LandscapeWorkRaster {
  data: Float32Array;
  width: number;
  height: number;
  sourceScale: number;
}

/**
 * 非破坏性精调的统一像素管线。
 *
 * 项目只保存 LayerAdjustments，不改写原始 assetUri。预览渲染器和导出器应读取同一份配方，
 * 最终在解码后的 RGBA 像素上执行。空间滤镜使用有限行环形缓冲区，不复制整张 50MP 图像。
 */
export class AdjustmentPipelineService {
  private static readonly HSL_HUE_CENTERS: number[] = [0, 30, 60, 120, 180, 240, 285, 330];
  static defaultAdjustments(toneModelVersion: number = 2, spatialModelVersion: number = 2,
    hslModelVersion: number = 2): LayerAdjustments {
    return {
      toneModelVersion: toneModelVersion === 2 ? 2 : 1,
      spatialModelVersion: spatialModelVersion === 2 ? 2 : 1,
      hslModelVersion: hslModelVersion === 2 ? 2 : 1,
      exposure: 0,
      contrast: 0,
      highlights: 0,
      shadows: 0,
      whites: 0,
      blacks: 0,
      temperature: 0,
      tint: 0,
      vibrance: 0,
      saturation: 0,
      texture: 0,
      clarity: 0,
      dehaze: 0,
      sharpening: 0,
      noiseReduction: 0,
      vignette: 0,
      toneCurve: [
        { input: 0, output: 0 },
        { input: 1, output: 1 }
      ],
      rgbCurves: AdjustmentPipelineService.defaultRgbCurves(),
      colorGrading: AdjustmentPipelineService.defaultColorGrading(),
      hsl: AdjustmentPipelineService.defaultHsl()
    };
  }

  static normalizeAdjustments(input?: LayerAdjustments): LayerAdjustments {
    if (input === undefined) {
      return AdjustmentPipelineService.defaultAdjustments();
    }
    return {
      toneModelVersion: input.toneModelVersion === 2 ? 2 : 1,
      spatialModelVersion: input.spatialModelVersion === 2 ? 2 : 1,
      hslModelVersion: input.hslModelVersion === 2 ? 2 : 1,
      exposure: AdjustmentPipelineService.clampFinite(input.exposure, -5, 5, 0),
      contrast: AdjustmentPipelineService.clampFinite(input.contrast, -100, 100, 0),
      highlights: AdjustmentPipelineService.clampFinite(input.highlights, -100, 100, 0),
      shadows: AdjustmentPipelineService.clampFinite(input.shadows, -100, 100, 0),
      whites: AdjustmentPipelineService.clampFinite(input.whites, -100, 100, 0),
      blacks: AdjustmentPipelineService.clampFinite(input.blacks, -100, 100, 0),
      temperature: AdjustmentPipelineService.clampFinite(input.temperature, -100, 100, 0),
      tint: AdjustmentPipelineService.clampFinite(input.tint, -100, 100, 0),
      vibrance: AdjustmentPipelineService.clampFinite(input.vibrance, -100, 100, 0),
      saturation: AdjustmentPipelineService.clampFinite(input.saturation, -100, 100, 0),
      texture: AdjustmentPipelineService.clampFinite(input.texture, -100, 100, 0),
      clarity: AdjustmentPipelineService.clampFinite(input.clarity, -100, 100, 0),
      dehaze: AdjustmentPipelineService.clampFinite(input.dehaze, -100, 100, 0),
      sharpening: AdjustmentPipelineService.clampFinite(input.sharpening, 0, 100, 0),
      noiseReduction: AdjustmentPipelineService.clampFinite(input.noiseReduction, 0, 100, 0),
      vignette: AdjustmentPipelineService.clampFinite(input.vignette, -100, 100, 0),
      toneCurve: input.toneModelVersion === 2
        ? normalizePhotographicMasterCurve(AdjustmentPipelineService.normalizeCurve(input.toneCurve))
        : AdjustmentPipelineService.normalizeCurve(input.toneCurve),
      rgbCurves: AdjustmentPipelineService.normalizeRgbCurves(input.rgbCurves),
      colorGrading: AdjustmentPipelineService.normalizeColorGrading(input.colorGrading),
      hsl: AdjustmentPipelineService.normalizeHsl(input.hsl)
    };
  }

  /** 重置数值不代表迁移引擎；统一保留明暗、空间与 HSL 版本，防止调用方漏传。 */
  static neutralAdjustmentsForLayer(layer: EditorLayer): LayerAdjustments {
    const recipe = AdjustmentPipelineService.fromLayer(layer);
    return AdjustmentPipelineService.defaultAdjustments(recipe.toneModelVersion, recipe.spatialModelVersion,
      recipe.hslModelVersion);
  }

  // 从新结构读取；旧项目没有 adjustments 时，以原 flat 字段迁移，确保历史配方外观不丢失。
  static fromLayer(layer: EditorLayer): LayerAdjustments {
    if (layer.adjustments !== undefined) {
      return AdjustmentPipelineService.normalizeAdjustments(layer.adjustments);
    }
    const migrated = AdjustmentPipelineService.defaultAdjustments();
    migrated.toneModelVersion = 1;
    migrated.spatialModelVersion = 1;
    migrated.hslModelVersion = 1;
    migrated.exposure = layer.exposure === undefined ? 0 : layer.exposure;
    migrated.contrast = layer.contrast === undefined ? 0 : layer.contrast;
    migrated.temperature = layer.temperature === undefined ? 0 : layer.temperature;
    migrated.tint = layer.tint === undefined ? 0 : layer.tint;
    migrated.saturation = layer.saturation === undefined ? 0 : layer.saturation;
    return AdjustmentPipelineService.normalizeAdjustments(migrated);
  }

  static isNeutral(layer: EditorLayer): boolean {
    return AdjustmentPipelineService.isBaseAdjustmentsNeutral(layer) &&
      !CubeLutRenderService.isEnabled(layer.lut) &&
      !AdjustmentPipelineService.hasLandscapeEffects(layer);
  }

  /**
   * 拖动与提交均经过统一像素管线；只允许预览尺寸不同，不能换用编码空间的近似滤镜。
   * 交互草稿由协调器 latest-only 合帧，松手再后台精确化。
   */
  static requiresRasterPreview(layer: EditorLayer): boolean {
    return !AdjustmentPipelineService.isBaseAdjustmentsNeutral(layer) ||
      CubeLutRenderService.isEnabled(layer.lut) ||
      AdjustmentPipelineService.hasLandscapeEffects(layer);
  }

  private static isBaseAdjustmentsNeutral(layer: EditorLayer): boolean {
    const adjustments = AdjustmentPipelineService.fromLayer(layer);
    return !AdjustmentPipelineService.hasGlobalAdjustments(layer) &&
      !AdjustmentPipelineService.hasSpatialAdjustments(adjustments);
  }

  private static hasGlobalAdjustments(layer: EditorLayer): boolean {
    const adjustments = AdjustmentPipelineService.fromLayer(layer);
    if (Math.abs(adjustments.exposure) >= EPSILON || Math.abs(adjustments.contrast) >= EPSILON ||
      Math.abs(adjustments.highlights) >= EPSILON || Math.abs(adjustments.shadows) >= EPSILON ||
      Math.abs(adjustments.whites) >= EPSILON || Math.abs(adjustments.blacks) >= EPSILON ||
      Math.abs(adjustments.temperature) >= EPSILON || Math.abs(adjustments.tint) >= EPSILON ||
      Math.abs(adjustments.vibrance) >= EPSILON || Math.abs(adjustments.saturation) >= EPSILON ||
      Math.abs(adjustments.dehaze) >= EPSILON || Math.abs(adjustments.vignette) >= EPSILON ||
      Math.abs(layer.brightness === undefined ? 0 : layer.brightness) >= EPSILON) {
      return true;
    }
    if (!AdjustmentPipelineService.isLinearCurve(adjustments.toneCurve) ||
      !isAdjustmentRgbCurvesNeutral(adjustments.rgbCurves) ||
      !isThreeWayColorGradingNeutral(adjustments.colorGrading)) {
      return true;
    }
    return !AdjustmentPipelineService.isNeutralHsl(adjustments.hsl);
  }

  private static hasSpatialAdjustments(adjustments: LayerAdjustments): boolean {
    return Math.abs(adjustments.texture) >= EPSILON || Math.abs(adjustments.clarity) >= EPSILON ||
      adjustments.sharpening >= EPSILON || adjustments.noiseReduction >= EPSILON;
  }

  static async applyToPixels(
    pixels: Uint8Array,
    width: number,
    height: number,
    layer: EditorLayer,
    checkpoint?: AdjustmentPipelineCheckpoint,
    yieldBetweenRows: boolean = true,
    options?: AdjustmentPipelineExecutionOptions
  ): Promise<void> {
    if (width < 1 || height < 1 || pixels.length !== width * height * 4) {
      throw new Error('精调像素缓冲区尺寸无效');
    }
    if (AdjustmentPipelineService.isNeutral(layer)) {
      return;
    }

    AdjustmentPipelineService.runCheckpoint(checkpoint);
    await AdjustmentPipelineService.applyGlobalStage(
      pixels, width, height, layer, checkpoint, yieldBetweenRows, options
    );
    await AdjustmentPipelineService.applyAfterGlobalStage(
      pixels, width, height, layer, checkpoint, yieldBetweenRows, options
    );
  }

  /** 可缓存的第一阶段：线性光全局调整、HSL、分级与高精度曲线。 */
  static async applyGlobalStage(pixels: Uint8Array, width: number, height: number,
    layer: EditorLayer, checkpoint?: AdjustmentPipelineCheckpoint,
    yieldBetweenRows: boolean = true,
    options?: AdjustmentPipelineExecutionOptions): Promise<LuminanceHistogram | undefined> {
    if (!AdjustmentPipelineService.hasGlobalAdjustments(layer)) return undefined;
    const adjustments = AdjustmentPipelineService.fromLayer(layer);
    const legacyBrightness = AdjustmentPipelineService.clampFinite(
      layer.brightness === undefined ? 0 : layer.brightness, -100, 100, 0
    );
    if (AdjustmentPipelineService.supportsNativeBasicGlobalStage(adjustments)) {
      AdjustmentPipelineService.runCheckpoint(checkpoint);
      const histogram = NativeAdjustmentRenderService.applyBasic(pixels, width, height, layer, adjustments);
      AdjustmentPipelineService.runCheckpoint(checkpoint);
      return histogram;
    }
    await AdjustmentPipelineService.applyGlobalAdjustments(
      pixels, width, height, adjustments, legacyBrightness, checkpoint, yieldBetweenRows, options
    );
    return undefined;
  }

  private static supportsNativeBasicGlobalStage(adjustments: LayerAdjustments): boolean {
    return (adjustments.toneModelVersion === 2 || Math.abs(adjustments.dehaze) < EPSILON) &&
      Math.abs(adjustments.vignette) < EPSILON &&
      (adjustments.toneModelVersion === 2 || AdjustmentPipelineService.isLinearCurve(adjustments.toneCurve)) &&
      isAdjustmentRgbCurvesNeutral(adjustments.rgbCurves) &&
      isThreeWayColorGradingNeutral(adjustments.colorGrading) &&
      AdjustmentPipelineService.isNeutralHsl(adjustments.hsl);
  }

  /** 缓存命中后只执行空间滤镜和 LUT，避免重复计算未变化的上游节点。 */
  static async applyAfterGlobalStage(pixels: Uint8Array, width: number, height: number,
    layer: EditorLayer, checkpoint?: AdjustmentPipelineCheckpoint,
    yieldBetweenRows: boolean = true, options?: AdjustmentPipelineExecutionOptions): Promise<void> {
    const adjustments = AdjustmentPipelineService.fromLayer(layer);
    if (AdjustmentPipelineService.hasSpatialAdjustments(adjustments)) {
      await AdjustmentPipelineService.applySpatialAdjustments(
        pixels, width, height, adjustments, checkpoint, yieldBetweenRows,
        options?.spatialScale === undefined ? photographicSpatialScale(width, height) : options.spatialScale
      );
    }
    if (CubeLutRenderService.isEnabled(layer.lut)) {
      await CubeLutRenderService.applyToPixels(pixels, width, height, layer.lut, checkpoint);
    }
    await AdjustmentPipelineService.applyLandscapeEffects(
      pixels, width, height, layer, checkpoint, yieldBetweenRows,
      options?.spatialScale === undefined ? photographicSpatialScale(width, height) : options.spatialScale
    );
  }

  static hasAfterGlobalAdjustments(layer: EditorLayer): boolean {
    return AdjustmentPipelineService.hasSpatialAdjustments(
      AdjustmentPipelineService.fromLayer(layer)
    ) || CubeLutRenderService.isEnabled(layer.lut) ||
      AdjustmentPipelineService.hasLandscapeEffects(layer);
  }

  private static hasLandscapeEffects(layer: EditorLayer): boolean {
    return normalizeLandscapeEffectStrength(layer.glow === undefined ? 0 : layer.glow) > 0.01 ||
      normalizeLandscapeEffectStrength(
        layer.highlightBloom === undefined ? 0 : layer.highlightBloom
      ) > 0.01 ||
      normalizeLandscapeEffectStrength(
        layer.gradientSmoothing === undefined ? 0 : layer.gradientSmoothing
      ) > 0.01;
  }

  /**
   * 风光光效是调整管线的正式末级节点。精确预览和导出都只能调用这里，避免 ArkUI
   * 代理与成片各自维护一套柔光、高光扩散和渐变平滑算法。
   */
  private static async applyLandscapeEffects(
    pixels: Uint8Array,
    width: number,
    height: number,
    layer: EditorLayer,
    checkpoint?: AdjustmentPipelineCheckpoint,
    yieldBetweenRows: boolean = true,
    spatialScale: number = photographicSpatialScale(width, height)
  ): Promise<void> {
    const smoothing = normalizeLandscapeEffectStrength(
      layer.gradientSmoothing === undefined ? 0 : layer.gradientSmoothing
    );
    if (smoothing > 0.01) {
      await AdjustmentPipelineService.applyGradientSmoothing(
        pixels, width, height, smoothing, checkpoint, yieldBetweenRows, spatialScale
      );
    }
    const glow = normalizeLandscapeEffectStrength(layer.glow === undefined ? 0 : layer.glow);
    if (glow > 0.01) {
      await AdjustmentPipelineService.applySoftGlow(
        pixels, width, height, glow, checkpoint, yieldBetweenRows, spatialScale
      );
    }
    const bloom = normalizeLandscapeEffectStrength(
      layer.highlightBloom === undefined ? 0 : layer.highlightBloom
    );
    if (bloom > 0.01) {
      await AdjustmentPipelineService.applyHighlightBloom(
        pixels, width, height, bloom, checkpoint, yieldBetweenRows, spatialScale
      );
    }
  }

  private static async applyGradientSmoothing(
    pixels: Uint8Array, width: number, height: number, strength: number,
    checkpoint?: AdjustmentPipelineCheckpoint, yieldBetweenRows: boolean = true,
    spatialScale: number = photographicSpatialScale(width, height)
  ): Promise<void> {
    const work = await AdjustmentPipelineService.createLandscapeWorkRaster(
      pixels, width, height, spatialScale, -1, checkpoint, yieldBetweenRows
    );
    const radius = AdjustmentPipelineService.landscapeWorkRadius(1, spatialScale, work.sourceScale);
    const luminanceSpread = await AdjustmentPipelineService.createLandscapeLuminanceSpread(
      work, radius, checkpoint, yieldBetweenRows
    );
    await AdjustmentPipelineService.blurLandscapeWorkRaster(
      work, radius, checkpoint, yieldBetweenRows
    );
    const sample: number[] = [0, 0, 0, 0];
    for (let y = 0; y < height; y += 1) {
      for (let x = 0; x < width; x += 1) {
        const offset = (y * width + x) * 4;
        if (pixels[offset + 3] === 0) continue;
        AdjustmentPipelineService.sampleLandscapeWorkRaster(work, x, y, width, height, sample);
        if (sample[3] <= 0) continue;
        const spread = AdjustmentPipelineService.sampleLandscapeScalar(
          luminanceSpread, work.width, work.height, x, y, width, height
        );
        const mix = gradientSmoothingWeight(spread, strength);
        if (mix <= 0) continue;
        const dither = gradientDither(x, y, strength);
        for (let channel = 0; channel < 3; channel += 1) {
          pixels[offset + channel] = AdjustmentPipelineService.clampChannel(
            pixels[offset + channel] + (sample[channel] - pixels[offset + channel]) * mix + dither
          );
        }
      }
      await AdjustmentPipelineService.cooperate(y, checkpoint, yieldBetweenRows);
    }
  }

  private static async applyHighlightBloom(
    pixels: Uint8Array, width: number, height: number, strength: number,
    checkpoint?: AdjustmentPipelineCheckpoint, yieldBetweenRows: boolean = true,
    spatialScale: number = photographicSpatialScale(width, height)
  ): Promise<void> {
    const referenceRadius = Math.max(1, Math.min(10, Math.round(1 + strength / 12)));
    const work = await AdjustmentPipelineService.createLandscapeWorkRaster(
      pixels, width, height, spatialScale, strength, checkpoint, yieldBetweenRows
    );
    const radius = AdjustmentPipelineService.landscapeWorkRadius(
      referenceRadius, spatialScale, work.sourceScale
    );
    await AdjustmentPipelineService.blurLandscapeWorkRaster(
      work, radius, checkpoint, yieldBetweenRows
    );
    const sample: number[] = [0, 0, 0, 0];
    for (let y = 0; y < height; y += 1) {
      for (let x = 0; x < width; x += 1) {
        const offset = (y * width + x) * 4;
        if (pixels[offset + 3] === 0) continue;
        AdjustmentPipelineService.sampleLandscapeWorkRaster(work, x, y, width, height, sample);
        if (sample[3] <= 0) continue;
        for (let channel = 0; channel < 3; channel += 1) {
          const base = pixels[offset + channel];
          const blurredHighlight = Math.min(255, sample[channel]);
          pixels[offset + channel] = AdjustmentPipelineService.clampChannel(
            255 - ((255 - base) * (255 - blurredHighlight)) / 255
          );
        }
      }
      await AdjustmentPipelineService.cooperate(y, checkpoint, yieldBetweenRows);
    }
  }

  private static async applySoftGlow(
    pixels: Uint8Array, width: number, height: number, strength: number,
    checkpoint?: AdjustmentPipelineCheckpoint, yieldBetweenRows: boolean = true,
    spatialScale: number = photographicSpatialScale(width, height)
  ): Promise<void> {
    const referenceRadius = Math.max(1, Math.min(8, Math.round(strength / 14)));
    const mix = Math.min(0.42, strength / 240);
    const work = await AdjustmentPipelineService.createLandscapeWorkRaster(
      pixels, width, height, spatialScale, -1, checkpoint, yieldBetweenRows
    );
    const radius = AdjustmentPipelineService.landscapeWorkRadius(
      referenceRadius, spatialScale, work.sourceScale
    );
    await AdjustmentPipelineService.blurLandscapeWorkRaster(
      work, radius, checkpoint, yieldBetweenRows
    );
    const sample: number[] = [0, 0, 0, 0];
    for (let y = 0; y < height; y += 1) {
      for (let x = 0; x < width; x += 1) {
        const offset = (y * width + x) * 4;
        if (pixels[offset + 3] === 0) continue;
        AdjustmentPipelineService.sampleLandscapeWorkRaster(work, x, y, width, height, sample);
        if (sample[3] <= 0) continue;
        for (let channel = 0; channel < 3; channel += 1) {
          const blurred = sample[channel];
          const screened = 255 - ((255 - pixels[offset + channel]) * (255 - blurred)) / 255;
          pixels[offset + channel] = AdjustmentPipelineService.clampChannel(
            pixels[offset + channel] + (screened - pixels[offset + channel]) * mix
          );
        }
      }
      await AdjustmentPipelineService.cooperate(y, checkpoint, yieldBetweenRows);
    }
  }

  /**
   * 大图先以 1024px 长边建立预乘 RGBA 工作栅格，再做密集二维模糊；这使半径随输出
   * 分辨率一致增长，同时把额外工作内存限制在约 32MiB，而不是复制一张 50MP 图像。
   */
  private static async createLandscapeWorkRaster(
    pixels: Uint8Array, width: number, height: number, spatialScale: number, bloomStrength: number,
    checkpoint?: AdjustmentPipelineCheckpoint, yieldBetweenRows: boolean = true
  ): Promise<LandscapeWorkRaster> {
    const requestedScale = Number.isFinite(spatialScale) ? Math.max(1, spatialScale) : 1;
    const workWidth = Math.max(1, Math.round(width / requestedScale));
    const workHeight = Math.max(1, Math.round(height / requestedScale));
    const data = new Float32Array(workWidth * workHeight * 4);
    const sourceScale = Math.max(width / workWidth, height / workHeight);
    for (let workY = 0; workY < workHeight; workY += 1) {
      const top = Math.floor(workY * height / workHeight);
      const bottom = Math.max(top + 1, Math.floor((workY + 1) * height / workHeight));
      for (let workX = 0; workX < workWidth; workX += 1) {
        const left = Math.floor(workX * width / workWidth);
        const right = Math.max(left + 1, Math.floor((workX + 1) * width / workWidth));
        let red = 0;
        let green = 0;
        let blue = 0;
        let alpha = 0;
        let count = 0;
        for (let sourceY = top; sourceY < Math.min(height, bottom); sourceY += 1) {
          for (let sourceX = left; sourceX < Math.min(width, right); sourceX += 1) {
            const offset = (sourceY * width + sourceX) * 4;
            const coverage = pixels[offset + 3] / 255;
            count += 1;
            if (coverage <= 0) continue;
            const effectWeight = bloomStrength < 0 ? 1 : highlightBloomWeight(
              pixels[offset], pixels[offset + 1], pixels[offset + 2], bloomStrength
            );
            red += pixels[offset] * coverage * effectWeight;
            green += pixels[offset + 1] * coverage * effectWeight;
            blue += pixels[offset + 2] * coverage * effectWeight;
            alpha += coverage;
          }
        }
        const target = (workY * workWidth + workX) * 4;
        const divisor = Math.max(1, count);
        data[target] = red / divisor;
        data[target + 1] = green / divisor;
        data[target + 2] = blue / divisor;
        data[target + 3] = alpha / divisor;
      }
      await AdjustmentPipelineService.cooperate(workY, checkpoint, yieldBetweenRows);
    }
    return { data, width: workWidth, height: workHeight, sourceScale };
  }

  private static landscapeWorkRadius(referenceRadius: number, spatialScale: number,
    sourceScale: number): number {
    const fullRadius = landscapeEffectPixelRadius(referenceRadius, spatialScale);
    return Math.max(1, Math.round(fullRadius / Math.max(1, sourceScale)));
  }

  /** 可分离盒式滤波使用完整二维邻域；预乘颜色与 alpha 一起滤波，透明隐藏 RGB 不参与。 */
  private static async blurLandscapeWorkRaster(work: LandscapeWorkRaster, radius: number,
    checkpoint?: AdjustmentPipelineCheckpoint, yieldBetweenRows: boolean = true): Promise<void> {
    const width = work.width;
    const height = work.height;
    const span = radius * 2 + 1;
    const horizontal = new Float32Array(work.data.length);
    for (let y = 0; y < height; y += 1) {
      for (let channel = 0; channel < 4; channel += 1) {
        let sum = 0;
        for (let offset = -radius; offset <= radius; offset += 1) {
          const sampleX = Math.max(0, Math.min(width - 1, offset));
          sum += work.data[(y * width + sampleX) * 4 + channel];
        }
        for (let x = 0; x < width; x += 1) {
          horizontal[(y * width + x) * 4 + channel] = sum / span;
          const removeX = Math.max(0, Math.min(width - 1, x - radius));
          const addX = Math.max(0, Math.min(width - 1, x + radius + 1));
          sum += work.data[(y * width + addX) * 4 + channel] -
            work.data[(y * width + removeX) * 4 + channel];
        }
      }
      await AdjustmentPipelineService.cooperate(y, checkpoint, yieldBetweenRows);
    }
    for (let x = 0; x < width; x += 1) {
      for (let channel = 0; channel < 4; channel += 1) {
        let sum = 0;
        for (let offset = -radius; offset <= radius; offset += 1) {
          const sampleY = Math.max(0, Math.min(height - 1, offset));
          sum += horizontal[(sampleY * width + x) * 4 + channel];
        }
        for (let y = 0; y < height; y += 1) {
          work.data[(y * width + x) * 4 + channel] = sum / span;
          const removeY = Math.max(0, Math.min(height - 1, y - radius));
          const addY = Math.max(0, Math.min(height - 1, y + radius + 1));
          sum += horizontal[(addY * width + x) * 4 + channel] -
            horizontal[(removeY * width + x) * 4 + channel];
        }
      }
      await AdjustmentPipelineService.cooperate(x, checkpoint, yieldBetweenRows);
    }
  }

  private static async createLandscapeLuminanceSpread(work: LandscapeWorkRaster, radius: number,
    checkpoint?: AdjustmentPipelineCheckpoint, yieldBetweenRows: boolean = true): Promise<Float32Array> {
    const result = new Float32Array(work.width * work.height);
    for (let y = 0; y < work.height; y += 1) {
      for (let x = 0; x < work.width; x += 1) {
        let minimum = 255;
        let maximum = 0;
        let visible = false;
        for (let dy = -radius; dy <= radius; dy += 1) {
          const sampleY = Math.max(0, Math.min(work.height - 1, y + dy));
          for (let dx = -radius; dx <= radius; dx += 1) {
            const sampleX = Math.max(0, Math.min(work.width - 1, x + dx));
            const offset = (sampleY * work.width + sampleX) * 4;
            const alpha = work.data[offset + 3];
            if (alpha <= EPSILON) continue;
            visible = true;
            const luminance = (work.data[offset] * 0.2126 + work.data[offset + 1] * 0.7152 +
              work.data[offset + 2] * 0.0722) / alpha;
            minimum = Math.min(minimum, luminance);
            maximum = Math.max(maximum, luminance);
          }
        }
        result[y * work.width + x] = visible ? maximum - minimum : 255;
      }
      await AdjustmentPipelineService.cooperate(y, checkpoint, yieldBetweenRows);
    }
    return result;
  }

  private static sampleLandscapeWorkRaster(work: LandscapeWorkRaster, x: number, y: number,
    sourceWidth: number, sourceHeight: number, target: number[]): void {
    const sampleX = sourceWidth <= 1 ? 0 : x * (work.width - 1) / (sourceWidth - 1);
    const sampleY = sourceHeight <= 1 ? 0 : y * (work.height - 1) / (sourceHeight - 1);
    const left = Math.floor(sampleX);
    const top = Math.floor(sampleY);
    const right = Math.min(work.width - 1, left + 1);
    const bottom = Math.min(work.height - 1, top + 1);
    const xMix = sampleX - left;
    const yMix = sampleY - top;
    for (let channel = 0; channel < 4; channel += 1) {
      const topValue = work.data[(top * work.width + left) * 4 + channel] * (1 - xMix) +
        work.data[(top * work.width + right) * 4 + channel] * xMix;
      const bottomValue = work.data[(bottom * work.width + left) * 4 + channel] * (1 - xMix) +
        work.data[(bottom * work.width + right) * 4 + channel] * xMix;
      target[channel] = topValue * (1 - yMix) + bottomValue * yMix;
    }
    if (target[3] > EPSILON) {
      target[0] /= target[3];
      target[1] /= target[3];
      target[2] /= target[3];
    } else {
      target[0] = 0;
      target[1] = 0;
      target[2] = 0;
    }
  }

  private static sampleLandscapeScalar(values: Float32Array, width: number, height: number,
    x: number, y: number, sourceWidth: number, sourceHeight: number): number {
    const sampleX = sourceWidth <= 1 ? 0 : x * (width - 1) / (sourceWidth - 1);
    const sampleY = sourceHeight <= 1 ? 0 : y * (height - 1) / (sourceHeight - 1);
    const left = Math.floor(sampleX);
    const top = Math.floor(sampleY);
    const right = Math.min(width - 1, left + 1);
    const bottom = Math.min(height - 1, top + 1);
    const xMix = sampleX - left;
    const yMix = sampleY - top;
    const topValue = values[top * width + left] * (1 - xMix) + values[top * width + right] * xMix;
    const bottomValue = values[bottom * width + left] * (1 - xMix) + values[bottom * width + right] * xMix;
    return topValue * (1 - yMix) + bottomValue * yMix;
  }

  private static async cooperate(row: number, checkpoint?: AdjustmentPipelineCheckpoint,
    yieldBetweenRows: boolean = true): Promise<void> {
    if ((row + 1) % ROWS_PER_YIELD !== 0) return;
    AdjustmentPipelineService.runCheckpoint(checkpoint);
    if (yieldBetweenRows) await AdjustmentPipelineService.yieldToUi();
  }

  /** 只含第一阶段参数，用于精确预览的 dirty-from-stage 缓存键。 */
  static globalStageSignature(layer: EditorLayer): string {
    const adjustments = AdjustmentPipelineService.fromLayer(layer);
    return JSON.stringify({
      toneModelVersion: adjustments.toneModelVersion,
      hslModelVersion: adjustments.hslModelVersion,
      exposure: adjustments.exposure, brightness: layer.brightness,
      contrast: adjustments.contrast, highlights: adjustments.highlights,
      shadows: adjustments.shadows, whites: adjustments.whites, blacks: adjustments.blacks,
      temperature: adjustments.temperature, tint: adjustments.tint,
      vibrance: adjustments.vibrance, saturation: adjustments.saturation,
      dehaze: adjustments.dehaze, vignette: adjustments.vignette,
      toneCurve: adjustments.toneCurve, rgbCurves: adjustments.rgbCurves,
      colorGrading: adjustments.colorGrading, hsl: adjustments.hsl
    });
  }

  private static defaultHslChannel(): HslChannelAdjustment {
    return { hue: 0, saturation: 0, luminance: 0 };
  }

  private static identityCurve(): ToneCurvePoint[] {
    return [{ input: 0, output: 0 }, { input: 1, output: 1 }];
  }

  private static defaultRgbCurves(): RgbCurveAdjustments {
    return {
      red: AdjustmentPipelineService.identityCurve(),
      green: AdjustmentPipelineService.identityCurve(),
      blue: AdjustmentPipelineService.identityCurve()
    };
  }

  private static defaultColorGradingZone(): ColorGradingZoneAdjustment {
    return { hue: 0, saturation: 0, luminance: 0 };
  }

  private static defaultColorGrading(): ColorGradingAdjustments {
    return {
      shadows: AdjustmentPipelineService.defaultColorGradingZone(),
      midtones: AdjustmentPipelineService.defaultColorGradingZone(),
      highlights: AdjustmentPipelineService.defaultColorGradingZone(),
      balance: 0,
      blending: 50
    };
  }

  private static normalizeRgbCurves(input: RgbCurveAdjustments): RgbCurveAdjustments {
    if (input === undefined) {
      return AdjustmentPipelineService.defaultRgbCurves();
    }
    return {
      red: AdjustmentPipelineService.normalizeCurve(input.red),
      green: AdjustmentPipelineService.normalizeCurve(input.green),
      blue: AdjustmentPipelineService.normalizeCurve(input.blue)
    };
  }

  private static normalizeColorGrading(input: ColorGradingAdjustments): ColorGradingAdjustments {
    if (input === undefined) {
      return AdjustmentPipelineService.defaultColorGrading();
    }
    return {
      shadows: AdjustmentPipelineService.normalizeColorGradingZone(input.shadows),
      midtones: AdjustmentPipelineService.normalizeColorGradingZone(input.midtones),
      highlights: AdjustmentPipelineService.normalizeColorGradingZone(input.highlights),
      balance: AdjustmentPipelineService.clampFinite(input.balance, -100, 100, 0),
      blending: AdjustmentPipelineService.clampFinite(input.blending, 0, 100, 50)
    };
  }

  private static normalizeColorGradingZone(input: ColorGradingZoneAdjustment): ColorGradingZoneAdjustment {
    if (input === undefined) {
      return AdjustmentPipelineService.defaultColorGradingZone();
    }
    return {
      hue: AdjustmentPipelineService.normalizeHue(input.hue),
      saturation: AdjustmentPipelineService.clampFinite(input.saturation, 0, 100, 0),
      luminance: AdjustmentPipelineService.clampFinite(input.luminance, -100, 100, 0)
    };
  }

  private static normalizeHue(value: number): number {
    if (!Number.isFinite(value)) {
      return 0;
    }
    const normalized = value % 360;
    return normalized < 0 ? normalized + 360 : normalized;
  }

  private static defaultHsl(): HslAdjustments {
    return {
      red: AdjustmentPipelineService.defaultHslChannel(),
      orange: AdjustmentPipelineService.defaultHslChannel(),
      yellow: AdjustmentPipelineService.defaultHslChannel(),
      green: AdjustmentPipelineService.defaultHslChannel(),
      aqua: AdjustmentPipelineService.defaultHslChannel(),
      blue: AdjustmentPipelineService.defaultHslChannel(),
      purple: AdjustmentPipelineService.defaultHslChannel(),
      magenta: AdjustmentPipelineService.defaultHslChannel()
    };
  }

  private static normalizeHsl(input: HslAdjustments): HslAdjustments {
    if (input === undefined) {
      return AdjustmentPipelineService.defaultHsl();
    }
    return {
      red: AdjustmentPipelineService.normalizeHslChannel(input.red),
      orange: AdjustmentPipelineService.normalizeHslChannel(input.orange),
      yellow: AdjustmentPipelineService.normalizeHslChannel(input.yellow),
      green: AdjustmentPipelineService.normalizeHslChannel(input.green),
      aqua: AdjustmentPipelineService.normalizeHslChannel(input.aqua),
      blue: AdjustmentPipelineService.normalizeHslChannel(input.blue),
      purple: AdjustmentPipelineService.normalizeHslChannel(input.purple),
      magenta: AdjustmentPipelineService.normalizeHslChannel(input.magenta)
    };
  }

  private static normalizeHslChannel(input: HslChannelAdjustment): HslChannelAdjustment {
    if (input === undefined) {
      return AdjustmentPipelineService.defaultHslChannel();
    }
    return {
      hue: AdjustmentPipelineService.clampFinite(input.hue, -180, 180, 0),
      saturation: AdjustmentPipelineService.clampFinite(input.saturation, -100, 100, 0),
      luminance: AdjustmentPipelineService.clampFinite(input.luminance, -100, 100, 0)
    };
  }

  private static normalizeCurve(input: ToneCurvePoint[]): ToneCurvePoint[] {
    const copied: ToneCurvePoint[] = [];
    if (input !== undefined) {
      const limit = Math.min(16, input.length);
      for (let index = 0; index < limit; index += 1) {
        const point = input[index];
        if (point !== undefined && Number.isFinite(point.input) && Number.isFinite(point.output)) {
          copied.push({
            input: AdjustmentPipelineService.clamp(point.input, 0, 1),
            output: AdjustmentPipelineService.clamp(point.output, 0, 1)
          });
        }
      }
    }
    copied.sort((left: ToneCurvePoint, right: ToneCurvePoint): number => left.input - right.input);
    const normalized: ToneCurvePoint[] = [];
    for (let index = 0; index < copied.length; index += 1) {
      const point = copied[index];
      if (normalized.length > 0 && Math.abs(normalized[normalized.length - 1].input - point.input) < 0.0001) {
        normalized[normalized.length - 1] = point;
      } else {
        normalized.push(point);
      }
    }
    if (normalized.length === 0 || normalized[0].input > 0.0001) {
      normalized.splice(0, 0, { input: 0, output: 0 });
    } else {
      normalized[0] = { input: 0, output: normalized[0].output };
    }
    if (normalized[normalized.length - 1].input < 0.9999) {
      normalized.push({ input: 1, output: 1 });
    } else {
      const last = normalized[normalized.length - 1];
      normalized[normalized.length - 1] = { input: 1, output: last.output };
    }
    return normalized;
  }

  private static isLinearCurve(curve: ToneCurvePoint[]): boolean {
    return isAdjustmentCurveIdentity(curve);
  }

  private static isNeutralHsl(hsl: HslAdjustments): boolean {
    return AdjustmentPipelineService.isNeutralHslChannel(hsl.red) &&
      AdjustmentPipelineService.isNeutralHslChannel(hsl.orange) &&
      AdjustmentPipelineService.isNeutralHslChannel(hsl.yellow) &&
      AdjustmentPipelineService.isNeutralHslChannel(hsl.green) &&
      AdjustmentPipelineService.isNeutralHslChannel(hsl.aqua) &&
      AdjustmentPipelineService.isNeutralHslChannel(hsl.blue) &&
      AdjustmentPipelineService.isNeutralHslChannel(hsl.purple) &&
      AdjustmentPipelineService.isNeutralHslChannel(hsl.magenta);
  }

  private static isNeutralHslChannel(channel: HslChannelAdjustment): boolean {
    return Math.abs(channel.hue) < EPSILON && Math.abs(channel.saturation) < EPSILON &&
      Math.abs(channel.luminance) < EPSILON;
  }

  private static async applyGlobalAdjustments(
    pixels: Uint8Array,
    width: number,
    height: number,
    adjustments: LayerAdjustments,
    legacyBrightness: number,
    checkpoint?: AdjustmentPipelineCheckpoint,
    yieldBetweenRows: boolean = true,
    options?: AdjustmentPipelineExecutionOptions
  ): Promise<void> {
    const toneInput: AdjustmentGlobalToneInput = {
      exposure: adjustments.exposure,
      contrast: adjustments.contrast,
      highlights: adjustments.highlights,
      shadows: adjustments.shadows,
      whites: adjustments.whites,
      blacks: adjustments.blacks,
      temperature: adjustments.temperature,
      tint: adjustments.tint,
      vibrance: adjustments.vibrance,
      saturation: adjustments.saturation,
      dehaze: adjustments.dehaze,
      brightness: legacyBrightness
    };
    const photographic = adjustments.toneModelVersion === 2;
    const globalToneKernel = createAdjustmentGlobalToneKernel(toneInput);
    const photographicKernel = photographic ? createPhotographicToneKernel(toneInput) : undefined;
    const curve = photographic ? createPhotographicCurveLut(adjustments.toneCurve)
      : createAdjustmentCurveLutFloat(adjustments.toneCurve);
    const hasMasterCurve = !AdjustmentPipelineService.isLinearCurve(adjustments.toneCurve);
    const redCurve = createAdjustmentCurveLutFloat(adjustments.rgbCurves.red);
    const greenCurve = createAdjustmentCurveLutFloat(adjustments.rgbCurves.green);
    const blueCurve = createAdjustmentCurveLutFloat(adjustments.rgbCurves.blue);
    const hasHsl = !AdjustmentPipelineService.isNeutralHsl(adjustments.hsl);
    const hslChannels = AdjustmentPipelineService.hslChannels(adjustments.hsl);
    const hasColorGrading = !isThreeWayColorGradingNeutral(adjustments.colorGrading);
    const hslResult: number[] = [0, 0, 0];
    const hslMix: number[] = [0, 0, 0];
    const gradingResult: number[] = [0, 0, 0];
    const gradingWeights: number[] = [0, 0, 0];
    const gradingHueVector: number[] = [0, 0, 0];
    const globalToneResult: number[] = [0, 0, 0];
    const srgbToLinear = createSrgbToLinearByteLut();
    const linearToSrgb = createLinearToSrgbLut();

    const tiles: AdjustmentTile[] = createAdjustmentTilePlan(
      width, height, options === undefined || options.tileSize === undefined ? 128 : options.tileSize,
      options === undefined ? undefined : options.priorityRegion
    );
    for (let tileIndex = 0; tileIndex < tiles.length; tileIndex += 1) {
      const tile = tiles[tileIndex];
      const endY = tile.y + tile.height;
      const endX = tile.x + tile.width;
      for (let y = tile.y; y < endY; y += 1) {
        for (let x = tile.x; x < endX; x += 1) {
        const offset = (y * width + x) * 4;
        let red = srgbToLinear[pixels[offset]];
        let green = srgbToLinear[pixels[offset + 1]];
        let blue = srgbToLinear[pixels[offset + 2]];

        if (photographicKernel !== undefined) {
          applyPhotographicTone(red, green, blue, photographicKernel, globalToneResult);
          // v2 主曲线的横轴为 sRGB 编码亮度；只映射 Y，再按共同增益重建 RGB。
          // 主曲线在有意改变颜色的 HSL、分级和 RGB 通道曲线之前执行。
          if (hasMasterCurve) {
            const luminance = globalToneResult[0] * 0.2126 + globalToneResult[1] * 0.7152 +
              globalToneResult[2] * 0.0722;
            const encoded = sampleAdjustmentCurveLut(linearToSrgb, luminance);
            const target = srgbToLinearChannel(sampleAdjustmentCurveLut(curve, encoded));
            remapPhotographicLuminance(globalToneResult[0], globalToneResult[1], globalToneResult[2],
              target, globalToneResult);
          }
        } else {
          applyAdjustmentGlobalTone(red, green, blue, globalToneKernel, globalToneResult);
        }
        // 此处输入是已显影的 SDR sRGB；不是 RAW/HDR 传感器数据或任意工作色域。
        red = sampleAdjustmentCurveLutExtended(linearToSrgb, globalToneResult[0]);
        green = sampleAdjustmentCurveLutExtended(linearToSrgb, globalToneResult[1]);
        blue = sampleAdjustmentCurveLutExtended(linearToSrgb, globalToneResult[2]);

        if (hasHsl) {
          AdjustmentPipelineService.applyHsl(red, green, blue, adjustments.hsl, hslResult, hslMix,
            adjustments.hslModelVersion, hslChannels);
          red = hslResult[0];
          green = hslResult[1];
          blue = hslResult[2];
        }

        if (hasColorGrading) {
          applyThreeWayColorGrading(
            red, green, blue, adjustments.colorGrading, gradingResult, gradingWeights, gradingHueVector
          );
          red = gradingResult[0];
          green = gradingResult[1];
          blue = gradingResult[2];
        }

        red = sampleAdjustmentCurveLutExtended(redCurve, photographic ? red : sampleAdjustmentCurveLutExtended(curve, red));
        green = sampleAdjustmentCurveLutExtended(greenCurve, photographic ? green : sampleAdjustmentCurveLutExtended(curve, green));
        blue = sampleAdjustmentCurveLutExtended(blueCurve, photographic ? blue : sampleAdjustmentCurveLutExtended(curve, blue));

        if (Math.abs(adjustments.vignette) >= EPSILON) {
          const normalizedX = width <= 1 ? 0 : (x / (width - 1) - 0.5) * 2;
          const normalizedY = height <= 1 ? 0 : (y / (height - 1) - 0.5) * 2;
          const radius = Math.min(1, Math.sqrt(normalizedX * normalizedX + normalizedY * normalizedY));
          const edge = Math.pow(radius, 2.2);
          const vignetteGain = Math.max(0.05, 1 + adjustments.vignette / 100 * edge * 0.78);
          red *= vignetteGain;
          green *= vignetteGain;
          blue *= vignetteGain;
        }

        pixels[offset] = AdjustmentPipelineService.clampChannel(red * 255);
        pixels[offset + 1] = AdjustmentPipelineService.clampChannel(green * 255);
        pixels[offset + 2] = AdjustmentPipelineService.clampChannel(blue * 255);
        }
      }
      AdjustmentPipelineService.runCheckpoint(checkpoint);
      if (yieldBetweenRows) {
        await AdjustmentPipelineService.yieldToUi();
      }
    }
  }

  private static applyHsl(
    red: number,
    green: number,
    blue: number,
    hsl: HslAdjustments,
    result: number[],
    mixResult: number[],
    modelVersion: number = 1,
    preparedChannels?: HslChannelAdjustment[]
  ): void {
    const maximum = Math.max(red, green, blue);
    const minimum = Math.min(red, green, blue);
    let hue = 0;
    let saturation = 0;
    const luminance = (maximum + minimum) / 2;
    const delta = maximum - minimum;
    if (delta > EPSILON) {
      saturation = delta / (1 - Math.abs(2 * luminance - 1));
      if (maximum === red) {
        hue = 60 * (((green - blue) / delta) % 6);
      } else if (maximum === green) {
        hue = 60 * ((blue - red) / delta + 2);
      } else {
        hue = 60 * ((red - green) / delta + 4);
      }
      if (hue < 0) {
        hue += 360;
      }
    }
    AdjustmentPipelineService.resolveHslMix(hue, hsl, mixResult, preparedChannels);
    // 灰阶没有可定义的色相；接近灰阶时色相易受量化噪声支配，不能突然套入红色段。
    // 以编码 SDR 色度 0..4% 的 smoothstep 渐入，全彩区域保持原强度，两端一阶导数为零。
    const chroma = AdjustmentPipelineService.clamp(delta / 0.04, 0, 1);
    const weight = modelVersion === 2 ? chroma * chroma * (3 - 2 * chroma) : 1;
    const shiftedHue = (hue + mixResult[0] * weight + 360) % 360;
    const shiftedSaturation = AdjustmentPipelineService.clamp(saturation * (1 + mixResult[1] * weight / 100), 0, 1);
    const shiftedLuminance = AdjustmentPipelineService.clamp(luminance + mixResult[2] * weight / 100 * 0.5, 0, 1);
    AdjustmentPipelineService.hslToRgb(shiftedHue, shiftedSaturation, shiftedLuminance, result);
  }

  // 相邻色段使用三角权重平滑混合，避免 HSL 八分区产生可见色带。
  private static resolveHslMix(hue: number, hsl: HslAdjustments, result: number[],
    preparedChannels?: HslChannelAdjustment[]): void {
    const centers = AdjustmentPipelineService.HSL_HUE_CENTERS;
    const channels = preparedChannels === undefined ? AdjustmentPipelineService.hslChannels(hsl) : preparedChannels;
    let total = 0;
    let hueShift = 0;
    let saturationShift = 0;
    let luminanceShift = 0;
    for (let index = 0; index < centers.length; index += 1) {
      let distance = Math.abs(hue - centers[index]);
      distance = Math.min(distance, 360 - distance);
      const weight = Math.max(0, 1 - distance / 52.5);
      if (weight > 0) {
        total += weight;
        hueShift += channels[index].hue * weight;
        saturationShift += channels[index].saturation * weight;
        luminanceShift += channels[index].luminance * weight;
      }
    }
    if (total <= EPSILON) {
      result[0] = 0;
      result[1] = 0;
      result[2] = 0;
      return;
    }
    result[0] = hueShift / total;
    result[1] = saturationShift / total;
    result[2] = luminanceShift / total;
  }

  /** 通道引用每帧只建一次；百万像素热循环不再逐点分配两个八项数组。 */
  private static hslChannels(hsl: HslAdjustments): HslChannelAdjustment[] {
    return [hsl.red, hsl.orange, hsl.yellow, hsl.green, hsl.aqua, hsl.blue, hsl.purple, hsl.magenta];
  }

  private static hslToRgb(hue: number, saturation: number, luminance: number, result: number[]): void {
    const chroma = (1 - Math.abs(2 * luminance - 1)) * saturation;
    const hueSection = hue / 60;
    const x = chroma * (1 - Math.abs((hueSection % 2) - 1));
    let red = 0;
    let green = 0;
    let blue = 0;
    if (hueSection < 1) {
      red = chroma;
      green = x;
    } else if (hueSection < 2) {
      red = x;
      green = chroma;
    } else if (hueSection < 3) {
      green = chroma;
      blue = x;
    } else if (hueSection < 4) {
      green = x;
      blue = chroma;
    } else if (hueSection < 5) {
      red = x;
      blue = chroma;
    } else {
      red = chroma;
      blue = x;
    }
    const match = luminance - chroma / 2;
    result[0] = red + match;
    result[1] = green + match;
    result[2] = blue + match;
  }

  private static async applySpatialAdjustments(
    pixels: Uint8Array,
    width: number,
    height: number,
    adjustments: LayerAdjustments,
    checkpoint?: AdjustmentPipelineCheckpoint,
    yieldBetweenRows: boolean = true,
    spatialScale: number = 1
  ): Promise<void> {
    if (adjustments.spatialModelVersion === 2) {
      AdjustmentPipelineService.runCheckpoint(checkpoint);
      // 原创同核下沉原生行批执行；保留取消点，失败或取消时也必须释放持有源缓冲的句柄。
      const handle = NativeAdjustmentRenderService.createSpatial(pixels, width, height, adjustments, spatialScale);
      try {
        let completed = false;
        while (!completed) {
          AdjustmentPipelineService.runCheckpoint(checkpoint);
          completed = NativeAdjustmentRenderService.renderSpatialRows(handle, ROWS_PER_YIELD);
          if (!completed && yieldBetweenRows) await AdjustmentPipelineService.yieldToUi();
        }
        AdjustmentPipelineService.runCheckpoint(checkpoint);
      } finally {
        NativeAdjustmentRenderService.disposeSpatial(handle);
      }
      return;
    }
    const radius = adjustments.noiseReduction > 55 || Math.abs(adjustments.clarity) > 55 ? 2 : 1;
    const ringSize = radius * 2 + 1;
    const rowBytes = width * 4;
    const sourceRing: Uint8Array[] = [];
    const horizontalBlurRing: Float32Array[] = [];
    for (let index = 0; index < ringSize; index += 1) {
      sourceRing.push(new Uint8Array(rowBytes));
      horizontalBlurRing.push(new Float32Array(width * 3));
    }
    const kernel: AdjustmentSpatialKernel = createAdjustmentSpatialKernel({
      texture: adjustments.texture,
      clarity: adjustments.clarity,
      sharpening: adjustments.sharpening,
      noiseReduction: adjustments.noiseReduction
    });

    for (let loadedY = 0; loadedY < height + radius; loadedY += 1) {
      if (loadedY < height) {
        const targetRow = sourceRing[loadedY % ringSize];
        const targetBlur = horizontalBlurRing[loadedY % ringSize];
        const sourceOffset = loadedY * rowBytes;
        for (let byteIndex = 0; byteIndex < rowBytes; byteIndex += 1) {
          targetRow[byteIndex] = pixels[sourceOffset + byteIndex];
        }
        // 先做水平盒式模糊。竖直阶段只访问最多五行临时结果，把原来的
        // (2r+1)^2 邻域循环降为两个 (2r+1) 循环，且内存与图像高度无关。
        for (let x = 0; x < width; x += 1) {
          let redSum = 0;
          let greenSum = 0;
          let blueSum = 0;
          for (let offsetX: number = 0 - radius; offsetX <= radius; offsetX += 1) {
            const sourceX = Math.max(0, Math.min(width - 1, x + offsetX));
            const pixelOffset = sourceX * 4;
            redSum += targetRow[pixelOffset];
            greenSum += targetRow[pixelOffset + 1];
            blueSum += targetRow[pixelOffset + 2];
          }
          const blurOffset = x * 3;
          targetBlur[blurOffset] = redSum / ringSize;
          targetBlur[blurOffset + 1] = greenSum / ringSize;
          targetBlur[blurOffset + 2] = blueSum / ringSize;
        }
      }
      const outputY = loadedY - radius;
      if (outputY < 0 || outputY >= height) {
        continue;
      }
      const centerRow = sourceRing[outputY % ringSize];
      for (let x = 0; x < width; x += 1) {
        const centerOffset = x * 4;
        let redSum = 0;
        let greenSum = 0;
        let blueSum = 0;
        for (let offsetY: number = 0 - radius; offsetY <= radius; offsetY += 1) {
          const sourceY = Math.max(0, Math.min(height - 1, outputY + offsetY));
          const sourceBlur = horizontalBlurRing[sourceY % ringSize];
          const blurOffset = x * 3;
          redSum += sourceBlur[blurOffset];
          greenSum += sourceBlur[blurOffset + 1];
          blueSum += sourceBlur[blurOffset + 2];
        }
        const averageRed = redSum / ringSize;
        const averageGreen = greenSum / ringSize;
        const averageBlue = blueSum / ringSize;
        const baseRed = centerRow[centerOffset];
        const baseGreen = centerRow[centerOffset + 1];
        const baseBlue = centerRow[centerOffset + 2];
        const luminance = AdjustmentPipelineService.luminance(baseRed, baseGreen, baseBlue) / 255;
        const outputOffset = (outputY * width + x) * 4;
        pixels[outputOffset] = resolveAdjustmentSpatialChannel(baseRed, averageRed, kernel, luminance);
        pixels[outputOffset + 1] = resolveAdjustmentSpatialChannel(baseGreen, averageGreen, kernel, luminance);
        pixels[outputOffset + 2] = resolveAdjustmentSpatialChannel(baseBlue, averageBlue, kernel, luminance);
      }
      if ((outputY + 1) % ROWS_PER_YIELD === 0) {
        AdjustmentPipelineService.runCheckpoint(checkpoint);
        if (yieldBetweenRows) {
          await AdjustmentPipelineService.yieldToUi();
        }
      }
    }
  }

  private static luminance(red: number, green: number, blue: number): number {
    return red * 0.2126 + green * 0.7152 + blue * 0.0722;
  }

  private static clampFinite(value: number, minimum: number, maximum: number, fallback: number): number {
    if (!Number.isFinite(value)) {
      return fallback;
    }
    return AdjustmentPipelineService.clamp(value, minimum, maximum);
  }

  private static clamp(value: number, minimum: number, maximum: number): number {
    return Math.max(minimum, Math.min(maximum, value));
  }

  private static clampChannel(value: number): number {
    return Math.max(0, Math.min(255, Math.round(value)));
  }

  private static runCheckpoint(checkpoint: AdjustmentPipelineCheckpoint | undefined): void {
    if (checkpoint !== undefined) {
      checkpoint();
    }
  }

  private static async yieldToUi(): Promise<void> {
    return new Promise<void>((resolve: () => void) => {
      setTimeout(resolve, 0);
    });
  }
}
