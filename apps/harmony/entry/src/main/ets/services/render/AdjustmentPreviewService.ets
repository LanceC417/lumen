import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { EditorLayer } from '../../models/EditorSession';
import { RasterMaskService } from '../editor/RasterMaskService';
import { sampleMaskBilinear } from '../editor/MaskRasterMath';
import { resolveMaskCoverage } from '../editor/MaskCoverageMath';
import { AdjustmentPipelineService } from './AdjustmentPipelineService';
import { GeometryPipelineService } from './GeometryPipelineService';

const PREVIEW_DIRECTORY_NAME: string = 'lumen-previews';
const MINIMUM_LONG_EDGE: number = 64;
const MAXIMUM_LONG_EDGE: number = 4096;
const MAXIMUM_PREVIEW_PIXELS: number = 16_777_216;

export interface AdjustmentPreviewToken {
  version: number;
  cancelled: boolean;
}

export interface AdjustmentPreviewResult {
  uri: string;
  width: number;
  height: number;
  sourceUri: string;
  layerId: string;
  version: number;
  usedOriginalSource: boolean;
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
 * 每次请求都持有调用方版本号和内部 requestId。只有仍为该图层最新请求的任务才能把临时 PNG
 * 原子移动为最终文件；过期任务即使刚完成编码，也会删除自身文件并返回 STALE_REQUEST。
 */
export class AdjustmentPreviewService {
  private static latestRequests: Map<string, PreviewRequestState> = new Map<string, PreviewRequestState>();
  private static requestCounter: number = 0;

  static createToken(version: number): AdjustmentPreviewToken {
    AdjustmentPreviewService.assertVersion(version);
    return { version, cancelled: false };
  }

  static cancel(token: AdjustmentPreviewToken): void {
    token.cancelled = true;
  }

  static async render(
    context: common.Context,
    layer: EditorLayer,
    targetLongestEdge: number,
    token: AdjustmentPreviewToken
  ): Promise<AdjustmentPreviewResult> {
    AdjustmentPreviewService.validateRequest(layer, targetLongestEdge, token);
    const request = AdjustmentPreviewService.registerRequest(layer.id, token.version);
    let temporaryPath = '';
    let finalPath = '';
    try {
      AdjustmentPreviewService.assertCurrent(layer.id, request, token);
      const descriptor = await AdjustmentPreviewService.inspectSource(layer.assetUri);
      AdjustmentPreviewService.assertCurrent(layer.id, request, token);

      if (AdjustmentPipelineService.isNeutral(layer) && !AdjustmentPreviewService.hasEnabledMask(layer) &&
        AdjustmentPreviewService.isGeometryNeutral(layer)) {
        return {
          uri: layer.assetUri,
          width: descriptor.orientedWidth,
          height: descriptor.orientedHeight,
          sourceUri: layer.assetUri,
          layerId: layer.id,
          version: token.version,
          usedOriginalSource: true
        };
      }

      const target = AdjustmentPreviewService.resolveTargetSize(descriptor, targetLongestEdge);
      let previewWidth = target.width;
      let previewHeight = target.height;
      let pixels = await AdjustmentPreviewService.decodeOrientedRgba(layer.assetUri, descriptor, target);
      AdjustmentPreviewService.assertCurrent(layer.id, request, token);
      if (!AdjustmentPreviewService.isGeometryNeutral(layer)) {
        const geometryResult = GeometryPipelineService.transformRgba({
          pixels,
          width: previewWidth,
          height: previewHeight,
          parameters: layer.geometry
        });
        pixels = geometryResult.pixels;
        previewWidth = geometryResult.width;
        previewHeight = geometryResult.height;
        AdjustmentPreviewService.assertCurrent(layer.id, request, token);
      }
      await AdjustmentPipelineService.applyToPixels(
        pixels,
        previewWidth,
        previewHeight,
        layer,
        (): void => AdjustmentPreviewService.assertCurrent(layer.id, request, token)
      );
      await AdjustmentPreviewService.applyLayerMask(
        pixels,
        previewWidth,
        previewHeight,
        layer,
        (): void => AdjustmentPreviewService.assertCurrent(layer.id, request, token)
      );
      AdjustmentPreviewService.assertCurrent(layer.id, request, token);

      const directory = AdjustmentPreviewService.ensureDirectory(context);
      const safeLayerId = AdjustmentPreviewService.safeSegment(layer.id);
      finalPath = AdjustmentPreviewService.availableFinalPath(directory, safeLayerId, request);
      temporaryPath = `${finalPath}.tmp.png`;
      await AdjustmentPreviewService.writePng(temporaryPath, pixels, previewWidth, previewHeight);
      AdjustmentPreviewService.assertCurrent(layer.id, request, token);
      fileIo.moveFileSync(temporaryPath, finalPath, 0);
      temporaryPath = '';
      AdjustmentPreviewService.assertCurrent(layer.id, request, token);

      await AdjustmentPreviewService.verifyPng(finalPath, previewWidth, previewHeight);
      AdjustmentPreviewService.assertCurrent(layer.id, request, token);
      AdjustmentPreviewService.removeLayerPreviewsExcept(directory, safeLayerId, finalPath);
      return {
        uri: finalPath,
        width: previewWidth,
        height: previewHeight,
        sourceUri: layer.assetUri,
        layerId: layer.id,
        version: token.version,
        usedOriginalSource: false
      };
    } catch (error) {
      AdjustmentPreviewService.removeFileIfPresent(temporaryPath);
      AdjustmentPreviewService.removeFileIfPresent(finalPath);
      if ((error as AdjustmentPreviewError).code !== undefined) {
        throw error as AdjustmentPreviewError;
      }
      const message = (error as Error).message;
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
    const directory = AdjustmentPreviewService.directory(context);
    if (!fileIo.accessSync(directory)) {
      return 0;
    }
    return AdjustmentPreviewService.removeMatchingFiles(
      directory,
      `preview-${AdjustmentPreviewService.safeSegment(normalizedLayerId)}-`
    );
  }

  // 清理全部预览也会让所有正在执行的任务立即变为 stale。
  static clearCache(context: common.Context): number {
    AdjustmentPreviewService.latestRequests.clear();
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

  private static hasEnabledMask(layer: EditorLayer): boolean {
    const maskUri = layer.maskUri === undefined ? '' : layer.maskUri.trim();
    return maskUri !== '' && layer.maskEnabled !== false;
  }

  private static isGeometryNeutral(layer: EditorLayer): boolean {
    if (layer.geometry === undefined) {
      return true;
    }
    const value = GeometryPipelineService.normalizeParameters(layer.geometry);
    return Math.abs(value.k1) < 0.0000001 && Math.abs(value.k2) < 0.0000001 &&
      Math.abs(value.k3) < 0.0000001 && Math.abs(value.p1) < 0.0000001 &&
      Math.abs(value.p2) < 0.0000001 && Math.abs(value.redScale - 1) < 0.0000001 &&
      Math.abs(value.blueScale - 1) < 0.0000001 && Math.abs(value.vignetteAmount) < 0.0000001 &&
      Math.abs(value.rotationDegrees) < 0.0000001 && Math.abs(value.horizonDegrees) < 0.0000001 &&
      Math.abs(value.verticalPerspective) < 0.0000001 && Math.abs(value.horizontalPerspective) < 0.0000001 &&
      Math.abs(value.scale - 1) < 0.0000001 && Math.abs(value.cropLeft) < 0.0000001 &&
      Math.abs(value.cropTop) < 0.0000001 && Math.abs(value.cropRight) < 0.0000001 &&
      Math.abs(value.cropBottom) < 0.0000001;
  }

  private static async applyLayerMask(
    pixels: Uint8Array,
    width: number,
    height: number,
    layer: EditorLayer,
    checkpoint: () => void
  ): Promise<void> {
    if (!AdjustmentPreviewService.hasEnabledMask(layer)) {
      return;
    }
    const maskUri = layer.maskUri === undefined ? '' : layer.maskUri.trim();
    const loaded = await RasterMaskService.load(maskUri);
    checkpoint();
    for (let y = 0; y < height; y += 1) {
      const normalizedY = height <= 1 ? 0 : y / (height - 1);
      for (let x = 0; x < width; x += 1) {
        const normalizedX = width <= 1 ? 0 : x / (width - 1);
        let coverage = sampleMaskBilinear(
          loaded.coverage,
          loaded.descriptor.width,
          loaded.descriptor.height,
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
      const stat = fileIo.statSync(path);
      if (stat.size <= 0) {
        throw new AdjustmentPreviewError('ENCODE_FAILED', '精调预览 PNG 文件为空', true);
      }
    } catch (error) {
      if ((error as AdjustmentPreviewError).code !== undefined) {
        throw error as AdjustmentPreviewError;
      }
      const message = (error as Error).message;
      throw new AdjustmentPreviewError(
        'ENCODE_FAILED',
        message === '' ? '无法编码精调预览 PNG' : `无法编码精调预览 PNG：${message}`,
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

  // 不只读取 PNG 头；重新创建 PixelMap，确认编码结果能完整解码且尺寸没有漂移。
  private static async verifyPng(path: string, width: number, height: number): Promise<void> {
    const handle = AdjustmentPreviewService.openSource(path);
    let pixelMap: image.PixelMap | undefined = undefined;
    try {
      pixelMap = await handle.source.createPixelMap({
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: false
      });
      const info = await pixelMap.getImageInfo() as PreviewImageInfo;
      if (info.size.width !== width || info.size.height !== height) {
        throw new AdjustmentPreviewError(
          'VERIFY_FAILED',
          `精调预览写回尺寸 ${info.size.width} × ${info.size.height} 与目标尺寸不一致`,
          true
        );
      }
      const stat = fileIo.statSync(path);
      if (stat.size <= 0) {
        throw new AdjustmentPreviewError('VERIFY_FAILED', '精调预览写回文件为空', true);
      }
    } catch (error) {
      if ((error as AdjustmentPreviewError).code !== undefined) {
        throw error as AdjustmentPreviewError;
      }
      const message = (error as Error).message;
      throw new AdjustmentPreviewError(
        'VERIFY_FAILED',
        message === '' ? '精调预览写回校验失败' : `精调预览写回校验失败：${message}`,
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
    try {
      const file = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      const source = image.createImageSource(file.fd);
      if (source !== undefined) {
        return { source, file };
      }
      fileIo.closeSync(file);
    } catch (_error) {
    }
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

  private static ensureDirectory(context: common.Context): string {
    const directory = AdjustmentPreviewService.directory(context);
    if (!fileIo.accessSync(directory)) {
      fileIo.mkdirSync(directory);
    }
    return directory;
  }

  private static availableFinalPath(
    directory: string,
    safeLayerId: string,
    request: PreviewRequestState
  ): string {
    const base = `${directory}/preview-${safeLayerId}-v${request.version}-${request.requestId}`;
    let path = `${base}.png`;
    let suffix = 1;
    while (fileIo.accessSync(path) || fileIo.accessSync(`${path}.tmp.png`)) {
      path = `${base}-${suffix}.png`;
      suffix += 1;
    }
    return path;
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
    if (path === '' || !fileIo.accessSync(path)) {
      return false;
    }
    try {
      fileIo.unlinkSync(path);
      return true;
    } catch (_error) {
      return false;
    }
  }
}
