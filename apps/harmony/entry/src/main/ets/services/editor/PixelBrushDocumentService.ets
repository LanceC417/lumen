import { common } from '@kit.AbilityKit';
import { taskpool, util } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { EditorLayer, EditorSession } from '../../models/EditorSession';
import {
  PixelBrushBounds,
  PixelBrushDocumentResult,
  PixelBrushError,
  PixelBrushSessionResult,
  PixelBrushStroke
} from '../../models/PixelBrushContracts';
import { SelectionDescriptor } from '../../models/SelectionContracts';
import { canEditLayerRasterAsset } from './EditorSessionAssetMath';
import { EditorSessionService } from './EditorSessionService';
import {
  firstLocalRepairRoundTripMismatch,
  parseLocalRepairOrientation,
  resolveLocalRepairBaseName,
  resolveLocalRepairOrientedSize
} from './LocalRepairDocumentMath';
import {
  createSolidMask,
  paintBrushStroke,
  RasterBrushPoint,
  RasterBrushStroke
} from './MaskRasterMath';
import {
  compositePixelBrush
} from './PixelBrushMath';
import {
  rasterizeSelectionCoverage,
  RasterSelectionDescriptor,
  validateSelectionDescriptor
} from './SelectionRasterMath';

const PIXEL_BRUSH_CANCELLED_MARKER: string = 'LUMEN_PIXEL_BRUSH_CANCELLED';
const PIXEL_BRUSH_DIRECTORY_NAME: string = 'lumen-assets';
const MAXIMUM_BRUSH_POINTS: number = 20_000;

export type PixelBrushDocumentPhase =
  'opening' | 'decoding' | 'selection' | 'painting' | 'encoding' | 'verifying' | 'committing' | 'complete';

export interface PixelBrushDocumentProgress {
  phase: PixelBrushDocumentPhase;
  fraction: number;
  completed: number;
  total: number;
}

export type PixelBrushDocumentProgressHandler = (progress: PixelBrushDocumentProgress) => void;

export interface PixelBrushDocumentCancelToken {
  cancelled: boolean;
  activeTask?: taskpool.Task;
}

export interface PixelBrushDocumentRequest {
  sourceUri: string;
  stroke: PixelBrushStroke;
  selection?: SelectionDescriptor;
  outputBaseName?: string;
}

export interface PixelBrushLayerRequest {
  stroke: PixelBrushStroke;
  useActiveSelection?: boolean;
  outputBaseName?: string;
}

export interface PixelBrushDocumentProbe {
  width: number;
  height: number;
  pixelCount: number;
}

interface PixelBrushSourceHandle {
  source: image.ImageSource;
  file: fileIo.File;
}

interface DecodedPixelBrushSource {
  pixels: Uint8Array;
  width: number;
  height: number;
}

class PixelBrushWorkerResult {
  pixels: ArrayBuffer;
  affectedPixelCount: number;
  hasBounds: boolean;
  left: number;
  top: number;
  right: number;
  bottom: number;

  constructor(payload: ArrayBuffer, affectedPixelCount: number, hasBounds: boolean,
    left: number, top: number, right: number, bottom: number) {
    this.pixels = payload;
    this.affectedPixelCount = affectedPixelCount;
    this.hasBounds = hasBounds;
    this.left = left;
    this.top = top;
    this.right = right;
    this.bottom = bottom;
  }
}

@Concurrent
function pixelBrushWorker(
  sourceBuffer: ArrayBuffer,
  width: number,
  height: number,
  flattenedPoints: number[],
  radius: number,
  hardness: number,
  flow: number,
  mode: string,
  red: number,
  green: number,
  blue: number,
  alpha: number,
  selectionJson: string
): ArrayBuffer {
  const cancelledMarker = 'LUMEN_PIXEL_BRUSH_CANCELLED';
  if (flattenedPoints.length === 0 || flattenedPoints.length % 3 !== 0) {
    throw new Error('画笔笔迹数据无效');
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
  const rasterStroke: RasterBrushStroke = {
    points,
    radius,
    hardness,
    flow,
    erase: false
  };
  const strokeCoverage = paintBrushStroke(
    createSolidMask(width, height, 0),
    width,
    height,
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
  const result = compositePixelBrush(
    new Uint8Array(sourceBuffer),
    width,
    height,
    strokeCoverage,
    selectionCoverage,
    mode === 'erase' ? 'erase' : 'paint',
    { red, green, blue, alpha }
  );
  const output = new ArrayBuffer(result.pixels.byteLength + 32);
  const header = new DataView(output, 0, 32);
  header.setInt32(0, 0x50425231, true);
  header.setInt32(4, result.pixels.byteLength, true);
  header.setInt32(8, result.affectedPixelCount, true);
  header.setInt32(12, result.bounds === undefined ? 0 : 1, true);
  header.setInt32(16, result.bounds === undefined ? 0 : result.bounds.left, true);
  header.setInt32(20, result.bounds === undefined ? 0 : result.bounds.top, true);
  header.setInt32(24, result.bounds === undefined ? 0 : result.bounds.right, true);
  header.setInt32(28, result.bounds === undefined ? 0 : result.bounds.bottom, true);
  new Uint8Array(output, 32).set(result.pixels);
  return output;
}

@Concurrent
function pixelBrushVerifyWorker(
  expected: ArrayBuffer,
  actual: ArrayBuffer,
  decodedPremultiplied: boolean
): number {
  const cancelledMarker = 'LUMEN_PIXEL_BRUSH_CANCELLED';
  return firstLocalRepairRoundTripMismatch(
    new Uint8Array(expected),
    new Uint8Array(actual),
    decodedPremultiplied,
    (completed: number, total: number): void => {
      if (taskpool.Task.isCanceled()) {
        throw new Error(cancelledMarker);
      }
      taskpool.Task.sendData(3, completed, total);
    }
  );
}

/**
 * 画笔/橡皮完整像素链路：源图只读解码、TaskPool 压感笔触、选区限制、全新 PNG、
 * 全量复解码语义校验和原子提交。任何失败都不会覆盖原资产或留下可引用半成品。
 */
export class PixelBrushDocumentService {
  static createCancelToken(): PixelBrushDocumentCancelToken {
    return { cancelled: false };
  }

  static cancel(token: PixelBrushDocumentCancelToken): void {
    token.cancelled = true;
    if (token.activeTask !== undefined) {
      try {
        taskpool.cancel(token.activeTask);
      } catch (_error) {
      }
    }
  }

  static async probeUri(sourceUri: string): Promise<PixelBrushDocumentProbe> {
    const handle = PixelBrushDocumentService.openSource(sourceUri);
    try {
      const info = await handle.source.getImageInfo(0);
      const orientation = parseLocalRepairOrientation(await PixelBrushDocumentService.readOrientation(handle.source));
      return resolveLocalRepairOrientedSize(info.size.width, info.size.height, orientation);
    } catch (error) {
      throw PixelBrushDocumentService.decodeError(error as Error);
    } finally {
      await PixelBrushDocumentService.closeSource(handle);
    }
  }

  static async applyToSelectedLayer(
    context: common.Context,
    session: EditorSession,
    request: PixelBrushLayerRequest,
    token?: PixelBrushDocumentCancelToken,
    progressHandler?: PixelBrushDocumentProgressHandler
  ): Promise<PixelBrushSessionResult> {
    const layer = PixelBrushDocumentService.selectedLayer(session);
    if (!canEditLayerRasterAsset(layer.type, layer.locked, layer.assetUri)) {
      throw new PixelBrushError('INVALID_LAYER', '画笔和橡皮只能作用于未锁定的本地像素图层');
    }
    const useSelection = request.useActiveSelection !== false;
    const selection = useSelection ? session.document.selection : undefined;
    if (selection !== undefined && selection.targetLayerId !== layer.id) {
      throw new PixelBrushError('SELECTION_MISMATCH', '当前活动选区属于另一个图层，请清除选区或切回目标图层');
    }
    const result = await PixelBrushDocumentService.paintUri(context, {
      sourceUri: layer.assetUri,
      stroke: request.stroke,
      selection,
      outputBaseName: request.outputBaseName === undefined ? layer.name : request.outputBaseName
    }, token, progressHandler);
    const nextSession = EditorSessionService.replaceLayerRasterAsset(session, layer.id, result.assetUri);
    if (nextSession === session ||
      nextSession.document.layers.find((item: EditorLayer): boolean => item.id === layer.id)?.assetUri !== result.assetUri) {
      PixelBrushDocumentService.removeIfPresent(result.assetUri);
      throw new PixelBrushError('COMMIT_FAILED', '画笔像素已经生成，但无法安全挂接回目标图层');
    }
    return { session: nextSession, layerId: layer.id, documentResult: result };
  }

  static async paintUri(
    context: common.Context,
    request: PixelBrushDocumentRequest,
    token?: PixelBrushDocumentCancelToken,
    progressHandler?: PixelBrushDocumentProgressHandler
  ): Promise<PixelBrushDocumentResult> {
    PixelBrushDocumentService.validateRequest(request);
    const activeToken = token === undefined ? PixelBrushDocumentService.createCancelToken() : token;
    PixelBrushDocumentService.assertNotCancelled(activeToken);
    if (activeToken.activeTask !== undefined) {
      throw new PixelBrushError('TASK_FAILED', '同一取消令牌不能同时执行多个像素笔触');
    }
    let temporaryPath = '';
    let finalPath = '';
    let committed = false;
    try {
      PixelBrushDocumentService.emit(progressHandler, 'opening', 0.02, 0, 1);
      const decoded = await PixelBrushDocumentService.decodeSource(request.sourceUri, activeToken, progressHandler);
      if (request.selection !== undefined) {
        try {
          validateSelectionDescriptor(request.selection);
        } catch (error) {
          throw new PixelBrushError('SELECTION_MISMATCH', `活动选区无效：${(error as Error).message}`);
        }
        if (request.selection.width !== decoded.width || request.selection.height !== decoded.height) {
          throw new PixelBrushError(
            'SELECTION_MISMATCH',
            `活动选区为 ${request.selection.width} × ${request.selection.height}，目标像素层为 ` +
            `${decoded.width} × ${decoded.height}`
          );
        }
      }
      const workerResult = await PixelBrushDocumentService.executePaintTask(
        decoded, request, activeToken, progressHandler
      );
      if (workerResult.affectedPixelCount === 0) {
        throw new PixelBrushError('NO_PIXELS_CHANGED', '笔触没有改变任何像素，请检查选区、颜色、流量或落点');
      }
      PixelBrushDocumentService.assertNotCancelled(activeToken);
      const paths = PixelBrushDocumentService.outputPaths(context, request);
      temporaryPath = paths[0];
      finalPath = paths[1];
      PixelBrushDocumentService.emit(progressHandler, 'encoding', 0.80, 0, 1);
      await PixelBrushDocumentService.writePng(
        temporaryPath,
        new Uint8Array(workerResult.pixels),
        decoded.width,
        decoded.height
      );
      PixelBrushDocumentService.emit(progressHandler, 'encoding', 0.87, 1, 1);
      await PixelBrushDocumentService.verifyPng(
        temporaryPath,
        workerResult.pixels,
        decoded.width,
        decoded.height,
        activeToken,
        progressHandler
      );
      PixelBrushDocumentService.assertNotCancelled(activeToken);
      PixelBrushDocumentService.emit(progressHandler, 'committing', 0.98, 0, 1);
      fileIo.moveFileSync(temporaryPath, finalPath, 0);
      temporaryPath = '';
      committed = true;
      const stat = fileIo.statSync(finalPath);
      if (stat.size <= 0) {
        throw new PixelBrushError('COMMIT_FAILED', '画笔 PNG 原子提交后为空');
      }
      PixelBrushDocumentService.emit(progressHandler, 'complete', 1, 1, 1);
      const bounds: PixelBrushBounds | undefined = workerResult.hasBounds ? {
        left: workerResult.left,
        top: workerResult.top,
        right: workerResult.right,
        bottom: workerResult.bottom
      } : undefined;
      return {
        sourceUri: request.sourceUri.trim(),
        assetUri: finalPath,
        width: decoded.width,
        height: decoded.height,
        affectedPixelCount: workerResult.affectedPixelCount,
        bounds,
        outputBytes: stat.size,
        mode: request.stroke.mode,
        selectionApplied: request.selection !== undefined,
        format: 'PNG',
        execution: 'TASK_POOL',
        verification: 'FULL_RGBA_SEMANTIC'
      };
    } catch (error) {
      PixelBrushDocumentService.removeIfPresent(temporaryPath);
      if (committed) {
        PixelBrushDocumentService.removeIfPresent(finalPath);
      }
      if ((error as PixelBrushError).code !== undefined) {
        throw error as PixelBrushError;
      }
      throw PixelBrushDocumentService.normalizeError(error as Error, activeToken);
    } finally {
      activeToken.activeTask = undefined;
    }
  }

  private static async executePaintTask(
    decoded: DecodedPixelBrushSource,
    request: PixelBrushDocumentRequest,
    token: PixelBrushDocumentCancelToken,
    progressHandler?: PixelBrushDocumentProgressHandler
  ): Promise<PixelBrushWorkerResult> {
    const flattenedPoints: number[] = [];
    for (let index = 0; index < request.stroke.points.length; index += 1) {
      flattenedPoints.push(
        request.stroke.points[index].x,
        request.stroke.points[index].y,
        request.stroke.points[index].pressure
      );
    }
    const selectionJson = request.selection === undefined ? '' : JSON.stringify(request.selection);
    const task = new taskpool.Task(
      'lumen-pixel-brush',
      pixelBrushWorker,
      decoded.pixels.buffer,
      decoded.width,
      decoded.height,
      flattenedPoints,
      request.stroke.radius,
      request.stroke.hardness,
      request.stroke.flow,
      request.stroke.mode,
      request.stroke.color.red,
      request.stroke.color.green,
      request.stroke.color.blue,
      request.stroke.color.alpha,
      selectionJson
    );
    try {
      task.setTransferList([decoded.pixels.buffer]);
    } catch (error) {
      throw new PixelBrushError('TASK_FAILED', `无法转移源像素缓冲区：${(error as Error).message}`);
    }
    task.onReceiveData((phase: number, completed: number, total: number): void => {
      const ratio = total <= 0 ? 0 : Math.max(0, Math.min(1, completed / total));
      if (phase === 1) {
        PixelBrushDocumentService.emit(progressHandler, 'selection', 0.18 + ratio * 0.18, completed, total);
      } else {
        PixelBrushDocumentService.emit(progressHandler, 'painting', 0.36 + ratio * 0.38, completed, total);
      }
    });
    token.activeTask = task;
    try {
      PixelBrushDocumentService.assertNotCancelled(token);
      const payload = await taskpool.execute(task, taskpool.Priority.HIGH) as ArrayBuffer;
      PixelBrushDocumentService.assertNotCancelled(token);
      PixelBrushDocumentService.emit(progressHandler, 'painting', 0.76, 1, 1);
      return PixelBrushDocumentService.decodeWorkerResult(payload, decoded.width, decoded.height);
    } catch (error) {
      throw PixelBrushDocumentService.normalizeWorkerError(error as Error, token);
    } finally {
      task.onReceiveData();
      if (token.activeTask === task) {
        token.activeTask = undefined;
      }
    }
  }

  private static decodeWorkerResult(payload: ArrayBuffer, width: number, height: number): PixelBrushWorkerResult {
    const expectedLength = width * height * 4;
    if (payload.byteLength !== expectedLength + 32) {
      throw new PixelBrushError('TASK_FAILED', '像素笔触任务返回了错误长度的载荷', false);
    }
    const header = new DataView(payload, 0, 32);
    if (header.getInt32(0, true) !== 0x50425231 || header.getInt32(4, true) !== expectedLength) {
      throw new PixelBrushError('TASK_FAILED', '像素笔触任务返回了无效载荷头', false);
    }
    const pixels = new ArrayBuffer(expectedLength);
    new Uint8Array(pixels).set(new Uint8Array(payload, 32, expectedLength));
    return new PixelBrushWorkerResult(
      pixels,
      header.getInt32(8, true),
      header.getInt32(12, true) === 1,
      header.getInt32(16, true),
      header.getInt32(20, true),
      header.getInt32(24, true),
      header.getInt32(28, true)
    );
  }

  private static async decodeSource(
    uri: string,
    token: PixelBrushDocumentCancelToken,
    progressHandler?: PixelBrushDocumentProgressHandler
  ): Promise<DecodedPixelBrushSource> {
    const handle = PixelBrushDocumentService.openSource(uri);
    let pixelMap: image.PixelMap | undefined = undefined;
    try {
      PixelBrushDocumentService.assertNotCancelled(token);
      const info = await handle.source.getImageInfo(0);
      const orientation = parseLocalRepairOrientation(await PixelBrushDocumentService.readOrientation(handle.source));
      const oriented = resolveLocalRepairOrientedSize(info.size.width, info.size.height, orientation);
      PixelBrushDocumentService.emit(progressHandler, 'decoding', 0.07, 0, 1);
      pixelMap = await handle.source.createPixelMap({
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: true
      });
      await PixelBrushDocumentService.applyOrientation(pixelMap, orientation);
      const decodedInfo = await pixelMap.getImageInfo();
      if (decodedInfo.size.width !== oriented.width || decodedInfo.size.height !== oriented.height) {
        throw new PixelBrushError('SOURCE_DECODE_FAILED', '源图 EXIF 复位后的像素尺寸不一致');
      }
      const buffer = new ArrayBuffer(oriented.pixelCount * 4);
      await pixelMap.readPixelsToBuffer(buffer);
      PixelBrushDocumentService.assertNotCancelled(token);
      PixelBrushDocumentService.emit(progressHandler, 'decoding', 0.16, 1, 1);
      return { pixels: new Uint8Array(buffer), width: oriented.width, height: oriented.height };
    } catch (error) {
      if ((error as PixelBrushError).code !== undefined) {
        throw error as PixelBrushError;
      }
      throw PixelBrushDocumentService.decodeError(error as Error);
    } finally {
      if (pixelMap !== undefined) {
        try {
          await pixelMap.release();
        } catch (_error) {
        }
      }
      await PixelBrushDocumentService.closeSource(handle);
    }
  }

  private static async writePng(path: string, pixels: Uint8Array, width: number, height: number): Promise<void> {
    let pixelMap: image.PixelMap | undefined = undefined;
    let packer: image.ImagePacker | undefined = undefined;
    let target: fileIo.File | undefined = undefined;
    try {
      pixelMap = await image.createPixelMap(pixels.buffer, {
        size: { width, height },
        srcPixelFormat: image.PixelMapFormat.RGBA_8888,
        pixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: false,
        alphaType: image.AlphaType.UNPREMUL
      });
      target = fileIo.openSync(path, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      packer = image.createImagePacker();
      await packer.packToFile(pixelMap, target.fd, { format: 'image/png', quality: 100 });
      fileIo.fsyncSync(target.fd);
      if (fileIo.statSync(target.fd).size <= 0) {
        throw new PixelBrushError('ENCODE_FAILED', 'PNG 编码器返回了空文件');
      }
    } catch (error) {
      if ((error as PixelBrushError).code !== undefined) {
        throw error as PixelBrushError;
      }
      throw new PixelBrushError('ENCODE_FAILED', `无法编码画笔 PNG：${(error as Error).message}`);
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

  private static async verifyPng(
    path: string,
    expected: ArrayBuffer,
    width: number,
    height: number,
    token: PixelBrushDocumentCancelToken,
    progressHandler?: PixelBrushDocumentProgressHandler
  ): Promise<void> {
    PixelBrushDocumentService.emit(progressHandler, 'verifying', 0.89, 0, 1);
    const handle = PixelBrushDocumentService.openSource(path);
    let pixelMap: image.PixelMap | undefined = undefined;
    let actual: ArrayBuffer | undefined = undefined;
    let decodedPremultiplied = false;
    try {
      pixelMap = await handle.source.createPixelMap({
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: false
      });
      const info = await pixelMap.getImageInfo();
      if (info.size.width !== width || info.size.height !== height) {
        throw new PixelBrushError('VERIFY_FAILED', '画笔 PNG 复解码尺寸不一致');
      }
      decodedPremultiplied = info.alphaType === image.AlphaType.PREMUL;
      actual = new ArrayBuffer(width * height * 4);
      await pixelMap.readPixelsToBuffer(actual);
    } catch (error) {
      if ((error as PixelBrushError).code !== undefined) {
        throw error as PixelBrushError;
      }
      throw new PixelBrushError('VERIFY_FAILED', `画笔 PNG 无法完整复解码：${(error as Error).message}`);
    } finally {
      if (pixelMap !== undefined) {
        try {
          await pixelMap.release();
        } catch (_error) {
        }
      }
      await PixelBrushDocumentService.closeSource(handle);
    }
    if (actual === undefined) {
      throw new PixelBrushError('VERIFY_FAILED', '画笔 PNG 没有返回复解码像素');
    }
    const task = new taskpool.Task('lumen-pixel-brush-verify', pixelBrushVerifyWorker,
      expected, actual, decodedPremultiplied);
    try {
      task.setTransferList([expected, actual]);
    } catch (error) {
      throw new PixelBrushError('TASK_FAILED', `无法转移验证像素：${(error as Error).message}`);
    }
    task.onReceiveData((_phase: number, completed: number, total: number): void => {
      const ratio = total <= 0 ? 0 : Math.max(0, Math.min(1, completed / total));
      PixelBrushDocumentService.emit(progressHandler, 'verifying', 0.90 + ratio * 0.07, completed, total);
    });
    token.activeTask = task;
    try {
      const mismatch = await taskpool.execute(task, taskpool.Priority.HIGH) as number;
      PixelBrushDocumentService.assertNotCancelled(token);
      if (mismatch !== 0) {
        throw new PixelBrushError('VERIFY_FAILED', `画笔 PNG 复解码像素在字节 ${mismatch} 处不一致`);
      }
      PixelBrushDocumentService.emit(progressHandler, 'verifying', 0.97, 1, 1);
    } catch (error) {
      if ((error as PixelBrushError).code !== undefined) {
        throw error as PixelBrushError;
      }
      throw PixelBrushDocumentService.normalizeWorkerError(error as Error, token, 'VERIFY_FAILED');
    } finally {
      task.onReceiveData();
      if (token.activeTask === task) {
        token.activeTask = undefined;
      }
    }
  }

  private static validateRequest(request: PixelBrushDocumentRequest): void {
    if (request.sourceUri.trim() === '' || request.stroke.points.length === 0 ||
      request.stroke.points.length > MAXIMUM_BRUSH_POINTS ||
      (request.stroke.mode !== 'paint' && request.stroke.mode !== 'erase') ||
      !Number.isFinite(request.stroke.radius) || request.stroke.radius <= 0 ||
      !Number.isFinite(request.stroke.hardness) || request.stroke.hardness < 0 || request.stroke.hardness > 1 ||
      !Number.isFinite(request.stroke.flow) || request.stroke.flow <= 0 || request.stroke.flow > 1) {
      throw new PixelBrushError('INVALID_STROKE', '画笔模式、采样点、半径、硬度或流量无效');
    }
    const color = request.stroke.color;
    if (!PixelBrushDocumentService.isByte(color.red) || !PixelBrushDocumentService.isByte(color.green) ||
      !PixelBrushDocumentService.isByte(color.blue) || !PixelBrushDocumentService.isByte(color.alpha)) {
      throw new PixelBrushError('INVALID_STROKE', '画笔颜色通道必须是 0 到 255 的整数');
    }
    for (let index = 0; index < request.stroke.points.length; index += 1) {
      const point = request.stroke.points[index];
      if (!Number.isFinite(point.x) || !Number.isFinite(point.y) || !Number.isFinite(point.pressure) ||
        point.pressure < 0 || point.pressure > 1) {
        throw new PixelBrushError('INVALID_STROKE', '画笔采样点坐标或压感无效');
      }
    }
  }

  private static selectedLayer(session: EditorSession): EditorLayer {
    for (let index = 0; index < session.document.layers.length; index += 1) {
      if (session.document.layers[index].id === session.selectedLayerId) {
        return session.document.layers[index];
      }
    }
    throw new PixelBrushError('INVALID_LAYER', '请先选择一个像素图层');
  }

  private static outputPaths(context: common.Context, request: PixelBrushDocumentRequest): string[] {
    const directory = `${context.filesDir}/${PIXEL_BRUSH_DIRECTORY_NAME}`;
    if (!fileIo.accessSync(directory)) {
      fileIo.mkdirSync(directory);
    }
    const base = resolveLocalRepairBaseName(request.outputBaseName, request.sourceUri);
    const id = util.generateRandomUUID();
    const finalPath = `${directory}/${base}-${request.stroke.mode}-${Date.now()}-${id}.png`;
    return [`${finalPath}.tmp-${id}.png`, finalPath];
  }

  private static openSource(uri: string): PixelBrushSourceHandle {
    if (uri.trim() === '') {
      throw new PixelBrushError('SOURCE_MISSING', '像素图层没有可读取的本地资产');
    }
    let opened: fileIo.File | undefined = undefined;
    try {
      opened = fileIo.openSync(uri.trim(), fileIo.OpenMode.READ_ONLY);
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
      if ((error as PixelBrushError).code !== undefined) {
        throw error as PixelBrushError;
      }
      throw new PixelBrushError('SOURCE_MISSING', `无法打开像素图层：${(error as Error).message}`);
    }
  }

  private static async closeSource(handle: PixelBrushSourceHandle): Promise<void> {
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

  private static decodeError(error: Error): PixelBrushError {
    if ((error as PixelBrushError).code !== undefined) {
      return error as PixelBrushError;
    }
    try {
      const lower = error.message.toLowerCase();
      if (lower.indexOf('limit') >= 0 || lower.indexOf('exceed') >= 0) {
        return new PixelBrushError('PIXEL_LIMIT_EXCEEDED', '像素图层尺寸超出本地画笔处理上限');
      }
    } catch (_error) {
    }
    return new PixelBrushError(
      'SOURCE_DECODE_FAILED',
      error.message === '' ? '无法解码像素图层' : `无法解码像素图层：${error.message}`
    );
  }

  private static normalizeWorkerError(
    error: Error,
    token: PixelBrushDocumentCancelToken,
    fallbackCode: 'TASK_FAILED' | 'VERIFY_FAILED' = 'TASK_FAILED'
  ): PixelBrushError {
    const message = error.message;
    if (token.cancelled || message.indexOf(PIXEL_BRUSH_CANCELLED_MARKER) >= 0 ||
      message.toLowerCase().indexOf('cancel') >= 0) {
      return new PixelBrushError('CANCELLED', '像素笔触已取消');
    }
    if (message.indexOf('work limit') >= 0) {
      return new PixelBrushError('INVALID_STROKE', '笔触过长或笔刷过大，超出有界像素工作量');
    }
    return new PixelBrushError(fallbackCode, message === '' ? '像素笔触任务失败' : `像素笔触任务失败：${message}`);
  }

  private static normalizeError(error: Error, token: PixelBrushDocumentCancelToken): PixelBrushError {
    if (token.cancelled || error.message.toLowerCase().indexOf('cancel') >= 0) {
      return new PixelBrushError('CANCELLED', '像素笔触已取消');
    }
    return new PixelBrushError('TASK_FAILED', error.message === '' ? '像素笔触失败' : error.message);
  }

  private static assertNotCancelled(token: PixelBrushDocumentCancelToken): void {
    if (token.cancelled) {
      throw new PixelBrushError('CANCELLED', '像素笔触已取消');
    }
  }

  private static emit(
    handler: PixelBrushDocumentProgressHandler | undefined,
    phase: PixelBrushDocumentPhase,
    fraction: number,
    completed: number,
    total: number
  ): void {
    if (handler !== undefined) {
      handler({ phase, fraction: Math.max(0, Math.min(1, fraction)), completed, total });
    }
  }

  private static isByte(value: number): boolean {
    return Number.isInteger(value) && value >= 0 && value <= 255;
  }

  private static removeIfPresent(path: string): void {
    if (path !== '' && fileIo.accessSync(path)) {
      try {
        fileIo.unlinkSync(path);
      } catch (_error) {
      }
    }
  }
}
