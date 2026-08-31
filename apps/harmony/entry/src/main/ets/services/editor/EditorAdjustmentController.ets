import {
  ColorGradingAdjustments,
  ColorGradingZoneAdjustment,
  EditorSession,
  HslAdjustments,
  HslChannelAdjustment,
  LayerAdjustments,
  RgbCurveAdjustments,
  ToneCurvePoint
} from '../../models/EditorSession';
import { EditorSessionService } from './EditorSessionService';
import {
  constrainPhotographicCurveOutput,
  normalizePhotographicMasterCurve,
  samplePhotographicCurve
} from '../render/PhotographicCurveMath';

/**
 * 检查器高级调色控制器。
 *
 * 这里保存“控件语义如何映射到不可变编辑会话”的规则，不保存 ArkUI 状态，也不负责
 * 会员能力或提示文案。页面只做权限判断和预览调度，新人可在本文件独立检查曲线、HSL、
 * 三向色彩分级和分组重置，不必在巨型页面中追踪几十个滑块分支。
 */
export class EditorAdjustmentController {
  static curvePoints(adjustments: LayerAdjustments, channel: string): ToneCurvePoint[] {
    if (channel === 'red') return adjustments.rgbCurves.red;
    if (channel === 'green') return adjustments.rgbCurves.green;
    if (channel === 'blue') return adjustments.rgbCurves.blue;
    return adjustments.toneCurve;
  }

  static curveOutput(points: ToneCurvePoint[], input: number): number {
    if (points.length === 0) return input;
    for (let index = 0; index < points.length; index += 1) {
      if (Math.abs(points[index].input - input) < 0.0001) return points[index].output;
      if (points[index].input > input) {
        const right = points[index];
        const left: ToneCurvePoint = index === 0 ? { input: 0, output: 0 } : points[index - 1];
        const span = Math.max(0.0001, right.input - left.input);
        return left.output + (right.output - left.output) * (input - left.input) / span;
      }
    }
    return points[points.length - 1].output;
  }

  static setCurveControl(session: EditorSession, layerId: string, channel: string,
    input: number, percent: number): EditorSession {
    const adjustments = EditorSessionService.getLayerAdjustments(session, layerId);
    const points = EditorAdjustmentController.curveControlPoints(adjustments, channel);
    const target = EditorAdjustmentController.constrainCurveControl(adjustments, channel, input, percent) / 100;
    for (let index = 0; index < points.length; index += 1) {
      if (Math.abs(points[index].input - input) < 1e-8) points[index].output = target;
    }
    if (channel === 'master') {
      return EditorSessionService.setLayerToneCurve(session, layerId, points);
    }
    const curves: RgbCurveAdjustments = adjustments.rgbCurves;
    if (channel === 'red') curves.red = points;
    else if (channel === 'green') curves.green = points;
    else curves.blue = points;
    return EditorSessionService.setLayerRgbCurves(session, layerId, curves);
  }

  /** Same rule is called before the panel caches a thumb position and again at write time. */
  static constrainCurveControl(adjustments: LayerAdjustments, channel: string,
    input: number, percent: number): number {
    const target = Number.isFinite(percent) ? Math.max(0, Math.min(1, percent / 100)) : input;
    if (channel !== 'master' || adjustments.toneModelVersion !== 2) return target * 100;
    return constrainPhotographicCurveOutput(
      EditorAdjustmentController.curveControlPoints(adjustments, channel), input, target
    ) * 100;
  }

  private static curveControlPoints(adjustments: LayerAdjustments, channel: string): ToneCurvePoint[] {
    const source = EditorAdjustmentController.curvePoints(adjustments, channel);
    if (channel === 'master' && adjustments.toneModelVersion === 2) {
      const points = normalizePhotographicMasterCurve(source);
      // Keep imported/custom nodes; a simplified anchor must respect its true neighbors.
      for (const input of [0.25, 0.5, 0.75]) {
        if (!points.some((point: ToneCurvePoint): boolean => Math.abs(point.input - input) < 1e-8)) {
          points.push({ input, output: samplePhotographicCurve(source, input) });
        }
      }
      points.sort((left: ToneCurvePoint, right: ToneCurvePoint): number => left.input - right.input);
      return points;
    }
    const points: ToneCurvePoint[] = [
      { input: 0, output: 0 },
      { input: 0.25, output: EditorAdjustmentController.curveOutput(source, 0.25) },
      { input: 0.5, output: EditorAdjustmentController.curveOutput(source, 0.5) },
      { input: 0.75, output: EditorAdjustmentController.curveOutput(source, 0.75) },
      { input: 1, output: 1 }
    ];
    return points;
  }

  static hslChannel(adjustments: LayerAdjustments, channel: string): HslChannelAdjustment {
    if (channel === 'red') return adjustments.hsl.red;
    if (channel === 'orange') return adjustments.hsl.orange;
    if (channel === 'yellow') return adjustments.hsl.yellow;
    if (channel === 'green') return adjustments.hsl.green;
    if (channel === 'aqua') return adjustments.hsl.aqua;
    if (channel === 'purple') return adjustments.hsl.purple;
    if (channel === 'magenta') return adjustments.hsl.magenta;
    return adjustments.hsl.blue;
  }

  static setHsl(session: EditorSession, layerId: string, selectedChannel: string,
    field: string, value: number): EditorSession {
    const adjustments = EditorSessionService.getLayerAdjustments(session, layerId);
    const hsl: HslAdjustments = adjustments.hsl;
    const channel = EditorAdjustmentController.hslChannel(adjustments, selectedChannel);
    if (field === 'hue') channel.hue = value;
    else if (field === 'saturation') channel.saturation = value;
    else channel.luminance = value;
    return EditorSessionService.setLayerHsl(session, layerId, hsl);
  }

  static gradingZone(adjustments: LayerAdjustments, zone: string): ColorGradingZoneAdjustment {
    if (zone === 'shadows') return adjustments.colorGrading.shadows;
    if (zone === 'highlights') return adjustments.colorGrading.highlights;
    return adjustments.colorGrading.midtones;
  }

  static setColorGrading(session: EditorSession, layerId: string, selectedZone: string,
    field: string, value: number): EditorSession {
    const adjustments = EditorSessionService.getLayerAdjustments(session, layerId);
    const grading: ColorGradingAdjustments = adjustments.colorGrading;
    const zone = EditorAdjustmentController.gradingZone(adjustments, selectedZone);
    if (field === 'hue') zone.hue = value;
    else if (field === 'saturation') zone.saturation = value;
    else if (field === 'luminance') zone.luminance = value;
    else if (field === 'balance') grading.balance = value;
    else if (field === 'blending') grading.blending = value;
    return EditorSessionService.setLayerColorGrading(session, layerId, grading);
  }

  static resetSection(session: EditorSession, layerId: string, section: string): EditorSession {
    if (section === 'geometry') return EditorSessionService.resetLayerGeometry(session, layerId);
    const adjustments = EditorSessionService.getLayerAdjustments(session, layerId);
    if (section === 'tone') {
      adjustments.exposure = 0;
      adjustments.contrast = 0;
      adjustments.highlights = 0;
      adjustments.shadows = 0;
      adjustments.whites = 0;
      adjustments.blacks = 0;
      adjustments.toneCurve = EditorAdjustmentController.identityCurve();
      adjustments.rgbCurves = {
        red: EditorAdjustmentController.identityCurve(),
        green: EditorAdjustmentController.identityCurve(),
        blue: EditorAdjustmentController.identityCurve()
      };
      return EditorSessionService.setLayerBrightness(
        EditorSessionService.setLayerAdjustments(session, layerId, adjustments), layerId, 0
      );
    }
    if (section === 'color') {
      adjustments.temperature = 0;
      adjustments.tint = 0;
      adjustments.vibrance = 0;
      adjustments.saturation = 0;
      adjustments.hsl = EditorAdjustmentController.emptyHsl();
      adjustments.colorGrading = EditorAdjustmentController.emptyColorGrading();
      return EditorSessionService.setLayerAdjustments(session, layerId, adjustments);
    }
    adjustments.texture = 0;
    adjustments.clarity = 0;
    adjustments.dehaze = 0;
    adjustments.sharpening = 0;
    adjustments.noiseReduction = 0;
    adjustments.vignette = 0;
    return EditorSessionService.resetLayerEffects(
      EditorSessionService.setLayerAdjustments(session, layerId, adjustments), layerId
    );
  }

  static resetAll(session: EditorSession, layerId: string): EditorSession {
    return EditorSessionService.resetAllLayerAdjustments(session, layerId);
  }

  private static identityCurve(): ToneCurvePoint[] {
    return [{ input: 0, output: 0 }, { input: 1, output: 1 }];
  }

  private static emptyHsl(): HslAdjustments {
    return {
      red: { hue: 0, saturation: 0, luminance: 0 },
      orange: { hue: 0, saturation: 0, luminance: 0 },
      yellow: { hue: 0, saturation: 0, luminance: 0 },
      green: { hue: 0, saturation: 0, luminance: 0 },
      aqua: { hue: 0, saturation: 0, luminance: 0 },
      blue: { hue: 0, saturation: 0, luminance: 0 },
      purple: { hue: 0, saturation: 0, luminance: 0 },
      magenta: { hue: 0, saturation: 0, luminance: 0 }
    };
  }

  private static emptyColorGrading(): ColorGradingAdjustments {
    return {
      shadows: { hue: 0, saturation: 0, luminance: 0 },
      midtones: { hue: 0, saturation: 0, luminance: 0 },
      highlights: { hue: 0, saturation: 0, luminance: 0 },
      balance: 0,
      blending: 50
    };
  }
}
