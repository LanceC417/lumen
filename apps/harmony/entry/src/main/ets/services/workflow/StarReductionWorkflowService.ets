import { common } from '@kit.AbilityKit';
import {
  WorkflowExecutionError,
  WorkflowExecutionRuntimeService
} from './WorkflowExecutionRuntimeService';
import { sampleStarBackgroundLinearRgb, starEncodeLinear, starLinearChannel } from './StarColorMath';

const ROWS_PER_YIELD: number = 16;
const MAX_STAR_COUNT: number = 120_000;

/** 一个通过亮度、局部峰值和环形背景检验的星点。 */
export interface StarPoint {
  x: number;
  y: number;
  background: number;
  peak: number;
}

/** 缩星后的 RGBA 像素与 8 位强度蒙版。 */
export interface StarReductionBuffers {
  pixels: Uint8Array;
  mask: Uint8Array;
}

/**
 * 银河缩星的像素算法边界。
 *
 * 这里不负责解码、写盘或创建工作流产物，只处理一张已经解码的 RGBA 图像。调用方
 * 负责工作流阶段编排，本服务负责星点检测、局部压缩和边缘重建。三步拆开后既方便
 * 单独优化算法，也避免继续把所有风光题材的实现堆进 WorkflowExecutionService。
 */
export class StarReductionWorkflowService {
  static async detectStars(context: common.Context, jobId: string, pixels: Uint8Array,
    width: number, height: number, radius: number, outputDirectory: string,
    skyCoverage?: Uint8Array): Promise<StarPoint[]> {
    StarReductionWorkflowService.assertRaster(pixels, width, height);
    if (skyCoverage !== undefined && skyCoverage.length !== width * height) {
      throw new WorkflowExecutionError('GALAXY_MASK_INVALID', '缩星检测范围与图像尺寸不一致', false);
    }
    let sum = 0;
    let sumSquared = 0;
    let count = 0;
    const samplingStep = Math.max(1, Math.floor(Math.sqrt(width * height / 1_000_000)));
    for (let y = 0; y < height; y += samplingStep) {
      for (let x = 0; x < width; x += samplingStep) {
        if (skyCoverage !== undefined && skyCoverage[y * width + x] < 96) {
          continue;
        }
        const value = StarReductionWorkflowService.pixelLuma(pixels, width, height, x, y) / 255;
        sum += value;
        sumSquared += value * value;
        count += 1;
      }
    }
    const mean = sum / Math.max(1, count);
    const variance = Math.max(0, sumSquared / Math.max(1, count) - mean * mean);
    const threshold = Math.min(0.96, Math.max(0.55, mean + Math.sqrt(variance) * 2.2));
    const stars: StarPoint[] = [];
    const border = Math.max(3, Math.ceil(radius * 2));
    const minimumDistance = Math.max(2, Math.round(radius));
    for (let y = border; y < height - border; y += 1) {
      for (let x = border; x < width - border; x += 1) {
        if (skyCoverage !== undefined && skyCoverage[y * width + x] < 128) {
          continue;
        }
        const peak = StarReductionWorkflowService.pixelLuma(pixels, width, height, x, y) / 255;
        if (peak < threshold || !StarReductionWorkflowService.isLocalMaximum(
          pixels, width, height, x, y, peak
        )) {
          continue;
        }
        const background = StarReductionWorkflowService.ringLuma(
          pixels, width, height, x, y, border
        );
        if (peak - background < 0.07) {
          continue;
        }
        let tooClose = false;
        // 星点按扫描顺序加入，只需检查最近一小段即可挡住同一光斑产生的重复峰值，
        // 不需要构建与整张照片同尺寸的额外空间索引。
        const checkStart = Math.max(0, stars.length - 64);
        for (let index = checkStart; index < stars.length; index += 1) {
          const dx = stars[index].x - x;
          const dy = stars[index].y - y;
          if (dx * dx + dy * dy < minimumDistance * minimumDistance) {
            tooClose = true;
            break;
          }
        }
        if (!tooClose) {
          stars.push({ x, y, background, peak });
        }
        if (stars.length >= MAX_STAR_COUNT) {
          throw new WorkflowExecutionError(
            'STAR_COUNT_EXCESSIVE',
            '检测到的高亮局部峰值超过 12 万个，画面可能不是星空或参数半径过小；已停止以保护设备内存',
            true
          );
        }
      }
      if (y % ROWS_PER_YIELD === 0) {
        await WorkflowExecutionRuntimeService.cooperate(context, jobId, outputDirectory);
      }
    }
    return stars;
  }

  static async reduceStars(context: common.Context, jobId: string, pixels: Uint8Array,
    width: number, height: number, stars: StarPoint[], radius: number, strength: number,
    outputDirectory: string): Promise<StarReductionBuffers> {
    StarReductionWorkflowService.assertRaster(pixels, width, height);
    const output = new Uint8Array(pixels);
    const mask = new Uint8Array(width * height);
    const effectiveRadius = Math.max(1, Math.ceil(radius * 1.8));
    const backgroundRgb = new Float32Array(3);
    for (let starIndex = 0; starIndex < stars.length; starIndex += 1) {
      if (starIndex % 128 === 0) {
        await WorkflowExecutionRuntimeService.cooperate(context, jobId, outputDirectory);
      }
      const star = stars[starIndex];
      const contrast = Math.max(0.01, star.peak - star.background);
      if (!sampleStarBackgroundLinearRgb(pixels, width, height, star.x, star.y,
        Math.max(3, Math.ceil(radius * 2)), Math.min(star.peak, star.background + 0.1), backgroundRgb)) continue;
      for (let dy = -effectiveRadius; dy <= effectiveRadius; dy += 1) {
        for (let dx = -effectiveRadius; dx <= effectiveRadius; dx += 1) {
          const distance = Math.sqrt(dx * dx + dy * dy);
          if (distance > effectiveRadius) {
            continue;
          }
          const x = star.x + dx;
          const y = star.y + dy;
          if (x < 0 || y < 0 || x >= width || y >= height) {
            continue;
          }
          const pixel = y * width + x;
          const source = pixel * 4;
          if (pixels[source + 3] === 0) continue;
          const sourceLuma = StarReductionWorkflowService.luma(
            pixels[source], pixels[source + 1], pixels[source + 2]
          ) / 255;
          if (sourceLuma < star.background + contrast * 0.12) {
            continue;
          }
          const normalizedDistance = distance / effectiveRadius;
          const radialSuppression = 0.25 + 0.75 * Math.sin(normalizedDistance * Math.PI / 2);
          const localStrength = Math.max(0, Math.min(1, strength)) * radialSuppression *
            Math.min(1, (sourceLuma - star.background) / contrast);
          const maskValue = StarReductionWorkflowService.byte(localStrength * 255);
          if (maskValue <= mask[pixel]) {
            continue;
          }
          mask[pixel] = maskValue;
          for (let channel = 0; channel < 3; channel += 1) {
            const sourceValue = starLinearChannel(pixels[source + channel]);
            output[source + channel] = starEncodeLinear(
              sourceValue + (backgroundRgb[channel] - sourceValue) * localStrength
            );
          }
        }
      }
    }
    return { pixels: output, mask };
  }

  static async reconstructBackground(context: common.Context, jobId: string,
    original: Uint8Array, reduced: Uint8Array, mask: Uint8Array,
    width: number, height: number, outputDirectory: string): Promise<Uint8Array> {
    StarReductionWorkflowService.assertRaster(original, width, height);
    StarReductionWorkflowService.assertRaster(reduced, width, height);
    if (mask.length !== width * height) {
      throw new WorkflowExecutionError('STAR_MASK_INVALID', '缩星重建蒙版与图像尺寸不一致', false);
    }
    const output = new Uint8Array(original);
    for (let y = 0; y < height; y += 1) {
      for (let x = 0; x < width; x += 1) {
        let maskSum = 0;
        let samples = 0;
        for (let dy = -1; dy <= 1; dy += 1) {
          const sampleY = y + dy;
          if (sampleY < 0 || sampleY >= height) {
            continue;
          }
          for (let dx = -1; dx <= 1; dx += 1) {
            const sampleX = x + dx;
            if (sampleX < 0 || sampleX >= width) {
              continue;
            }
            maskSum += mask[sampleY * width + sampleX];
            samples += 1;
          }
        }
        const blend = maskSum / Math.max(1, samples) / 255;
        if (blend <= 0) {
          continue;
        }
        const target = (y * width + x) * 4;
        for (let channel = 0; channel < 3; channel += 1) {
          output[target + channel] = starEncodeLinear(
            starLinearChannel(original[target + channel]) * (1 - blend) +
            starLinearChannel(reduced[target + channel]) * blend
          );
        }
      }
      if (y % ROWS_PER_YIELD === 0) {
        await WorkflowExecutionRuntimeService.cooperate(context, jobId, outputDirectory);
      }
    }
    return output;
  }

  private static assertRaster(pixels: Uint8Array, width: number, height: number): void {
    if (!Number.isSafeInteger(width) || !Number.isSafeInteger(height) || width <= 0 || height <= 0 ||
      pixels.length !== width * height * 4) {
      throw new WorkflowExecutionError('STAR_RASTER_INVALID', '缩星输入不是完整的 RGBA 图像', false);
    }
  }

  private static isLocalMaximum(pixels: Uint8Array, width: number, height: number,
    x: number, y: number, peak: number): boolean {
    for (let dy = -1; dy <= 1; dy += 1) {
      for (let dx = -1; dx <= 1; dx += 1) {
        if (dx === 0 && dy === 0) {
          continue;
        }
        if (StarReductionWorkflowService.pixelLuma(pixels, width, height, x + dx, y + dy) / 255 >= peak) {
          return false;
        }
      }
    }
    return true;
  }

  private static ringLuma(pixels: Uint8Array, width: number, height: number,
    centerX: number, centerY: number, radius: number): number {
    let sum = 0;
    let count = 0;
    const innerSquared = Math.max(4, (radius - 1) * (radius - 1));
    const outerSquared = (radius + 1) * (radius + 1);
    for (let dy = -radius - 1; dy <= radius + 1; dy += 1) {
      for (let dx = -radius - 1; dx <= radius + 1; dx += 1) {
        const distanceSquared = dx * dx + dy * dy;
        if (distanceSquared < innerSquared || distanceSquared > outerSquared) {
          continue;
        }
        sum += StarReductionWorkflowService.pixelLuma(
          pixels, width, height, centerX + dx, centerY + dy
        ) / 255;
        count += 1;
      }
    }
    return count === 0 ? 0 : sum / count;
  }

  private static pixelLuma(pixels: Uint8Array, width: number, height: number,
    x: number, y: number): number {
    const clampedX = Math.max(0, Math.min(width - 1, x));
    const clampedY = Math.max(0, Math.min(height - 1, y));
    const index = (clampedY * width + clampedX) * 4;
    if (pixels[index + 3] === 0) return 0;
    return StarReductionWorkflowService.luma(pixels[index], pixels[index + 1], pixels[index + 2]);
  }

  private static luma(red: number, green: number, blue: number): number {
    return red * 0.2126 + green * 0.7152 + blue * 0.0722;
  }

  private static byte(value: number): number {
    return Math.max(0, Math.min(255, Math.round(value)));
  }
}
