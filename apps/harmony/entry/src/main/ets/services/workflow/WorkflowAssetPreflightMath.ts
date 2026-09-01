import {
  isRawCandidateExtension,
  rawReleaseReady,
  RAW_CANDIDATE_EXTENSIONS
} from '../raw/RawFormatPolicy.ts';

const RENDERED_IMAGE_EXTENSIONS: readonly string[] = [
  'jpg', 'jpeg', 'png', 'heif', 'heic', 'tif', 'tiff', 'webp', 'bmp', 'gif'
];

/** 与普通导入共用 RAW 引擎门禁；相机标定状态仍由设置页如实披露。 */
export function workflowInputExtensions(): string[] {
  const extensions = RENDERED_IMAGE_EXTENSIONS.slice();
  if (rawReleaseReady()) extensions.push(...RAW_CANDIDATE_EXTENSIONS);
  return extensions;
}

export function workflowInputFileSuffixFilter(): string {
  return `${rawReleaseReady() ? '图片与 RAW' : '图片'}|${workflowInputExtensions().join(',')}`;
}

export interface WorkflowFrameDimensions {
  assetId: string;
  available: boolean;
  width: number;
  height: number;
}

export interface WorkflowDimensionMismatch {
  expectedAssetId: string;
  expectedWidth: number;
  expectedHeight: number;
  actualAssetId: string;
  actualWidth: number;
  actualHeight: number;
}

export function isWorkflowRawExtension(extension: string): boolean {
  return isRawCandidateExtension(extension);
}

/** 全景会主动投影到统一画布；其余多帧算法必须在进入执行器前拿到相同像素尺寸。 */
export function workflowAllowsMixedDimensions(workflowKind: string): boolean {
  return workflowKind === 'panorama';
}

export function findWorkflowDimensionMismatch(
  frames: WorkflowFrameDimensions[]
): WorkflowDimensionMismatch | undefined {
  let expected: WorkflowFrameDimensions | undefined = undefined;
  for (let index = 0; index < frames.length; index += 1) {
    const frame = frames[index];
    if (!frame.available || frame.width <= 0 || frame.height <= 0) {
      continue;
    }
    if (expected === undefined) {
      expected = frame;
      continue;
    }
    if (frame.width !== expected.width || frame.height !== expected.height) {
      return {
        expectedAssetId: expected.assetId,
        expectedWidth: expected.width,
        expectedHeight: expected.height,
        actualAssetId: frame.assetId,
        actualWidth: frame.width,
        actualHeight: frame.height
      };
    }
  }
  return undefined;
}

/**
 * 判断一组已完成真实解码探测的素材里，是否至少存在一份可提交审阅的合法子集。
 *
 * 对全景而言，投影阶段会统一画布，因此只要求可用帧数足够；其余工作流还必须
 * 至少有 minimumAssetCount 张同尺寸帧。这样一张坏片或异尺寸片不会阻止用户
 * 进入审阅并将它排除，但在根本不存在合法子集时也不会展示一个永远无法确认的审阅页。
 */
export function hasReviewableWorkflowSubset(
  frames: WorkflowFrameDimensions[],
  minimumAssetCount: number,
  maximumAssetCount: number,
  allowMixedDimensions: boolean
): boolean {
  if (!Number.isInteger(minimumAssetCount) || !Number.isInteger(maximumAssetCount) ||
    minimumAssetCount < 1 || maximumAssetCount < minimumAssetCount) {
    return false;
  }
  let availableCount = 0;
  const dimensionKeys: string[] = [];
  const dimensionCounts: number[] = [];
  for (let index = 0; index < frames.length; index += 1) {
    const frame = frames[index];
    if (!frame.available || frame.width <= 0 || frame.height <= 0) {
      continue;
    }
    availableCount += 1;
    if (!allowMixedDimensions) {
      const key = `${frame.width}x${frame.height}`;
      const keyIndex = dimensionKeys.indexOf(key);
      if (keyIndex < 0) {
        dimensionKeys.push(key);
        dimensionCounts.push(1);
      } else {
        dimensionCounts[keyIndex] += 1;
      }
    }
  }
  if (availableCount < minimumAssetCount) {
    return false;
  }
  if (allowMixedDimensions) {
    return true;
  }
  for (let index = 0; index < dimensionCounts.length; index += 1) {
    if (dimensionCounts[index] >= minimumAssetCount) {
      return true;
    }
  }
  return false;
}

/** 当前 included 子集的最终提交校验；调用方用 available 表示“已包含且可解码”。 */
export function isWorkflowSelectionValid(
  frames: WorkflowFrameDimensions[],
  minimumAssetCount: number,
  maximumAssetCount: number,
  allowMixedDimensions: boolean
): boolean {
  if (!Number.isInteger(minimumAssetCount) || !Number.isInteger(maximumAssetCount) ||
    minimumAssetCount < 1 || maximumAssetCount < minimumAssetCount) {
    return false;
  }
  let selectedCount = 0;
  for (let index = 0; index < frames.length; index += 1) {
    if (frames[index].available && frames[index].width > 0 && frames[index].height > 0) {
      selectedCount += 1;
    }
  }
  if (selectedCount < minimumAssetCount || selectedCount > maximumAssetCount) {
    return false;
  }
  return allowMixedDimensions || findWorkflowDimensionMismatch(frames) === undefined;
}
