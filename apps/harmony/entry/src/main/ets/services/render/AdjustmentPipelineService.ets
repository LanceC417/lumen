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
  applyThreeWayColorGrading,
  createAdjustmentCurveLut,
  isAdjustmentCurveIdentity,
  isAdjustmentRgbCurvesNeutral,
  isThreeWayColorGradingNeutral
} from './AdjustmentColorMath';

const ROWS_PER_YIELD: number = 8;
const EPSILON: number = 0.0001;

export type AdjustmentPipelineCheckpoint = () => void;

/**
 * 非破坏性精调的统一像素管线。
 *
 * 项目只保存 LayerAdjustments，不改写原始 assetUri。预览渲染器和导出器应读取同一份配方，
 * 最终在解码后的 RGBA 像素上执行。空间滤镜使用有限行环形缓冲区，不复制整张 50MP 图像。
 */
export class AdjustmentPipelineService {
  static defaultAdjustments(): LayerAdjustments {
    return {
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
      toneCurve: AdjustmentPipelineService.normalizeCurve(input.toneCurve),
      rgbCurves: AdjustmentPipelineService.normalizeRgbCurves(input.rgbCurves),
      colorGrading: AdjustmentPipelineService.normalizeColorGrading(input.colorGrading),
      hsl: AdjustmentPipelineService.normalizeHsl(input.hsl)
    };
  }

  // 从新结构读取；旧项目没有 adjustments 时，以原 flat 字段迁移，确保历史配方外观不丢失。
  static fromLayer(layer: EditorLayer): LayerAdjustments {
    if (layer.adjustments !== undefined) {
      return AdjustmentPipelineService.normalizeAdjustments(layer.adjustments);
    }
    const migrated = AdjustmentPipelineService.defaultAdjustments();
    migrated.exposure = layer.exposure === undefined ? 0 : layer.exposure;
    migrated.contrast = layer.contrast === undefined ? 0 : layer.contrast;
    migrated.temperature = layer.temperature === undefined ? 0 : layer.temperature;
    migrated.tint = layer.tint === undefined ? 0 : layer.tint;
    migrated.saturation = layer.saturation === undefined ? 0 : layer.saturation;
    return AdjustmentPipelineService.normalizeAdjustments(migrated);
  }

  static isNeutral(layer: EditorLayer): boolean {
    return AdjustmentPipelineService.isBaseAdjustmentsNeutral(layer) && !CubeLutRenderService.isEnabled(layer.lut);
  }

  /**
   * ArkUI 可以无阻塞地近似显示曝光、亮度、对比度、白平衡和饱和度。
   * 其余调整需要统一像素管线，避免简单滑块改变后继续显示一张过期的
   * 栅格预览。此判断只影响屏幕预览，导出始终执行完整管线。
   */
  static requiresRasterPreview(layer: EditorLayer): boolean {
    const adjustments = AdjustmentPipelineService.fromLayer(layer);
    if (Math.abs(adjustments.highlights) >= EPSILON || Math.abs(adjustments.shadows) >= EPSILON ||
      Math.abs(adjustments.whites) >= EPSILON || Math.abs(adjustments.blacks) >= EPSILON ||
      Math.abs(adjustments.vibrance) >= EPSILON || Math.abs(adjustments.texture) >= EPSILON ||
      Math.abs(adjustments.clarity) >= EPSILON || Math.abs(adjustments.dehaze) >= EPSILON ||
      Math.abs(adjustments.sharpening) >= EPSILON || Math.abs(adjustments.noiseReduction) >= EPSILON ||
      Math.abs(adjustments.vignette) >= EPSILON) {
      return true;
    }
    if (!AdjustmentPipelineService.isLinearCurve(adjustments.toneCurve) ||
      !isAdjustmentRgbCurvesNeutral(adjustments.rgbCurves) ||
      !isThreeWayColorGradingNeutral(adjustments.colorGrading) ||
      !AdjustmentPipelineService.isNeutralHsl(adjustments.hsl)) {
      return true;
    }
    return CubeLutRenderService.isEnabled(layer.lut);
  }

  private static isBaseAdjustmentsNeutral(layer: EditorLayer): boolean {
    const adjustments = AdjustmentPipelineService.fromLayer(layer);
    if (Math.abs(adjustments.exposure) >= EPSILON || Math.abs(adjustments.contrast) >= EPSILON ||
      Math.abs(adjustments.highlights) >= EPSILON || Math.abs(adjustments.shadows) >= EPSILON ||
      Math.abs(adjustments.whites) >= EPSILON || Math.abs(adjustments.blacks) >= EPSILON ||
      Math.abs(adjustments.temperature) >= EPSILON || Math.abs(adjustments.tint) >= EPSILON ||
      Math.abs(adjustments.vibrance) >= EPSILON || Math.abs(adjustments.saturation) >= EPSILON ||
      Math.abs(adjustments.texture) >= EPSILON || Math.abs(adjustments.clarity) >= EPSILON ||
      Math.abs(adjustments.dehaze) >= EPSILON || Math.abs(adjustments.sharpening) >= EPSILON ||
      Math.abs(adjustments.noiseReduction) >= EPSILON || Math.abs(adjustments.vignette) >= EPSILON ||
      Math.abs(layer.brightness === undefined ? 0 : layer.brightness) >= EPSILON) {
      return false;
    }
    if (!AdjustmentPipelineService.isLinearCurve(adjustments.toneCurve) ||
      !isAdjustmentRgbCurvesNeutral(adjustments.rgbCurves) ||
      !isThreeWayColorGradingNeutral(adjustments.colorGrading)) {
      return false;
    }
    return AdjustmentPipelineService.isNeutralHsl(adjustments.hsl);
  }

  static async applyToPixels(
    pixels: Uint8Array,
    width: number,
    height: number,
    layer: EditorLayer,
    checkpoint?: AdjustmentPipelineCheckpoint
  ): Promise<void> {
    if (width < 1 || height < 1 || pixels.length !== width * height * 4) {
      throw new Error('精调像素缓冲区尺寸无效');
    }
    const baseNeutral = AdjustmentPipelineService.isBaseAdjustmentsNeutral(layer);
    const lutEnabled = CubeLutRenderService.isEnabled(layer.lut);
    if (baseNeutral && !lutEnabled) {
      return;
    }

    AdjustmentPipelineService.runCheckpoint(checkpoint);

    if (!baseNeutral) {
      const adjustments = AdjustmentPipelineService.fromLayer(layer);
      const legacyBrightness = AdjustmentPipelineService.clampFinite(
        layer.brightness === undefined ? 0 : layer.brightness,
        -100,
        100,
        0
      );
      await AdjustmentPipelineService.applyGlobalAdjustments(
        pixels,
        width,
        height,
        adjustments,
        legacyBrightness,
        checkpoint
      );
      if (Math.abs(adjustments.texture) >= EPSILON || Math.abs(adjustments.clarity) >= EPSILON ||
        adjustments.sharpening >= EPSILON || adjustments.noiseReduction >= EPSILON) {
        await AdjustmentPipelineService.applySpatialAdjustments(pixels, width, height, adjustments, checkpoint);
      }
    }
    if (lutEnabled) {
      await CubeLutRenderService.applyToPixels(pixels, width, height, layer.lut, checkpoint);
    }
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
    checkpoint?: AdjustmentPipelineCheckpoint
  ): Promise<void> {
    const exposureGain = Math.pow(2, adjustments.exposure);
    const contrastGain = Math.pow(2, adjustments.contrast / 100);
    const dehazeGain = Math.pow(2, adjustments.dehaze / 130);
    const saturationGain = Math.max(0, 1 + adjustments.saturation / 100);
    const brightnessGain = Math.max(0, 1 + legacyBrightness / 100);
    const temperature = adjustments.temperature / 100;
    const tint = adjustments.tint / 100;
    const curve = createAdjustmentCurveLut(adjustments.toneCurve);
    const redCurve = createAdjustmentCurveLut(adjustments.rgbCurves.red);
    const greenCurve = createAdjustmentCurveLut(adjustments.rgbCurves.green);
    const blueCurve = createAdjustmentCurveLut(adjustments.rgbCurves.blue);
    const hasHsl = !AdjustmentPipelineService.isNeutralHsl(adjustments.hsl);
    const hasColorGrading = !isThreeWayColorGradingNeutral(adjustments.colorGrading);
    const hslResult: number[] = [0, 0, 0];
    const hslMix: number[] = [0, 0, 0];
    const gradingResult: number[] = [0, 0, 0];
    const gradingWeights: number[] = [0, 0, 0];
    const gradingHueVector: number[] = [0, 0, 0];

    for (let y = 0; y < height; y += 1) {
      for (let x = 0; x < width; x += 1) {
        const offset = (y * width + x) * 4;
        let red = pixels[offset] / 255;
        let green = pixels[offset + 1] / 255;
        let blue = pixels[offset + 2] / 255;

        red *= Math.max(0.55, 1 + temperature * 0.22 + tint * 0.07);
        green *= Math.max(0.55, 1 - tint * 0.14);
        blue *= Math.max(0.55, 1 - temperature * 0.22 + tint * 0.07);
        red *= exposureGain * brightnessGain;
        green *= exposureGain * brightnessGain;
        blue *= exposureGain * brightnessGain;

        let luminance = AdjustmentPipelineService.luminance(red, green, blue);
        const shadowMask = Math.pow(Math.max(0, 1 - luminance), 2);
        const highlightMask = Math.pow(Math.max(0, luminance), 2);
        const shadowShift = adjustments.shadows / 100 * 0.34 * shadowMask;
        const highlightShift = adjustments.highlights / 100 * 0.28 * highlightMask;
        const blackShift = adjustments.blacks / 100 * 0.22 * Math.pow(Math.max(0, 1 - luminance), 3);
        const whiteShift = adjustments.whites / 100 * 0.22 * Math.pow(Math.max(0, luminance), 3);
        const toneShift = shadowShift + highlightShift + blackShift + whiteShift;
        red += toneShift;
        green += toneShift;
        blue += toneShift;

        red = (red - 0.5) * contrastGain + 0.5;
        green = (green - 0.5) * contrastGain + 0.5;
        blue = (blue - 0.5) * contrastGain + 0.5;
        // 去朦胧提高黑位分离与局部色彩密度；负值则得到可逆的雾化方向。
        const hazeOffset = adjustments.dehaze / 100 * 0.08;
        red = (red - hazeOffset) * dehazeGain;
        green = (green - hazeOffset) * dehazeGain;
        blue = (blue - hazeOffset) * dehazeGain;

        luminance = AdjustmentPipelineService.luminance(red, green, blue);
        const maximum = Math.max(red, green, blue);
        const minimum = Math.min(red, green, blue);
        const currentSaturation = maximum <= EPSILON ? 0 : (maximum - minimum) / maximum;
        const vibranceGain = 1 + adjustments.vibrance / 100 * (1 - currentSaturation) * 0.85;
        const colorGain = Math.max(0, saturationGain * vibranceGain);
        red = luminance + (red - luminance) * colorGain;
        green = luminance + (green - luminance) * colorGain;
        blue = luminance + (blue - luminance) * colorGain;

        if (hasHsl) {
          AdjustmentPipelineService.applyHsl(red, green, blue, adjustments.hsl, hslResult, hslMix);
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

        red = curve[AdjustmentPipelineService.clampChannel(red * 255)] / 255;
        green = curve[AdjustmentPipelineService.clampChannel(green * 255)] / 255;
        blue = curve[AdjustmentPipelineService.clampChannel(blue * 255)] / 255;
        red = redCurve[AdjustmentPipelineService.clampChannel(red * 255)] / 255;
        green = greenCurve[AdjustmentPipelineService.clampChannel(green * 255)] / 255;
        blue = blueCurve[AdjustmentPipelineService.clampChannel(blue * 255)] / 255;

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
      if ((y + 1) % ROWS_PER_YIELD === 0) {
        AdjustmentPipelineService.runCheckpoint(checkpoint);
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
    mixResult: number[]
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
    AdjustmentPipelineService.resolveHslMix(hue, hsl, mixResult);
    const shiftedHue = (hue + mixResult[0] + 360) % 360;
    const shiftedSaturation = AdjustmentPipelineService.clamp(saturation * (1 + mixResult[1] / 100), 0, 1);
    const shiftedLuminance = AdjustmentPipelineService.clamp(luminance + mixResult[2] / 100 * 0.5, 0, 1);
    AdjustmentPipelineService.hslToRgb(shiftedHue, shiftedSaturation, shiftedLuminance, result);
  }

  // 相邻色段使用三角权重平滑混合，避免 HSL 八分区产生可见色带。
  private static resolveHslMix(hue: number, hsl: HslAdjustments, result: number[]): void {
    const centers: number[] = [0, 30, 60, 120, 180, 240, 285, 330];
    const channels: HslChannelAdjustment[] = [
      hsl.red, hsl.orange, hsl.yellow, hsl.green, hsl.aqua, hsl.blue, hsl.purple, hsl.magenta
    ];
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
    checkpoint?: AdjustmentPipelineCheckpoint
  ): Promise<void> {
    const radius = adjustments.noiseReduction > 55 || Math.abs(adjustments.clarity) > 55 ? 2 : 1;
    const ringSize = radius * 2 + 1;
    const rowBytes = width * 4;
    const ring: Uint8Array[] = [];
    for (let index = 0; index < ringSize; index += 1) {
      ring.push(new Uint8Array(rowBytes));
    }
    const noiseMix = adjustments.noiseReduction / 100 * 0.72;
    const textureGain = adjustments.texture / 100 * 0.42;
    const clarityGain = adjustments.clarity / 100 * 0.62;
    const sharpeningGain = adjustments.sharpening / 100 * 0.82;

    for (let loadedY = 0; loadedY < height + radius; loadedY += 1) {
      if (loadedY < height) {
        const targetRow = ring[loadedY % ringSize];
        const sourceOffset = loadedY * rowBytes;
        for (let byteIndex = 0; byteIndex < rowBytes; byteIndex += 1) {
          targetRow[byteIndex] = pixels[sourceOffset + byteIndex];
        }
      }
      const outputY = loadedY - radius;
      if (outputY < 0 || outputY >= height) {
        continue;
      }
      const centerRow = ring[outputY % ringSize];
      for (let x = 0; x < width; x += 1) {
        const centerOffset = x * 4;
        let redSum = 0;
        let greenSum = 0;
        let blueSum = 0;
        let sampleCount = 0;
        for (let offsetY: number = 0 - radius; offsetY <= radius; offsetY += 1) {
          const sourceY = Math.max(0, Math.min(height - 1, outputY + offsetY));
          const sourceRow = ring[sourceY % ringSize];
          for (let offsetX: number = 0 - radius; offsetX <= radius; offsetX += 1) {
            const sourceX = Math.max(0, Math.min(width - 1, x + offsetX));
            const sourceOffset = sourceX * 4;
            redSum += sourceRow[sourceOffset];
            greenSum += sourceRow[sourceOffset + 1];
            blueSum += sourceRow[sourceOffset + 2];
            sampleCount += 1;
          }
        }
        const averageRed = redSum / sampleCount;
        const averageGreen = greenSum / sampleCount;
        const averageBlue = blueSum / sampleCount;
        const baseRed = centerRow[centerOffset];
        const baseGreen = centerRow[centerOffset + 1];
        const baseBlue = centerRow[centerOffset + 2];
        const luminance = AdjustmentPipelineService.luminance(baseRed, baseGreen, baseBlue) / 255;
        const midtoneWeight = Math.max(0, 1 - Math.abs(luminance - 0.5) * 2);
        const detailGain = sharpeningGain + textureGain + clarityGain * midtoneWeight;
        const smoothedRed = baseRed + (averageRed - baseRed) * noiseMix;
        const smoothedGreen = baseGreen + (averageGreen - baseGreen) * noiseMix;
        const smoothedBlue = baseBlue + (averageBlue - baseBlue) * noiseMix;
        const outputOffset = (outputY * width + x) * 4;
        pixels[outputOffset] = AdjustmentPipelineService.clampChannel(
          smoothedRed + (baseRed - averageRed) * detailGain
        );
        pixels[outputOffset + 1] = AdjustmentPipelineService.clampChannel(
          smoothedGreen + (baseGreen - averageGreen) * detailGain
        );
        pixels[outputOffset + 2] = AdjustmentPipelineService.clampChannel(
          smoothedBlue + (baseBlue - averageBlue) * detailGain
        );
      }
      if ((outputY + 1) % ROWS_PER_YIELD === 0) {
        AdjustmentPipelineService.runCheckpoint(checkpoint);
        await AdjustmentPipelineService.yieldToUi();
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
