import type { TimelapseBadFramePolicy, TimelapseKeyframe } from './LandscapeWorkflow';

export const TIMELAPSE_MANIFEST_KIND: string = 'lumen-timelapse-image-sequence';

export interface TimelapseReviewNormalizedRect {
  left: number;
  top: number;
  right: number;
  bottom: number;
}

export interface TimelapseReviewSafeCrop {
  width: number;
  height: number;
  retainedAreaRatio: number;
  previewRectNormalized: TimelapseReviewNormalizedRect;
}

export interface TimelapseReviewBrightnessPoint {
  sourceIndex: number;
  assetId: string;
  luminance: number;
  smoothedLuminance: number;
  correction: number;
}

export interface TimelapseReviewFrame {
  sourceIndex: number;
  assetId: string;
  sourceName: string;
  luminance: number;
  expectedLuminance: number;
  exposureDeltaEv: number;
  sharpness: number;
  relativeSharpness: number;
  alignmentScore: number;
  alignmentConfidence: number;
  overlapRatio: number;
  badFrame: boolean;
  reasons: string[];
  included: boolean;
}

/** 只暴露结果复核需要的清单字段；原始清单仍保留完整渲染和交付信息。 */
export interface TimelapseReviewManifest {
  kind: string;
  version: number;
  jobId: string;
  createdAt: string;
  framesPerSecond: number;
  width: number;
  height: number;
  frameCount: number;
  sourceFrameCount: number;
  excludedFrameCount: number;
  deflickerStrength: number;
  stabilizationStrength: number;
  keyframes: TimelapseKeyframe[];
  badFramePolicy: TimelapseBadFramePolicy;
  brightnessTrend: TimelapseReviewBrightnessPoint[];
  badFrameAnalysis: TimelapseReviewFrame[];
  safeCrop: TimelapseReviewSafeCrop;
}
