export interface AlignmentLumaImage {
  pixels: Float32Array;
  width: number;
  height: number;
}

export interface AlignmentEstimate {
  /** 参考帧坐标映射到当前帧时需要增加的水平位移。 */
  dx: number;
  /** 参考帧坐标映射到当前帧时需要增加的垂直位移。 */
  dy: number;
  /** 参考帧映射到当前帧时，绕画面中心应用的顺时针弧度。 */
  rotationRadians: number;
  /** 参考帧映射到当前帧时，绕画面中心应用的均匀尺度。 */
  scale: number;
  /** 最终梯度特征的零均值归一化相关系数。 */
  score: number;
  /** 综合相关峰、纹理和峰值唯一性的 0..1 置信度。 */
  confidence: number;
  /** 位移后两张图仍共同覆盖的面积比例。 */
  overlapRatio: number;
  /** 最佳峰与次佳、空间上分离的候选峰之差。 */
  peakMargin: number;
}

export interface AlignmentSearchControl {
  checkpoint?: () => void;
}

interface AlignmentPyramidLevel {
  luma: AlignmentLumaImage;
  feature: AlignmentLumaImage;
}

interface CandidateScore {
  dx: number;
  dy: number;
  score: number;
}

interface SimilarityCandidateScore extends CandidateScore {
  rotationRadians: number;
  scale: number;
}

interface SimilarityShapeSearchResult {
  best: SimilarityCandidateScore;
}

export interface AlignmentPoint {
  x: number;
  y: number;
}

interface SearchWindowResult {
  best: CandidateScore;
  secondScore: number;
}

const MIN_PYRAMID_EDGE: number = 72;
const SCORE_SAMPLE_BUDGET: number = 48_000;
const CHECKPOINT_CANDIDATE_INTERVAL: number = 8;
const DEFAULT_MAXIMUM_ROTATION_RADIANS: number = Math.PI * 8 / 180;
const DEFAULT_MAXIMUM_SCALE_DELTA: number = 0.08;

function clamp(value: number, minimum: number, maximum: number): number {
  return Math.max(minimum, Math.min(maximum, value));
}

function requireImage(image: AlignmentLumaImage): void {
  if (!Number.isInteger(image.width) || !Number.isInteger(image.height) ||
    image.width < 16 || image.height < 16 || image.pixels.length !== image.width * image.height) {
    throw new RangeError('Alignment image dimensions do not match its luma buffer');
  }
}

/** 对单通道浮点图做双线性采样；越界返回 NaN，调用方不能静默使用黑边。 */
export function sampleAlignmentBilinear(image: AlignmentLumaImage, x: number, y: number): number {
  if (x < 0 || y < 0 || x > image.width - 1 || y > image.height - 1) {
    return Number.NaN;
  }
  const x0 = Math.floor(x);
  const y0 = Math.floor(y);
  const x1 = Math.min(image.width - 1, x0 + 1);
  const y1 = Math.min(image.height - 1, y0 + 1);
  const fractionX = x - x0;
  const fractionY = y - y0;
  const top = image.pixels[y0 * image.width + x0] * (1 - fractionX) +
    image.pixels[y0 * image.width + x1] * fractionX;
  const bottom = image.pixels[y1 * image.width + x0] * (1 - fractionX) +
    image.pixels[y1 * image.width + x1] * fractionX;
  return top * (1 - fractionY) + bottom * fractionY;
}

/** 位移后共同覆盖比例，不受图像内容影响，可用于在合成前拒绝过小交集。 */
export function alignmentOverlapRatio(width: number, height: number, dx: number, dy: number): number {
  if (width <= 0 || height <= 0 || !Number.isFinite(dx) || !Number.isFinite(dy)) {
    return 0;
  }
  const overlapWidth = Math.max(0, width - Math.abs(dx));
  const overlapHeight = Math.max(0, height - Math.abs(dy));
  return overlapWidth * overlapHeight / (width * height);
}

/**
 * 将参考帧坐标映射到当前帧。dx/dy 是画面中心经过旋转和缩放后的额外位移，
 * 因而同一个定义可以直接按缩略图与原图的尺寸比例换算平移量。
 */
export function mapAlignmentSimilarityPoint(width: number, height: number, x: number, y: number,
  dx: number, dy: number, rotationRadians: number, scale: number): AlignmentPoint {
  const centerX = (width - 1) * 0.5;
  const centerY = (height - 1) * 0.5;
  const relativeX = x - centerX;
  const relativeY = y - centerY;
  const cosine = Math.cos(rotationRadians);
  const sine = Math.sin(rotationRadians);
  return {
    x: centerX + scale * (cosine * relativeX - sine * relativeY) + dx,
    y: centerY + scale * (sine * relativeX + cosine * relativeY) + dy
  };
}

function clipPolygonHalfPlane(polygon: AlignmentPoint[], coefficientX: number, coefficientY: number,
  constant: number): AlignmentPoint[] {
  const output: AlignmentPoint[] = [];
  if (polygon.length === 0) {
    return output;
  }
  let previous = polygon[polygon.length - 1];
  let previousValue = coefficientX * previous.x + coefficientY * previous.y + constant;
  for (let index = 0; index < polygon.length; index += 1) {
    const current = polygon[index];
    const currentValue = coefficientX * current.x + coefficientY * current.y + constant;
    const previousInside = previousValue >= 0;
    const currentInside = currentValue >= 0;
    if (previousInside !== currentInside) {
      const denominator = previousValue - currentValue;
      const fraction = Math.abs(denominator) < 0.0000001 ? 0 : previousValue / denominator;
      output.push({
        x: previous.x + (current.x - previous.x) * fraction,
        y: previous.y + (current.y - previous.y) * fraction
      });
    }
    if (currentInside) {
      output.push(current);
    }
    previous = current;
    previousValue = currentValue;
  }
  return output;
}

function polygonArea(polygon: AlignmentPoint[]): number {
  let twiceArea = 0;
  for (let index = 0; index < polygon.length; index += 1) {
    const next = polygon[(index + 1) % polygon.length];
    twiceArea += polygon[index].x * next.y - next.x * polygon[index].y;
  }
  return Math.abs(twiceArea) * 0.5;
}

/** 参考画幅与相似变换后当前画幅的精确凸多边形交叠比例。 */
export function alignmentSimilarityOverlapRatio(width: number, height: number, dx: number, dy: number,
  rotationRadians: number, scale: number): number {
  if (width <= 0 || height <= 0 || !Number.isFinite(dx) || !Number.isFinite(dy) ||
    !Number.isFinite(rotationRadians) || !Number.isFinite(scale) || scale <= 0) {
    return 0;
  }
  const centerX = (width - 1) * 0.5;
  const centerY = (height - 1) * 0.5;
  const cosine = Math.cos(rotationRadians) * scale;
  const sine = Math.sin(rotationRadians) * scale;
  const translationX = centerX + dx - cosine * centerX + sine * centerY;
  const translationY = centerY + dy - sine * centerX - cosine * centerY;
  let polygon: AlignmentPoint[] = [
    { x: 0, y: 0 }, { x: width, y: 0 }, { x: width, y: height }, { x: 0, y: height }
  ];
  // 当前帧合法域：0 <= a*x+b*y+t <= width/height。逐半平面裁剪可避免
  // 仅以旋转矩形包围盒冒充真实重叠面积。
  polygon = clipPolygonHalfPlane(polygon, cosine, -sine, translationX);
  polygon = clipPolygonHalfPlane(polygon, -cosine, sine, width - translationX);
  polygon = clipPolygonHalfPlane(polygon, sine, cosine, translationY);
  polygon = clipPolygonHalfPlane(polygon, -sine, -cosine, height - translationY);
  return clamp(polygonArea(polygon) / (width * height), 0, 1);
}

function downsampleHalf(source: AlignmentLumaImage): AlignmentLumaImage {
  const width = Math.max(1, Math.floor(source.width / 2));
  const height = Math.max(1, Math.floor(source.height / 2));
  const pixels = new Float32Array(width * height);
  for (let y = 0; y < height; y += 1) {
    const sourceY = y * 2;
    const nextY = Math.min(source.height - 1, sourceY + 1);
    for (let x = 0; x < width; x += 1) {
      const sourceX = x * 2;
      const nextX = Math.min(source.width - 1, sourceX + 1);
      pixels[y * width + x] = (
        source.pixels[sourceY * source.width + sourceX] +
        source.pixels[sourceY * source.width + nextX] +
        source.pixels[nextY * source.width + sourceX] +
        source.pixels[nextY * source.width + nextX]
      ) * 0.25;
    }
  }
  return { pixels, width, height };
}

/**
 * 亮度先转为带符号的结构特征：Sobel 梯度方向与 Laplacian 同时参与。
 * 相比直接亮度相关，这对 HDR 曝光差和延时亮度漂移更稳定，但仍只求平移。
 */
function createStructureFeature(source: AlignmentLumaImage): AlignmentLumaImage {
  const pixels = new Float32Array(source.width * source.height);
  for (let y = 1; y < source.height - 1; y += 1) {
    for (let x = 1; x < source.width - 1; x += 1) {
      const upperLeft = source.pixels[(y - 1) * source.width + x - 1];
      const upper = source.pixels[(y - 1) * source.width + x];
      const upperRight = source.pixels[(y - 1) * source.width + x + 1];
      const left = source.pixels[y * source.width + x - 1];
      const center = source.pixels[y * source.width + x];
      const right = source.pixels[y * source.width + x + 1];
      const lowerLeft = source.pixels[(y + 1) * source.width + x - 1];
      const lower = source.pixels[(y + 1) * source.width + x];
      const lowerRight = source.pixels[(y + 1) * source.width + x + 1];
      const gradientX = (upperRight + right * 2 + lowerRight) -
        (upperLeft + left * 2 + lowerLeft);
      const gradientY = (lowerLeft + lower * 2 + lowerRight) -
        (upperLeft + upper * 2 + upperRight);
      const laplacian = center * 4 - left - right - upper - lower;
      // 保留方向符号，Laplacian 抑制大面积平滑曝光变化。
      pixels[y * source.width + x] = gradientX * 0.34 + gradientY * 0.21 + laplacian * 0.90;
    }
  }
  return { pixels, width: source.width, height: source.height };
}

function buildPyramid(source: AlignmentLumaImage): AlignmentPyramidLevel[] {
  const levels: AlignmentPyramidLevel[] = [];
  let current = source;
  while (true) {
    levels.push({ luma: current, feature: createStructureFeature(current) });
    if (Math.min(current.width, current.height) < MIN_PYRAMID_EDGE * 2) {
      break;
    }
    current = downsampleHalf(current);
  }
  return levels;
}

function featureTexture(feature: AlignmentLumaImage): number {
  const step = Math.max(1, Math.ceil(Math.sqrt(feature.pixels.length / 32_768)));
  let count = 0;
  let sum = 0;
  let sumSquares = 0;
  for (let y = 1; y < feature.height - 1; y += step) {
    for (let x = 1; x < feature.width - 1; x += step) {
      const value = feature.pixels[y * feature.width + x];
      sum += value;
      sumSquares += value * value;
      count += 1;
    }
  }
  if (count === 0) {
    return 0;
  }
  const variance = Math.max(0, sumSquares / count - (sum / count) * (sum / count));
  return clamp(Math.sqrt(variance) / 0.08, 0, 1);
}

function correlationScore(reference: AlignmentLumaImage, current: AlignmentLumaImage,
  dx: number, dy: number): number {
  const startX = Math.max(1, Math.ceil(-dx + 1));
  const endX = Math.min(reference.width - 1, Math.floor(current.width - 1 - dx));
  const startY = Math.max(1, Math.ceil(-dy + 1));
  const endY = Math.min(reference.height - 1, Math.floor(current.height - 1 - dy));
  const area = Math.max(0, endX - startX) * Math.max(0, endY - startY);
  if (area < 256) {
    return -2;
  }
  const sampleStep = Math.max(1, Math.ceil(Math.sqrt(area / SCORE_SAMPLE_BUDGET)));
  let count = 0;
  let sumA = 0;
  let sumB = 0;
  let sumAA = 0;
  let sumBB = 0;
  let sumAB = 0;
  for (let y = startY; y < endY; y += sampleStep) {
    for (let x = startX; x < endX; x += sampleStep) {
      const a = reference.pixels[y * reference.width + x];
      const b = sampleAlignmentBilinear(current, x + dx, y + dy);
      if (!Number.isFinite(b)) {
        continue;
      }
      sumA += a;
      sumB += b;
      sumAA += a * a;
      sumBB += b * b;
      sumAB += a * b;
      count += 1;
    }
  }
  if (count < 64) {
    return -2;
  }
  const covariance = sumAB - sumA * sumB / count;
  const varianceA = sumAA - sumA * sumA / count;
  const varianceB = sumBB - sumB * sumB / count;
  const denominator = Math.sqrt(Math.max(0, varianceA) * Math.max(0, varianceB));
  return denominator < 0.0000001 ? -2 : covariance / denominator;
}

function searchWindow(reference: AlignmentLumaImage, current: AlignmentLumaImage,
  centerX: number, centerY: number, radiusX: number, radiusY: number, step: number,
  maximumX: number, maximumY: number, control?: AlignmentSearchControl): SearchWindowResult {
  let best: CandidateScore = { dx: centerX, dy: centerY, score: -2 };
  const candidates: CandidateScore[] = [];
  let candidateCount = 0;
  for (let dy = centerY - radiusY; dy <= centerY + radiusY + 0.0001; dy += step) {
    for (let dx = centerX - radiusX; dx <= centerX + radiusX + 0.0001; dx += step) {
      if (Math.abs(dx) > maximumX || Math.abs(dy) > maximumY) {
        continue;
      }
      const score = correlationScore(reference, current, dx, dy);
      const candidate: CandidateScore = { dx, dy, score };
      candidates.push(candidate);
      if (score > best.score) {
        best = candidate;
      }
      candidateCount += 1;
      if (candidateCount % CHECKPOINT_CANDIDATE_INTERVAL === 0 && control !== undefined &&
        control.checkpoint !== undefined) {
        control.checkpoint();
      }
    }
  }
  let secondScore = -2;
  // 相邻的亚像素采样天然高度相关；次峰必须至少离开约 2 个像素，
  // 否则“峰值裕量”只是在测量同一个相关峰的宽度。
  const separatedDistance = Math.max(step * 3.5, 2);
  for (let index = 0; index < candidates.length; index += 1) {
    const candidate = candidates[index];
    if (Math.hypot(candidate.dx - best.dx, candidate.dy - best.dy) >= separatedDistance) {
      secondScore = Math.max(secondScore, candidate.score);
    }
  }
  return { best, secondScore };
}

function parabolicDelta(left: number, center: number, right: number): number {
  const denominator = left - center * 2 + right;
  if (!Number.isFinite(denominator) || Math.abs(denominator) < 0.000001 || denominator >= 0) {
    return 0;
  }
  return clamp(0.5 * (left - right) / denominator, -0.75, 0.75);
}

function similarityCorrelationScore(reference: AlignmentLumaImage, current: AlignmentLumaImage,
  dx: number, dy: number, rotationRadians: number, scale: number): number {
  const overlap = alignmentSimilarityOverlapRatio(
    reference.width, reference.height, dx, dy, rotationRadians, scale
  );
  if (overlap < 0.35) {
    return -2;
  }
  const area = Math.max(0, (reference.width - 2) * (reference.height - 2) * overlap);
  const sampleStep = Math.max(1, Math.ceil(Math.sqrt(area / SCORE_SAMPLE_BUDGET)));
  const centerX = (reference.width - 1) * 0.5;
  const centerY = (reference.height - 1) * 0.5;
  const cosine = Math.cos(rotationRadians) * scale;
  const sine = Math.sin(rotationRadians) * scale;
  const translationX = centerX + dx - cosine * centerX + sine * centerY;
  const translationY = centerY + dy - sine * centerX - cosine * centerY;
  let count = 0;
  let sumA = 0;
  let sumB = 0;
  let sumAA = 0;
  let sumBB = 0;
  let sumAB = 0;
  for (let y = 1; y < reference.height - 1; y += sampleStep) {
    for (let x = 1; x < reference.width - 1; x += sampleStep) {
      const sourceX = cosine * x - sine * y + translationX;
      const sourceY = sine * x + cosine * y + translationY;
      if (sourceX < 1 || sourceY < 1 || sourceX > current.width - 2 || sourceY > current.height - 2) {
        continue;
      }
      const a = reference.pixels[y * reference.width + x];
      const b = sampleAlignmentBilinear(current, sourceX, sourceY);
      if (!Number.isFinite(b)) {
        continue;
      }
      sumA += a;
      sumB += b;
      sumAA += a * a;
      sumBB += b * b;
      sumAB += a * b;
      count += 1;
    }
  }
  if (count < 64) {
    return -2;
  }
  const covariance = sumAB - sumA * sumB / count;
  const varianceA = sumAA - sumA * sumA / count;
  const varianceB = sumBB - sumB * sumB / count;
  const denominator = Math.sqrt(Math.max(0, varianceA) * Math.max(0, varianceB));
  return denominator < 0.0000001 ? -2 : covariance / denominator;
}

function searchSimilarityTranslation(reference: AlignmentLumaImage, current: AlignmentLumaImage,
  centerX: number, centerY: number, radiusX: number, radiusY: number, step: number,
  maximumX: number, maximumY: number, rotationRadians: number, scale: number,
  control?: AlignmentSearchControl): SearchWindowResult {
  let best: CandidateScore = { dx: centerX, dy: centerY, score: -2 };
  const candidates: CandidateScore[] = [];
  let candidateCount = 0;
  for (let dy = centerY - radiusY; dy <= centerY + radiusY + 0.0001; dy += step) {
    for (let dx = centerX - radiusX; dx <= centerX + radiusX + 0.0001; dx += step) {
      if (Math.abs(dx) > maximumX || Math.abs(dy) > maximumY) {
        continue;
      }
      const score = similarityCorrelationScore(reference, current, dx, dy, rotationRadians, scale);
      const candidate: CandidateScore = { dx, dy, score };
      candidates.push(candidate);
      if (score > best.score) {
        best = candidate;
      }
      candidateCount += 1;
      if (candidateCount % CHECKPOINT_CANDIDATE_INTERVAL === 0 && control !== undefined &&
        control.checkpoint !== undefined) {
        control.checkpoint();
      }
    }
  }
  let secondScore = -2;
  const separatedDistance = Math.max(step * 3.5, 2);
  for (let index = 0; index < candidates.length; index += 1) {
    const candidate = candidates[index];
    if (Math.hypot(candidate.dx - best.dx, candidate.dy - best.dy) >= separatedDistance) {
      secondScore = Math.max(secondScore, candidate.score);
    }
  }
  return { best, secondScore };
}

function searchSimilarityShape(reference: AlignmentLumaImage, current: AlignmentLumaImage,
  dx: number, dy: number, centerRotation: number, rotationRadius: number, rotationStep: number,
  maximumRotation: number, centerScale: number, scaleRadius: number, scaleStep: number,
  minimumScale: number, maximumScale: number, control?: AlignmentSearchControl): SimilarityShapeSearchResult {
  let best: SimilarityCandidateScore = {
    dx, dy, rotationRadians: centerRotation, scale: centerScale, score: -2
  };
  let candidateCount = 0;
  const rotations: number[] = rotationStep <= 0
    ? [0]
    : [];
  if (rotationStep > 0) {
    for (let rotation = centerRotation - rotationRadius;
      rotation <= centerRotation + rotationRadius + 0.0000001; rotation += rotationStep) {
      if (Math.abs(rotation) <= maximumRotation + 0.0000001) {
        rotations.push(rotation);
      }
    }
  }
  const scales: number[] = scaleStep <= 0 ? [1] : [];
  if (scaleStep > 0) {
    for (let candidateScale = centerScale - scaleRadius;
      candidateScale <= centerScale + scaleRadius + 0.0000001; candidateScale += scaleStep) {
      if (candidateScale >= minimumScale - 0.0000001 && candidateScale <= maximumScale + 0.0000001) {
        scales.push(candidateScale);
      }
    }
  }
  for (let rotationIndex = 0; rotationIndex < rotations.length; rotationIndex += 1) {
    for (let scaleIndex = 0; scaleIndex < scales.length; scaleIndex += 1) {
      const rotationRadians = rotations[rotationIndex];
      const scale = scales[scaleIndex];
      const score = similarityCorrelationScore(reference, current, dx, dy, rotationRadians, scale);
      if (score > best.score) {
        best = { dx, dy, rotationRadians, scale, score };
      }
      candidateCount += 1;
      if (candidateCount % CHECKPOINT_CANDIDATE_INTERVAL === 0 && control !== undefined &&
        control.checkpoint !== undefined) {
        control.checkpoint();
      }
    }
  }
  return { best };
}

/**
 * 对低分辨率结构金字塔执行有界相似变换配准。模型只包含旋转、均匀尺度和
 * 亚像素平移；不把它表述为光流、单应性或镜头畸变校正。
 */
export function estimateSubpixelSimilarity(reference: AlignmentLumaImage, current: AlignmentLumaImage,
  maximumTranslationRatio: number = 0.18,
  maximumRotationRadians: number = DEFAULT_MAXIMUM_ROTATION_RADIANS,
  maximumScaleDelta: number = DEFAULT_MAXIMUM_SCALE_DELTA,
  control?: AlignmentSearchControl): AlignmentEstimate {
  requireImage(reference);
  requireImage(current);
  if (reference.width !== current.width || reference.height !== current.height) {
    throw new RangeError('Alignment images must have identical dimensions');
  }
  if (!Number.isFinite(maximumTranslationRatio) || maximumTranslationRatio <= 0 ||
    maximumTranslationRatio > 0.35) {
    throw new RangeError('Maximum translation ratio must be within (0, 0.35]');
  }
  if (!Number.isFinite(maximumRotationRadians) || maximumRotationRadians < 0 ||
    maximumRotationRadians > Math.PI / 6) {
    throw new RangeError('Maximum rotation must be within [0, pi/6]');
  }
  if (!Number.isFinite(maximumScaleDelta) || maximumScaleDelta < 0 || maximumScaleDelta > 0.25) {
    throw new RangeError('Maximum scale delta must be within [0, 0.25]');
  }
  const referencePyramid = buildPyramid(reference);
  const currentPyramid = buildPyramid(current);
  const levelCount = Math.min(referencePyramid.length, currentPyramid.length);
  let bestX = 0;
  let bestY = 0;
  let bestRotation = 0;
  let bestScale = 1;
  let rotationStep = maximumRotationRadians <= 0 ? 0 : maximumRotationRadians / 4;
  let scaleStep = maximumScaleDelta <= 0 ? 0 : maximumScaleDelta / 4;
  let finalSecondScore = -2;
  let weakestPeakMargin = 2;

  for (let levelIndex = levelCount - 1; levelIndex >= 0; levelIndex -= 1) {
    const referenceLevel = referencePyramid[levelIndex].feature;
    const currentLevel = currentPyramid[levelIndex].feature;
    const maximumX = Math.max(2, referenceLevel.width * maximumTranslationRatio);
    const maximumY = Math.max(2, referenceLevel.height * maximumTranslationRatio);
    if (levelIndex !== levelCount - 1) {
      const previousWidth = referencePyramid[levelIndex + 1].feature.width;
      const previousHeight = referencePyramid[levelIndex + 1].feature.height;
      bestX *= referenceLevel.width / previousWidth;
      bestY *= referenceLevel.height / previousHeight;
    }
    const firstLevel = levelIndex === levelCount - 1;
    const translationStep = firstLevel ? 1 : (levelIndex === 0 ? 0.5 : 1);
    const translationRadiusX = firstLevel ? Math.floor(maximumX) : 2.5;
    const translationRadiusY = firstLevel ? Math.floor(maximumY) : 2.5;
    const translation = searchSimilarityTranslation(
      referenceLevel, currentLevel, bestX, bestY,
      translationRadiusX, translationRadiusY, translationStep,
      maximumX, maximumY, bestRotation, bestScale, control
    );
    bestX = translation.best.dx;
    bestY = translation.best.dy;
    finalSecondScore = translation.secondScore;
    weakestPeakMargin = Math.min(
      weakestPeakMargin, Math.max(0, translation.best.score - translation.secondScore)
    );

    if (firstLevel) {
      const broadShape = searchSimilarityShape(
        referenceLevel, currentLevel, bestX, bestY,
        0, maximumRotationRadians, rotationStep, maximumRotationRadians,
        1, maximumScaleDelta, scaleStep, 1 - maximumScaleDelta, 1 + maximumScaleDelta, control
      );
      bestRotation = broadShape.best.rotationRadians;
      bestScale = broadShape.best.scale;
      const coupledTranslation = searchSimilarityTranslation(
        referenceLevel, currentLevel, bestX, bestY, 3, 3, 1,
        maximumX, maximumY, bestRotation, bestScale, control
      );
      bestX = coupledTranslation.best.dx;
      bestY = coupledTranslation.best.dy;
      finalSecondScore = coupledTranslation.secondScore;
      weakestPeakMargin = Math.min(
        weakestPeakMargin,
        Math.max(0, coupledTranslation.best.score - coupledTranslation.secondScore)
      );
    }

    if (rotationStep > 0 || scaleStep > 0) {
      const nextRotationStep = rotationStep * 0.5;
      const nextScaleStep = scaleStep * 0.5;
      const refinedShape = searchSimilarityShape(
        referenceLevel, currentLevel, bestX, bestY,
        bestRotation, rotationStep, nextRotationStep, maximumRotationRadians,
        bestScale, scaleStep, nextScaleStep,
        1 - maximumScaleDelta, 1 + maximumScaleDelta, control
      );
      bestRotation = refinedShape.best.rotationRadians;
      bestScale = refinedShape.best.scale;
      rotationStep = nextRotationStep;
      scaleStep = nextScaleStep;
    }
  }

  const referenceFeature = referencePyramid[0].feature;
  const currentFeature = currentPyramid[0].feature;
  const centerScore = similarityCorrelationScore(
    referenceFeature, currentFeature, bestX, bestY, bestRotation, bestScale
  );
  const leftScore = similarityCorrelationScore(
    referenceFeature, currentFeature, bestX - 0.5, bestY, bestRotation, bestScale
  );
  const rightScore = similarityCorrelationScore(
    referenceFeature, currentFeature, bestX + 0.5, bestY, bestRotation, bestScale
  );
  const upperScore = similarityCorrelationScore(
    referenceFeature, currentFeature, bestX, bestY - 0.5, bestRotation, bestScale
  );
  const lowerScore = similarityCorrelationScore(
    referenceFeature, currentFeature, bestX, bestY + 0.5, bestRotation, bestScale
  );
  bestX += parabolicDelta(leftScore, centerScore, rightScore) * 0.5;
  bestY += parabolicDelta(upperScore, centerScore, lowerScore) * 0.5;

  if (rotationStep > 0) {
    const rotationCenterScore = similarityCorrelationScore(
      referenceFeature, currentFeature, bestX, bestY, bestRotation, bestScale
    );
    const lowerRotationScore = similarityCorrelationScore(
      referenceFeature, currentFeature, bestX, bestY, bestRotation - rotationStep, bestScale
    );
    const upperRotationScore = similarityCorrelationScore(
      referenceFeature, currentFeature, bestX, bestY, bestRotation + rotationStep, bestScale
    );
    bestRotation += parabolicDelta(
      lowerRotationScore, rotationCenterScore, upperRotationScore
    ) * rotationStep;
  }
  if (scaleStep > 0) {
    const scaleCenterScore = similarityCorrelationScore(
      referenceFeature, currentFeature, bestX, bestY, bestRotation, bestScale
    );
    const lowerScaleScore = similarityCorrelationScore(
      referenceFeature, currentFeature, bestX, bestY, bestRotation, bestScale - scaleStep
    );
    const upperScaleScore = similarityCorrelationScore(
      referenceFeature, currentFeature, bestX, bestY, bestRotation, bestScale + scaleStep
    );
    bestScale += parabolicDelta(lowerScaleScore, scaleCenterScore, upperScaleScore) * scaleStep;
  }
  bestRotation = clamp(bestRotation, -maximumRotationRadians, maximumRotationRadians);
  bestScale = clamp(bestScale, 1 - maximumScaleDelta, 1 + maximumScaleDelta);
  const score = similarityCorrelationScore(
    referenceFeature, currentFeature, bestX, bestY, bestRotation, bestScale
  );
  const peakMargin = Math.min(weakestPeakMargin, Math.max(0, score - finalSecondScore));
  const texture = Math.min(featureTexture(referenceFeature), featureTexture(currentFeature));
  const scoreConfidence = clamp((score - 0.05) / 0.82, 0, 1);
  const uniquenessConfidence = clamp(peakMargin / 0.035, 0, 1);
  const confidence = scoreConfidence * (0.12 + uniquenessConfidence * 0.88) * (0.25 + texture * 0.75);
  return {
    dx: bestX,
    dy: bestY,
    rotationRadians: bestRotation,
    scale: bestScale,
    score,
    confidence: clamp(confidence, 0, 1),
    overlapRatio: alignmentSimilarityOverlapRatio(
      reference.width, reference.height, bestX, bestY, bestRotation, bestScale
    ),
    peakMargin
  };
}

/**
 * 多尺度结构相关 + 最终抛物线峰值拟合的兼容 API。它明确锁定旋转为 0、尺度为 1；
 * 需要相似变换时应调用 estimateSubpixelSimilarity。
 */
export function estimateSubpixelTranslation(reference: AlignmentLumaImage, current: AlignmentLumaImage,
  maximumTranslationRatio: number = 0.18, control?: AlignmentSearchControl): AlignmentEstimate {
  requireImage(reference);
  requireImage(current);
  if (reference.width !== current.width || reference.height !== current.height) {
    throw new RangeError('Alignment images must have identical dimensions');
  }
  if (!Number.isFinite(maximumTranslationRatio) || maximumTranslationRatio <= 0 ||
    maximumTranslationRatio > 0.35) {
    throw new RangeError('Maximum translation ratio must be within (0, 0.35]');
  }
  const referencePyramid = buildPyramid(reference);
  const currentPyramid = buildPyramid(current);
  const levelCount = Math.min(referencePyramid.length, currentPyramid.length);
  let bestX = 0;
  let bestY = 0;
  let finalSecondScore = -2;
  let weakestPeakMargin = 2;
  for (let levelIndex = levelCount - 1; levelIndex >= 0; levelIndex -= 1) {
    const referenceLevel = referencePyramid[levelIndex].feature;
    const currentLevel = currentPyramid[levelIndex].feature;
    const maximumX = Math.max(2, referenceLevel.width * maximumTranslationRatio);
    const maximumY = Math.max(2, referenceLevel.height * maximumTranslationRatio);
    let radiusX: number;
    let radiusY: number;
    let step: number;
    if (levelIndex === levelCount - 1) {
      bestX = 0;
      bestY = 0;
      radiusX = Math.floor(maximumX);
      radiusY = Math.floor(maximumY);
      step = 1;
    } else {
      const previousWidth = referencePyramid[levelIndex + 1].feature.width;
      const previousHeight = referencePyramid[levelIndex + 1].feature.height;
      bestX *= referenceLevel.width / previousWidth;
      bestY *= referenceLevel.height / previousHeight;
      radiusX = 2.5;
      radiusY = 2.5;
      step = levelIndex === 0 ? 0.5 : 1;
    }
    const searched = searchWindow(
      referenceLevel, currentLevel, bestX, bestY, radiusX, radiusY, step,
      maximumX, maximumY, control
    );
    bestX = searched.best.dx;
    bestY = searched.best.dy;
    finalSecondScore = searched.secondScore;
    weakestPeakMargin = Math.min(
      weakestPeakMargin,
      Math.max(0, searched.best.score - searched.secondScore)
    );
  }

  const referenceFeature = referencePyramid[0].feature;
  const currentFeature = currentPyramid[0].feature;
  // 在最终 0.5 px 网格附近，用三个相关值做独立轴的亚像素峰值拟合。
  const centerScore = correlationScore(referenceFeature, currentFeature, bestX, bestY);
  const leftScore = correlationScore(referenceFeature, currentFeature, bestX - 0.5, bestY);
  const rightScore = correlationScore(referenceFeature, currentFeature, bestX + 0.5, bestY);
  const upperScore = correlationScore(referenceFeature, currentFeature, bestX, bestY - 0.5);
  const lowerScore = correlationScore(referenceFeature, currentFeature, bestX, bestY + 0.5);
  bestX += parabolicDelta(leftScore, centerScore, rightScore) * 0.5;
  bestY += parabolicDelta(upperScore, centerScore, lowerScore) * 0.5;
  const score = correlationScore(referenceFeature, currentFeature, bestX, bestY);
  const peakMargin = Math.min(weakestPeakMargin, Math.max(0, score - finalSecondScore));
  const texture = Math.min(featureTexture(referenceFeature), featureTexture(currentFeature));
  const scoreConfidence = clamp((score - 0.05) / 0.82, 0, 1);
  const uniquenessConfidence = clamp(peakMargin / 0.035, 0, 1);
  const confidence = scoreConfidence * (0.12 + uniquenessConfidence * 0.88) * (0.25 + texture * 0.75);
  return {
    dx: bestX,
    dy: bestY,
    rotationRadians: 0,
    scale: 1,
    score,
    confidence: clamp(confidence, 0, 1),
    overlapRatio: alignmentOverlapRatio(reference.width, reference.height, bestX, bestY),
    peakMargin
  };
}
