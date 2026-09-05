interface FloatRaster {
  pixels: Float32Array;
  width: number;
  height: number;
  channels: number;
}

export interface MultiBandBlendOptions {
  levels: number;
  maximumPixels: number;
  maximumBytes?: number;
}

export interface MultiBandBlendControl {
  // 检查点仅用于中止纯计算，不改变卷积次序、金字塔层数或像素结果。
  checkpoint: () => void;
}

export interface MultiBandStripePlan {
  coreRows: number;
  haloRows: number;
  levels: number;
}

/**
 * 高斯金字塔的卷积支撑域必须跨越条带边界；宽全景自动降低层数以保持硬像素预算。
 * 核心行与 halo 都对齐到最低频网格，使相邻条带采样的金字塔相位一致。
 */
export function planMultiBandStripes(width: number, height: number, requestedLevels: number,
  maximumPixels: number): MultiBandStripePlan {
  if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0 ||
    !Number.isInteger(maximumPixels) || maximumPixels < width) {
    throw new RangeError('Multi-band stripe dimensions or memory budget are invalid');
  }
  const maximumRows = Math.floor(maximumPixels / width);
  let levels = clamp(Math.round(requestedLevels), 2, 8);
  if (height <= maximumRows) return { coreRows: height, haloRows: 0, levels };
  while (levels > 2 && maximumRows < Math.pow(2, levels + 2) + Math.pow(2, levels - 1)) levels -= 1;
  const alignment = Math.pow(2, levels - 1);
  const haloRows = Math.pow(2, levels + 1);
  const coreRows = Math.floor((maximumRows - haloRows * 2) / alignment) * alignment;
  if (coreRows < alignment) {
    throw new RangeError('Panorama is too wide for overlapping multi-band stripes');
  }
  return { coreRows, haloRows, levels };
}

/** 输入字节面、三组高斯金字塔、双拉普拉斯金字塔及融合层同时存活时的保守峰值。 */
export function estimateMultiBandBlendPeakBytes(width: number, height: number, levels: number): number {
  if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0) {
    throw new RangeError('Multi-band dimensions are invalid');
  }
  const requestedLevels = clamp(Math.round(levels), 2, 8);
  let levelWidth = width;
  let levelHeight = height;
  let pyramidPixels = 0;
  let level = 0;
  while (level < requestedLevels) {
    pyramidPixels += levelWidth * levelHeight;
    level += 1;
    if (level >= requestedLevels || Math.min(levelWidth, levelHeight) < 8) break;
    levelWidth = Math.max(1, Math.ceil(levelWidth / 2));
    levelHeight = Math.max(1, Math.ceil(levelHeight / 2));
  }
  return width * height * 9 + pyramidPixels * 84;
}

/** 低于该有效度的重建像素没有可信颜色；反预乘会把环带噪声放大成彩色斑点。 */
const MINIMUM_VALID_COVERAGE: number = 1 / 255;

function clamp(value: number, minimum: number, maximum: number): number {
  return Math.max(minimum, Math.min(maximum, value));
}

function checkCancellation(control: MultiBandBlendControl | undefined): void {
  if (control !== undefined) control.checkpoint();
}

function toFloatRgba(source: Uint8Array, width: number, height: number,
  control: MultiBandBlendControl | undefined): FloatRaster {
  if (width <= 0 || height <= 0 || source.length !== width * height * 4) {
    throw new RangeError('Multi-band RGBA dimensions are invalid');
  }
  const pixels = new Float32Array(source.length);
  // 金字塔必须在“颜色×有效度”的预乘域里建立。原片 footprint 之外的 RGBA 全零不是
  // 一个黑色观测，而是没有观测；直接对非预乘 RGB 做高斯/拉普拉斯会把黑色卷进
  // 重叠区，产生同色平场也无法保持的暗带与过冲亮带，且最终只改 alpha 无法撤销。
  for (let index = 0; index < source.length; index += 4) {
    if (index % 4096 === 0) checkCancellation(control);
    const alpha = source[index + 3] / 255;
    pixels[index] = source[index] / 255 * alpha;
    pixels[index + 1] = source[index + 1] / 255 * alpha;
    pixels[index + 2] = source[index + 2] / 255 * alpha;
    pixels[index + 3] = alpha;
  }
  return { pixels, width, height, channels: 4 };
}

function toFloatMask(source: Uint8Array, width: number, height: number,
  control: MultiBandBlendControl | undefined): FloatRaster {
  if (source.length !== width * height) throw new RangeError('Multi-band mask dimensions are invalid');
  const pixels = new Float32Array(source.length);
  for (let index = 0; index < source.length; index += 1) {
    if (index % 4096 === 0) checkCancellation(control);
    pixels[index] = source[index] / 255;
  }
  return { pixels, width, height, channels: 1 };
}

function sample(source: FloatRaster, x: number, y: number, channel: number): number {
  const boundedX = clamp(x, 0, source.width - 1);
  const boundedY = clamp(y, 0, source.height - 1);
  const x0 = Math.floor(boundedX);
  const y0 = Math.floor(boundedY);
  const x1 = Math.min(source.width - 1, x0 + 1);
  const y1 = Math.min(source.height - 1, y0 + 1);
  const fractionX = boundedX - x0;
  const fractionY = boundedY - y0;
  const top = source.pixels[(y0 * source.width + x0) * source.channels + channel] * (1 - fractionX) +
    source.pixels[(y0 * source.width + x1) * source.channels + channel] * fractionX;
  const bottom = source.pixels[(y1 * source.width + x0) * source.channels + channel] * (1 - fractionX) +
    source.pixels[(y1 * source.width + x1) * source.channels + channel] * fractionX;
  return top * (1 - fractionY) + bottom * fractionY;
}

/** 5-tap Gaussian 后二分采样，避免直接 2×2 平均产生金字塔混叠。 */
function reduce(source: FloatRaster, control: MultiBandBlendControl | undefined): FloatRaster {
  const width = Math.max(1, Math.ceil(source.width / 2));
  const height = Math.max(1, Math.ceil(source.height / 2));
  const pixels = new Float32Array(width * height * source.channels);
  const kernel = [1, 4, 6, 4, 1];
  for (let y = 0; y < height; y += 1) {
    for (let x = 0; x < width; x += 1) {
      if (x % 128 === 0) checkCancellation(control);
      for (let channel = 0; channel < source.channels; channel += 1) {
        let sum = 0;
        let weightSum = 0;
        for (let ky = -2; ky <= 2; ky += 1) {
          for (let kx = -2; kx <= 2; kx += 1) {
            const weight = kernel[kx + 2] * kernel[ky + 2];
            sum += sample(source, x * 2 + kx, y * 2 + ky, channel) * weight;
            weightSum += weight;
          }
        }
        pixels[(y * width + x) * source.channels + channel] = sum / weightSum;
      }
    }
  }
  return { pixels, width, height, channels: source.channels };
}

function expand(source: FloatRaster, width: number, height: number,
  control: MultiBandBlendControl | undefined): FloatRaster {
  const pixels = new Float32Array(width * height * source.channels);
  for (let y = 0; y < height; y += 1) {
    for (let x = 0; x < width; x += 1) {
      if (x % 128 === 0) checkCancellation(control);
      for (let channel = 0; channel < source.channels; channel += 1) {
        pixels[(y * width + x) * source.channels + channel] = sample(
          // reduce 在偶数网格采样；固定 2× 逆采样不能随奇数尺寸或条带边界漂移。
          source, x * 0.5, y * 0.5, channel
        );
      }
    }
  }
  return { pixels, width, height, channels: source.channels };
}

function gaussianPyramid(source: FloatRaster, requestedLevels: number,
  control: MultiBandBlendControl | undefined): FloatRaster[] {
  const levels: FloatRaster[] = [source];
  while (levels.length < requestedLevels &&
    Math.min(levels[levels.length - 1].width, levels[levels.length - 1].height) >= 8) {
    levels.push(reduce(levels[levels.length - 1], control));
  }
  return levels;
}

function laplacianPyramid(gaussian: FloatRaster[], control: MultiBandBlendControl | undefined): FloatRaster[] {
  const result: FloatRaster[] = [];
  for (let level = 0; level < gaussian.length - 1; level += 1) {
    const current = gaussian[level];
    const expanded = expand(gaussian[level + 1], current.width, current.height, control);
    const pixels = new Float32Array(current.pixels.length);
    for (let index = 0; index < pixels.length; index += 1) {
      if (index % 4096 === 0) checkCancellation(control);
      pixels[index] = current.pixels[index] - expanded.pixels[index];
    }
    result.push({ pixels, width: current.width, height: current.height, channels: current.channels });
  }
  const last = gaussian[gaussian.length - 1];
  result.push({ pixels: last.pixels.slice(), width: last.width, height: last.height, channels: last.channels });
  return result;
}

function blendLevels(left: FloatRaster[], right: FloatRaster[], masks: FloatRaster[],
  control: MultiBandBlendControl | undefined): FloatRaster[] {
  const result: FloatRaster[] = [];
  for (let level = 0; level < left.length; level += 1) {
    const pixels = new Float32Array(left[level].pixels.length);
    for (let pixel = 0; pixel < left[level].width * left[level].height; pixel += 1) {
      if (pixel % 1024 === 0) checkCancellation(control);
      const weight = clamp(masks[level].pixels[pixel], 0, 1);
      for (let channel = 0; channel < 4; channel += 1) {
        const offset = pixel * 4 + channel;
        pixels[offset] = left[level].pixels[offset] * (1 - weight) + right[level].pixels[offset] * weight;
      }
    }
    result.push({ pixels, width: left[level].width, height: left[level].height, channels: 4 });
  }
  return result;
}

function reconstruct(levels: FloatRaster[], control: MultiBandBlendControl | undefined): FloatRaster {
  let current = levels[levels.length - 1];
  for (let level = levels.length - 2; level >= 0; level -= 1) {
    const expanded = expand(current, levels[level].width, levels[level].height, control);
    const pixels = new Float32Array(levels[level].pixels.length);
    for (let index = 0; index < pixels.length; index += 1) {
      if (index % 4096 === 0) checkCancellation(control);
      pixels[index] = levels[level].pixels[index] + expanded.pixels[index];
    }
    current = { pixels, width: levels[level].width, height: levels[level].height, channels: 4 };
  }
  return current;
}

/**
 * 完整拉普拉斯金字塔双图融合。生产工作流按有重叠边界的有限条带/瓦片调用，
 * maximumPixels 是硬内存门禁，禁止整张超大全景一次进入浮点金字塔。
 */
export function blendRgbaMultiBand(left: Uint8Array, right: Uint8Array, mask: Uint8Array,
  width: number, height: number, options?: MultiBandBlendOptions, control?: MultiBandBlendControl): Uint8Array {
  const maximumPixels = options === undefined ? 2_000_000 : options.maximumPixels;
  if (width * height > maximumPixels) throw new RangeError('Multi-band tile exceeds its memory budget');
  const requestedLevels = clamp(options === undefined ? 5 : Math.round(options.levels), 2, 8);
  const estimatedBytes = estimateMultiBandBlendPeakBytes(width, height, requestedLevels);
  if (options?.maximumBytes !== undefined && estimatedBytes > options.maximumBytes) {
    throw new RangeError('Multi-band tile exceeds its byte memory budget');
  }
  checkCancellation(control);
  const leftGaussian = gaussianPyramid(toFloatRgba(left, width, height, control), requestedLevels, control);
  const rightGaussian = gaussianPyramid(toFloatRgba(right, width, height, control), leftGaussian.length, control);
  const maskGaussian = gaussianPyramid(toFloatMask(mask, width, height, control), leftGaussian.length, control);
  const reconstructed = reconstruct(blendLevels(
    laplacianPyramid(leftGaussian, control), laplacianPyramid(rightGaussian, control), maskGaussian, control
  ), control);
  const output = new Uint8Array(width * height * 4);
  // 重建结果仍是预乘域；在这里一次性反预乘回非预乘 RGBA。有效度过低的位置没有
  // 可信颜色，直接写透明，不放大拉普拉斯环带噪声。
  for (let index = 0; index < output.length; index += 4) {
    if (index % 4096 === 0) checkCancellation(control);
    // 反预乘必须用未截断的重建覆盖率。拉普拉斯重建可能让覆盖率略超过 1；
    // 先截到 1 再拿它做分母会把颜色按 1/coverage 放大，同色平场因此出现过冲亮带。
    const coverage = reconstructed.pixels[index + 3];
    const alpha = clamp(coverage, 0, 1);
    if (!Number.isFinite(coverage) || coverage <= MINIMUM_VALID_COVERAGE) {
      output[index] = 0;
      output[index + 1] = 0;
      output[index + 2] = 0;
      output[index + 3] = 0;
      continue;
    }
    output[index] = Math.round(clamp(reconstructed.pixels[index] / coverage, 0, 1) * 255);
    output[index + 1] = Math.round(clamp(reconstructed.pixels[index + 1] / coverage, 0, 1) * 255);
    output[index + 2] = Math.round(clamp(reconstructed.pixels[index + 2] / coverage, 0, 1) * 255);
    output[index + 3] = Math.round(alpha * 255);
  }
  checkCancellation(control);
  return output;
}
