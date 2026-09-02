import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { util } from '@kit.ArkTS';
import type { EditorLayer } from '../../models/EditorSession';
import {
  createRec2020LinearTiffFixture,
  REC2020_FIXTURE_HEIGHT,
  REC2020_FIXTURE_WIDTH
} from './WorkingRasterColorDeviceFixtureMath';
import { WorkingRasterColorDeviceSmokeService } from './WorkingRasterColorDeviceSmokeService';
import { AdjustmentPipelineService } from '../render/AdjustmentPipelineService';
import { F16CanvasPlatformExecutor } from '../render/F16CanvasPlatformExecutor';
import { WorkflowExecutionRuntimeService } from '../workflow/WorkflowExecutionRuntimeService';

const LOG_DOMAIN: number = 0x0001;
const LOG_TAG: string = 'LumenF16CanvasSmoke';

interface F16CanvasDeviceCaseEvidence {
  id: string;
  width: number;
  height: number;
  sourceBytes: number;
  tileCount: number;
  cacheHits: number;
  outputFnv1a32: string;
  firstPixel: number[];
  centerPixel: number[];
  lastPixel: number[];
  elapsedMs: number;
}

interface F16CanvasDeviceEvidence {
  status: string;
  scope: string;
  cases: F16CanvasDeviceCaseEvidence[];
  cacheSecondPassHits: number;
  cacheHashStable: boolean;
  cancellationRejectedPublication: boolean;
  exifOrientationsPassed: number[];
  exifOrientationHashes: string[];
  error: string;
}
interface F16CanvasCacheEvidence { hits: number; hashStable: boolean; cancelled: boolean; }
interface F16ExifEvidence { orientations: number[]; hashes: string[]; }

/** 目标设备证据：真实 ImageKit F16 区域解码和生产执行器，不以主机纯数学替代。 */
export class F16CanvasDeviceSmokeService {
  static async run(context: common.Context, directory: string): Promise<void> {
    const evidence: F16CanvasDeviceEvidence = {
      status: 'failed',
      scope: 'synthetic BMP through production ImageKit/F16 tile canvas; 32MP geometry, 50MP identity, cache and cancellation; not camera image-quality or M4 migration approval',
      cases: [], cacheSecondPassHits: 0, cacheHashStable: false,
      cancellationRejectedPublication: false,
      exifOrientationsPassed: [], exifOrientationHashes: [], error: ''
    };
    hilog.info(LOG_DOMAIN, LOG_TAG, 'BEGIN %{public}s', directory);
    try {
      evidence.cases.push(await F16CanvasDeviceSmokeService.runLargeCase(
        directory, 'geometry-32mp', 8000, 4000, true
      ));
      evidence.cases.push(await F16CanvasDeviceSmokeService.runLargeCase(
        directory, 'identity-50mp', 8000, 6250, false
      ));
      const cache = await F16CanvasDeviceSmokeService.runCacheAndCancellation(context, directory);
      evidence.cacheSecondPassHits = cache.hits;
      evidence.cacheHashStable = cache.hashStable;
      evidence.cancellationRejectedPublication = cache.cancelled;
      if (cache.hits <= 0 || !cache.hashStable || !cache.cancelled) {
        throw new Error('F16 缓存或取消设备判据未满足');
      }
      const exif = await F16CanvasDeviceSmokeService.runExifOrientationCases(directory);
      evidence.exifOrientationsPassed = exif.orientations;
      evidence.exifOrientationHashes = exif.hashes;
      evidence.status = 'passed';
    } catch (error) {
      evidence.error = (error as Error).message;
    }
    F16CanvasDeviceSmokeService.writeSummary(`${directory}/f16-canvas-summary.json`, evidence);
    hilog.info(LOG_DOMAIN, LOG_TAG, 'DONE %{public}s summary=%{public}s',
      JSON.stringify(evidence), `${directory}/f16-canvas-summary.json`);
  }

  private static async runExifOrientationCases(directory: string): Promise<F16ExifEvidence> {
    const orientations: number[] = [1, 3, 6, 8];
    const passed: number[] = [];
    const hashes: string[] = [];
    let reference: Uint8Array | undefined = undefined;
    for (let index = 0; index < orientations.length; index += 1) {
      const orientation = orientations[index];
      const path = `${directory}/f16-exif-${orientation}.tif`;
      try {
        WorkingRasterColorDeviceSmokeService.writeFixture(
          path, createRec2020LinearTiffFixture(orientation)
        );
        const width = orientation === 6 || orientation === 8 ?
          REC2020_FIXTURE_HEIGHT : REC2020_FIXTURE_WIDTH;
        const height = orientation === 6 || orientation === 8 ?
          REC2020_FIXTURE_WIDTH : REC2020_FIXTURE_HEIGHT;
        const layer = F16CanvasDeviceSmokeService.layer(path, `f16-exif-${orientation}`);
        layer.width = width;
        layer.height = height;
        const result = await F16CanvasPlatformExecutor.render({
          visibleLayers: [layer], documentWidth: width, documentHeight: height,
          outputWidth: width, outputHeight: height, inputReference: 'DISPLAY_REFERRED',
          outputProfileId: 'sRGB', isCancelled: (): boolean => false
        });
        if (result.pixels.length !== REC2020_FIXTURE_WIDTH * REC2020_FIXTURE_HEIGHT * 4) {
          throw new Error(`EXIF ${orientation}: F16 输出尺寸无效`);
        }
        if (orientation === 1) {
          F16CanvasDeviceSmokeService.assertDistinctExifReference(result.pixels);
          reference = result.pixels;
        } else {
          if (reference === undefined) throw new Error('EXIF 方向基准未建立');
          F16CanvasDeviceSmokeService.assertExifPermutation(reference, result.pixels, orientation);
        }
        passed.push(orientation);
        hashes.push(`${orientation}:${F16CanvasDeviceSmokeService.fnv1a32(result.pixels)}`);
      } finally {
        try { if (fileIo.accessSync(path)) fileIo.unlinkSync(path); } catch (_error) {}
      }
    }
    return { orientations: passed, hashes };
  }

  private static assertDistinctExifReference(pixels: Uint8Array): void {
    let different = 0;
    for (let index = 1; index < REC2020_FIXTURE_WIDTH; index += 1) {
      const offset = index * 4;
      if (pixels[offset] !== pixels[0] || pixels[offset + 1] !== pixels[1] ||
        pixels[offset + 2] !== pixels[2]) different += 1;
    }
    if (different < 2) throw new Error('EXIF 方向设备夹具没有足够的可区分色块');
  }

  private static assertExifPermutation(reference: Uint8Array, actual: Uint8Array,
    orientation: number): void {
    const order = orientation === 6 ? [0, 1, 2, 3] : [3, 2, 1, 0];
    for (let target = 0; target < order.length; target += 1) {
      const sourceOffset = order[target] * 4;
      const targetOffset = target * 4;
      for (let channel = 0; channel < 4; channel += 1) {
        if (actual[targetOffset + channel] !== reference[sourceOffset + channel]) {
          throw new Error(`EXIF ${orientation}: 生产执行器像素方向不等价`);
        }
      }
    }
  }

  private static async runLargeCase(directory: string, id: string, width: number,
    height: number, geometry: boolean): Promise<F16CanvasDeviceCaseEvidence> {
    const path = `${directory}/${id}.bmp`;
    const started = Date.now();
    try {
      F16CanvasDeviceSmokeService.writeBmp(path, width, height);
      const layer = F16CanvasDeviceSmokeService.layer(path, id);
      if (geometry) {
        layer.geometry = {
          lens: { k1: 0.035, k2: -0.008 }, rotationDegrees: 1.2,
          verticalPerspective: 0.025,
          crop: { left: 0.01, top: 0.01, right: 0.01, bottom: 0.01 }
        };
      }
      const result = await F16CanvasPlatformExecutor.render({
        visibleLayers: [layer], documentWidth: width, documentHeight: height,
        outputWidth: width, outputHeight: height, inputReference: 'DISPLAY_REFERRED',
        outputProfileId: 'sRGB', isCancelled: (): boolean => false
      });
      if (result.pixels.length !== width * height * 4 || result.tileCount <= 0) {
        throw new Error(`${id}: F16 输出尺寸或 tile 数无效`);
      }
      const evidence: F16CanvasDeviceCaseEvidence = {
        id, width, height, sourceBytes: F16CanvasDeviceSmokeService.fileSize(path),
        tileCount: result.tileCount, cacheHits: result.cacheHits,
        outputFnv1a32: F16CanvasDeviceSmokeService.fnv1a32(result.pixels),
        firstPixel: F16CanvasDeviceSmokeService.pixel(result.pixels, 0),
        centerPixel: F16CanvasDeviceSmokeService.pixel(result.pixels,
          (Math.floor(height / 2) * width + Math.floor(width / 2)) * 4),
        lastPixel: F16CanvasDeviceSmokeService.pixel(result.pixels, result.pixels.length - 4),
        elapsedMs: Date.now() - started
      };
      if (evidence.firstPixel[3] === 0 && evidence.centerPixel[3] === 0 && evidence.lastPixel[3] === 0) {
        throw new Error(`${id}: F16 输出没有任何已验证的不透明采样点`);
      }
      hilog.info(LOG_DOMAIN, LOG_TAG, 'CASE %{public}s', JSON.stringify(evidence));
      return evidence;
    } finally {
      try { if (fileIo.accessSync(path)) fileIo.unlinkSync(path); } catch (_error) {}
    }
  }

  private static async runCacheAndCancellation(context: common.Context,
    directory: string): Promise<F16CanvasCacheEvidence> {
    const path = `${directory}/cache-cancel.bmp`;
    try {
      F16CanvasDeviceSmokeService.writeBmp(path, 1024, 768);
      const layer = F16CanvasDeviceSmokeService.layer(path, 'cache-cancel');
      layer.adjustments = AdjustmentPipelineService.defaultAdjustments();
      layer.adjustments.exposure = 0.4;
      const first = await F16CanvasPlatformExecutor.render({
        visibleLayers: [layer], documentWidth: 1024, documentHeight: 768,
        outputWidth: 1024, outputHeight: 768, inputReference: 'DISPLAY_REFERRED',
        outputProfileId: 'sRGB', cacheContext: context, isCancelled: (): boolean => false
      });
      const second = await F16CanvasPlatformExecutor.render({
        visibleLayers: [layer], documentWidth: 1024, documentHeight: 768,
        outputWidth: 1024, outputHeight: 768, inputReference: 'DISPLAY_REFERRED',
        outputProfileId: 'sRGB', cacheContext: context, isCancelled: (): boolean => false
      });
      let cancel = false;
      let rejected = false;
      try {
        await F16CanvasPlatformExecutor.render({
          visibleLayers: [layer], documentWidth: 1024, documentHeight: 768,
          outputWidth: 1024, outputHeight: 768, inputReference: 'DISPLAY_REFERRED',
          outputProfileId: 'sRGB-cancel-isolated',
          isCancelled: (): boolean => cancel,
          onTile: (completed: number): void => { if (completed >= 1) cancel = true; }
        });
      } catch (error) {
        rejected = (error as Error).message.indexOf('取消') >= 0;
      }
      const evidence: F16CanvasCacheEvidence = {
        hits: second.cacheHits,
        hashStable: F16CanvasDeviceSmokeService.fnv1a32(first.pixels) ===
          F16CanvasDeviceSmokeService.fnv1a32(second.pixels),
        cancelled: rejected
      };
      return evidence;
    } finally {
      try { if (fileIo.accessSync(path)) fileIo.unlinkSync(path); } catch (_error) {}
    }
  }

  private static layer(path: string, id: string): EditorLayer {
    return {
      id, name: id, type: '图片', visible: true, locked: false, opacity: 1,
      assetUri: path, color: '#00000000', x: 0, y: 0, width: 900, height: 600,
      rotation: 0, scaleX: 1, scaleY: 1, blendMode: 'normal',
      adjustments: AdjustmentPipelineService.defaultAdjustments()
    };
  }

  /** 24-bit BMP 可逐行生成，不为 50MP 夹具另分配 150MB 主存。 */
  private static writeBmp(path: string, width: number, height: number): void {
    const stride = Math.ceil(width * 3 / 4) * 4;
    const imageBytes = stride * height;
    const header = new Uint8Array(54);
    header[0] = 0x42; header[1] = 0x4d;
    F16CanvasDeviceSmokeService.writeU32(header, 2, 54 + imageBytes);
    F16CanvasDeviceSmokeService.writeU32(header, 10, 54);
    F16CanvasDeviceSmokeService.writeU32(header, 14, 40);
    F16CanvasDeviceSmokeService.writeU32(header, 18, width);
    F16CanvasDeviceSmokeService.writeU32(header, 22, height);
    F16CanvasDeviceSmokeService.writeU16(header, 26, 1);
    F16CanvasDeviceSmokeService.writeU16(header, 28, 24);
    F16CanvasDeviceSmokeService.writeU32(header, 34, imageBytes);
    F16CanvasDeviceSmokeService.writeU32(header, 38, 2835);
    F16CanvasDeviceSmokeService.writeU32(header, 42, 2835);
    let file: fileIo.File | undefined = undefined;
    try {
      file = fileIo.openSync(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
      WorkflowExecutionRuntimeService.writeAllBytes(file.fd, header);
      const row = new Uint8Array(stride);
      for (let storedY = 0; storedY < height; storedY += 1) {
        const y = height - 1 - storedY;
        for (let x = 0; x < width; x += 1) {
          const offset = x * 3;
          row[offset] = (x * 5 + y * 3 + 41) & 0xff;
          row[offset + 1] = (x * 2 + y * 7 + 83) & 0xff;
          row[offset + 2] = (x * 11 + y + 127) & 0xff;
        }
        WorkflowExecutionRuntimeService.writeAllBytes(file.fd, row);
      }
      fileIo.fsyncSync(file.fd);
    } catch (error) {
      throw error as Error;
    } finally {
      if (file !== undefined) {
        try { fileIo.closeSync(file); } catch (_error) {}
      }
    }
    if (F16CanvasDeviceSmokeService.fileSize(path) !== 54 + imageBytes) {
      throw new Error('F16 BMP 夹具写入不完整');
    }
  }

  private static writeSummary(path: string, evidence: F16CanvasDeviceEvidence): void {
    let file: fileIo.File | undefined = undefined;
    try {
      file = fileIo.openSync(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
      const text = new util.TextEncoder().encodeInto(JSON.stringify(evidence));
      WorkflowExecutionRuntimeService.writeAllBytes(file.fd, text);
      fileIo.fsyncSync(file.fd);
    } catch (error) {
      throw error as Error;
    } finally {
      if (file !== undefined) {
        try { fileIo.closeSync(file); } catch (_error) {}
      }
    }
  }

  private static fileSize(path: string): number {
    try { return fileIo.statSync(path).size; }
    catch (error) { throw error as Error; }
  }

  private static fnv1a32(bytes: Uint8Array): string {
    let hash = 0x811c9dc5;
    for (let index = 0; index < bytes.length; index += 1) {
      hash ^= bytes[index];
      hash = Math.imul(hash, 0x01000193) >>> 0;
    }
    return hash.toString(16).padStart(8, '0');
  }

  private static pixel(bytes: Uint8Array, offset: number): number[] {
    return [bytes[offset], bytes[offset + 1], bytes[offset + 2], bytes[offset + 3]];
  }

  private static writeU16(target: Uint8Array, offset: number, value: number): void {
    target[offset] = value & 0xff;
    target[offset + 1] = value >>> 8 & 0xff;
  }

  private static writeU32(target: Uint8Array, offset: number, value: number): void {
    target[offset] = value & 0xff;
    target[offset + 1] = value >>> 8 & 0xff;
    target[offset + 2] = value >>> 16 & 0xff;
    target[offset + 3] = value >>> 24 & 0xff;
  }
}
