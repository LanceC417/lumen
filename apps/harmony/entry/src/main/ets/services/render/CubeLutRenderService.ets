import { CubeLutDocument, LayerLutSettings } from '../../models/CubeLut';
import { CubeLutRepositoryService } from '../editor/CubeLutRepositoryService';
import { CubeLutMathData, sampleCubeLutInto } from './CubeLutMath';
import { fileIo } from '@kit.CoreFileKit';

const ROWS_PER_YIELD: number = 8;

export type CubeLutRenderCheckpoint = () => void;

/**
 * 规范化 3D LUT 的生产渲染器。
 *
 * 强度为 0 时在读取 LUT 文件前立即返回，确保关闭 LUT 后不会因缺失文件或舍入产生任何像素变化。
 * 其余强度统一使用三线性插值，并在预览和导出的同一调整管线末尾执行。
 */
export class CubeLutRenderService {
  private static readonly MAXIMUM_CACHE_ENTRIES: number = 4;
  private static renderCache: Map<string, CubeLutMathData> = new Map<string, CubeLutMathData>();

  static isEnabled(settings?: LayerLutSettings): boolean {
    return settings !== undefined && Number.isFinite(settings.strength) && settings.strength > 0;
  }

  static async applyToPixels(
    pixels: Uint8Array,
    width: number,
    height: number,
    settings?: LayerLutSettings,
    checkpoint?: CubeLutRenderCheckpoint
  ): Promise<void> {
    if (width < 1 || height < 1 || pixels.length !== width * height * 4) {
      throw new Error('LUT 像素缓冲区尺寸无效');
    }
    // 这是像素级回归保证：不能先加载文件，也不能先做一次颜色转换。
    if (settings === undefined || settings.strength <= 0) {
      return;
    }
    if (!CubeLutRepositoryService.isValidLayerSettings(settings)) {
      throw new Error('图层 LUT 参数无效');
    }
    CubeLutRenderService.runCheckpoint(checkpoint);
    const data = CubeLutRenderService.loadMathData(settings);
    const strength = CubeLutRenderService.clamp(settings.strength, 0, 1);
    const sampled: number[] = [0, 0, 0];

    for (let y = 0; y < height; y += 1) {
      for (let x = 0; x < width; x += 1) {
        const offset = (y * width + x) * 4;
        const sourceRed = pixels[offset];
        const sourceGreen = pixels[offset + 1];
        const sourceBlue = pixels[offset + 2];
        sampleCubeLutInto(data, sourceRed / 255, sourceGreen / 255, sourceBlue / 255, sampled);
        pixels[offset] = CubeLutRenderService.clampByte(
          sourceRed + (CubeLutRenderService.clamp(sampled[0], 0, 1) * 255 - sourceRed) * strength
        );
        pixels[offset + 1] = CubeLutRenderService.clampByte(
          sourceGreen + (CubeLutRenderService.clamp(sampled[1], 0, 1) * 255 - sourceGreen) * strength
        );
        pixels[offset + 2] = CubeLutRenderService.clampByte(
          sourceBlue + (CubeLutRenderService.clamp(sampled[2], 0, 1) * 255 - sourceBlue) * strength
        );
        // Alpha 不参与 LUT，保持逐字节不变。
      }
      if ((y + 1) % ROWS_PER_YIELD === 0) {
        CubeLutRenderService.runCheckpoint(checkpoint);
        await CubeLutRenderService.yieldToUi();
      }
    }
    CubeLutRenderService.runCheckpoint(checkpoint);
  }

  private static toMathData(document: CubeLutDocument): CubeLutMathData {
    return {
      title: document.title,
      size: document.size,
      domainMinimum: document.domainMinimum,
      domainMaximum: document.domainMaximum,
      data: document.data,
      colorSpaceHint: document.inputColorSpace
    };
  }

  private static loadMathData(settings: LayerLutSettings): CubeLutMathData {
    const key = `${settings.lutUri}|${settings.lutId}|${settings.fingerprint}|${settings.size}`;
    const cached = CubeLutRenderService.renderCache.get(key);
    // 文件检查异常必须拒绝本次渲染并由预览/导出上层处理，不能把磁盘不可用当作缓存成功。
    // 此处没有打开描述符或持有平台资源；异常发生在本阶段改写像素之前。
    if (cached !== undefined && fileIo.accessSync(settings.lutUri)) {
      // Map 的插入顺序同时作为轻量 LRU；命中后移到末尾。
      CubeLutRenderService.renderCache.delete(key);
      CubeLutRenderService.renderCache.set(key, cached);
      return cached;
    }
    CubeLutRenderService.renderCache.delete(key);
    const data = CubeLutRenderService.toMathData(CubeLutRepositoryService.loadForRender(settings));
    CubeLutRenderService.renderCache.set(key, data);
    while (CubeLutRenderService.renderCache.size > CubeLutRenderService.MAXIMUM_CACHE_ENTRIES) {
      let oldest: string = '';
      CubeLutRenderService.renderCache.forEach((_value: CubeLutMathData, cacheKey: string): void => {
        if (oldest === '') oldest = cacheKey;
      });
      if (oldest === '') break;
      CubeLutRenderService.renderCache.delete(oldest);
    }
    return data;
  }

  private static runCheckpoint(checkpoint?: CubeLutRenderCheckpoint): void {
    if (checkpoint !== undefined) {
      checkpoint();
    }
  }

  private static clamp(value: number, minimum: number, maximum: number): number {
    return Math.max(minimum, Math.min(maximum, value));
  }

  private static clampByte(value: number): number {
    return Math.max(0, Math.min(255, Math.round(value)));
  }

  private static async yieldToUi(): Promise<void> {
    await new Promise<void>((resolve: () => void): void => {
      setTimeout(resolve, 0);
    });
  }
}
