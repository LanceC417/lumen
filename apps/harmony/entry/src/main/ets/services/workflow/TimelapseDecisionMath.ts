export interface TimelapseDecisionLike {
  assetId: string;
  included: boolean;
}

/** 用户逐帧复核优先于自动策略；未知素材决定不会影响当前序列。 */
export function resolveTimelapseFrameInclusion(
  assetId: string,
  automaticIncluded: boolean,
  decisions?: TimelapseDecisionLike[]
): boolean {
  if (decisions === undefined) {
    return automaticIncluded;
  }
  for (let index = 0; index < decisions.length; index += 1) {
    if (decisions[index].assetId === assetId) {
      return decisions[index].included;
    }
  }
  return automaticIncluded;
}
