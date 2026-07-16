export interface CaptureMetadataValues {
  capturedAtMs?: number;
  exposureSeconds?: number;
  focalLengthMm?: number;
  aperture?: number;
  iso?: number;
}

export interface GroupingCandidate {
  assetId: string;
  originalIndex: number;
  modifiedTimeSeconds: number;
  width: number;
  height: number;
  metadata?: CaptureMetadataValues;
  visualSignature?: number[];
}

export interface GroupingAssignment {
  assetId: string;
  groupId: string;
  groupNumber: number;
  reason: string;
}

export interface GroupingRecommendationResult {
  assignments: GroupingAssignment[];
  recommendedGroupId: string;
  recommendedGroupSize: number;
  groupCount: number;
  summary: string;
}

function finitePositive(value?: number): number | undefined {
  return value !== undefined && Number.isFinite(value) && value > 0 ? value : undefined;
}

export function parseExifNumber(value: string): number | undefined {
  const normalized = value.trim().replace(',', '.');
  const rational = normalized.match(/(-?\d+(?:\.\d+)?)\s*\/\s*(\d+(?:\.\d+)?)/);
  if (rational !== null) {
    const denominator = Number(rational[2]);
    const numerator = Number(rational[1]);
    return denominator > 0 && Number.isFinite(numerator) ? numerator / denominator : undefined;
  }
  const decimal = normalized.match(/-?\d+(?:\.\d+)?/);
  if (decimal === null) {
    return undefined;
  }
  const parsed = Number(decimal[0]);
  return Number.isFinite(parsed) ? parsed : undefined;
}

export function parseExifDateTime(value: string): number | undefined {
  const match = value.trim().match(/^(\d{4})[:\-](\d{2})[:\-](\d{2})[ T](\d{2}):(\d{2}):(\d{2})/);
  if (match === null) {
    return undefined;
  }
  const result = new Date(
    Number(match[1]), Number(match[2]) - 1, Number(match[3]),
    Number(match[4]), Number(match[5]), Number(match[6])
  ).getTime();
  return Number.isFinite(result) ? result : undefined;
}

function captureTime(candidate: GroupingCandidate): number {
  const exifTime = finitePositive(candidate.metadata?.capturedAtMs);
  if (exifTime !== undefined) {
    return exifTime;
  }
  return Math.max(0, candidate.modifiedTimeSeconds * 1000);
}

/**
 * 给素材审阅提供稳定的默认拍摄顺序。EXIF 完整时按原始拍摄时间；缺失时按文件修改时间，
 * 时间完全相同时保留系统选择器顺序。返回 assetId，不改变调用方数组。
 */
export function sortGroupingCandidateIds(candidates: GroupingCandidate[]): string[] {
  const ordered = candidates.slice().sort((left: GroupingCandidate, right: GroupingCandidate): number => {
    const byTime = captureTime(left) - captureTime(right);
    return byTime === 0 ? left.originalIndex - right.originalIndex : byTime;
  });
  return ordered.map((candidate: GroupingCandidate): string => candidate.assetId);
}

function median(values: number[]): number {
  if (values.length === 0) {
    return 0;
  }
  const sorted = values.slice().sort((left: number, right: number): number => left - right);
  const middle = Math.floor(sorted.length / 2);
  return sorted.length % 2 === 0 ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle];
}

function shapeDistance(left?: number[], right?: number[]): number | undefined {
  if (left === undefined || right === undefined || left.length < 4 || left.length !== right.length) {
    return undefined;
  }
  let leftMean = 0;
  let rightMean = 0;
  for (let index = 0; index < left.length; index += 1) {
    leftMean += left[index];
    rightMean += right[index];
  }
  leftMean /= left.length;
  rightMean /= right.length;
  let difference = 0;
  let scale = 0;
  for (let index = 0; index < left.length; index += 1) {
    const leftCentered = left[index] - leftMean;
    const rightCentered = right[index] - rightMean;
    difference += Math.abs(leftCentered - rightCentered);
    scale += Math.max(Math.abs(leftCentered), Math.abs(rightCentered));
  }
  return scale <= 0.001 ? 0 : difference / scale;
}

function relativeDifference(left?: number, right?: number): number | undefined {
  const safeLeft = finitePositive(left);
  const safeRight = finitePositive(right);
  if (safeLeft === undefined || safeRight === undefined) {
    return undefined;
  }
  return Math.abs(safeLeft - safeRight) / Math.max(safeLeft, safeRight);
}

function splitReasons(previous: GroupingCandidate, current: GroupingCandidate, timeThresholdMs: number,
  workflowKind: string): string[] {
  const reasons: string[] = [];
  const gap = captureTime(current) - captureTime(previous);
  if (gap > timeThresholdMs) {
    reasons.push('拍摄时间间隔较大');
  }
  const focalDifference = relativeDifference(previous.metadata?.focalLengthMm, current.metadata?.focalLengthMm);
  if (focalDifference !== undefined && focalDifference > 0.08) {
    reasons.push('焦距变化');
  }
  const previousRatio = previous.width / Math.max(1, previous.height);
  const currentRatio = current.width / Math.max(1, current.height);
  if (Math.abs(previousRatio - currentRatio) / Math.max(previousRatio, currentRatio) > 0.025) {
    reasons.push('画幅比例不同');
  }
  if (workflowKind !== 'panorama') {
    const visualDifference = shapeDistance(previous.visualSignature, current.visualSignature);
    if (visualDifference !== undefined && visualDifference > 0.48) {
      reasons.push('画面结构差异较大');
    }
  }
  return reasons;
}

/**
 * 对用户一次选中的真实素材给出可撤销的分组建议。算法优先 EXIF 拍摄时间与焦距，
 * 缺失时回退文件时间，并用低频像素指纹辅助识别不同机位；它只建议，不静默剔除素材。
 */
export function recommendAssetGroups(candidates: GroupingCandidate[], workflowKind: string): GroupingRecommendationResult {
  if (candidates.length === 0) {
    return { assignments: [], recommendedGroupId: '', recommendedGroupSize: 0, groupCount: 0, summary: '没有可分组素材' };
  }
  const orderedIds = sortGroupingCandidateIds(candidates);
  const ordered: GroupingCandidate[] = [];
  for (let idIndex = 0; idIndex < orderedIds.length; idIndex += 1) {
    for (let candidateIndex = 0; candidateIndex < candidates.length; candidateIndex += 1) {
      if (candidates[candidateIndex].assetId === orderedIds[idIndex]) {
        ordered.push(candidates[candidateIndex]);
        break;
      }
    }
  }
  const gaps: number[] = [];
  for (let index = 1; index < ordered.length; index += 1) {
    const gap = captureTime(ordered[index]) - captureTime(ordered[index - 1]);
    if (gap > 0) {
      gaps.push(gap);
    }
  }
  const baseGap = workflowKind === 'timelapse' ? 30 * 60 * 1000 : 2 * 60 * 1000;
  const maximumGap = workflowKind === 'timelapse' ? 4 * 60 * 60 * 1000 : 30 * 60 * 1000;
  const timeThreshold = Math.min(maximumGap, Math.max(baseGap, median(gaps) * 8));
  const assignments: GroupingAssignment[] = [];
  const groupSizes: number[] = [0];
  let groupNumber = 1;
  assignments.push({ assetId: ordered[0].assetId, groupId: 'group-1', groupNumber, reason: '序列起点' });
  groupSizes[0] = 1;
  for (let index = 1; index < ordered.length; index += 1) {
    const reasons = splitReasons(ordered[index - 1], ordered[index], timeThreshold, workflowKind);
    if (reasons.length > 0) {
      groupNumber += 1;
      groupSizes.push(0);
    }
    groupSizes[groupNumber - 1] += 1;
    assignments.push({
      assetId: ordered[index].assetId,
      groupId: `group-${groupNumber}`,
      groupNumber,
      reason: reasons.length === 0 ? '与前一张的时间、焦距和画面关系连续' : reasons.join('、')
    });
  }
  let recommendedIndex = 0;
  for (let index = 1; index < groupSizes.length; index += 1) {
    if (groupSizes[index] > groupSizes[recommendedIndex]) {
      recommendedIndex = index;
    }
  }
  const recommendedGroupId = `group-${recommendedIndex + 1}`;
  const recommendedGroupSize = groupSizes[recommendedIndex];
  const summary = groupSizes.length === 1
    ? `时间、焦距与画面关系连续，${candidates.length} 张属于同一建议组`
    : `发现 ${groupSizes.length} 组连续素材，建议组 ${recommendedIndex + 1} 含 ${recommendedGroupSize} 张`;
  return { assignments, recommendedGroupId, recommendedGroupSize, groupCount: groupSizes.length, summary };
}
