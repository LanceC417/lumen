import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import {
  CanvasExportError,
  CanvasExportFormat,
  CanvasExportMetadataPolicy,
  CanvasExportProgress,
  CanvasExportProgressHandler,
  CanvasExportResult,
  CanvasExportSettings
} from '../../models/CanvasExportContracts';
import { EditorLayer, EditorSession } from '../../models/EditorSession';
import { AdjustmentPipelineService } from './AdjustmentPipelineService';
import { photographicSpatialScale } from './PhotographicSpatialMath';
import { Tiff16Encoder } from './Tiff16Encoder';
import { Tiff16Metadata } from './Tiff16Layout';
import { describeExportPrecision, ExportPrecisionDescriptor } from './ExportPrecisionMath';
import {
  DEFAULT_OUTPUT_COLOR_PROFILE,
  normalizeOutputColorProfile,
  OutputColorProfile,
  outputColorProfileFailure,
  supportsOutputColorProfile
} from './ColorProfileMath';
import { ImageColorProfileService } from './ImageColorProfileService';
import { createSrgbIccProfile } from './SrgbIccProfile';
import { RasterMaskService } from '../editor/RasterMaskService';
import { sampleMaskBilinear } from '../editor/MaskRasterMath';
import { normalizeMaskDensity, resolveMaskCoverage } from '../editor/MaskCoverageMath';
import { resolveClippedSourceAlpha } from '../editor/LayerClippingMath';
import { GeometryPipelineService } from './GeometryPipelineService';
import { planGeometryInputRaster } from './GeometryMath';
import { resolveCanvasRendererPlan } from './F16CanvasRoutingMath';
import { F16CanvasPlatformExecutor } from './F16CanvasPlatformExecutor';
import { F16CanvasPlatformResult } from './F16CanvasPlatformExecutor';
import { resolveDocumentInputReference } from '../../models/DocumentColorPipeline';
import {
  ADJUSTMENT_LAYER_TYPE,
  buildLayerHierarchy,
  collectEffectivelyVisibleLayerIndexes,
  GROUP_LAYER_TYPE,
  LayerTreeNode,
  mixAdjustedChannel,
  resolveAdjustmentCoverage
} from '../editor/LayerStructureMath';

export {
  CanvasExportError,
  CanvasExportFormat,
  CanvasExportMetadataPolicy,
  CanvasExportProgress,
  CanvasExportProgressHandler,
  CanvasExportResult,
  CanvasExportSettings
} from '../../models/CanvasExportContracts';
export { ExportDeliveryService } from './ExportDeliveryService';

interface ImageSourceHandle {
  source: image.ImageSource;
  file?: fileIo.File;
}

interface ImageInfoSize {
  width: number;
  height: number;
}

interface ImageInfoValue {
  size: ImageInfoSize;
}

interface ExportDimensions {
  width: number;
  height: number;
}

interface LogicalRect {
  x: number;
  y: number;
  width: number;
  height: number;
}

interface NormalizedExportSettings {
  format: CanvasExportFormat;
  quality: number;
  width: number;
  height: number;
  transparentBackground: boolean;
  backgroundColor: string;
  metadataPolicy: CanvasExportMetadataPolicy;
  colorProfile: OutputColorProfile;
  outputSharpening: number;
}

interface SourceDescriptor {
  rawWidth: number;
  rawHeight: number;
  orientedWidth: number;
  orientedHeight: number;
  orientation: number;
}

interface DecodedLayer {
  pixels: Uint8Array;
  width: number;
  height: number;
  spatialScale: number;
  sourceRect: LogicalRect;
  mask?: DecodedMask;
  maskInverted: boolean;
  maskDensity: number;
}

interface LayerDecodePlan {
  sourceRect: LogicalRect;
  orientedTargetWidth: number;
  orientedTargetHeight: number;
}

interface DecodedMask {
  coverage: Uint8Array;
  width: number;
  height: number;
}

interface MetadataValue {
  key: image.PropertyKey;
  value: string;
}

interface MetadataWriteResult {
  itemCount: number;
  warning: string;
}

interface CanvasRenderState {
  layers: EditorLayer[];
  settings: NormalizedExportSettings;
  documentRect: LogicalRect;
  maskCache: Map<string, DecodedMask>;
  onProgress?: CanvasExportProgressHandler;
  totalLayers: number;
  processedLayers: number;
  renderedLayerCount: number;
  isCancelled: () => boolean;
}

const LOGICAL_WIDTH = 900;
const LOGICAL_HEIGHT = 600;
// 50MP 的单张 RGBA 画布约占 191MiB。更大的多图层合成必须由后续 tile/native 渲染器承担，
// 这里显式拒绝，避免在 Pad 上因一次 ArrayBuffer 分配触发进程退出。
const MAX_COMPOSITE_PIXEL_COUNT = 50_000_000;
const MAX_WIDE_GAMUT_EXPORT_PIXEL_COUNT = 24_000_000;
const ROWS_PER_YIELD = 8;
const DEFAULT_BACKGROUND = '#FFFFFFFF';
const DEFAULT_SETTINGS: CanvasExportSettings = {
  format: 'JPEG',
  quality: 95,
  metadataPolicy: '保留基础信息',
  transparentBackground: false,
  backgroundColor: DEFAULT_BACKGROUND,
  colorProfile: DEFAULT_OUTPUT_COLOR_PROFILE,
  outputSharpening: 0
};
const BASIC_EXIF_KEYS: image.PropertyKey[] = [
  image.PropertyKey.MAKE,
  image.PropertyKey.MODEL,
  image.PropertyKey.DATE_TIME_ORIGINAL,
  image.PropertyKey.EXPOSURE_TIME,
  image.PropertyKey.F_NUMBER,
  image.PropertyKey.ISO_SPEED_RATINGS,
  image.PropertyKey.FOCAL_LENGTH,
  image.PropertyKey.LENS_MODEL,
  image.PropertyKey.ARTIST,
  image.PropertyKey.COPYRIGHT
];

// 真实画布导出：默认使用文档/原图尺寸，JPEG 与 PNG 都写入系统选择器返回的真实 URI。
// 像素循环按 8 行主动让出事件循环，导出阶段可持续回报进度，不会再执行一次不可中断的主线程长循环。
export class CanvasExportService {
  static async renderCanvas(
    session: EditorSession,
    destinationUri: string,
    settings?: CanvasExportSettings,
    onProgress?: CanvasExportProgressHandler,
    isCancelled: () => boolean = (): boolean => false,
    cacheContext?: common.Context
  ): Promise<CanvasExportResult> {
    const startedAt = Date.now();
    CanvasExportService.assertNotCancelled(isCancelled);
    CanvasExportService.validateDestination(destinationUri);
    const rendererPlan = resolveCanvasRendererPlan(session.document.colorPipeline);
    if (rendererPlan.route === 'F16_INPUT_EVIDENCE_REQUIRED') {
      throw new CanvasExportError('F16_PIPELINE_UNAVAILABLE', rendererPlan.reason);
    }
    CanvasExportService.emitProgress(onProgress, {
      stage: '准备',
      completed: 0,
      total: 1,
      message: '正在检查画布与输出设置'
    });

    const hierarchy = buildLayerHierarchy(session.document.layers);
    if (!hierarchy.valid) {
      throw new CanvasExportError(
        'INVALID_LAYER_STRUCTURE',
        `图层层级损坏，无法导出：${hierarchy.errorMessage}`
      );
    }
    const visibleIndexes = collectEffectivelyVisibleLayerIndexes(session.document.layers, hierarchy);
    const visibleLayers: EditorLayer[] = [];
    for (let index = 0; index < visibleIndexes.length; index += 1) {
      visibleLayers.push(session.document.layers[visibleIndexes[index]]);
    }
    if (visibleLayers.length === 0) {
      throw new CanvasExportError('NO_VISIBLE_CONTENT', '当前画布没有可见内容');
    }
    const visibleRaw = visibleLayers.filter((layer: EditorLayer) => layer.type === 'RAW');
    if (visibleRaw.length > 0) {
      throw new CanvasExportError(
        'RAW_RENDERER_UNAVAILABLE',
        '当前项目包含尚未显影的 RAW 图层。请先完成 RAW 显影，再导出成品。'
      );
    }

    const imageLayers = visibleLayers.filter((layer: EditorLayer) => layer.assetUri !== '');
    CanvasExportService.assertDestinationIsNotSource(session.document.layers, destinationUri);
    CanvasExportService.assertNotCancelled(isCancelled);
    const baseDimensions = await CanvasExportService.resolveDocumentDimensions(session, imageLayers);
    const normalized = CanvasExportService.normalizeSettings(settings, baseDimensions);

    if (rendererPlan.route === 'LEGACY_SRGB_UNORM8' &&
      await CanvasExportService.canUseDirectSourcePath(imageLayers, visibleLayers, baseDimensions, normalized)) {
      const directMetadata = normalized.metadataPolicy === '保留基础信息'
        ? await CanvasExportService.readBasicMetadata(imageLayers[0].assetUri) : [];
      return CanvasExportService.exportDirectSource(
        imageLayers[0], destinationUri, normalized, directMetadata, startedAt, onProgress, isCancelled
      );
    }

    const pixelCount = normalized.width * normalized.height;
    if (pixelCount > MAX_COMPOSITE_PIXEL_COUNT) {
      throw new CanvasExportError(
        'IMAGE_TOO_LARGE',
        `当前合成尺寸为 ${normalized.width} × ${normalized.height}，超过 Pad 端安全上限 5000 万像素。` +
        '请在导出设置中降低尺寸后重试。'
      );
    }

    let outputPixels: Uint8Array;
    let renderedLayerCount: number;
    let metadataValues: MetadataValue[];
    if (rendererPlan.route === 'F16_TILE_PIPELINE_CAPABILITY_CHECK') {
      const rendered = await CanvasExportService.renderF16Pixels(
        session, visibleLayers, baseDimensions, normalized, onProgress, isCancelled, cacheContext
      );
      outputPixels = rendered.pixels;
      renderedLayerCount = rendered.renderedLayerCount;
      metadataValues = normalized.metadataPolicy === '保留基础信息' && imageLayers.length > 0
        ? await CanvasExportService.readBasicMetadata(imageLayers[0].assetUri) : [];
    } else {
      const documentRect = CanvasExportService.fitRect(
        LOGICAL_WIDTH, LOGICAL_HEIGHT, baseDimensions.width / baseDimensions.height
      );
      await CanvasExportService.assertGeometryRasterLimits(imageLayers, normalized, documentRect);
      CanvasExportService.assertNotCancelled(isCancelled);
      metadataValues = normalized.metadataPolicy === '保留基础信息' && imageLayers.length > 0
        ? await CanvasExportService.readBasicMetadata(imageLayers[0].assetUri) : [];
      const maskCache = await CanvasExportService.preloadEnabledMasks(visibleLayers);
      CanvasExportService.assertNotCancelled(isCancelled);
      try {
        outputPixels = new Uint8Array(new ArrayBuffer(pixelCount * 4));
      } catch (_error) {
        throw new CanvasExportError('IMAGE_TOO_LARGE', '设备内存不足，无法创建当前尺寸的导出画布');
      }
      await CanvasExportService.initializeCanvas(
        outputPixels, normalized.width, normalized.height, [0, 0, 0, 0], isCancelled
      );
      const renderState: CanvasRenderState = {
        layers: session.document.layers, settings: normalized, documentRect, maskCache, onProgress,
        totalLayers: visibleLayers.length, processedLayers: 0, renderedLayerCount: 0, isCancelled
      };
      await CanvasExportService.renderLayerNodes(
        outputPixels, normalized.width, normalized.height, hierarchy.roots, renderState
      );
      renderedLayerCount = renderState.renderedLayerCount;
      if (renderedLayerCount === 0 && !CanvasExportService.hasVisibleBackground(visibleLayers)) {
        throw new CanvasExportError('NO_VISIBLE_CONTENT', '当前画布没有可导出的像素内容');
      }
    }

    if (normalized.format === 'JPEG' || !normalized.transparentBackground) {
      await CanvasExportService.flattenAlpha(
        outputPixels,
        normalized.width,
        normalized.height,
        CanvasExportService.parseColor(normalized.backgroundColor),
        isCancelled
      );
    }

    if (normalized.outputSharpening > 0) {
      CanvasExportService.emitProgress(onProgress, {
        stage: '合成',
        completed: 0,
        total: normalized.height,
        message: `正在应用输出锐化 ${normalized.outputSharpening}%`
      });
      await CanvasExportService.applyOutputSharpening(
        outputPixels,
        normalized.width,
        normalized.height,
        normalized.outputSharpening,
        onProgress,
        isCancelled
      );
    }

    CanvasExportService.emitProgress(onProgress, {
      stage: '编码',
      completed: 0,
      total: 1,
      message: `正在编码 ${normalized.format}`
    });
    const metadataResult = await CanvasExportService.packPixels(
      outputPixels,
      destinationUri,
      normalized,
      metadataValues,
      true,
      onProgress
    );
    CanvasExportService.assertNotCancelled(isCancelled);
    const bytesWritten = await CanvasExportService.readOutputSize(destinationUri);
    CanvasExportService.emitProgress(onProgress, {
      stage: '完成',
      completed: 1,
      total: 1,
      message: `已导出到 ${destinationUri}`
    });
    const precision = describeExportPrecision(normalized.format, 8);
    return {
      path: destinationUri,
      format: normalized.format,
      mimeType: CanvasExportService.mimeType(normalized.format),
      bitsPerChannel: precision.effectiveBitsPerChannel,
      containerBitsPerChannel: precision.containerBitsPerChannel,
      effectiveBitsPerChannel: precision.effectiveBitsPerChannel,
      quality: normalized.quality,
      width: normalized.width,
      height: normalized.height,
      renderedLayerCount,
      bytesWritten,
      metadataPolicy: normalized.metadataPolicy,
      metadataItemCount: metadataResult.itemCount,
      colorProfile: normalized.colorProfile,
      outputSharpening: normalized.outputSharpening,
      durationMs: Date.now() - startedAt,
      usedDirectSourcePath: false,
      warnings: CanvasExportService.resultWarnings(metadataResult.warning, precision)
    };
  }

  static formatError(error: Error): string {
    const exportError = error as CanvasExportError;
    if (exportError.code !== undefined) {
      return `导出失败：${exportError.message}`;
    }
    return error.message === '' ? '导出失败，请检查保存位置和剩余空间' : `导出失败：${error.message}`;
  }

  private static async renderF16Pixels(session: EditorSession, visibleLayers: EditorLayer[],
    baseDimensions: ExportDimensions, normalized: NormalizedExportSettings,
    onProgress: CanvasExportProgressHandler | undefined, isCancelled: () => boolean,
    cacheContext?: common.Context): Promise<F16CanvasPlatformResult> {
    let rendered: F16CanvasPlatformResult;
    try {
      rendered = await F16CanvasPlatformExecutor.render({
        visibleLayers,
        documentWidth: baseDimensions.width,
        documentHeight: baseDimensions.height,
        outputWidth: normalized.width,
        outputHeight: normalized.height,
        inputReference: resolveDocumentInputReference(session.document.colorPipeline),
        outputProfileId: normalized.colorProfile,
        cacheContext,
        isCancelled,
        onTile: (completed: number, total: number, cacheHits: number): void => {
          CanvasExportService.emitProgress(onProgress, {
            stage: '合成', completed, total,
            message: `正在执行 F16 分块：${completed} / ${total}（缓存命中 ${cacheHits}）`
          });
        }
      });
    } catch (error) {
      if ((error as CanvasExportError).code !== undefined) throw error as CanvasExportError;
      const message = (error as Error).message;
      if (message === '已取消导出') throw error as Error;
      throw new CanvasExportError(
        'F16_PIPELINE_UNAVAILABLE', message === '' ? 'F16 生产能力检查失败' : message
      );
    }
    return rendered;
  }

  private static resultWarnings(metadataWarning: string, precision: ExportPrecisionDescriptor): string[] {
    const warnings: string[] = [];
    if (metadataWarning !== '') {
      warnings.push(metadataWarning);
    }
    if (precision.warning !== '') {
      warnings.push(precision.warning);
    }
    return warnings;
  }

  private static async exportDirectSource(
    layer: EditorLayer,
    destinationUri: string,
    settings: NormalizedExportSettings,
    metadataValues: MetadataValue[],
    startedAt: number,
    onProgress?: CanvasExportProgressHandler,
    isCancelled: () => boolean = (): boolean => false
  ): Promise<CanvasExportResult> {
    const handle = CanvasExportService.openSource(layer.assetUri);
    let targetFile: fileIo.File | undefined = undefined;
    let packer: image.ImagePacker | undefined = undefined;
    let outputPixelMap: image.PixelMap | undefined = undefined;
    try {
      CanvasExportService.assertNotCancelled(isCancelled);
      CanvasExportService.emitProgress(onProgress, {
        stage: '编码',
        completed: 0,
        total: 1,
        message: `正在按原始尺寸编码 ${settings.format}`
      });
      outputPixelMap = await handle.source.createPixelMap({
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
        desiredColorSpace: ImageColorProfileService.manager(settings.colorProfile),
        editable: false
      });
      CanvasExportService.assertNotCancelled(isCancelled);
      ImageColorProfileService.assertPixelMapProfile(outputPixelMap, settings.colorProfile);
      targetFile = CanvasExportService.openDestination(destinationUri);
      packer = image.createImagePacker();
      await packer.packToFile(outputPixelMap, targetFile.fd, {
        format: CanvasExportService.mimeType(settings.format),
        quality: settings.quality,
        needsPackProperties: false
      });
      CanvasExportService.assertNotCancelled(isCancelled);
      fileIo.fsyncSync(targetFile.fd);
      const metadataResult = await CanvasExportService.writeMetadata(
        targetFile.fd,
        metadataValues,
        false,
        settings.metadataPolicy,
        onProgress
      );
      fileIo.fsyncSync(targetFile.fd);
      fileIo.closeSync(targetFile);
      targetFile = undefined;
      await ImageColorProfileService.verifyEncodedFile(destinationUri, settings.colorProfile);
      CanvasExportService.emitProgress(onProgress, {
        stage: '完成',
        completed: 1,
        total: 1,
        message: `已导出到 ${destinationUri}`
      });
      const precision = describeExportPrecision(settings.format, 8);
      return {
        path: destinationUri,
        format: settings.format,
        mimeType: CanvasExportService.mimeType(settings.format),
        bitsPerChannel: precision.effectiveBitsPerChannel,
        containerBitsPerChannel: precision.containerBitsPerChannel,
        effectiveBitsPerChannel: precision.effectiveBitsPerChannel,
        quality: settings.quality,
        width: settings.width,
        height: settings.height,
        renderedLayerCount: 1,
        bytesWritten: await CanvasExportService.readOutputSize(destinationUri),
        metadataPolicy: settings.metadataPolicy,
        metadataItemCount: metadataResult.itemCount,
        colorProfile: settings.colorProfile,
        outputSharpening: settings.outputSharpening,
        durationMs: Date.now() - startedAt,
        usedDirectSourcePath: true,
        warnings: CanvasExportService.resultWarnings(metadataResult.warning, precision)
      };
    } catch (error) {
      const message = (error as Error).message;
      if (message === '已取消导出') throw error as Error;
      throw new CanvasExportError('ENCODE_FAILED', message === '' ? '无法编码原始图片' : message);
    } finally {
      if (packer !== undefined) {
        try {
          await packer.release();
        } catch (_error) {
        }
      }
      if (outputPixelMap !== undefined) {
        try {
          await outputPixelMap.release();
        } catch (_error) {
        }
      }
      if (targetFile !== undefined) {
        try {
          fileIo.closeSync(targetFile);
        } catch (_error) {
        }
      }
      await CanvasExportService.closeSource(handle);
    }
  }

  private static async packPixels(
    pixels: Uint8Array,
    destinationUri: string,
    settings: NormalizedExportSettings,
    metadataValues: MetadataValue[],
    normalizeOrientation: boolean,
    onProgress?: CanvasExportProgressHandler
  ): Promise<MetadataWriteResult> {
    if (settings.format === 'TIFF') {
      let tiffFile: fileIo.File | undefined = undefined;
      try {
        tiffFile = CanvasExportService.openDestination(destinationUri);
        const tiffMetadata = settings.metadataPolicy === '保留基础信息'
          ? CanvasExportService.toTiffMetadata(metadataValues)
          : undefined;
        const encoded = await Tiff16Encoder.encodeToFile(
          tiffFile.fd,
          pixels,
          settings.width,
          settings.height,
          settings.transparentBackground,
          tiffMetadata,
          createSrgbIccProfile(),
          (progress): void => {
            CanvasExportService.emitProgress(onProgress, {
              stage: '编码',
              completed: progress.completedPixels,
              total: progress.totalPixels,
              message: `正在写入 16-bit TIFF：${progress.completedPixels} / ${progress.totalPixels} 像素`
            });
          }
        );
        fileIo.closeSync(tiffFile);
        tiffFile = undefined;
        await ImageColorProfileService.verifyEncodedFile(destinationUri, settings.colorProfile);
        return { itemCount: encoded.metadataItemCount, warning: '' };
      } catch (error) {
        const message = (error as Error).message;
        throw new CanvasExportError('ENCODE_FAILED', message === '' ? '无法编码 16-bit TIFF' : message);
      } finally {
        if (tiffFile !== undefined) {
          try {
            fileIo.closeSync(tiffFile);
          } catch (_error) {
          }
        }
      }
    }

    let outputPixelMap: image.PixelMap | undefined = undefined;
    let packer: image.ImagePacker | undefined = undefined;
    let targetFile: fileIo.File | undefined = undefined;
    try {
      outputPixelMap = await image.createPixelMap(pixels.buffer, {
        size: { width: settings.width, height: settings.height },
        srcPixelFormat: image.PixelMapFormat.RGBA_8888,
        pixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: true,
        alphaType: settings.format === 'PNG' ? image.AlphaType.UNPREMUL : image.AlphaType.OPAQUE
      });
      await ImageColorProfileService.convertWorkingSrgbPixelMap(outputPixelMap, settings.colorProfile);
      targetFile = CanvasExportService.openDestination(destinationUri);
      packer = image.createImagePacker();
      await packer.packToFile(outputPixelMap, targetFile.fd, {
        format: CanvasExportService.mimeType(settings.format),
        quality: settings.quality,
        needsPackProperties: false
      });
      fileIo.fsyncSync(targetFile.fd);
      const metadataResult = await CanvasExportService.writeMetadata(
        targetFile.fd,
        metadataValues,
        normalizeOrientation,
        settings.metadataPolicy,
        onProgress
      );
      fileIo.fsyncSync(targetFile.fd);
      fileIo.closeSync(targetFile);
      targetFile = undefined;
      await ImageColorProfileService.verifyEncodedFile(destinationUri, settings.colorProfile);
      return metadataResult;
    } catch (error) {
      const message = (error as Error).message;
      throw new CanvasExportError('ENCODE_FAILED', message === '' ? `无法编码 ${settings.format}` : message);
    } finally {
      if (packer !== undefined) {
        try {
          await packer.release();
        } catch (_error) {
        }
      }
      if (outputPixelMap !== undefined) {
        try {
          await outputPixelMap.release();
        } catch (_error) {
        }
      }
      if (targetFile !== undefined) {
        try {
          fileIo.closeSync(targetFile);
        } catch (_error) {
        }
      }
    }
  }

  /**
   * 同一层级始终按 layers 中的底到顶顺序合成。组使用透明隔离缓冲区，
   * 调整图层只作用于它之前已经进入当前缓冲区的兄弟结果。
   */
  private static async renderLayerNodes(
    target: Uint8Array,
    width: number,
    height: number,
    nodes: LayerTreeNode[],
    state: CanvasRenderState
  ): Promise<void> {
    let clippingBaseAlpha: Uint8Array | undefined = undefined;
    for (let index = 0; index < nodes.length; index += 1) {
      CanvasExportService.assertNotCancelled(state.isCancelled);
      const node = nodes[index];
      const layer = state.layers[node.layerIndex];
      if (!layer.visible) {
        if (layer.type !== ADJUSTMENT_LAYER_TYPE && layer.clipToBelow !== true) {
          clippingBaseAlpha = undefined;
        }
        continue;
      }

      if (layer.type === GROUP_LAYER_TYPE) {
        let groupPixels: Uint8Array;
        try {
          groupPixels = new Uint8Array(new ArrayBuffer(target.length));
        } catch (_error) {
          throw new CanvasExportError('IMAGE_TOO_LARGE', `内存不足，无法合成图层组“${layer.name}”`);
        }
        await CanvasExportService.renderLayerNodes(groupPixels, width, height, node.children, state);
        const groupMask = CanvasExportService.maskForLayer(layer, state.maskCache);
        await CanvasExportService.compositeFullCanvasLayer(
          target,
          groupPixels,
          width,
          height,
          layer,
          groupMask,
          layer.maskInverted === true,
          layer.maskDensity,
          state.isCancelled
        );
        clippingBaseAlpha = CanvasExportService.fullCanvasLayerAlpha(
          groupPixels,
          width,
          height,
          layer.opacity,
          groupMask,
          layer.maskInverted === true,
          layer.maskDensity
        );
        CanvasExportService.markLayerProcessed(state, `已合成图层组“${layer.name}”`);
        continue;
      }

      if (layer.type === ADJUSTMENT_LAYER_TYPE) {
        await CanvasExportService.applyAdjustmentLayer(
          target,
          width,
          height,
          layer,
          CanvasExportService.maskForLayer(layer, state.maskCache),
          layer.maskInverted === true,
          layer.maskDensity,
          state.isCancelled
        );
        CanvasExportService.markLayerProcessed(state, `已应用调整图层“${layer.name}”`);
        continue;
      }

      if (layer.type === '背景') {
        const backgroundMask = CanvasExportService.maskForLayer(layer, state.maskCache);
        await CanvasExportService.fillColor(
          target,
          width,
          height,
          layer.color,
          layer.opacity,
          backgroundMask,
          layer.maskInverted === true,
          layer.maskDensity,
          state.isCancelled
        );
        clippingBaseAlpha = CanvasExportService.backgroundLayerAlpha(
          width,
          height,
          layer.color,
          layer.opacity,
          backgroundMask,
          layer.maskInverted === true,
          layer.maskDensity
        );
        CanvasExportService.markLayerProcessed(state, `已合成背景“${layer.name}”`);
        continue;
      }

      if (layer.assetUri === '') {
        if (layer.clipToBelow !== true) {
          clippingBaseAlpha = undefined;
        }
        CanvasExportService.markLayerProcessed(state, `图层“${layer.name}”没有可合成的像素`);
        continue;
      }

      CanvasExportService.emitProgress(state.onProgress, {
        stage: '解码',
        completed: state.processedLayers,
        total: state.totalLayers,
        message: `正在读取 ${layer.name}`
      });
      let decoded = await CanvasExportService.decodeLayer(
        layer,
        state.settings,
        state.documentRect,
        state.maskCache
      );
      CanvasExportService.assertNotCancelled(state.isCancelled);
      decoded = CanvasExportService.applyGeometry(decoded, layer);
      CanvasExportService.emitProgress(state.onProgress, {
        stage: '合成',
        completed: state.processedLayers,
        total: state.totalLayers,
        message: `正在合成 ${layer.name}`
      });
      await CanvasExportService.applyToneAdjustments(
        decoded.pixels, decoded.width, decoded.height, layer, state.isCancelled, decoded.spatialScale
      );
      const layerAlpha: Uint8Array = await CanvasExportService.compositeLayer(
        target,
        width,
        height,
        state.documentRect,
        decoded,
        layer,
        layer.clipToBelow === true ? clippingBaseAlpha : undefined,
        state.isCancelled
      );
      if (layer.clipToBelow !== true) {
        clippingBaseAlpha = layerAlpha;
      }
      state.renderedLayerCount += 1;
      CanvasExportService.markLayerProcessed(state, `已合成图层“${layer.name}”`);
    }
  }

  private static markLayerProcessed(state: CanvasRenderState, message: string): void {
    state.processedLayers += 1;
    CanvasExportService.emitProgress(state.onProgress, {
      stage: '合成',
      completed: state.processedLayers,
      total: state.totalLayers,
      message
    });
  }

  private static async compositeFullCanvasLayer(
    target: Uint8Array,
    source: Uint8Array,
    width: number,
    height: number,
    layer: EditorLayer,
    mask?: DecodedMask,
    maskInverted: boolean = false,
    maskDensity: number = 1,
    isCancelled: () => boolean = (): boolean => false
  ): Promise<void> {
    for (let y = 0; y < height; y += 1) {
      for (let x = 0; x < width; x += 1) {
        const offset = (y * width + x) * 4;
        let sourceAlpha = source[offset + 3];
        if (sourceAlpha <= 0) {
          continue;
        }
        if (mask !== undefined) {
          let coverage = CanvasExportService.sampleFullCanvasMask(mask, x, y, width, height);
          coverage = resolveMaskCoverage(coverage, maskInverted, maskDensity);
          sourceAlpha *= coverage / 255;
        }
        CanvasExportService.blendPixel(
          target,
          offset,
          source[offset],
          source[offset + 1],
          source[offset + 2],
          sourceAlpha,
          layer.opacity,
          layer.blendMode
        );
      }
      if ((y + 1) % ROWS_PER_YIELD === 0) {
        await CanvasExportService.yieldToUi();
        CanvasExportService.assertNotCancelled(isCancelled);
      }
    }
  }

  private static async applyAdjustmentLayer(
    target: Uint8Array,
    width: number,
    height: number,
    layer: EditorLayer,
    mask?: DecodedMask,
    maskInverted: boolean = false,
    maskDensity: number = 1,
    isCancelled: () => boolean = (): boolean => false
  ): Promise<void> {
    const glow = layer.glow === undefined ? 0 : layer.glow;
    const bloom = layer.highlightBloom === undefined ? 0 : layer.highlightBloom;
    const smoothing = layer.gradientSmoothing === undefined ? 0 : layer.gradientSmoothing;
    if (layer.opacity <= 0 ||
      (AdjustmentPipelineService.isNeutral(layer) && glow <= 0.01 && bloom <= 0.01 && smoothing <= 0.01)) {
      return;
    }
    let adjusted: Uint8Array;
    try {
      adjusted = new Uint8Array(target);
    } catch (_error) {
      throw new CanvasExportError('IMAGE_TOO_LARGE', `内存不足，无法应用调整图层“${layer.name}”`);
    }
    await CanvasExportService.applyToneAdjustments(adjusted, width, height, layer, isCancelled);
    for (let y = 0; y < height; y += 1) {
      for (let x = 0; x < width; x += 1) {
        const offset = (y * width + x) * 4;
        // 调整图层不能在全透明区域创造新的不透明像素。
        if (target[offset + 3] <= 0) {
          continue;
        }
        let maskCoverage = 255;
        if (mask !== undefined) {
          maskCoverage = CanvasExportService.sampleFullCanvasMask(mask, x, y, width, height);
          maskCoverage = resolveMaskCoverage(maskCoverage, maskInverted, maskDensity);
        }
        const coverage = resolveAdjustmentCoverage(layer.opacity, maskCoverage);
        if (coverage <= 0) {
          continue;
        }
        let nonSeparable: number[] | undefined = undefined;
        if (layer.blendMode === 'color' || layer.blendMode === 'luminosity') {
          nonSeparable = CanvasExportService.blendNonSeparable(
            [target[offset], target[offset + 1], target[offset + 2]],
            [adjusted[offset], adjusted[offset + 1], adjusted[offset + 2]],
            layer.blendMode
          );
        }
        for (let channel = 0; channel < 3; channel += 1) {
          const effect = nonSeparable === undefined
            ? CanvasExportService.blendChannel(target[offset + channel], adjusted[offset + channel], layer.blendMode)
            : nonSeparable[channel];
          target[offset + channel] = mixAdjustedChannel(target[offset + channel], effect, coverage);
        }
        // Alpha 保持原样；调整强度只插值颜色效果。
      }
      if ((y + 1) % ROWS_PER_YIELD === 0) {
        await CanvasExportService.yieldToUi();
        CanvasExportService.assertNotCancelled(isCancelled);
      }
    }
  }

  private static sampleFullCanvasMask(
    mask: DecodedMask,
    x: number,
    y: number,
    width: number,
    height: number
  ): number {
    const normalizedX = width <= 1 ? 0 : x / (width - 1);
    const normalizedY = height <= 1 ? 0 : y / (height - 1);
    return sampleMaskBilinear(mask.coverage, mask.width, mask.height, normalizedX, normalizedY);
  }

  private static async decodeLayer(
    layer: EditorLayer,
    settings: NormalizedExportSettings,
    documentRect: LogicalRect,
    maskCache: Map<string, DecodedMask>
  ): Promise<DecodedLayer> {
    const handle = CanvasExportService.openSource(layer.assetUri);
    let pixelMap: image.PixelMap | undefined = undefined;
    try {
      const descriptor = await CanvasExportService.readSourceDescriptor(handle.source);
      const decodePlan = CanvasExportService.planLayerDecode(descriptor, settings, documentRect);
      const sourceRect = decodePlan.sourceRect;
      const orientedTargetWidth = decodePlan.orientedTargetWidth;
      const orientedTargetHeight = decodePlan.orientedTargetHeight;
      const swapsAxes = descriptor.orientation >= 5 && descriptor.orientation <= 8;
      const rawTargetWidth = swapsAxes ? orientedTargetHeight : orientedTargetWidth;
      const rawTargetHeight = swapsAxes ? orientedTargetWidth : orientedTargetHeight;
      pixelMap = await handle.source.createPixelMap({
        desiredSize: { width: rawTargetWidth, height: rawTargetHeight },
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
        desiredColorSpace: ImageColorProfileService.workingSrgb(),
        editable: true
      });
      ImageColorProfileService.assertPixelMapProfile(pixelMap, 'sRGB');
      await CanvasExportService.applyOrientation(pixelMap, descriptor.orientation);
      const decodedInfo = await pixelMap.getImageInfo() as ImageInfoValue;
      const buffer = new ArrayBuffer(decodedInfo.size.width * decodedInfo.size.height * 4);
      await pixelMap.readPixelsToBuffer(buffer);
      return {
        pixels: new Uint8Array(buffer),
        width: decodedInfo.size.width,
        height: decodedInfo.size.height,
        spatialScale: photographicSpatialScale(decodedInfo.size.width, decodedInfo.size.height),
        sourceRect,
        mask: CanvasExportService.maskForLayer(layer, maskCache),
        maskInverted: layer.maskInverted === true,
        maskDensity: normalizeMaskDensity(layer.maskDensity)
      };
    } catch (error) {
      const exportError = error as CanvasExportError;
      if (exportError.name === 'CanvasExportError' && exportError.code !== undefined) throw exportError;
      const message = (error as Error).message;
      throw new CanvasExportError('DECODE_FAILED', `无法读取图层“${layer.name}”${message === '' ? '' : `：${message}`}`);
    } finally {
      if (pixelMap !== undefined) {
        try {
          await pixelMap.release();
        } catch (_error) {
        }
      }
      await CanvasExportService.closeSource(handle);
    }
  }

  private static planLayerDecode(descriptor: SourceDescriptor, settings: NormalizedExportSettings,
    documentRect: LogicalRect): LayerDecodePlan {
    const sourceRect = CanvasExportService.fitRect(
      LOGICAL_WIDTH,
      LOGICAL_HEIGHT,
      descriptor.orientedWidth / descriptor.orientedHeight
    );
    const scaleForWidth = sourceRect.width * settings.width / documentRect.width / descriptor.orientedWidth;
    const scaleForHeight = sourceRect.height * settings.height / documentRect.height / descriptor.orientedHeight;
    const decodeScale = Math.min(1, Math.max(scaleForWidth, scaleForHeight));
    return {
      sourceRect,
      orientedTargetWidth: Math.max(1, Math.round(descriptor.orientedWidth * decodeScale)),
      orientedTargetHeight: Math.max(1, Math.round(descriptor.orientedHeight * decodeScale))
    };
  }

  private static async assertGeometryRasterLimits(layers: EditorLayer[], settings: NormalizedExportSettings,
    documentRect: LogicalRect): Promise<void> {
    for (let index = 0; index < layers.length; index += 1) {
      const layer = layers[index];
      if (GeometryPipelineService.isNeutral(layer.geometry)) continue;
      const handle = CanvasExportService.openSource(layer.assetUri);
      try {
        const descriptor = await CanvasExportService.readSourceDescriptor(handle.source);
        const decodePlan = CanvasExportService.planLayerDecode(descriptor, settings, documentRect);
        const geometryPlan = planGeometryInputRaster(
          decodePlan.orientedTargetWidth,
          decodePlan.orientedTargetHeight
        );
        if (!geometryPlan.withinLimit) {
          throw new CanvasExportError(
            'IMAGE_TOO_LARGE',
            `当前图层“${layer.name}”的几何处理栅格为 ${decodePlan.orientedTargetWidth} × ${
              decodePlan.orientedTargetHeight}，超过 ${
              Math.round(geometryPlan.maximumPixels / 1_000_000)}MP 安全上限。` +
            `请把导出尺寸降至约 ${geometryPlan.width} × ${geometryPlan.height} 或更小后重试。`
          );
        }
      } catch (error) {
        const exportError = error as CanvasExportError;
        if (exportError.name === 'CanvasExportError' && exportError.code !== undefined) throw exportError;
        const message = (error as Error).message;
        throw new CanvasExportError(
          'DECODE_FAILED',
          `无法预检图层“${layer.name}”${message === '' ? '' : `：${message}`}`
        );
      } finally {
        await CanvasExportService.closeSource(handle);
      }
    }
  }

  private static async compositeLayer(
    output: Uint8Array,
    outputWidth: number,
    outputHeight: number,
    documentRect: LogicalRect,
    decoded: DecodedLayer,
    layer: EditorLayer,
    clippingBaseAlpha?: Uint8Array,
    isCancelled: () => boolean = (): boolean => false
  ): Promise<Uint8Array> {
    const layerAlpha = new Uint8Array(outputWidth * outputHeight);
    const angle = layer.rotation * Math.PI / 180;
    const cosine = Math.cos(angle);
    const sine = Math.sin(angle);
    const centerX = layer.x + layer.width / 2;
    const centerY = layer.y + layer.height / 2;
    const scaleX = Math.max(0.001, layer.scaleX);
    const scaleY = Math.max(0.001, layer.scaleY);
    for (let outputY = 0; outputY < outputHeight; outputY += 1) {
      const logicalY = documentRect.y + (outputY + 0.5) * documentRect.height / outputHeight;
      for (let outputX = 0; outputX < outputWidth; outputX += 1) {
        const logicalX = documentRect.x + (outputX + 0.5) * documentRect.width / outputWidth;
        const deltaX = logicalX - centerX;
        const deltaY = logicalY - centerY;
        const unrotatedX = (deltaX * cosine + deltaY * sine) / scaleX;
        const unrotatedY = (-deltaX * sine + deltaY * cosine) / scaleY;
        if (Math.abs(unrotatedX) > layer.width / 2 || Math.abs(unrotatedY) > layer.height / 2) {
          continue;
        }

        const imageLogicalX = unrotatedX + LOGICAL_WIDTH / 2;
        const imageLogicalY = unrotatedY + LOGICAL_HEIGHT / 2;
        const normalizedX = (imageLogicalX - decoded.sourceRect.x) / decoded.sourceRect.width;
        const normalizedY = (imageLogicalY - decoded.sourceRect.y) / decoded.sourceRect.height;
        if (normalizedX < 0 || normalizedY < 0 || normalizedX > 1 || normalizedY > 1) {
          continue;
        }

        // sourceRect 描述图像外边界；目标已按像素中心取样，必须映回源中心坐标。
        // 使用 (width - 1) 会让原尺寸无变换图也向内插值近半个像素，抹平纹理。
        // 先限制连续坐标再计算混合权重：边界复制最近像素，不能产生负权重。
        const sourceX = Math.max(0, Math.min(decoded.width - 1, normalizedX * decoded.width - 0.5));
        const sourceY = Math.max(0, Math.min(decoded.height - 1, normalizedY * decoded.height - 0.5));
        const left = Math.max(0, Math.min(decoded.width - 1, Math.floor(sourceX)));
        const top = Math.max(0, Math.min(decoded.height - 1, Math.floor(sourceY)));
        const right = Math.min(decoded.width - 1, left + 1);
        const bottom = Math.min(decoded.height - 1, top + 1);
        const xMix = sourceX - left;
        const yMix = sourceY - top;
        const topLeftOffset = (top * decoded.width + left) * 4;
        const topRightOffset = (top * decoded.width + right) * 4;
        const bottomLeftOffset = (bottom * decoded.width + left) * 4;
        const bottomRightOffset = (bottom * decoded.width + right) * 4;
        let sourceAlpha = CanvasExportService.interpolateChannel(
          decoded.pixels,
          topLeftOffset,
          topRightOffset,
          bottomLeftOffset,
          bottomRightOffset,
          3,
          xMix,
          yMix
        );
        if (sourceAlpha <= 0) {
          continue;
        }
        const sourceRed = CanvasExportService.interpolateChannel(
          decoded.pixels,
          topLeftOffset,
          topRightOffset,
          bottomLeftOffset,
          bottomRightOffset,
          0,
          xMix,
          yMix,
          sourceAlpha
        );
        const sourceGreen = CanvasExportService.interpolateChannel(
          decoded.pixels,
          topLeftOffset,
          topRightOffset,
          bottomLeftOffset,
          bottomRightOffset,
          1,
          xMix,
          yMix,
          sourceAlpha
        );
        const sourceBlue = CanvasExportService.interpolateChannel(
          decoded.pixels,
          topLeftOffset,
          topRightOffset,
          bottomLeftOffset,
          bottomRightOffset,
          2,
          xMix,
          yMix,
          sourceAlpha
        );
        if (decoded.mask !== undefined) {
          // 蒙版共享精调预览的“首尾像素中心为 0/1”合同，不将图像外边界直接传入。
          let maskCoverage = sampleMaskBilinear(
            decoded.mask.coverage,
            decoded.mask.width,
            decoded.mask.height,
            decoded.width <= 1 ? 0 : sourceX / (decoded.width - 1),
            decoded.height <= 1 ? 0 : sourceY / (decoded.height - 1)
          );
          maskCoverage = resolveMaskCoverage(maskCoverage, decoded.maskInverted, decoded.maskDensity);
          sourceAlpha *= maskCoverage / 255;
        }
        const targetOffset = (outputY * outputWidth + outputX) * 4;
        if (layer.clipToBelow === true) {
          const baseAlpha = clippingBaseAlpha === undefined
            ? 0 : clippingBaseAlpha[outputY * outputWidth + outputX];
          sourceAlpha = resolveClippedSourceAlpha(sourceAlpha, baseAlpha, 1);
        }
        layerAlpha[outputY * outputWidth + outputX] = CanvasExportService.clampChannel(
          sourceAlpha * layer.opacity
        );
        CanvasExportService.blendPixel(
          output,
          targetOffset,
          sourceRed,
          sourceGreen,
          sourceBlue,
          sourceAlpha,
          layer.opacity,
          layer.blendMode
        );
      }
      if ((outputY + 1) % ROWS_PER_YIELD === 0) {
        await CanvasExportService.yieldToUi();
        CanvasExportService.assertNotCancelled(isCancelled);
      }
    }
    return layerAlpha;
  }

  private static fullCanvasLayerAlpha(
    source: Uint8Array,
    width: number,
    height: number,
    opacity: number,
    mask?: DecodedMask,
    maskInverted: boolean = false,
    maskDensity: number = 1
  ): Uint8Array {
    const result = new Uint8Array(width * height);
    for (let y = 0; y < height; y += 1) {
      for (let x = 0; x < width; x += 1) {
        let alpha = source[(y * width + x) * 4 + 3] * opacity;
        if (mask !== undefined) {
          let coverage = CanvasExportService.sampleFullCanvasMask(mask, x, y, width, height);
          coverage = resolveMaskCoverage(coverage, maskInverted, maskDensity);
          alpha *= coverage / 255;
        }
        result[y * width + x] = CanvasExportService.clampChannel(alpha);
      }
    }
    return result;
  }

  private static backgroundLayerAlpha(
    width: number,
    height: number,
    color: string,
    opacity: number,
    mask?: DecodedMask,
    maskInverted: boolean = false,
    maskDensity: number = 1
  ): Uint8Array {
    const rgba = CanvasExportService.parseColor(color);
    const result = new Uint8Array(width * height);
    for (let y = 0; y < height; y += 1) {
      for (let x = 0; x < width; x += 1) {
        let alpha = rgba[3] * opacity;
        if (mask !== undefined) {
          let coverage = CanvasExportService.sampleFullCanvasMask(mask, x, y, width, height);
          coverage = resolveMaskCoverage(coverage, maskInverted, maskDensity);
          alpha *= coverage / 255;
        }
        result[y * width + x] = CanvasExportService.clampChannel(alpha);
      }
    }
    return result;
  }

  private static applyGeometry(decoded: DecodedLayer, layer: EditorLayer): DecodedLayer {
    if (GeometryPipelineService.isNeutral(layer.geometry)) {
      return decoded;
    }
    try {
      const inputWidth = decoded.width;
      const inputHeight = decoded.height;
      const result = GeometryPipelineService.transformRgba({
        pixels: decoded.pixels,
        width: decoded.width,
        height: decoded.height,
        parameters: layer.geometry
      });
      let mappedMask = decoded.mask;
      if (mappedMask !== undefined) {
        const transformed = GeometryPipelineService.transformMask(
          mappedMask.coverage, mappedMask.width, mappedMask.height,
          inputWidth, inputHeight, layer.geometry, { width: result.width, height: result.height }
        );
        mappedMask = { coverage: transformed.coverage, width: transformed.width, height: transformed.height };
      }
      return {
        pixels: result.pixels,
        width: result.width,
        height: result.height,
        spatialScale: decoded.spatialScale,
        sourceRect: CanvasExportService.fitRect(LOGICAL_WIDTH, LOGICAL_HEIGHT, result.width / result.height),
        mask: mappedMask,
        maskInverted: decoded.maskInverted,
        maskDensity: decoded.maskDensity
      };
    } catch (error) {
      const message = (error as Error).message;
      throw new CanvasExportError(
        'DECODE_FAILED',
        `无法应用图层“${layer.name}”的镜头与几何校正${message === '' ? '' : `：${message}`}`
      );
    }
  }

  private static interpolateChannel(
    pixels: Uint8Array,
    topLeftOffset: number,
    topRightOffset: number,
    bottomLeftOffset: number,
    bottomRightOffset: number,
    channel: number,
    xMix: number,
    yMix: number,
    sourceAlpha: number = 255
  ): number {
    // RGBA 缓冲是直通色；重采样必须先按覆盖率预乘，插值后再除以目标 alpha。
    // 否则透明像素中的任意隐藏 RGB 会渗入可见边缘；不透明像素仍是普通双线性。
    // 使用非负权重累加、最后才反预乘，避免极小 alpha 放大中间值后相减失精度。
    const covered = channel !== 3 && sourceAlpha < 255;
    const topLeft = pixels[topLeftOffset + channel] * (covered ? pixels[topLeftOffset + 3] : 1);
    const topRight = pixels[topRightOffset + channel] * (covered ? pixels[topRightOffset + 3] : 1);
    const bottomLeft = pixels[bottomLeftOffset + channel] *
      (covered ? pixels[bottomLeftOffset + 3] : 1);
    const bottomRight = pixels[bottomRightOffset + channel] *
      (covered ? pixels[bottomRightOffset + 3] : 1);
    const topValue = topLeft * (1 - xMix) + topRight * xMix;
    const bottomValue = bottomLeft * (1 - xMix) + bottomRight * xMix;
    const value = topValue * (1 - yMix) + bottomValue * yMix;
    return covered ? value / sourceAlpha : value;
  }

  private static blendPixel(
    target: Uint8Array,
    targetOffset: number,
    sourceRed: number,
    sourceGreen: number,
    sourceBlue: number,
    sourceAlphaValue: number,
    opacity: number,
    mode: string
  ): void {
    const sourceAlpha = Math.max(0, Math.min(1, opacity * sourceAlphaValue / 255));
    if (sourceAlpha <= 0) {
      return;
    }
    const destinationAlpha = target[targetOffset + 3] / 255;
    // 透明隔离组中的第一个图层没有背景色可供混合；此时各种混合模式都应先
    // 写入源颜色。否则 multiply 会把透明底变成黑色，screen 也会得到错误边缘。
    if (destinationAlpha <= 0.000001) {
      target[targetOffset] = CanvasExportService.clampChannel(sourceRed);
      target[targetOffset + 1] = CanvasExportService.clampChannel(sourceGreen);
      target[targetOffset + 2] = CanvasExportService.clampChannel(sourceBlue);
      target[targetOffset + 3] = CanvasExportService.clampChannel(sourceAlpha * 255);
      return;
    }
    const outputAlpha = sourceAlpha + destinationAlpha * (1 - sourceAlpha);
    if (outputAlpha <= 0) {
      return;
    }
    let nonSeparable: number[] | undefined = undefined;
    if (mode === 'color' || mode === 'luminosity') {
      nonSeparable = CanvasExportService.blendNonSeparable(
        [target[targetOffset], target[targetOffset + 1], target[targetOffset + 2]],
        [sourceRed, sourceGreen, sourceBlue],
        mode
      );
    }
    for (let channel = 0; channel < 3; channel += 1) {
      const destinationValue = target[targetOffset + channel];
      let sourceValue = sourceRed;
      if (channel === 1) {
        sourceValue = sourceGreen;
      } else if (channel === 2) {
        sourceValue = sourceBlue;
      }
      const blended = nonSeparable === undefined
        ? CanvasExportService.blendChannel(destinationValue, sourceValue, mode)
        : nonSeparable[channel];
      // 混合函数只作用于背景实际覆盖的部分；未覆盖背景的部分必须保留源色。
      // 这是 source-over 的覆盖公式，不是更换混合色彩空间；normal/不透明背景结果保持不变。
      const mixedSource = sourceValue * (1 - destinationAlpha) + blended * destinationAlpha;
      const premultiplied = mixedSource * sourceAlpha + destinationValue * destinationAlpha * (1 - sourceAlpha);
      target[targetOffset + channel] = CanvasExportService.clampChannel(premultiplied / outputAlpha);
    }
    target[targetOffset + 3] = CanvasExportService.clampChannel(outputAlpha * 255);
  }

  private static blendChannel(destination: number, source: number, mode: string): number {
    if (mode === 'screen') {
      return 255 - ((255 - destination) * (255 - source)) / 255;
    }
    if (mode === 'multiply') {
      return destination * source / 255;
    }
    if (mode === 'overlay') {
      return destination < 128
        ? 2 * destination * source / 255
        : 255 - 2 * (255 - destination) * (255 - source) / 255;
    }
    if (mode === 'hard-light') {
      return source < 128
        ? 2 * destination * source / 255
        : 255 - 2 * (255 - destination) * (255 - source) / 255;
    }
    if (mode === 'soft-light') {
      const d = destination / 255;
      const s = source / 255;
      if (s <= 0.5) {
        return 255 * (d - (1 - 2 * s) * d * (1 - d));
      }
      const curve = d <= 0.25 ? ((16 * d - 12) * d + 4) * d : Math.sqrt(d);
      return 255 * (d + (2 * s - 1) * (curve - d));
    }
    return source;
  }

  private static blendNonSeparable(destination: number[], source: number[], mode: string): number[] {
    if (mode === 'color') {
      return CanvasExportService.setLum(source, CanvasExportService.lum(destination));
    }
    return CanvasExportService.setLum(destination, CanvasExportService.lum(source));
  }

  private static lum(color: number[]): number {
    return color[0] * 0.3 + color[1] * 0.59 + color[2] * 0.11;
  }

  private static setLum(color: number[], targetLum: number): number[] {
    const difference = targetLum - CanvasExportService.lum(color);
    return CanvasExportService.clipColor([
      color[0] + difference,
      color[1] + difference,
      color[2] + difference
    ]);
  }

  private static clipColor(color: number[]): number[] {
    const lum = CanvasExportService.lum(color);
    const minimum = Math.min(color[0], color[1], color[2]);
    const maximum = Math.max(color[0], color[1], color[2]);
    const result = color.slice();
    if (minimum < 0 && lum !== minimum) {
      for (let index = 0; index < 3; index += 1) {
        result[index] = lum + ((result[index] - lum) * lum) / (lum - minimum);
      }
    }
    if (maximum > 255 && maximum !== lum) {
      for (let index = 0; index < 3; index += 1) {
        result[index] = lum + ((result[index] - lum) * (255 - lum)) / (maximum - lum);
      }
    }
    for (let index = 0; index < 3; index += 1) {
      result[index] = Math.max(0, Math.min(255, result[index]));
    }
    return result;
  }

  private static async applyToneAdjustments(
    pixels: Uint8Array,
    width: number,
    height: number,
    layer: EditorLayer,
    isCancelled: () => boolean = (): boolean => false,
    spatialScale: number = photographicSpatialScale(width, height)
  ): Promise<void> {
    await AdjustmentPipelineService.applyToPixels(
      pixels,
      width,
      height,
      layer,
      (): void => CanvasExportService.assertNotCancelled(isCancelled), true, { spatialScale }
    );
    CanvasExportService.assertNotCancelled(isCancelled);
  }

  private static async initializeCanvas(
    pixels: Uint8Array,
    width: number,
    height: number,
    rgba: number[],
    isCancelled: () => boolean = (): boolean => false
  ): Promise<void> {
    for (let y = 0; y < height; y += 1) {
      for (let x = 0; x < width; x += 1) {
        const offset = (y * width + x) * 4;
        pixels[offset] = rgba[0];
        pixels[offset + 1] = rgba[1];
        pixels[offset + 2] = rgba[2];
        pixels[offset + 3] = rgba[3];
      }
      if ((y + 1) % ROWS_PER_YIELD === 0) {
        await CanvasExportService.yieldToUi();
        CanvasExportService.assertNotCancelled(isCancelled);
      }
    }
  }

  private static async fillColor(
    pixels: Uint8Array,
    width: number,
    height: number,
    color: string,
    opacity: number,
    mask?: DecodedMask,
    maskInverted: boolean = false,
    maskDensity: number = 1,
    isCancelled: () => boolean = (): boolean => false
  ): Promise<void> {
    const rgba = CanvasExportService.parseColor(color);
    for (let y = 0; y < height; y += 1) {
      for (let x = 0; x < width; x += 1) {
        let maskedOpacity = opacity;
        if (mask !== undefined) {
          // 与背景 alpha / 调整图层使用同一映射，避免上层裁切和实际可见覆盖率错位。
          let maskCoverage = CanvasExportService.sampleFullCanvasMask(mask, x, y, width, height);
          maskCoverage = resolveMaskCoverage(maskCoverage, maskInverted, maskDensity);
          maskedOpacity *= maskCoverage / 255;
        }
        CanvasExportService.blendPixel(
          pixels,
          (y * width + x) * 4,
          rgba[0],
          rgba[1],
          rgba[2],
          rgba[3],
          maskedOpacity,
          'normal'
        );
      }
      if ((y + 1) % ROWS_PER_YIELD === 0) {
        await CanvasExportService.yieldToUi();
        CanvasExportService.assertNotCancelled(isCancelled);
      }
    }
  }

  private static async flattenAlpha(
    pixels: Uint8Array,
    width: number,
    height: number,
    background: number[],
    isCancelled: () => boolean = (): boolean => false
  ): Promise<void> {
    for (let y = 0; y < height; y += 1) {
      for (let x = 0; x < width; x += 1) {
        const offset = (y * width + x) * 4;
        const alpha = pixels[offset + 3] / 255;
        pixels[offset] = CanvasExportService.clampChannel(pixels[offset] * alpha + background[0] * (1 - alpha));
        pixels[offset + 1] = CanvasExportService.clampChannel(
          pixels[offset + 1] * alpha + background[1] * (1 - alpha)
        );
        pixels[offset + 2] = CanvasExportService.clampChannel(
          pixels[offset + 2] * alpha + background[2] * (1 - alpha)
        );
        pixels[offset + 3] = 255;
      }
      if ((y + 1) % ROWS_PER_YIELD === 0) {
        await CanvasExportService.yieldToUi();
        CanvasExportService.assertNotCancelled(isCancelled);
      }
    }
  }

  /**
   * 三行滑动窗口反差锐化：不复制整张 RGBA 画布，峰值只增加 width × 12 字节。
   * 先完成缩放与透明背景处理，再锐化，确保控件描述的确是“输出锐化”。
   */
  private static async applyOutputSharpening(
    pixels: Uint8Array,
    width: number,
    height: number,
    amountPercent: number,
    onProgress?: CanvasExportProgressHandler,
    isCancelled: () => boolean = (): boolean => false
  ): Promise<void> {
    if (amountPercent <= 0 || width <= 0 || height <= 0) {
      return;
    }
    CanvasExportService.assertNotCancelled(isCancelled);
    const amount = Math.max(0, Math.min(100, amountPercent)) / 100 * 1.5;
    let previous = CanvasExportService.copyPixelRow(pixels, width, 0);
    let current = CanvasExportService.copyPixelRow(pixels, width, 0);
    let next = CanvasExportService.copyPixelRow(pixels, width, Math.min(1, height - 1));
    for (let y = 0; y < height; y += 1) {
      for (let x = 0; x < width; x += 1) {
        const left = Math.max(0, x - 1);
        const right = Math.min(width - 1, x + 1);
        const outputOffset = (y * width + x) * 4;
        // 透明隐藏 RGB 不代表可见图像，不能参与邻域或被输出锐化改写。
        if (current[x * 4 + 3] === 0) continue;
        const alphaWeight = previous[left * 4 + 3] + 2 * previous[x * 4 + 3] + previous[right * 4 + 3] +
          2 * current[left * 4 + 3] + 4 * current[x * 4 + 3] + 2 * current[right * 4 + 3] +
          next[left * 4 + 3] + 2 * next[x * 4 + 3] + next[right * 4 + 3];
        for (let channel = 0; channel < 3; channel += 1) {
          const center = current[x * 4 + channel];
          // 正权重按覆盖率归一化；全不透明时严格退化为原有 1/2/1 高斯核，不换旧输出外观。
          const blur = (
            previous[left * 4 + channel] * previous[left * 4 + 3] +
            2 * previous[x * 4 + channel] * previous[x * 4 + 3] +
            previous[right * 4 + channel] * previous[right * 4 + 3] +
            2 * current[left * 4 + channel] * current[left * 4 + 3] +
            4 * center * current[x * 4 + 3] + 2 * current[right * 4 + channel] * current[right * 4 + 3] +
            next[left * 4 + channel] * next[left * 4 + 3] + 2 * next[x * 4 + channel] * next[x * 4 + 3] +
            next[right * 4 + channel] * next[right * 4 + 3]
          ) / alphaWeight;
          pixels[outputOffset + channel] = CanvasExportService.clampChannel(center + (center - blur) * amount);
        }
        pixels[outputOffset + 3] = current[x * 4 + 3];
      }
      previous = current;
      current = next;
      next = CanvasExportService.copyPixelRow(pixels, width, Math.min(height - 1, y + 2));
      if ((y + 1) % ROWS_PER_YIELD === 0 || y + 1 === height) {
        CanvasExportService.emitProgress(onProgress, {
          stage: '合成',
          completed: y + 1,
          total: height,
          message: `正在应用输出锐化：${y + 1} / ${height} 行`
        });
        await CanvasExportService.yieldToUi();
        CanvasExportService.assertNotCancelled(isCancelled);
      }
    }
  }

  private static copyPixelRow(pixels: Uint8Array, width: number, row: number): Uint8Array {
    const start = row * width * 4;
    const result = new Uint8Array(width * 4);
    result.set(pixels.subarray(start, start + width * 4));
    return result;
  }

  private static normalizeSettings(
    settings: CanvasExportSettings | undefined,
    documentDimensions: ExportDimensions
  ): NormalizedExportSettings {
    const value = settings === undefined ? DEFAULT_SETTINGS : settings;
    let format: CanvasExportFormat = 'JPEG';
    if (value.format === 'PNG') {
      format = 'PNG';
    } else if (value.format === 'TIFF') {
      format = 'TIFF';
    }
    const quality = format === 'JPEG' ? Math.round(Math.max(1, Math.min(100, value.quality))) : 100;
    let width = value.width === undefined ? 0 : Math.round(value.width);
    let height = value.height === undefined ? 0 : Math.round(value.height);
    if (width <= 0 && height <= 0) {
      width = documentDimensions.width;
      height = documentDimensions.height;
    } else if (width > 0 && height <= 0) {
      height = Math.max(1, Math.round(width * documentDimensions.height / documentDimensions.width));
    } else if (height > 0 && width <= 0) {
      width = Math.max(1, Math.round(height * documentDimensions.width / documentDimensions.height));
    }
    if (width <= 0 || height <= 0) {
      throw new CanvasExportError('INVALID_EXPORT_SIZE', '导出宽度和高度必须大于 0');
    }
    const colorProfile = normalizeOutputColorProfile(value.colorProfile === undefined
      ? DEFAULT_OUTPUT_COLOR_PROFILE : value.colorProfile);
    if (colorProfile === undefined) {
      throw new CanvasExportError('UNSUPPORTED_COLOR_PROFILE', '所选输出色彩空间不受支持');
    }
    if (!supportsOutputColorProfile(format, colorProfile)) {
      throw new CanvasExportError(
        'UNSUPPORTED_COLOR_PROFILE',
        outputColorProfileFailure(format, colorProfile)
      );
    }
    if (colorProfile !== 'sRGB' && width * height > MAX_WIDE_GAMUT_EXPORT_PIXEL_COUNT) {
      throw new CanvasExportError(
        'UNSUPPORTED_COLOR_PROFILE',
        `${colorProfile} 输出需要整图 PixelMap 色彩转换；当前 Pad 安全上限为 2400 万像素。` +
        '请降低输出尺寸或改用 sRGB。'
      );
    }
    if (value.outputSharpening !== undefined &&
      (!Number.isFinite(value.outputSharpening) || value.outputSharpening < 0 || value.outputSharpening > 100)) {
      throw new CanvasExportError('INVALID_OUTPUT_SHARPENING', '输出锐化必须在 0 到 100 之间');
    }
    return {
      format,
      quality,
      width,
      height,
      transparentBackground: format !== 'JPEG' && value.transparentBackground !== false,
      backgroundColor: value.backgroundColor === undefined ? DEFAULT_BACKGROUND : value.backgroundColor,
      metadataPolicy: value.metadataPolicy === '移除全部信息' ? '移除全部信息' : '保留基础信息',
      colorProfile,
      outputSharpening: Math.round(value.outputSharpening === undefined ? 0 : value.outputSharpening)
    };
  }

  private static async resolveDocumentDimensions(
    session: EditorSession,
    imageLayers: EditorLayer[]
  ): Promise<ExportDimensions> {
    if (session.document.width > 0 && session.document.height > 0) {
      return { width: Math.round(session.document.width), height: Math.round(session.document.height) };
    }
    if (imageLayers.length > 0) {
      const handle = CanvasExportService.openSource(imageLayers[0].assetUri);
      try {
        const descriptor = await CanvasExportService.readSourceDescriptor(handle.source);
        return { width: descriptor.orientedWidth, height: descriptor.orientedHeight };
      } finally {
        await CanvasExportService.closeSource(handle);
      }
    }
    throw new CanvasExportError('INVALID_DOCUMENT_SIZE', '项目没有可用的文档尺寸');
  }

  private static async canUseDirectSourcePath(
    imageLayers: EditorLayer[],
    visibleLayers: EditorLayer[],
    documentDimensions: ExportDimensions,
    settings: NormalizedExportSettings
  ): Promise<boolean> {
    if (settings.format === 'TIFF') {
      return false;
    }
    if (settings.outputSharpening > 0) {
      return false;
    }
    if (imageLayers.length !== 1 || visibleLayers.length !== 1) {
      return false;
    }
    const layer = imageLayers[0];
    if (!CanvasExportService.isUneditedLayer(layer) || settings.width !== documentDimensions.width ||
      settings.height !== documentDimensions.height) {
      return false;
    }
    const handle = CanvasExportService.openSource(layer.assetUri);
    try {
      const descriptor = await CanvasExportService.readSourceDescriptor(handle.source);
      // 非 1 方向需要先烘焙方向再编码，否则在移除隐私元数据时会造成显示方向变化。
      return descriptor.orientation === 1 && descriptor.orientedWidth === settings.width &&
        descriptor.orientedHeight === settings.height;
    } finally {
      await CanvasExportService.closeSource(handle);
    }
  }

  private static isUneditedLayer(layer: EditorLayer): boolean {
    return layer.type !== 'RAW' && layer.x === 0 && layer.y === 0 && layer.width === LOGICAL_WIDTH &&
      layer.height === LOGICAL_HEIGHT && Math.abs(layer.scaleX - 1) < 0.0001 &&
      Math.abs(layer.scaleY - 1) < 0.0001 && Math.abs(layer.rotation) < 0.0001 &&
      Math.abs(layer.opacity - 1) < 0.0001 && layer.blendMode === 'normal' &&
      layer.clipToBelow !== true &&
      AdjustmentPipelineService.isNeutral(layer) &&
      GeometryPipelineService.isNeutral(layer.geometry) &&
      !CanvasExportService.isLayerMaskEnabled(layer) &&
      Math.abs(layer.glow === undefined ? 0 : layer.glow) < 0.0001 &&
      Math.abs(layer.highlightBloom === undefined ? 0 : layer.highlightBloom) < 0.0001 &&
      Math.abs(layer.gradientSmoothing === undefined ? 0 : layer.gradientSmoothing) < 0.0001 &&
      Math.abs(layer.cropPercent === undefined ? 0 : layer.cropPercent) < 0.0001;
  }

  private static async preloadEnabledMasks(layers: EditorLayer[]): Promise<Map<string, DecodedMask>> {
    const cache = new Map<string, DecodedMask>();
    for (let index = 0; index < layers.length; index += 1) {
      const layer = layers[index];
      if (!CanvasExportService.isLayerMaskEnabled(layer)) {
        continue;
      }
      const maskUri = layer.maskUri === undefined ? '' : layer.maskUri.trim();
      if (maskUri === '') {
        throw new CanvasExportError(
          'MASK_DECODE_FAILED', `图层“${layer.name}”启用了蒙版，但项目中没有蒙版像素引用`
        );
      }
      let decoded = cache.get(maskUri);
      if (decoded === undefined) {
        try {
          const loaded = await RasterMaskService.load(maskUri);
          decoded = {
            coverage: loaded.coverage,
            width: loaded.descriptor.width,
            height: loaded.descriptor.height
          };
          cache.set(maskUri, decoded);
        } catch (error) {
          const message = (error as Error).message;
          throw new CanvasExportError(
            'MASK_DECODE_FAILED',
            `无法读取图层“${layer.name}”的局部蒙版${message === '' ? '' : `：${message}`}`
          );
        }
      }
      if ((layer.maskWidth !== undefined && layer.maskWidth !== decoded.width) ||
        (layer.maskHeight !== undefined && layer.maskHeight !== decoded.height)) {
        throw new CanvasExportError(
          'MASK_DECODE_FAILED',
          `图层“${layer.name}”保存的蒙版尺寸与实际 PNG 不一致，请重新挂接蒙版`
        );
      }
    }
    return cache;
  }

  private static isLayerMaskEnabled(layer: EditorLayer): boolean {
    if (layer.maskEnabled === true) {
      return true;
    }
    return layer.maskEnabled === undefined && layer.maskUri !== undefined && layer.maskUri.trim() !== '';
  }

  private static maskForLayer(layer: EditorLayer, cache: Map<string, DecodedMask>): DecodedMask | undefined {
    if (!CanvasExportService.isLayerMaskEnabled(layer)) {
      return undefined;
    }
    const maskUri = layer.maskUri === undefined ? '' : layer.maskUri.trim();
    const mask = cache.get(maskUri);
    if (mask === undefined) {
      throw new CanvasExportError('MASK_DECODE_FAILED', `图层“${layer.name}”的局部蒙版尚未完成验证`);
    }
    return mask;
  }

  private static async readSourceDescriptor(source: image.ImageSource): Promise<SourceDescriptor> {
    const info = await source.getImageInfo(0) as ImageInfoValue;
    const orientationText = await CanvasExportService.readOrientation(source);
    const orientation = CanvasExportService.parseOrientation(orientationText);
    const swapsAxes = orientation >= 5 && orientation <= 8;
    return {
      rawWidth: Math.max(1, info.size.width),
      rawHeight: Math.max(1, info.size.height),
      orientedWidth: swapsAxes ? Math.max(1, info.size.height) : Math.max(1, info.size.width),
      orientedHeight: swapsAxes ? Math.max(1, info.size.width) : Math.max(1, info.size.height),
      orientation
    };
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

  private static async readBasicMetadata(uri: string): Promise<MetadataValue[]> {
    const handle = CanvasExportService.openSource(uri);
    const values: MetadataValue[] = [];
    try {
      for (let index = 0; index < BASIC_EXIF_KEYS.length; index += 1) {
        const key = BASIC_EXIF_KEYS[index];
        try {
          const value = await handle.source.getImageProperty(key);
          if (value.trim() !== '' && value.toLowerCase().indexOf('unknown value') < 0) {
            values.push({ key, value });
          }
        } catch (_error) {
        }
      }
      return values;
    } finally {
      await CanvasExportService.closeSource(handle);
    }
  }

  private static async writeMetadata(
    destinationFd: number,
    values: MetadataValue[],
    normalizeOrientation: boolean,
    policy: CanvasExportMetadataPolicy,
    onProgress?: CanvasExportProgressHandler
  ): Promise<MetadataWriteResult> {
    if (policy === '移除全部信息') {
      return { itemCount: 0, warning: '' };
    }
    CanvasExportService.emitProgress(onProgress, {
      stage: '写入信息',
      completed: 0,
      total: values.length + 2,
      message: '正在写入基础拍摄信息'
    });
    const destinationSource = image.createImageSource(destinationFd);
    if (destinationSource === undefined) {
      return { itemCount: 0, warning: '成片已写入，但当前格式不支持追加拍摄信息' };
    }
    let itemCount = 0;
    let failedCount = 0;
    try {
      for (let index = 0; index < values.length; index += 1) {
        try {
          await destinationSource.modifyImageProperty(values[index].key, values[index].value);
          itemCount += 1;
        } catch (_error) {
          failedCount += 1;
        }
      }
      if (normalizeOrientation) {
        try {
          await destinationSource.modifyImageProperty(image.PropertyKey.ORIENTATION, '1');
          itemCount += 1;
        } catch (_error) {
          failedCount += 1;
        }
      }
      try {
        await destinationSource.modifyImageProperty(image.PropertyKey.SOFTWARE, 'Lumen');
        itemCount += 1;
      } catch (_error) {
        failedCount += 1;
      }
    } finally {
      try {
        await destinationSource.release();
      } catch (_error) {
      }
    }
    try {
      fileIo.fsyncSync(destinationFd);
    } catch (_error) {
      failedCount += 1;
    }
    return {
      itemCount,
      warning: failedCount === 0 ? '' : `成片已写入，但有 ${failedCount} 项拍摄信息无法写入当前格式`
    };
  }

  private static toTiffMetadata(values: MetadataValue[]): Tiff16Metadata {
    return {
      make: CanvasExportService.findMetadataValue(values, image.PropertyKey.MAKE),
      model: CanvasExportService.findMetadataValue(values, image.PropertyKey.MODEL),
      dateTime: CanvasExportService.findMetadataValue(values, image.PropertyKey.DATE_TIME_ORIGINAL),
      exposureTime: CanvasExportService.findMetadataValue(values, image.PropertyKey.EXPOSURE_TIME),
      fNumber: CanvasExportService.findMetadataValue(values, image.PropertyKey.F_NUMBER),
      iso: CanvasExportService.findMetadataValue(values, image.PropertyKey.ISO_SPEED_RATINGS),
      focalLength: CanvasExportService.findMetadataValue(values, image.PropertyKey.FOCAL_LENGTH),
      lensModel: CanvasExportService.findMetadataValue(values, image.PropertyKey.LENS_MODEL),
      artist: CanvasExportService.findMetadataValue(values, image.PropertyKey.ARTIST),
      copyright: CanvasExportService.findMetadataValue(values, image.PropertyKey.COPYRIGHT)
    };
  }

  private static findMetadataValue(values: MetadataValue[], key: image.PropertyKey): string | undefined {
    for (let index = 0; index < values.length; index += 1) {
      if (values[index].key === key) {
        return values[index].value;
      }
    }
    return undefined;
  }

  private static fitRect(containerWidth: number, containerHeight: number, aspectRatio: number): LogicalRect {
    const safeAspect = Math.max(0.0001, aspectRatio);
    const containerAspect = containerWidth / containerHeight;
    if (safeAspect >= containerAspect) {
      const height = containerWidth / safeAspect;
      return { x: 0, y: (containerHeight - height) / 2, width: containerWidth, height };
    }
    const width = containerHeight * safeAspect;
    return { x: (containerWidth - width) / 2, y: 0, width, height: containerHeight };
  }

  private static hasVisibleBackground(layers: EditorLayer[]): boolean {
    for (let index = 0; index < layers.length; index += 1) {
      if (layers[index].type === '背景' && layers[index].opacity > 0) {
        return true;
      }
    }
    return false;
  }

  private static parseColor(color: string): number[] {
    const value = color.startsWith('#') ? color.substring(1) : color;
    if (value.length === 8) {
      return [
        CanvasExportService.parseHex(value.substring(2, 4), 255),
        CanvasExportService.parseHex(value.substring(4, 6), 255),
        CanvasExportService.parseHex(value.substring(6, 8), 255),
        CanvasExportService.parseHex(value.substring(0, 2), 255)
      ];
    }
    if (value.length === 6) {
      return [
        CanvasExportService.parseHex(value.substring(0, 2), 255),
        CanvasExportService.parseHex(value.substring(2, 4), 255),
        CanvasExportService.parseHex(value.substring(4, 6), 255),
        255
      ];
    }
    return [255, 255, 255, 255];
  }

  private static parseHex(value: string, fallback: number): number {
    const parsed = Number.parseInt(value, 16);
    return Number.isNaN(parsed) ? fallback : parsed;
  }

  private static clampChannel(value: number): number {
    return Math.round(Math.max(0, Math.min(255, value)));
  }

  private static mimeType(format: CanvasExportFormat): string {
    if (format === 'PNG') {
      return 'image/png';
    }
    return format === 'TIFF' ? 'image/tiff' : 'image/jpeg';
  }

  private static validateDestination(destinationUri: string): void {
    if (destinationUri.trim() === '') {
      throw new CanvasExportError('INVALID_DESTINATION', '没有选择保存位置');
    }
  }

  private static assertDestinationIsNotSource(layers: EditorLayer[], destinationUri: string): void {
    for (let index = 0; index < layers.length; index += 1) {
      if (layers[index].assetUri === destinationUri) {
        throw new CanvasExportError('SOURCE_EQUALS_DESTINATION', '导出位置不能覆盖项目中的原始素材');
      }
      if (layers[index].maskUri !== undefined && layers[index].maskUri === destinationUri) {
        throw new CanvasExportError('SOURCE_EQUALS_DESTINATION', '导出位置不能覆盖项目中的局部蒙版像素');
      }
      if (layers[index].maskGradientEdit?.baseMaskUri === destinationUri) {
        throw new CanvasExportError('SOURCE_EQUALS_DESTINATION', '导出位置不能覆盖可编辑渐变的原始蒙版基线');
      }
      if (layers[index].lut !== undefined && layers[index].lut?.lutUri === destinationUri) {
        throw new CanvasExportError('SOURCE_EQUALS_DESTINATION', '导出位置不能覆盖项目中的 LUT 文档');
      }
    }
  }

  private static openDestination(destinationUri: string): fileIo.File {
    try {
      return fileIo.openSync(
        destinationUri,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
    } catch (error) {
      const message = (error as Error).message;
      throw new CanvasExportError('WRITE_FAILED', message === '' ? '无法打开所选保存位置' : message);
    }
  }

  private static openSource(uri: string): ImageSourceHandle {
    let file: fileIo.File | undefined = undefined;
    try {
      file = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      const source = image.createImageSource(file.fd);
      if (source !== undefined) {
        return { source, file };
      }
    } catch (_error) {
    }
    // 解码器构造本身也可能抛错；URI 回退前必须关闭已打开的文件描述符。
    if (file !== undefined) try { fileIo.closeSync(file); } catch (_error) {}
    const source = image.createImageSource(uri);
    if (source === undefined) {
      throw new CanvasExportError('DECODE_FAILED', '无法打开当前素材');
    }
    return { source };
  }

  private static async closeSource(handle: ImageSourceHandle): Promise<void> {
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

  private static async readOutputSize(destinationUri: string): Promise<number> {
    try {
      const stat = await fileIo.stat(destinationUri);
      return stat.size;
    } catch (_error) {
      return 0;
    }
  }

  private static emitProgress(
    onProgress: CanvasExportProgressHandler | undefined,
    progress: CanvasExportProgress
  ): void {
    if (onProgress === undefined) return;
    onProgress(progress);
  }

  private static assertNotCancelled(isCancelled: () => boolean): void {
    if (isCancelled()) throw new Error('已取消导出');
  }

  private static async yieldToUi(): Promise<void> {
    return new Promise<void>((resolve: () => void) => { setTimeout(resolve, 1); });
  }
}
