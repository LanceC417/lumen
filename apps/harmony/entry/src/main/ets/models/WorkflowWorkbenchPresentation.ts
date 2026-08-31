/** Pure presentation rules shared by the workflow workbench and its regression tests. */
export interface WorkflowWorkbenchAssetLike {
  assetId: string;
  state: string;
  included: boolean;
  qualityAnalysis?: {
    status: string;
    qualityScore: number;
    reasonCodes?: string[];
  };
  diagnostics?: { severity: string }[];
}

export interface WorkflowWorkbenchReviewSummary {
  selectedCount: number;
  availableCount: number;
  analyzedCount: number;
  attentionCount: number;
  unavailableAnalysisCount: number;
}

export function workflowWorkbenchReviewSummary(
  assets: WorkflowWorkbenchAssetLike[]
): WorkflowWorkbenchReviewSummary {
  let selectedCount = 0;
  let availableCount = 0;
  let analyzedCount = 0;
  let attentionCount = 0;
  let unavailableAnalysisCount = 0;
  for (let index = 0; index < assets.length; index += 1) {
    const asset = assets[index];
    if (asset.state === 'available') availableCount += 1;
    if (!asset.included || asset.state !== 'available') continue;
    selectedCount += 1;
    if (asset.qualityAnalysis?.status === 'analyzed') analyzedCount += 1;
    else unavailableAnalysisCount += 1;
    const diagnosticIssue = (asset.diagnostics ?? []).some((item) =>
      item.severity === 'warning' || item.severity === 'error');
    if (diagnosticIssue || (asset.qualityAnalysis?.reasonCodes?.length ?? 0) > 0) attentionCount += 1;
  }
  return { selectedCount, availableCount, analyzedCount, attentionCount, unavailableAnalysisCount };
}

/** Keep the user's preview choice; otherwise prefer the actual reference frame, never demo images. */
export function workflowWorkbenchPreviewIndex(assets: WorkflowWorkbenchAssetLike[],
  selectedAssetId: string, referenceAssetId: string): number {
  const selectedIndex = assets.findIndex((asset) => asset.assetId === selectedAssetId);
  if (selectedIndex >= 0) return selectedIndex;
  const referenceIndex = assets.findIndex((asset) => asset.assetId === referenceAssetId);
  return referenceIndex >= 0 ? referenceIndex : assets.length > 0 ? 0 : -1;
}

export function workflowWorkbenchQualityPercent(value: number | undefined): number {
  return typeof value === 'number' && Number.isFinite(value) ? Math.round(Math.max(0, Math.min(100, value))) : 0;
}

export function workflowWorkbenchStageState(step: number, currentStep: number): 'completed' | 'current' | 'later' {
  if (step < currentStep) return 'completed';
  return step === currentStep ? 'current' : 'later';
}
