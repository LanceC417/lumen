import {
  estimateProjectiveTransform,
  mapProjectivePoint
} from './ProjectiveAlignmentMath.ts';
import type {
  ProjectivePoint,
  ProjectivePointMatch,
  ProjectiveTransform
} from './ProjectiveAlignmentMath.ts';
import { sampleAlignmentBilinear } from './MultiScaleAlignmentMath.ts';
import type { AlignmentLumaImage } from './MultiScaleAlignmentMath.ts';

export interface DenseFlowNode {
  referenceX: number;
  referenceY: number;
  residualX: number;
  residualY: number;
  confidence: number;
}

export interface DenseFlowField {
  width: number;
  height: number;
  columns: number;
  rows: number;
  spacingX: number;
  spacingY: number;
  projective: ProjectiveTransform;
  nodes: DenseFlowNode[];
  validNodeCount: number;
  confidence: number;
}

interface PatchCandidate {
  x: number;
  y: number;
  score: number;
}

function clamp(value: number, minimum: number, maximum: number): number {
  return Math.max(minimum, Math.min(maximum, value));
}

function requireSameDimensions(reference: AlignmentLumaImage, current: AlignmentLumaImage): void {
  if (reference.width !== current.width || reference.height !== current.height ||
    reference.pixels.length !== reference.width * reference.height ||
    current.pixels.length !== current.width * current.height) {
    throw new RangeError('Dense flow images must have identical valid dimensions');
  }
}

/** 零均值归一化块相关，曝光变化不会直接变成局部位移。 */
function patchCorrelation(reference: AlignmentLumaImage, current: AlignmentLumaImage,
  referenceX: number, referenceY: number, currentX: number, currentY: number,
  radius: number): number {
  let count = 0;
  let sumA = 0;
  let sumB = 0;
  let sumAA = 0;
  let sumBB = 0;
  let sumAB = 0;
  for (let offsetY = -radius; offsetY <= radius; offsetY += 2) {
    for (let offsetX = -radius; offsetX <= radius; offsetX += 2) {
      const a = sampleAlignmentBilinear(reference, referenceX + offsetX, referenceY + offsetY);
      const b = sampleAlignmentBilinear(current, currentX + offsetX, currentY + offsetY);
      if (!Number.isFinite(a) || !Number.isFinite(b)) continue;
      sumA += a;
      sumB += b;
      sumAA += a * a;
      sumBB += b * b;
      sumAB += a * b;
      count += 1;
    }
  }
  if (count < 16) return -2;
  const varianceA = sumAA - sumA * sumA / count;
  const varianceB = sumBB - sumB * sumB / count;
  const denominator = Math.sqrt(Math.max(0, varianceA) * Math.max(0, varianceB));
  return denominator < 0.0000001 ? -2 : (sumAB - sumA * sumB / count) / denominator;
}

function bestPatch(reference: AlignmentLumaImage, current: AlignmentLumaImage,
  point: ProjectivePoint, expected: ProjectivePoint, patchRadius: number,
  searchRadius: number): { match: ProjectivePointMatch; confidence: number } | undefined {
  let best: PatchCandidate = { x: expected.x, y: expected.y, score: -2 };
  let secondScore = -2;
  for (let dy = -searchRadius; dy <= searchRadius; dy += 1) {
    for (let dx = -searchRadius; dx <= searchRadius; dx += 1) {
      const x = expected.x + dx;
      const y = expected.y + dy;
      const score = patchCorrelation(reference, current, point.x, point.y, x, y, patchRadius);
      if (score > best.score) {
        secondScore = best.score;
        best = { x, y, score };
      } else if (score > secondScore && Math.hypot(x - best.x, y - best.y) >= 2) {
        secondScore = score;
      }
    }
  }
  const margin = best.score - secondScore;
  const confidence = clamp((best.score - 0.25) / 0.7, 0, 1) * clamp(margin / 0.16, 0, 1);
  if (best.score < 0.48 || confidence < 0.08) return undefined;
  return {
    match: {
      source: { x: point.x, y: point.y },
      target: { x: best.x, y: best.y },
      weight: 0.25 + confidence * 3.75
    },
    confidence
  };
}

/**
 * 先在规则网格上求局部对应，再用全部可靠节点拟合单应矩阵；节点只保存单应无法
 * 解释的局部残差。这样全局透视和镜头/星点局部漂移不会重复计入。
 */
export function estimateDenseProjectiveFlow(reference: AlignmentLumaImage, current: AlignmentLumaImage,
  initial: ProjectiveTransform, requestedSpacing: number = 40,
  patchRadius: number = 7, searchRadius: number = 5): DenseFlowField | undefined {
  requireSameDimensions(reference, current);
  const spacing = Math.max(16, Math.min(96, Math.round(requestedSpacing)));
  const columns = Math.max(2, Math.floor((reference.width - patchRadius * 2 - 1) / spacing) + 1);
  const rows = Math.max(2, Math.floor((reference.height - patchRadius * 2 - 1) / spacing) + 1);
  const spacingX = (reference.width - patchRadius * 2 - 1) / Math.max(1, columns - 1);
  const spacingY = (reference.height - patchRadius * 2 - 1) / Math.max(1, rows - 1);
  const matches: ProjectivePointMatch[] = [];
  const matchConfidences: number[] = [];
  for (let row = 0; row < rows; row += 1) {
    for (let column = 0; column < columns; column += 1) {
      const point: ProjectivePoint = {
        x: patchRadius + column * spacingX,
        y: patchRadius + row * spacingY
      };
      const expected = mapProjectivePoint(initial, point);
      if (!Number.isFinite(expected.x) || !Number.isFinite(expected.y)) continue;
      const result = bestPatch(reference, current, point, expected, patchRadius, searchRadius);
      if (result !== undefined) {
        matches.push(result.match);
        matchConfidences.push(result.confidence);
      }
    }
  }
  if (matches.length < Math.max(8, Math.round(columns * rows * 0.28))) return undefined;
  const estimate = estimateProjectiveTransform(matches, 2.6, 360);
  if (estimate === undefined || estimate.confidence < 0.18) return undefined;
  const nodes: DenseFlowNode[] = [];
  let validNodeCount = 0;
  let confidenceSum = 0;
  for (let row = 0; row < rows; row += 1) {
    for (let column = 0; column < columns; column += 1) {
      const referenceX = patchRadius + column * spacingX;
      const referenceY = patchRadius + row * spacingY;
      let chosen = -1;
      let distance = Number.POSITIVE_INFINITY;
      for (let index = 0; index < matches.length; index += 1) {
        const nextDistance = Math.hypot(matches[index].source.x - referenceX, matches[index].source.y - referenceY);
        if (nextDistance < distance) {
          chosen = index;
          distance = nextDistance;
        }
      }
      if (chosen >= 0 && distance < Math.max(spacingX, spacingY) * 0.35) {
        const projected = mapProjectivePoint(estimate.transform, matches[chosen].source);
        const confidence = matchConfidences[chosen];
        nodes.push({
          referenceX,
          referenceY,
          residualX: matches[chosen].target.x - projected.x,
          residualY: matches[chosen].target.y - projected.y,
          confidence
        });
        validNodeCount += 1;
        confidenceSum += confidence;
      } else {
        nodes.push({ referenceX, referenceY, residualX: 0, residualY: 0, confidence: 0 });
      }
    }
  }
  return {
    width: reference.width,
    height: reference.height,
    columns,
    rows,
    spacingX,
    spacingY,
    projective: estimate.transform,
    nodes,
    validNodeCount,
    confidence: clamp(estimate.confidence * 0.65 +
      confidenceSum / Math.max(1, validNodeCount) * 0.35, 0, 1)
  };
}

/** 单应映射后再双线性插值局部残差；低置信节点自动降低贡献。 */
export function mapDenseFlowPoint(field: DenseFlowField, point: ProjectivePoint): ProjectivePoint {
  const projected = mapProjectivePoint(field.projective, point);
  if (!Number.isFinite(projected.x) || !Number.isFinite(projected.y)) return projected;
  const gridX = clamp((point.x - field.nodes[0].referenceX) / field.spacingX, 0, field.columns - 1);
  const gridY = clamp((point.y - field.nodes[0].referenceY) / field.spacingY, 0, field.rows - 1);
  const x0 = Math.floor(gridX);
  const y0 = Math.floor(gridY);
  const x1 = Math.min(field.columns - 1, x0 + 1);
  const y1 = Math.min(field.rows - 1, y0 + 1);
  const fractionX = gridX - x0;
  const fractionY = gridY - y0;
  const indices = [y0 * field.columns + x0, y0 * field.columns + x1,
    y1 * field.columns + x0, y1 * field.columns + x1];
  const weights = [(1 - fractionX) * (1 - fractionY), fractionX * (1 - fractionY),
    (1 - fractionX) * fractionY, fractionX * fractionY];
  let residualX = 0;
  let residualY = 0;
  let weightSum = 0;
  for (let index = 0; index < 4; index += 1) {
    const node = field.nodes[indices[index]];
    const weight = weights[index] * node.confidence;
    residualX += node.residualX * weight;
    residualY += node.residualY * weight;
    weightSum += weight;
  }
  if (weightSum <= 0.0001) return projected;
  return { x: projected.x + residualX / weightSum, y: projected.y + residualY / weightSum };
}

/** 把缩略图位移场放大到完整像素坐标，供条带重采样直接消费。 */
export function scaleDenseFlowField(field: DenseFlowField, referenceScaleX: number,
  referenceScaleY: number, currentScaleX: number, currentScaleY: number,
  projective: ProjectiveTransform): DenseFlowField {
  const nodes: DenseFlowNode[] = [];
  for (let index = 0; index < field.nodes.length; index += 1) {
    const node = field.nodes[index];
    nodes.push({
      referenceX: node.referenceX * referenceScaleX,
      referenceY: node.referenceY * referenceScaleY,
      residualX: node.residualX * currentScaleX,
      residualY: node.residualY * currentScaleY,
      confidence: node.confidence
    });
  }
  return {
    width: field.width * referenceScaleX,
    height: field.height * referenceScaleY,
    columns: field.columns,
    rows: field.rows,
    spacingX: field.spacingX * referenceScaleX,
    spacingY: field.spacingY * referenceScaleY,
    projective,
    nodes,
    validNodeCount: field.validNodeCount,
    confidence: field.confidence
  };
}
