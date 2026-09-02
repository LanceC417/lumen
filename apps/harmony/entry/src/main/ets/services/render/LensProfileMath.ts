/**
 * L1-L3 镜头档案合同。生产库默认为空；本模块只处理经过校验的只读档案、EXIF
 * 匹配和非破坏参数应用，不根据文件名或设备型号猜测校正系数。
 */

export const LENS_PROFILE_SCHEMA_VERSION: number = 1;
export const LENS_PROFILE_MATCH_VERSION: string = 'LENS_PROFILE_MATCH_V1';
export const LENS_PROFILE_APPLICATION_VERSION: string = 'LENS_PROFILE_APPLICATION_V1';

export type LensProfileSourceKind = 'FACTORY_CALIBRATION' | 'DNG_OPCODE' |
  'THIRDPARTY_DATABASE' | 'USER_IMPORTED';
export type LensProfileMatchStatus = 'MATCHED' | 'AMBIGUOUS' | 'NO_MATCH' | 'BLOCKED_IN_CAMERA_CORRECTED';

export interface LensProfileRange { min: number; max: number; }
export interface LensProfileDistortion { k1: number; k2: number; k3: number; p1: number; p2: number; }
export interface LensProfileChromatic { redScale: number; blueScale: number; }
export interface LensProfileVignette { amount: number; falloff: number; }
export interface LensProfileCoefficients {
  distortion: LensProfileDistortion;
  chromatic: LensProfileChromatic;
  vignette: LensProfileVignette;
}

export interface LensProfileSource {
  kind: LensProfileSourceKind;
  identifier: string;
  licenseId: string;
  metadataFingerprint: string;
  attribution: string;
}

export interface LensProfileRecord {
  id: string;
  familyId: string;
  schemaVersion: number;
  dataVersion: string;
  make: string;
  model: string;
  lensModel: string;
  mount: string;
  sensorCropFactor: number;
  focalLengthMm: LensProfileRange;
  apertureFNumber: LensProfileRange;
  focusDistanceM: LensProfileRange;
  calibrationFocalLengthMm: number;
  calibrationApertureFNumber: number;
  coefficients: LensProfileCoefficients;
  calibrationMethod: string;
  evidenceIds: string[];
  verifiedCommit: string;
  source: LensProfileSource;
}

export interface LensExifEvidence {
  profileId?: string;
  make?: string;
  model?: string;
  lensModel?: string;
  mount?: string;
  sensorCropFactor?: number;
  focalLengthMm?: number;
  apertureFNumber?: number;
  focusDistanceM?: number;
  inCameraCorrectionApplied?: boolean;
}

export interface LensMatchCandidate {
  profile: LensProfileRecord;
  score: number;
  reasons: string[];
}

export interface LensProfileMatch {
  version: string;
  status: LensProfileMatchStatus;
  candidates: LensMatchCandidate[];
  selected?: LensProfileRecord;
  autoApply: boolean;
  reason: string;
}

export interface LensProfileProvenance {
  applicationVersion: string;
  profileId: string;
  profileVersion: string;
  resolvedCoefficientsFingerprint: string;
  sourceMetadataFingerprint: string;
}

export interface ResolvedLensProfile {
  profileId: string;
  profileVersion: string;
  familyId: string;
  coefficients: LensProfileCoefficients;
  provenance: LensProfileProvenance;
  interpolatedFrom: string[];
}

export interface LensProfilePickerOption {
  profileId: string;
  label: string;
  score: number;
  reasons: string[];
  selectable: boolean;
}

export interface LensProfilePickerModel {
  status: LensProfileMatchStatus;
  options: LensProfilePickerOption[];
  canApply: boolean;
  message: string;
}

export interface LensLicenseEvidence {
  licenseId: string;
  sourceIdentifier: string;
  licenseUrl: string;
  attribution: string;
  redistributionAllowed: boolean;
  derivativeDatabaseAllowed: boolean;
  shareAlikeRequired: boolean;
  reviewedBy: string;
  reviewCommit: string;
}

export interface LensLicenseAssessment {
  approvedForClosedAppBundle: boolean;
  blockers: string[];
  obligations: string[];
}

export interface LensProfileBundleManifest {
  version: string;
  sourceIdentifier: string;
  dataFingerprint: string;
  profileIds: string[];
  noticePath: string;
  generatedCommit: string;
}

export function validateLensProfile(profile: LensProfileRecord): string[] {
  const errors: string[] = [];
  if (profile === undefined || profile === null || typeof profile !== 'object') return ['镜头档案不是对象'];
  if (profile.schemaVersion !== LENS_PROFILE_SCHEMA_VERSION) errors.push('镜头档案 schema 版本无效');
  for (const value of [profile.id, profile.familyId, profile.dataVersion, profile.make, profile.model,
    profile.lensModel, profile.mount, profile.calibrationMethod, profile.verifiedCommit,
    profile.source?.identifier, profile.source?.licenseId, profile.source?.metadataFingerprint]) {
    if (typeof value !== 'string' || value.trim() === '') errors.push('镜头档案必填标识缺失');
  }
  if (!/^[0-9a-f]{40,64}$/i.test(profile.verifiedCommit)) errors.push('镜头档案验证提交指纹无效');
  if (!Number.isFinite(profile.sensorCropFactor) || profile.sensorCropFactor <= 0) errors.push('传感器裁切系数无效');
  validateRange(profile.focalLengthMm, 0, 1000, '焦距', errors);
  validateRange(profile.apertureFNumber, 0.1, 128, '光圈', errors);
  validateRange(profile.focusDistanceM, 0, 1_000_000, '对焦距离', errors);
  if (!inRange(profile.calibrationFocalLengthMm, profile.focalLengthMm)) errors.push('标定焦距超出覆盖范围');
  if (!inRange(profile.calibrationApertureFNumber, profile.apertureFNumber)) errors.push('标定光圈超出覆盖范围');
  if (!Number.isFinite(profile.calibrationFocalLengthMm) || !Number.isFinite(profile.calibrationApertureFNumber)) {
    errors.push('标定点无效');
  }
  validateCoefficients(profile.coefficients, errors);
  if (!Array.isArray(profile.evidenceIds) || profile.evidenceIds.length === 0) errors.push('镜头档案缺少标定证据');
  if (typeof profile.source?.attribution !== 'string' || !profile.source.attribution.trim()) {
    errors.push('镜头档案缺少署名信息');
  }
  return unique(errors);
}

export function buildLensProfileIndex(profiles: LensProfileRecord[]): Map<string, LensProfileRecord> {
  const index = new Map<string, LensProfileRecord>();
  for (const profile of profiles) {
    const errors = validateLensProfile(profile);
    if (errors.length > 0) throw new Error(`镜头档案 ${profile.id} 无效：${errors.join('；')}`);
    if (index.has(profile.id)) throw new Error(`镜头档案 ID 重复：${profile.id}`);
    index.set(profile.id, cloneProfile(profile));
  }
  return index;
}

export function matchLensProfiles(profiles: LensProfileRecord[], exif: LensExifEvidence): LensProfileMatch {
  if (exif.inCameraCorrectionApplied === true) {
    return { version: LENS_PROFILE_MATCH_VERSION, status: 'BLOCKED_IN_CAMERA_CORRECTED', candidates: [],
      autoApply: false, reason: '文件已包含机内镜头校正，禁止重复应用档案' };
  }
  if (exif.profileId === undefined && exif.make === undefined && exif.model === undefined &&
    exif.lensModel === undefined) {
    return { version: LENS_PROFILE_MATCH_VERSION, status: 'NO_MATCH', candidates: [], autoApply: false,
      reason: 'EXIF 没有可用于镜头识别的稳定机身或镜头标识' };
  }
  const index = buildLensProfileIndex(profiles);
  if (exif.profileId !== undefined) {
    const exact = index.get(exif.profileId);
    if (exact !== undefined) {
      return { version: LENS_PROFILE_MATCH_VERSION, status: 'MATCHED',
        candidates: [{ profile: exact, score: 10_000, reasons: ['EXIF 精确档案 ID'] }],
        selected: exact, autoApply: true, reason: 'EXIF 提供精确档案 ID' };
    }
  }
  const candidates: LensMatchCandidate[] = [];
  for (const profile of index.values()) {
    const candidate = scoreCandidate(profile, exif);
    if (candidate !== undefined) candidates.push(candidate);
  }
  candidates.sort((left, right) => right.score - left.score || left.profile.id.localeCompare(right.profile.id));
  if (candidates.length === 0) {
    return { version: LENS_PROFILE_MATCH_VERSION, status: 'NO_MATCH', candidates, autoApply: false,
      reason: '没有同时满足机身、镜头和焦段覆盖的精确候选' };
  }
  const top = candidates[0];
  const tied = candidates.length > 1 && candidates[1].score === top.score;
  if (tied) {
    return { version: LENS_PROFILE_MATCH_VERSION, status: 'AMBIGUOUS', candidates, autoApply: false,
      reason: '候选分数相同，需要用户明确选择' };
  }
  return { version: LENS_PROFILE_MATCH_VERSION, status: 'MATCHED', candidates,
    selected: top.profile, autoApply: false, reason: '唯一候选可供用户确认，未自动应用' };
}

export function interpolateLensProfiles(left: LensProfileRecord, right: LensProfileRecord,
  focalLengthMm: number, apertureFNumber: number, focusDistanceM: number): ResolvedLensProfile {
  assertProfilePair(left, right);
  if (!Number.isFinite(focalLengthMm) || focalLengthMm < left.calibrationFocalLengthMm ||
    focalLengthMm > right.calibrationFocalLengthMm) throw new Error('镜头档案插值禁止超出相邻标定点');
  if (!inRange(apertureFNumber, left.apertureFNumber) || !inRange(focusDistanceM, left.focusDistanceM)) {
    throw new Error('镜头档案插值的光圈或对焦距离不在覆盖范围');
  }
  const span = right.calibrationFocalLengthMm - left.calibrationFocalLengthMm;
  const ratio = span <= 0 ? 0 : (focalLengthMm - left.calibrationFocalLengthMm) / span;
  const coefficients = interpolateCoefficients(left.coefficients, right.coefficients, ratio);
  const sourceMetadataFingerprint = `${left.source.metadataFingerprint}|${right.source.metadataFingerprint}`;
  return {
    profileId: `${left.familyId}@${focalLengthMm.toFixed(4)}`,
    profileVersion: `${left.dataVersion}+${right.dataVersion}`,
    familyId: left.familyId, coefficients,
    provenance: {
      applicationVersion: LENS_PROFILE_APPLICATION_VERSION,
      profileId: `${left.familyId}@${focalLengthMm.toFixed(4)}`,
      profileVersion: `${left.dataVersion}+${right.dataVersion}`,
      resolvedCoefficientsFingerprint: coefficientsFingerprint(coefficients),
      sourceMetadataFingerprint
    },
    interpolatedFrom: [left.id, right.id]
  };
}

export function buildLensProfilePickerModel(match: LensProfileMatch): LensProfilePickerModel {
  const options = match.candidates.map(candidate => ({
    profileId: candidate.profile.id,
    label: `${candidate.profile.make} ${candidate.profile.lensModel} · ${candidate.profile.calibrationFocalLengthMm}mm`,
    score: candidate.score, reasons: candidate.reasons, selectable: true
  }));
  return {
    status: match.status, options,
    canApply: match.status === 'MATCHED' && match.selected !== undefined,
    message: match.reason
  };
}

export function applyLensProfileToGeometry(baseGeometry: Record<string, unknown>,
  resolved: ResolvedLensProfile): Record<string, unknown> {
  const next = JSON.parse(JSON.stringify(baseGeometry)) as Record<string, unknown>;
  next.lens = { ...resolved.coefficients.distortion };
  next.chromaticAberration = { ...resolved.coefficients.chromatic };
  next.vignette = { ...resolved.coefficients.vignette };
  next.lensProfile = { ...resolved.provenance };
  return next;
}

export function assessLensDataLicense(evidence: LensLicenseEvidence): LensLicenseAssessment {
  const blockers: string[] = [];
  const obligations: string[] = [];
  if (!evidence.licenseId.trim() || !evidence.sourceIdentifier.trim() || !evidence.licenseUrl.trim()) {
    blockers.push('许可来源、标识或 URL 不完整');
  }
  if (!evidence.attribution.trim()) blockers.push('缺少署名义务');
  if (!evidence.reviewedBy.trim() || !/^[0-9a-f]{40,64}$/i.test(evidence.reviewCommit)) {
    blockers.push('缺少可追溯法律评审提交');
  }
  if (!evidence.redistributionAllowed) blockers.push('许可不允许随闭源应用再分发');
  if (!evidence.derivativeDatabaseAllowed) blockers.push('许可不允许生成可分发衍生数据库');
  if (evidence.shareAlikeRequired) blockers.push('ShareAlike 义务未获得闭源分发批准');
  if (evidence.attribution.trim()) obligations.push('随包保留署名与许可文本');
  return { approvedForClosedAppBundle: blockers.length === 0, blockers, obligations };
}

export function createLensProfileBundleManifest(profiles: LensProfileRecord[],
  license: LensLicenseAssessment, sourceIdentifier: string, dataFingerprint: string,
  generatedCommit: string, noticePath: string): LensProfileBundleManifest {
  if (!license.approvedForClosedAppBundle) throw new Error('镜头数据库许可尚未批准，禁止生成随包清单');
  if (profiles.length === 0) throw new Error('镜头数据库为空，不能伪造已生成清单');
  if (!/^[0-9a-f]{64}$/i.test(dataFingerprint) || !/^[0-9a-f]{40,64}$/i.test(generatedCommit)) {
    throw new Error('镜头数据库生成指纹无效');
  }
  const index = buildLensProfileIndex(profiles);
  return {
    version: 'LENS_PROFILE_BUNDLE_V1', sourceIdentifier, dataFingerprint,
    profileIds: Array.from(index.keys()).sort(), noticePath, generatedCommit
  };
}

function scoreCandidate(profile: LensProfileRecord, exif: LensExifEvidence): LensMatchCandidate | undefined {
  let score = 0;
  const reasons: string[] = [];
  const makeMatch = equalIdentifier(profile.make, exif.make);
  const modelMatch = equalIdentifier(profile.model, exif.model);
  const lensMatch = equalIdentifier(profile.lensModel, exif.lensModel);
  if (exif.make !== undefined && !makeMatch) return undefined;
  if (exif.model !== undefined && !modelMatch) return undefined;
  if (exif.lensModel !== undefined && !lensMatch) return undefined;
  if (makeMatch) { score += 500; reasons.push('机身品牌匹配'); }
  if (modelMatch) { score += 500; reasons.push('机身型号匹配'); }
  if (lensMatch) { score += 700; reasons.push('镜头型号匹配'); }
  if (exif.mount !== undefined) {
    if (!equalIdentifier(profile.mount, exif.mount)) return undefined;
    score += 120; reasons.push('卡口匹配');
  }
  if (exif.sensorCropFactor !== undefined) {
    if (Math.abs(profile.sensorCropFactor - exif.sensorCropFactor) > 0.0001) return undefined;
    score += 80; reasons.push('传感器裁切匹配');
  }
  if (exif.focalLengthMm !== undefined) {
    if (!inRange(exif.focalLengthMm, profile.focalLengthMm)) return undefined;
    score += 200; reasons.push('焦段覆盖');
  }
  if (exif.apertureFNumber !== undefined) {
    if (!inRange(exif.apertureFNumber, profile.apertureFNumber)) return undefined;
    score += 100; reasons.push('光圈覆盖');
  }
  if (exif.focusDistanceM !== undefined && !inRange(exif.focusDistanceM, profile.focusDistanceM)) return undefined;
  if (exif.focusDistanceM !== undefined) { score += 40; reasons.push('对焦距离覆盖'); }
  return { profile: cloneProfile(profile), score, reasons };
}

function assertProfilePair(left: LensProfileRecord, right: LensProfileRecord): void {
  const errors = [...validateLensProfile(left), ...validateLensProfile(right)];
  if (errors.length > 0) throw new Error(`插值档案无效：${unique(errors).join('；')}`);
  if (left.familyId !== right.familyId || left.mount !== right.mount ||
    left.sensorCropFactor !== right.sensorCropFactor || left.calibrationFocalLengthMm >= right.calibrationFocalLengthMm) {
    throw new Error('镜头档案插值只能发生在同一档案族的相邻标定点');
  }
}

function interpolateCoefficients(left: LensProfileCoefficients, right: LensProfileCoefficients,
  ratio: number): LensProfileCoefficients {
  const blend = (a: number, b: number): number => a + (b - a) * ratio;
  return {
    distortion: { k1: blend(left.distortion.k1, right.distortion.k1), k2: blend(left.distortion.k2, right.distortion.k2),
      k3: blend(left.distortion.k3, right.distortion.k3), p1: blend(left.distortion.p1, right.distortion.p1),
      p2: blend(left.distortion.p2, right.distortion.p2) },
    chromatic: { redScale: blend(left.chromatic.redScale, right.chromatic.redScale), blueScale: blend(left.chromatic.blueScale, right.chromatic.blueScale) },
    vignette: { amount: blend(left.vignette.amount, right.vignette.amount), falloff: blend(left.vignette.falloff, right.vignette.falloff) }
  };
}

function coefficientsFingerprint(value: LensProfileCoefficients): string {
  return JSON.stringify(value);
}

function cloneProfile(profile: LensProfileRecord): LensProfileRecord {
  return JSON.parse(JSON.stringify(profile)) as LensProfileRecord;
}

function validateCoefficients(value: LensProfileCoefficients, errors: string[]): void {
  if (value === undefined || value === null || value.distortion === undefined || value.chromatic === undefined || value.vignette === undefined) {
    errors.push('镜头档案校正系数缺失');
    return;
  }
  for (const key of ['k1', 'k2', 'k3', 'p1', 'p2']) {
    if (!Number.isFinite(value.distortion[key as keyof LensProfileDistortion])) errors.push(`畸变系数 ${key} 无效`);
  }
  if (!Number.isFinite(value.chromatic.redScale) || value.chromatic.redScale < 0.995 || value.chromatic.redScale > 1.005 ||
    !Number.isFinite(value.chromatic.blueScale) || value.chromatic.blueScale < 0.995 || value.chromatic.blueScale > 1.005) {
    errors.push('横向色差系数超出安全范围');
  }
  if (!Number.isFinite(value.vignette.amount) || value.vignette.amount < 0 || value.vignette.amount > 1 ||
    !Number.isFinite(value.vignette.falloff) || value.vignette.falloff < 0.25 || value.vignette.falloff > 8) {
    errors.push('暗角系数超出安全范围');
  }
}

function validateRange(value: LensProfileRange | undefined, minimum: number, maximum: number,
  label: string, errors: string[]): void {
  if (value === undefined || value === null || !Number.isFinite(value.min) || !Number.isFinite(value.max) || value.min < minimum ||
    value.max > maximum || value.min > value.max) errors.push(`${label}覆盖范围无效`);
}

function inRange(value: number, range: LensProfileRange | undefined): boolean {
  return range !== undefined && Number.isFinite(value) && value >= range.min && value <= range.max;
}

function equalIdentifier(left: string, right: string | undefined): boolean {
  return right !== undefined && normalizeLensIdentifier(left) === normalizeLensIdentifier(right);
}

export function normalizeLensIdentifier(value: string): string {
  return value.normalize('NFKC').toLowerCase().replace(/[^a-z0-9]+/g, '');
}

function unique(values: string[]): string[] {
  return Array.from(new Set(values));
}
