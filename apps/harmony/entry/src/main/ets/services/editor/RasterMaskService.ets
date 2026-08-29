import { common } from '@kit.AbilityKit';
import { taskpool } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import {
  ColorRangeMaskSpec,
  GroundMaskSpec,
  LayerMaskCapabilityReport,
  LayerMaskDescriptor,
  LayerMaskKind,
  LinearGradientMaskSpec,
  LoadedLayerMask,
  LuminanceRangeMaskSpec,
  MaskBrushStroke,
  MaskCombineMode,
  MaskSize,
  RadialGradientMaskSpec,
  RasterMaskError,
  SemanticMaskProgress,
  SemanticMaskProgressHandler,
  SemanticMaskProgressPhase,
  SkyMaskSpec,
  StarMaskSpec
} from '../../models/LayerMaskContracts';
import {
  combineMasks,
  createColorRangeMask,
  createLinearGradientMask,
  createLuminanceRangeMask,
  createRadialGradientMask,
  createSolidMask,
  invertMask,
  paintBrushStroke,
  RasterBrushPoint,
  RasterBrushStroke,
  RasterLinearGradient,
  RasterMaskCombineMode,
  RasterRadialGradient,
  resampleMaskBilinear
} from './MaskRasterMath';
import {
  createGroundMaskCoverage,
  createSkyMaskCoverage,
  createStarMaskCoverage,
  RasterSemanticMaskPhase,
  RasterSkyMaskOptions,
  RasterStarMaskOptions,
  resolveSemanticAnalysisSize
} from './SemanticMaskMath';

const MASK_DIRECTORY_NAME: string = 'lumen-masks';
const MAXIMUM_MASK_EDGE: number = 16_384;
const MAXIMUM_MASK_PIXELS: number = 24_000_000;
const MAXIMUM_BRUSH_POINTS: number = 20_000;
const MAXIMUM_COLOR_DISTANCE: number = Math.sqrt(3 * 255 * 255);
const SEMANTIC_MASK_CANCELLED_MARKER: string = 'LUMEN_SEMANTIC_MASK_CANCELLED';
const SKY_MASK_ANALYSIS_LONGEST_EDGE: number = 1_280;
const RANGE_MASK_ANALYSIS_LONGEST_EDGE: number = 2_048;
const STAR_MASK_ANALYSIS_LONGEST_EDGE: number = 2_048;

export interface SemanticMaskCancelToken {
  cancelled: boolean;
  activeTask?: taskpool.Task;
}

@Concurrent
function semanticSkyWorker(
  sourceBuffer: ArrayBuffer,
  width: number,
  height: number,
  ground: boolean,
  sensitivity: number,
  featherRadius: number,
  edgeProtection: number
): ArrayBuffer {
  const options: RasterSkyMaskOptions = { sensitivity, featherRadius, edgeProtection };
  const checkpoint = (phase: RasterSemanticMaskPhase, completed: number, total: number): void => {
    if (taskpool.Task.isCanceled()) {
      throw new Error('LUMEN_SEMANTIC_MASK_CANCELLED');
    }
    taskpool.Task.sendData(phase === 'feathering' ? 2 : 1, completed, total);
  };
  const cancellationCheck = (): void => {
    if (taskpool.Task.isCanceled()) {
      throw new Error('LUMEN_SEMANTIC_MASK_CANCELLED');
    }
  };
  const coverage = ground ?
    createGroundMaskCoverage(
      new Uint8Array(sourceBuffer), width, height, options, checkpoint, cancellationCheck
    ) :
    createSkyMaskCoverage(
      new Uint8Array(sourceBuffer), width, height, options, checkpoint, cancellationCheck
    );
  cancellationCheck();
  return coverage.buffer;
}

@Concurrent
function semanticStarWorker(
  sourceBuffer: ArrayBuffer,
  width: number,
  height: number,
  sensitivity: number,
  radius: number,
  minimumBrightness: number,
  colorProtection: number
): ArrayBuffer {
  const options: RasterStarMaskOptions = { sensitivity, radius, minimumBrightness, colorProtection };
  const checkpoint = (_phase: RasterSemanticMaskPhase, completed: number, total: number): void => {
    if (taskpool.Task.isCanceled()) {
      throw new Error('LUMEN_SEMANTIC_MASK_CANCELLED');
    }
    taskpool.Task.sendData(1, completed, total);
  };
  const cancellationCheck = (): void => {
    if (taskpool.Task.isCanceled()) {
      throw new Error('LUMEN_SEMANTIC_MASK_CANCELLED');
    }
  };
  const coverage = createStarMaskCoverage(
    new Uint8Array(sourceBuffer), width, height, options, checkpoint, cancellationCheck
  );
  cancellationCheck();
  return coverage.buffer;
}

interface ImageSizeValue {
  width: number;
  height: number;
}

interface ImageInfoValue {
  size: ImageSizeValue;
}

interface ImageSourceHandle {
  source: image.ImageSource;
  file: fileIo.File;
}

interface DecodedRgba {
  pixels: Uint8Array;
  width: number;
  height: number;
}

interface CoverageStatistics {
  minimum: number;
  maximum: number;
  nonZeroPixelCount: number;
}

/**
 * 局部蒙版的真实像素与持久化底座。
 *
 * 每次修改都写入新的沙箱 PNG，不原地覆盖旧蒙版，因此撤销/重做和项目快照可以安全引用旧 URI。
 * PNG 的 R/G/B/A 都由同一个 8-bit 覆盖率生成；读取时以 Alpha 为权威覆盖率，RGB 负责可视化。
 */
export class RasterMaskService {
  private static pathSequence: number = 0;

  static getCapabilities(): LayerMaskCapabilityReport {
    return {
      rasterBrush: true,
      linearGradient: true,
      radialGradient: true,
      luminanceRange: true,
      colorRange: true,
      booleanComposition: true,
      semanticSky: true,
      semanticGround: true,
      semanticStars: true,
      semanticOffline: true,
      semanticPersistentPng: true,
      semanticImplementation: 'LOCAL_LANDSCAPE_HEURISTIC_V1',
      semanticLimitations: [
        '天空依赖顶部连通、场景颜色和边缘可信度，不等同于通用神经网络分割',
        '树枝、雾中山脊、倒影和复杂建筑边界仍可能需要画笔修边',
        '星点检测面向局部亮度峰值，会排除单通道热像素，但飞机灯和远处灯光仍可能误入'
      ]
    };
  }

  static defaultSkyMaskSpec(): SkyMaskSpec {
    return { sensitivity: 0.55, featherRadius: 6, edgeProtection: 0.68 };
  }

  static defaultGroundMaskSpec(): GroundMaskSpec {
    return RasterMaskService.defaultSkyMaskSpec();
  }

  static defaultStarMaskSpec(): StarMaskSpec {
    return { sensitivity: 0.58, radius: 2.5, minimumBrightness: 72, colorProtection: 0.18 };
  }

  static createSemanticCancelToken(): SemanticMaskCancelToken {
    return { cancelled: false };
  }

  static cancelSemantic(token: SemanticMaskCancelToken): void {
    token.cancelled = true;
    if (token.activeTask !== undefined) {
      try {
        taskpool.cancel(token.activeTask);
      } catch (_error) {
      }
    }
  }

  static async createBlank(
    context: common.Context,
    size: MaskSize,
    selected: boolean = false
  ): Promise<LayerMaskDescriptor> {
    RasterMaskService.assertSize(size.width, size.height);
    const coverage = createSolidMask(size.width, size.height, selected ? 255 : 0);
    return RasterMaskService.writeMask(context, coverage, size.width, size.height, 'blank');
  }

  /**
   * 让选区等受控栅格器复用同一套灰度 Alpha PNG、原子写入与完整复解码校验。
   * 调用方仍必须提供严格匹配 width × height 的单通道覆盖率。
   */
  static async createFromCoverage(
    context: common.Context,
    size: MaskSize,
    coverage: Uint8Array,
    kind: LayerMaskKind = 'combined'
  ): Promise<LayerMaskDescriptor> {
    RasterMaskService.assertSize(size.width, size.height);
    if (coverage.length !== size.width * size.height) {
      throw new RasterMaskError('MASK_ENCODING_INVALID', '覆盖率缓冲区与蒙版尺寸不一致', false);
    }
    return RasterMaskService.writeMask(context, coverage, size.width, size.height, kind);
  }

  static async applyBrushStroke(
    context: common.Context,
    maskUri: string,
    stroke: MaskBrushStroke
  ): Promise<LayerMaskDescriptor> {
    RasterMaskService.assertBrushStroke(stroke);
    const loaded = await RasterMaskService.load(maskUri);
    const points: RasterBrushPoint[] = [];
    for (let index = 0; index < stroke.points.length; index += 1) {
      points.push({
        x: stroke.points[index].x,
        y: stroke.points[index].y,
        pressure: stroke.points[index].pressure
      });
    }
    const rasterStroke: RasterBrushStroke = {
      points,
      radius: stroke.radius,
      hardness: stroke.hardness,
      flow: stroke.flow,
      erase: stroke.mode === 'erase'
    };
    try {
      const coverage = paintBrushStroke(
        loaded.coverage,
        loaded.descriptor.width,
        loaded.descriptor.height,
        rasterStroke
      );
      return RasterMaskService.writeMask(
        context,
        coverage,
        loaded.descriptor.width,
        loaded.descriptor.height,
        'brush'
      );
    } catch (error) {
      throw RasterMaskService.asMathError(error as Error, '无法栅格化画笔笔划');
    }
  }

  static async createLinearGradient(
    context: common.Context,
    size: MaskSize,
    spec: LinearGradientMaskSpec
  ): Promise<LayerMaskDescriptor> {
    RasterMaskService.assertSize(size.width, size.height);
    RasterMaskService.assertUnit(spec.hardness, '线性渐变硬度');
    const rasterSpec: RasterLinearGradient = {
      startX: spec.startX,
      startY: spec.startY,
      endX: spec.endX,
      endY: spec.endY,
      hardness: spec.hardness,
      invert: spec.invert
    };
    try {
      const coverage = createLinearGradientMask(size.width, size.height, rasterSpec);
      return RasterMaskService.writeMask(context, coverage, size.width, size.height, 'linear-gradient');
    } catch (error) {
      throw RasterMaskService.asMathError(error as Error, '无法生成线性渐变蒙版');
    }
  }

  static async createRadialGradient(
    context: common.Context,
    size: MaskSize,
    spec: RadialGradientMaskSpec
  ): Promise<LayerMaskDescriptor> {
    RasterMaskService.assertSize(size.width, size.height);
    RasterMaskService.assertUnit(spec.hardness, '径向渐变硬度');
    const rasterSpec: RasterRadialGradient = {
      centerX: spec.centerX,
      centerY: spec.centerY,
      radiusX: spec.radiusX,
      radiusY: spec.radiusY,
      hardness: spec.hardness,
      invert: spec.invert
    };
    try {
      const coverage = createRadialGradientMask(size.width, size.height, rasterSpec);
      return RasterMaskService.writeMask(context, coverage, size.width, size.height, 'radial-gradient');
    } catch (error) {
      throw RasterMaskService.asMathError(error as Error, '无法生成径向渐变蒙版');
    }
  }

  static async createLuminanceRange(
    context: common.Context,
    sourceUri: string,
    spec: LuminanceRangeMaskSpec
  ): Promise<LayerMaskDescriptor> {
    RasterMaskService.assertByte(spec.minimum, '亮度下限');
    RasterMaskService.assertByte(spec.maximum, '亮度上限');
    RasterMaskService.assertByte(spec.feather, '亮度羽化');
    if (spec.minimum > spec.maximum) {
      throw new RasterMaskError('INVALID_PARAMETER', '亮度下限不能大于亮度上限', true);
    }
    // 范围选择保存有界软蒙版，最终预览和导出再按归一坐标采样。
    const decoded = await RasterMaskService.decodeSourceRgba(
      sourceUri, RANGE_MASK_ANALYSIS_LONGEST_EDGE
    );
    try {
      const coverage = createLuminanceRangeMask(
        decoded.pixels,
        decoded.width,
        decoded.height,
        spec.minimum,
        spec.maximum,
        spec.feather,
        spec.invert
      );
      return RasterMaskService.writeMask(
        context, coverage, decoded.width, decoded.height, 'luminance-range'
      );
    } catch (error) {
      throw RasterMaskService.asMathError(error as Error, '无法生成亮度范围蒙版');
    }
  }

  static async createColorRange(
    context: common.Context,
    sourceUri: string,
    spec: ColorRangeMaskSpec
  ): Promise<LayerMaskDescriptor> {
    RasterMaskService.assertByte(spec.target.red, '目标红色');
    RasterMaskService.assertByte(spec.target.green, '目标绿色');
    RasterMaskService.assertByte(spec.target.blue, '目标蓝色');
    RasterMaskService.assertRange(spec.tolerance, 0, MAXIMUM_COLOR_DISTANCE, '颜色容差');
    RasterMaskService.assertRange(spec.feather, 0, MAXIMUM_COLOR_DISTANCE, '颜色羽化');
    const decoded = await RasterMaskService.decodeSourceRgba(
      sourceUri, RANGE_MASK_ANALYSIS_LONGEST_EDGE
    );
    try {
      const coverage = createColorRangeMask(
        decoded.pixels,
        decoded.width,
        decoded.height,
        spec.target.red,
        spec.target.green,
        spec.target.blue,
        spec.tolerance,
        spec.feather,
        spec.invert
      );
      return RasterMaskService.writeMask(context, coverage, decoded.width, decoded.height, 'color-range');
    } catch (error) {
      throw RasterMaskService.asMathError(error as Error, '无法生成颜色范围蒙版');
    }
  }

  /**
   * 从本地源图真实分析顶部连通天空。分析在 TaskPool 执行，结果沿用不可变 GRAY_ALPHA_8 PNG。
   */
  static async createSkyMask(
    context: common.Context,
    sourceUri: string,
    spec?: SkyMaskSpec,
    token?: SemanticMaskCancelToken,
    progressHandler?: SemanticMaskProgressHandler
  ): Promise<LayerMaskDescriptor> {
    const resolvedSpec = spec === undefined ? RasterMaskService.defaultSkyMaskSpec() : spec;
    return RasterMaskService.createSkyOrGroundMask(
      context, sourceUri, resolvedSpec, false, token, progressHandler
    );
  }

  /** 地景和同参数天空在源图可见像素域内严格互补。 */
  static async createGroundMask(
    context: common.Context,
    sourceUri: string,
    spec?: GroundMaskSpec,
    token?: SemanticMaskCancelToken,
    progressHandler?: SemanticMaskProgressHandler
  ): Promise<LayerMaskDescriptor> {
    const resolvedSpec = spec === undefined ? RasterMaskService.defaultGroundMaskSpec() : spec;
    return RasterMaskService.createSkyOrGroundMask(
      context, sourceUri, resolvedSpec, true, token, progressHandler
    );
  }

  /**
   * 检测本地 RGBA 中的多通道局部亮度峰值；不使用网络或演示素材，结果可继续组合、反转和画笔修边。
   */
  static async createStarMask(
    context: common.Context,
    sourceUri: string,
    spec?: StarMaskSpec,
    token?: SemanticMaskCancelToken,
    progressHandler?: SemanticMaskProgressHandler
  ): Promise<LayerMaskDescriptor> {
    const resolvedSpec = spec === undefined ? RasterMaskService.defaultStarMaskSpec() : spec;
    RasterMaskService.assertStarMaskSpec(resolvedSpec);
    const activeToken = token === undefined ? RasterMaskService.createSemanticCancelToken() : token;
    RasterMaskService.assertSemanticNotCancelled(activeToken);
    RasterMaskService.assertSemanticTokenAvailable(activeToken);
    RasterMaskService.emitSemanticProgress(progressHandler, 'decoding', 0, 1, 0);
    // 星点需要比天空保留更多小尺度信息，但仍不应按相机原片的数千万像素阻塞交互。
    const decoded = await RasterMaskService.decodeSourceRgba(
      sourceUri, STAR_MASK_ANALYSIS_LONGEST_EDGE
    );
    RasterMaskService.assertSemanticNotCancelled(activeToken);
    RasterMaskService.emitSemanticProgress(progressHandler, 'decoding', 1, 1, 0.14);
    try {
      const task = new taskpool.Task(
        'lumen-semantic-stars', semanticStarWorker, decoded.pixels.buffer, decoded.width, decoded.height,
        resolvedSpec.sensitivity, resolvedSpec.radius, resolvedSpec.minimumBrightness,
        resolvedSpec.colorProtection
      );
      const coverage = await RasterMaskService.executeSemanticTask(
        task, decoded, activeToken, progressHandler, false
      );
      RasterMaskService.assertConfidentSemanticCoverage(coverage, 'stars');
      RasterMaskService.emitSemanticProgress(progressHandler, 'encoding', 0, 1, 0.90);
      const descriptor = await RasterMaskService.writeMask(
        context, coverage, decoded.width, decoded.height, 'stars'
      );
      return RasterMaskService.finishSemanticWrite(descriptor, activeToken, progressHandler);
    } catch (error) {
      throw RasterMaskService.normalizeSemanticError(error as Error, activeToken, '无法生成星点蒙版');
    } finally {
      activeToken.activeTask = undefined;
    }
  }

  static async combine(
    context: common.Context,
    leftMaskUri: string,
    rightMaskUri: string,
    mode: MaskCombineMode
  ): Promise<LayerMaskDescriptor> {
    const left = await RasterMaskService.load(leftMaskUri);
    const right = await RasterMaskService.load(rightMaskUri);
    try {
      // 已挂接的左蒙版定义目标画布；生成器可能按原图或预览尺寸产生右蒙版，统一按归一坐标
      // 双线性重采样后再做像素级布尔运算，避免尺寸差异把真实组合退化成错误提示。
      const normalizedRight = left.descriptor.width === right.descriptor.width &&
        left.descriptor.height === right.descriptor.height
        ? right.coverage
        : resampleMaskBilinear(
          right.coverage,
          right.descriptor.width,
          right.descriptor.height,
          left.descriptor.width,
          left.descriptor.height
        );
      const coverage = combineMasks(left.coverage, normalizedRight, mode as RasterMaskCombineMode);
      return RasterMaskService.writeMask(
        context, coverage, left.descriptor.width, left.descriptor.height, 'combined'
      );
    } catch (error) {
      throw RasterMaskService.asMathError(error as Error, '无法组合蒙版');
    }
  }

  static async invert(context: common.Context, maskUri: string): Promise<LayerMaskDescriptor> {
    const loaded = await RasterMaskService.load(maskUri);
    try {
      const coverage = invertMask(loaded.coverage);
      return RasterMaskService.writeMask(
        context, coverage, loaded.descriptor.width, loaded.descriptor.height, 'inverted'
      );
    } catch (error) {
      throw RasterMaskService.asMathError(error as Error, '无法反转蒙版');
    }
  }

  private static async createSkyOrGroundMask(
    context: common.Context,
    sourceUri: string,
    spec: SkyMaskSpec,
    ground: boolean,
    token?: SemanticMaskCancelToken,
    progressHandler?: SemanticMaskProgressHandler
  ): Promise<LayerMaskDescriptor> {
    RasterMaskService.assertSkyMaskSpec(spec);
    const activeToken = token === undefined ? RasterMaskService.createSemanticCancelToken() : token;
    RasterMaskService.assertSemanticNotCancelled(activeToken);
    RasterMaskService.assertSemanticTokenAvailable(activeToken);
    RasterMaskService.emitSemanticProgress(progressHandler, 'decoding', 0, 1, 0);
    // 语义蒙版按有界分析图工作，预览和导出会按归一坐标双线性采样该蒙版。
    // 这避免为一次交互识别解码、遍历并重新编码完整的 24MP/50MP 原片。
    const decoded = await RasterMaskService.decodeSourceRgba(
      sourceUri, SKY_MASK_ANALYSIS_LONGEST_EDGE
    );
    RasterMaskService.assertSemanticNotCancelled(activeToken);
    RasterMaskService.emitSemanticProgress(progressHandler, 'decoding', 1, 1, 0.14);
    try {
      const task = new taskpool.Task(
        ground ? 'lumen-semantic-ground' : 'lumen-semantic-sky',
        semanticSkyWorker,
        decoded.pixels.buffer,
        decoded.width,
        decoded.height,
        ground,
        spec.sensitivity,
        spec.featherRadius,
        spec.edgeProtection
      );
      const coverage = await RasterMaskService.executeSemanticTask(
        task, decoded, activeToken, progressHandler, true
      );
      if (!ground) RasterMaskService.assertConfidentSemanticCoverage(coverage, 'sky');
      RasterMaskService.emitSemanticProgress(progressHandler, 'encoding', 0, 1, 0.90);
      const kind: LayerMaskKind = ground ? 'ground' : 'sky';
      const descriptor = await RasterMaskService.writeMask(
        context, coverage, decoded.width, decoded.height, kind
      );
      return RasterMaskService.finishSemanticWrite(descriptor, activeToken, progressHandler);
    } catch (error) {
      throw RasterMaskService.normalizeSemanticError(
        error as Error, activeToken, ground ? '无法生成地景蒙版' : '无法生成天空蒙版'
      );
    } finally {
      activeToken.activeTask = undefined;
    }
  }

  private static async executeSemanticTask(
    task: taskpool.Task,
    decoded: DecodedRgba,
    token: SemanticMaskCancelToken,
    progressHandler: SemanticMaskProgressHandler | undefined,
    hasFeatherPhase: boolean
  ): Promise<Uint8Array> {
    try {
      task.setTransferList([decoded.pixels.buffer]);
    } catch (error) {
      throw new RasterMaskError(
        'TASK_FAILED',
        `无法把源图像素安全转移到语义蒙版任务：${RasterMaskService.messageOf(error as Error)}`,
        true
      );
    }
    let greatestAnalysis = 0;
    let greatestFeather = 0;
    task.onReceiveData((phaseCode: number, completed: number, total: number): void => {
      const ratio = total <= 0 ? 0 : Math.max(0, Math.min(1, completed / total));
      if (phaseCode === 2 && hasFeatherPhase) {
        greatestFeather = Math.max(greatestFeather, ratio);
        RasterMaskService.emitSemanticProgress(
          progressHandler, 'feathering', completed, total, 0.70 + greatestFeather * 0.20
        );
      } else {
        greatestAnalysis = Math.max(greatestAnalysis, ratio);
        const span = hasFeatherPhase ? 0.56 : 0.76;
        RasterMaskService.emitSemanticProgress(
          progressHandler, 'analyzing', completed, total, 0.14 + greatestAnalysis * span
        );
      }
    });
    token.activeTask = task;
    try {
      RasterMaskService.assertSemanticNotCancelled(token);
      const payload = await taskpool.execute(task, taskpool.Priority.HIGH) as ArrayBuffer;
      RasterMaskService.assertSemanticNotCancelled(token);
      if (payload.byteLength !== decoded.width * decoded.height) {
        throw new RasterMaskError('TASK_FAILED', '语义蒙版任务返回了错误长度的覆盖率', false);
      }
      return new Uint8Array(payload);
    } finally {
      task.onReceiveData();
      if (token.activeTask === task) {
        token.activeTask = undefined;
      }
    }
  }

  private static finishSemanticWrite(
    descriptor: LayerMaskDescriptor,
    token: SemanticMaskCancelToken,
    progressHandler?: SemanticMaskProgressHandler
  ): LayerMaskDescriptor {
    if (token.cancelled) {
      if (fileIo.accessSync(descriptor.maskUri)) {
        try {
          fileIo.unlinkSync(descriptor.maskUri);
        } catch (_error) {
        }
      }
      throw new RasterMaskError('CANCELLED', '语义蒙版生成已取消', true);
    }
    RasterMaskService.emitSemanticProgress(progressHandler, 'encoding', 1, 1, 1);
    return descriptor;
  }

  /** 空结果和零星噪点必须作为“未识别到”返回，不能写盘后宣称识别成功。 */
  private static assertConfidentSemanticCoverage(coverage: Uint8Array, kind: 'sky' | 'stars'): void {
    let selectedPixels = 0;
    let maximum = 0;
    let coverageSum = 0;
    for (let index = 0; index < coverage.length; index += 1) {
      const value = coverage[index];
      maximum = Math.max(maximum, value);
      coverageSum += value;
      if (value >= 24) selectedPixels += 1;
    }
    const meanCoverage = coverage.length === 0 ? 0 : coverageSum / coverage.length;
    const accepted = kind === 'sky'
      ? maximum >= 48 && selectedPixels >= Math.max(24, Math.ceil(coverage.length * 0.0015)) &&
        meanCoverage >= 0.35
      : maximum >= 64 && selectedPixels >= 3 && coverageSum >= 192;
    if (accepted) return;
    throw new RasterMaskError(
      'NO_CONFIDENT_REGION',
      kind === 'sky'
        ? '未识别到可信天空，未创建蒙版；如果画面确有天空，可提高灵敏度后重试或使用画笔添加'
        : '未识别到可信星点，未创建蒙版；可提高星点灵敏度后重试',
      true
    );
  }

  private static emitSemanticProgress(
    progressHandler: SemanticMaskProgressHandler | undefined,
    phase: SemanticMaskProgressPhase,
    completed: number,
    total: number,
    fraction: number
  ): void {
    if (progressHandler === undefined) {
      return;
    }
    const progress: SemanticMaskProgress = {
      phase,
      completed,
      total,
      fraction: Math.max(0, Math.min(1, fraction))
    };
    progressHandler(progress);
  }

  private static assertSemanticTokenAvailable(token: SemanticMaskCancelToken): void {
    if (token.activeTask !== undefined) {
      throw new RasterMaskError('TASK_FAILED', '同一取消令牌不能同时执行多个语义蒙版任务', true);
    }
  }

  private static assertSemanticNotCancelled(token: SemanticMaskCancelToken): void {
    if (token.cancelled) {
      throw new RasterMaskError('CANCELLED', '语义蒙版生成已取消', true);
    }
  }

  private static assertSkyMaskSpec(spec: SkyMaskSpec): void {
    RasterMaskService.assertUnit(spec.sensitivity, '天空检测灵敏度');
    RasterMaskService.assertUnit(spec.edgeProtection, '天空边缘保护');
    RasterMaskService.assertRange(spec.featherRadius, 0, 64, '天空边界羽化');
    if (!Number.isInteger(spec.featherRadius)) {
      throw new RasterMaskError('INVALID_PARAMETER', '天空边界羽化必须是整数像素', true);
    }
  }

  private static assertStarMaskSpec(spec: StarMaskSpec): void {
    RasterMaskService.assertUnit(spec.sensitivity, '星点检测灵敏度');
    RasterMaskService.assertRange(spec.radius, 0, 8, '星点扩展半径');
    RasterMaskService.assertByte(spec.minimumBrightness, '星点最低亮度');
    RasterMaskService.assertUnit(spec.colorProtection, '星点色彩保护');
  }

  private static normalizeSemanticError(
    error: Error,
    token: SemanticMaskCancelToken,
    fallback: string
  ): RasterMaskError {
    if ((error as RasterMaskError).code !== undefined) {
      return error as RasterMaskError;
    }
    const message = RasterMaskService.messageOf(error);
    if (token.cancelled || message.indexOf(SEMANTIC_MASK_CANCELLED_MARKER) >= 0 ||
      message.toLowerCase().indexOf('cancel') >= 0) {
      return new RasterMaskError('CANCELLED', '语义蒙版生成已取消', true);
    }
    if (message.toLowerCase().indexOf('work limit') >= 0) {
      return new RasterMaskError('WORK_LIMIT_EXCEEDED', `${fallback}：计算量超过设备安全上限`, true);
    }
    return new RasterMaskError(
      'TASK_FAILED', message === '' ? fallback : `${fallback}：${message}`, true
    );
  }

  private static messageOf(error: Error): string {
    return error.message === undefined ? '' : error.message;
  }

  /** 完整解码并核对 PNG 尺寸、像素上限与灰度通道约束。 */
  static async validate(
    maskUri: string,
    expectedSize?: MaskSize
  ): Promise<LayerMaskDescriptor> {
    return (await RasterMaskService.load(maskUri, expectedSize)).descriptor;
  }

  /** probe 不是只看文件后缀；它会实际解码并返回覆盖率统计。 */
  static async probe(maskUri: string): Promise<LayerMaskDescriptor> {
    return (await RasterMaskService.load(maskUri)).descriptor;
  }

  static async load(maskUri: string, expectedSize?: MaskSize): Promise<LoadedLayerMask> {
    if (maskUri.trim() === '' || !fileIo.accessSync(maskUri)) {
      throw new RasterMaskError('SOURCE_MISSING', '蒙版像素文件不存在', true);
    }
    const kind = RasterMaskService.kindFromUri(maskUri);
    const handle = RasterMaskService.openSource(maskUri, 'MASK_DECODE_FAILED');
    let pixelMap: image.PixelMap | undefined = undefined;
    try {
      const info = await handle.source.getImageInfo(0) as ImageInfoValue;
      RasterMaskService.assertSize(info.size.width, info.size.height);
      if (expectedSize !== undefined &&
        (info.size.width !== expectedSize.width || info.size.height !== expectedSize.height)) {
        throw new RasterMaskError(
          'MASK_DIMENSION_MISMATCH',
          `蒙版尺寸 ${info.size.width} × ${info.size.height} 与要求的 ${expectedSize.width} × ${expectedSize.height} 不一致`,
          true
        );
      }
      pixelMap = await handle.source.createPixelMap({
        desiredSize: { width: info.size.width, height: info.size.height },
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: false
      });
      const decodedInfo = await pixelMap.getImageInfo() as ImageInfoValue;
      if (decodedInfo.size.width !== info.size.width || decodedInfo.size.height !== info.size.height) {
        throw new RasterMaskError('MASK_DIMENSION_MISMATCH', '蒙版解码器改变了像素尺寸', false);
      }
      const rgbaBuffer = new ArrayBuffer(info.size.width * info.size.height * 4);
      await pixelMap.readPixelsToBuffer(rgbaBuffer);
      const rgba = new Uint8Array(rgbaBuffer);
      const coverage = new Uint8Array(info.size.width * info.size.height);
      let hasNonOpaqueAlpha = false;
      for (let index = 0; index < coverage.length; index += 1) {
        const offset = index * 4;
        if (rgba[offset] !== rgba[offset + 1] || rgba[offset + 1] !== rgba[offset + 2]) {
          throw new RasterMaskError(
            'MASK_ENCODING_INVALID',
            `蒙版第 ${index + 1} 个像素不是灰度像素，不能安全作为局部蒙版读取`,
            true
          );
        }
        if (rgba[offset + 3] !== 255) {
          hasNonOpaqueAlpha = true;
        }
      }
      // Lumen 自己写出的蒙版以 Alpha 为权威；同时兼容系统或外部工具产生的 opaque 灰度 PNG。
      // 后者若一律取 Alpha 会被错误读成全选，因此仅在整张图 Alpha 均不透明时改取灰度通道。
      for (let index = 0; index < coverage.length; index += 1) {
        const offset = index * 4;
        coverage[index] = hasNonOpaqueAlpha ? rgba[offset + 3] : rgba[offset];
      }
      const statistics = RasterMaskService.coverageStatistics(coverage);
      const stat = fileIo.statSync(maskUri);
      if (stat.size <= 0) {
        throw new RasterMaskError('MASK_ENCODING_INVALID', '蒙版 PNG 文件为空', true);
      }
      return {
        descriptor: {
          maskUri,
          width: info.size.width,
          height: info.size.height,
          pixelCount: coverage.length,
          format: 'PNG',
          channelEncoding: 'GRAY_ALPHA_8',
          kind,
          createdAt: stat.mtime * 1000,
          minimumCoverage: statistics.minimum,
          maximumCoverage: statistics.maximum,
          nonZeroPixelCount: statistics.nonZeroPixelCount
        },
        coverage
      };
    } catch (error) {
      if ((error as RasterMaskError).code !== undefined) {
        throw error as RasterMaskError;
      }
      const message = (error as Error).message;
      throw new RasterMaskError(
        'MASK_DECODE_FAILED',
        message === '' ? '无法解码蒙版 PNG' : `无法解码蒙版 PNG：${message}`,
        true
      );
    } finally {
      if (pixelMap !== undefined) {
        try {
          await pixelMap.release();
        } catch (_error) {
        }
      }
      await RasterMaskService.closeSource(handle);
    }
  }

  private static async decodeSourceRgba(
    sourceUri: string,
    longestEdge: number = 0
  ): Promise<DecodedRgba> {
    if (sourceUri.trim() === '' || !fileIo.accessSync(sourceUri)) {
      throw new RasterMaskError('SOURCE_MISSING', '蒙版分析的源图像不存在', true);
    }
    const handle = RasterMaskService.openSource(sourceUri, 'SOURCE_DECODE_FAILED');
    let pixelMap: image.PixelMap | undefined = undefined;
    try {
      const info = await handle.source.getImageInfo(0) as ImageInfoValue;
      RasterMaskService.assertSize(info.size.width, info.size.height);
      let desired: ImageSizeValue = { width: info.size.width, height: info.size.height };
      if (longestEdge > 0) {
        const analysisSize = resolveSemanticAnalysisSize(
          info.size.width, info.size.height, longestEdge
        );
        desired = { width: analysisSize.width, height: analysisSize.height };
      }
      pixelMap = await handle.source.createPixelMap({
        desiredSize: desired,
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: true
      });
      const orientation = RasterMaskService.parseOrientation(
        await RasterMaskService.readOrientation(handle.source)
      );
      await RasterMaskService.applyOrientation(pixelMap, orientation);
      const decodedInfo = await pixelMap.getImageInfo() as ImageInfoValue;
      RasterMaskService.assertSize(decodedInfo.size.width, decodedInfo.size.height);
      const buffer = new ArrayBuffer(decodedInfo.size.width * decodedInfo.size.height * 4);
      await pixelMap.readPixelsToBuffer(buffer);
      return {
        pixels: new Uint8Array(buffer),
        width: decodedInfo.size.width,
        height: decodedInfo.size.height
      };
    } catch (error) {
      if ((error as RasterMaskError).code !== undefined) {
        throw error as RasterMaskError;
      }
      const message = (error as Error).message;
      throw new RasterMaskError(
        'SOURCE_DECODE_FAILED',
        message === '' ? '无法解码蒙版分析源图像' : `无法解码蒙版分析源图像：${message}`,
        true
      );
    } finally {
      if (pixelMap !== undefined) {
        try {
          await pixelMap.release();
        } catch (_error) {
        }
      }
      await RasterMaskService.closeSource(handle);
    }
  }

  private static async writeMask(
    context: common.Context,
    coverage: Uint8Array,
    width: number,
    height: number,
    kind: LayerMaskKind
  ): Promise<LayerMaskDescriptor> {
    RasterMaskService.assertSize(width, height);
    if (coverage.length !== width * height) {
      throw new RasterMaskError('MASK_ENCODING_INVALID', '蒙版覆盖率缓冲区与目标尺寸不一致', false);
    }
    const directory = `${context.filesDir}/${MASK_DIRECTORY_NAME}`;
    if (!fileIo.accessSync(directory)) {
      fileIo.mkdirSync(directory);
    }
    const destinationPath = RasterMaskService.availablePath(directory, kind);
    const temporaryPath = `${destinationPath}.tmp.png`;
    const rgba = new Uint8Array(coverage.length * 4);
    for (let index = 0; index < coverage.length; index += 1) {
      const offset = index * 4;
      const value = coverage[index];
      rgba[offset] = value;
      rgba[offset + 1] = value;
      rgba[offset + 2] = value;
      rgba[offset + 3] = value;
    }

    let pixelMap: image.PixelMap | undefined = undefined;
    let packer: image.ImagePacker | undefined = undefined;
    let target: fileIo.File | undefined = undefined;
    try {
      pixelMap = await image.createPixelMap(rgba.buffer, {
        size: { width, height },
        srcPixelFormat: image.PixelMapFormat.RGBA_8888,
        pixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: false,
        alphaType: image.AlphaType.UNPREMUL
      });
      target = fileIo.openSync(
        temporaryPath,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      packer = image.createImagePacker();
      await packer.packToFile(pixelMap, target.fd, { format: 'image/png', quality: 100 });
      fileIo.fsyncSync(target.fd);
      fileIo.closeSync(target);
      target = undefined;
      if (!fileIo.accessSync(temporaryPath) || fileIo.statSync(temporaryPath).size <= 0) {
        throw new Error('PNG 编码器写出了空文件');
      }
      const validated = await RasterMaskService.load(temporaryPath, { width, height });
      fileIo.moveFileSync(temporaryPath, destinationPath, 0);
      return {
        maskUri: destinationPath,
        width: validated.descriptor.width,
        height: validated.descriptor.height,
        pixelCount: validated.descriptor.pixelCount,
        format: 'PNG',
        channelEncoding: 'GRAY_ALPHA_8',
        kind,
        createdAt: Date.now(),
        minimumCoverage: validated.descriptor.minimumCoverage,
        maximumCoverage: validated.descriptor.maximumCoverage,
        nonZeroPixelCount: validated.descriptor.nonZeroPixelCount
      };
    } catch (error) {
      if (fileIo.accessSync(temporaryPath)) {
        try {
          fileIo.unlinkSync(temporaryPath);
        } catch (_cleanupError) {
        }
      }
      if ((error as RasterMaskError).code !== undefined) {
        throw error as RasterMaskError;
      }
      const message = (error as Error).message;
      throw new RasterMaskError(
        'MASK_WRITE_FAILED',
        message === '' ? '无法原子写入蒙版 PNG' : `无法原子写入蒙版 PNG：${message}`,
        true
      );
    } finally {
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
        } catch (_error) {
        }
      }
      if (packer !== undefined) {
        try {
          await packer.release();
        } catch (_error) {
        }
      }
      if (pixelMap !== undefined) {
        try {
          await pixelMap.release();
        } catch (_error) {
        }
      }
    }
  }

  private static openSource(uri: string, errorCode: 'SOURCE_DECODE_FAILED' | 'MASK_DECODE_FAILED'):
    ImageSourceHandle {
    let opened: fileIo.File | undefined = undefined;
    try {
      opened = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      const source = image.createImageSource(opened.fd);
      if (source === undefined) {
        throw new Error('系统没有返回图像解码器');
      }
      return { source, file: opened };
    } catch (error) {
      if (opened !== undefined) {
        try {
          fileIo.closeSync(opened);
        } catch (_closeError) {
        }
      }
      const message = (error as Error).message;
      throw new RasterMaskError(
        errorCode,
        message === '' ? '无法打开图像像素文件' : `无法打开图像像素文件：${message}`,
        true
      );
    }
  }

  private static async closeSource(handle: ImageSourceHandle): Promise<void> {
    try {
      await handle.source.release();
    } catch (_error) {
    }
    try {
      fileIo.closeSync(handle.file);
    } catch (_error) {
    }
  }

  private static async readOrientation(source: image.ImageSource): Promise<string> {
    try {
      return await source.getImageProperty(image.PropertyKey.ORIENTATION);
    } catch (_error) {
      return '1';
    }
  }

  private static parseOrientation(value: string): number {
    const normalized = value.trim().toLowerCase();
    if (normalized === '2' || normalized.indexOf('top-right') >= 0) {
      return 2;
    }
    if (normalized === '3' || normalized.indexOf('bottom-right') >= 0) {
      return 3;
    }
    if (normalized === '4' || normalized.indexOf('bottom-left') >= 0) {
      return 4;
    }
    if (normalized === '5' || normalized.indexOf('left-top') >= 0) {
      return 5;
    }
    if (normalized === '6' || normalized.indexOf('right-top') >= 0) {
      return 6;
    }
    if (normalized === '7' || normalized.indexOf('right-bottom') >= 0) {
      return 7;
    }
    if (normalized === '8' || normalized.indexOf('left-bottom') >= 0) {
      return 8;
    }
    return 1;
  }

  private static async applyOrientation(pixelMap: image.PixelMap, orientation: number): Promise<void> {
    if (orientation === 2) {
      await pixelMap.flip(true, false);
    } else if (orientation === 3) {
      await pixelMap.rotate(180);
    } else if (orientation === 4) {
      await pixelMap.flip(false, true);
    } else if (orientation === 5) {
      await pixelMap.flip(true, false);
      await pixelMap.rotate(270);
    } else if (orientation === 6) {
      await pixelMap.rotate(90);
    } else if (orientation === 7) {
      await pixelMap.flip(true, false);
      await pixelMap.rotate(90);
    } else if (orientation === 8) {
      await pixelMap.rotate(270);
    }
  }

  private static assertSize(width: number, height: number): void {
    if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0 ||
      width > MAXIMUM_MASK_EDGE || height > MAXIMUM_MASK_EDGE) {
      throw new RasterMaskError(
        'INVALID_DIMENSIONS',
        `蒙版宽高必须是 1 到 ${MAXIMUM_MASK_EDGE} 的整数像素`,
        true
      );
    }
    const pixelCount = width * height;
    if (!Number.isSafeInteger(pixelCount) || pixelCount > MAXIMUM_MASK_PIXELS) {
      throw new RasterMaskError(
        'PIXEL_LIMIT_EXCEEDED',
        `蒙版像素数不能超过 ${MAXIMUM_MASK_PIXELS}`,
        true
      );
    }
  }

  private static assertBrushStroke(stroke: MaskBrushStroke): void {
    if (stroke.points.length === 0 || stroke.points.length > MAXIMUM_BRUSH_POINTS) {
      throw new RasterMaskError(
        'INVALID_PARAMETER',
        `单次画笔笔划必须包含 1 到 ${MAXIMUM_BRUSH_POINTS} 个采样点`,
        true
      );
    }
    RasterMaskService.assertRange(stroke.radius, 0.1, MAXIMUM_MASK_EDGE, '画笔半径');
    RasterMaskService.assertUnit(stroke.hardness, '画笔硬度');
    RasterMaskService.assertRange(stroke.flow, 0.001, 1, '画笔流量');
    for (let index = 0; index < stroke.points.length; index += 1) {
      RasterMaskService.assertFinite(stroke.points[index].x, '画笔横坐标');
      RasterMaskService.assertFinite(stroke.points[index].y, '画笔纵坐标');
      RasterMaskService.assertUnit(stroke.points[index].pressure, '画笔压力');
    }
  }

  private static assertByte(value: number, label: string): void {
    RasterMaskService.assertRange(value, 0, 255, label);
  }

  private static assertUnit(value: number, label: string): void {
    RasterMaskService.assertRange(value, 0, 1, label);
  }

  private static assertRange(value: number, minimum: number, maximum: number, label: string): void {
    if (!Number.isFinite(value) || value < minimum || value > maximum) {
      throw new RasterMaskError(
        'INVALID_PARAMETER', `${label}必须在 ${minimum} 到 ${maximum} 之间`, true
      );
    }
  }

  private static assertFinite(value: number, label: string): void {
    if (!Number.isFinite(value)) {
      throw new RasterMaskError('INVALID_PARAMETER', `${label}必须是有限数值`, true);
    }
  }

  private static coverageStatistics(coverage: Uint8Array): CoverageStatistics {
    let minimum = 255;
    let maximum = 0;
    let nonZeroPixelCount = 0;
    for (let index = 0; index < coverage.length; index += 1) {
      minimum = Math.min(minimum, coverage[index]);
      maximum = Math.max(maximum, coverage[index]);
      if (coverage[index] > 0) {
        nonZeroPixelCount += 1;
      }
    }
    return { minimum, maximum, nonZeroPixelCount };
  }

  private static availablePath(directory: string, kind: LayerMaskKind): string {
    RasterMaskService.pathSequence += 1;
    const stem = `${directory}/mask-${kind}-${Date.now()}-${RasterMaskService.pathSequence}`;
    let path = `${stem}.png`;
    let suffix = 1;
    while (fileIo.accessSync(path) || fileIo.accessSync(`${path}.tmp.png`)) {
      path = `${stem}-${suffix}.png`;
      suffix += 1;
    }
    return path;
  }

  private static kindFromUri(uri: string): LayerMaskKind {
    const kinds: LayerMaskKind[] = [
      'linear-gradient', 'radial-gradient', 'luminance-range', 'color-range',
      'milky-way-boundary', 'panorama-seam', 'focus-source', 'hdr-deghost',
      'combined', 'inverted', 'selection', 'ground', 'stars', 'sky', 'brush', 'blank'
    ];
    for (let index = 0; index < kinds.length; index += 1) {
      if (uri.indexOf(`mask-${kinds[index]}-`) >= 0) {
        return kinds[index];
      }
    }
    return 'combined';
  }

  private static asMathError(error: Error, fallback: string): RasterMaskError {
    const message = error.message === '' ? fallback : `${fallback}：${error.message}`;
    if (message.indexOf('work limit') >= 0) {
      return new RasterMaskError('WORK_LIMIT_EXCEEDED', message, true);
    }
    return new RasterMaskError('INVALID_PARAMETER', message, true);
  }
}
