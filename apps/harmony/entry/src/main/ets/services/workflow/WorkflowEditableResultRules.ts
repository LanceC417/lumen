export type WorkflowArtifactPurposeRule = 'result' | 'diagnostic' | 'computational' | 'delivery';
export type WorkflowSourceStateRule = 'ready' | 'missing' | 'changed' | 'unavailable';

export interface WorkflowSourceSnapshotRule {
  assetId: string;
  localUri: string;
  pixelWidth: number;
  pixelHeight: number;
}

export interface WorkflowCurrentSourceRule {
  assetId: string;
  localUri: string;
  pixelWidth: number;
  pixelHeight: number;
  state: string;
  included: boolean;
}

const DIAGNOSTIC_IMAGE_ROLES: string[] = [
  'hdr-deghost-map',
  'focus-source-map',
  'panorama-seam-map',
  'star-reduction-mask',
  'milky-way-sky-stack',
  'milky-way-ground-stack',
  'milky-way-sky-boundary-mask',
  'milky-way-transient-candidate-overlay',
  'stack-motion-candidate-overlay'
];

export function workflowArtifactPurposeRule(role: string): WorkflowArtifactPurposeRule {
  if (role.endsWith('-result')) {
    return 'result';
  }
  if (DIAGNOSTIC_IMAGE_ROLES.indexOf(role) >= 0) {
    return 'diagnostic';
  }
  if (role.indexOf('manifest') >= 0 || role.indexOf('video') >= 0 || role.indexOf('sequence') >= 0) {
    return 'delivery';
  }
  return 'computational';
}

export function isWorkflowDiagnosticImageRoleRule(role: string): boolean {
  return DIAGNOSTIC_IMAGE_ROLES.indexOf(role) >= 0;
}

export function assessWorkflowSourceStateRule(
  snapshot: WorkflowSourceSnapshotRule,
  current: WorkflowCurrentSourceRule | undefined
): WorkflowSourceStateRule {
  if (current === undefined || current.assetId !== snapshot.assetId) {
    return 'missing';
  }
  if (current.state !== 'available' || !current.included) {
    return 'unavailable';
  }
  if (current.localUri !== snapshot.localUri || current.pixelWidth !== snapshot.pixelWidth ||
    current.pixelHeight !== snapshot.pixelHeight) {
    return 'changed';
  }
  return 'ready';
}
