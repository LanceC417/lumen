export interface ProjectivePoint {
  x: number;
  y: number;
}

export interface ProjectiveTransform {
  /** 按行存储的 3×3 单应矩阵，始终归一化为 h[8] = 1。 */
  h: number[];
}

export interface ProjectivePointMatch {
  source: ProjectivePoint;
  target: ProjectivePoint;
  weight: number;
}

export interface ProjectiveEstimate {
  transform: ProjectiveTransform;
  inliers: ProjectivePointMatch[];
  medianResidual: number;
  p95Residual: number;
  confidence: number;
}

export interface ProjectiveGraphEdge {
  referenceIndex: number;
  currentIndex: number;
  transform: ProjectiveTransform;
  confidence: number;
  inlierCount: number;
}

export interface ProjectiveGraphSolution {
  poses: ProjectiveTransform[];
  iterations: number;
}

function clamp(value: number, minimum: number, maximum: number): number {
  return Math.max(minimum, Math.min(maximum, value));
}

export function projectiveIdentity(): ProjectiveTransform {
  return { h: [1, 0, 0, 0, 1, 0, 0, 0, 1] };
}

function requireTransform(transform: ProjectiveTransform): void {
  if (transform.h.length !== 9) throw new RangeError('Projective transform must contain 9 values');
  for (let index = 0; index < 9; index += 1) {
    if (!Number.isFinite(transform.h[index])) throw new RangeError('Projective transform contains invalid values');
  }
}

export function mapProjectivePoint(transform: ProjectiveTransform, point: ProjectivePoint): ProjectivePoint {
  requireTransform(transform);
  const h = transform.h;
  const denominator = h[6] * point.x + h[7] * point.y + h[8];
  if (!Number.isFinite(denominator) || Math.abs(denominator) < 0.00000001) {
    return { x: Number.NaN, y: Number.NaN };
  }
  return {
    x: (h[0] * point.x + h[1] * point.y + h[2]) / denominator,
    y: (h[3] * point.x + h[4] * point.y + h[5]) / denominator
  };
}

export function invertProjectiveTransform(transform: ProjectiveTransform): ProjectiveTransform {
  requireTransform(transform);
  const h = transform.h;
  const c00 = h[4] * h[8] - h[5] * h[7];
  const c01 = h[5] * h[6] - h[3] * h[8];
  const c02 = h[3] * h[7] - h[4] * h[6];
  const c10 = h[2] * h[7] - h[1] * h[8];
  const c11 = h[0] * h[8] - h[2] * h[6];
  const c12 = h[1] * h[6] - h[0] * h[7];
  const c20 = h[1] * h[5] - h[2] * h[4];
  const c21 = h[2] * h[3] - h[0] * h[5];
  const c22 = h[0] * h[4] - h[1] * h[3];
  const determinant = h[0] * c00 + h[1] * c01 + h[2] * c02;
  if (!Number.isFinite(determinant) || Math.abs(determinant) < 0.0000000001) {
    throw new RangeError('Projective transform is singular');
  }
  const inverse = [c00, c10, c20, c01, c11, c21, c02, c12, c22];
  return normalizeProjective({ h: inverse });
}

/** outer(inner(point))。 */
export function composeProjectiveTransforms(outer: ProjectiveTransform,
  inner: ProjectiveTransform): ProjectiveTransform {
  requireTransform(outer);
  requireTransform(inner);
  const a = outer.h;
  const b = inner.h;
  const result = new Array<number>(9).fill(0);
  for (let row = 0; row < 3; row += 1) {
    for (let column = 0; column < 3; column += 1) {
      for (let innerIndex = 0; innerIndex < 3; innerIndex += 1) {
        result[row * 3 + column] += a[row * 3 + innerIndex] * b[innerIndex * 3 + column];
      }
    }
  }
  return normalizeProjective({ h: result });
}

function normalizeProjective(transform: ProjectiveTransform): ProjectiveTransform {
  const scale = transform.h[8];
  if (!Number.isFinite(scale) || Math.abs(scale) < 0.0000000001) {
    throw new RangeError('Projective transform cannot be normalized');
  }
  const values: number[] = [];
  for (let index = 0; index < 9; index += 1) values.push(transform.h[index] / scale);
  values[8] = 1;
  return { h: values };
}

/**
 * 在已由稳健相似图证明连通的拓扑上联合优化 8 自由度单应姿态。
 * 每一轮都从全部相邻约束反推当前帧姿态，再按置信度和内点数加权；锚点恒为单位矩阵，
 * 从而消除射影矩阵的整体规范自由度。这里不静默补边，缺失父边会直接失败。
 */
export function solveProjectivePoseGraph(frameCount: number, edges: ProjectiveGraphEdge[],
  anchorIndex: number, renderOrder: number[], parentIndices: number[],
  maximumIterations: number = 24): ProjectiveGraphSolution {
  if (!Number.isInteger(frameCount) || frameCount < 2 || anchorIndex < 0 || anchorIndex >= frameCount ||
    renderOrder.length !== frameCount || parentIndices.length !== frameCount || maximumIterations < 1) {
    throw new RangeError('Projective pose graph dimensions are invalid');
  }
  const poses: ProjectiveTransform[] = new Array<ProjectiveTransform>(frameCount);
  poses[anchorIndex] = projectiveIdentity();
  for (let orderIndex = 1; orderIndex < renderOrder.length; orderIndex += 1) {
    const frameIndex = renderOrder[orderIndex];
    const parentIndex = parentIndices[frameIndex];
    let selected: ProjectiveGraphEdge | undefined = undefined;
    for (let edgeIndex = 0; edgeIndex < edges.length; edgeIndex += 1) {
      const edge = edges[edgeIndex];
      const joinsParent = (edge.referenceIndex === parentIndex && edge.currentIndex === frameIndex) ||
        (edge.currentIndex === parentIndex && edge.referenceIndex === frameIndex);
      if (joinsParent && (selected === undefined || edge.confidence > selected.confidence)) selected = edge;
    }
    if (selected === undefined || poses[parentIndex] === undefined) {
      throw new RangeError('Projective pose graph is disconnected');
    }
    const childToParent = selected.referenceIndex === parentIndex
      ? selected.transform : invertProjectiveTransform(selected.transform);
    poses[frameIndex] = composeProjectiveTransforms(poses[parentIndex], childToParent);
  }

  for (let iteration = 0; iteration < maximumIterations; iteration += 1) {
    const next = poses.slice();
    for (let frameIndex = 0; frameIndex < frameCount; frameIndex += 1) {
      if (frameIndex === anchorIndex) {
        next[frameIndex] = projectiveIdentity();
        continue;
      }
      const weighted = new Array<number>(8).fill(0);
      let weightSum = 0;
      for (let edgeIndex = 0; edgeIndex < edges.length; edgeIndex += 1) {
        const edge = edges[edgeIndex];
        let candidate: ProjectiveTransform | undefined = undefined;
        if (edge.currentIndex === frameIndex) {
          candidate = composeProjectiveTransforms(poses[edge.referenceIndex], edge.transform);
        } else if (edge.referenceIndex === frameIndex) {
          candidate = composeProjectiveTransforms(
            poses[edge.currentIndex], invertProjectiveTransform(edge.transform)
          );
        }
        if (candidate === undefined) continue;
        const weight = Math.max(0.02, edge.confidence) * Math.sqrt(Math.max(1, edge.inlierCount));
        for (let parameter = 0; parameter < 8; parameter += 1) {
          weighted[parameter] += candidate.h[parameter] * weight;
        }
        weightSum += weight;
      }
      if (weightSum <= 0) continue;
      const values: number[] = [];
      const damping = 0.62;
      for (let parameter = 0; parameter < 8; parameter += 1) {
        const candidateValue = weighted[parameter] / weightSum;
        values.push(poses[frameIndex].h[parameter] * (1 - damping) + candidateValue * damping);
      }
      values.push(1);
      next[frameIndex] = normalizeProjective({ h: values });
    }
    for (let frameIndex = 0; frameIndex < frameCount; frameIndex += 1) poses[frameIndex] = next[frameIndex];
  }
  return { poses, iterations: maximumIterations };
}

export function projectiveFromSimilarity(width: number, height: number, dx: number, dy: number,
  rotationRadians: number, scale: number): ProjectiveTransform {
  const centerX = (width - 1) * 0.5;
  const centerY = (height - 1) * 0.5;
  const cosine = Math.cos(rotationRadians) * scale;
  const sine = Math.sin(rotationRadians) * scale;
  return {
    h: [
      cosine, -sine, centerX + dx - cosine * centerX + sine * centerY,
      sine, cosine, centerY + dy - sine * centerX - cosine * centerY,
      0, 0, 1
    ]
  };
}

/** 把缩略图坐标中的单应矩阵换算到完整参考帧与当前帧坐标。 */
export function scaleProjectiveTransform(transform: ProjectiveTransform,
  referenceScaleX: number, referenceScaleY: number,
  currentScaleX: number, currentScaleY: number): ProjectiveTransform {
  if (referenceScaleX <= 0 || referenceScaleY <= 0 || currentScaleX <= 0 || currentScaleY <= 0) {
    throw new RangeError('Projective scale factors must be positive');
  }
  const h = transform.h;
  return normalizeProjective({
    h: [
      h[0] * currentScaleX / referenceScaleX,
      h[1] * currentScaleX / referenceScaleY,
      h[2] * currentScaleX,
      h[3] * currentScaleY / referenceScaleX,
      h[4] * currentScaleY / referenceScaleY,
      h[5] * currentScaleY,
      h[6] / referenceScaleX,
      h[7] / referenceScaleY,
      h[8]
    ]
  });
}

function solveLinearSystem(matrix: number[][], values: number[]): number[] | undefined {
  const size = values.length;
  const augmented: number[][] = [];
  for (let row = 0; row < size; row += 1) augmented.push(matrix[row].slice().concat([values[row]]));
  for (let column = 0; column < size; column += 1) {
    let pivot = column;
    for (let row = column + 1; row < size; row += 1) {
      if (Math.abs(augmented[row][column]) > Math.abs(augmented[pivot][column])) pivot = row;
    }
    if (Math.abs(augmented[pivot][column]) < 0.000000001) return undefined;
    const temporary = augmented[column];
    augmented[column] = augmented[pivot];
    augmented[pivot] = temporary;
    const divisor = augmented[column][column];
    for (let entry = column; entry <= size; entry += 1) augmented[column][entry] /= divisor;
    for (let row = 0; row < size; row += 1) {
      if (row === column) continue;
      const factor = augmented[row][column];
      if (Math.abs(factor) < 0.0000000001) continue;
      for (let entry = column; entry <= size; entry += 1) {
        augmented[row][entry] -= factor * augmented[column][entry];
      }
    }
  }
  const result: number[] = [];
  for (let row = 0; row < size; row += 1) result.push(augmented[row][size]);
  return result;
}

function fitProjective(matches: ProjectivePointMatch[]): ProjectiveTransform | undefined {
  if (matches.length < 4) return undefined;
  const normal: number[][] = [];
  const values = new Array<number>(8).fill(0);
  for (let row = 0; row < 8; row += 1) normal.push(new Array<number>(8).fill(0));
  for (let index = 0; index < matches.length; index += 1) {
    const match = matches[index];
    const weight = clamp(match.weight, 0.01, 100);
    const x = match.source.x;
    const y = match.source.y;
    const u = match.target.x;
    const v = match.target.y;
    const rows: number[][] = [
      [x, y, 1, 0, 0, 0, -u * x, -u * y],
      [0, 0, 0, x, y, 1, -v * x, -v * y]
    ];
    const targets = [u, v];
    for (let equation = 0; equation < 2; equation += 1) {
      for (let column = 0; column < 8; column += 1) {
        values[column] += rows[equation][column] * targets[equation] * weight;
        for (let other = 0; other < 8; other += 1) {
          normal[column][other] += rows[equation][column] * rows[equation][other] * weight;
        }
      }
    }
  }
  const solution = solveLinearSystem(normal, values);
  if (solution === undefined) return undefined;
  try {
    const transform = normalizeProjective({ h: solution.concat([1]) });
    invertProjectiveTransform(transform);
    return transform;
  } catch (_error) {
    return undefined;
  }
}

function symmetricResidual(transform: ProjectiveTransform, inverse: ProjectiveTransform,
  match: ProjectivePointMatch): number {
  const forward = mapProjectivePoint(transform, match.source);
  const backward = mapProjectivePoint(inverse, match.target);
  if (!Number.isFinite(forward.x) || !Number.isFinite(forward.y) ||
    !Number.isFinite(backward.x) || !Number.isFinite(backward.y)) return Number.POSITIVE_INFINITY;
  const forwardError = Math.hypot(forward.x - match.target.x, forward.y - match.target.y);
  const backwardError = Math.hypot(backward.x - match.source.x, backward.y - match.source.y);
  return Math.sqrt((forwardError * forwardError + backwardError * backwardError) * 0.5);
}

function percentile(values: number[], fraction: number): number {
  if (values.length === 0) return Number.POSITIVE_INFINITY;
  const sorted = values.slice().sort((left: number, right: number): number => left - right);
  return sorted[Math.max(0, Math.min(sorted.length - 1, Math.floor((sorted.length - 1) * fraction)))];
}

function sampleIndices(count: number, iteration: number): number[] {
  let seed = (iteration + 1) * 2654435761 >>> 0;
  const result: number[] = [];
  while (result.length < 4) {
    seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0;
    const candidate = seed % count;
    if (result.indexOf(candidate) < 0) result.push(candidate);
  }
  return result;
}

/**
 * 确定性 RANSAC + 加权最小二乘。固定采样序列让测试和项目重算可复现，
 * 对称重投影误差同时约束正向与逆向映射，避免只在一个方向上数值稳定。
 */
export function estimateProjectiveTransform(matches: ProjectivePointMatch[], threshold: number = 2.5,
  maximumIterations: number = 320): ProjectiveEstimate | undefined {
  if (matches.length < 4 || threshold <= 0 || maximumIterations < 1) return undefined;
  let bestTransform: ProjectiveTransform | undefined = undefined;
  let bestInliers: ProjectivePointMatch[] = [];
  let bestMedian = Number.POSITIVE_INFINITY;
  for (let iteration = 0; iteration < maximumIterations; iteration += 1) {
    const indices = sampleIndices(matches.length, iteration);
    const sample: ProjectivePointMatch[] = [];
    for (let index = 0; index < indices.length; index += 1) sample.push(matches[indices[index]]);
    const candidate = fitProjective(sample);
    if (candidate === undefined) continue;
    const inverse = invertProjectiveTransform(candidate);
    const inliers: ProjectivePointMatch[] = [];
    const residuals: number[] = [];
    for (let index = 0; index < matches.length; index += 1) {
      const error = symmetricResidual(candidate, inverse, matches[index]);
      if (error <= threshold) {
        inliers.push(matches[index]);
        residuals.push(error);
      }
    }
    const median = percentile(residuals, 0.5);
    if (inliers.length > bestInliers.length || (inliers.length === bestInliers.length && median < bestMedian)) {
      bestTransform = candidate;
      bestInliers = inliers;
      bestMedian = median;
    }
  }
  if (bestTransform === undefined || bestInliers.length < 4) return undefined;
  const refined = fitProjective(bestInliers);
  if (refined === undefined) return undefined;
  const inverse = invertProjectiveTransform(refined);
  const finalInliers: ProjectivePointMatch[] = [];
  const residuals: number[] = [];
  for (let index = 0; index < matches.length; index += 1) {
    const error = symmetricResidual(refined, inverse, matches[index]);
    if (error <= threshold) {
      finalInliers.push(matches[index]);
      residuals.push(error);
    }
  }
  const ratio = finalInliers.length / matches.length;
  const median = percentile(residuals, 0.5);
  const confidence = clamp(ratio * (1 - median / Math.max(0.0001, threshold)), 0, 1);
  return {
    transform: refined,
    inliers: finalInliers,
    medianResidual: median,
    p95Residual: percentile(residuals, 0.95),
    confidence
  };
}
