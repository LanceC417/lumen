import { common } from '@kit.AbilityKit';
import { taskpool, util } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import {
  createLocalRepairDocumentPaths,
  firstLocalRepairRoundTripMismatch,
  LOCAL_REPAIR_DOCUMENT_MAXIMUM_EDGE,
  LOCAL_REPAIR_DOCUMENT_MAXIMUM_PIXELS,
  LocalRepairDocumentPaths,
  parseLocalRepairOrientation,
  resolveLocalRepairBaseName,
  resolveLocalRepairOrientedSize,
  validateLocalRepairDocumentSize
} from './LocalRepairDocumentMath';
import {
  LOCAL_REPAIR_MAXIMUM_HEAL_PIXELS,
  LOCAL_REPAIR_MAXIMUM_WORKING_BYTES,
  LocalRepairBounds,
  LocalRepairMode,
  LocalRepairPointInput,
  LocalRepairStroke,
  LocalRepairStrokeInput,
  normalizeLocalRepairStroke,
  repairRgba8888,
  unpremultiplyLocalRepairRgba8888
} from './LocalRepairMath';

const WORKER_CANCELLED_MARKER: string = 'LUMEN_LOCAL_REPAIR_TASK_CANCELLED';

export type LocalRepairDocumentPhase =
  'opening' | 'decoding' | 'repairing' | 'encoding' | 'verifying' | 'committing' | 'complete';

export interface LocalRepairDocumentRequest {
  sourceUri: string;
  stroke: LocalRepairStrokeInput;
  outputBaseName?: string;
}

export interface LocalRepairDocumentProgress {
  phase: LocalRepairDocumentPhase;
  fraction: number;
  completed: number;
  total: number;
}

export type LocalRepairDocumentProgressHandler = (progress: LocalRepairDocumentProgress) => void;

export interface LocalRepairDocumentCancelToken {
  cancelled: boolean;
  activeTask?: taskpool.Task;
}

export interface LocalRepairDocumentResult {
  uri: string;
  sourceUri: string;
  width: number;
  height: number;
  pixelCount: number;
  affectedPixelCount: number;
  bounds?: LocalRepairBounds;
  stroke: LocalRepairStroke;
  format: 'PNG';
  outputBytes: number;
  verification: 'FULL_RGBA_SEMANTIC';
  execution: 'TASK_POOL';
}

export interface LocalRepairDocumentProbe {
  width: number;
  height: number;
  pixelCount: number;
}

export interface LocalRepairDocumentCapability {
  input: string;
  output: string;
  maximumPixels: number;
  maximumEdge: number;
  maximumHealPixels: number;
  maximumWorkingBytes: number;
  preservesInput: boolean;
  atomicCommit: boolean;
  fullDecodeVerification: boolean;
  taskPoolRepair: boolean;
  taskPoolVerification: boolean;
  progressAndCancellation: boolean;
}

interface LocalRepairSourceHandle {
  source: image.ImageSource;
  file?: fileIo.File;
}

interface DecodedRepairSource {
  pixels: Uint8Array;
  width: number;
  height: number;
  premultiplied: boolean;
}

class LocalRepairWorkerResult {
  pixels: ArrayBuffer;
  affectedPixelCount: number;
  hasBounds: boolean;
  left: number;
  top: number;
  right: number;
  bottom: number;

  constructor(
    pixels: ArrayBuffer,
    affectedPixelCount: number,
    hasBounds: boolean,
    left: number,
    top: number,
    right: number,
    bottom: number
  ) {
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
function localRepairDocumentWorker(
  buffer: ArrayBuffer,
  width: number,
  height: number,
  mode: string,
  flattenedPoints: number[],
  radius: number,
  hardness: number,
  opacity: number,
  sourceOffsetX: number,
  sourceOffsetY: number,
  sourcePremultiplied: boolean
): ArrayBuffer {
  if (flattenedPoints.length === 0 || flattenedPoints.length % 3 !== 0) {
    throw new Error('局部修复笔迹数据无效');
  }
  const points: LocalRepairPointInput[] = [];
  for (let index = 0; index < flattenedPoints.length; index += 3) {
    points.push({
      x: flattenedPoints[index],
      y: flattenedPoints[index + 1],
      pressure: flattenedPoints[index + 2]
    });
  }
  const sourcePixels = new Uint8Array(buffer);
  if (sourcePremultiplied) {
    // 只转换已转移给工作线程的独占副本，不改写原片，也不在 UI 线程扫描整图。
    unpremultiplyLocalRepairRgba8888(sourcePixels, (): void => {
      if (taskpool.Task.isCanceled()) {
        throw new Error('LUMEN_LOCAL_REPAIR_TASK_CANCELLED');
      }
    });
  }
  let checkpointCount = 0;
  const result = repairRgba8888(sourcePixels, width, height, {
    mode: mode === 'heal' ? 'heal' : 'clone',
    points,
    radius,
    hardness,
    opacity,
    sourceOffsetX,
    sourceOffsetY
  }, (completed: number, total: number): void => {
    if (taskpool.Task.isCanceled()) {
      throw new Error('LUMEN_LOCAL_REPAIR_TASK_CANCELLED');
    }
    checkpointCount += 1;
    if (checkpointCount % 4 === 0) {
      taskpool.Task.sendData(completed, total);
    }
  });
  if (taskpool.Task.isCanceled()) {
    throw new Error('LUMEN_LOCAL_REPAIR_TASK_CANCELLED');
  }
  // TaskPool 对 ArrayBuffer 有明确的可序列化/可转移合同；32 字节头避免返回自定义类。
  const outputBuffer = new ArrayBuffer(result.pixels.byteLength + 32);
  const header = new DataView(outputBuffer, 0, 32);
  header.setInt32(0, 0x4C525057, true);
  header.setInt32(4, result.pixels.byteLength, true);
  header.setInt32(8, result.affectedPixelCount, true);
  header.setInt32(12, result.bounds === undefined ? 0 : 1, true);
  header.setInt32(16, result.bounds === undefined ? 0 : result.bounds.left, true);
  header.setInt32(20, result.bounds === undefined ? 0 : result.bounds.top, true);
  header.setInt32(24, result.bounds === undefined ? 0 : result.bounds.right, true);
  header.setInt32(28, result.bounds === undefined ? 0 : result.bounds.bottom, true);
  new Uint8Array(outputBuffer, 32).set(result.pixels);
  return outputBuffer;
}

@Concurrent
function localRepairRoundTripWorker(
  expectedBuffer: ArrayBuffer,
  actualBuffer: ArrayBuffer,
  decodedPremultiplied: boolean
): number {
  const mismatch = firstLocalRepairRoundTripMismatch(
    new Uint8Array(expectedBuffer),
    new Uint8Array(actualBuffer),
    decodedPremultiplied,
    (completed: number, total: number): void => {
      if (taskpool.Task.isCanceled()) {
        throw new Error('LUMEN_LOCAL_REPAIR_TASK_CANCELLED');
      }
      taskpool.Task.sendData(completed, total);
    }
  );
  if (taskpool.Task.isCanceled()) {
    throw new Error('LUMEN_LOCAL_REPAIR_TASK_CANCELLED');
  }
  return mismatch;
}

export class LocalRepairDocumentError extends Error {
  code: string;
  recoverable: boolean;

  constructor(code: string, message: string, recoverable: boolean = true) {
    super(message);
    this.name = 'LocalRepairDocumentError';
    this.code = code;
    this.recoverable = recoverable;
  }
}

/**
 * 本地 URI 的完整局部修复链路：ImageKit RGBA 解码、TaskPool 像素计算、同目录临时 PNG、
 * 全量复解码语义比对，再原子移动到 filesDir。输入文件永不覆盖。
 */
export class LocalRepairDocumentService {
  static getCapability(): LocalRepairDocumentCapability {
    return {
      input: 'LOCAL_URI_IMAGEKIT_RGBA_8888',
      output: 'PNG_RGBA_8888',
      maximumPixels: LOCAL_REPAIR_DOCUMENT_MAXIMUM_PIXELS,
      maximumEdge: LOCAL_REPAIR_DOCUMENT_MAXIMUM_EDGE,
      maximumHealPixels: LOCAL_REPAIR_MAXIMUM_HEAL_PIXELS,
      maximumWorkingBytes: LOCAL_REPAIR_MAXIMUM_WORKING_BYTES,
      preservesInput: true,
      atomicCommit: true,
      fullDecodeVerification: true,
      taskPoolRepair: true,
      taskPoolVerification: true,
      progressAndCancellation: true
    };
  }

  static createCancelToken(): LocalRepairDocumentCancelToken {
    return { cancelled: false };
  }

  static cancel(token: LocalRepairDocumentCancelToken): void {
    token.cancelled = true;
    if (token.activeTask !== undefined) {
      try {
        taskpool.cancel(token.activeTask);
      } catch (_error) {
      }
    }
  }

  /**
   * 只读取图像头与 EXIF 方向，不创建 PixelMap，也不分配整张 RGBA 缓冲区。
   */
  static async probeUri(sourceUri: string): Promise<LocalRepairDocumentProbe> {
    const normalizedSourceUri = LocalRepairDocumentService.validateLocalSourceUri(sourceUri);
    const handle = LocalRepairDocumentService.openSource(normalizedSourceUri);
    try {
      const sourceInfo = await handle.source.getImageInfo(0);
      validateLocalRepairDocumentSize(sourceInfo.size.width, sourceInfo.size.height);
      const orientation = parseLocalRepairOrientation(await LocalRepairDocumentService.readOrientation(handle.source));
      return resolveLocalRepairOrientedSize(sourceInfo.size.width, sourceInfo.size.height, orientation);
    } catch (error) {
      if ((error as LocalRepairDocumentError).code !== undefined) {
        throw error as LocalRepairDocumentError;
      }
      throw LocalRepairDocumentService.normalizeDecodeError(error as Error);
    } finally {
      await LocalRepairDocumentService.closeSource(handle);
    }
  }

  static async repairUri(
    context: common.Context,
    request: LocalRepairDocumentRequest,
    token?: LocalRepairDocumentCancelToken,
    progressHandler?: LocalRepairDocumentProgressHandler
  ): Promise<LocalRepairDocumentResult> {
    const activeToken = token === undefined ? LocalRepairDocumentService.createCancelToken() : token;
    LocalRepairDocumentService.validateRequest(context, request, activeToken);
    let finalPath = '';
    let temporaryPath = '';
    let committed = false;
    try {
      const sourceUri = request.sourceUri.trim();
      LocalRepairDocumentService.emitProgress(progressHandler, 'opening', 0.02, 0, 1);
      const decoded = await LocalRepairDocumentService.decodeSource(sourceUri, activeToken, progressHandler);
      LocalRepairDocumentService.assertNotCancelled(activeToken);
      const normalizedStroke = normalizeLocalRepairStroke(request.stroke, decoded.width, decoded.height);

      const repaired = await LocalRepairDocumentService.executeRepairTask(
        decoded,
        normalizedStroke,
        activeToken,
        progressHandler
      );
      LocalRepairDocumentService.assertNotCancelled(activeToken);

      const paths = LocalRepairDocumentService.prepareOutputPaths(context, request, sourceUri);
      finalPath = paths.finalPath;
      temporaryPath = paths.temporaryPath;
      LocalRepairDocumentService.emitProgress(progressHandler, 'encoding', 0.78, 0, 1);
      await LocalRepairDocumentService.writePng(
        temporaryPath,
        new Uint8Array(repaired.pixels),
        decoded.width,
        decoded.height
      );
      LocalRepairDocumentService.assertNotCancelled(activeToken);
      LocalRepairDocumentService.emitProgress(progressHandler, 'encoding', 0.86, 1, 1);

      await LocalRepairDocumentService.verifyPng(
        temporaryPath,
        repaired.pixels,
        decoded.width,
        decoded.height,
        activeToken,
        progressHandler
      );
      LocalRepairDocumentService.assertNotCancelled(activeToken);
      LocalRepairDocumentService.emitProgress(progressHandler, 'committing', 0.98, 0, 1);
      fileIo.moveFileSync(temporaryPath, finalPath, 0);
      temporaryPath = '';
      committed = true;
      const stat = fileIo.statSync(finalPath);
      if (stat.size <= 0) {
        throw new LocalRepairDocumentError('COMMIT_FAILED', '局部修复 PNG 原子提交后为空', true);
      }
      LocalRepairDocumentService.emitProgress(progressHandler, 'complete', 1, 1, 1);
      return {
        uri: finalPath,
        sourceUri,
        width: decoded.width,
        height: decoded.height,
        pixelCount: decoded.width * decoded.height,
        affectedPixelCount: repaired.affectedPixelCount,
        bounds: repaired.hasBounds ? {
          left: repaired.left,
          top: repaired.top,
          right: repaired.right,
          bottom: repaired.bottom
        } : undefined,
        stroke: normalizedStroke,
        format: 'PNG',
        outputBytes: stat.size,
        verification: 'FULL_RGBA_SEMANTIC',
        execution: 'TASK_POOL'
      };
    } catch (error) {
      LocalRepairDocumentService.removeFileIfPresent(temporaryPath);
      if (committed) {
        LocalRepairDocumentService.removeFileIfPresent(finalPath);
      }
      if ((error as LocalRepairDocumentError).code !== undefined) {
        throw error as LocalRepairDocumentError;
      }
      throw LocalRepairDocumentService.normalizeError(error as Error, activeToken);
    } finally {
      activeToken.activeTask = undefined;
    }
  }

  private static async decodeSource(
    sourceUri: string,
    token: LocalRepairDocumentCancelToken,
    progressHandler?: LocalRepairDocumentProgressHandler
  ): Promise<DecodedRepairSource> {
    const handle = LocalRepairDocumentService.openSource(sourceUri);
    let pixelMap: image.PixelMap | undefined = undefined;
    try {
      LocalRepairDocumentService.assertNotCancelled(token);
      const sourceInfo = await handle.source.getImageInfo(0);
      validateLocalRepairDocumentSize(sourceInfo.size.width, sourceInfo.size.height);
      const orientation = parseLocalRepairOrientation(await LocalRepairDocumentService.readOrientation(handle.source));
      const oriented = resolveLocalRepairOrientedSize(sourceInfo.size.width, sourceInfo.size.height, orientation);
      LocalRepairDocumentService.assertNotCancelled(token);
      LocalRepairDocumentService.emitProgress(progressHandler, 'decoding', 0.08, 0, 1);
      pixelMap = await handle.source.createPixelMap({
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: true
      });
      await LocalRepairDocumentService.applyOrientation(pixelMap, orientation);
      LocalRepairDocumentService.assertNotCancelled(token);
      const decodedInfo = await pixelMap.getImageInfo();
      if (decodedInfo.size.width !== oriented.width || decodedInfo.size.height !== oriented.height) {
        throw new LocalRepairDocumentError(
          'DECODE_DIMENSION_MISMATCH',
          `源图复位方向后为 ${decodedInfo.size.width} × ${decodedInfo.size.height}，预期 ${oriented.width} × ${oriented.height}`,
          true
        );
      }
      validateLocalRepairDocumentSize(decodedInfo.size.width, decodedInfo.size.height);
      const buffer = new ArrayBuffer(oriented.pixelCount * 4);
      await pixelMap.readPixelsToBuffer(buffer);
      LocalRepairDocumentService.assertNotCancelled(token);
      LocalRepairDocumentService.emitProgress(progressHandler, 'decoding', 0.18, 1, 1);
      return {
        pixels: new Uint8Array(buffer), width: oriented.width, height: oriented.height,
        premultiplied: decodedInfo.alphaType === image.AlphaType.PREMUL
      };
    } catch (error) {
      if ((error as LocalRepairDocumentError).code !== undefined) {
        throw error as LocalRepairDocumentError;
      }
      throw LocalRepairDocumentService.normalizeDecodeError(error as Error);
    } finally {
      if (pixelMap !== undefined) {
        try {
          await pixelMap.release();
        } catch (_error) {
        }
      }
      await LocalRepairDocumentService.closeSource(handle);
    }
  }

  private static async executeRepairTask(
    decoded: DecodedRepairSource,
    stroke: LocalRepairStroke,
    token: LocalRepairDocumentCancelToken,
    progressHandler?: LocalRepairDocumentProgressHandler
  ): Promise<LocalRepairWorkerResult> {
    const flattenedPoints: number[] = [];
    for (let index = 0; index < stroke.points.length; index += 1) {
      flattenedPoints.push(stroke.points[index].x, stroke.points[index].y, stroke.points[index].pressure);
    }
    LocalRepairDocumentService.emitProgress(progressHandler, 'repairing', 0.20, 0, 1);
    const task = new taskpool.Task(
      'lumen-local-repair',
      localRepairDocumentWorker,
      decoded.pixels.buffer,
      decoded.width,
      decoded.height,
      stroke.mode,
      flattenedPoints,
      stroke.radius,
      stroke.hardness,
      stroke.opacity,
      stroke.sourceOffsetX,
      stroke.sourceOffsetY,
      decoded.premultiplied
    );
    try {
      task.setTransferList([decoded.pixels.buffer]);
    } catch (error) {
      throw new LocalRepairDocumentError(
        'TASK_SETUP_FAILED',
        `无法把 RGBA 缓冲区安全转移到 TaskPool：${LocalRepairDocumentService.messageOf(error as Error)}`,
        true
      );
    }
    let greatestRatio = 0;
    task.onReceiveData((completed: number, total: number): void => {
      const ratio = total <= 0 ? 0 : Math.max(0, Math.min(1, completed / total));
      greatestRatio = Math.max(greatestRatio, ratio);
      LocalRepairDocumentService.emitProgress(
        progressHandler,
        'repairing',
        0.20 + greatestRatio * 0.54,
        completed,
        total
      );
    });
    token.activeTask = task;
    try {
      LocalRepairDocumentService.assertNotCancelled(token);
      const payload = await taskpool.execute(task, taskpool.Priority.HIGH) as ArrayBuffer;
      LocalRepairDocumentService.assertNotCancelled(token);
      LocalRepairDocumentService.emitProgress(progressHandler, 'repairing', 0.74, 1, 1);
      return LocalRepairDocumentService.decodeWorkerResult(payload, decoded.width, decoded.height);
    } catch (error) {
      throw LocalRepairDocumentService.normalizeWorkerError(error as Error, token);
    } finally {
      task.onReceiveData();
      if (token.activeTask === task) {
        token.activeTask = undefined;
      }
    }
  }

  private static decodeWorkerResult(payload: ArrayBuffer, width: number, height: number): LocalRepairWorkerResult {
    const expectedLength = width * height * 4;
    if (payload.byteLength !== expectedLength + 32) {
      throw new LocalRepairDocumentError('WORKER_RESULT_INVALID', 'TaskPool 返回的修复载荷长度无效', false);
    }
    const header = new DataView(payload, 0, 32);
    if (header.getInt32(0, true) !== 0x4C525057 || header.getInt32(4, true) !== expectedLength) {
      throw new LocalRepairDocumentError('WORKER_RESULT_INVALID', 'TaskPool 返回的修复载荷头无效', false);
    }
    const pixels = new ArrayBuffer(expectedLength);
    new Uint8Array(pixels).set(new Uint8Array(payload, 32, expectedLength));
    return new LocalRepairWorkerResult(
      pixels,
      header.getInt32(8, true),
      header.getInt32(12, true) === 1,
      header.getInt32(16, true),
      header.getInt32(20, true),
      header.getInt32(24, true),
      header.getInt32(28, true)
    );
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
      fileIo.closeSync(target);
      target = undefined;
      if (!fileIo.accessSync(path) || fileIo.statSync(path).size <= 0) {
        throw new LocalRepairDocumentError('ENCODE_FAILED', '局部修复 PNG 编码结果为空', true);
      }
    } catch (error) {
      if ((error as LocalRepairDocumentError).code !== undefined) {
        throw error as LocalRepairDocumentError;
      }
      throw new LocalRepairDocumentError(
        'ENCODE_FAILED',
        `无法编码局部修复 PNG：${LocalRepairDocumentService.messageOf(error as Error)}`,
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

  private static async verifyPng(
    path: string,
    expectedBuffer: ArrayBuffer,
    width: number,
    height: number,
    token: LocalRepairDocumentCancelToken,
    progressHandler?: LocalRepairDocumentProgressHandler
  ): Promise<void> {
    LocalRepairDocumentService.emitProgress(progressHandler, 'verifying', 0.88, 0, 1);
    const handle = LocalRepairDocumentService.openSource(path);
    let pixelMap: image.PixelMap | undefined = undefined;
    let actualBuffer: ArrayBuffer | undefined = undefined;
    let decodedPremultiplied = false;
    try {
      pixelMap = await handle.source.createPixelMap({
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: false
      });
      const info = await pixelMap.getImageInfo();
      if (info.size.width !== width || info.size.height !== height) {
        throw new LocalRepairDocumentError(
          'VERIFY_FAILED',
          `PNG 复解码为 ${info.size.width} × ${info.size.height}，预期 ${width} × ${height}`,
          true
        );
      }
      validateLocalRepairDocumentSize(info.size.width, info.size.height);
      decodedPremultiplied = info.alphaType === image.AlphaType.PREMUL;
      actualBuffer = new ArrayBuffer(width * height * 4);
      await pixelMap.readPixelsToBuffer(actualBuffer);
      LocalRepairDocumentService.assertNotCancelled(token);
    } catch (error) {
      if ((error as LocalRepairDocumentError).code !== undefined) {
        throw error as LocalRepairDocumentError;
      }
      throw new LocalRepairDocumentError(
        'VERIFY_FAILED',
        `局部修复 PNG 无法完整复解码：${LocalRepairDocumentService.messageOf(error as Error)}`,
        true
      );
    } finally {
      if (pixelMap !== undefined) {
        try {
          await pixelMap.release();
        } catch (_error) {
        }
      }
      await LocalRepairDocumentService.closeSource(handle);
    }
    if (actualBuffer === undefined) {
      throw new LocalRepairDocumentError('VERIFY_FAILED', '局部修复 PNG 没有返回复解码像素', true);
    }
    const task = new taskpool.Task(
      'lumen-local-repair-verify',
      localRepairRoundTripWorker,
      expectedBuffer,
      actualBuffer,
      decodedPremultiplied
    );
    try {
      task.setTransferList([expectedBuffer, actualBuffer]);
    } catch (error) {
      throw new LocalRepairDocumentError(
        'TASK_SETUP_FAILED',
        `无法把复解码缓冲区安全转移到 TaskPool：${LocalRepairDocumentService.messageOf(error as Error)}`,
        true
      );
    }
    let greatestRatio = 0;
    task.onReceiveData((completed: number, total: number): void => {
      const ratio = total <= 0 ? 0 : Math.max(0, Math.min(1, completed / total));
      greatestRatio = Math.max(greatestRatio, ratio);
      LocalRepairDocumentService.emitProgress(
        progressHandler,
        'verifying',
        0.90 + greatestRatio * 0.07,
        completed,
        total
      );
    });
    token.activeTask = task;
    try {
      LocalRepairDocumentService.assertNotCancelled(token);
      const mismatch = await taskpool.execute(task, taskpool.Priority.HIGH) as number;
      LocalRepairDocumentService.assertNotCancelled(token);
      if (mismatch !== 0) {
        throw new LocalRepairDocumentError(
          'VERIFY_PIXEL_MISMATCH',
          `PNG 复解码像素在字节 ${mismatch - 1} 处与修复结果不一致`,
          true
        );
      }
      LocalRepairDocumentService.emitProgress(progressHandler, 'verifying', 0.97, 1, 1);
    } catch (error) {
      if ((error as LocalRepairDocumentError).code !== undefined) {
        throw error as LocalRepairDocumentError;
      }
      throw LocalRepairDocumentService.normalizeWorkerError(error as Error, token, 'VERIFY_FAILED');
    } finally {
      task.onReceiveData();
      if (token.activeTask === task) {
        token.activeTask = undefined;
      }
    }
  }

  private static prepareOutputPaths(
    context: common.Context,
    request: LocalRepairDocumentRequest,
    sourceUri: string
  ): LocalRepairDocumentPaths {
    try {
      const baseName = resolveLocalRepairBaseName(request.outputBaseName, sourceUri);
      let paths = createLocalRepairDocumentPaths(
        context.filesDir,
        baseName,
        Date.now(),
        util.generateRandomUUID()
      );
      if (!fileIo.accessSync(paths.directory)) {
        fileIo.mkdirSync(paths.directory);
      }
      while (fileIo.accessSync(paths.finalPath) || fileIo.accessSync(paths.temporaryPath)) {
        paths = createLocalRepairDocumentPaths(
          context.filesDir,
          baseName,
          Date.now(),
          util.generateRandomUUID()
        );
      }
      return paths;
    } catch (error) {
      if ((error as LocalRepairDocumentError).code !== undefined) {
        throw error as LocalRepairDocumentError;
      }
      throw new LocalRepairDocumentError(
        'OUTPUT_PATH_FAILED',
        `无法准备局部修复应用文件目录：${LocalRepairDocumentService.messageOf(error as Error)}`,
        true
      );
    }
  }

  private static openSource(uri: string): LocalRepairSourceHandle {
    let opened: fileIo.File | undefined = undefined;
    try {
      opened = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      const source = image.createImageSource(opened.fd);
      if (source === undefined) {
        throw new Error('系统没有返回图像解码器');
      }
      return { source, file: opened };
    } catch (_fileError) {
      if (opened !== undefined) {
        try {
          fileIo.closeSync(opened);
        } catch (_closeError) {
        }
      }
    }
    try {
      const source = image.createImageSource(uri);
      if (source !== undefined) {
        return { source };
      }
    } catch (_uriError) {
    }
    throw new LocalRepairDocumentError('SOURCE_OPEN_FAILED', '无法打开本地局部修复源图像', true);
  }

  private static async closeSource(handle: LocalRepairSourceHandle): Promise<void> {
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

  private static validateRequest(
    context: common.Context,
    request: LocalRepairDocumentRequest,
    token: LocalRepairDocumentCancelToken
  ): void {
    if (context.filesDir.trim() === '') {
      throw new LocalRepairDocumentError('FILES_DIR_UNAVAILABLE', '应用私有文件目录不可用', false);
    }
    LocalRepairDocumentService.validateLocalSourceUri(request.sourceUri);
    if (token.activeTask !== undefined) {
      throw new LocalRepairDocumentError('TOKEN_IN_USE', '同一个取消令牌不能同时执行多个修复任务', false);
    }
    LocalRepairDocumentService.assertNotCancelled(token);
  }

  private static validateLocalSourceUri(sourceUri: string): string {
    const normalized = sourceUri.trim();
    if (normalized === '') {
      throw new LocalRepairDocumentError('INVALID_SOURCE', '没有提供局部修复源图像', false);
    }
    const lower = normalized.toLowerCase();
    if (lower.startsWith('http://') || lower.startsWith('https://')) {
      throw new LocalRepairDocumentError('REMOTE_SOURCE_REJECTED', '局部修复只接受已授权的本地图像 URI', false);
    }
    return normalized;
  }

  private static assertNotCancelled(token: LocalRepairDocumentCancelToken): void {
    if (token.cancelled) {
      throw new LocalRepairDocumentError('CANCELLED', '已取消局部修复文档任务', true);
    }
  }

  private static emitProgress(
    handler: LocalRepairDocumentProgressHandler | undefined,
    phase: LocalRepairDocumentPhase,
    fraction: number,
    completed: number,
    total: number
  ): void {
    if (handler === undefined) {
      return;
    }
    try {
      handler({
        phase,
        fraction: Math.max(0, Math.min(1, fraction)),
        completed,
        total
      });
    } catch (_error) {
    }
  }

  private static normalizeDecodeError(error: Error): LocalRepairDocumentError {
    const message = LocalRepairDocumentService.messageOf(error);
    if (message.indexOf('pixel limit') >= 0 || message.indexOf('edge exceeds') >= 0 ||
      message.indexOf('dimensions') >= 0) {
      return new LocalRepairDocumentError(
        'SOURCE_TOO_LARGE',
        `源图超过本地 URI 修复的 ${LOCAL_REPAIR_DOCUMENT_MAXIMUM_PIXELS} 像素安全上限`,
        false
      );
    }
    return new LocalRepairDocumentError('SOURCE_DECODE_FAILED', `无法解码局部修复源图：${message}`, true);
  }

  private static normalizeWorkerError(
    error: Error,
    token: LocalRepairDocumentCancelToken,
    fallbackCode: string = 'REPAIR_TASK_FAILED'
  ): LocalRepairDocumentError {
    const message = LocalRepairDocumentService.messageOf(error);
    if (token.cancelled || message.indexOf(WORKER_CANCELLED_MARKER) >= 0 ||
      message.toLowerCase().indexOf('cancel') >= 0) {
      return new LocalRepairDocumentError('CANCELLED', '已取消局部修复文档任务', true);
    }
    if (message.indexOf('limit') >= 0 || message.indexOf('too many') >= 0 || message.indexOf('memory') >= 0) {
      return new LocalRepairDocumentError('WORK_LIMIT_EXCEEDED', `局部修复工作量超过安全上限：${message}`, false);
    }
    return new LocalRepairDocumentError(fallbackCode, `TaskPool 局部修复失败：${message}`, true);
  }

  private static normalizeError(
    error: Error,
    token: LocalRepairDocumentCancelToken
  ): LocalRepairDocumentError {
    if (token.cancelled) {
      return new LocalRepairDocumentError('CANCELLED', '已取消局部修复文档任务', true);
    }
    return new LocalRepairDocumentError(
      'DOCUMENT_REPAIR_FAILED',
      `局部修复文档链路失败：${LocalRepairDocumentService.messageOf(error)}`,
      true
    );
  }

  private static messageOf(error: Error): string {
    return error.message === '' ? '未知系统错误' : error.message;
  }

  private static removeFileIfPresent(path: string): void {
    if (path === '') {
      return;
    }
    try {
      if (fileIo.accessSync(path)) {
        fileIo.unlinkSync(path);
      }
    } catch (_error) {
    }
  }
}
