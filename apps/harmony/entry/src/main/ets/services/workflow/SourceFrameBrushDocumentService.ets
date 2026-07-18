import { common } from '@kit.AbilityKit';
import { taskpool, util } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { EditorLayer, EditorSession } from '../../models/EditorSession';
import { AssetSet, WorkflowAsset } from '../../models/LandscapeWorkflow';
import { SelectionDescriptor } from '../../models/SelectionContracts';
import {
  SourceFrameAlignmentManifest,
  SourceFrameAlignmentTransform,
  SourceFrameBrushCommitResult,
  SourceFrameBrushDocumentResult,
  SourceFrameBrushError,
  SourceFrameBrushPhase,
  SourceFrameBrushPreparation,
  SourceFrameBrushProgress,
  SourceFrameBrushSource,
  SourceFrameBrushStroke
} from '../../models/SourceFrameBrushContracts';
import { EditorSessionService } from '../editor/EditorSessionService';
import {
  parseLocalRepairOrientation,
  resolveLocalRepairBaseName,
  resolveLocalRepairOrientedSize,
  validateLocalRepairDocumentSize
} from '../editor/LocalRepairDocumentMath';
import { LocalRepairDocumentService } from '../editor/LocalRepairDocumentService';
import {
  createSolidMask,
  paintBrushStroke,
  RasterBrushPoint,
  RasterBrushStroke
} from '../editor/MaskRasterMath';
import {
  rasterizeSelectionCoverage,
  RasterSelectionDescriptor,
  validateSelectionDescriptor
} from '../editor/SelectionRasterMath';
import { ImageColorProfileService } from '../render/ImageColorProfileService';
import { AssetSetRepositoryService } from './AssetSetRepositoryService';
import {
  compositeSourceFrameBrush,
  firstSourceFrameBrushRoundTripMismatch,
  isSourceFrameBrushMappingSafe,
  SourceFrameBrushAffineMath,
  SourceFrameBrushCropMath
} from './SourceFrameBrushMath';
import { WorkflowEditableResultService } from './WorkflowEditableResultService';

const SOURCE_FRAME_BRUSH_DIRECTORY: string = 'lumen-source-frame-brush';
const SOURCE_FRAME_BRUSH_CANCELLED: string = 'LUMEN_SOURCE_FRAME_BRUSH_CANCELLED';
const MAXIMUM_BRUSH_POINTS: number = 20_000;

export type SourceFrameBrushProgressHandler = (progress: SourceFrameBrushProgress) => void;

export interface SourceFrameBrushCancelToken {
  cancelled: boolean;
  activeTask?: taskpool.Task;
}

export interface SourceFrameBrushDocumentRequest {
  targetUri: string;
  sourceUri: string;
  sourceAssetId: string;
  stroke: SourceFrameBrushStroke;
  manifest: SourceFrameAlignmentManifest;
  transform: SourceFrameAlignmentTransform;
  selection?: SelectionDescriptor;
  outputBaseName?: string;
}

interface SourceHandle {
  source: image.ImageSource;
  file: fileIo.File;
}

interface DecodedSource {
  pixels: Uint8Array;
  width: number;
  height: number;
}

class SourceFrameBrushWorkerResult {
  pixels: ArrayBuffer;
  affectedPixelCount: number;
  hasBounds: boolean;
  left: number;
  top: number;
  right: number;
  bottom: number;

  constructor(pixels: ArrayBuffer, affectedPixelCount: number, hasBounds: boolean,
    left: number, top: number, right: number, bottom: number) {
    this.pixels = pixels;
    this.affectedPixelCount = affectedPixelCount;
    this.hasBounds = hasBounds;
    this.left = left;
    this.top = top;
    this.right = right;
    this.bottom = bottom;
  }
}

@Concurrent
function sourceFrameBrushWorker(
  targetBuffer: ArrayBuffer,
  resultWidth: number,
  resultHeight: number,
  sourceBuffer: ArrayBuffer,
  sourceWidth: number,
  sourceHeight: number,
  flattenedPoints: number[],
  radius: number,
  hardness: number,
  flow: number,
  cropJson: string,
  affineJson: string,
  selectionJson: string
): ArrayBuffer {
  const cancelledMarker = 'LUMEN_SOURCE_FRAME_BRUSH_CANCELLED';
  if (flattenedPoints.length === 0 || flattenedPoints.length % 3 !== 0) {
    throw new Error('来源帧修补笔迹数据无效');
  }
  let selectionCoverage = new Uint8Array(0);
  if (selectionJson !== '') {
    const descriptor = JSON.parse(selectionJson) as RasterSelectionDescriptor;
    selectionCoverage = rasterizeSelectionCoverage(
      descriptor,
      (completed: number, total: number): void => {
        if (taskpool.Task.isCanceled()) {
          throw new Error(cancelledMarker);
        }
        taskpool.Task.sendData(1, completed, total);
      },
      (): void => {
        if (taskpool.Task.isCanceled()) {
          throw new Error(cancelledMarker);
        }
      }
    );
  }
  const points: RasterBrushPoint[] = [];
  for (let index = 0; index < flattenedPoints.length; index += 3) {
    points.push({
      x: flattenedPoints[index],
      y: flattenedPoints[index + 1],
      pressure: flattenedPoints[index + 2]
    });
  }
  const rasterStroke: RasterBrushStroke = { points, radius, hardness, flow, erase: false };
  const coverage = paintBrushStroke(
    createSolidMask(resultWidth, resultHeight, 0),
    resultWidth,
    resultHeight,
    rasterStroke,
    (completed: number, total: number): void => {
      if (taskpool.Task.isCanceled()) {
        throw new Error(cancelledMarker);
      }
      if (completed === total || completed % 32 === 0) {
        taskpool.Task.sendData(2, completed, total);
      }
    }
  );
  if (taskpool.Task.isCanceled()) {
    throw new Error(cancelledMarker);
  }
  const crop = JSON.parse(cropJson) as SourceFrameBrushCropMath;
  const affine = JSON.parse(affineJson) as SourceFrameBrushAffineMath;
  const result = compositeSourceFrameBrush(
    new Uint8Array(targetBuffer), resultWidth, resultHeight,
    new Uint8Array(sourceBuffer), sourceWidth, sourceHeight,
    coverage, selectionCoverage, crop, affine
  );
  const payload = new ArrayBuffer(result.pixels.byteLength + 32);
  const header = new DataView(payload, 0, 32);
  header.setInt32(0, 0x53464231, true);
  header.setInt32(4, result.pixels.byteLength, true);
  header.setInt32(8, result.affectedPixelCount, true);
  header.setInt32(12, result.bounds === undefined ? 0 : 1, true);
  header.setInt32(16, result.bounds === undefined ? 0 : result.bounds.left, true);
  header.setInt32(20, result.bounds === undefined ? 0 : result.bounds.top, true);
  header.setInt32(24, result.bounds === undefined ? 0 : result.bounds.right, true);
  header.setInt32(28, result.bounds === undefined ? 0 : result.bounds.bottom, true);
  new Uint8Array(payload, 32).set(result.pixels);
  return payload;
}

@Concurrent
function sourceFrameBrushVerifyWorker(expected: ArrayBuffer, actual: ArrayBuffer,
  decodedPremultiplied: boolean, rgbTolerance: number): number {
  const cancelledMarker = 'LUMEN_SOURCE_FRAME_BRUSH_CANCELLED';
  return firstSourceFrameBrushRoundTripMismatch(
    new Uint8Array(expected), new Uint8Array(actual), decodedPremultiplied, rgbTolerance,
    (completed: number, total: number): void => {
      if (taskpool.Task.isCanceled()) {
        throw new Error(cancelledMarker);
      }
      taskpool.Task.sendData(3, completed, total);
    }
  );
}

/**
 * HDR / 景深来源帧逐像素刷完整链路。只接受完成作业持久化的真实配准清单；
 * 目标或来源尺寸、文件事实、任务 provenance 任一不一致都会在读取像素前阻断。
 */
export class SourceFrameBrushDocumentService {
  static createCancelToken(): SourceFrameBrushCancelToken {
    return { cancelled: false };
  }

  static cancel(token: SourceFrameBrushCancelToken): void {
    token.cancelled = true;
    if (token.activeTask !== undefined) {
      try {
        taskpool.cancel(token.activeTask);
      } catch (_error) {
      }
    }
  }

  static async prepare(context: common.Context, session: EditorSession,
    layerId: string): Promise<SourceFrameBrushPreparation> {
    const layer = SourceFrameBrushDocumentService.findLayer(session, layerId);
    if (layer === undefined || layer.assetUri.trim() === '' || layer.locked) {
      throw new SourceFrameBrushError(
        'UNSUPPORTED_RESULT', '来源帧画笔需要未锁定的 HDR 或景深结果像素图层'
      );
    }
    const reopened = WorkflowEditableResultService.reopenLayerRecipe(context, layer);
    const metadata = reopened.metadata;
    if (metadata.workflowKind !== 'hdr' && metadata.workflowKind !== 'focus-stack') {
      throw new SourceFrameBrushError('UNSUPPORTED_RESULT', '来源帧画笔当前只用于 HDR 和景深合成结果');
    }
    if (!reopened.canCreateRevision) {
      throw new SourceFrameBrushError(
        'SOURCE_CHANGED', '原合成素材已缺失或发生变化，不能把未知像素刷入结果；请重新选择素材并合成'
      );
    }
    const expectedResultRole = metadata.workflowKind === 'hdr' ? 'hdr-result' : 'focus-stack-result';
    let resultArtifactId = '';
    let manifestUri = '';
    for (let index = 0; index < metadata.artifacts.length; index += 1) {
      const artifact = metadata.artifacts[index];
      if (artifact.role === expectedResultRole) {
        resultArtifactId = artifact.artifactId;
      } else if (artifact.role === 'source-frame-alignment-manifest' &&
        artifact.mimeType === 'application/json') {
        manifestUri = artifact.uri;
      }
    }
    if (layer.sourceWorkflowJobId !== metadata.jobId || layer.sourceArtifactId !== resultArtifactId) {
      throw new SourceFrameBrushError(
        'PROVENANCE_MISSING', '当前图层不是该 HDR / 景深作业的主结果，不能按名称猜测像素来源'
      );
    }
    if (manifestUri === '' || !fileIo.accessSync(manifestUri)) {
      throw new SourceFrameBrushError(
        'PROVENANCE_MISSING', '此结果创建时没有保存来源帧像素配准数据，请重新运行合成后再使用来源刷'
      );
    }
    let manifest: SourceFrameAlignmentManifest;
    try {
      manifest = JSON.parse(fileIo.readTextSync(manifestUri)) as SourceFrameAlignmentManifest;
    } catch (error) {
      throw new SourceFrameBrushError(
        'PROVENANCE_MISSING', `来源帧像素配准清单无法读取：${(error as Error).message}`
      );
    }
    SourceFrameBrushDocumentService.validateManifest(manifest, metadata.jobId, metadata.taskId,
      metadata.assetSetId, metadata.referenceAssetId, metadata.workflowKind);
    const resultProbe = await LocalRepairDocumentService.probeUri(layer.assetUri);
    if (resultProbe.width !== manifest.resultWidth || resultProbe.height !== manifest.resultHeight) {
      throw new SourceFrameBrushError(
        'INVALID_MAPPING', `当前结果为 ${resultProbe.width} × ${resultProbe.height}，但原配准合同为 ` +
        `${manifest.resultWidth} × ${manifest.resultHeight}；缩放或裁切后的图层不能使用原像素映射`
      );
    }
    const assetSet = AssetSetRepositoryService.load(context, metadata.assetSetId);
    if (assetSet === undefined) {
      throw new SourceFrameBrushError('SOURCE_CHANGED', '原合成素材集已经丢失');
    }
    const sources: SourceFrameBrushSource[] = [];
    for (let index = 0; index < metadata.sourceAssets.length; index += 1) {
      const snapshot = metadata.sourceAssets[index];
      const current = SourceFrameBrushDocumentService.findAsset(assetSet, snapshot.assetId);
      const transform = SourceFrameBrushDocumentService.findTransform(manifest, snapshot.assetId);
      if (current === undefined || transform === undefined || current.localUri !== snapshot.localUri ||
        current.state !== 'available' || !current.included || !fileIo.accessSync(snapshot.localUri)) {
        throw new SourceFrameBrushError(
          'SOURCE_CHANGED', `来源帧“${snapshot.displayName}”已缺失、被排除或托管路径发生变化`
        );
      }
      const stat = fileIo.statSync(snapshot.localUri);
      if (stat.size <= 0 || stat.size !== transform.sourceSizeBytes ||
        current.sizeBytes !== transform.sourceSizeBytes ||
        snapshot.pixelWidth !== transform.sourceWidth || snapshot.pixelHeight !== transform.sourceHeight) {
        throw new SourceFrameBrushError(
          'SOURCE_CHANGED', `来源帧“${snapshot.displayName}”的文件大小或像素尺寸已变化，已阻止错误映射`
        );
      }
      if (!isSourceFrameBrushMappingSafe(
        manifest.resultWidth, manifest.resultHeight,
        transform.sourceWidth, transform.sourceHeight,
        manifest.crop, transform
      )) {
        throw new SourceFrameBrushError(
          'INVALID_MAPPING', `来源帧“${snapshot.displayName}”与结果的像素映射不能覆盖完整画面`
        );
      }
      sources.push({
        assetId: snapshot.assetId,
        displayName: snapshot.displayName,
        localUri: snapshot.localUri,
        isReference: snapshot.isReference
      });
    }
    if (sources.length < 2) {
      throw new SourceFrameBrushError('PROVENANCE_MISSING', '来源帧列表不完整，不能进入逐像素接管');
    }
    return {
      layerId,
      workflowKind: metadata.workflowKind,
      resultUri: layer.assetUri,
      width: manifest.resultWidth,
      height: manifest.resultHeight,
      sources,
      selectedSourceAssetId: metadata.referenceAssetId,
      manifest
    };
  }

  static async paint(
    context: common.Context,
    request: SourceFrameBrushDocumentRequest,
    token?: SourceFrameBrushCancelToken,
    progressHandler?: SourceFrameBrushProgressHandler
  ): Promise<SourceFrameBrushDocumentResult> {
    SourceFrameBrushDocumentService.validateRequest(request);
    const activeToken = token === undefined ? SourceFrameBrushDocumentService.createCancelToken() : token;
    SourceFrameBrushDocumentService.assertNotCancelled(activeToken);
    if (activeToken.activeTask !== undefined) {
      throw new SourceFrameBrushError('TASK_FAILED', '同一取消令牌不能同时处理多个来源帧笔触');
    }
    let temporaryPath = '';
    let finalPath = '';
    let committed = false;
    try {
      SourceFrameBrushDocumentService.emit(progressHandler, 'opening', 0.02, 0, 1);
      const target = await SourceFrameBrushDocumentService.decode(
        request.targetUri, activeToken, progressHandler, 0.04, 0.12
      );
      const source = await SourceFrameBrushDocumentService.decode(
        request.sourceUri, activeToken, progressHandler, 0.12, 0.22
      );
      if (target.width !== request.manifest.resultWidth || target.height !== request.manifest.resultHeight ||
        source.width !== request.transform.sourceWidth || source.height !== request.transform.sourceHeight) {
        throw new SourceFrameBrushError('INVALID_MAPPING', '解码后的目标或来源尺寸与完成作业的配准合同不一致');
      }
      if (request.selection !== undefined) {
        try {
          validateSelectionDescriptor(request.selection);
        } catch (error) {
          throw new SourceFrameBrushError('SELECTION_MISMATCH', `活动选区无效：${(error as Error).message}`);
        }
        if (request.selection.width !== target.width || request.selection.height !== target.height) {
          throw new SourceFrameBrushError('SELECTION_MISMATCH', '活动选区尺寸与 HDR / 景深结果不一致');
        }
      }
      const worker = await SourceFrameBrushDocumentService.execute(
        target, source, request, activeToken, progressHandler
      );
      if (worker.affectedPixelCount === 0) {
        throw new SourceFrameBrushError(
          'NO_PIXELS_CHANGED', '笔触覆盖的来源帧像素与当前结果相同，或活动选区没有覆盖落点'
        );
      }
      SourceFrameBrushDocumentService.assertNotCancelled(activeToken);
      const paths = SourceFrameBrushDocumentService.outputPaths(context, request);
      temporaryPath = paths[0];
      finalPath = paths[1];
      SourceFrameBrushDocumentService.emit(progressHandler, 'encoding', 0.80, 0, 1);
      await SourceFrameBrushDocumentService.writePng(
        temporaryPath, new Uint8Array(worker.pixels), target.width, target.height,
        request.manifest.outputColorProfile
      );
      SourceFrameBrushDocumentService.emit(progressHandler, 'encoding', 0.87, 1, 1);
      await SourceFrameBrushDocumentService.verifyPng(
        temporaryPath, worker.pixels, target.width, target.height,
        request.manifest.outputColorProfile, activeToken, progressHandler
      );
      SourceFrameBrushDocumentService.assertNotCancelled(activeToken);
      SourceFrameBrushDocumentService.emit(progressHandler, 'committing', 0.98, 0, 1);
      fileIo.moveFileSync(temporaryPath, finalPath, 0);
      temporaryPath = '';
      committed = true;
      const stat = fileIo.statSync(finalPath);
      if (stat.size <= 0) {
        throw new SourceFrameBrushError('COMMIT_FAILED', '来源帧笔触 PNG 原子提交后为空');
      }
      SourceFrameBrushDocumentService.emit(progressHandler, 'complete', 1, 1, 1);
      return {
        targetUri: request.targetUri,
        sourceUri: request.sourceUri,
        sourceAssetId: request.sourceAssetId,
        assetUri: finalPath,
        width: target.width,
        height: target.height,
        affectedPixelCount: worker.affectedPixelCount,
        bounds: worker.hasBounds ? {
          left: worker.left, top: worker.top, right: worker.right, bottom: worker.bottom
        } : undefined,
        outputBytes: stat.size,
        selectionApplied: request.selection !== undefined,
        format: 'PNG',
        execution: 'TASK_POOL',
        verification: 'FULL_RGBA_SEMANTIC'
      };
    } catch (error) {
      SourceFrameBrushDocumentService.removeIfPresent(temporaryPath);
      if (committed) {
        SourceFrameBrushDocumentService.removeIfPresent(finalPath);
      }
      if ((error as SourceFrameBrushError).code !== undefined) {
        throw error as SourceFrameBrushError;
      }
      throw SourceFrameBrushDocumentService.normalizeError(error as Error, activeToken);
    } finally {
      activeToken.activeTask = undefined;
    }
  }

  static commitToLayer(session: EditorSession, layerId: string, expectedOriginalUri: string,
    stagedUri: string): SourceFrameBrushCommitResult {
    const layer = SourceFrameBrushDocumentService.findLayer(session, layerId);
    if (layer === undefined || layer.assetUri !== expectedOriginalUri || stagedUri.trim() === '') {
      throw new SourceFrameBrushError(
        'COMMIT_FAILED', '图层在来源刷期间发生变化，本次暂存像素没有覆盖当前编辑状态'
      );
    }
    const next = EditorSessionService.replaceLayerRasterAsset(session, layerId, stagedUri);
    if (next === session) {
      throw new SourceFrameBrushError('COMMIT_FAILED', '来源帧笔触无法安全挂接回结果图层');
    }
    return { session: next, layerId, assetUri: stagedUri };
  }

  /** 只清理本服务私有目录内的暂存文件，永不删除工作流原结果或导入资产。 */
  static discard(context: common.Context, uris: string[], keepUri: string = ''): void {
    const prefix = `${context.filesDir}/${SOURCE_FRAME_BRUSH_DIRECTORY}/`;
    for (let index = 0; index < uris.length; index += 1) {
      const uri = uris[index].trim();
      if (uri !== '' && uri !== keepUri && uri.indexOf(prefix) === 0) {
        SourceFrameBrushDocumentService.removeIfPresent(uri);
      }
    }
  }

  static findTransform(manifest: SourceFrameAlignmentManifest,
    assetId: string): SourceFrameAlignmentTransform | undefined {
    for (let index = 0; index < manifest.sources.length; index += 1) {
      if (manifest.sources[index].assetId === assetId) {
        return manifest.sources[index];
      }
    }
    return undefined;
  }

  private static async execute(target: DecodedSource, source: DecodedSource,
    request: SourceFrameBrushDocumentRequest, token: SourceFrameBrushCancelToken,
    progressHandler?: SourceFrameBrushProgressHandler): Promise<SourceFrameBrushWorkerResult> {
    const flattened: number[] = [];
    for (let index = 0; index < request.stroke.points.length; index += 1) {
      const point = request.stroke.points[index];
      flattened.push(point.x, point.y, point.pressure);
    }
    const task = new taskpool.Task(
      'lumen-source-frame-brush', sourceFrameBrushWorker,
      target.pixels.buffer, target.width, target.height,
      source.pixels.buffer, source.width, source.height,
      flattened, request.stroke.radius, request.stroke.hardness, request.stroke.flow,
      JSON.stringify(request.manifest.crop), JSON.stringify(request.transform),
      request.selection === undefined ? '' : JSON.stringify(request.selection)
    );
    try {
      task.setTransferList([target.pixels.buffer, source.pixels.buffer]);
    } catch (error) {
      throw new SourceFrameBrushError('TASK_FAILED', `无法转移来源刷像素缓冲区：${(error as Error).message}`);
    }
    task.onReceiveData((phase: number, completed: number, total: number): void => {
      const ratio = total <= 0 ? 0 : Math.max(0, Math.min(1, completed / total));
      SourceFrameBrushDocumentService.emit(
        progressHandler, phase === 1 ? 'selection' : 'painting',
        phase === 1 ? 0.22 + ratio * 0.14 : 0.36 + ratio * 0.40,
        completed, total
      );
    });
    token.activeTask = task;
    try {
      const payload = await taskpool.execute(task, taskpool.Priority.HIGH) as ArrayBuffer;
      SourceFrameBrushDocumentService.assertNotCancelled(token);
      return SourceFrameBrushDocumentService.decodeWorker(payload, target.width, target.height);
    } catch (error) {
      throw SourceFrameBrushDocumentService.normalizeWorkerError(error as Error, token);
    } finally {
      task.onReceiveData();
      if (token.activeTask === task) {
        token.activeTask = undefined;
      }
    }
  }

  private static decodeWorker(payload: ArrayBuffer, width: number,
    height: number): SourceFrameBrushWorkerResult {
    const expected = width * height * 4;
    if (payload.byteLength !== expected + 32) {
      throw new SourceFrameBrushError('TASK_FAILED', '来源刷任务返回了错误长度的像素载荷', false);
    }
    const header = new DataView(payload, 0, 32);
    if (header.getInt32(0, true) !== 0x53464231 || header.getInt32(4, true) !== expected) {
      throw new SourceFrameBrushError('TASK_FAILED', '来源刷任务返回了无效载荷头', false);
    }
    const pixels = new ArrayBuffer(expected);
    new Uint8Array(pixels).set(new Uint8Array(payload, 32, expected));
    return new SourceFrameBrushWorkerResult(
      pixels,
      header.getInt32(8, true),
      header.getInt32(12, true) === 1,
      header.getInt32(16, true), header.getInt32(20, true),
      header.getInt32(24, true), header.getInt32(28, true)
    );
  }

  private static async decode(uri: string, token: SourceFrameBrushCancelToken,
    progressHandler: SourceFrameBrushProgressHandler | undefined,
    startProgress: number, endProgress: number): Promise<DecodedSource> {
    const handle = SourceFrameBrushDocumentService.open(uri);
    let pixelMap: image.PixelMap | undefined = undefined;
    try {
      SourceFrameBrushDocumentService.assertNotCancelled(token);
      const info = await handle.source.getImageInfo(0);
      validateLocalRepairDocumentSize(info.size.width, info.size.height);
      const orientation = parseLocalRepairOrientation(await SourceFrameBrushDocumentService.readOrientation(handle.source));
      const oriented = resolveLocalRepairOrientedSize(info.size.width, info.size.height, orientation);
      SourceFrameBrushDocumentService.emit(progressHandler, 'decoding', startProgress, 0, 1);
      pixelMap = await handle.source.createPixelMap({
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
        desiredColorSpace: ImageColorProfileService.workingSrgb(),
        editable: true
      });
      ImageColorProfileService.assertPixelMapProfile(pixelMap, 'sRGB');
      await SourceFrameBrushDocumentService.applyOrientation(pixelMap, orientation);
      const decodedInfo = await pixelMap.getImageInfo();
      if (decodedInfo.size.width !== oriented.width || decodedInfo.size.height !== oriented.height) {
        throw new SourceFrameBrushError('SOURCE_DECODE_FAILED', 'EXIF 方向复位后的来源帧尺寸不一致');
      }
      const buffer = new ArrayBuffer(oriented.pixelCount * 4);
      await pixelMap.readPixelsToBuffer(buffer);
      SourceFrameBrushDocumentService.assertNotCancelled(token);
      SourceFrameBrushDocumentService.emit(progressHandler, 'decoding', endProgress, 1, 1);
      return { pixels: new Uint8Array(buffer), width: oriented.width, height: oriented.height };
    } catch (error) {
      if ((error as SourceFrameBrushError).code !== undefined) {
        throw error as SourceFrameBrushError;
      }
      throw new SourceFrameBrushError(
        'SOURCE_DECODE_FAILED', `无法解码来源刷像素：${(error as Error).message}`
      );
    } finally {
      if (pixelMap !== undefined) {
        try {
          await pixelMap.release();
        } catch (_error) {
        }
      }
      await SourceFrameBrushDocumentService.close(handle);
    }
  }

  private static async writePng(path: string, pixels: Uint8Array,
    width: number, height: number, outputColorProfile: string): Promise<void> {
    let pixelMap: image.PixelMap | undefined = undefined;
    let packer: image.ImagePacker | undefined = undefined;
    let file: fileIo.File | undefined = undefined;
    try {
      pixelMap = await image.createPixelMap(pixels.buffer, {
        size: { width, height },
        srcPixelFormat: image.PixelMapFormat.RGBA_8888,
        pixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: false,
        alphaType: image.AlphaType.UNPREMUL
      });
      const profile = ImageColorProfileService.requireProfile(outputColorProfile);
      await ImageColorProfileService.convertWorkingSrgbPixelMap(pixelMap, profile);
      file = fileIo.openSync(path, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      packer = image.createImagePacker();
      await packer.packToFile(pixelMap, file.fd, { format: 'image/png', quality: 100 });
      fileIo.fsyncSync(file.fd);
      if (fileIo.statSync(file.fd).size <= 0) {
        throw new SourceFrameBrushError('ENCODE_FAILED', '来源刷 PNG 编码器返回了空文件');
      }
      // The verifier opens and decodes the just-written file independently.  Close the
      // writer first so validation observes a completely committed PNG on every device.
      fileIo.closeSync(file);
      file = undefined;
      await ImageColorProfileService.verifyEncodedFile(path, profile);
    } catch (error) {
      if ((error as SourceFrameBrushError).code !== undefined) {
        throw error as SourceFrameBrushError;
      }
      throw new SourceFrameBrushError('ENCODE_FAILED', `无法编码来源刷 PNG：${(error as Error).message}`);
    } finally {
      if (file !== undefined) {
        try { fileIo.closeSync(file); } catch (_error) {}
      }
      if (packer !== undefined) {
        try { await packer.release(); } catch (_error) {}
      }
      if (pixelMap !== undefined) {
        try { await pixelMap.release(); } catch (_error) {}
      }
    }
  }

  private static async verifyPng(path: string, expected: ArrayBuffer,
    width: number, height: number, outputColorProfile: string, token: SourceFrameBrushCancelToken,
    progressHandler?: SourceFrameBrushProgressHandler): Promise<void> {
    SourceFrameBrushDocumentService.emit(progressHandler, 'verifying', 0.89, 0, 1);
    const handle = SourceFrameBrushDocumentService.open(path);
    let pixelMap: image.PixelMap | undefined = undefined;
    let actual: ArrayBuffer | undefined = undefined;
    let premultiplied = false;
    try {
      pixelMap = await handle.source.createPixelMap({
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
        desiredColorSpace: ImageColorProfileService.workingSrgb(),
        editable: false
      });
      ImageColorProfileService.assertPixelMapProfile(pixelMap, 'sRGB');
      const info = await pixelMap.getImageInfo();
      if (info.size.width !== width || info.size.height !== height) {
        throw new SourceFrameBrushError('VERIFY_FAILED', '来源刷 PNG 复解码尺寸不一致');
      }
      premultiplied = info.alphaType === image.AlphaType.PREMUL;
      actual = new ArrayBuffer(width * height * 4);
      await pixelMap.readPixelsToBuffer(actual);
    } catch (error) {
      if ((error as SourceFrameBrushError).code !== undefined) {
        throw error as SourceFrameBrushError;
      }
      throw new SourceFrameBrushError('VERIFY_FAILED', `来源刷 PNG 无法复解码：${(error as Error).message}`);
    } finally {
      if (pixelMap !== undefined) {
        try { await pixelMap.release(); } catch (_error) {}
      }
      await SourceFrameBrushDocumentService.close(handle);
    }
    if (actual === undefined) {
      throw new SourceFrameBrushError('VERIFY_FAILED', '来源刷 PNG 没有返回复解码像素');
    }
    const task = new taskpool.Task(
      'lumen-source-frame-brush-verify', sourceFrameBrushVerifyWorker, expected, actual, premultiplied,
      outputColorProfile === 'sRGB' ? 0 : 2
    );
    try {
      task.setTransferList([expected, actual]);
    } catch (error) {
      throw new SourceFrameBrushError('TASK_FAILED', `无法转移来源刷验证像素：${(error as Error).message}`);
    }
    task.onReceiveData((_phase: number, completed: number, total: number): void => {
      const ratio = total <= 0 ? 0 : Math.max(0, Math.min(1, completed / total));
      SourceFrameBrushDocumentService.emit(progressHandler, 'verifying', 0.90 + ratio * 0.07, completed, total);
    });
    token.activeTask = task;
    try {
      const mismatch = await taskpool.execute(task, taskpool.Priority.HIGH) as number;
      SourceFrameBrushDocumentService.assertNotCancelled(token);
      if (mismatch !== 0) {
        throw new SourceFrameBrushError('VERIFY_FAILED', `来源刷 PNG 在字节 ${mismatch} 处复解码不一致`);
      }
    } catch (error) {
      if ((error as SourceFrameBrushError).code !== undefined) {
        throw error as SourceFrameBrushError;
      }
      throw SourceFrameBrushDocumentService.normalizeWorkerError(error as Error, token, 'VERIFY_FAILED');
    } finally {
      task.onReceiveData();
      if (token.activeTask === task) {
        token.activeTask = undefined;
      }
    }
  }

  private static validateManifest(manifest: SourceFrameAlignmentManifest,
    jobId: string, taskId: string, assetSetId: string, referenceAssetId: string,
    workflowKind: string): void {
    if (manifest === undefined || manifest === null || manifest.kind !== 'lumen-source-frame-alignment' ||
      (manifest.version !== 1 && manifest.version !== 2) || manifest.jobId !== jobId || manifest.taskId !== taskId ||
      manifest.assetSetId !== assetSetId || manifest.referenceAssetId !== referenceAssetId ||
      manifest.workflowKind !== workflowKind || !Number.isInteger(manifest.resultWidth) ||
      (manifest.outputColorProfile !== 'sRGB' && manifest.outputColorProfile !== 'Display-P3' &&
        manifest.outputColorProfile !== 'Adobe-RGB-1998') ||
      !Number.isInteger(manifest.resultHeight) || manifest.resultWidth <= 0 || manifest.resultHeight <= 0 ||
      manifest.crop === undefined || manifest.crop.width !== manifest.resultWidth ||
      manifest.crop.height !== manifest.resultHeight || !Array.isArray(manifest.sources) ||
      manifest.sources.length < 2) {
      throw new SourceFrameBrushError('PROVENANCE_MISSING', '来源帧像素配准清单与完成作业不一致');
    }
    const seen = new Set<string>();
    for (let index = 0; index < manifest.sources.length; index += 1) {
      const item = manifest.sources[index];
      if (item.assetId.trim() === '' || seen.has(item.assetId) || !Number.isInteger(item.sourceWidth) ||
        !Number.isInteger(item.sourceHeight) || item.sourceWidth <= 0 || item.sourceHeight <= 0 ||
        !Number.isFinite(item.sourceSizeBytes) || item.sourceSizeBytes <= 0 ||
        !Number.isFinite(item.a) || !Number.isFinite(item.b) || !Number.isFinite(item.c) ||
        !Number.isFinite(item.d) || !Number.isFinite(item.tx) || !Number.isFinite(item.ty)) {
        throw new SourceFrameBrushError('PROVENANCE_MISSING', '来源帧像素配准清单包含无效或重复的来源');
      }
      if (manifest.version >= 2 && item.mappingModel !== 'AFFINE' && item.mappingModel !== 'PROJECTIVE_DENSE') {
        throw new SourceFrameBrushError('PROVENANCE_MISSING', '来源帧像素配准清单缺少映射模型');
      }
      if (item.mappingModel === 'PROJECTIVE_DENSE' &&
        (item.projectiveH === undefined || item.projectiveH.length !== 9 ||
          item.denseColumns === undefined || item.denseRows === undefined ||
          item.denseSpacingX === undefined || item.denseSpacingY === undefined ||
          item.denseNodes === undefined || item.denseColumns < 2 || item.denseRows < 2 ||
          item.denseSpacingX <= 0 || item.denseSpacingY <= 0 ||
          item.denseNodes.length !== item.denseColumns * item.denseRows)) {
        throw new SourceFrameBrushError('PROVENANCE_MISSING', '来源帧高级像素映射清单不完整');
      }
      seen.add(item.assetId);
    }
    if (!seen.has(referenceAssetId)) {
      throw new SourceFrameBrushError('PROVENANCE_MISSING', '来源帧像素配准清单没有持久化参考帧');
    }
  }

  private static validateRequest(request: SourceFrameBrushDocumentRequest): void {
    if (request.targetUri.trim() === '' || request.sourceUri.trim() === '' || request.sourceAssetId.trim() === '' ||
      request.transform.assetId !== request.sourceAssetId || request.stroke.points.length === 0 ||
      request.stroke.points.length > MAXIMUM_BRUSH_POINTS || !Number.isFinite(request.stroke.radius) ||
      request.stroke.radius <= 0 || !Number.isFinite(request.stroke.hardness) ||
      request.stroke.hardness < 0 || request.stroke.hardness > 1 || !Number.isFinite(request.stroke.flow) ||
      request.stroke.flow <= 0 || request.stroke.flow > 1) {
      throw new SourceFrameBrushError('INVALID_STROKE', '来源帧、笔刷直径、硬度、流量或采样点无效');
    }
    for (let index = 0; index < request.stroke.points.length; index += 1) {
      const point = request.stroke.points[index];
      if (!Number.isFinite(point.x) || !Number.isFinite(point.y) || !Number.isFinite(point.pressure) ||
        point.pressure < 0 || point.pressure > 1) {
        throw new SourceFrameBrushError('INVALID_STROKE', '来源刷采样点或压感无效');
      }
    }
    if (!isSourceFrameBrushMappingSafe(
      request.manifest.resultWidth, request.manifest.resultHeight,
      request.transform.sourceWidth, request.transform.sourceHeight,
      request.manifest.crop, request.transform
    )) {
      throw new SourceFrameBrushError('INVALID_MAPPING', '所选来源帧不能安全映射到完整结果画布');
    }
  }

  private static outputPaths(context: common.Context,
    request: SourceFrameBrushDocumentRequest): string[] {
    const directory = `${context.filesDir}/${SOURCE_FRAME_BRUSH_DIRECTORY}`;
    if (!fileIo.accessSync(directory)) {
      fileIo.mkdirSync(directory);
    }
    const id = util.generateRandomUUID();
    const base = resolveLocalRepairBaseName(request.outputBaseName, request.targetUri);
    const finalPath = `${directory}/${base}-来源帧-${Date.now()}-${id}.png`;
    return [`${finalPath}.tmp-${id}`, finalPath];
  }

  private static open(uri: string): SourceHandle {
    if (uri.trim() === '') {
      throw new SourceFrameBrushError('SOURCE_DECODE_FAILED', '来源刷文件路径为空');
    }
    let file: fileIo.File | undefined = undefined;
    try {
      file = fileIo.openSync(uri.trim(), fileIo.OpenMode.READ_ONLY);
      const source = image.createImageSource(file.fd);
      if (source === undefined) {
        throw new Error('系统没有返回图像解码器');
      }
      return { source, file };
    } catch (error) {
      if (file !== undefined) {
        try { fileIo.closeSync(file); } catch (_error) {}
      }
      throw new SourceFrameBrushError('SOURCE_DECODE_FAILED', `无法打开来源刷文件：${(error as Error).message}`);
    }
  }

  private static async close(handle: SourceHandle): Promise<void> {
    try { await handle.source.release(); } catch (_error) {}
    try { fileIo.closeSync(handle.file); } catch (_error) {}
  }

  private static async readOrientation(source: image.ImageSource): Promise<string> {
    try { return await source.getImageProperty(image.PropertyKey.ORIENTATION); } catch (_error) { return '1'; }
  }

  private static async applyOrientation(pixelMap: image.PixelMap, orientation: number): Promise<void> {
    if (orientation === 2) await pixelMap.flip(true, false);
    else if (orientation === 3) await pixelMap.rotate(180);
    else if (orientation === 4) await pixelMap.flip(false, true);
    else if (orientation === 5) { await pixelMap.flip(true, false); await pixelMap.rotate(270); }
    else if (orientation === 6) await pixelMap.rotate(90);
    else if (orientation === 7) { await pixelMap.flip(true, false); await pixelMap.rotate(90); }
    else if (orientation === 8) await pixelMap.rotate(270);
  }

  private static findLayer(session: EditorSession, layerId: string): EditorLayer | undefined {
    for (let index = 0; index < session.document.layers.length; index += 1) {
      if (session.document.layers[index].id === layerId) return session.document.layers[index];
    }
    return undefined;
  }

  private static findAsset(assetSet: AssetSet, assetId: string): WorkflowAsset | undefined {
    for (let index = 0; index < assetSet.assets.length; index += 1) {
      if (assetSet.assets[index].assetId === assetId) return assetSet.assets[index];
    }
    return undefined;
  }

  private static assertNotCancelled(token: SourceFrameBrushCancelToken): void {
    if (token.cancelled) {
      throw new SourceFrameBrushError('CANCELLED', '来源帧笔触已取消');
    }
  }

  private static normalizeWorkerError(error: Error, token: SourceFrameBrushCancelToken,
    fallback: 'TASK_FAILED' | 'VERIFY_FAILED' = 'TASK_FAILED'): SourceFrameBrushError {
    const message = error.message;
    if (token.cancelled || message.indexOf(SOURCE_FRAME_BRUSH_CANCELLED) >= 0 ||
      message.toLowerCase().indexOf('cancel') >= 0) {
      return new SourceFrameBrushError('CANCELLED', '来源帧笔触已取消');
    }
    if (message.indexOf('work limit') >= 0) {
      return new SourceFrameBrushError('INVALID_STROKE', '笔触过长或直径过大，超出本地安全工作量');
    }
    if (message.indexOf('mapping') >= 0 || message.indexOf('outside') >= 0) {
      return new SourceFrameBrushError('INVALID_MAPPING', '来源帧像素映射在处理时失效，未生成结果');
    }
    return new SourceFrameBrushError(fallback, message === '' ? '来源帧像素任务失败' : `来源帧像素任务失败：${message}`);
  }

  private static normalizeError(error: Error, token: SourceFrameBrushCancelToken): SourceFrameBrushError {
    if (token.cancelled || error.message.toLowerCase().indexOf('cancel') >= 0) {
      return new SourceFrameBrushError('CANCELLED', '来源帧笔触已取消');
    }
    return new SourceFrameBrushError('TASK_FAILED', error.message === '' ? '来源帧像素处理失败' : error.message);
  }

  private static emit(handler: SourceFrameBrushProgressHandler | undefined,
    phase: SourceFrameBrushPhase, fraction: number, completed: number, total: number): void {
    if (handler !== undefined) {
      handler({ phase, fraction: Math.max(0, Math.min(1, fraction)), completed, total });
    }
  }

  private static removeIfPresent(path: string): void {
    if (path !== '' && fileIo.accessSync(path)) {
      try { fileIo.unlinkSync(path); } catch (_error) {}
    }
  }
}
