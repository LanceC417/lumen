import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { EditorLayer } from '../../models/EditorSession';
import { resolveMaskCoverage } from '../editor/MaskCoverageMath';
import { sampleMaskBilinear } from '../editor/MaskRasterMath';
import { RasterMaskService } from '../editor/RasterMaskService';
import { AdjustmentPipelineService } from './AdjustmentPipelineService';
import { createClippingWarningOverlay } from './ClippingWarningMath';
import { GeometryPipelineService } from './GeometryPipelineService';
import { createLuminanceHistogram, LuminanceHistogram } from './HistogramMath';
import { ImageColorProfileService } from './ImageColorProfileService';
import { photographicSpatialScale } from './PhotographicSpatialMath';

interface HistogramSourceHandle {
  source: image.ImageSource;
  file?: fileIo.File;
}

interface HistogramDecodedSource {
  uri: string;
  pixels: Uint8Array;
  width: number;
  height: number;
}

export interface EditorHistogramResult extends LuminanceHistogram {
  shadowWarningUri: string;
  highlightWarningUri: string;
}

/** 只解码最长边 256px 的只读缩略图，避免直方图占用完整照片内存。 */
export class EditorHistogramService {
  /** 清理异常退出留下的裁切警告 PNG；正常替换仍由页面控制器按 URI 及时删除。 */
  static cleanupAbandonedWarningOverlays(cacheDir: string): number {
    // 目录级失败交给 EntryAbility 启动缓存回收的 try/catch；这里尚未持有文件句柄。
    if (cacheDir.trim() === '' || !fileIo.accessSync(cacheDir)) return 0;
    let removed = 0;
    const names = fileIo.listFileSync(cacheDir);
    for (let index = 0; index < names.length; index += 1) {
      const name = names[index];
      // 仅回收本服务生成的时间戳/随机数 PNG，不因相似前缀删除笔记或其它缓存。
      if (!/^lumen-(shadow|highlight)-warning-[0-9]+-[0-9]+\.png$/.test(name)) continue;
      const path = `${cacheDir}/${name}`;
      try {
        if (fileIo.accessSync(path)) {
          fileIo.unlinkSync(path);
          removed += 1;
        }
      } catch (_error) {
      }
    }
    return removed;
  }

  private static decodedSource: HistogramDecodedSource | undefined = undefined;

  /**
   * 直方图始终分析调用方正在展示的图像。拖动阶段传入 layer 后，会在 256px 采样副本上
   * 套用同一套非破坏性像素管线；缓存的底图永不修改，因此参数回到零时可严格回到底图。
   */
  static async create(uri: string, context?: common.Context,
    layer?: EditorLayer): Promise<EditorHistogramResult> {
    if (uri.trim() === '') throw new Error('没有可分析的预览图像');
    const decoded = await EditorHistogramService.decode(uri);
    let pixels = new Uint8Array(decoded.pixels);
    let width = decoded.width;
    let height = decoded.height;
    const sourceWidth = width;
    const sourceHeight = height;
    // 直方图和警告遮罩必须分析最终有效画面。裁切掉的像素既不能计入溢出比例，
    // 也不能继续生成红/蓝警告点；顺序与精确预览管线保持一致：先几何、后调色。
    if (layer !== undefined && !GeometryPipelineService.isNeutral(layer.geometry)) {
      const geometry = GeometryPipelineService.transformRgba({
        pixels,
        width,
        height,
        parameters: layer.geometry
      });
      pixels = geometry.pixels;
      width = geometry.width;
      height = geometry.height;
    }
    if (layer !== undefined) {
      await AdjustmentPipelineService.applyToPixels(
        pixels, width, height, layer, undefined, true,
        { spatialScale: photographicSpatialScale(sourceWidth, sourceHeight) }
      );
      await EditorHistogramService.applyLayerMask(
        pixels, width, height, sourceWidth, sourceHeight, layer
      );
    }
    try {
      const histogram = createLuminanceHistogram(pixels);
      let shadowWarningUri = '';
      let highlightWarningUri = '';
      if (context !== undefined) {
        const stamp = `${Date.now()}-${Math.floor(Math.random() * 100000)}`;
        if (histogram.shadowClippingRatio > 0) {
          shadowWarningUri = `${context.cacheDir}/lumen-shadow-warning-${stamp}.png`;
          try {
            await EditorHistogramService.writeWarningOverlay(
              shadowWarningUri, pixels, width, height, false
            );
          } catch (_error) {
            EditorHistogramService.removeIfPresent(shadowWarningUri);
            shadowWarningUri = '';
          }
        }
        if (histogram.highlightClippingRatio > 0) {
          highlightWarningUri = `${context.cacheDir}/lumen-highlight-warning-${stamp}.png`;
          try {
            await EditorHistogramService.writeWarningOverlay(
              highlightWarningUri, pixels, width, height, true
            );
          } catch (_error) {
            EditorHistogramService.removeIfPresent(highlightWarningUri);
            highlightWarningUri = '';
          }
        }
      }
      return {
        bins: histogram.bins,
        luminanceBins: histogram.luminanceBins,
        redBins: histogram.redBins,
        greenBins: histogram.greenBins,
        blueBins: histogram.blueBins,
        redMean: histogram.redMean,
        greenMean: histogram.greenMean,
        blueMean: histogram.blueMean,
        shadowClippingRatio: histogram.shadowClippingRatio,
        highlightClippingRatio: histogram.highlightClippingRatio,
        shadowWarningUri,
        highlightWarningUri
      };
    } catch (error) {
      throw error as Error;
    }
  }

  private static async applyLayerMask(pixels: Uint8Array, width: number, height: number,
    sourceWidth: number, sourceHeight: number, layer: EditorLayer): Promise<void> {
    const maskUri = layer.maskUri === undefined ? '' : layer.maskUri.trim();
    if (maskUri === '' || layer.maskEnabled === false) return;
    const loaded = await RasterMaskService.load(maskUri);
    let coverage = loaded.coverage;
    let maskWidth = loaded.descriptor.width;
    let maskHeight = loaded.descriptor.height;
    if (!GeometryPipelineService.isNeutral(layer.geometry)) {
      const mapped = GeometryPipelineService.transformMask(
        coverage, maskWidth, maskHeight, sourceWidth, sourceHeight, layer.geometry, { width, height }
      );
      coverage = mapped.coverage;
      maskWidth = mapped.width;
      maskHeight = mapped.height;
    }
    for (let y = 0; y < height; y += 1) {
      const normalizedY = height <= 1 ? 0 : y / (height - 1);
      for (let x = 0; x < width; x += 1) {
        const normalizedX = width <= 1 ? 0 : x / (width - 1);
        const resolved = resolveMaskCoverage(
          sampleMaskBilinear(coverage, maskWidth, maskHeight, normalizedX, normalizedY),
          layer.maskInverted === true, layer.maskDensity
        );
        const alphaOffset = (y * width + x) * 4 + 3;
        pixels[alphaOffset] = Math.round(pixels[alphaOffset] * resolved / 255);
      }
    }
  }

  private static async decode(uri: string): Promise<HistogramDecodedSource> {
    if (EditorHistogramService.decodedSource !== undefined &&
      EditorHistogramService.decodedSource.uri === uri) {
      return EditorHistogramService.decodedSource;
    }
    const handle = EditorHistogramService.open(uri);
    let pixelMap: image.PixelMap | undefined = undefined;
    try {
      const sourceInfo = await handle.source.getImageInfo(0);
      const longest = Math.max(sourceInfo.size.width, sourceInfo.size.height);
      if (longest <= 0) throw new Error('预览尺寸无效');
      const scale = Math.min(1, 256 / longest);
      const width = Math.max(1, Math.round(sourceInfo.size.width * scale));
      const height = Math.max(1, Math.round(sourceInfo.size.height * scale));
      pixelMap = await handle.source.createPixelMap({
        desiredSize: { width, height },
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
        desiredColorSpace: ImageColorProfileService.workingSrgb(),
        editable: false
      });
      ImageColorProfileService.assertPixelMapProfile(pixelMap, 'sRGB');
      const info = await pixelMap.getImageInfo();
      const buffer = new ArrayBuffer(info.size.width * info.size.height * 4);
      await pixelMap.readPixelsToBuffer(buffer);
      const decoded: HistogramDecodedSource = {
        uri,
        pixels: new Uint8Array(buffer),
        width: info.size.width,
        height: info.size.height
      };
      EditorHistogramService.decodedSource = decoded;
      return decoded;
    } finally {
      if (pixelMap !== undefined) {
        try { await pixelMap.release(); } catch (_error) {}
      }
      try { await handle.source.release(); } catch (_error) {}
      if (handle.file !== undefined) {
        try { fileIo.closeSync(handle.file); } catch (_error) {}
      }
    }
  }

  private static async writeWarningOverlay(path: string, sourcePixels: Uint8Array,
    width: number, height: number, highlight: boolean): Promise<void> {
    const overlay = createClippingWarningOverlay(sourcePixels, highlight);
    let pixelMap: image.PixelMap | undefined = undefined;
    let packer: image.ImagePacker | undefined = undefined;
    let target: fileIo.File | undefined = undefined;
    try {
      pixelMap = await image.createPixelMap(overlay.buffer, {
        size: { width, height },
        srcPixelFormat: image.PixelMapFormat.RGBA_8888,
        pixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: false,
        alphaType: image.AlphaType.UNPREMUL
      });
      target = fileIo.openSync(path,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      packer = image.createImagePacker();
      await packer.packToFile(pixelMap, target.fd, { format: 'image/png', quality: 100 });
      fileIo.fsyncSync(target.fd);
    } catch (error) {
      throw error as Error;
    } finally {
      if (target !== undefined) try { fileIo.closeSync(target); } catch (_error) {}
      if (packer !== undefined) try { await packer.release(); } catch (_error) {}
      if (pixelMap !== undefined) try { await pixelMap.release(); } catch (_error) {}
    }
  }

  private static removeIfPresent(path: string): void {
    if (path === '') return;
    try {
      if (fileIo.accessSync(path)) fileIo.unlinkSync(path);
    } catch (_error) {}
  }

  private static open(uri: string): HistogramSourceHandle {
    let file: fileIo.File | undefined = undefined;
    try {
      file = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      const source = image.createImageSource(file.fd);
      if (source !== undefined) return { source, file };
    } catch (_error) {
    }
    // 描述符路径的解码器抛错/返回空都需释放文件，避免多次采样耗尽句柄。
    if (file !== undefined) try { fileIo.closeSync(file); } catch (_error) {}
    const source = image.createImageSource(uri);
    if (source === undefined) throw new Error('预览图像无法打开');
    return { source };
  }
}
