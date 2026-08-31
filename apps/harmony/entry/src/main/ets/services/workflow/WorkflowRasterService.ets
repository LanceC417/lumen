import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { WorkflowAsset, WorkflowExecutionEnvelope } from '../../models/LandscapeWorkflow';
import { WorkflowJobService } from './WorkflowJobService';
import {
  EngineCheckpointState,
  WorkflowExecutionError,
  WorkflowExecutionRuntimeService,
  WorkflowRawRasterStore as RawRasterStore
} from './WorkflowExecutionRuntimeService';
import { AlignmentEstimate } from './MultiScaleAlignmentMath';
import {
  estimateDenseProjectiveFlow,
  mapDenseFlowPoint,
  scaleDenseFlowField,
  DenseFlowField
} from './DenseFlowAlignmentMath';
import {
  shrinkAdvancedAlignmentCropBounds,
  shrinkCropForMaximum,
  shrinkCropForMinimum
} from './AdvancedAlignmentCropMath';
import {
  projectiveFromSimilarity,
  scaleProjectiveTransform,
  ProjectiveTransform
} from './ProjectiveAlignmentMath';
import {
  WorkflowTaskPoolError,
  WorkflowTaskPoolService
} from './WorkflowTaskPoolService';
import {
  estimateStripedDecodePeakBytes,
  planWorkflowStripe,
  WORKFLOW_MAX_SOURCE_PIXELS,
  WORKFLOW_MEMORY_BUDGET_BYTES
} from './WorkflowStripeMath';
import { WorkflowStripedPngEncoder } from './WorkflowStripedPngEncoder';
import {
  ImageColorProfileService,
  WORKFLOW_WIDE_GAMUT_MAX_PIXELS
} from '../render/ImageColorProfileService';

const MAX_WORKING_BYTES: number = WORKFLOW_MEMORY_BUDGET_BYTES;
const MAX_SINGLE_IMAGE_PIXELS: number = WORKFLOW_MAX_SOURCE_PIXELS;
const ALIGNMENT_LONG_EDGE_LARGE_SET: number = 320;
const ALIGNMENT_LONG_EDGE_MEDIUM_SET: number = 512;
const ALIGNMENT_LONG_EDGE_SMALL_SET: number = 768;
const ALIGNMENT_LONG_EDGE_VERY_LARGE_SET: number = 192;
const PANORAMA_THUMBNAIL_HEIGHT_SMALL_SET: number = 192;
const PANORAMA_THUMBNAIL_HEIGHT_MEDIUM_SET: number = 128;
const PANORAMA_THUMBNAIL_HEIGHT_LARGE_SET: number = 96;

export interface RasterSize { width: number; height: number; }
export interface RasterDescriptor {
  asset: WorkflowAsset;
  rawWidth: number;
  rawHeight: number;
  width: number;
  height: number;
  orientation: number;
}
export interface RasterFrame {
  assetId: string;
  displayName: string;
  pixels: Uint8Array;
  width: number;
  height: number;
}
export interface LumaThumbnail {
  pixels: Float32Array;
  width: number;
  height: number;
  /** sRGB 编码域均值，仅供显示和旧任务兼容。 */
  mean: number;
  /** 场景线性光域均值；HDR 曝光标定必须使用该字段。 */
  linearMean: number;
}
export interface PreparedRaster { descriptors: RasterDescriptor[]; thumbnails: LumaThumbnail[]; }
export interface TranslationOffset {
  x: number;
  y: number;
  rotationRadians: number;
  scale: number;
  score: number;
  confidence: number;
  overlapRatio: number;
  peakMargin: number;
  /** 纹理充分时使用的完整单应 + 局部残差场；缺失时严格回退相似变换。 */
  denseFlow?: DenseFlowField;
  projective?: ProjectiveTransform;
}
export interface AlignmentAffine { a: number; b: number; c: number; d: number; tx: number; ty: number; }
interface AlignmentCropBounds { left: number; top: number; right: number; bottom: number; }
export interface CropRect { x: number; y: number; width: number; height: number; }
interface SourceHandle { source: image.ImageSource; file: fileIo.File; }
interface ImageInfoSize { width: number; height: number; }
interface ImageInfoValue { size: ImageInfoSize; }

/**
 * 工作流共享的 Raster 基础设施。
 *
 * 该服务统一负责图像方向、解码、配准、公共裁切、条带缓存、PNG 写出和内存预算。
 * 各专项执行器只描述算法流程，不再各自携带一套 I/O 与像素采样实现。
 */
export class WorkflowRasterService {
  static alignmentLongEdge(assetCount: number): number {
    if (assetCount <= 16) {
      return ALIGNMENT_LONG_EDGE_SMALL_SET;
    }
    if (assetCount <= 64) {
      return ALIGNMENT_LONG_EDGE_MEDIUM_SET;
    }
    if (assetCount <= 160) {
      return ALIGNMENT_LONG_EDGE_LARGE_SET;
    }
    // 500 帧延时的缩略图若仍保留 512 px，会在开始解码第一张全分辨率帧前耗尽 Pad 内存。
    return ALIGNMENT_LONG_EDGE_VERY_LARGE_SET;
  }

  static thumbnailBytes(prepared: PreparedRaster): number {
    let bytes = 0;
    for (let index = 0; index < prepared.thumbnails.length; index += 1) {
      bytes += prepared.thumbnails[index].pixels.byteLength;
    }
    return bytes;
  }

  static panoramaThumbnailHeight(assetCount: number): number {
    if (assetCount <= 16) {
      return PANORAMA_THUMBNAIL_HEIGHT_SMALL_SET;
    }
    if (assetCount <= 48) {
      return PANORAMA_THUMBNAIL_HEIGHT_MEDIUM_SET;
    }
    return PANORAMA_THUMBNAIL_HEIGHT_LARGE_SET;
  }

  static referenceIndex(envelope: WorkflowExecutionEnvelope, prepared: PreparedRaster): number {
    const taskReferenceId = envelope.task.referenceAssetId;
    const planReferenceId = envelope.task.executionPlan.referenceAssetId;
    if (taskReferenceId === '' || planReferenceId === '' || taskReferenceId !== planReferenceId) {
      throw new WorkflowExecutionError(
        'EXECUTION_PLAN_REFERENCE_STALE',
        '任务参考帧与持久化执行配方不一致；未使用临时首帧替代，请重新保存素材选择后重算',
        true
      );
    }
    for (let index = 0; index < prepared.descriptors.length; index += 1) {
      if (prepared.descriptors[index].asset.assetId === planReferenceId) {
        return index;
      }
    }
    throw new WorkflowExecutionError(
      'REFERENCE_ASSET_MISSING',
      '持久化参考帧不在本次执行素材中；未使用首帧替代，请重新选择参考帧后重算',
      true
    );
  }

  static async prepareCommonRaster(context: common.Context, envelope: WorkflowExecutionEnvelope,
    state: EngineCheckpointState): Promise<PreparedRaster> {
    const descriptors: RasterDescriptor[] = [];
    const thumbnails: LumaThumbnail[] = [];
    const alignmentLongEdge = WorkflowRasterService.alignmentLongEdge(envelope.assetSet.assets.length);
    for (let index = 0; index < envelope.assetSet.assets.length; index += 1) {
      await WorkflowExecutionRuntimeService.cooperate(context, envelope.job.jobId, state.outputDirectory);
      const descriptor = await WorkflowRasterService.inspectRaster(envelope.assetSet.assets[index]);
      if (descriptor.width <= 0 || descriptor.height <= 0) {
        throw new WorkflowExecutionError(
          'DECODE_DIMENSIONS_INVALID', `${descriptor.asset.displayName} 没有可用的像素尺寸`, true
        );
      }
      if (index > 0 && (descriptor.width !== descriptors[0].width || descriptor.height !== descriptors[0].height)) {
        throw new WorkflowExecutionError(
          'DIMENSIONS_MISMATCH',
          `${descriptor.asset.displayName} 的尺寸为 ${descriptor.width} × ${descriptor.height}，` +
          `与首张 ${descriptors[0].width} × ${descriptors[0].height} 不一致`,
          true
        );
      }
      WorkflowRasterService.assertPixelCount(
        descriptor.width, descriptor.height, MAX_SINGLE_IMAGE_PIXELS, descriptor.asset.displayName
      );
      const thumbSize = WorkflowRasterService.fitLongEdge(
        descriptor.width, descriptor.height, alignmentLongEdge
      );
      const thumbFrame = await WorkflowRasterService.decodeRaster(descriptor, thumbSize.width, thumbSize.height);
      descriptors.push(descriptor);
      thumbnails.push(WorkflowRasterService.toLumaThumbnail(thumbFrame));
      await WorkflowExecutionRuntimeService.report(
        context, envelope, 'decode', index + 1, envelope.assetSet.assets.length,
        `已解码校验 ${index + 1} / ${envelope.assetSet.assets.length} 张素材`,
        WorkflowRasterService.firstAssetIds(envelope, index + 1), [], state
      );
    }
    return { descriptors, thumbnails };
  }

  static async preparePanoramaRaster(context: common.Context, envelope: WorkflowExecutionEnvelope,
    state: EngineCheckpointState): Promise<PreparedRaster> {
    const descriptors: RasterDescriptor[] = [];
    const thumbnails: LumaThumbnail[] = [];
    let baseAspect = 0;
    const thumbHeight = WorkflowRasterService.panoramaThumbnailHeight(envelope.assetSet.assets.length);
    for (let index = 0; index < envelope.assetSet.assets.length; index += 1) {
      await WorkflowExecutionRuntimeService.cooperate(context, envelope.job.jobId, state.outputDirectory);
      const descriptor = await WorkflowRasterService.inspectRaster(envelope.assetSet.assets[index]);
      const aspect = descriptor.width / descriptor.height;
      if (index === 0) {
        baseAspect = aspect;
      } else if (Math.abs(aspect - baseAspect) / Math.max(0.01, baseAspect) > 0.2) {
        throw new WorkflowExecutionError(
          'PANORAMA_ASPECT_MISMATCH',
          `${descriptor.asset.displayName} 的画幅比例与首张差异超过 20%，无法进行稳定的横向拼接`,
          true
        );
      }
      const thumbWidth = Math.max(24, Math.round(thumbHeight * aspect));
      const thumbFrame = await WorkflowRasterService.decodeRaster(descriptor, thumbWidth, thumbHeight);
      descriptors.push(descriptor);
      thumbnails.push(WorkflowRasterService.toLumaThumbnail(thumbFrame));
      await WorkflowExecutionRuntimeService.report(
        context, envelope, 'decode', index + 1, envelope.assetSet.assets.length,
        `已解码校验 ${index + 1} / ${envelope.assetSet.assets.length} 张全景素材`,
        WorkflowRasterService.firstAssetIds(envelope, index + 1), [], state
      );
    }
    return { descriptors, thumbnails };
  }

  static async prepareTranslations(context: common.Context, envelope: WorkflowExecutionEnvelope,
    prepared: PreparedRaster, state: EngineCheckpointState, phase: string,
    strictValidation: boolean = true): Promise<TranslationOffset[]> {
    const referenceIndex = WorkflowRasterService.referenceIndex(envelope, prepared);
    if (envelope.task.parameters.alignImages) {
      return WorkflowRasterService.estimateAllTranslations(
        context, envelope, prepared, referenceIndex, phase, state, strictValidation
      );
    }
    const offsets = WorkflowRasterService.zeroOffsets(prepared.descriptors.length);
    for (let index = 0; index < offsets.length; index += 1) {
      await WorkflowExecutionRuntimeService.cooperate(context, envelope.job.jobId, state.outputDirectory);
      await WorkflowExecutionRuntimeService.report(
        context, envelope, phase, index + 1, offsets.length,
        `已确认 ${index + 1} / ${offsets.length} 张画面不执行自动对齐`,
        WorkflowRasterService.firstAssetIds(envelope, index + 1), [], state
      );
    }
    return offsets;
  }

  static async estimateAllTranslations(context: common.Context, envelope: WorkflowExecutionEnvelope,
    prepared: PreparedRaster, referenceIndex: number, phase: string,
    state: EngineCheckpointState, strictValidation: boolean = true): Promise<TranslationOffset[]> {
    const offsets = WorkflowRasterService.zeroOffsets(prepared.descriptors.length);
    const reference = prepared.thumbnails[referenceIndex];
    for (let index = 0; index < prepared.thumbnails.length; index += 1) {
      if (index !== referenceIndex) {
        await WorkflowExecutionRuntimeService.cooperate(context, envelope.job.jobId, state.outputDirectory);
        let result: AlignmentEstimate;
        const taskToken = WorkflowTaskPoolService.createCancelToken();
        try {
          result = await WorkflowTaskPoolService.estimateAlignment(
            reference,
            prepared.thumbnails[index],
            taskToken,
            (): void => {
              if (WorkflowJobService.shouldStop(context, envelope.job.jobId)) {
                WorkflowTaskPoolService.cancel(taskToken);
              }
            }
          );
        } catch (error) {
          if ((error as WorkflowTaskPoolError).code === 'WORKFLOW_TASKPOOL_CANCELLED') {
            await WorkflowExecutionRuntimeService.cooperate(context, envelope.job.jobId, state.outputDirectory);
          }
          throw error as Error;
        }
        await WorkflowExecutionRuntimeService.cooperate(context, envelope.job.jobId, state.outputDirectory);
        const scaleX = prepared.descriptors[index].width / prepared.thumbnails[index].width;
        const scaleY = prepared.descriptors[index].height / prepared.thumbnails[index].height;
        offsets[index] = {
          x: result.dx * scaleX,
          y: result.dy * scaleY,
          rotationRadians: result.rotationRadians,
          scale: result.scale,
          score: result.score,
          confidence: result.confidence,
          overlapRatio: result.overlapRatio,
          peakMargin: result.peakMargin
        };
        // 延时长序列不在 UI 线程追加网格求解；HDR、堆栈与银河等有限素材组
        // 由规则块匹配补齐透视和局部形变，再换算到完整像素坐标供条带采样。
        if (prepared.descriptors.length <= 32 && phase !== 'analyze') {
          const initial = projectiveFromSimilarity(
            reference.width, reference.height, result.dx, result.dy,
            result.rotationRadians, result.scale
          );
          const dense = estimateDenseProjectiveFlow(reference, prepared.thumbnails[index], initial);
          if (dense !== undefined && dense.confidence >= 0.24) {
            const referenceScaleX = prepared.descriptors[referenceIndex].width / reference.width;
            const referenceScaleY = prepared.descriptors[referenceIndex].height / reference.height;
            const currentScaleX = prepared.descriptors[index].width / prepared.thumbnails[index].width;
            const currentScaleY = prepared.descriptors[index].height / prepared.thumbnails[index].height;
            const projective = scaleProjectiveTransform(
              dense.projective, referenceScaleX, referenceScaleY, currentScaleX, currentScaleY
            );
            offsets[index].projective = projective;
            offsets[index].denseFlow = scaleDenseFlowField(
              dense, referenceScaleX, referenceScaleY, currentScaleX, currentScaleY, projective
            );
          }
        }
        if (strictValidation) {
          WorkflowRasterService.validateAlignmentOffset(prepared, index, offsets[index]);
        }
      }
      const offset = offsets[index];
      await WorkflowExecutionRuntimeService.report(
        context, envelope, phase, index + 1, offsets.length,
        index === referenceIndex
          ? `已使用 ${prepared.descriptors[index].asset.displayName} 作为持久化参考帧`
          : `已配准 ${index + 1} / ${offsets.length} 张：位移 ` +
            `${offset.x.toFixed(2)}, ${offset.y.toFixed(2)} px，旋转 ` +
            `${(offset.rotationRadians * 180 / Math.PI).toFixed(2)}°，尺度 ${offset.scale.toFixed(4)}，` +
            `置信 ${Math.round(offset.confidence * 100)}%，` +
            `重叠 ${Math.round(offset.overlapRatio * 100)}%`,
        WorkflowRasterService.firstAssetIds(envelope, index + 1), [], state
      );
    }
    return offsets;
  }

  static validateAlignmentOffset(prepared: PreparedRaster, index: number,
    offset: TranslationOffset): void {
    if (offset.overlapRatio < 0.68) {
      throw new WorkflowExecutionError(
        'ALIGNMENT_OVERLAP_TOO_LOW',
        `${prepared.descriptors[index].asset.displayName} 与参考帧只剩 ` +
        `${Math.round(offset.overlapRatio * 100)}% 共同画面，无法安全合成；请移除位移过大的素材或关闭自动对齐`,
        true
      );
    }
    if (offset.score < 0.08 || offset.confidence < 0.18) {
      throw new WorkflowExecutionError(
        'ALIGNMENT_LOW_CONFIDENCE',
        `${prepared.descriptors[index].asset.displayName} 与参考帧的结构配准置信度仅 ` +
        `${Math.round(offset.confidence * 100)}%（相关 ${offset.score.toFixed(2)}）；` +
        '未继续静默合成，请移除模糊/内容差异过大的素材或关闭自动对齐',
        true
      );
    }
  }

  static zeroOffsets(count: number): TranslationOffset[] {
    const offsets: TranslationOffset[] = [];
    for (let index = 0; index < count; index += 1) {
      offsets.push({
        x: 0,
        y: 0,
        rotationRadians: 0,
        scale: 1,
        score: 1,
        confidence: 1,
        overlapRatio: 1,
        peakMargin: 1
      });
    }
    return offsets;
  }

  static commonCrop(descriptors: RasterDescriptor[], offsets: TranslationOffset[]): CropRect {
    return WorkflowRasterService.commonCropForGroups(
      [descriptors], [offsets],
      'ALIGNMENT_CROP_EMPTY', '相似变换自动对齐后的共同画面区域过小，无法生成有效输出'
    );
  }

  static commonCropForGroups(descriptorGroups: RasterDescriptor[][],
    offsetGroups: TranslationOffset[][], errorCode: string, errorMessage: string): CropRect {
    if (descriptorGroups.length === 0 || descriptorGroups[0].length === 0 ||
      descriptorGroups.length !== offsetGroups.length) {
      throw new WorkflowExecutionError(errorCode, errorMessage, true);
    }
    const base = descriptorGroups[0][0];
    const bounds: AlignmentCropBounds = {
      left: 0,
      top: 0,
      right: base.width - 1,
      bottom: base.height - 1
    };
    for (let groupIndex = 0; groupIndex < descriptorGroups.length; groupIndex += 1) {
      const descriptors = descriptorGroups[groupIndex];
      const offsets = offsetGroups[groupIndex];
      if (descriptors.length !== offsets.length) {
        throw new WorkflowExecutionError(errorCode, errorMessage, true);
      }
      for (let index = 0; index < descriptors.length; index += 1) {
        WorkflowRasterService.shrinkAlignmentCropBounds(
          bounds, descriptors[index], offsets[index]
        );
      }
    }
    const x = Math.ceil(bounds.left);
    const y = Math.ceil(bounds.top);
    const endX = Math.floor(bounds.right);
    const endY = Math.floor(bounds.bottom);
    const width = endX - x + 1;
    const height = endY - y + 1;
    if (width < 32 || height < 32) {
      throw new WorkflowExecutionError(errorCode, errorMessage, true);
    }
    return { x, y, width, height };
  }

  /**
   * 相似变换后的源图合法域是参考坐标中的旋转矩形。这里直接把四条仿射半平面
   * 约束投影到 axis-aligned 裁切边界，得到其真实内接公共矩形，而不是使用会含
   * 黑角的旋转包围盒。
   */
  static shrinkAlignmentCropBounds(bounds: AlignmentCropBounds,
    descriptor: RasterDescriptor, offset: TranslationOffset): void {
    const affine = WorkflowRasterService.alignmentAffine(descriptor, offset);
    shrinkCropForMinimum(bounds, affine.a, affine.b, affine.tx, 0);
    shrinkCropForMaximum(
      bounds, affine.a, affine.b, affine.tx, descriptor.width - 1
    );
    shrinkCropForMinimum(bounds, affine.c, affine.d, affine.ty, 0);
    shrinkCropForMaximum(
      bounds, affine.c, affine.d, affine.ty, descriptor.height - 1
    );
    if (offset.denseFlow !== undefined) {
      shrinkAdvancedAlignmentCropBounds(bounds, descriptor.width, descriptor.height, offset.denseFlow);
    }
  }

  static alignmentAffine(descriptor: RasterDescriptor, offset: TranslationOffset): AlignmentAffine {
    return WorkflowRasterService.alignmentAffineForSize(descriptor.width, descriptor.height, offset);
  }

  static alignmentAffineForSize(width: number, height: number,
    offset: TranslationOffset): AlignmentAffine {
    const centerX = (width - 1) * 0.5;
    const centerY = (height - 1) * 0.5;
    const cosine = Math.cos(offset.rotationRadians) * offset.scale;
    const sine = Math.sin(offset.rotationRadians) * offset.scale;
    return {
      a: cosine,
      b: -sine,
      c: sine,
      d: cosine,
      tx: centerX + offset.x - cosine * centerX + sine * centerY,
      ty: centerY + offset.y - sine * centerX - cosine * centerY
    };
  }

  static async inspectRaster(asset: WorkflowAsset): Promise<RasterDescriptor> {
    const handle = WorkflowRasterService.openSource(asset);
    try {
      const info = await handle.source.getImageInfo(0) as ImageInfoValue;
      const orientation = WorkflowRasterService.parseOrientation(
        await WorkflowRasterService.readOrientation(handle.source)
      );
      const swapsAxes = orientation >= 5 && orientation <= 8;
      return {
        asset,
        rawWidth: Math.max(1, info.size.width),
        rawHeight: Math.max(1, info.size.height),
        width: swapsAxes ? Math.max(1, info.size.height) : Math.max(1, info.size.width),
        height: swapsAxes ? Math.max(1, info.size.width) : Math.max(1, info.size.height),
        orientation
      };
    } catch (error) {
      const message = (error as Error).message;
      throw new WorkflowExecutionError(
        'DECODE_INFO_FAILED',
        `无法读取 ${asset.displayName} 的图像信息${message === '' ? '' : `：${message}`}`,
        true
      );
    } finally {
      await WorkflowRasterService.closeSource(handle);
    }
  }

  static async decodeRaster(descriptor: RasterDescriptor,
    orientedTargetWidth: number, orientedTargetHeight: number): Promise<RasterFrame> {
    const handle = WorkflowRasterService.openSource(descriptor.asset);
    let pixelMap: image.PixelMap | undefined = undefined;
    try {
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
      await WorkflowRasterService.applyOrientation(pixelMap, descriptor.orientation);
      const info = await pixelMap.getImageInfo() as ImageInfoValue;
      const pixelCount = info.size.width * info.size.height;
      WorkflowRasterService.assertWorkingBytes(pixelCount * 4, `解码 ${descriptor.asset.displayName}`);
      const buffer = new ArrayBuffer(pixelCount * 4);
      await pixelMap.readPixelsToBuffer(buffer);
      return {
        assetId: descriptor.asset.assetId,
        displayName: descriptor.asset.displayName,
        pixels: new Uint8Array(buffer),
        width: info.size.width,
        height: info.size.height
      };
    } catch (error) {
      const message = (error as Error).message;
      throw new WorkflowExecutionError(
        descriptor.asset.isRaw ? 'RAW_DECODE_UNAVAILABLE' : 'RASTER_DECODE_FAILED',
        descriptor.asset.isRaw
          ? `${descriptor.asset.displayName} 无法由当前 ImageKit 解码；该 RAW 不会被当作普通图片跳过处理`
          : `无法解码 ${descriptor.asset.displayName}${message === '' ? '' : `：${message}`}`,
        true
      );
    } finally {
      if (pixelMap !== undefined) {
        try {
          await pixelMap.release();
        } catch (_error) {
        }
      }
      await WorkflowRasterService.closeSource(handle);
    }
  }

  static async decodePanoramaFrame(descriptor: RasterDescriptor, targetHeight: number): Promise<RasterFrame> {
    const targetWidth = Math.max(1, Math.round(descriptor.width * targetHeight / descriptor.height));
    return WorkflowRasterService.decodeRaster(descriptor, targetWidth, targetHeight);
  }

  static openSource(asset: WorkflowAsset): SourceHandle {
    if (asset.localUri === '' || !fileIo.accessSync(asset.localUri)) {
      throw new WorkflowExecutionError('INPUT_MISSING', `${asset.displayName} 的本地素材文件不存在`, true);
    }
    let opened: fileIo.File | undefined = undefined;
    try {
      opened = fileIo.openSync(asset.localUri, fileIo.OpenMode.READ_ONLY);
      const source = image.createImageSource(opened.fd);
      if (source === undefined) {
        throw new Error('系统没有返回图像解码器');
      }
      return { source, file: opened };
    } catch (error) {
      if (opened !== undefined) {
        try {
          fileIo.closeSync(opened);
        } catch (_error) {
        }
      }
      const message = (error as Error).message;
      throw new WorkflowExecutionError(
        'INPUT_OPEN_FAILED', `无法打开 ${asset.displayName}${message === '' ? '' : `：${message}`}`, true
      );
    }
  }

  static async closeSource(handle: SourceHandle): Promise<void> {
    try {
      await handle.source.release();
    } catch (_error) {
    }
    try {
      fileIo.closeSync(handle.file);
    } catch (_error) {
    }
  }

  static async readOrientation(source: image.ImageSource): Promise<string> {
    try {
      return await source.getImageProperty(image.PropertyKey.ORIENTATION);
    } catch (_error) {
      return '1';
    }
  }

  static parseOrientation(value: string): number {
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

  static async applyOrientation(pixelMap: image.PixelMap, orientation: number): Promise<void> {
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

  static toLumaThumbnail(frame: RasterFrame): LumaThumbnail {
    const pixels = new Float32Array(frame.width * frame.height);
    let sum = 0;
    let linearSum = 0;
    for (let index = 0; index < pixels.length; index += 1) {
      const sourceIndex = index * 4;
      const value = WorkflowRasterService.luma(
        frame.pixels[sourceIndex], frame.pixels[sourceIndex + 1], frame.pixels[sourceIndex + 2]
      ) / 255;
      pixels[index] = value;
      sum += value;
      linearSum += WorkflowRasterService.srgbToLinear(frame.pixels[sourceIndex] / 255) * 0.2126 +
        WorkflowRasterService.srgbToLinear(frame.pixels[sourceIndex + 1] / 255) * 0.7152 +
        WorkflowRasterService.srgbToLinear(frame.pixels[sourceIndex + 2] / 255) * 0.0722;
    }
    return {
      pixels,
      width: frame.width,
      height: frame.height,
      mean: pixels.length === 0 ? 0 : sum / pixels.length,
      linearMean: pixels.length === 0 ? 0 : linearSum / pixels.length
    };
  }

  static fitLongEdge(width: number, height: number, longEdge: number): RasterSize {
    if (width >= height) {
      return { width: longEdge, height: Math.max(1, Math.round(height * longEdge / width)) };
    }
    return { width: Math.max(1, Math.round(width * longEdge / height)), height: longEdge };
  }

  static async writePng(path: string, pixels: Uint8Array, width: number, height: number,
    requestedProfile: string): Promise<void> {
    if (pixels.byteLength !== width * height * 4) {
      throw new WorkflowExecutionError('OUTPUT_PIXEL_SIZE_INVALID', '输出像素缓冲区尺寸与画布不一致', false);
    }
    let pixelMap: image.PixelMap | undefined = undefined;
    let packer: image.ImagePacker | undefined = undefined;
    let target: fileIo.File | undefined = undefined;
    try {
      const outputProfile = ImageColorProfileService.requireProfile(requestedProfile);
      if (outputProfile !== 'sRGB' && width * height > WORKFLOW_WIDE_GAMUT_MAX_PIXELS) {
        throw new Error(
          `${outputProfile} 工作流 PNG 需要整图色彩转换；当前安全上限为 1200 万像素，` +
          `本次输出为 ${width} × ${height}。请选择 sRGB 或降低输出尺寸。`
        );
      }
      pixelMap = await image.createPixelMap(pixels.buffer, {
        size: { width, height },
        srcPixelFormat: image.PixelMapFormat.RGBA_8888,
        pixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: true,
        alphaType: image.AlphaType.UNPREMUL
      });
      await ImageColorProfileService.convertWorkingSrgbPixelMap(pixelMap, outputProfile);
      target = fileIo.openSync(path, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      packer = image.createImagePacker();
      await packer.packToFile(pixelMap, target.fd, { format: 'image/png', quality: 100 });
      fileIo.fsyncSync(target.fd);
      const stat = fileIo.statSync(target.fd);
      if (stat.size <= 0) {
        throw new Error('编码器写出了空文件');
      }
      fileIo.closeSync(target);
      target = undefined;
      await ImageColorProfileService.verifyEncodedFile(path, outputProfile);
    } catch (error) {
      if (fileIo.accessSync(path)) {
        try {
          fileIo.unlinkSync(path);
        } catch (_cleanupError) {
        }
      }
      const message = (error as Error).message;
      throw new WorkflowExecutionError(
        'OUTPUT_ENCODE_FAILED', `无法写入 PNG 输出${message === '' ? '' : `：${message}`}`, true
      );
    } finally {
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
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
        } catch (_error) {
        }
      }
    }
  }

  /**
   * 将每帧一次性解码后，按共同裁切坐标重采样到磁盘 RGBA。后续算法只读取窄条带，
   * 不再同时保留整帧、整图累计量和整图输出。
   */
  static async spoolAlignedFrames(
    context: common.Context,
    envelope: WorkflowExecutionEnvelope,
    prepared: PreparedRaster,
    offsets: TranslationOffset[],
    crop: CropRect,
    state: EngineCheckpointState,
    label: string,
    scratchPaths: string[]
  ): Promise<RawRasterStore[]> {
    WorkflowRasterService.assertStripedDecodeBudget(
      prepared.descriptors[0].width, prepared.descriptors[0].height, label
    );
    const plan = planWorkflowStripe(crop.width, crop.height, 4);
    const stores: RawRasterStore[] = [];
    for (let frameIndex = 0; frameIndex < prepared.descriptors.length; frameIndex += 1) {
      await WorkflowExecutionRuntimeService.cooperate(context, envelope.job.jobId, state.outputDirectory);
      const descriptor = prepared.descriptors[frameIndex];
      const frame = await WorkflowRasterService.decodeRaster(
        descriptor, descriptor.width, descriptor.height
      );
      const affine = WorkflowRasterService.alignmentAffine(descriptor, offsets[frameIndex]);
      const path = WorkflowExecutionRuntimeService.scratchPath(state, `${label}-aligned-${frameIndex}`, 'rgba');
      scratchPaths.push(path);
      let target: fileIo.File | undefined = undefined;
      try {
        target = fileIo.openSync(
          path, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
        );
        const sample = new Float32Array(4);
        for (let startRow = 0; startRow < crop.height; startRow += plan.rows) {
          const rowCount = Math.min(plan.rows, crop.height - startRow);
          const stripe = new Uint8Array(crop.width * rowCount * 4);
          for (let localY = 0; localY < rowCount; localY += 1) {
            const outputY = startRow + localY;
            const referenceY = outputY + crop.y;
            for (let x = 0; x < crop.width; x += 1) {
              const referenceX = x + crop.x;
              let sourceX = affine.a * referenceX + affine.b * referenceY + affine.tx;
              let sourceY = affine.c * referenceX + affine.d * referenceY + affine.ty;
              if (offsets[frameIndex].denseFlow !== undefined) {
                const mapped = mapDenseFlowPoint(
                  offsets[frameIndex].denseFlow as DenseFlowField,
                  { x: referenceX, y: referenceY }
                );
                sourceX = mapped.x;
                sourceY = mapped.y;
              }
              const targetIndex = (localY * crop.width + x) * 4;
              if (WorkflowRasterService.sampleRgbaBilinear(
                frame.pixels, frame.width, frame.height, sourceX, sourceY, sample
              )) {
                stripe[targetIndex] = WorkflowRasterService.byte(sample[0]);
                stripe[targetIndex + 1] = WorkflowRasterService.byte(sample[1]);
                stripe[targetIndex + 2] = WorkflowRasterService.byte(sample[2]);
                stripe[targetIndex + 3] = WorkflowRasterService.byte(sample[3]);
              }
            }
          }
          WorkflowExecutionRuntimeService.writeAllBytes(target.fd, stripe);
          await WorkflowExecutionRuntimeService.cooperate(context, envelope.job.jobId, state.outputDirectory);
        }
        fileIo.fsyncSync(target.fd);
        fileIo.closeSync(target);
        target = undefined;
        if (fileIo.statSync(path).size !== crop.width * crop.height * 4) {
          throw new WorkflowExecutionError('SCRATCH_WRITE_FAILED', '对齐条带写入长度不完整', true);
        }
        stores.push({ path, width: crop.width, height: crop.height });
      } finally {
        if (target !== undefined) {
          try {
            fileIo.closeSync(target);
          } catch (_error) {
          }
        }
      }
    }
    return stores;
  }

  static normalizeAlphaStripe(pixels: Uint8Array): void {
    for (let offset = 0; offset < pixels.length; offset += 4) {
      const alpha = pixels[offset + 3];
      if (alpha === 0 || alpha === 255) {
        continue;
      }
      const scale = 255 / alpha;
      pixels[offset] = WorkflowRasterService.byte(pixels[offset] * scale);
      pixels[offset + 1] = WorkflowRasterService.byte(pixels[offset + 1] * scale);
      pixels[offset + 2] = WorkflowRasterService.byte(pixels[offset + 2] * scale);
      pixels[offset + 3] = 255;
    }
  }

  static async writeStripedPng(
    context: common.Context,
    envelope: WorkflowExecutionEnvelope,
    rawPath: string,
    outputPath: string,
    width: number,
    height: number,
    state: EngineCheckpointState
  ): Promise<void> {
    try {
      await WorkflowStripedPngEncoder.encode(
        rawPath,
        outputPath,
        width,
        height,
        (): void => WorkflowExecutionRuntimeService.assertJobRunning(context, envelope.job.jobId),
        undefined
      );
      const outputProfile = ImageColorProfileService.requireProfile(envelope.task.parameters.outputColorProfile);
      await ImageColorProfileService.convertWorkflowPngInPlace(
        outputPath, outputProfile, width, height
      );
    } catch (error) {
      if ((error as WorkflowExecutionError).code !== undefined) {
        throw error as WorkflowExecutionError;
      }
      throw new WorkflowExecutionError(
        'OUTPUT_ENCODE_FAILED',
        `条带 PNG 写入失败：${(error as Error).message}`,
        true
      );
    }
    await WorkflowExecutionRuntimeService.cooperate(context, envelope.job.jobId, state.outputDirectory);
  }

  static assertStripedDecodeBudget(width: number, height: number, label: string): void {
    WorkflowRasterService.assertWorkingBytes(estimateStripedDecodePeakBytes(width, height), `${label}条带解码`);
  }

  static sampleRgbaBilinear(source: Uint8Array, width: number, height: number,
    x: number, y: number, target: Float32Array): boolean {
    if (x < 0 || y < 0 || x > width - 1 || y > height - 1) {
      return false;
    }
    const x0 = Math.floor(x);
    const y0 = Math.floor(y);
    const x1 = Math.min(width - 1, x0 + 1);
    const y1 = Math.min(height - 1, y0 + 1);
    const fractionX = x - x0;
    const fractionY = y - y0;
    const topLeft = (y0 * width + x0) * 4;
    const topRight = (y0 * width + x1) * 4;
    const bottomLeft = (y1 * width + x0) * 4;
    const bottomRight = (y1 * width + x1) * 4;
    for (let channel = 0; channel < 4; channel += 1) {
      const top = source[topLeft + channel] * (1 - fractionX) + source[topRight + channel] * fractionX;
      const bottom = source[bottomLeft + channel] * (1 - fractionX) +
        source[bottomRight + channel] * fractionX;
      target[channel] = top * (1 - fractionY) + bottom * fractionY;
    }
    return true;
  }

  static frameLuma(frame: RasterFrame, x: number, y: number): number {
    const clampedX = Math.max(0, Math.min(frame.width - 1, x));
    const clampedY = Math.max(0, Math.min(frame.height - 1, y));
    const index = (clampedY * frame.width + clampedX) * 4;
    return WorkflowRasterService.luma(
      frame.pixels[index], frame.pixels[index + 1], frame.pixels[index + 2]
    );
  }

  static luma(r: number, g: number, b: number): number {
    return r * 0.2126 + g * 0.7152 + b * 0.0722;
  }

  static srgbToLinear(value: number): number {
    if (value <= 0.04045) {
      return value / 12.92;
    }
    return Math.pow((value + 0.055) / 1.055, 2.4);
  }

  static linearToSrgb(value: number): number {
    const clamped = Math.max(0, Math.min(1, value));
    if (clamped <= 0.0031308) {
      return clamped * 12.92;
    }
    return 1.055 * Math.pow(clamped, 1 / 2.4) - 0.055;
  }

  /** HSL 色相环中以 240° 蓝色为中心建立软选择，避免把中性灰和青绿色一并调饱和。 */
  static blueHslHueWeight(red: number, green: number, blue: number): number {
    const clampedRed = Math.max(0, Math.min(1, red));
    const clampedGreen = Math.max(0, Math.min(1, green));
    const clampedBlue = Math.max(0, Math.min(1, blue));
    const maximum = Math.max(clampedRed, clampedGreen, clampedBlue);
    const minimum = Math.min(clampedRed, clampedGreen, clampedBlue);
    const delta = maximum - minimum;
    if (delta <= 0.000001) {
      return 0;
    }
    let hue = 0;
    if (maximum === clampedRed) {
      hue = 60 * (((clampedGreen - clampedBlue) / delta) % 6);
    } else if (maximum === clampedGreen) {
      hue = 60 * ((clampedBlue - clampedRed) / delta + 2);
    } else {
      hue = 60 * ((clampedRed - clampedGreen) / delta + 4);
    }
    if (hue < 0) {
      hue += 360;
    }
    const lightness = (maximum + minimum) * 0.5;
    const hslSaturation = delta / Math.max(0.000001, 1 - Math.abs(2 * lightness - 1));
    const directDistance = Math.abs(hue - 240);
    const hueDistance = Math.min(directDistance, 360 - directDistance);
    const hueWeight = Math.max(0, Math.min(1, (75 - hueDistance) / 45));
    return hueWeight * Math.max(0, Math.min(1, hslSaturation * 2));
  }

  static byte(value: number): number {
    return Math.max(0, Math.min(255, Math.round(value)));
  }

  static insertionSort(values: number[]): void {
    for (let index = 1; index < values.length; index += 1) {
      const value = values[index];
      let target = index - 1;
      while (target >= 0 && values[target] > value) {
        values[target + 1] = values[target];
        target -= 1;
      }
      values[target + 1] = value;
    }
  }

  static median(values: number[]): number {
    if (values.length === 0) {
      return 0;
    }
    const middle = Math.floor(values.length / 2);
    if (values.length % 2 === 1) {
      return WorkflowRasterService.byte(values[middle]);
    }
    return WorkflowRasterService.byte((values[middle - 1] + values[middle]) / 2);
  }

  static assertPixelCount(width: number, height: number, maximum: number, label: string): void {
    const pixelCount = width * height;
    if (!Number.isFinite(pixelCount) || width <= 0 || height <= 0 || pixelCount > maximum) {
      throw new WorkflowExecutionError(
        'WORKING_SET_TOO_LARGE',
        `${label}需要处理 ${width} × ${height} 像素，超过当前 Pad 本地引擎的 ` +
        `${maximum} 像素安全上限；请缩小素材后重试`,
        true
      );
    }
  }

  static assertWorkingBytes(bytes: number, label: string): void {
    if (!Number.isFinite(bytes) || bytes <= 0 || bytes > MAX_WORKING_BYTES) {
      const megabytes = Math.ceil(bytes / 1024 / 1024);
      throw new WorkflowExecutionError(
        'WORKING_SET_TOO_LARGE',
        `${label}预计需要约 ${megabytes} MB 像素内存，超过当前 ${MAX_WORKING_BYTES / 1024 / 1024} MB 安全上限`,
        true
      );
    }
  }

  static assetIds(envelope: WorkflowExecutionEnvelope): string[] {
    const ids: string[] = [];
    for (let index = 0; index < envelope.assetSet.assets.length; index += 1) {
      ids.push(envelope.assetSet.assets[index].assetId);
    }
    return ids;
  }

  static firstAssetIds(envelope: WorkflowExecutionEnvelope, count: number): string[] {
    const ids: string[] = [];
    const accepted = Math.min(count, envelope.assetSet.assets.length);
    for (let index = 0; index < accepted; index += 1) {
      ids.push(envelope.assetSet.assets[index].assetId);
    }
    return ids;
  }

  static padNumber(value: number, width: number): string {
    let result = `${value}`;
    while (result.length < width) {
      result = `0${result}`;
    }
    return result;
  }
}
