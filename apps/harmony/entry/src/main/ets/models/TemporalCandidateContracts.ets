import type {
  MilkyWayTransientDecisionAction,
  StackMotionObjectDecisionAction
} from './LandscapeWorkflow';

export const TEMPORAL_CANDIDATE_MANIFEST_KIND: string = 'lumen-temporal-candidates';

export type TemporalCandidateWorkflowKind = 'milky-way-star-reduction' | 'stack-remove-people';
export type TemporalCandidateManifestAction = MilkyWayTransientDecisionAction | StackMotionObjectDecisionAction;

export interface TemporalCandidateBounds {
  x: number;
  y: number;
  width: number;
  height: number;
}

/** 可展示、可重开、但不带任何语义物种/人物分类的真实时序像素候选。 */
export interface TemporalCandidateManifestItem {
  candidateId: string;
  label: string;
  sourceAssetId: string;
  sourceFrameIndex: number;
  normalizedBounds: TemporalCandidateBounds;
  proxyArea: number;
  peakTemporalDifference: number;
  elongation: number;
  confidence: number;
  decision: TemporalCandidateManifestAction;
}

export interface TemporalCandidateManifest {
  kind: string;
  version: number;
  workflowKind: TemporalCandidateWorkflowKind;
  jobId: string;
  taskId: string;
  assetSetId: string;
  outputWidth: number;
  outputHeight: number;
  proxyWidth: number;
  proxyHeight: number;
  algorithm: string;
  analysisAvailable: boolean;
  analysisNote: string;
  defaultDecision: TemporalCandidateManifestAction;
  /** 去运动对象 keep 使用候选的真实主导来源帧；银河 keep 使用轨迹来源帧。 */
  keepSourcePolicy: string;
  candidates: TemporalCandidateManifestItem[];
  createdAt: string;
}
