import { common } from '@kit.AbilityKit';
import { taskpool } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { EditorLayer } from '../../models/EditorSession';
import { RasterMaskService } from '../editor/RasterMaskService';
import { sampleMaskBilinear } from '../editor/MaskRasterMath';
import { resolveMaskCoverage } from '../editor/MaskCoverageMath';
import { AdjustmentPipelineService } from './AdjustmentPipelineService';
import { ImageColorProfileService } from './ImageColorProfileService';
import { GeometryPipelineService } from './GeometryPipelineService';
import { createLuminanceHistogram, LuminanceHistogram } from './HistogramMath';
import { normalizedPriorityRegion } from './AdjustmentTileMath';
import { photographicSpatialScale } from './PhotographicSpatialMath';

const PREVIEW_DIRECTORY_NAME: string = 'lumen-previews';
const MINIMUM_LONG_EDGE: number = 64;
const MAXIMUM_LONG_EDGE: number = 4096;
const MAXIMUM_PREVIEW_PIXELS: number = 16_777_216;
const ADJUSTMENT_PREVIEW_CANCELLED_MARKER: string = 'LUMEN_ADJUSTMENT_PREVIEW_CANCELLED';
const HISTOGRAM_BIN_COUNT: number = 64;
const WORKER_HEADER_BYTES: number = 16;
const WORKER_HISTOGRAM_FLOATS: number = HISTOGRAM_BIN_COUNT * 4 + 5;

export interface AdjustmentPreviewToken {
  version: number;
  cancelled: boolean;
  activeTask?: taskpool.Task;
}

export interface AdjustmentPreviewRenderPolicy {
  priorityCenterX: number;
  priorityCenterY: number;
  tileSize: number;
}

export interface AdjustmentPreviewResult {
  uri: string;
  pixelMap?: image.PixelMap;
  frameKey: string;
  width: number;
  height: number;
  sourceUri: string;
  layerId: string;
  version: number;
  usedOriginalSource: boolean;
  histogram?: LuminanceHistogram;
}

interface PreviewSourceHandle {
  source: image.ImageSource;
  file?: fileIo.File;
}

interface PreviewSize {
  width: number;
  height: number;
}

interface PreviewImageInfo {
  size: PreviewSize;
}

interface PreviewDescriptor {
  rawWidth: number;
  rawHeight: number;
  orientedWidth: number;
  orientedHeight: number;
  orientation: number;
}

interface PreviewRequestState {
  version: number;
  requestId: string;
}

interface PreviewWorkerResult {
  pixels: Uint8Array;
  globalStagePixels?: Uint8Array;
  width: number;
  height: number;
  histogram: LuminanceHistogram;
}

interface DecodedPreviewCacheEntry {
  key: string;
  pixels: Uint8Array;
  width: number;
  height: number;
  lastUsedAt: number;
}

interface GlobalStageCacheEntry extends DecodedPreviewCacheEntry {}

@Concurrent
async function adjustmentPreviewWorker(
  sourceBuffer: ArrayBuffer,
  width: number,
  height: number,
  layerJson: string,
  applyGeometry: boolean,
  reuseGlobalStage: boolean,
  priorityCenterX: number,
  priorityCenterY: number,
  tileSize: number,
  spatialScale: number
): Promise<ArrayBuffer> {
  const histogramBinCount = 64;
  const workerHeaderBytes = 16;
  const workerHistogramFloats = histogramBinCount * 4 + 5;
  const layer = JSON.parse(layerJson) as EditorLayer;
  let pixels = new Uint8Array(sourceBuffer);
  let outputWidth = width;
  let outputHeight = height;
  if (applyGeometry) {
    const geometry = GeometryPipelineService.transformRgba({
      pixels,
      width,
      height,
      parameters: layer.geometry
    });
    pixels = geometry.pixels;
    outputWidth = geometry.width;
    outputHeight = geometry.height;
  }
  if (taskpool.Task.isCanceled()) {
    throw new Error('LUMEN_ADJUSTMENT_PREVIEW_CANCELLED');
  }
  const checkpoint = (): void => {
    if (taskpool.Task.isCanceled()) throw new Error('LUMEN_ADJUSTMENT_PREVIEW_CANCELLED');
  };
  let globalStagePixels: Uint8Array | undefined = undefined;
  let nativeHistogram: LuminanceHistogram | undefined = undefined;
  if (!reuseGlobalStage) {
    nativeHistogram = await AdjustmentPipelineService.applyGlobalStage(
      pixels, outputWidth, outputHeight, layer, checkpoint, false, {
        tileSize,
        priorityRegion: normalizedPriorityRegion(
          outputWidth, outputHeight, priorityCenterX, priorityCenterY
        )
      }
    );
    if (AdjustmentPipelineService.hasAfterGlobalAdjustments(layer)) {
      globalStagePixels = new Uint8Array(pixels);
    }
  }
  await AdjustmentPipelineService.applyAfterGlobalStage(
    pixels, outputWidth, outputHeight, layer, checkpoint, false, { spatialScale }
  );
  if (taskpool.Task.isCanceled()) {
    throw new Error('LUMEN_ADJUSTMENT_PREVIEW_CANCELLED');
  }
  const histogram = nativeHistogram !== undefined &&
    !AdjustmentPipelineService.hasAfterGlobalAdjustments(layer)
    ? nativeHistogram : createLuminanceHistogram(pixels, histogramBinCount);
  const stageByteLength = globalStagePixels === undefined ? 0 : globalStagePixels.byteLength;
  const histogramBytes = workerHistogramFloats * 4;
  const payload = new ArrayBuffer(workerHeaderBytes + pixels.byteLength + stageByteLength + histogramBytes);
  const header = new DataView(payload, 0, workerHeaderBytes);
  header.setUint32(0, outputWidth, true);
  header.setUint32(4, outputHeight, true);
  header.setUint32(8, stageByteLength, true);
  header.setUint32(12, histogramBinCount, true);
  new Uint8Array(payload, workerHeaderBytes, pixels.byteLength).set(pixels);
  if (globalStagePixels !== undefined) {
    new Uint8Array(payload, workerHeaderBytes + pixels.byteLength, stageByteLength).set(globalStagePixels);
  }
  const histogramOffset = workerHeaderBytes + pixels.byteLength + stageByteLength;
  const histogramData = new Float32Array(payload, histogramOffset, workerHistogramFloats);
  let histogramIndex = 0;
  const histogramSeries: number[][] = [
    histogram.luminanceBins, histogram.redBins, histogram.greenBins, histogram.blueBins
  ];
  for (let seriesIndex = 0; seriesIndex < histogramSeries.length; seriesIndex += 1) {
    for (let binIndex = 0; binIndex < histogramBinCount; binIndex += 1) {
      histogramData[histogramIndex] = histogramSeries[seriesIndex][binIndex];
      histogramIndex += 1;
    }
  }
  histogramData[histogramIndex++] = histogram.redMean;
  histogramData[histogramIndex++] = histogram.greenMean;
  histogramData[histogramIndex++] = histogram.blueMean;
  histogramData[histogramIndex++] = histogram.shadowClippingRatio;
  histogramData[histogramIndex] = histogram.highlightClippingRatio;
  return payload;
}

export class AdjustmentPreviewError extends Error {
  code: string;
  recoverable: boolean;

  constructor(code: string, message: string, recoverable: boolean = true) {
    super(message);
    this.name = 'AdjustmentPreviewError';
    this.code = code;
    this.recoverable = recoverable;
  }
}

/**
 * 精调预览缓存。
 *
 * 每次请求都持有调用方版本号和内部 requestId。只有仍为该图层最新请求的任务才能发布
 * 常驻内存 PixelMap；过期任务会释放自己的原生帧并返回 STALE_REQUEST。
 */
export class AdjustmentPreviewService {
  private static latestRequests: Map<string, PreviewRequestState> = new Map<string, PreviewRequestState>();
  private static requestCounter: number = 0;
  // 同一图层连续调节不应每次重新打开、缩放、旋转并读取同一张底图。
  // 最多保留两份高质量只读 RGBA 基础帧；工作线程仍接收独立副本。
  private static decodedPreviewCache: Map<string, DecodedPreviewCacheEntry> =
    new Map<string, DecodedPreviewCacheEntry>();
  private static readonly MAXIMUM_DECODED_CACHE_ENTRIES: number = 2;
  // GEGL/darktable 式 dirty-from-stage：只缓存“几何 + 全局色调”节点输出。
  // 纹理、锐化或 LUT 改变时从这里继续，不重复运行未变化的上游节点。
  private static globalStageCache: Map<string, GlobalStageCacheEntry> =
    new Map<string, GlobalStageCacheEntry>();
  private static readonly MAXIMUM_GLOBAL_STAGE_CACHE_ENTRIES: number = 2;

  static createToken(version: number): AdjustmentPreviewToken {
    AdjustmentPreviewService.assertVersion(version);
    return { version, cancelled: false };
  }

  static cancel(token: AdjustmentPreviewToken): void {
    token.cancelled = true;
    if (token.activeTask !== undefined) {
      try {
        taskpool.cancel(token.activeTask);
      } catch (_error) {
      }
    }
  }

  static async render(
    context: common.Context,
    layer: EditorLayer,
    targetLongestEdge: number,
    token: AdjustmentPreviewToken,
    policy: AdjustmentPreviewRenderPolicy = {
      priorityCenterX: 0.5,
      priorityCenterY: 0.5,
      tileSize: 128
    },
    preferPixelMap: boolean = false
  ): Promise<AdjustmentPreviewResult> {
    AdjustmentPreviewService.validateRequest(layer, targetLongestEdge, token);
    const request = AdjustmentPreviewService.registerRequest(layer.id, token.version);
    let createdPixelMap: image.PixelMap | undefined = undefined;
    let createdPreviewUri: string = '';
    try {
      AdjustmentPreviewService.assertCurrent(layer.id, request, token);
      const previewSourceUri = AdjustmentPreviewService.previewSourceUri(layer);
      const descriptor = await AdjustmentPreviewService.inspectSource(previewSourceUri);
      AdjustmentPreviewService.assertCurrent(layer.id, request, token);

      if (AdjustmentPipelineService.isNeutral(layer) && !AdjustmentPreviewService.hasEnabledMask(layer) &&
        AdjustmentPreviewService.isGeometryNeutral(layer)) {
        return {
          uri: previewSourceUri,
          frameKey: `source-${request.requestId}`,
          width: descriptor.orientedWidth,
          height: descriptor.orientedHeight,
          sourceUri: layer.assetUri,
          layerId: layer.id,
          version: token.version,
          usedOriginalSource: true
        };
      }

      const target = AdjustmentPreviewService.resolveTargetSize(descriptor, targetLongestEdge);
      const stageKey = AdjustmentPreviewService.globalStageKey(
        previewSourceUri, descriptor, target, layer
      );
      const cachedStage = AdjustmentPreviewService.globalStageCache.get(stageKey);
      const reuseGlobalStage = cachedStage !== undefined;
      let pixels: Uint8Array;
      let sourceWidth = target.width;
      let sourceHeight = target.height;
      if (cachedStage !== undefined) {
        cachedStage.lastUsedAt = Date.now();
        pixels = cachedStage.pixels;
        sourceWidth = cachedStage.width;
        sourceHeight = cachedStage.height;
      } else {
        pixels = await AdjustmentPreviewService.decodeCachedOrientedRgba(previewSourceUri, descriptor, target);
      }
      AdjustmentPreviewService.assertCurrent(layer.id, request, token);
      const workerResult = await AdjustmentPreviewService.applyAdjustmentsInTaskPool(
        pixels,
        sourceWidth,
        sourceHeight,
        layer,
        token,
        !reuseGlobalStage && !GeometryPipelineService.isNeutral(layer.geometry),
        reuseGlobalStage,
        policy,
        photographicSpatialScale(target.width, target.height)
      );
      pixels = workerResult.pixels;
      const previewWidth = workerResult.width;
      const previewHeight = workerResult.height;
      if (workerResult.globalStagePixels !== undefined) {
        AdjustmentPreviewService.globalStageCache.set(stageKey, {
          key: stageKey,
          pixels: workerResult.globalStagePixels,
          width: previewWidth,
          height: previewHeight,
          lastUsedAt: Date.now()
        });
        AdjustmentPreviewService.trimGlobalStageCache();
      }
      AdjustmentPreviewService.assertCurrent(layer.id, request, token);
      await AdjustmentPreviewService.applyLayerMask(
        pixels,
        previewWidth,
        previewHeight,
        target.width,
        target.height,
        layer,
        (): void => AdjustmentPreviewService.assertCurrent(layer.id, request, token)
      );
      AdjustmentPreviewService.assertCurrent(layer.id, request, token);
      const publishedHistogram = AdjustmentPreviewService.hasEnabledMask(layer)
        ? createLuminanceHistogram(pixels, HISTOGRAM_BIN_COUNT)
        : workerResult.histogram;
      createdPixelMap = await AdjustmentPreviewService.createPreviewPixelMap(
        pixels, previewWidth, previewHeight
      );
      AdjustmentPreviewService.assertCurrent(layer.id, request, token);
      if (preferPixelMap) {
        // 高频预览直接把已完成的 PixelMap 交给常驻 Image。省掉 PNG 编码、文件写入和
        // 随后的图片解码，Native 调色完成后即可上屏；最终稳定帧仍写 PNG，便于长期持有。
        const resultPixelMap = createdPixelMap;
        createdPixelMap = undefined;
        return {
          // 高频 PixelMap 自身就是画面来源。URI 仅作为生命周期身份，必须保持为
          // 原始素材 URI；否则 RAW 使用 displayAssetUri 时，丢弃过期帧会把显示代理
          // 误认为临时预览文件并删除。
          uri: layer.assetUri,
          pixelMap: resultPixelMap,
          frameKey: `pixelmap-${request.requestId}`,
          width: previewWidth,
          height: previewHeight,
          sourceUri: layer.assetUri,
          layerId: layer.id,
          version: token.version,
          usedOriginalSource: false,
          histogram: publishedHistogram
        };
      }
      // Native PixelMap passed through nested @Prop objects is not a reliable ArkUI image source on
      // every HarmonyOS build；因此最终稳定帧仍发布完整 PNG URI，避免页面恢复后引用临时对象。
      createdPreviewUri = await AdjustmentPreviewService.writePreviewPng(
        context, createdPixelMap, layer.id, request.requestId
      );
      AdjustmentPreviewService.assertCurrent(layer.id, request, token);
      try { await createdPixelMap.release(); } catch (_releaseError) {}
      createdPixelMap = undefined;
      return {
        uri: createdPreviewUri,
        frameKey: `file-${request.requestId}`,
        width: previewWidth,
        height: previewHeight,
        sourceUri: layer.assetUri,
        layerId: layer.id,
        version: token.version,
        usedOriginalSource: false,
        histogram: publishedHistogram
      };
    } catch (error) {
      if (createdPixelMap !== undefined) {
        try { await createdPixelMap.release(); } catch (_releaseError) {}
      }
      if (createdPreviewUri !== '') AdjustmentPreviewService.removeFileIfPresent(createdPreviewUri);
      if ((error as AdjustmentPreviewError).code !== undefined) {
        throw error as AdjustmentPreviewError;
      }
      const message = (error as Error).message;
      // HarmonyOS TaskPool 在主动取消后可能绕过工作函数内层 catch，直接在最外层
      // 以平台原始文案拒绝 Promise。主动抢占旧预览是正常控制流，不能被包装成失败提示。
      const normalizedMessage = message.toLowerCase();
      if (token.cancelled || message.indexOf(ADJUSTMENT_PREVIEW_CANCELLED_MARKER) >= 0 ||
        normalizedMessage.indexOf('task has been canceled') >= 0 ||
        normalizedMessage.indexOf('task has been cancelled') >= 0) {
        throw new AdjustmentPreviewError('CANCELLED', '精调预览已取消', true);
      }
      throw new AdjustmentPreviewError(
        'PREVIEW_FAILED',
        message === '' ? '无法生成精调预览' : `无法生成精调预览：${message}`,
        true
      );
    }
  }

  // 使图层当前任务失效，并删除该图层在缓存目录中的全部预览。
  static invalidateLayer(context: common.Context, layerId: string): number {
    const normalizedLayerId = layerId.trim();
    if (normalizedLayerId === '') {
      return 0;
    }
    AdjustmentPreviewService.latestRequests.delete(normalizedLayerId);
    const stageKeys: string[] = [];
    AdjustmentPreviewService.globalStageCache.forEach((_entry: GlobalStageCacheEntry, key: string) => {
      if (key.startsWith(`${normalizedLayerId}|`)) stageKeys.push(key);
    });
    for (let index = 0; index < stageKeys.length; index += 1) {
      AdjustmentPreviewService.globalStageCache.delete(stageKeys[index]);
    }
    const directory = AdjustmentPreviewService.directory(context);
    if (!fileIo.accessSync(directory)) {
      return 0;
    }
    return AdjustmentPreviewService.removeMatchingFiles(
      directory,
      `preview-${AdjustmentPreviewService.safeSegment(normalizedLayerId)}-`
    );
  }

  /**
   * 只有 UI 接受并发布了结果后才能清理上一帧。渲染服务完成一个已过期任务时
   * 不能提前删除画布仍在显示的文件，否则最新帧尚未开始就会退回底图。
   */
  static retainPublishedPreview(context: common.Context, layerId: string, previewPath: string): void {
    const normalizedLayerId = layerId.trim();
    const normalizedPath = previewPath.trim();
    if (normalizedLayerId === '' || normalizedPath === '') {
      return;
    }
    const directory = AdjustmentPreviewService.directory(context);
    if (!fileIo.accessSync(directory) || !normalizedPath.startsWith(`${directory}/`)) {
      return;
    }
    AdjustmentPreviewService.removeLayerPreviewsExcept(
      directory,
      AdjustmentPreviewService.safeSegment(normalizedLayerId),
      normalizedPath
    );
  }

  /** 丢弃未被 UI 接受的完成帧，避免高频拖动把过期 PNG 留在缓存目录。 */
  static discardUnpublishedPreview(result: AdjustmentPreviewResult): void {
    if (!result.usedOriginalSource && result.uri !== '' && result.uri !== result.sourceUri) {
      AdjustmentPreviewService.removeFileIfPresent(result.uri);
    }
  }

  // 清理全部预览也会让所有正在执行的任务立即变为 stale。
  static clearCache(context: common.Context): number {
    AdjustmentPreviewService.latestRequests.clear();
    AdjustmentPreviewService.decodedPreviewCache.clear();
    AdjustmentPreviewService.globalStageCache.clear();
    const directory = AdjustmentPreviewService.directory(context);
    if (!fileIo.accessSync(directory)) {
      return 0;
    }
    return AdjustmentPreviewService.removeMatchingFiles(directory, '');
  }

  private static registerRequest(layerId: string, version: number): PreviewRequestState {
    const current = AdjustmentPreviewService.latestRequests.get(layerId);
    if (current !== undefined && version < current.version) {
      throw new AdjustmentPreviewError('STALE_REQUEST', '精调预览请求版本已过期', true);
    }
    AdjustmentPreviewService.requestCounter += 1;
    const request: PreviewRequestState = {
      version,
      requestId: `${Date.now()}-${AdjustmentPreviewService.requestCounter}`
    };
    AdjustmentPreviewService.latestRequests.set(layerId, request);
    return request;
  }

  private static async applyAdjustmentsInTaskPool(
    pixels: Uint8Array,
    width: number,
    height: number,
    layer: EditorLayer,
    token: AdjustmentPreviewToken,
    applyGeometry: boolean,
    reuseGlobalStage: boolean,
    policy: AdjustmentPreviewRenderPolicy,
    spatialScale: number
  ): Promise<PreviewWorkerResult> {
    if (token.cancelled) {
      throw new AdjustmentPreviewError('CANCELLED', '精调预览已取消');
    }
    const transferable = new ArrayBuffer(pixels.byteLength);
    new Uint8Array(transferable).set(pixels);
    const task = new taskpool.Task(
      'lumen-adjustment-preview',
      adjustmentPreviewWorker,
      transferable,
      width,
      height,
      JSON.stringify(layer),
      applyGeometry,
      reuseGlobalStage,
      policy.priorityCenterX,
      policy.priorityCenterY,
      policy.tileSize,
      spatialScale
    );
    try {
      task.setTransferList([transferable]);
    } catch (error) {
      throw new AdjustmentPreviewError(
        'TASKPOOL_TRANSFER_FAILED',
        `无法把精调预览像素转移到工作线程：${(error as Error).message}`
      );
    }
    token.activeTask = task;
    try {
      const result = await taskpool.execute(task, taskpool.Priority.HIGH) as ArrayBuffer;
      if (token.cancelled) {
        throw new AdjustmentPreviewError('CANCELLED', '精调预览已取消');
      }
      if (result.byteLength < WORKER_HEADER_BYTES + 4) {
        throw new AdjustmentPreviewError('TASKPOOL_RESULT_INVALID', '精调工作线程返回了错误长度的像素');
      }
      const header = new DataView(result, 0, WORKER_HEADER_BYTES);
      const outputWidth = header.getUint32(0, true);
      const outputHeight = header.getUint32(4, true);
      const stageByteLength = header.getUint32(8, true);
      const binCount = header.getUint32(12, true);
      const pixelByteLength = outputWidth * outputHeight * 4;
      const histogramFloatCount = binCount * 4 + 5;
      const expectedLength = WORKER_HEADER_BYTES + pixelByteLength + stageByteLength + histogramFloatCount * 4;
      if (outputWidth < 1 || outputHeight < 1 || binCount !== HISTOGRAM_BIN_COUNT ||
        (stageByteLength !== 0 && stageByteLength !== pixelByteLength) || result.byteLength !== expectedLength) {
        throw new AdjustmentPreviewError('TASKPOOL_RESULT_INVALID', '精调工作线程返回了错误尺寸的像素');
      }
      const outputPixels = new Uint8Array(pixelByteLength);
      outputPixels.set(new Uint8Array(result, WORKER_HEADER_BYTES, pixelByteLength));
      let globalStagePixels: Uint8Array | undefined = undefined;
      if (stageByteLength > 0) {
        globalStagePixels = new Uint8Array(stageByteLength);
        globalStagePixels.set(new Uint8Array(result, WORKER_HEADER_BYTES + pixelByteLength, stageByteLength));
      }
      const histogramOffset = WORKER_HEADER_BYTES + pixelByteLength + stageByteLength;
      const histogramData = new Float32Array(result, histogramOffset, histogramFloatCount);
      const histogram = AdjustmentPreviewService.decodeWorkerHistogram(histogramData, binCount);
      return { pixels: outputPixels, globalStagePixels, width: outputWidth, height: outputHeight, histogram };
    } catch (error) {
      if ((error as AdjustmentPreviewError).code !== undefined) {
        throw error as AdjustmentPreviewError;
      }
      const message = (error as Error).message;
      if (token.cancelled || message.indexOf(ADJUSTMENT_PREVIEW_CANCELLED_MARKER) >= 0) {
        throw new AdjustmentPreviewError('CANCELLED', '精调预览已取消');
      }
      throw new AdjustmentPreviewError(
        'TASKPOOL_FAILED',
        message === '' ? '精调预览工作线程执行失败' : `精调预览工作线程执行失败：${message}`
      );
    } finally {
      if (token.activeTask === task) {
        token.activeTask = undefined;
      }
    }
  }

  private static hasEnabledMask(layer: EditorLayer): boolean {
    const maskUri = layer.maskUri === undefined ? '' : layer.maskUri.trim();
    return maskUri !== '' && layer.maskEnabled !== false;
  }

  private static isGeometryNeutral(layer: EditorLayer): boolean {
    return GeometryPipelineService.isNeutral(layer.geometry);
  }

  private static previewSourceUri(layer: EditorLayer): string {
    // 普通照片从无损保留的原片解码最终帧；RAW 才必须使用已显影、已定向的显示代理。
    if (layer.type !== 'RAW' && layer.assetUri.trim() !== '') return layer.assetUri;
    const displayUri = layer.displayAssetUri === undefined ? '' : layer.displayAssetUri.trim();
    return displayUri === '' ? layer.assetUri : displayUri;
  }

  private static async applyLayerMask(
    pixels: Uint8Array,
    width: number,
    height: number,
    sourceWidth: number,
    sourceHeight: number,
    layer: EditorLayer,
    checkpoint: () => void
  ): Promise<void> {
    if (!AdjustmentPreviewService.hasEnabledMask(layer)) {
      return;
    }
    const maskUri = layer.maskUri === undefined ? '' : layer.maskUri.trim();
    const loaded = await RasterMaskService.load(maskUri);
    checkpoint();
    let maskCoverage = loaded.coverage;
    let maskWidth = loaded.descriptor.width;
    let maskHeight = loaded.descriptor.height;
    if (!GeometryPipelineService.isNeutral(layer.geometry)) {
      const mapped = GeometryPipelineService.transformMask(
        maskCoverage, maskWidth, maskHeight, sourceWidth, sourceHeight, layer.geometry, { width, height }
      );
      maskCoverage = mapped.coverage;
      maskWidth = mapped.width;
      maskHeight = mapped.height;
      checkpoint();
    }
    for (let y = 0; y < height; y += 1) {
      const normalizedY = height <= 1 ? 0 : y / (height - 1);
      for (let x = 0; x < width; x += 1) {
        const normalizedX = width <= 1 ? 0 : x / (width - 1);
        let coverage = sampleMaskBilinear(
          maskCoverage,
          maskWidth,
          maskHeight,
          normalizedX,
          normalizedY
        );
        coverage = resolveMaskCoverage(coverage, layer.maskInverted === true, layer.maskDensity);
        const alphaOffset = (y * width + x) * 4 + 3;
        pixels[alphaOffset] = Math.max(0, Math.min(255, Math.round(pixels[alphaOffset] * coverage / 255)));
      }
      if ((y + 1) % 8 === 0) {
        checkpoint();
      }
    }
  }

  private static assertCurrent(
    layerId: string,
    request: PreviewRequestState,
    token: AdjustmentPreviewToken
  ): void {
    if (token.cancelled) {
      throw new AdjustmentPreviewError('CANCELLED', '精调预览已取消', true);
    }
    const current = AdjustmentPreviewService.latestRequests.get(layerId);
    if (current === undefined || current.version !== request.version || current.requestId !== request.requestId) {
      throw new AdjustmentPreviewError('STALE_REQUEST', '精调预览已被更新版本替代', true);
    }
  }

  private static validateRequest(
    layer: EditorLayer,
    targetLongestEdge: number,
    token: AdjustmentPreviewToken
  ): void {
    if (layer.id.trim() === '' || layer.assetUri.trim() === '') {
      throw new AdjustmentPreviewError('INVALID_SOURCE', '图层没有可用于预览的像素资产', false);
    }
    if (!Number.isFinite(targetLongestEdge) || Math.floor(targetLongestEdge) !== targetLongestEdge ||
      targetLongestEdge < MINIMUM_LONG_EDGE || targetLongestEdge > MAXIMUM_LONG_EDGE) {
      throw new AdjustmentPreviewError(
        'INVALID_SIZE',
        `预览最长边必须是 ${MINIMUM_LONG_EDGE} 到 ${MAXIMUM_LONG_EDGE} 之间的整数`,
        false
      );
    }
    AdjustmentPreviewService.assertVersion(token.version);
    if (token.cancelled) {
      throw new AdjustmentPreviewError('CANCELLED', '精调预览已取消', true);
    }
  }

  private static assertVersion(version: number): void {
    if (!Number.isFinite(version) || Math.floor(version) !== version || version < 0) {
      throw new AdjustmentPreviewError('INVALID_VERSION', '精调预览版本必须是非负整数', false);
    }
  }

  private static async inspectSource(uri: string): Promise<PreviewDescriptor> {
    const handle = AdjustmentPreviewService.openSource(uri);
    try {
      const info = await handle.source.getImageInfo(0) as PreviewImageInfo;
      const orientation = AdjustmentPreviewService.parseOrientation(
        await AdjustmentPreviewService.readOrientation(handle.source)
      );
      const rawWidth = Math.max(1, info.size.width);
      const rawHeight = Math.max(1, info.size.height);
      const swapsAxes = orientation >= 5 && orientation <= 8;
      return {
        rawWidth,
        rawHeight,
        orientedWidth: swapsAxes ? rawHeight : rawWidth,
        orientedHeight: swapsAxes ? rawWidth : rawHeight,
        orientation
      };
    } catch (error) {
      const message = (error as Error).message;
      throw new AdjustmentPreviewError(
        'DECODE_FAILED',
        message === '' ? '无法读取预览源图像' : `无法读取预览源图像：${message}`,
        true
      );
    } finally {
      await AdjustmentPreviewService.closeSource(handle);
    }
  }

  private static resolveTargetSize(descriptor: PreviewDescriptor, targetLongestEdge: number): PreviewSize {
    const sourceLongestEdge = Math.max(descriptor.orientedWidth, descriptor.orientedHeight);
    const scale = Math.min(1, targetLongestEdge / sourceLongestEdge);
    const width = Math.max(1, Math.round(descriptor.orientedWidth * scale));
    const height = Math.max(1, Math.round(descriptor.orientedHeight * scale));
    if (width * height > MAXIMUM_PREVIEW_PIXELS) {
      throw new AdjustmentPreviewError('PIXEL_LIMIT', '精调预览超过设备端安全像素上限', false);
    }
    return { width, height };
  }

  private static async decodeOrientedRgba(
    uri: string,
    descriptor: PreviewDescriptor,
    target: PreviewSize
  ): Promise<Uint8Array> {
    const handle = AdjustmentPreviewService.openSource(uri);
    let pixelMap: image.PixelMap | undefined = undefined;
    try {
      const swapsAxes = descriptor.orientation >= 5 && descriptor.orientation <= 8;
      const rawTargetWidth = swapsAxes ? target.height : target.width;
      const rawTargetHeight = swapsAxes ? target.width : target.height;
      pixelMap = await handle.source.createPixelMap({
        desiredSize: { width: rawTargetWidth, height: rawTargetHeight },
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
        desiredColorSpace: ImageColorProfileService.workingSrgb(),
        editable: true
      });
      await AdjustmentPreviewService.applyOrientation(pixelMap, descriptor.orientation);
      const decodedInfo = await pixelMap.getImageInfo() as PreviewImageInfo;
      if (decodedInfo.size.width !== target.width || decodedInfo.size.height !== target.height) {
        throw new AdjustmentPreviewError(
          'DIMENSION_MISMATCH',
          `预览解码尺寸 ${decodedInfo.size.width} × ${decodedInfo.size.height} 与目标尺寸不一致`,
          true
        );
      }
      if (decodedInfo.size.width * decodedInfo.size.height > MAXIMUM_PREVIEW_PIXELS) {
        throw new AdjustmentPreviewError('PIXEL_LIMIT', '精调预览解码结果超过安全像素上限', false);
      }
      const buffer = new ArrayBuffer(decodedInfo.size.width * decodedInfo.size.height * 4);
      await pixelMap.readPixelsToBuffer(buffer);
      return new Uint8Array(buffer);
    } catch (error) {
      if ((error as AdjustmentPreviewError).code !== undefined) {
        throw error as AdjustmentPreviewError;
      }
      const message = (error as Error).message;
      throw new AdjustmentPreviewError(
        'DECODE_FAILED',
        message === '' ? '无法解码精调预览' : `无法解码精调预览：${message}`,
        true
      );
    } finally {
      if (pixelMap !== undefined) {
        try {
          await pixelMap.release();
        } catch (_error) {
        }
      }
      await AdjustmentPreviewService.closeSource(handle);
    }
  }

  private static async decodeCachedOrientedRgba(
    uri: string,
    descriptor: PreviewDescriptor,
    target: PreviewSize
  ): Promise<Uint8Array> {
    const key = `${AdjustmentPreviewService.sourceRevision(uri)}|${descriptor.orientation}|${target.width}x${target.height}`;
    const cached = AdjustmentPreviewService.decodedPreviewCache.get(key);
    if (cached !== undefined && cached.width === target.width && cached.height === target.height) {
      cached.lastUsedAt = Date.now();
      return cached.pixels;
    }
    const pixels = await AdjustmentPreviewService.decodeOrientedRgba(uri, descriptor, target);
    AdjustmentPreviewService.decodedPreviewCache.set(key, {
      key,
      pixels,
      width: target.width,
      height: target.height,
      lastUsedAt: Date.now()
    });
    AdjustmentPreviewService.trimDecodedPreviewCache();
    return pixels;
  }

  private static sourceRevision(uri: string): string {
    try {
      const stat = fileIo.statSync(uri);
      return `${uri}|${stat.size}|${stat.mtime}`;
    } catch (_error) {
      return uri;
    }
  }

  private static globalStageKey(uri: string, descriptor: PreviewDescriptor,
    target: PreviewSize, layer: EditorLayer): string {
    return `${layer.id}|${AdjustmentPreviewService.sourceRevision(uri)}|${descriptor.orientation}|` +
      `${target.width}x${target.height}|${JSON.stringify(layer.geometry)}|` +
      AdjustmentPipelineService.globalStageSignature(layer);
  }

  private static trimDecodedPreviewCache(): void {
    while (AdjustmentPreviewService.decodedPreviewCache.size >
      AdjustmentPreviewService.MAXIMUM_DECODED_CACHE_ENTRIES) {
      let oldestKey = '';
      let oldestTime = Number.MAX_SAFE_INTEGER;
      AdjustmentPreviewService.decodedPreviewCache.forEach((entry: DecodedPreviewCacheEntry, key: string) => {
        if (entry.lastUsedAt < oldestTime) {
          oldestTime = entry.lastUsedAt;
          oldestKey = key;
        }
      });
      if (oldestKey === '') {
        break;
      }
      AdjustmentPreviewService.decodedPreviewCache.delete(oldestKey);
    }
  }

  private static trimGlobalStageCache(): void {
    while (AdjustmentPreviewService.globalStageCache.size >
      AdjustmentPreviewService.MAXIMUM_GLOBAL_STAGE_CACHE_ENTRIES) {
      let oldestKey = '';
      let oldestTime = Number.MAX_SAFE_INTEGER;
      AdjustmentPreviewService.globalStageCache.forEach((entry: GlobalStageCacheEntry, key: string) => {
        if (entry.lastUsedAt < oldestTime) {
          oldestTime = entry.lastUsedAt;
          oldestKey = key;
        }
      });
      if (oldestKey === '') break;
      AdjustmentPreviewService.globalStageCache.delete(oldestKey);
    }
  }

  private static decodeWorkerHistogram(data: Float32Array, binCount: number): LuminanceHistogram {
    let index = 0;
    const takeSeries = (): number[] => {
      const values: number[] = [];
      for (let bin = 0; bin < binCount; bin += 1) values.push(data[index++]);
      return values;
    };
    const luminanceBins = takeSeries();
    const redBins = takeSeries();
    const greenBins = takeSeries();
    const blueBins = takeSeries();
    return {
      bins: luminanceBins,
      luminanceBins,
      redBins,
      greenBins,
      blueBins,
      redMean: data[index++],
      greenMean: data[index++],
      blueMean: data[index++],
      shadowClippingRatio: data[index++],
      highlightClippingRatio: data[index]
    };
  }

  private static async createPreviewPixelMap(pixels: Uint8Array,
    width: number, height: number): Promise<image.PixelMap> {
    try {
      const pixelMap = await image.createPixelMap(pixels.buffer, {
        size: { width, height },
        srcPixelFormat: image.PixelMapFormat.RGBA_8888,
        pixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: false,
        alphaType: image.AlphaType.UNPREMUL
      });
      pixelMap.setColorSpace(ImageColorProfileService.workingSrgb());
      return pixelMap;
    } catch (error) {
      throw new AdjustmentPreviewError(
        'PIXELMAP_FAILED',
        `无法创建内存精调帧：${(error as Error).message}`,
        true
      );
    }
  }

  private static async writePreviewPng(context: common.Context, pixelMap: image.PixelMap,
    layerId: string, requestId: string): Promise<string> {
    const directory = AdjustmentPreviewService.directory(context);
    if (!fileIo.accessSync(directory)) fileIo.mkdirSync(directory);
    const path = `${directory}/preview-${AdjustmentPreviewService.safeSegment(layerId)}-${requestId}.png`;
    let target: fileIo.File | undefined = undefined;
    let packer: image.ImagePacker | undefined = undefined;
    try {
      target = fileIo.openSync(
        path, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      packer = image.createImagePacker();
      await packer.packToFile(pixelMap, target.fd, { format: 'image/png', quality: 100 });
      if (fileIo.statSync(path).size <= 8) throw new Error('精确预览编码结果为空');
      return path;
    } catch (error) {
      AdjustmentPreviewService.removeFileIfPresent(path);
      throw new AdjustmentPreviewError(
        'PREVIEW_ENCODE_FAILED', `无法发布精确预览：${(error as Error).message}`
      );
    } finally {
      if (target !== undefined) {
        try { fileIo.closeSync(target); } catch (_closeError) {}
      }
      if (packer !== undefined) {
        try { await packer.release(); } catch (_releaseError) {}
      }
    }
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

  private static openSource(uri: string): PreviewSourceHandle {
    let file: fileIo.File | undefined = undefined;
    try {
      file = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      const source = image.createImageSource(file.fd);
      if (source !== undefined) {
        return { source, file };
      }
    } catch (_error) {
    }
    // 解码器构造失败不代表文件未打开；关闭描述符后才能安全尝试 URI 回退。
    if (file !== undefined) try { fileIo.closeSync(file); } catch (_error) {}
    const source = image.createImageSource(uri);
    if (source === undefined) {
      throw new AdjustmentPreviewError('INVALID_SOURCE', '无法打开精调预览源图像', true);
    }
    return { source };
  }

  private static async closeSource(handle: PreviewSourceHandle): Promise<void> {
    try {
      await handle.source.release();
    } catch (_error) {
    }
    if (handle.file !== undefined) {
      try {
        fileIo.closeSync(handle.file);
      } catch (_error) {
      }
    }
  }

  private static directory(context: common.Context): string {
    return `${context.cacheDir}/${PREVIEW_DIRECTORY_NAME}`;
  }

  private static safeSegment(value: string): string {
    let result = '';
    for (let index = 0; index < value.length && result.length < 96; index += 1) {
      const code = value.charCodeAt(index);
      const isDigit = code >= 48 && code <= 57;
      const isUpper = code >= 65 && code <= 90;
      const isLower = code >= 97 && code <= 122;
      result += isDigit || isUpper || isLower || code === 45 || code === 95 ? value[index] : '_';
    }
    return result === '' ? 'layer' : result;
  }

  private static removeLayerPreviewsExcept(directory: string, safeLayerId: string, keepPath: string): void {
    const prefix = `preview-${safeLayerId}-`;
    const names = fileIo.listFileSync(directory);
    for (let index = 0; index < names.length; index += 1) {
      if (!names[index].startsWith(prefix)) {
        continue;
      }
      const path = `${directory}/${names[index]}`;
      if (path !== keepPath) {
        AdjustmentPreviewService.removeFileIfPresent(path);
      }
    }
  }

  private static removeMatchingFiles(directory: string, prefix: string): number {
    const names = fileIo.listFileSync(directory);
    let removed = 0;
    for (let index = 0; index < names.length; index += 1) {
      if (prefix !== '' && !names[index].startsWith(prefix)) {
        continue;
      }
      const path = `${directory}/${names[index]}`;
      if (AdjustmentPreviewService.removeFileIfPresent(path)) {
        removed += 1;
      }
    }
    return removed;
  }

  private static removeFileIfPresent(path: string): boolean {
    if (path === '') return false;
    try {
      fileIo.unlinkSync(path);
      return true;
    } catch (_error) {
      return false;
    }
  }
}
