import { createSrgbToLinearByteLut, createLinearToSrgbLut,
  sampleAdjustmentCurveLut, srgbToLinearChannel } from './AdjustmentColorMath';
import { remapPhotographicLuminance } from './PhotographicToneMath';

export interface PhotographicSpatialInput {
  texture: number;
  clarity: number;
  sharpening: number;
  noiseReduction: number;
}

const SIGMAS: number[] = [0.65, 1.2, 2.4];
const EPSILON: number = 0.0000001;

/** 参考长边固定为 1024px；传入解码后、裁切前的尺寸，裁切不能偷偷更改滤镜尺度。 */
export function photographicSpatialScale(width: number, height: number): number {
  if (!Number.isInteger(width) || !Number.isInteger(height) || width < 1 || height < 1 ||
    width > 32768 || height > 32768) {
    throw new RangeError('空间滤镜的原始栅格尺寸无效');
  }
  return Math.max(width, height) / 1024;
}

/**
 * 将离散核的二阶矩校准为 sigma²。直接采样很窄的连续高斯会退化成恒等核，
 * 造成缩略预览几乎没有锐化、松手高分辨率才突变；固定方差可保持同一图像尺度。
 * 正权重在连续支持边界归零；只在构建核时二分，不在像素热路径求指数。
 */
export function photographicSpatialGaussianWeights(sigma: number): number[] {
  if (!Number.isFinite(sigma) || sigma <= 0 || sigma > 80) {
    throw new RangeError('空间滤镜的高斯尺度无效');
  }
  const support = Math.max(2.5, sigma * 3);
  const radius = Math.ceil(support);
  let low = 0;
  let high = sigma * 4 + 1;
  const target = sigma * sigma;
  for (let iteration = 0; iteration < 32; iteration += 1) {
    const candidate = (low + high) / 2;
    const tail = Math.exp(-support * support / (2 * candidate * candidate));
    let total = 1 - tail;
    let moment = 0;
    for (let distance = 1; distance <= radius; distance += 1) {
      const weight = Math.max(0, Math.exp(-distance * distance / (2 * candidate * candidate)) - tail);
      total += 2 * weight;
      moment += 2 * weight * distance * distance;
    }
    if (moment / total > target) high = candidate;
    else low = candidate;
  }
  const effective = (low + high) / 2;
  const tail = Math.exp(-support * support / (2 * effective * effective));
  const weights: number[] = [];
  for (let distance = 0; distance <= radius; distance += 1) {
    weights.push(Math.max(0, Math.exp(-distance * distance / (2 * effective * effective)) - tail));
  }
  return weights;
}

function clamp(value: number, minimum: number, maximum: number): number {
  return Math.max(minimum, Math.min(maximum, value));
}

function control(value: number, minimum: number = -100): number {
  return Number.isFinite(value) ? clamp(value, minimum, 100) / 100 : 0;
}

function luminance(red: number, green: number, blue: number): number {
  return red * 0.2126 + green * 0.7152 + blue * 0.0722;
}

function softThreshold(value: number, threshold: number): number {
  return value * Math.abs(value) / (Math.abs(value) + threshold);
}

/**
 * 原创 SDR 空间细节引擎。亮度频带在 sRGB 编码的线性 Y 上计算，避免阴影细节
 * 被线性数值尺度压得过小；它是显示亮度代理，不是 Lab 或相机标定噪声模型。
 * 三个尺度由解码到参考长边的倍率统一转换，不随滑块值或裁切范围跳变。
 * 下采样丢失的纹理/噪声无法恢复，因此低分辨率预览仍不是逐像素最终画质证明。
 */
export class PhotographicSpatialProcessor {
  private pixels: Uint8Array;
  private width: number;
  private height: number;
  private radii: number[] = [];
  private radius: number;
  private ringSize: number;
  private noiseRadius: number;
  private pixelScale: number;
  private noiseWeights: number[] = [];
  private loadedY: number = 0;
  private outputY: number = 0;
  private texture: number;
  private clarity: number;
  private sharpening: number;
  private noise: number;
  private sourceRows: Uint8Array[] = [];
  private lightRows: Float32Array[] = [];
  private blurRows: Float32Array[] = [];
  private weights: number[][] = [];
  private rangeWeights: Float32Array;
  private decode: Float32Array;
  private encode: Float32Array;
  private filtered: number[] = [0, 0, 0];
  private rgb: number[] = [0, 0, 0];
  private remapped: number[] = [0, 0, 0];

  constructor(pixels: Uint8Array, width: number, height: number, input: PhotographicSpatialInput,
    pixelScale: number = 1) {
    if (!Number.isInteger(width) || !Number.isInteger(height) || width < 1 || height < 1 ||
      width > 32768 || height > 32768 || width * height > 100_000_000 || pixels.length !== width * height * 4) {
      throw new RangeError('空间滤镜需要有界、完整的 RGBA8888 栅格');
    }
    if (!Number.isFinite(pixelScale) || pixelScale <= 0 || pixelScale > 32) {
      throw new RangeError('空间滤镜的参考像素倍率无效');
    }
    this.pixels = pixels;
    this.width = width;
    this.height = height;
    this.pixelScale = pixelScale;
    this.texture = control(input.texture);
    this.clarity = control(input.clarity);
    this.sharpening = control(input.sharpening, 0);
    this.noise = control(input.noiseReduction, 0);
    this.decode = createSrgbToLinearByteLut();
    this.encode = createLinearToSrgbLut();
    this.rangeWeights = new Float32Array(4097);
    // 颜色距离在编码 RGB 中取共同权重，再平均线性 RGB；等亮异色边缘也受保护。
    const sigma = 0.025 + this.noise * 0.12;
    for (let index = 0; index < this.rangeWeights.length; index += 1) {
      this.rangeWeights[index] = Math.exp(-index / 4096 * 3 / (2 * sigma * sigma));
    }
    for (let scale = 0; scale < SIGMAS.length; scale += 1) {
      const weights = photographicSpatialGaussianWeights(SIGMAS[scale] * pixelScale);
      this.radii.push(weights.length - 1);
      this.weights.push(weights);
    }
    this.radius = this.radii[2];
    this.ringSize = this.radius * 2 + 1;
    // 降噪同样校准离散方差，不能在低分辨率时退化为只采自身的“空操作”。
    this.noiseWeights = photographicSpatialGaussianWeights(0.8 * pixelScale);
    this.noiseRadius = this.noiseWeights.length - 1;
    // 只保留滤波支持范围内的行，不分配整张浮点 RGB 副本；上限倍率对应 32768px 长边。
    for (let row = 0; row < this.ringSize; row += 1) {
      this.sourceRows.push(new Uint8Array(width * 4));
      this.lightRows.push(new Float32Array(width));
      this.blurRows.push(new Float32Array(width * 6));
    }
  }

  /** 每批只写已读齐邻域的行；调用方可在批间取消或让出 UI，不会读取被自己改过的行。 */
  renderNextRows(rowCount: number = 8): boolean {
    if (!Number.isInteger(rowCount) || rowCount < 1 || rowCount > 32768) {
      throw new RangeError('空间滤镜的批大小无效');
    }
    if (this.texture === 0 && this.clarity === 0 && this.sharpening === 0 && this.noise === 0) {
      this.outputY = this.height;
      return true;
    }
    const end = Math.min(this.height, this.outputY + rowCount);
    for (; this.outputY < end; this.outputY += 1) {
      const required = Math.min(this.height - 1, this.outputY + this.radius);
      while (this.loadedY <= required) {
        this.loadRow(this.loadedY);
        this.loadedY += 1;
      }
      this.renderRow(this.outputY);
    }
    return this.outputY >= this.height;
  }

  private loadRow(y: number): void {
    const source = this.sourceRows[y % this.ringSize];
    const light = this.lightRows[y % this.ringSize];
    const blur = this.blurRows[y % this.ringSize];
    source.set(this.pixels.subarray(y * this.width * 4, (y + 1) * this.width * 4));
    for (let x = 0; x < this.width; x += 1) {
      const offset = x * 4;
      light[x] = sampleAdjustmentCurveLut(this.encode, luminance(
        this.decode[source[offset]], this.decode[source[offset + 1]], this.decode[source[offset + 2]]));
    }
    for (let x = 0; x < this.width; x += 1) {
      for (let scale = 0; scale < this.radii.length; scale += 1) {
        let total = 0;
        let weight = 0;
        const radius = this.radii[scale];
        for (let dx = -radius; dx <= radius; dx += 1) {
          const sampleX = clamp(x + dx, 0, this.width - 1);
          const factor = this.weights[scale][Math.abs(dx)] * source[sampleX * 4 + 3] / 255;
          total += light[sampleX] * factor;
          weight += factor;
        }
        blur[x * 6 + scale * 2] = total;
        blur[x * 6 + scale * 2 + 1] = weight;
      }
    }
  }

  private filterBands(x: number, y: number, fallback: number): void {
    for (let scale = 0; scale < this.radii.length; scale += 1) {
      let total = 0;
      let weight = 0;
      const radius = this.radii[scale];
      for (let dy = -radius; dy <= radius; dy += 1) {
        const sourceY = clamp(y + dy, 0, this.height - 1);
        const blur = this.blurRows[sourceY % this.ringSize];
        const factor = this.weights[scale][Math.abs(dy)];
        total += blur[x * 6 + scale * 2] * factor;
        weight += blur[x * 6 + scale * 2 + 1] * factor;
      }
      this.filtered[scale] = weight > EPSILON ? total / weight : fallback;
    }
  }

  private sampleLight(x: number, y: number, fallback: number): number {
    const boundedX = clamp(x, 0, this.width - 1);
    const boundedY = clamp(y, 0, this.height - 1);
    const left = Math.floor(boundedX);
    const top = Math.floor(boundedY);
    let total = 0;
    let weight = 0;
    for (let iy = 0; iy < 2; iy += 1) for (let ix = 0; ix < 2; ix += 1) {
      const sx = Math.min(this.width - 1, left + ix);
      const sy = Math.min(this.height - 1, top + iy);
      const spatial = (ix === 0 ? 1 - boundedX + left : boundedX - left) *
        (iy === 0 ? 1 - boundedY + top : boundedY - top);
      const factor = spatial * this.sourceRows[sy % this.ringSize][sx * 4 + 3] / 255;
      total += this.lightRows[sy % this.ringSize][sx] * factor;
      weight += factor;
    }
    return weight > EPSILON ? total / weight : fallback;
  }

  private extremumSupport(x: number, y: number, center: number): number {
    let support = 0;
    for (let axis = 0; axis < 2; axis += 1) {
      const dx = axis === 0 ? this.pixelScale : 0;
      const dy = axis === 1 ? this.pixelScale : 0;
      const left = this.sampleLight(x - dx, y - dy, center) - center;
      const right = this.sampleLight(x + dx, y + dy, center) - center;
      if (left * right > 0) {
        support = Math.max(support, Math.min(Math.abs(left), Math.abs(right)) /
          Math.max(EPSILON, Math.max(Math.abs(left), Math.abs(right))));
      }
    }
    return support;
  }

  private renderRow(y: number): void {
    const row = this.sourceRows[y % this.ringSize];
    const light = this.lightRows[y % this.ringSize];
    for (let x = 0; x < this.width; x += 1) {
      const offset = x * 4;
      // 完全透明像素的隐藏 RGB 原样保留，且不进入任何邻域权重。
      if (row[offset + 3] === 0) continue;
      const sourceLight = light[x];
      let minimum = sourceLight;
      let maximum = sourceLight;
      for (let dy = -1; dy <= 1; dy += 1) for (let dx = -1; dx <= 1; dx += 1) {
        const sample = this.sampleLight(x + dx * this.pixelScale, y + dy * this.pixelScale, sourceLight);
        minimum = Math.min(minimum, sample);
        maximum = Math.max(maximum, sample);
      }
      let totalWeight = 0;
      let redSum = 0;
      let greenSum = 0;
      let blueSum = 0;
      const neighborRadius = Math.max(1, this.noise === 0 ? 1 : this.noiseRadius);
      for (let dy = -neighborRadius; dy <= neighborRadius; dy += 1) {
        const sampleY = clamp(y + dy, 0, this.height - 1);
        const neighborRow = this.sourceRows[sampleY % this.ringSize];
        for (let dx = -neighborRadius; dx <= neighborRadius; dx += 1) {
          const sampleX = clamp(x + dx, 0, this.width - 1);
          const neighbor = sampleX * 4;
          const alpha = neighborRow[neighbor + 3] / 255;
          if (alpha === 0) continue;
          if (this.noise === 0) continue;
          const spatial = this.noiseWeights[Math.abs(dx)] * this.noiseWeights[Math.abs(dy)];
          if (spatial === 0) continue;
          const dr = (neighborRow[neighbor] - row[offset]) / 255;
          const dg = (neighborRow[neighbor + 1] - row[offset + 1]) / 255;
          const db = (neighborRow[neighbor + 2] - row[offset + 2]) / 255;
          const position = clamp((dr * dr + dg * dg + db * db) / 3 * 4096, 0, 4096);
          const index = Math.floor(position);
          const range = this.rangeWeights[index] +
            (this.rangeWeights[Math.min(index + 1, 4096)] - this.rangeWeights[index]) * (position - index);
          const weight = range * spatial * alpha;
          totalWeight += weight;
          redSum += this.decode[neighborRow[neighbor]] * weight;
          greenSum += this.decode[neighborRow[neighbor + 1]] * weight;
          blueSum += this.decode[neighborRow[neighbor + 2]] * weight;
        }
      }
      const mix = this.noise * 0.92;
      this.rgb[0] = this.decode[row[offset]];
      this.rgb[1] = this.decode[row[offset + 1]];
      this.rgb[2] = this.decode[row[offset + 2]];
      if (totalWeight > EPSILON) {
        this.rgb[0] += (redSum / totalWeight - this.rgb[0]) * mix;
        this.rgb[1] += (greenSum / totalWeight - this.rgb[1]) * mix;
        this.rgb[2] += (blueSum / totalWeight - this.rgb[2]) * mix;
      }
      if (this.texture !== 0 || this.clarity !== 0 || this.sharpening !== 0) {
        this.filterBands(x, y, sourceLight);
        const threshold = 0.002 + this.noise * 0.018;
        const fine = softThreshold(sourceLight - this.filtered[0], threshold);
        const texture = softThreshold(this.filtered[0] - this.filtered[1], threshold);
        const clarity = softThreshold(this.filtered[1] - this.filtered[2], threshold);
        const midtone = 4 * sourceLight * (1 - sourceLight);
        const change = (fine * this.sharpening * 0.9 + texture * this.texture * 1.1 +
          clarity * this.clarity * 1.2 * midtone) * (1 - this.noise * 0.8);
        const baseY = luminance(this.rgb[0], this.rgb[1], this.rgb[2]);
        const baseLight = sampleAdjustmentCurveLut(this.encode, baseY);
        // 单侧阶跃严格留在参考像素邻域包络；双侧支持的纹理极值最多扩展局部幅度的 20%，
        // 否则严格包络会把高频峰谷的锐化全部消掉。降噪越强，允许扩展越少。
        const allowance = (maximum - minimum) * 0.2 * this.extremumSupport(x, y, sourceLight) *
          (1 - this.noise * 0.8);
        const targetLight = clamp(baseLight + change, Math.max(0, minimum - allowance), Math.min(1, maximum + allowance));
        if (Math.abs(targetLight - baseLight) > EPSILON) {
          remapPhotographicLuminance(this.rgb[0], this.rgb[1], this.rgb[2],
            srgbToLinearChannel(targetLight), this.remapped);
          this.rgb[0] = this.remapped[0];
          this.rgb[1] = this.remapped[1];
          this.rgb[2] = this.remapped[2];
        }
      }
      const destination = (y * this.width + x) * 4;
      for (let channel = 0; channel < 3; channel += 1) {
        this.pixels[destination + channel] = Math.round(
          sampleAdjustmentCurveLut(this.encode, this.rgb[channel]) * 255);
      }
    }
  }
}
