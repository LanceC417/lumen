import BuildProfile from 'BuildProfile';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { EditorLayer, LayerAdjustments } from '../../models/EditorSession';
import { EditorSessionService } from '../editor/EditorSessionService';
import { ImportService } from '../import/ImportService';
import { AdjustmentPreviewService } from '../render/AdjustmentPreviewService';
import { AdjustmentPipelineService } from '../render/AdjustmentPipelineService';
import { NativeAdjustmentRenderService } from '../render/NativeAdjustmentRenderService';
import { CanvasExportService } from '../render/CanvasExportService';
import { PhotographicSpatialProcessor, photographicSpatialScale } from '../render/PhotographicSpatialMath';
import {
  AdjustmentGlobalToneInput, applyAdjustmentGlobalTone, createAdjustmentGlobalToneKernel,
  createLinearToSrgbLut, createSrgbToLinearByteLut, sampleAdjustmentCurveLut, srgbToLinearChannel
} from '../render/AdjustmentColorMath';
import { applyPhotographicTone, createPhotographicToneKernel, remapPhotographicLuminance } from '../render/PhotographicToneMath';
import { createPhotographicCurveLut } from '../render/PhotographicCurveMath';
import { resolveAdjustmentRenderProfile } from '../render/AdjustmentRenderPolicy';
import { ImageColorProfileService } from '../render/ImageColorProfileService';
import { WorkflowExecutionRuntimeService } from '../workflow/WorkflowExecutionRuntimeService';
import { WorkflowPngService } from '../workflow/WorkflowPngService';
import { WorkingRasterColorDeviceSmokeService } from './WorkingRasterColorDeviceSmokeService';
import { WorkingRasterColorDeviceEvidence } from './WorkingRasterColorDeviceFixtureMath';

const LOG_DOMAIN: number = 0x0001;
const LOG_TAG: string = 'LumenAdjustmentSmoke';
const WIDTH: number = 1440;
const HEIGHT: number = 960;
const COLUMNS: number = 4;
const ROWS: number = 3;
const DETAIL_WIDTH: number = 320;
const DETAIL_HEIGHT: number = 240;

interface PreviewSampleFrame {
  width: number;
  height: number;
  samples: number[];
  usedOriginalSource: boolean;
  pixels?: Uint8Array;
}

interface PreviewParityEvidence {
  contrast: number;
  interactiveWidth: number;
  interactiveHeight: number;
  settledWidth: number;
  settledHeight: number;
  maximumRgbDelta: number;
  maximumSourceDelta: number;
  opaqueSampleCount: number;
  neutralReturnsOriginal: boolean;
}

interface PreviewSmokeSummary {
  runId: string;
  scope: string;
  colorProfile: string;
  status: string;
  error: string;
  sourceWidth: number;
  sourceHeight: number;
  sourceUnchanged: boolean;
  results: PreviewParityEvidence[];
  toneMath: ToneMathEvidence[];
  curveResults: CurveParityEvidence[];
  detailResults: DetailParityEvidence[];
  colorConversion?: WorkingRasterColorDeviceEvidence;
}

interface DetailParityEvidence {
  name: string;
  spatialModelVersion: number;
  hslModelVersion: number;
  nativeSpatialVerified: boolean;
  maximumNativeTsDelta: number;
  hslExecution: string;
  interactiveWidth: number;
  settledWidth: number;
  exportWidth: number;
  previewChangedPixels: number;
  exportChangedPixels: number;
  maximumPreviewSourceDelta: number;
  maximumExportSourceDelta: number;
  maximumInteractiveSettledDelta: number;
  maximumPreviewExportDelta: number;
  exportBytes: number;
  elapsedMs: number;
}

interface PixelDifference {
  maximumRgbDelta: number;
  changedPixels: number;
}

interface CurveParityEvidence {
  shadowOutput: number;
  maximumRgbDelta: number;
  maximumSourceDelta: number;
  neutralGrayMonotone: boolean;
  blueChannelOrder: boolean;
  interactiveWidth: number;
  settledWidth: number;
  elapsedMs: number;
  maximumNativeTsDelta: number;
}

interface ToneMathCase {
  name: string;
  adjustments: LayerAdjustments;
  brightness: number;
}

interface ToneMathEvidence {
  name: string;
  toneModelVersion: number;
  sampleCount: number;
  maximumRgbDelta: number;
  alphaPreserved: boolean;
  neutralGrayMonotone: boolean;
  darkSkyRgb: number[];
}

/** Independent Debug-only fixture: no project is opened, saved, or modified. */
export class AdjustmentPreviewNativeSmokeService {
  static async run(context: common.Context): Promise<void> {
    if (BuildProfile.DEBUG !== true) return;
    const runId = util.generateRandomUUID();
    const root = `${context.filesDir}/lumen-dev-adjustment-smoke`;
    if (!fileIo.accessSync(root)) fileIo.mkdirSync(root);
    const directory = `${root}/${runId}`;
    fileIo.mkdirSync(directory);
    const summary: PreviewSmokeSummary = {
      runId, scope: 'native adjustments plus deterministic LibRaw-style Rec.2020/gamma1 TIFF to sRGB pixel conversion; not camera quality, UI gesture or compositor flash validation',
      colorProfile: 'sRGB output; Rec.2020/D65 scene-linear conversion fixture',
      status: 'failed', error: '', sourceWidth: WIDTH, sourceHeight: HEIGHT,
      sourceUnchanged: false, results: [], toneMath: [], curveResults: [], detailResults: []
    };
    hilog.info(LOG_DOMAIN, LOG_TAG, 'BEGIN %{public}s', directory);
    try {
      const path = `${directory}/color-patches.png`;
      await WorkflowPngService.writePng(path, AdjustmentPreviewNativeSmokeService.createFixture(), WIDTH, HEIGHT, 'sRGB');
      const originalBytes = WorkflowExecutionRuntimeService.readExactBytes(path, 0, fileIo.statSync(path).size);
      const originalFrame = await AdjustmentPreviewNativeSmokeService.readFrame(path, true);
      const asset = await ImportService.createManagedAsset(path, '示例 · 调整色块.png');
      const session = EditorSessionService.createSessionFromAsset(asset);
      const sessionBefore = JSON.stringify(session);
      const testLayer = session.document.layers.find((item: EditorLayer): boolean => item.id === session.selectedLayerId);
      if (testLayer === undefined) throw new Error('数值验证图层不存在');
      summary.toneMath = AdjustmentPreviewNativeSmokeService.verifyToneMath(testLayer);
      const values: number[] = [50, -40, 0];
      for (let index = 0; index < values.length; index += 1) {
        const edited = EditorSessionService.setLayerContrast(session, session.selectedLayerId, values[index]);
        const layer = edited.document.layers.find((item: EditorLayer): boolean => item.id === edited.selectedLayerId);
        if (layer === undefined) throw new Error('色块测试图层不存在');
        const interactive = await AdjustmentPreviewNativeSmokeService.renderFrame(context, layer, true, index * 2 + 1);
        const settled = await AdjustmentPreviewNativeSmokeService.renderFrame(context, layer, false, index * 2 + 2);
        const evidence = AdjustmentPreviewNativeSmokeService.compareFrames(values[index], interactive, settled, originalFrame);
        summary.results.push(evidence);
        hilog.info(LOG_DOMAIN, LOG_TAG, 'FRAME %{public}s', JSON.stringify(evidence));
      }
      summary.curveResults = await AdjustmentPreviewNativeSmokeService.verifyCurveFrames(context, testLayer, originalFrame);
      summary.detailResults = await AdjustmentPreviewNativeSmokeService.verifyDetailFrames(context, directory);
      summary.colorConversion = await WorkingRasterColorDeviceSmokeService.run(directory);
      hilog.info(LOG_DOMAIN, LOG_TAG, 'COLOR_CONVERSION %{public}s', JSON.stringify(summary.colorConversion));
      const afterBytes = WorkflowExecutionRuntimeService.readExactBytes(path, 0, fileIo.statSync(path).size);
      summary.sourceUnchanged = AdjustmentPreviewNativeSmokeService.equalBytes(originalBytes, afterBytes) &&
        JSON.stringify(session) === sessionBefore;
      if (!summary.sourceUnchanged) throw new Error('预览渲染改写了原图或原始会话');
      summary.status = 'passed';
    } catch (error) {
      summary.error = (error as Error).message;
    }
    const file = fileIo.openSync(`${directory}/summary.json`, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE);
    try {
      WorkflowExecutionRuntimeService.writeAllBytes(file.fd, new util.TextEncoder().encodeInto(JSON.stringify(summary)));
      fileIo.fsyncSync(file.fd);
    } finally {
      fileIo.closeSync(file);
    }
    hilog.info(LOG_DOMAIN, LOG_TAG, 'DONE %{public}s summary=%{public}s', JSON.stringify(summary), `${directory}/summary.json`);
  }

  /** 同尺寸小图隔离缩放变量；CanvasExportService 真实编码后再读回，不拿预览文件冒充导出。 */
  private static async verifyDetailFrames(context: common.Context, directory: string): Promise<DetailParityEvidence[]> {
    const path = `${directory}/detail-patches.png`;
    await WorkflowPngService.writePng(path, AdjustmentPreviewNativeSmokeService.detailFixture(), DETAIL_WIDTH, DETAIL_HEIGHT, 'sRGB');
    const sourceBytes = WorkflowExecutionRuntimeService.readExactBytes(path, 0, fileIo.statSync(path).size);
    const original = await AdjustmentPreviewNativeSmokeService.readFrame(path, true, true);
    const asset = await ImportService.createManagedAsset(path, '示例 · 细节与色彩.png');
    const session = EditorSessionService.createSessionFromAsset(asset);
    const before = JSON.stringify(session);
    const cases = AdjustmentPreviewNativeSmokeService.detailCases();
    const results: DetailParityEvidence[] = [];
    for (let index = 0; index < cases.length; index += 1) {
      const started = Date.now();
      const item = cases[index];
      const edited = EditorSessionService.cloneSession(session);
      const layer = edited.document.layers.find((entry: EditorLayer): boolean => entry.id === edited.selectedLayerId);
      if (layer === undefined) throw new Error('细节与色彩示例图层不存在');
      layer.adjustments = item.adjustments;
      const a = item.adjustments;
      const hasSpatial = a.texture !== 0 || a.clarity !== 0 || a.sharpening !== 0 || a.noiseReduction !== 0;
      const maximumNativeTsDelta = hasSpatial ? AdjustmentPreviewNativeSmokeService.verifySpatialMath(a) : -1;
      const interactive = await AdjustmentPreviewNativeSmokeService.renderFrame(context, layer, true, 201 + index * 2, DETAIL_WIDTH, true);
      const settled = await AdjustmentPreviewNativeSmokeService.renderFrame(context, layer, false, 202 + index * 2, DETAIL_WIDTH, true);
      const exportPath = `${directory}/${item.name}.png`;
      const output = await CanvasExportService.renderCanvas(edited, exportPath, {
        format: 'PNG', quality: 100, width: DETAIL_WIDTH, height: DETAIL_HEIGHT,
        colorProfile: 'sRGB', metadataPolicy: '移除全部信息', transparentBackground: true, outputSharpening: 0
      });
      const exported = await AdjustmentPreviewNativeSmokeService.readFrame(exportPath, false, true);
      const previewChange = AdjustmentPreviewNativeSmokeService.pixelDifference(original, settled);
      const exportChange = AdjustmentPreviewNativeSmokeService.pixelDifference(original, exported);
      const previewParity = AdjustmentPreviewNativeSmokeService.pixelDifference(interactive, settled);
      const exportParity = AdjustmentPreviewNativeSmokeService.pixelDifference(settled, exported);
      if (interactive.usedOriginalSource || settled.usedOriginalSource || previewChange.changedPixels === 0 ||
        exportChange.changedPixels === 0 || output.bytesWritten <= 0 || output.usedDirectSourcePath) {
        throw new Error(`${item.name}: 非中性调整没有实际预览或导出效果`);
      }
      if (previewParity.maximumRgbDelta > 1) throw new Error(`${item.name}: 同尺寸拖动与松手像素不一致`);
      // 此夹具没有缩放、变换或透明遮罩；画布合成须保持像素中心，不能引入半像素偏移。
      if (exportParity.maximumRgbDelta > 1) throw new Error(`${item.name}: 同尺寸预览与导出像素不一致`);
      const result: DetailParityEvidence = {
        name: item.name, spatialModelVersion: a.spatialModelVersion === 2 ? 2 : 1,
        hslModelVersion: a.hslModelVersion === 2 ? 2 : 1, nativeSpatialVerified: hasSpatial,
        maximumNativeTsDelta, hslExecution: item.name.includes('hsl') ? 'typescript-v2' : 'inactive',
        interactiveWidth: interactive.width, settledWidth: settled.width, exportWidth: exported.width,
        previewChangedPixels: previewChange.changedPixels, exportChangedPixels: exportChange.changedPixels,
        maximumPreviewSourceDelta: previewChange.maximumRgbDelta, maximumExportSourceDelta: exportChange.maximumRgbDelta,
        maximumInteractiveSettledDelta: previewParity.maximumRgbDelta, maximumPreviewExportDelta: exportParity.maximumRgbDelta,
        exportBytes: output.bytesWritten, elapsedMs: Date.now() - started
      };
      results.push(result);
      hilog.info(LOG_DOMAIN, LOG_TAG, 'DETAIL %{public}s', JSON.stringify(result));
    }
    const afterBytes = WorkflowExecutionRuntimeService.readExactBytes(path, 0, fileIo.statSync(path).size);
    if (JSON.stringify(session) !== before || !AdjustmentPreviewNativeSmokeService.equalBytes(sourceBytes, afterBytes)) {
      throw new Error('细节与色彩验证改写了原始会话或示例原图');
    }
    return results;
  }

  private static detailCases(): ToneMathCase[] {
    const cases: ToneMathCase[] = [];
    const create = (name: string): LayerAdjustments => {
      const adjustments = AdjustmentPipelineService.defaultAdjustments();
      adjustments.spatialModelVersion = 2;
      adjustments.hslModelVersion = 2;
      cases.push({ name, adjustments, brightness: 0 });
      return adjustments;
    };
    create('spatial-texture').texture = 80;
    create('spatial-clarity').clarity = 80;
    create('spatial-sharpening').sharpening = 80;
    create('spatial-noise-reduction').noiseReduction = 100;
    const combined = create('spatial-combined');
    combined.texture = 45; combined.clarity = 35; combined.sharpening = 35; combined.noiseReduction = 50;
    create('hsl-hue').hsl.blue.hue = 35;
    create('hsl-saturation').hsl.blue.saturation = -60;
    create('hsl-luminance').hsl.blue.luminance = 35;
    const all = create('spatial-hsl-combined');
    all.texture = 45; all.clarity = 35; all.sharpening = 35; all.noiseReduction = 50;
    all.hsl.blue.hue = 20; all.hsl.blue.saturation = 40; all.hsl.blue.luminance = 20;
    return cases;
  }

  private static verifySpatialMath(adjustments: LayerAdjustments): number {
    const pixels = AdjustmentPreviewNativeSmokeService.detailFixture();
    const expected = new Uint8Array(pixels);
    const scale = photographicSpatialScale(DETAIL_WIDTH, DETAIL_HEIGHT);
    const reference = new PhotographicSpatialProcessor(expected, DETAIL_WIDTH, DETAIL_HEIGHT, adjustments, scale);
    while (!reference.renderNextRows(8)) { /* 仅 320×240 有界夹具；不在此执行用户照片。 */ }
    const handle = NativeAdjustmentRenderService.createSpatial(pixels, DETAIL_WIDTH, DETAIL_HEIGHT, adjustments, scale);
    try {
      while (!NativeAdjustmentRenderService.renderSpatialRows(handle, 8)) { /* 真实平台 NAPI，不用替身。 */ }
    } finally {
      NativeAdjustmentRenderService.disposeSpatial(handle);
    }
    let maximum = 0;
    for (let index = 0; index < pixels.length; index += 1) {
      if (index % 4 === 3 && pixels[index] !== expected[index]) throw new Error('Native 空间滤镜改变 alpha');
      maximum = Math.max(maximum, Math.abs(pixels[index] - expected[index]));
    }
    if (maximum > 1) throw new Error(`Native 空间滤镜与 TS 参考不一致，最大差 ${maximum}`);
    return maximum;
  }

  private static pixelDifference(left: PreviewSampleFrame, right: PreviewSampleFrame): PixelDifference {
    const a = left.pixels;
    const b = right.pixels;
    if (a === undefined || b === undefined || left.width !== DETAIL_WIDTH || left.height !== DETAIL_HEIGHT ||
      left.width !== right.width || left.height !== right.height || a.length !== DETAIL_WIDTH * DETAIL_HEIGHT * 4 ||
      a.length !== b.length) throw new Error('细节验证缺少真实同尺寸像素');
    let maximumRgbDelta = 0;
    let changedPixels = 0;
    for (let offset = 0; offset < a.length; offset += 4) {
      if (a[offset + 3] !== 255 || b[offset + 3] !== 255) throw new Error('细节或导出改变不透明 alpha');
      let delta = 0;
      for (let channel = 0; channel < 3; channel += 1) delta = Math.max(delta, Math.abs(a[offset + channel] - b[offset + channel]));
      if (delta > 0) changedPixels += 1;
      maximumRgbDelta = Math.max(maximumRgbDelta, delta);
    }
    return { maximumRgbDelta, changedPixels };
  }

  private static detailFixture(): Uint8Array {
    const colors: number[][] = [[32, 32, 32], [88, 88, 88], [144, 144, 144], [208, 208, 208],
      [180, 64, 48], [48, 168, 72], [48, 72, 184], [208, 176, 48],
      [40, 144, 152], [168, 56, 152], [176, 120, 88], [40, 64, 88]];
    const pixels = new Uint8Array(DETAIL_WIDTH * DETAIL_HEIGHT * 4);
    for (let y = 0; y < DETAIL_HEIGHT; y += 1) {
      for (let x = 0; x < DETAIL_WIDTH; x += 1) {
        const color = colors[Math.floor(y * ROWS / DETAIL_HEIGHT) * COLUMNS + Math.floor(x * COLUMNS / DETAIL_WIDTH)];
        const detail = 10 * Math.sin(x * Math.PI / 2) + 15 * Math.sin(y * Math.PI / 10) +
          18 * Math.sin((x + y) * Math.PI / 40) + ((x * 17 + y * 31) % 13) - 6;
        const offset = (y * DETAIL_WIDTH + x) * 4;
        for (let channel = 0; channel < 3; channel += 1) pixels[offset + channel] = Math.max(0, Math.min(255, Math.round(color[channel] + detail)));
        pixels[offset + 3] = 255;
      }
    }
    return pixels;
  }

  private static async verifyCurveFrames(context: common.Context, sourceLayer: EditorLayer,
    original: PreviewSampleFrame): Promise<CurveParityEvidence[]> {
    const evidence: CurveParityEvidence[] = [];
    const outputs: number[] = [0.04, 0.48];
    for (let index = 0; index < outputs.length; index += 1) {
      const layer = JSON.parse(JSON.stringify(sourceLayer)) as EditorLayer;
      layer.adjustments = AdjustmentPipelineService.defaultAdjustments();
      layer.adjustments.toneModelVersion = 2;
      layer.adjustments.toneCurve = [{ input: 0, output: 0 }, { input: 0.25, output: outputs[index] },
        { input: 0.5, output: 0.5 }, { input: 0.75, output: 0.75 }, { input: 1, output: 1 }];
      const maximumNativeTsDelta = AdjustmentPreviewNativeSmokeService.verifyCurveMath(layer);
      const started = Date.now();
      // Shared PCHIP LUT uses Native; the numerical check above is an independent TS oracle.
      const interactive = await AdjustmentPreviewNativeSmokeService.renderFrame(context, layer, true, 101 + index * 2);
      const settled = await AdjustmentPreviewNativeSmokeService.renderFrame(context, layer, false, 102 + index * 2);
      const elapsedMs = Date.now() - started;
      if (interactive.usedOriginalSource || settled.usedOriginalSource || interactive.samples.length !== 48 ||
        settled.samples.length !== 48 || original.samples.length !== 48) throw new Error('主曲线没有有效预览样本');
      let maximumRgbDelta = 0;
      let maximumSourceDelta = 0;
      for (let channel = 0; channel < 48; channel += 1) {
        if (channel % 4 === 3) {
          if (interactive.samples[channel] !== 255 || settled.samples[channel] !== 255) throw new Error('主曲线改变 alpha');
        } else {
          maximumRgbDelta = Math.max(maximumRgbDelta, Math.abs(interactive.samples[channel] - settled.samples[channel]));
          maximumSourceDelta = Math.max(maximumSourceDelta, Math.abs(settled.samples[channel] - original.samples[channel]));
        }
      }
      if (maximumRgbDelta > 1 || maximumSourceDelta < 5) throw new Error('主曲线拖动/松手不一致或未生效');
      for (const frame of [interactive, settled]) {
        for (let gray = 0; gray < 4; gray += 1) {
          const offset = gray * 4;
          if (frame.samples[offset] !== frame.samples[offset + 1] || frame.samples[offset + 1] !== frame.samples[offset + 2] ||
            (gray > 0 && frame.samples[offset] < frame.samples[offset - 4])) throw new Error('主曲线灰阶偏色或反转');
        }
        for (const offset of [24, 44]) {
          if (!(frame.samples[offset] < frame.samples[offset + 1] && frame.samples[offset + 1] < frame.samples[offset + 2])) {
            throw new Error('主曲线使蓝色通道顺序反转');
          }
        }
      }
      const result: CurveParityEvidence = { shadowOutput: outputs[index], maximumRgbDelta, maximumSourceDelta,
        neutralGrayMonotone: true, blueChannelOrder: true, interactiveWidth: interactive.width, settledWidth: settled.width,
        elapsedMs, maximumNativeTsDelta };
      evidence.push(result);
      hilog.info(LOG_DOMAIN, LOG_TAG, 'CURVE %{public}s', JSON.stringify(result));
    }
    return evidence;
  }

  private static verifyCurveMath(layer: EditorLayer): number {
    const adjustments = layer.adjustments;
    if (adjustments === undefined || adjustments.toneModelVersion !== 2) throw new Error('曲线自检必须使用独立 v2 配方');
    const fixtures = AdjustmentPreviewNativeSmokeService.numericalFixture();
    const pixels = new Uint8Array(fixtures);
    NativeAdjustmentRenderService.applyBasic(pixels, fixtures.length / 4, 1, layer, adjustments);
    const decode = createSrgbToLinearByteLut();
    const encode = createLinearToSrgbLut();
    const curve = createPhotographicCurveLut(adjustments.toneCurve);
    const output: number[] = [0, 0, 0];
    let maximum = 0;
    // verifyCurveFrames creates these recipes from neutral defaults: this oracle
    // isolates the new master-curve stage instead of comparing two Native frames.
    for (let offset = 0; offset < fixtures.length; offset += 4) {
      const red = decode[fixtures[offset]];
      const green = decode[fixtures[offset + 1]];
      const blue = decode[fixtures[offset + 2]];
      const encodedY = sampleAdjustmentCurveLut(encode, red * 0.2126 + green * 0.7152 + blue * 0.0722);
      const targetY = srgbToLinearChannel(sampleAdjustmentCurveLut(curve, encodedY));
      remapPhotographicLuminance(red, green, blue, targetY, output);
      for (let channel = 0; channel < 3; channel += 1) {
        const expected = Math.round(sampleAdjustmentCurveLut(encode, output[channel]) * 255);
        maximum = Math.max(maximum, Math.abs(expected - pixels[offset + channel]));
      }
      if (pixels[offset + 3] !== fixtures[offset + 3]) throw new Error('原生主曲线改变 alpha');
    }
    if (maximum > 1) throw new Error(`原生主曲线与 TS 算法不一致，最大差 ${maximum}`);
    return maximum;
  }

  /** Real NAPI output is compared with the production TS kernels, never two native renders. */
  private static verifyToneMath(layer: EditorLayer): ToneMathEvidence[] {
    const fixtures = AdjustmentPreviewNativeSmokeService.numericalFixture();
    const cases = AdjustmentPreviewNativeSmokeService.toneCases();
    const decode = createSrgbToLinearByteLut();
    const encode = createLinearToSrgbLut();
    const evidence: ToneMathEvidence[] = [];
    let whiteBalanceZeroRgb: number[] = [];
    for (let index = 0; index < cases.length; index += 1) {
      const item = cases[index];
      const a = item.adjustments;
      const input: AdjustmentGlobalToneInput = {
        exposure: a.exposure, brightness: item.brightness, contrast: a.contrast, highlights: a.highlights,
        shadows: a.shadows, whites: a.whites, blacks: a.blacks, temperature: a.temperature, tint: a.tint,
        vibrance: a.vibrance, saturation: a.saturation, dehaze: a.dehaze
      };
      const pixels = new Uint8Array(fixtures);
      const testLayer = JSON.parse(JSON.stringify(layer)) as EditorLayer;
      testLayer.brightness = item.brightness;
      NativeAdjustmentRenderService.applyBasic(pixels, fixtures.length / 4, 1, testLayer, a);
      const v2 = createPhotographicToneKernel(input);
      const legacy = createAdjustmentGlobalToneKernel(input);
      const result: number[] = [0, 0, 0];
      let maximumRgbDelta = 0;
      let previousGray = -1;
      const checksNeutralGray = a.temperature === 0 && a.tint === 0;
      for (let offset = 0; offset < fixtures.length; offset += 4) {
        if (a.toneModelVersion === 2) {
          applyPhotographicTone(decode[fixtures[offset]], decode[fixtures[offset + 1]], decode[fixtures[offset + 2]], v2, result);
        } else {
          applyAdjustmentGlobalTone(decode[fixtures[offset]], decode[fixtures[offset + 1]], decode[fixtures[offset + 2]], legacy, result);
        }
        for (let channel = 0; channel < 3; channel += 1) {
          const expected = Math.round(sampleAdjustmentCurveLut(encode, result[channel]) * 255);
          maximumRgbDelta = Math.max(maximumRgbDelta, Math.abs(expected - pixels[offset + channel]));
        }
        if (pixels[offset + 3] !== fixtures[offset + 3]) throw new Error(`${item.name}: alpha 被改变`);
        if (offset < 256 * 4 && checksNeutralGray) {
          if (pixels[offset] < previousGray || pixels[offset] !== pixels[offset + 1] || pixels[offset + 1] !== pixels[offset + 2]) {
            throw new Error(`${item.name}: 灰阶出现色偏或明暗顺序反转`);
          }
          previousGray = pixels[offset];
        }
      }
      if (maximumRgbDelta > 1) throw new Error(`${item.name}: Native/TS 最大差 ${maximumRgbDelta}`);
      const darkSkyRgb: number[] = [pixels[1024], pixels[1025], pixels[1026]];
      if (item.name === 'v2-contrast-10' && !(darkSkyRgb[0] > 0 && darkSkyRgb[0] < darkSkyRgb[1] && darkSkyRgb[1] < darkSkyRgb[2])) {
        throw new Error('v2 轻微对比度使暗蓝天空提前通道裁切或反色');
      }
      if (item.name === 'v1-contrast-10' && (darkSkyRgb[0] !== 0 || darkSkyRgb[1] !== 0 || darkSkyRgb[2] !== 38)) {
        throw new Error('v1 旧配方基线改变，不能静默重解释已保存项目');
      }
      if (item.name === 'v2-wb-zero') whiteBalanceZeroRgb = [pixels[1020], pixels[1021], pixels[1022]];
      if (item.name === 'v2-wb-epsilon-brightness') {
        if (whiteBalanceZeroRgb.length !== 3) throw new Error('缺少白平衡零点基线');
        for (let channel = 0; channel < 3; channel += 1) {
          if (Math.abs(pixels[1020 + channel] - whiteBalanceZeroRgb[channel]) > 1) {
            throw new Error('非零白平衡下轻微明暗调整导致高光跳色');
          }
        }
      }
      const value: ToneMathEvidence = {
        name: item.name, toneModelVersion: a.toneModelVersion === 2 ? 2 : 1,
        sampleCount: fixtures.length / 4, maximumRgbDelta, alphaPreserved: true,
        neutralGrayMonotone: checksNeutralGray, darkSkyRgb
      };
      evidence.push(value);
      hilog.info(LOG_DOMAIN, LOG_TAG, 'TONE %{public}s', JSON.stringify(value));
    }
    return evidence;
  }

  private static toneCases(): ToneMathCase[] {
    const cases: ToneMathCase[] = [];
    const create = (name: string, version: number = 2): ToneMathCase => {
      const adjustments = AdjustmentPipelineService.defaultAdjustments();
      adjustments.toneModelVersion = version;
      const item: ToneMathCase = { name, adjustments, brightness: 0 };
      cases.push(item);
      return item;
    };
    create('v1-neutral', 1);
    create('v1-contrast-10', 1).adjustments.contrast = 10;
    const legacy = create('v1-combined', 1);
    legacy.adjustments.contrast = 35;
    legacy.adjustments.shadows = 20;
    legacy.adjustments.temperature = 12;
    legacy.adjustments.saturation = -15;
    create('v2-neutral');
    create('v2-contrast-10').adjustments.contrast = 10;
    create('v2-contrast-70').adjustments.contrast = 70;
    create('v2-contrast-minus70').adjustments.contrast = -70;
    create('v2-exposure-plus1').adjustments.exposure = 1;
    create('v2-exposure-minus2').adjustments.exposure = -2;
    create('v2-brightness-60').brightness = 60;
    create('v2-shadows-80').adjustments.shadows = 80;
    create('v2-highlights-minus80').adjustments.highlights = -80;
    create('v2-whites-60').adjustments.whites = 60;
    create('v2-blacks-minus60').adjustments.blacks = -60;
    create('v2-dehaze-50').adjustments.dehaze = 50;
    const color = create('v2-relative-wb-vibrance');
    color.adjustments.temperature = 65;
    color.adjustments.tint = -30;
    color.adjustments.vibrance = 75;
    color.adjustments.saturation = 35;
    const extreme = create('v2-combined-extremes');
    extreme.adjustments.exposure = 2;
    extreme.adjustments.contrast = 100;
    extreme.adjustments.shadows = 100;
    extreme.adjustments.highlights = -100;
    extreme.adjustments.whites = -100;
    extreme.adjustments.blacks = 100;
    create('v2-wb-zero').adjustments.temperature = 100;
    const epsilon = create('v2-wb-epsilon-brightness');
    epsilon.adjustments.temperature = 100;
    epsilon.brightness = 1e-9;
    return cases;
  }

  private static numericalFixture(): Uint8Array {
    const colors: number[][] = [[20, 36, 64], [180, 120, 88], [251, 247, 233], [8, 12, 18],
      [255, 0, 0], [0, 255, 0], [0, 0, 255], [255, 255, 0], [0, 255, 255], [255, 0, 255]];
    const pixels = new Uint8Array((256 + colors.length) * 4);
    for (let index = 0; index < 256 + colors.length; index += 1) {
      for (let channel = 0; channel < 3; channel += 1) {
        pixels[index * 4 + channel] = index < 256 ? index : colors[index - 256][channel];
      }
      pixels[index * 4 + 3] = index === 265 ? 0 : 255;
    }
    return pixels;
  }

  private static async renderFrame(context: common.Context, layer: EditorLayer, interactive: boolean,
    version: number, sourceWidth: number = WIDTH, includePixels: boolean = false): Promise<PreviewSampleFrame> {
    const profile = resolveAdjustmentRenderProfile('pad', interactive ? 'interactive' : 'settled');
    const result = await AdjustmentPreviewService.render(context, layer, profile.longestEdge,
      AdjustmentPreviewService.createToken(version), {
        priorityCenterX: 0.5, priorityCenterY: 0.5, tileSize: profile.tileSize
      });
    try {
      if (!result.usedOriginalSource && result.pixelMap === undefined &&
        (result.uri === '' || result.uri === result.sourceUri)) {
        throw new Error('精调输出没有实际像素帧，不能以原图替代自检');
      }
      const frame = result.pixelMap === undefined
        ? await AdjustmentPreviewNativeSmokeService.readFrame(result.uri, result.usedOriginalSource, includePixels)
        : await AdjustmentPreviewNativeSmokeService.samplePixelMap(result.pixelMap, result.usedOriginalSource, includePixels);
      if (!result.usedOriginalSource && frame.width !== Math.min(sourceWidth, profile.longestEdge)) {
        throw new Error('未按真实交互/松手策略生成预览尺寸');
      }
      return frame;
    } finally {
      // Only this explicit run's newly rendered frame is released; never clear shared previews.
      try {
        if (result.pixelMap !== undefined) await result.pixelMap.release();
      } finally {
        AdjustmentPreviewService.discardUnpublishedPreview(result);
      }
    }
  }

  private static async readFrame(path: string, usedOriginalSource: boolean, includePixels: boolean = false): Promise<PreviewSampleFrame> {
    const file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
    let source: image.ImageSource | undefined = undefined;
    let pixelMap: image.PixelMap | undefined = undefined;
    try {
      // 解码器构造也可能失败；从 FD 取得后立即进入同一清理边界。
      source = image.createImageSource(file.fd);
      pixelMap = await source.createPixelMap({ desiredPixelFormat: image.PixelMapFormat.RGBA_8888, editable: false });
      return await AdjustmentPreviewNativeSmokeService.samplePixelMap(pixelMap, usedOriginalSource, includePixels);
    } finally {
      // 任意一个平台 release 抛错，其他资源也必须继续释放；异常最终交给 run 的失败摘要。
      try {
        if (pixelMap !== undefined) await pixelMap.release();
      } finally {
        try {
          if (source !== undefined) await source.release();
        } finally {
          fileIo.closeSync(file);
        }
      }
    }
  }

  /** Verify both decoded source/PNG profiles and direct native frames without retagging their color space. */
  private static async samplePixelMap(pixelMap: image.PixelMap, usedOriginalSource: boolean,
    includePixels: boolean = false): Promise<PreviewSampleFrame> {
    ImageColorProfileService.assertPixelMapProfile(pixelMap, 'sRGB');
    const info = await pixelMap.getImageInfo();
    const bytes = new ArrayBuffer(info.size.width * info.size.height * 4);
    await pixelMap.readPixelsToBuffer(bytes);
    return {
      width: info.size.width, height: info.size.height, usedOriginalSource,
      pixels: includePixels ? new Uint8Array(bytes) : undefined,
      samples: AdjustmentPreviewNativeSmokeService.sampleCenters(new Uint8Array(bytes), info.size.width, info.size.height)
    };
  }

  private static compareFrames(contrast: number, interactive: PreviewSampleFrame, settled: PreviewSampleFrame,
    original: PreviewSampleFrame): PreviewParityEvidence {
    const count = COLUMNS * ROWS * 4;
    if (interactive.samples.length !== count || settled.samples.length !== count || original.samples.length !== count) {
      throw new Error('色块抽样长度不匹配');
    }
    let maximumRgbDelta = 0;
    let maximumSourceDelta = 0;
    for (let index = 0; index < count; index += 1) {
      if (index % 4 === 3) {
        if (interactive.samples[index] !== 255 || settled.samples[index] !== 255 || original.samples[index] !== 255) {
          throw new Error('预览改变了不透明色块的 alpha');
        }
      } else {
        maximumRgbDelta = Math.max(maximumRgbDelta, Math.abs(interactive.samples[index] - settled.samples[index]));
        maximumSourceDelta = Math.max(maximumSourceDelta, Math.abs(settled.samples[index] - original.samples[index]));
      }
    }
    if (maximumRgbDelta > 2) throw new Error(`对比度 ${contrast} 拖动/松手色块不一致，最大 RGB 差 ${maximumRgbDelta}`);
    if (contrast !== 0 && maximumSourceDelta < 5) throw new Error(`对比度 ${contrast} 未实际改变色块`);
    const neutralReturnsOriginal = interactive.usedOriginalSource && settled.usedOriginalSource;
    if (contrast === 0 && (!neutralReturnsOriginal || maximumSourceDelta !== 0)) {
      throw new Error('对比度归零未无损返回原图');
    }
    return {
      contrast, interactiveWidth: interactive.width, interactiveHeight: interactive.height,
      settledWidth: settled.width, settledHeight: settled.height, maximumRgbDelta, maximumSourceDelta,
      opaqueSampleCount: COLUMNS * ROWS, neutralReturnsOriginal
    };
  }

  private static createFixture(): Uint8Array {
    const colors: number[][] = [
      [16, 16, 16], [64, 64, 64], [128, 128, 128], [240, 240, 240],
      [180, 64, 48], [48, 168, 72], [48, 72, 184], [208, 176, 48],
      [40, 144, 152], [168, 56, 152], [176, 120, 88], [40, 64, 88]
    ];
    const pixels = new Uint8Array(WIDTH * HEIGHT * 4);
    for (let y = 0; y < HEIGHT; y += 1) {
      for (let x = 0; x < WIDTH; x += 1) {
        const color = colors[Math.floor(y * ROWS / HEIGHT) * COLUMNS + Math.floor(x * COLUMNS / WIDTH)];
        const offset = (y * WIDTH + x) * 4;
        pixels[offset] = color[0];
        pixels[offset + 1] = color[1];
        pixels[offset + 2] = color[2];
        pixels[offset + 3] = 255;
      }
    }
    return pixels;
  }

  /** Broad uniform centers avoid confusing decoder interpolation with contrast parity. */
  private static sampleCenters(pixels: Uint8Array, width: number, height: number): number[] {
    const samples: number[] = [];
    for (let row = 0; row < ROWS; row += 1) {
      for (let column = 0; column < COLUMNS; column += 1) {
        const x = Math.floor((column + 0.5) * width / COLUMNS);
        const y = Math.floor((row + 0.5) * height / ROWS);
        const offset = (y * width + x) * 4;
        for (let channel = 0; channel < 4; channel += 1) samples.push(pixels[offset + channel]);
      }
    }
    return samples;
  }

  private static equalBytes(left: Uint8Array, right: Uint8Array): boolean {
    if (left.length !== right.length) return false;
    for (let index = 0; index < left.length; index += 1) {
      if (left[index] !== right[index]) return false;
    }
    return true;
  }
}
