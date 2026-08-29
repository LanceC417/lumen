export interface RasterSkyMaskOptions {
  /** 0 到 1；数值越高，越愿意保留颜色变化较大的天空。 */
  sensitivity: number;
  /** 0 到 64 像素；在最终连通结果上做边界羽化。 */
  featherRadius: number;
  /** 0 到 1；数值越高，越不容易跨过山脊、建筑等强边缘。 */
  edgeProtection: number;
}

export interface RasterStarMaskOptions {
  /** 0 到 1；数值越高，可检出对比度更低的星点。 */
  sensitivity: number;
  /** 0 到 8 像素；把局部峰值扩展为可编辑的软星点区域。 */
  radius: number;
  /** 0 到 255；低于该亮度的局部峰值不会进入星点蒙版。 */
  minimumBrightness: number;
  /** 0 到 1；要求次亮颜色通道至少达到最亮通道的这一比例，用于排除单通道热像素。 */
  colorProtection: number;
}

export interface RasterSkySceneAssessment {
  confidence: number;
  colorSupport: number;
  topSupport: number;
  strongEdgeRatio: number;
  sampleCount: number;
  plausible: boolean;
}

export interface RasterSemanticAnalysisSize {
  width: number;
  height: number;
}

export type RasterSemanticMaskPhase = 'analyzing' | 'feathering';
export type RasterSemanticMaskCheckpoint = (
  phase: RasterSemanticMaskPhase,
  completedRows: number,
  totalRows: number
) => void;
export type RasterSemanticMaskCancellationCheck = () => void;

const MAXIMUM_SKY_FEATHER_RADIUS = 64;
const MAXIMUM_STAR_RADIUS = 8;
const MAXIMUM_STAR_PAINT_VISITS = 80_000_000;
const MAXIMUM_STAR_CANDIDATES = 1_000_000;
const MAXIMUM_SKY_ASSESSMENT_SAMPLES = 32_768;

function clamp01(value: number): number {
  return Math.max(0, Math.min(1, value));
}

function smoothStep(value: number): number {
  const clamped = clamp01(value);
  return clamped * clamped * (3 - 2 * clamped);
}

function toByte(value: number): number {
  return Math.max(0, Math.min(255, Math.round(value)));
}

function assertUnit(value: number, label: string): void {
  if (!Number.isFinite(value) || value < 0 || value > 1) {
    throw new RangeError(`${label} must be between 0 and 1`);
  }
}

function validateRgba(rgba: Uint8Array, width: number, height: number): void {
  if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0 ||
    !Number.isSafeInteger(width * height) || rgba.length !== width * height * 4) {
    throw new RangeError('RGBA dimensions do not match the pixel buffer');
  }
}

/** 保持长宽比限制语义分析尺寸；蒙版在预览和导出阶段按归一坐标采样。 */
export function resolveSemanticAnalysisSize(
  width: number,
  height: number,
  longestEdge: number
): RasterSemanticAnalysisSize {
  if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0 ||
    !Number.isInteger(longestEdge) || longestEdge <= 0) {
    throw new RangeError('Semantic analysis dimensions must be positive integers');
  }
  const sourceLongestEdge = Math.max(width, height);
  if (sourceLongestEdge <= longestEdge) return { width, height };
  const scale = longestEdge / sourceLongestEdge;
  return {
    width: Math.max(1, Math.round(width * scale)),
    height: Math.max(1, Math.round(height * scale))
  };
}

function validateSkyOptions(options: RasterSkyMaskOptions): void {
  assertUnit(options.sensitivity, 'Sky sensitivity');
  assertUnit(options.edgeProtection, 'Sky edge protection');
  if (!Number.isInteger(options.featherRadius) || options.featherRadius < 0 ||
    options.featherRadius > MAXIMUM_SKY_FEATHER_RADIUS) {
    throw new RangeError(`Sky feather radius must be an integer from 0 to ${MAXIMUM_SKY_FEATHER_RADIUS}`);
  }
}

function validateStarOptions(options: RasterStarMaskOptions): void {
  assertUnit(options.sensitivity, 'Star sensitivity');
  assertUnit(options.colorProtection, 'Star color protection');
  if (!Number.isFinite(options.radius) || options.radius < 0 || options.radius > MAXIMUM_STAR_RADIUS) {
    throw new RangeError(`Star radius must be between 0 and ${MAXIMUM_STAR_RADIUS}`);
  }
  if (!Number.isFinite(options.minimumBrightness) || options.minimumBrightness < 0 ||
    options.minimumBrightness > 255) {
    throw new RangeError('Star minimum brightness must be between 0 and 255');
  }
}

function luminanceAt(rgba: Uint8Array, pixelIndex: number): number {
  const offset = pixelIndex * 4;
  return rgba[offset] * 0.2126 + rgba[offset + 1] * 0.7152 + rgba[offset + 2] * 0.0722;
}

/**
 * 在昂贵的逐像素传播之前先判断画面顶部是否具备基本天空特征。
 *
 * 旧实现会无条件把顶部颜色当作“天空模板”，因此白色天花板、墙面和室内拱顶也会
 * 获得高分。这里要求顶部区域同时具备冷色/蓝色、冷中性色或高色度暖霞之一，并把
 * 密集结构边缘作为反证。它有意采用保守策略：不确定时返回无天空，交给用户画笔补选，
 * 而不是生成一个看似成功但覆盖错误主体的蒙版。
 */
export function assessSkyScene(
  rgba: Uint8Array,
  width: number,
  height: number,
  sensitivity: number
): RasterSkySceneAssessment {
  validateRgba(rgba, width, height);
  assertUnit(sensitivity, 'Sky sensitivity');
  const bandHeight = Math.max(1, Math.min(height, Math.round(height * 0.28)));
  const aspect = width / bandHeight;
  const columns = Math.min(width, Math.max(1, Math.floor(Math.sqrt(MAXIMUM_SKY_ASSESSMENT_SAMPLES * aspect))));
  const rows = Math.min(bandHeight, Math.max(1, Math.floor(MAXIMUM_SKY_ASSESSMENT_SAMPLES / columns)));
  const topLimit = Math.max(1, Math.round(bandHeight * 0.38));
  let sampleCount = 0;
  let colorSupportSum = 0;
  let topSampleCount = 0;
  let topSupportedCount = 0;
  let strongEdgeCount = 0;
  for (let row = 0; row < rows; row += 1) {
    const y = rows <= 1 ? 0 : Math.round(row * (bandHeight - 1) / (rows - 1));
    for (let column = 0; column < columns; column += 1) {
      const x = columns <= 1 ? 0 : Math.round(column * (width - 1) / (columns - 1));
      const index = y * width + x;
      const offset = index * 4;
      if (rgba[offset + 3] < 32) continue;
      const red = rgba[offset];
      const green = rgba[offset + 1];
      const blue = rgba[offset + 2];
      const maximum = Math.max(red, green, blue);
      const minimum = Math.min(red, green, blue);
      const chroma = maximum - minimum;
      const luminance = red * 0.2126 + green * 0.7152 + blue * 0.0722;
      // 蓝天也可能偏青，因此以 B-R 与 G-R 的联合关系判断，不强制 B 必须大于 G。
      const blueSupport = smoothStep((blue - red - 3) / 42) *
        smoothStep((green - red + 5) / 30);
      // 阴天天空允许接近中性，但必须略偏冷；纯灰或暖白室内表面不作为天空证据。
      const coolNeutralSupport = chroma <= 30 && luminance >= 34 && luminance <= 238 &&
        blue >= red + 2 && blue >= green - 6 ? 0.62 : 0;
      // 日落可以偏暖，但必须有明确色度，避免米白色天花板进入模型。
      const warmSupport = red - blue >= 18 && green - blue >= 3 && chroma >= 28 &&
        luminance >= 35 && luminance <= 242
        ? 0.54 * smoothStep((chroma - 18) / 70) : 0;
      const colorSupport = Math.max(blueSupport, coolNeutralSupport, warmSupport);
      colorSupportSum += colorSupport;
      if (y < topLimit) {
        topSampleCount += 1;
        if (colorSupport >= 0.34) topSupportedCount += 1;
      }

      let gradient = 0;
      let neighborCount = 0;
      if (x > 0) {
        gradient += Math.abs(luminance - luminanceAt(rgba, index - 1));
        neighborCount += 1;
      }
      if (y > 0) {
        gradient += Math.abs(luminance - luminanceAt(rgba, index - width));
        neighborCount += 1;
      }
      if (neighborCount > 0 && gradient / neighborCount >= 30) strongEdgeCount += 1;
      sampleCount += 1;
    }
  }
  if (sampleCount === 0) {
    return {
      confidence: 0, colorSupport: 0, topSupport: 0, strongEdgeRatio: 1,
      sampleCount: 0, plausible: false
    };
  }
  const colorSupport = colorSupportSum / sampleCount;
  const topSupport = topSampleCount === 0 ? 0 : topSupportedCount / topSampleCount;
  const strongEdgeRatio = strongEdgeCount / sampleCount;
  const confidence = clamp01(
    colorSupport * 0.70 + topSupport * 0.16 + (1 - strongEdgeRatio) * 0.14
  );
  const threshold = 0.48 - sensitivity * 0.08;
  return {
    confidence,
    colorSupport,
    topSupport,
    strongEdgeRatio,
    sampleCount,
    plausible: confidence >= threshold && topSupport >= 0.12
  };
}

function boostedStarLuminance(rgba: Uint8Array, pixelIndex: number): number {
  const offset = pixelIndex * 4;
  const red = rgba[offset];
  const green = rgba[offset + 1];
  const blue = rgba[offset + 2];
  const alpha = rgba[offset + 3] / 255;
  const weighted = red * 0.2126 + green * 0.7152 + blue * 0.0722;
  return (weighted * 0.70 + Math.max(red, green, blue) * 0.30) * alpha;
}

function emitCheckpoint(
  checkpoint: RasterSemanticMaskCheckpoint | undefined,
  cancellationCheck: RasterSemanticMaskCancellationCheck | undefined,
  phase: RasterSemanticMaskPhase,
  completed: number,
  total: number
): void {
  if (cancellationCheck !== undefined) {
    cancellationCheck();
  }
  if (checkpoint !== undefined) {
    checkpoint(phase, completed, total);
  }
}

function featherCoverage(
  source: Uint8Array,
  width: number,
  height: number,
  radius: number,
  checkpoint?: RasterSemanticMaskCheckpoint,
  cancellationCheck?: RasterSemanticMaskCancellationCheck
): Uint8Array {
  if (radius <= 0) {
    return source;
  }
  const horizontal = new Uint8Array(source.length);
  const output = new Uint8Array(source.length);
  for (let y = 0; y < height; y += 1) {
    const rowOffset = y * width;
    let sum = 0;
    const initialRight = Math.min(width - 1, radius);
    for (let x = 0; x <= initialRight; x += 1) {
      sum += source[rowOffset + x];
    }
    for (let x = 0; x < width; x += 1) {
      if (x > 0) {
        const removeX = x - radius - 1;
        const addX = x + radius;
        if (removeX >= 0) {
          sum -= source[rowOffset + removeX];
        }
        if (addX < width) {
          sum += source[rowOffset + addX];
        }
      }
      const left = Math.max(0, x - radius);
      const right = Math.min(width - 1, x + radius);
      horizontal[rowOffset + x] = toByte(sum / (right - left + 1));
    }
    if (y % 64 === 0) {
      emitCheckpoint(checkpoint, cancellationCheck, 'feathering', y, height * 2);
    }
  }

  for (let x = 0; x < width; x += 1) {
    let sum = 0;
    const initialBottom = Math.min(height - 1, radius);
    for (let y = 0; y <= initialBottom; y += 1) {
      sum += horizontal[y * width + x];
    }
    for (let y = 0; y < height; y += 1) {
      if (y > 0) {
        const removeY = y - radius - 1;
        const addY = y + radius;
        if (removeY >= 0) {
          sum -= horizontal[removeY * width + x];
        }
        if (addY < height) {
          sum += horizontal[addY * width + x];
        }
      }
      const top = Math.max(0, y - radius);
      const bottom = Math.min(height - 1, y + radius);
      output[y * width + x] = toByte(sum / (bottom - top + 1));
    }
    if (x % 128 === 0) {
      emitCheckpoint(checkpoint, cancellationCheck, 'feathering', height + x, height + width);
    }
  }
  emitCheckpoint(checkpoint, cancellationCheck, 'feathering', height + width, height + width);
  return output;
}

/**
 * 离线天空启发式：先从图像顶部建立场景自适应颜色模型，再用颜色、亮度梯度和垂直先验计算
 * 每像素可信度，并且只允许可信度沿上一行的相邻像素向下传播。因此与顶部不连通的蓝色水面、
 * 玻璃或衣物不会仅凭颜色被当作天空。它不是通用神经网络分割器，复杂树枝和倒影仍建议画笔修边。
 */
export function createSkyMaskCoverage(
  rgba: Uint8Array,
  width: number,
  height: number,
  options: RasterSkyMaskOptions,
  checkpoint?: RasterSemanticMaskCheckpoint,
  cancellationCheck?: RasterSemanticMaskCancellationCheck
): Uint8Array {
  validateRgba(rgba, width, height);
  validateSkyOptions(options);
  const scene = assessSkyScene(rgba, width, height, options.sensitivity);
  if (!scene.plausible) {
    emitCheckpoint(checkpoint, cancellationCheck, 'analyzing', height, height);
    return new Uint8Array(width * height);
  }
  const topBandHeight = Math.max(1, Math.min(64, Math.round(height * 0.04)));
  const stride = Math.max(1, Math.ceil(width * topBandHeight / 8192));
  let sampleCount = 0;
  let redSum = 0;
  let greenSum = 0;
  let blueSum = 0;
  let redSquareSum = 0;
  let greenSquareSum = 0;
  let blueSquareSum = 0;
  for (let index = 0; index < width * topBandHeight; index += stride) {
    const offset = index * 4;
    if (rgba[offset + 3] < 16) {
      continue;
    }
    const red = rgba[offset];
    const green = rgba[offset + 1];
    const blue = rgba[offset + 2];
    redSum += red;
    greenSum += green;
    blueSum += blue;
    redSquareSum += red * red;
    greenSquareSum += green * green;
    blueSquareSum += blue * blue;
    sampleCount += 1;
  }
  if (sampleCount === 0) {
    return new Uint8Array(width * height);
  }
  const referenceRed = redSum / sampleCount;
  const referenceGreen = greenSum / sampleCount;
  const referenceBlue = blueSum / sampleCount;
  const variance = Math.max(0,
    (redSquareSum + greenSquareSum + blueSquareSum) / sampleCount -
    referenceRed * referenceRed - referenceGreen * referenceGreen - referenceBlue * referenceBlue
  );
  const referenceSpread = Math.sqrt(variance);
  // 顶部越杂乱越不能无限放宽颜色距离，否则室内结构会反过来扩大错误选区。
  const colorTolerance = 44 + options.sensitivity * 76 + Math.min(30, referenceSpread * 0.45);
  const edgeStart = 5 + (1 - options.edgeProtection) * 8;
  const edgeWidth = 22 + (1 - options.edgeProtection) * 52;
  const cutoff = 0.38 - options.sensitivity * 0.18;
  let coverage = new Uint8Array(width * height);

  for (let y = 0; y < height; y += 1) {
    const verticalPrior = Math.max(0.05, 1 - (y / Math.max(1, height - 1)) * 0.82);
    for (let x = 0; x < width; x += 1) {
      const index = y * width + x;
      const offset = index * 4;
      const alpha = rgba[offset + 3] / 255;
      if (alpha <= 0) {
        coverage[index] = 0;
        continue;
      }
      const red = rgba[offset];
      const green = rgba[offset + 1];
      const blue = rgba[offset + 2];
      const redDelta = red - referenceRed;
      const greenDelta = green - referenceGreen;
      const blueDelta = blue - referenceBlue;
      const colorDistance = Math.sqrt(redDelta * redDelta + greenDelta * greenDelta + blueDelta * blueDelta);
      const colorSimilarity = 1 - smoothStep(colorDistance / colorTolerance);
      const left = x <= 0 ? index : index - 1;
      const right = x >= width - 1 ? index : index + 1;
      const top = y <= 0 ? index : index - width;
      const bottom = y >= height - 1 ? index : index + width;
      const centerLuminance = luminanceAt(rgba, index);
      const gradient = (
        Math.abs(centerLuminance - luminanceAt(rgba, left)) +
        Math.abs(centerLuminance - luminanceAt(rgba, right)) +
        Math.abs(centerLuminance - luminanceAt(rgba, top)) +
        Math.abs(centerLuminance - luminanceAt(rgba, bottom))
      ) * 0.25;
      const edgeTrust = 1 - smoothStep((gradient - edgeStart) / edgeWidth);
      const maximumChannel = Math.max(red, green, blue);
      const minimumChannel = Math.min(red, green, blue);
      const neutralSky = 1 - smoothStep((maximumChannel - minimumChannel) / 86);
      const blueSky = smoothStep((blue - Math.max(red, green) + 18) / 82);
      const warmSky = smoothStep((red - blue + 12) / 105) *
        smoothStep((green - blue + 8) / 80) * verticalPrior;
      const sceneColorSupport = Math.max(neutralSky * 0.65, blueSky, warmSky * 0.72);
      const baseConfidence = clamp01(
        colorSimilarity * 0.60 + edgeTrust * 0.16 + sceneColorSupport * 0.10 + verticalPrior * 0.14
      );
      let connectedSupport = 1;
      if (y > 0) {
        connectedSupport = coverage[index - width] / 255;
        if (x > 0) {
          connectedSupport = Math.max(connectedSupport, coverage[index - width - 1] / 255);
        }
        if (x + 1 < width) {
          connectedSupport = Math.max(connectedSupport, coverage[index - width + 1] / 255);
        }
      }
      const connectedConfidence = baseConfidence * (0.16 + connectedSupport * 0.84);
      const selected = smoothStep((connectedConfidence - cutoff) / Math.max(0.08, 1 - cutoff));
      coverage[index] = toByte(selected * alpha * 255);
    }
    if (y % 32 === 0) {
      emitCheckpoint(checkpoint, cancellationCheck, 'analyzing', y, height);
    }
  }
  emitCheckpoint(checkpoint, cancellationCheck, 'analyzing', height, height);
  coverage = featherCoverage(
    coverage, width, height, options.featherRadius, checkpoint, cancellationCheck
  );
  // 羽化不能把覆盖率扩散到完全透明像素。
  for (let index = 0; index < coverage.length; index += 1) {
    coverage[index] = Math.min(coverage[index], rgba[index * 4 + 3]);
  }
  return coverage;
}

/** 地景定义为同一可见像素域内天空蒙版的精确互补，保证二者不会产生未覆盖的接缝。 */
export function createGroundMaskCoverage(
  rgba: Uint8Array,
  width: number,
  height: number,
  options: RasterSkyMaskOptions,
  checkpoint?: RasterSemanticMaskCheckpoint,
  cancellationCheck?: RasterSemanticMaskCancellationCheck
): Uint8Array {
  const sky = createSkyMaskCoverage(rgba, width, height, options, checkpoint, cancellationCheck);
  const ground = new Uint8Array(sky.length);
  for (let index = 0; index < sky.length; index += 1) {
    ground[index] = Math.max(0, rgba[index * 4 + 3] - sky[index]);
    if (index % 262_144 === 0 && cancellationCheck !== undefined) {
      cancellationCheck();
    }
  }
  return ground;
}

function histogramPercentile(histogram: Uint32Array, pixelCount: number, percentile: number): number {
  const target = Math.max(1, Math.ceil(pixelCount * percentile));
  let accumulated = 0;
  for (let value = 0; value < histogram.length; value += 1) {
    accumulated += histogram[value];
    if (accumulated >= target) {
      return value;
    }
  }
  return 255;
}

/**
 * 离线星点启发式：使用场景自适应亮度分位数、5×5 局部背景、3×3 局部峰值和多通道
 * 色彩一致性检测。亮度使用“Rec.709 + 最亮通道”混合，能保留有颜色的恒星；只在单个颜色
 * 通道突出的热像素会被 colorProtection 排除。输出是软覆盖率，不会改动源图。
 */
export function createStarMaskCoverage(
  rgba: Uint8Array,
  width: number,
  height: number,
  options: RasterStarMaskOptions,
  checkpoint?: RasterSemanticMaskCheckpoint,
  cancellationCheck?: RasterSemanticMaskCancellationCheck
): Uint8Array {
  validateRgba(rgba, width, height);
  validateStarOptions(options);
  const pixelCount = width * height;
  const luminance = new Uint8Array(pixelCount);
  const histogram = new Uint32Array(256);
  for (let index = 0; index < pixelCount; index += 1) {
    const value = toByte(boostedStarLuminance(rgba, index));
    luminance[index] = value;
    histogram[value] += 1;
    if (index % 262_144 === 0 && cancellationCheck !== undefined) {
      cancellationCheck();
    }
  }
  const percentile = histogramPercentile(histogram, pixelCount, 0.985);
  const brightnessThreshold = Math.max(options.minimumBrightness, percentile - options.sensitivity * 18);
  const contrastThreshold = 9 + (1 - options.sensitivity) * 27;
  const compactThreshold = 3 + (1 - options.sensitivity) * 12;
  const output = new Uint8Array(pixelCount);
  if (width < 5 || height < 5) {
    return output;
  }

  const columnSums = new Uint16Array(width);
  for (let y = 0; y < 5; y += 1) {
    const rowOffset = y * width;
    for (let x = 0; x < width; x += 1) {
      columnSums[x] += luminance[rowOffset + x];
    }
  }
  let candidateCount = 0;
  let paintVisits = 0;
  const integerRadius = Math.ceil(options.radius);
  for (let y = 2; y < height - 2; y += 1) {
    if (y > 2) {
      const removeOffset = (y - 3) * width;
      const addOffset = (y + 2) * width;
      for (let x = 0; x < width; x += 1) {
        columnSums[x] = columnSums[x] - luminance[removeOffset + x] + luminance[addOffset + x];
      }
    }
    let boxSum = columnSums[0] + columnSums[1] + columnSums[2] + columnSums[3] + columnSums[4];
    for (let x = 2; x < width - 2; x += 1) {
      if (x > 2) {
        boxSum += columnSums[x + 2] - columnSums[x - 3];
      }
      const index = y * width + x;
      const center = luminance[index];
      if (center < brightnessThreshold || center < luminance[index - width - 1] ||
        center < luminance[index - width] || center < luminance[index - width + 1] ||
        center < luminance[index - 1] || center < luminance[index + 1] ||
        center < luminance[index + width - 1] || center < luminance[index + width] ||
        center < luminance[index + width + 1]) {
        continue;
      }
      const localBackground = boxSum / 25;
      const contrast = center - localBackground;
      if (contrast < contrastThreshold) {
        continue;
      }
      const shoulder = (
        luminance[index - width] + luminance[index + width] +
        luminance[index - 1] + luminance[index + 1]
      ) * 0.25;
      const compactContrast = center - shoulder;
      if (compactContrast < compactThreshold) {
        continue;
      }
      // 星点应是紧凑峰值。大面积高光在 5×5 邻域内会有很多接近峰值的像素；即使位于
      // 高光边缘，也不能因为局部均值下降而被误判成一串星点。
      let nearPeakCount = 0;
      const nearPeakThreshold = center - Math.max(4, compactThreshold * 0.75);
      for (let peakY = y - 2; peakY <= y + 2; peakY += 1) {
        for (let peakX = x - 2; peakX <= x + 2; peakX += 1) {
          if (luminance[peakY * width + peakX] >= nearPeakThreshold) {
            nearPeakCount += 1;
          }
        }
      }
      if (nearPeakCount > 6) {
        continue;
      }
      const offset = index * 4;
      const red = rgba[offset];
      const green = rgba[offset + 1];
      const blue = rgba[offset + 2];
      const maximum = Math.max(red, green, blue);
      const minimum = Math.min(red, green, blue);
      const middle = red + green + blue - maximum - minimum;
      const colorCoherence = maximum <= 0 ? 0 : middle / maximum;
      if (colorCoherence < options.colorProtection) {
        continue;
      }
      candidateCount += 1;
      if (candidateCount > MAXIMUM_STAR_CANDIDATES) {
        throw new RangeError('Star detection exceeds the bounded work limit');
      }
      const contrastScore = smoothStep((contrast - contrastThreshold) / Math.max(12, 96 - contrastThreshold));
      const brightnessScore = smoothStep(
        (center - brightnessThreshold) / Math.max(12, 255 - brightnessThreshold)
      );
      const compactScore = smoothStep((compactContrast - compactThreshold) / 72);
      const colorScore = smoothStep(
        (colorCoherence - options.colorProtection) / Math.max(0.05, 1 - options.colorProtection)
      );
      const seed = toByte((0.48 * contrastScore + 0.26 * brightnessScore +
        0.16 * compactScore + 0.10 * colorScore) * rgba[offset + 3]);
      if (seed <= 0) {
        continue;
      }
      if (options.radius <= 0) {
        output[index] = Math.max(output[index], seed);
        continue;
      }
      const diameter = integerRadius * 2 + 1;
      paintVisits += diameter * diameter;
      if (paintVisits > MAXIMUM_STAR_PAINT_VISITS) {
        throw new RangeError('Star mask painting exceeds the bounded work limit');
      }
      for (let deltaY = -integerRadius; deltaY <= integerRadius; deltaY += 1) {
        const targetY = y + deltaY;
        if (targetY < 0 || targetY >= height) {
          continue;
        }
        for (let deltaX = -integerRadius; deltaX <= integerRadius; deltaX += 1) {
          const targetX = x + deltaX;
          if (targetX < 0 || targetX >= width) {
            continue;
          }
          const distance = Math.hypot(deltaX, deltaY);
          if (distance > options.radius) {
            continue;
          }
          const radial = options.radius <= 0.001 ? 1 : 1 - smoothStep(distance / options.radius);
          const targetIndex = targetY * width + targetX;
          const value = toByte(seed * radial * (rgba[targetIndex * 4 + 3] / 255));
          output[targetIndex] = Math.max(output[targetIndex], value);
        }
      }
    }
    if (y % 32 === 0) {
      emitCheckpoint(checkpoint, cancellationCheck, 'analyzing', y, height);
    }
  }
  emitCheckpoint(checkpoint, cancellationCheck, 'analyzing', height, height);
  return output;
}
