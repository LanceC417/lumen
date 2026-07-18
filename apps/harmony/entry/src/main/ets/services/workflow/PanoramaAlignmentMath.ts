import {
  estimateProjectiveTransform
} from './ProjectiveAlignmentMath.ts';
import type {
  ProjectivePointMatch,
  ProjectiveTransform
} from './ProjectiveAlignmentMath.ts';

export interface PanoramaLumaImage {
  pixels: Float32Array;
  width: number;
  height: number;
}

export interface PanoramaPoint {
  x: number;
  y: number;
}

/** x' = a*x - b*y + tx, y' = b*x + a*y + ty. */
export interface PanoramaSimilarityTransform {
  a: number;
  b: number;
  tx: number;
  ty: number;
}

export interface PanoramaPointMatch {
  source: PanoramaPoint;
  target: PanoramaPoint;
  descriptorDistance: number;
  manual: boolean;
}

export interface PanoramaPairEstimate {
  transform: PanoramaSimilarityTransform;
  /** 可靠内点足够时的当前帧到参考帧单应；缺失表示必须使用相似变换回退。 */
  projectiveTransform?: ProjectiveTransform;
  projectiveConfidence: number;
  score: number;
  confidence: number;
  overlapRatio: number;
  matchCount: number;
  inlierCount: number;
  medianResidual: number;
  p95Residual: number;
  textureScore: number;
  rejectedReason: string;
  inliers: PanoramaPointMatch[];
}

export interface PanoramaGraphEdge extends PanoramaPairEstimate {
  referenceIndex: number;
  currentIndex: number;
}

export interface PanoramaGraphEdgeDiagnostic {
  referenceIndex: number;
  currentIndex: number;
  matchCount: number;
  inlierCount: number;
  confidence: number;
  overlapRatio: number;
  medianResidual: number;
  p95Residual: number;
  graphResidual: number;
  excluded: boolean;
  rejectedReason: string;
}

export interface PanoramaGraphSolution {
  poses: PanoramaSimilarityTransform[];
  renderOrder: number[];
  parentIndices: number[];
  diagnostics: PanoramaGraphEdgeDiagnostic[];
  medianResidual: number;
  p95Residual: number;
  excludedEdgeCount: number;
}

export interface PanoramaTransformBounds {
  minimumX: number;
  minimumY: number;
  maximumX: number;
  maximumY: number;
  width: number;
  height: number;
  pixelCount: number;
}

export interface PanoramaSeamPath {
  axis: 'vertical' | 'horizontal';
  /** vertical 时 index 是全局 y，value 是全局 x；horizontal 反之。 */
  start: number;
  values: number[];
  overlapMinimumX: number;
  overlapMinimumY: number;
  overlapMaximumX: number;
  overlapMaximumY: number;
  currentOnPositiveSide: boolean;
  meanEnergy: number;
}

export interface PanoramaFeature {
  point: PanoramaPoint;
  response: number;
  descriptor: number[];
}

export interface PanoramaPreparedFeatures {
  image: PanoramaLumaImage;
  features: PanoramaFeature[];
  textureScore: number;
}

interface PairCandidate {
  first: number;
  second: number;
  transform: PanoramaSimilarityTransform;
  inliers: PanoramaPointMatch[];
  medianResidual: number;
}

const IDENTITY: PanoramaSimilarityTransform = { a: 1, b: 0, tx: 0, ty: 0 };

function clamp(value: number, minimum: number, maximum: number): number {
  return Math.max(minimum, Math.min(maximum, value));
}

function requireImage(source: PanoramaLumaImage): void {
  if (!Number.isInteger(source.width) || !Number.isInteger(source.height) ||
    source.width < 24 || source.height < 24 || source.pixels.length !== source.width * source.height) {
    throw new RangeError('Panorama image dimensions do not match its luma buffer');
  }
}

export function panoramaIdentityTransform(): PanoramaSimilarityTransform {
  return { a: 1, b: 0, tx: 0, ty: 0 };
}

export function panoramaTransformPoint(transform: PanoramaSimilarityTransform,
  point: PanoramaPoint): PanoramaPoint {
  return {
    x: transform.a * point.x - transform.b * point.y + transform.tx,
    y: transform.b * point.x + transform.a * point.y + transform.ty
  };
}

/** outer(inner(point)). */
export function composePanoramaTransforms(outer: PanoramaSimilarityTransform,
  inner: PanoramaSimilarityTransform): PanoramaSimilarityTransform {
  return {
    a: outer.a * inner.a - outer.b * inner.b,
    b: outer.b * inner.a + outer.a * inner.b,
    tx: outer.a * inner.tx - outer.b * inner.ty + outer.tx,
    ty: outer.b * inner.tx + outer.a * inner.ty + outer.ty
  };
}

export function invertPanoramaTransform(transform: PanoramaSimilarityTransform): PanoramaSimilarityTransform {
  const denominator = transform.a * transform.a + transform.b * transform.b;
  if (!Number.isFinite(denominator) || denominator < 0.0000001) {
    throw new RangeError('Panorama transform is singular');
  }
  const a = transform.a / denominator;
  const b = -transform.b / denominator;
  return {
    a,
    b,
    tx: -(a * transform.tx - b * transform.ty),
    ty: -(b * transform.tx + a * transform.ty)
  };
}

function sampleLuma(source: PanoramaLumaImage, x: number, y: number): number {
  if (x < 0 || y < 0 || x > source.width - 1 || y > source.height - 1) {
    return Number.NaN;
  }
  const x0 = Math.floor(x);
  const y0 = Math.floor(y);
  const x1 = Math.min(source.width - 1, x0 + 1);
  const y1 = Math.min(source.height - 1, y0 + 1);
  const fx = x - x0;
  const fy = y - y0;
  const top = source.pixels[y0 * source.width + x0] * (1 - fx) +
    source.pixels[y0 * source.width + x1] * fx;
  const bottom = source.pixels[y1 * source.width + x0] * (1 - fx) +
    source.pixels[y1 * source.width + x1] * fx;
  return top * (1 - fy) + bottom * fy;
}

function imageTexture(source: PanoramaLumaImage): number {
  const step = Math.max(1, Math.ceil(Math.sqrt(source.pixels.length / 24_000)));
  let count = 0;
  let energy = 0;
  for (let y = 2; y < source.height - 2; y += step) {
    for (let x = 2; x < source.width - 2; x += step) {
      const gx = source.pixels[y * source.width + x + 1] - source.pixels[y * source.width + x - 1];
      const gy = source.pixels[(y + 1) * source.width + x] - source.pixels[(y - 1) * source.width + x];
      energy += gx * gx + gy * gy;
      count += 1;
    }
  }
  return count === 0 ? 0 : clamp(Math.sqrt(energy / count) / 0.11, 0, 1);
}

function createDescriptor(source: PanoramaLumaImage, x: number, y: number): number[] {
  const descriptor: number[] = [];
  let mean = 0;
  for (let gy = -2; gy <= 2; gy += 1) {
    for (let gx = -2; gx <= 2; gx += 1) {
      const value = sampleLuma(source, x + gx * 2, y + gy * 2);
      descriptor.push(value);
      mean += value;
    }
  }
  mean /= descriptor.length;
  let energy = 0;
  for (let index = 0; index < descriptor.length; index += 1) {
    descriptor[index] -= mean;
    energy += descriptor[index] * descriptor[index];
  }
  const inverse = 1 / Math.max(0.00001, Math.sqrt(energy));
  for (let index = 0; index < descriptor.length; index += 1) {
    descriptor[index] *= inverse;
  }
  return descriptor;
}

function detectFeatures(source: PanoramaLumaImage, maximumFeatures: number = 180): PanoramaFeature[] {
  requireImage(source);
  const margin = 7;
  const cellSize = Math.max(10, Math.round(Math.sqrt(source.width * source.height / maximumFeatures)));
  const columns = Math.max(1, Math.ceil(source.width / cellSize));
  const rows = Math.max(1, Math.ceil(source.height / cellSize));
  const best: (PanoramaFeature | undefined)[] = new Array(columns * rows);
  for (let y = margin; y < source.height - margin; y += 1) {
    for (let x = margin; x < source.width - margin; x += 1) {
      let xx = 0;
      let yy = 0;
      let xy = 0;
      for (let wy = -1; wy <= 1; wy += 1) {
        for (let wx = -1; wx <= 1; wx += 1) {
          const px = x + wx;
          const py = y + wy;
          const gx = source.pixels[py * source.width + px + 1] -
            source.pixels[py * source.width + px - 1];
          const gy = source.pixels[(py + 1) * source.width + px] -
            source.pixels[(py - 1) * source.width + px];
          xx += gx * gx;
          yy += gy * gy;
          xy += gx * gy;
        }
      }
      const trace = xx + yy;
      const response = xx * yy - xy * xy - 0.045 * trace * trace;
      if (response <= 0.00002) {
        continue;
      }
      const cellX = Math.min(columns - 1, Math.floor(x / cellSize));
      const cellY = Math.min(rows - 1, Math.floor(y / cellSize));
      const cell = cellY * columns + cellX;
      if (best[cell] === undefined || response > (best[cell] as PanoramaFeature).response) {
        best[cell] = { point: { x, y }, response, descriptor: [] };
      }
    }
  }
  const result: PanoramaFeature[] = [];
  for (let index = 0; index < best.length; index += 1) {
    const feature = best[index];
    if (feature !== undefined) {
      feature.descriptor = createDescriptor(source, feature.point.x, feature.point.y);
      result.push(feature);
    }
  }
  result.sort((left: PanoramaFeature, right: PanoramaFeature): number => right.response - left.response);
  return result.slice(0, maximumFeatures);
}

function descriptorDistance(left: number[], right: number[]): number {
  let distance = 0;
  for (let index = 0; index < left.length; index += 1) {
    const delta = left[index] - right[index];
    distance += delta * delta;
  }
  return distance;
}

function matchFeatures(reference: PanoramaFeature[], current: PanoramaFeature[]): PanoramaPointMatch[] {
  const currentBestReference: number[] = new Array(current.length).fill(-1);
  const currentBestDistance: number[] = new Array(current.length).fill(Number.POSITIVE_INFINITY);
  for (let currentIndex = 0; currentIndex < current.length; currentIndex += 1) {
    for (let referenceIndex = 0; referenceIndex < reference.length; referenceIndex += 1) {
      const distance = descriptorDistance(current[currentIndex].descriptor, reference[referenceIndex].descriptor);
      if (distance < currentBestDistance[currentIndex]) {
        currentBestDistance[currentIndex] = distance;
        currentBestReference[currentIndex] = referenceIndex;
      }
    }
  }
  const matches: PanoramaPointMatch[] = [];
  for (let referenceIndex = 0; referenceIndex < reference.length; referenceIndex += 1) {
    let bestIndex = -1;
    let bestDistance = Number.POSITIVE_INFINITY;
    let secondDistance = Number.POSITIVE_INFINITY;
    for (let currentIndex = 0; currentIndex < current.length; currentIndex += 1) {
      const distance = descriptorDistance(reference[referenceIndex].descriptor, current[currentIndex].descriptor);
      if (distance < bestDistance) {
        secondDistance = bestDistance;
        bestDistance = distance;
        bestIndex = currentIndex;
      } else if (distance < secondDistance) {
        secondDistance = distance;
      }
    }
    if (bestIndex >= 0 && currentBestReference[bestIndex] === referenceIndex &&
      bestDistance < 1.15 && bestDistance < secondDistance * 0.78) {
      matches.push({
        source: current[bestIndex].point,
        target: reference[referenceIndex].point,
        descriptorDistance: bestDistance,
        manual: false
      });
    }
  }
  matches.sort((left: PanoramaPointMatch, right: PanoramaPointMatch): number =>
    left.descriptorDistance - right.descriptorDistance);
  return matches.slice(0, 160);
}

function estimateFromTwo(first: PanoramaPointMatch,
  second: PanoramaPointMatch): PanoramaSimilarityTransform | undefined {
  const sourceX = second.source.x - first.source.x;
  const sourceY = second.source.y - first.source.y;
  const targetX = second.target.x - first.target.x;
  const targetY = second.target.y - first.target.y;
  const denominator = sourceX * sourceX + sourceY * sourceY;
  if (denominator < 36) {
    return undefined;
  }
  const a = (sourceX * targetX + sourceY * targetY) / denominator;
  const b = (sourceX * targetY - sourceY * targetX) / denominator;
  const scale = Math.hypot(a, b);
  const rotation = Math.atan2(b, a);
  if (scale < 0.72 || scale > 1.38 || Math.abs(rotation) > Math.PI * 24 / 180) {
    return undefined;
  }
  return {
    a,
    b,
    tx: first.target.x - a * first.source.x + b * first.source.y,
    ty: first.target.y - b * first.source.x - a * first.source.y
  };
}

function residual(transform: PanoramaSimilarityTransform, match: PanoramaPointMatch): number {
  const projected = panoramaTransformPoint(transform, match.source);
  return Math.hypot(projected.x - match.target.x, projected.y - match.target.y);
}

function percentile(values: number[], fraction: number): number {
  if (values.length === 0) {
    return Number.POSITIVE_INFINITY;
  }
  const sorted = values.slice().sort((left: number, right: number): number => left - right);
  return sorted[Math.min(sorted.length - 1, Math.max(0, Math.floor((sorted.length - 1) * fraction)))];
}

function refineSimilarity(matches: PanoramaPointMatch[]): PanoramaSimilarityTransform | undefined {
  if (matches.length < 2) {
    return undefined;
  }
  let sourceCenterX = 0;
  let sourceCenterY = 0;
  let targetCenterX = 0;
  let targetCenterY = 0;
  let totalWeight = 0;
  for (let index = 0; index < matches.length; index += 1) {
    const weight = matches[index].manual ? 6 : 1 / Math.max(0.08, matches[index].descriptorDistance + 0.08);
    sourceCenterX += matches[index].source.x * weight;
    sourceCenterY += matches[index].source.y * weight;
    targetCenterX += matches[index].target.x * weight;
    targetCenterY += matches[index].target.y * weight;
    totalWeight += weight;
  }
  sourceCenterX /= totalWeight;
  sourceCenterY /= totalWeight;
  targetCenterX /= totalWeight;
  targetCenterY /= totalWeight;
  let numeratorA = 0;
  let numeratorB = 0;
  let denominator = 0;
  for (let index = 0; index < matches.length; index += 1) {
    const match = matches[index];
    const weight = match.manual ? 6 : 1 / Math.max(0.08, match.descriptorDistance + 0.08);
    const sx = match.source.x - sourceCenterX;
    const sy = match.source.y - sourceCenterY;
    const tx = match.target.x - targetCenterX;
    const ty = match.target.y - targetCenterY;
    numeratorA += weight * (sx * tx + sy * ty);
    numeratorB += weight * (sx * ty - sy * tx);
    denominator += weight * (sx * sx + sy * sy);
  }
  if (denominator < 0.00001) {
    return undefined;
  }
  const a = numeratorA / denominator;
  const b = numeratorB / denominator;
  const scale = Math.hypot(a, b);
  const rotation = Math.atan2(b, a);
  if (scale < 0.72 || scale > 1.38 || Math.abs(rotation) > Math.PI * 24 / 180) {
    return undefined;
  }
  return {
    a,
    b,
    tx: targetCenterX - a * sourceCenterX + b * sourceCenterY,
    ty: targetCenterY - b * sourceCenterX - a * sourceCenterY
  };
}

function clipPolygon(polygon: PanoramaPoint[], coefficientX: number, coefficientY: number,
  constant: number): PanoramaPoint[] {
  const output: PanoramaPoint[] = [];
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
      const fraction = Math.abs(denominator) < 0.000001 ? 0 : previousValue / denominator;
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

function polygonArea(polygon: PanoramaPoint[]): number {
  let area = 0;
  for (let index = 0; index < polygon.length; index += 1) {
    const next = polygon[(index + 1) % polygon.length];
    area += polygon[index].x * next.y - next.x * polygon[index].y;
  }
  return Math.abs(area) * 0.5;
}

export function panoramaTransformOverlapRatio(referenceWidth: number, referenceHeight: number,
  currentWidth: number, currentHeight: number, transform: PanoramaSimilarityTransform): number {
  let polygon: PanoramaPoint[] = [
    panoramaTransformPoint(transform, { x: 0, y: 0 }),
    panoramaTransformPoint(transform, { x: currentWidth, y: 0 }),
    panoramaTransformPoint(transform, { x: currentWidth, y: currentHeight }),
    panoramaTransformPoint(transform, { x: 0, y: currentHeight })
  ];
  polygon = clipPolygon(polygon, 1, 0, 0);
  polygon = clipPolygon(polygon, -1, 0, referenceWidth);
  polygon = clipPolygon(polygon, 0, 1, 0);
  polygon = clipPolygon(polygon, 0, -1, referenceHeight);
  const currentArea = currentWidth * currentHeight *
    (transform.a * transform.a + transform.b * transform.b);
  return clamp(polygonArea(polygon) / Math.max(1, Math.min(referenceWidth * referenceHeight, currentArea)), 0, 1);
}

export function estimatePanoramaPair(reference: PanoramaLumaImage, current: PanoramaLumaImage,
  manualMatches: PanoramaPointMatch[] = []): PanoramaPairEstimate {
  requireImage(reference);
  requireImage(current);
  return estimatePanoramaPreparedPair(
    preparePanoramaFeatures(reference), preparePanoramaFeatures(current), manualMatches
  );
}

/** 同一全景素材只检测一次特征，100 张素材建候选图时不会为每条边重复 Harris/描述子计算。 */
export function preparePanoramaFeatures(image: PanoramaLumaImage): PanoramaPreparedFeatures {
  requireImage(image);
  return { image, features: detectFeatures(image), textureScore: imageTexture(image) };
}

export function estimatePanoramaPreparedPair(reference: PanoramaPreparedFeatures,
  current: PanoramaPreparedFeatures, manualMatches: PanoramaPointMatch[] = []): PanoramaPairEstimate {
  requireImage(reference.image);
  requireImage(current.image);
  const textureScore = Math.min(reference.textureScore, current.textureScore);
  const automatic = matchFeatures(reference.features, current.features);
  const matches = automatic.concat(manualMatches);
  if (textureScore < 0.04 && manualMatches.length < 2) {
    return rejectedPair(textureScore, matches.length, 'LOW_TEXTURE');
  }
  if (matches.length < 4 && manualMatches.length < 2) {
    return rejectedPair(textureScore, matches.length, 'INSUFFICIENT_UNIQUE_MATCHES');
  }
  const candidates: PairCandidate[] = [];
  const maximumTrials = 2800;
  let trials = 0;
  for (let first = 0; first < matches.length - 1 && trials < maximumTrials; first += 1) {
    for (let second = first + 1; second < matches.length && trials < maximumTrials; second += 1) {
      trials += 1;
      const model = estimateFromTwo(matches[first], matches[second]);
      if (model === undefined) {
        continue;
      }
      const inliers: PanoramaPointMatch[] = [];
      const residuals: number[] = [];
      for (let index = 0; index < matches.length; index += 1) {
        const error = residual(model, matches[index]);
        const threshold = matches[index].manual ? 4 : 2.6;
        if (error <= threshold) {
          inliers.push(matches[index]);
          residuals.push(error);
        }
      }
      if (inliers.length >= Math.max(2, manualMatches.length)) {
        candidates.push({ first, second, transform: model, inliers, medianResidual: percentile(residuals, 0.5) });
      }
    }
  }
  candidates.sort((left: PairCandidate, right: PairCandidate): number => {
    if (left.inliers.length !== right.inliers.length) {
      return right.inliers.length - left.inliers.length;
    }
    return left.medianResidual - right.medianResidual;
  });
  if (candidates.length === 0) {
    return rejectedPair(textureScore, matches.length, 'RANSAC_NO_MODEL');
  }
  const best = candidates[0];
  const refined = refineSimilarity(best.inliers);
  if (refined === undefined) {
    return rejectedPair(textureScore, matches.length, 'RANSAC_DEGENERATE_MODEL');
  }
  const inliers: PanoramaPointMatch[] = [];
  const residuals: number[] = [];
  for (let index = 0; index < matches.length; index += 1) {
    const error = residual(refined, matches[index]);
    if (error <= (matches[index].manual ? 4 : 2.2)) {
      inliers.push(matches[index]);
      residuals.push(error);
    }
  }
  const overlapRatio = panoramaTransformOverlapRatio(
    reference.image.width, reference.image.height, current.image.width, current.image.height, refined
  );
  const inlierRatio = inliers.length / Math.max(1, automatic.length);
  const countConfidence = clamp((inliers.length - 3) / 18, 0, 1);
  const residualConfidence = clamp(1 - percentile(residuals, 0.5) / 2.2, 0, 1);
  const confidence = clamp(
    (0.15 + textureScore * 0.85) * (0.2 + countConfidence * 0.8) *
    clamp(inlierRatio, 0, 1) * residualConfidence,
    0,
    1
  );
  let rejectedReason = '';
  if (overlapRatio < 0.12) {
    rejectedReason = 'OVERLAP_TOO_SMALL';
  } else if (inliers.length < 5 && manualMatches.length < 2) {
    rejectedReason = 'TOO_FEW_RANSAC_INLIERS';
  } else if (confidence < 0.08 && manualMatches.length < 2) {
    rejectedReason = 'AMBIGUOUS_OR_REPEATED_TEXTURE';
  }
  const projectiveMatches: ProjectivePointMatch[] = [];
  for (let index = 0; index < inliers.length; index += 1) {
    projectiveMatches.push({
      source: { x: inliers[index].source.x, y: inliers[index].source.y },
      target: { x: inliers[index].target.x, y: inliers[index].target.y },
      weight: inliers[index].manual ? 4 : 1
    });
  }
  const projective = estimateProjectiveTransform(projectiveMatches, 2.4, 520);
  const projectiveAccepted = projective !== undefined && projective.inliers.length >= 6 &&
    projective.confidence >= 0.16 && projective.p95Residual <= 3.4;
  return {
    transform: refined,
    projectiveTransform: projectiveAccepted && projective !== undefined ? projective.transform : undefined,
    projectiveConfidence: projectiveAccepted && projective !== undefined ? projective.confidence : 0,
    score: inlierRatio,
    confidence,
    overlapRatio,
    matchCount: matches.length,
    inlierCount: inliers.length,
    medianResidual: percentile(residuals, 0.5),
    p95Residual: percentile(residuals, 0.95),
    textureScore,
    rejectedReason,
    inliers
  };
}

function rejectedPair(textureScore: number, matchCount: number, reason: string): PanoramaPairEstimate {
  return {
    transform: panoramaIdentityTransform(),
    projectiveConfidence: 0,
    score: 0,
    confidence: 0,
    overlapRatio: 0,
    matchCount,
    inlierCount: 0,
    medianResidual: Number.POSITIVE_INFINITY,
    p95Residual: Number.POSITIVE_INFINITY,
    textureScore,
    rejectedReason: reason,
    inliers: []
  };
}

function transformParameters(transform: PanoramaSimilarityTransform): number[] {
  return [
    Math.atan2(transform.b, transform.a),
    Math.log(Math.max(0.0001, Math.hypot(transform.a, transform.b))),
    transform.tx,
    transform.ty
  ];
}

function transformFromParameters(rotation: number, logScale: number,
  tx: number, ty: number): PanoramaSimilarityTransform {
  const scale = Math.exp(logScale);
  return { a: Math.cos(rotation) * scale, b: Math.sin(rotation) * scale, tx, ty };
}

function transformDifference(left: PanoramaSimilarityTransform,
  right: PanoramaSimilarityTransform, width: number, height: number): number {
  const points: PanoramaPoint[] = [
    { x: 0, y: 0 }, { x: width, y: 0 }, { x: width, y: height }, { x: 0, y: height },
    { x: width * 0.5, y: height * 0.5 }
  ];
  const errors: number[] = [];
  for (let index = 0; index < points.length; index += 1) {
    const a = panoramaTransformPoint(left, points[index]);
    const b = panoramaTransformPoint(right, points[index]);
    errors.push(Math.hypot(a.x - b.x, a.y - b.y));
  }
  return percentile(errors, 0.5);
}

function initializeGraph(frameCount: number, edges: PanoramaGraphEdge[], anchorIndex: number,
  excluded: boolean[]): { poses: PanoramaSimilarityTransform[]; order: number[]; parents: number[] } {
  const poses: PanoramaSimilarityTransform[] = new Array(frameCount);
  const parents: number[] = new Array(frameCount).fill(-1);
  const known: boolean[] = new Array(frameCount).fill(false);
  const order: number[] = [anchorIndex];
  poses[anchorIndex] = panoramaIdentityTransform();
  known[anchorIndex] = true;
  while (order.length < frameCount) {
    let bestEdge = -1;
    let bestKnown = -1;
    let bestUnknown = -1;
    let bestConfidence = -1;
    for (let edgeIndex = 0; edgeIndex < edges.length; edgeIndex += 1) {
      if (excluded[edgeIndex]) {
        continue;
      }
      const edge = edges[edgeIndex];
      const referenceKnown = known[edge.referenceIndex];
      const currentKnown = known[edge.currentIndex];
      if (referenceKnown === currentKnown) {
        continue;
      }
      if (edge.confidence > bestConfidence) {
        bestConfidence = edge.confidence;
        bestEdge = edgeIndex;
        bestKnown = referenceKnown ? edge.referenceIndex : edge.currentIndex;
        bestUnknown = referenceKnown ? edge.currentIndex : edge.referenceIndex;
      }
    }
    if (bestEdge < 0) {
      throw new RangeError('Panorama overlap graph is disconnected');
    }
    const edge = edges[bestEdge];
    if (bestKnown === edge.referenceIndex) {
      poses[bestUnknown] = composePanoramaTransforms(poses[bestKnown], edge.transform);
    } else {
      poses[bestUnknown] = composePanoramaTransforms(poses[bestKnown], invertPanoramaTransform(edge.transform));
    }
    parents[bestUnknown] = bestKnown;
    known[bestUnknown] = true;
    order.push(bestUnknown);
  }
  return { poses, order, parents };
}

function optimizeGraph(frameCount: number, edges: PanoramaGraphEdge[], anchorIndex: number,
  excluded: boolean[]): { poses: PanoramaSimilarityTransform[]; order: number[]; parents: number[] } {
  const initialized = initializeGraph(frameCount, edges, anchorIndex, excluded);
  let poses = initialized.poses;
  for (let iteration = 0; iteration < 18; iteration += 1) {
    const next = poses.slice();
    for (let frame = 0; frame < frameCount; frame += 1) {
      if (frame === anchorIndex) {
        next[frame] = panoramaIdentityTransform();
        continue;
      }
      let sumCos = 0;
      let sumSin = 0;
      let sumLogScale = 0;
      let sumX = 0;
      let sumY = 0;
      let sumWeight = 0;
      for (let edgeIndex = 0; edgeIndex < edges.length; edgeIndex += 1) {
        if (excluded[edgeIndex]) {
          continue;
        }
        const edge = edges[edgeIndex];
        let candidate: PanoramaSimilarityTransform | undefined = undefined;
        if (edge.currentIndex === frame) {
          candidate = composePanoramaTransforms(poses[edge.referenceIndex], edge.transform);
        } else if (edge.referenceIndex === frame) {
          candidate = composePanoramaTransforms(poses[edge.currentIndex], invertPanoramaTransform(edge.transform));
        }
        if (candidate === undefined) {
          continue;
        }
        const values = transformParameters(candidate);
        const weight = Math.max(0.03, edge.confidence) * Math.sqrt(Math.max(1, edge.inlierCount));
        sumCos += Math.cos(values[0]) * weight;
        sumSin += Math.sin(values[0]) * weight;
        sumLogScale += values[1] * weight;
        sumX += values[2] * weight;
        sumY += values[3] * weight;
        sumWeight += weight;
      }
      if (sumWeight > 0) {
        const candidate = transformFromParameters(
          Math.atan2(sumSin, sumCos), sumLogScale / sumWeight, sumX / sumWeight, sumY / sumWeight
        );
        const old = transformParameters(poses[frame]);
        const fresh = transformParameters(candidate);
        const blend = 0.58;
        next[frame] = transformFromParameters(
          old[0] + clamp(fresh[0] - old[0], -Math.PI, Math.PI) * blend,
          old[1] * (1 - blend) + fresh[1] * blend,
          old[2] * (1 - blend) + fresh[2] * blend,
          old[3] * (1 - blend) + fresh[3] * blend
        );
      }
    }
    poses = next;
  }
  return { poses, order: initialized.order, parents: initialized.parents };
}

export function solvePanoramaGraph(frameCount: number, edges: PanoramaGraphEdge[],
  anchorIndex: number, frameWidths: number[], frameHeights: number[]): PanoramaGraphSolution {
  if (!Number.isInteger(frameCount) || frameCount < 2 || anchorIndex < 0 || anchorIndex >= frameCount ||
    frameWidths.length !== frameCount || frameHeights.length !== frameCount) {
    throw new RangeError('Panorama graph dimensions are invalid');
  }
  const usable = edges.filter((edge: PanoramaGraphEdge): boolean => edge.rejectedReason === '' &&
    edge.overlapRatio >= 0.12 && edge.inlierCount >= 2);
  if (usable.length < frameCount - 1) {
    throw new RangeError('Panorama overlap graph has too few reliable edges');
  }
  const excluded: boolean[] = new Array(usable.length).fill(false);
  let optimized = optimizeGraph(frameCount, usable, anchorIndex, excluded);
  const firstResiduals: number[] = [];
  for (let index = 0; index < usable.length; index += 1) {
    const edge = usable[index];
    const predicted = composePanoramaTransforms(
      invertPanoramaTransform(optimized.poses[edge.referenceIndex]), optimized.poses[edge.currentIndex]
    );
    firstResiduals.push(transformDifference(
      predicted, edge.transform, frameWidths[edge.currentIndex], frameHeights[edge.currentIndex]
    ));
  }
  const median = percentile(firstResiduals, 0.5);
  const deviations = firstResiduals.map((value: number): number => Math.abs(value - median));
  const threshold = Math.max(2.8, median + Math.max(1.2, percentile(deviations, 0.5) * 3.5));
  for (let index = 0; index < firstResiduals.length; index += 1) {
    if (firstResiduals[index] > threshold && usable.length - countTrue(excluded) > frameCount - 1) {
      excluded[index] = true;
    }
  }
  if (countTrue(excluded) > 0) {
    try {
      optimized = optimizeGraph(frameCount, usable, anchorIndex, excluded);
    } catch (_error) {
      for (let index = 0; index < excluded.length; index += 1) {
        excluded[index] = false;
      }
      optimized = optimizeGraph(frameCount, usable, anchorIndex, excluded);
    }
  }
  const diagnostics: PanoramaGraphEdgeDiagnostic[] = [];
  const retainedResiduals: number[] = [];
  for (let index = 0; index < usable.length; index += 1) {
    const edge = usable[index];
    const predicted = composePanoramaTransforms(
      invertPanoramaTransform(optimized.poses[edge.referenceIndex]), optimized.poses[edge.currentIndex]
    );
    const graphResidual = transformDifference(
      predicted, edge.transform, frameWidths[edge.currentIndex], frameHeights[edge.currentIndex]
    );
    if (!excluded[index]) {
      retainedResiduals.push(edge.medianResidual + graphResidual);
    }
    diagnostics.push({
      referenceIndex: edge.referenceIndex,
      currentIndex: edge.currentIndex,
      matchCount: edge.matchCount,
      inlierCount: edge.inlierCount,
      confidence: edge.confidence,
      overlapRatio: edge.overlapRatio,
      medianResidual: edge.medianResidual,
      p95Residual: edge.p95Residual,
      graphResidual,
      excluded: excluded[index],
      rejectedReason: edge.rejectedReason
    });
  }
  return {
    poses: optimized.poses,
    renderOrder: optimized.order,
    parentIndices: optimized.parents,
    diagnostics,
    medianResidual: percentile(retainedResiduals, 0.5),
    p95Residual: percentile(retainedResiduals, 0.95),
    excludedEdgeCount: countTrue(excluded)
  };
}

function countTrue(values: boolean[]): number {
  let count = 0;
  for (let index = 0; index < values.length; index += 1) {
    if (values[index]) {
      count += 1;
    }
  }
  return count;
}

export function rotatePanoramaPoses(poses: PanoramaSimilarityTransform[],
  rotationRadians: number): PanoramaSimilarityTransform[] {
  if (!Number.isFinite(rotationRadians) || Math.abs(rotationRadians) > Math.PI / 4) {
    throw new RangeError('Panorama horizon rotation is outside the safe range');
  }
  const rotation: PanoramaSimilarityTransform = {
    a: Math.cos(rotationRadians), b: Math.sin(rotationRadians), tx: 0, ty: 0
  };
  return poses.map((pose: PanoramaSimilarityTransform): PanoramaSimilarityTransform =>
    composePanoramaTransforms(rotation, pose));
}

export function scalePanoramaPose(pose: PanoramaSimilarityTransform,
  coordinateScale: number): PanoramaSimilarityTransform {
  if (!Number.isFinite(coordinateScale) || coordinateScale <= 0) {
    throw new RangeError('Panorama coordinate scale is invalid');
  }
  return { a: pose.a, b: pose.b, tx: pose.tx * coordinateScale, ty: pose.ty * coordinateScale };
}

export function calculatePanoramaTransformBounds(poses: PanoramaSimilarityTransform[],
  widths: number[], heights: number[]): PanoramaTransformBounds {
  if (poses.length === 0 || poses.length !== widths.length || poses.length !== heights.length) {
    throw new RangeError('Panorama transformed bounds are incomplete');
  }
  let minimumX = Number.POSITIVE_INFINITY;
  let minimumY = Number.POSITIVE_INFINITY;
  let maximumX = Number.NEGATIVE_INFINITY;
  let maximumY = Number.NEGATIVE_INFINITY;
  for (let index = 0; index < poses.length; index += 1) {
    const corners: PanoramaPoint[] = [
      { x: 0, y: 0 }, { x: widths[index], y: 0 },
      { x: widths[index], y: heights[index] }, { x: 0, y: heights[index] }
    ];
    for (let corner = 0; corner < corners.length; corner += 1) {
      const transformed = panoramaTransformPoint(poses[index], corners[corner]);
      minimumX = Math.min(minimumX, transformed.x);
      minimumY = Math.min(minimumY, transformed.y);
      maximumX = Math.max(maximumX, transformed.x);
      maximumY = Math.max(maximumY, transformed.y);
    }
  }
  minimumX = Math.floor(minimumX);
  minimumY = Math.floor(minimumY);
  maximumX = Math.ceil(maximumX);
  maximumY = Math.ceil(maximumY);
  const width = maximumX - minimumX;
  const height = maximumY - minimumY;
  const pixelCount = width * height;
  if (!Number.isSafeInteger(pixelCount) || width <= 0 || height <= 0) {
    throw new RangeError('Panorama transformed bounds are invalid');
  }
  return { minimumX, minimumY, maximumX, maximumY, width, height, pixelCount };
}

/**
 * 动态规划最小能量接缝。它不会退化成固定中线；输入能量可组合颜色差、梯度差和用户接缝刷。
 */
export function findPanoramaMinimumEnergySeam(energy: Float32Array, width: number, height: number,
  axis: 'vertical' | 'horizontal'): number[] {
  if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0 ||
    energy.length !== width * height) {
    throw new RangeError('Panorama seam energy dimensions are invalid');
  }
  if (axis === 'horizontal') {
    const transposed = new Float32Array(energy.length);
    for (let y = 0; y < height; y += 1) {
      for (let x = 0; x < width; x += 1) {
        transposed[x * height + y] = energy[y * width + x];
      }
    }
    return findPanoramaMinimumEnergySeam(transposed, height, width, 'vertical');
  }
  let previous = new Float64Array(width);
  let current = new Float64Array(width);
  const parents = new Int8Array(width * height);
  for (let x = 0; x < width; x += 1) {
    previous[x] = energy[x];
  }
  for (let y = 1; y < height; y += 1) {
    for (let x = 0; x < width; x += 1) {
      let bestX = x;
      let bestValue = previous[x];
      if (x > 0 && previous[x - 1] < bestValue) {
        bestX = x - 1;
        bestValue = previous[x - 1];
      }
      if (x + 1 < width && previous[x + 1] < bestValue) {
        bestX = x + 1;
        bestValue = previous[x + 1];
      }
      current[x] = bestValue + Math.max(0, energy[y * width + x]);
      parents[y * width + x] = bestX - x;
    }
    const swap = previous;
    previous = current;
    current = swap;
  }
  let bestX = 0;
  for (let x = 1; x < width; x += 1) {
    if (previous[x] < previous[bestX]) {
      bestX = x;
    }
  }
  const seam: number[] = new Array(height);
  seam[height - 1] = bestX;
  for (let y = height - 1; y > 0; y -= 1) {
    bestX += parents[y * width + bestX];
    seam[y - 1] = bestX;
  }
  return seam;
}

export function buildPanoramaSeamPath(reference: PanoramaLumaImage, current: PanoramaLumaImage,
  referencePose: PanoramaSimilarityTransform, currentPose: PanoramaSimilarityTransform): PanoramaSeamPath | undefined {
  const referenceBounds = calculatePanoramaTransformBounds([referencePose], [reference.width], [reference.height]);
  const currentBounds = calculatePanoramaTransformBounds([currentPose], [current.width], [current.height]);
  const minimumX = Math.max(referenceBounds.minimumX, currentBounds.minimumX);
  const minimumY = Math.max(referenceBounds.minimumY, currentBounds.minimumY);
  const maximumX = Math.min(referenceBounds.maximumX, currentBounds.maximumX);
  const maximumY = Math.min(referenceBounds.maximumY, currentBounds.maximumY);
  const width = maximumX - minimumX;
  const height = maximumY - minimumY;
  if (width < 5 || height < 5) {
    return undefined;
  }
  const referenceInverse = invertPanoramaTransform(referencePose);
  const currentInverse = invertPanoramaTransform(currentPose);
  const energy = new Float32Array(width * height);
  let valid = 0;
  let sumEnergy = 0;
  for (let y = 0; y < height; y += 1) {
    for (let x = 0; x < width; x += 1) {
      const global = { x: minimumX + x + 0.5, y: minimumY + y + 0.5 };
      const referencePoint = panoramaTransformPoint(referenceInverse, global);
      const currentPoint = panoramaTransformPoint(currentInverse, global);
      const referenceValue = sampleLuma(reference, referencePoint.x, referencePoint.y);
      const currentValue = sampleLuma(current, currentPoint.x, currentPoint.y);
      let value = 8;
      if (Number.isFinite(referenceValue) && Number.isFinite(currentValue)) {
        const referenceGradient = Math.abs(sampleLuma(reference, referencePoint.x + 1, referencePoint.y) -
          sampleLuma(reference, referencePoint.x - 1, referencePoint.y)) +
          Math.abs(sampleLuma(reference, referencePoint.x, referencePoint.y + 1) -
            sampleLuma(reference, referencePoint.x, referencePoint.y - 1));
        const currentGradient = Math.abs(sampleLuma(current, currentPoint.x + 1, currentPoint.y) -
          sampleLuma(current, currentPoint.x - 1, currentPoint.y)) +
          Math.abs(sampleLuma(current, currentPoint.x, currentPoint.y + 1) -
            sampleLuma(current, currentPoint.x, currentPoint.y - 1));
        value = Math.abs(referenceValue - currentValue) * 0.72 +
          Math.abs(referenceGradient - currentGradient) * 0.28 + 0.0001;
        valid += 1;
        sumEnergy += value;
      }
      energy[y * width + x] = value;
    }
  }
  if (valid < width * height * 0.5) {
    return undefined;
  }
  const referenceCenter = panoramaTransformPoint(referencePose,
    { x: reference.width * 0.5, y: reference.height * 0.5 });
  const currentCenter = panoramaTransformPoint(currentPose,
    { x: current.width * 0.5, y: current.height * 0.5 });
  const axis = Math.abs(currentCenter.x - referenceCenter.x) >= Math.abs(currentCenter.y - referenceCenter.y)
    ? 'vertical' : 'horizontal';
  const localSeam = findPanoramaMinimumEnergySeam(energy, width, height, axis);
  const values: number[] = [];
  for (let index = 0; index < localSeam.length; index += 1) {
    values.push((axis === 'vertical' ? minimumX : minimumY) + localSeam[index]);
  }
  return {
    axis,
    start: axis === 'vertical' ? minimumY : minimumX,
    values,
    overlapMinimumX: minimumX,
    overlapMinimumY: minimumY,
    overlapMaximumX: maximumX,
    overlapMaximumY: maximumY,
    currentOnPositiveSide: axis === 'vertical'
      ? currentCenter.x >= referenceCenter.x : currentCenter.y >= referenceCenter.y,
    meanEnergy: sumEnergy / Math.max(1, valid)
  };
}

export function panoramaSeamCurrentWeight(seam: PanoramaSeamPath | undefined,
  x: number, y: number, featherRadius: number): number {
  if (seam === undefined || x < seam.overlapMinimumX || x >= seam.overlapMaximumX ||
    y < seam.overlapMinimumY || y >= seam.overlapMaximumY) {
    return 1;
  }
  const coordinate = seam.axis === 'vertical' ? y : x;
  const index = Math.round(coordinate - seam.start);
  if (index < 0 || index >= seam.values.length) {
    return 1;
  }
  const across = seam.axis === 'vertical' ? x : y;
  const signed = (across - seam.values[index]) * (seam.currentOnPositiveSide ? 1 : -1);
  return clamp(0.5 + signed / Math.max(2, featherRadius * 2), 0, 1);
}

export interface PanoramaChannelStatistics {
  red: number;
  green: number;
  blue: number;
}

export function panoramaPhotometricGains(reference: PanoramaChannelStatistics,
  current: PanoramaChannelStatistics): PanoramaChannelStatistics {
  const referenceLuma = reference.red * 0.2126 + reference.green * 0.7152 + reference.blue * 0.0722;
  const currentLuma = current.red * 0.2126 + current.green * 0.7152 + current.blue * 0.0722;
  const exposure = clamp(referenceLuma / Math.max(1, currentLuma), 0.67, 1.50);
  const referenceRedRatio = reference.red / Math.max(1, reference.green);
  const currentRedRatio = current.red / Math.max(1, current.green);
  const referenceBlueRatio = reference.blue / Math.max(1, reference.green);
  const currentBlueRatio = current.blue / Math.max(1, current.green);
  return {
    red: exposure * clamp(referenceRedRatio / Math.max(0.01, currentRedRatio), 0.82, 1.22),
    green: exposure,
    blue: exposure * clamp(referenceBlueRatio / Math.max(0.01, currentBlueRatio), 0.82, 1.22)
  };
}
