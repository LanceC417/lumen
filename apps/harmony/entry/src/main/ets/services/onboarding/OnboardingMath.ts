export interface OnboardingCompletionRecord {
  completedVersion: number;
  completedAt: string;
}

export function normalizeCompletedOnboardingVersion(value: number | undefined): number {
  if (value === undefined || !Number.isFinite(value) || value < 0) {
    return 0;
  }
  return Math.floor(value);
}

/**
 * 引导以内容版本而不是“是否打开过应用”判断。新增关键交互时递增 currentVersion，
 * 老用户会看到一次新版说明；同版本完成后不再打断，帮助入口仍可主动重看。
 */
export function shouldPresentOnboarding(completedVersion: number | undefined, currentVersion: number): boolean {
  const current = Math.max(1, Math.floor(Number.isFinite(currentVersion) ? currentVersion : 1));
  return normalizeCompletedOnboardingVersion(completedVersion) < current;
}

export function isValidOnboardingRecord(value: OnboardingCompletionRecord): boolean {
  return Number.isFinite(value.completedVersion) && value.completedVersion >= 0 &&
    Math.floor(value.completedVersion) === value.completedVersion && value.completedAt.trim() !== '';
}
