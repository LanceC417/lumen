export type SubscriptionPlan = 'free' | 'pro_monthly' | 'pro_yearly' | 'education';
export type EntitlementRiskState = 'normal' | 'suspicious' | 'blocked';
export type RemoteAccessSource = 'none' | 'network' | 'cache';
export type RemoteAccessStatus = 'unconfigured' | 'offline' | 'partial' | 'online';

export interface RemoteFeatureFlags {
  enableAdvancedAdjustments: boolean;
  enableMaskTools: boolean;
  enableLocalExport: boolean;
  enableCloudSync: boolean;
  enableAiEngine: boolean;
  enableAiAgent: boolean;
}

export interface RemotePlanLimits {
  freeMaxProjects: number;
  freeMaxLayers: number;
  freeMaxExportLongEdge: number;
}

export interface RemoteCommerceConfig {
  monthlyProductId: string;
  yearlyProductId: string;
}

export interface RemoteConfig {
  version: number;
  updatedAt: string;
  featureFlags: RemoteFeatureFlags;
  planLimits: RemotePlanLimits;
  commerce: RemoteCommerceConfig;
  watermarkText: string;
}

export interface SignedEntitlementToken {
  userId?: string;
  anonymousDeviceId?: string;
  deviceId: string;
  plan: SubscriptionPlan;
  features: string[];
  limits: Record<string, number>;
  issuedAt: string;
  expiresAt: string;
  entitlementVersion: number;
  riskState: EntitlementRiskState;
  signature: string;
}

export interface RemoteAccessSnapshot {
  deviceId: string;
  configured: boolean;
  status: RemoteAccessStatus;
  config?: RemoteConfig;
  entitlement?: SignedEntitlementToken;
  configSource: RemoteAccessSource;
  entitlementSource: RemoteAccessSource;
  configReceivedAt: string;
  entitlementReceivedAt: string;
  lastRefreshAt: string;
  latestObservedAt: string;
  message: string;
}

export interface FeatureGateDecision {
  allowed: boolean;
  managed: boolean;
  reason: string;
}

export interface ExportGateInput {
  format: string;
  width: number;
  height: number;
}

// 未连接服务时仍必须遵守产品定义的免费版边界，不能把“无配置”解释成“全部解锁”。
const DEFAULT_FREE_MAX_PROJECTS = 3;
const DEFAULT_FREE_MAX_LAYERS = 5;
const DEFAULT_FREE_MAX_EXPORT_LONG_EDGE = 3000;

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function isIsoTimestamp(value: unknown): value is string {
  return typeof value === 'string' && value !== '' && Number.isFinite(Date.parse(value));
}

function isBoundedInteger(value: unknown, minimum: number, maximum: number): value is number {
  return typeof value === 'number' && Number.isInteger(value) && value >= minimum && value <= maximum;
}

function isPlan(value: unknown): value is SubscriptionPlan {
  return value === 'free' || value === 'pro_monthly' || value === 'pro_yearly' || value === 'education';
}

function isRiskState(value: unknown): value is EntitlementRiskState {
  return value === 'normal' || value === 'suspicious' || value === 'blocked';
}

function isIdentifier(value: unknown): value is string {
  return typeof value === 'string' && value.trim().length >= 3 && value.trim().length <= 160 &&
    !/[\u0000-\u001f\u007f]/.test(value);
}

function isOptionalIdentifier(value: unknown): boolean {
  return value === undefined || isIdentifier(value);
}

function normalizeStringList(value: unknown): string[] | undefined {
  if (!Array.isArray(value) || value.length > 100) {
    return undefined;
  }
  const result: string[] = [];
  for (let index = 0; index < value.length; index += 1) {
    const item = value[index];
    if (!isIdentifier(item)) {
      return undefined;
    }
    const normalized = item.trim();
    if (result.indexOf(normalized) < 0) {
      result.push(normalized);
    }
  }
  return result;
}

function normalizeLimits(value: unknown): Record<string, number> | undefined {
  if (!isRecord(value)) {
    return undefined;
  }
  const result: Record<string, number> = {};
  const entries = Object.entries(value);
  if (entries.length > 100) {
    return undefined;
  }
  for (let index = 0; index < entries.length; index += 1) {
    const [key, item] = entries[index];
    if (!isIdentifier(key) || typeof item !== 'number' || !Number.isFinite(item) || item < 0 || item > 1_000_000) {
      return undefined;
    }
    result[key] = item;
  }
  return result;
}

/** Strictly accepts the complete public config contract. Partial/admin responses never become gates. */
export function normalizeRemoteConfig(value: unknown): RemoteConfig | undefined {
  if (!isRecord(value) || !isBoundedInteger(value.version, 1, 2_147_483_647) ||
    !isIsoTimestamp(value.updatedAt) || !isRecord(value.featureFlags) || !isRecord(value.planLimits) ||
    (value.commerce !== undefined && !isRecord(value.commerce)) ||
    typeof value.watermarkText !== 'string' || value.watermarkText.length > 100) {
    return undefined;
  }
  const flags = value.featureFlags;
  const limits = value.planLimits;
  const commerce = isRecord(value.commerce) ? value.commerce : {};
  const flagNames = [
    'enableAdvancedAdjustments',
    'enableMaskTools',
    'enableLocalExport',
    'enableCloudSync',
    'enableAiEngine',
    'enableAiAgent'
  ];
  for (let index = 0; index < flagNames.length; index += 1) {
    if (typeof flags[flagNames[index]] !== 'boolean') {
      return undefined;
    }
  }
  if (!isBoundedInteger(limits.freeMaxProjects, 0, 100_000) ||
    !isBoundedInteger(limits.freeMaxLayers, 0, 100_000) ||
    !isBoundedInteger(limits.freeMaxExportLongEdge, 0, 100_000) ||
    (commerce.monthlyProductId !== undefined &&
      (typeof commerce.monthlyProductId !== 'string' || commerce.monthlyProductId.length > 160)) ||
    (commerce.yearlyProductId !== undefined &&
      (typeof commerce.yearlyProductId !== 'string' || commerce.yearlyProductId.length > 160))) {
    return undefined;
  }
  return {
    version: value.version,
    updatedAt: value.updatedAt,
    featureFlags: {
      enableAdvancedAdjustments: flags.enableAdvancedAdjustments as boolean,
      enableMaskTools: flags.enableMaskTools as boolean,
      enableLocalExport: flags.enableLocalExport as boolean,
      enableCloudSync: flags.enableCloudSync as boolean,
      enableAiEngine: flags.enableAiEngine as boolean,
      enableAiAgent: flags.enableAiAgent as boolean
    },
    planLimits: {
      freeMaxProjects: limits.freeMaxProjects,
      freeMaxLayers: limits.freeMaxLayers,
      freeMaxExportLongEdge: limits.freeMaxExportLongEdge
    },
    commerce: {
      monthlyProductId: commerce.monthlyProductId as string ?? '',
      yearlyProductId: commerce.yearlyProductId as string ?? ''
    },
    watermarkText: value.watermarkText
  };
}

/**
 * Validates token shape, identity binding and lifetime fields. The backend currently signs with a
 * server-only HMAC key, so the client deliberately does not claim local cryptographic verification.
 * Authenticity while online comes from the configured service transport; the opaque signature is
 * retained for the future asymmetric verifier and for server-side refresh/revocation flows.
 */
export function normalizeEntitlementToken(value: unknown, expectedDeviceId: string): SignedEntitlementToken | undefined {
  if (!isRecord(value) || !isIdentifier(value.deviceId) || value.deviceId.trim() !== expectedDeviceId ||
    !isOptionalIdentifier(value.userId) || !isOptionalIdentifier(value.anonymousDeviceId) ||
    !isPlan(value.plan) || !isIsoTimestamp(value.issuedAt) || !isIsoTimestamp(value.expiresAt) ||
    !isBoundedInteger(value.entitlementVersion, 1, 2_147_483_647) || !isRiskState(value.riskState) ||
    typeof value.signature !== 'string' || !/^[A-Za-z0-9_-]{43}$/.test(value.signature)) {
    return undefined;
  }
  const features = normalizeStringList(value.features);
  const limits = normalizeLimits(value.limits);
  if (features === undefined || limits === undefined) {
    return undefined;
  }
  const issuedAt = Date.parse(value.issuedAt);
  const expiresAt = Date.parse(value.expiresAt);
  if (expiresAt <= issuedAt || expiresAt - issuedAt > 8 * 24 * 60 * 60_000) {
    return undefined;
  }
  // A Pro token without a server-authenticated account identity must never unlock paid features.
  if (value.plan !== 'free' && !isIdentifier(value.userId)) {
    return undefined;
  }
  const token: SignedEntitlementToken = {
    deviceId: value.deviceId.trim(),
    plan: value.plan,
    features,
    limits,
    issuedAt: value.issuedAt,
    expiresAt: value.expiresAt,
    entitlementVersion: value.entitlementVersion,
    riskState: value.riskState,
    signature: value.signature
  };
  if (isIdentifier(value.userId)) {
    token.userId = value.userId.trim();
  }
  if (isIdentifier(value.anonymousDeviceId)) {
    token.anonymousDeviceId = value.anonymousDeviceId.trim();
  }
  return token;
}

export function isEntitlementCurrent(token: SignedEntitlementToken | undefined, effectiveNowMs: number): boolean {
  return token !== undefined && Number.isFinite(effectiveNowMs) && Date.parse(token.issuedAt) <= effectiveNowMs + 5 * 60_000 &&
    Date.parse(token.expiresAt) > effectiveNowMs;
}

export function effectiveNow(snapshot: RemoteAccessSnapshot, systemNowMs: number): number {
  const observed = Date.parse(snapshot.latestObservedAt);
  return Number.isFinite(observed) ? Math.max(systemNowMs, observed) : systemNowMs;
}

function unmanagedAllowed(): FeatureGateDecision {
  return { allowed: true, managed: false, reason: '' };
}

function denied(reason: string): FeatureGateDecision {
  return { allowed: false, managed: true, reason };
}

function allowedManaged(): FeatureGateDecision {
  return { allowed: true, managed: true, reason: '' };
}

function remoteFlagDecision(snapshot: RemoteAccessSnapshot, flag: keyof RemoteFeatureFlags,
  unavailableReason: string): FeatureGateDecision {
  if (snapshot.config === undefined) {
    return unmanagedAllowed();
  }
  return snapshot.config.featureFlags[flag] ? allowedManaged() : denied(unavailableReason);
}

function paidFeatureDecision(snapshot: RemoteAccessSnapshot, feature: string, systemNowMs: number,
  unavailableReason: string): FeatureGateDecision {
  const token = snapshot.entitlement;
  if (token === undefined) {
    return denied('登录并同步有效的 Pro 权益后才能使用此功能');
  }
  if (!isEntitlementCurrent(token, effectiveNow(snapshot, systemNowMs))) {
    return denied('权益需要联网刷新后才能继续使用此功能');
  }
  if (token.riskState === 'blocked') {
    return denied('当前账号权益暂不可用，请联系支持');
  }
  if (token.riskState === 'suspicious') {
    return denied('请联网确认账号权益后再使用此功能');
  }
  return token.features.indexOf(feature) >= 0 ? allowedManaged() : denied(unavailableReason);
}

export function canUseAdvancedAdjustments(snapshot: RemoteAccessSnapshot,
  systemNowMs: number = Date.now()): FeatureGateDecision {
  const flag = remoteFlagDecision(snapshot, 'enableAdvancedAdjustments', '高级调整当前未开放');
  if (!flag.allowed) {
    return flag;
  }
  const paid = paidFeatureDecision(snapshot, 'pro_adjust', systemNowMs, '当前方案不包含高级调整');
  return flag.managed || paid.managed ? paid : unmanagedAllowed();
}

export function canUseMaskTools(snapshot: RemoteAccessSnapshot,
  systemNowMs: number = Date.now()): FeatureGateDecision {
  const flag = remoteFlagDecision(snapshot, 'enableMaskTools', '蒙版工具当前未开放');
  if (!flag.allowed) {
    return flag;
  }
  const paid = paidFeatureDecision(snapshot, 'pro_layer', systemNowMs, '当前方案不包含图层蒙版');
  return flag.managed || paid.managed ? paid : unmanagedAllowed();
}

export function canRunFullWorkflow(snapshot: RemoteAccessSnapshot,
  systemNowMs: number = Date.now()): FeatureGateDecision {
  return paidFeatureDecision(snapshot, 'pro_adjust', systemNowMs, '完整风光工作流需要 Pro 权益');
}

export function canBatchExport(snapshot: RemoteAccessSnapshot,
  systemNowMs: number = Date.now()): FeatureGateDecision {
  const flag = remoteFlagDecision(snapshot, 'enableLocalExport', '本地导出当前未开放');
  if (!flag.allowed) {
    return flag;
  }
  const paid = paidFeatureDecision(snapshot, 'pro_export', systemNowMs, '批量导出需要 Pro 权益');
  return flag.managed || paid.managed ? paid : unmanagedAllowed();
}

function freeLimit(snapshot: RemoteAccessSnapshot, tokenName: string, configValue: number): number {
  const tokenValue = snapshot.entitlement?.plan === 'free'
    ? snapshot.entitlement.limits[tokenName]
    : undefined;
  if (typeof tokenValue === 'number' && Number.isFinite(tokenValue) && tokenValue >= 0) {
    return Math.trunc(tokenValue);
  }
  return configValue;
}

export function canExport(snapshot: RemoteAccessSnapshot, input: ExportGateInput,
  systemNowMs: number = Date.now()): FeatureGateDecision {
  const flag = remoteFlagDecision(snapshot, 'enableLocalExport', '本地导出当前未开放');
  if (!flag.allowed) {
    return flag;
  }
  const token = snapshot.entitlement;
  if (token === undefined) {
    const maximum = snapshot.config?.planLimits.freeMaxExportLongEdge ?? DEFAULT_FREE_MAX_EXPORT_LONG_EDGE;
    if (input.format === 'JPEG' && maximum > 0 && Math.max(input.width, input.height) <= maximum) {
      return snapshot.config === undefined ? unmanagedAllowed() : allowedManaged();
    }
    return denied(`免费版支持最长边不超过 ${maximum} 像素的 JPEG 导出`);
  }
  const current = isEntitlementCurrent(token, effectiveNow(snapshot, systemNowMs));
  if (current && token.riskState === 'normal' && token.features.indexOf('pro_export') >= 0) {
    return allowedManaged();
  }
  const fallbackLimit = snapshot.config?.planLimits.freeMaxExportLongEdge ?? 0;
  const maxLongEdge = freeLimit(snapshot, 'maxExportLongEdge', fallbackLimit);
  if (input.format === 'JPEG' && token.features.indexOf('jpeg_export') >= 0 && maxLongEdge > 0 &&
    Math.max(input.width, input.height) <= maxLongEdge) {
    return allowedManaged();
  }
  if (!current) {
    return denied('权益需要联网刷新；当前只能继续编辑项目');
  }
  return denied(`当前方案支持最长边不超过 ${maxLongEdge} 像素的 JPEG 导出`);
}

export function canCreateProject(snapshot: RemoteAccessSnapshot, currentProjectCount: number,
  systemNowMs: number = Date.now()): FeatureGateDecision {
  const token = snapshot.entitlement;
  if (token === undefined) {
    const maximum = snapshot.config?.planLimits.freeMaxProjects ?? DEFAULT_FREE_MAX_PROJECTS;
    return currentProjectCount < maximum
      ? (snapshot.config === undefined ? unmanagedAllowed() : allowedManaged())
      : denied(`免费版最多保留 ${maximum} 个本地项目`);
  }
  if (isEntitlementCurrent(token, effectiveNow(snapshot, systemNowMs)) && token.riskState === 'normal' &&
    token.features.indexOf('pro_layer') >= 0) {
    return allowedManaged();
  }
  const fallbackLimit = snapshot.config?.planLimits.freeMaxProjects ?? 0;
  const maximum = freeLimit(snapshot, 'maxProjects', fallbackLimit);
  return currentProjectCount < maximum ? allowedManaged() : denied(`当前方案最多保留 ${maximum} 个本地项目`);
}

export function canAddLayer(snapshot: RemoteAccessSnapshot, currentLayerCount: number,
  systemNowMs: number = Date.now()): FeatureGateDecision {
  const token = snapshot.entitlement;
  if (token === undefined) {
    const maximum = snapshot.config?.planLimits.freeMaxLayers ?? DEFAULT_FREE_MAX_LAYERS;
    return currentLayerCount < maximum
      ? (snapshot.config === undefined ? unmanagedAllowed() : allowedManaged())
      : denied(`免费版每个项目最多使用 ${maximum} 个图层`);
  }
  if (isEntitlementCurrent(token, effectiveNow(snapshot, systemNowMs)) && token.riskState === 'normal' &&
    token.features.indexOf('pro_layer') >= 0) {
    return allowedManaged();
  }
  const fallbackLimit = snapshot.config?.planLimits.freeMaxLayers ?? 0;
  const maximum = freeLimit(snapshot, 'maxLayers', fallbackLimit);
  return currentLayerCount < maximum ? allowedManaged() : denied(`当前方案每个项目最多使用 ${maximum} 个图层`);
}

export function planLabel(plan: SubscriptionPlan | undefined): string {
  if (plan === 'pro_monthly') {
    return 'Pro 月度';
  }
  if (plan === 'pro_yearly') {
    return 'Pro 年度';
  }
  if (plan === 'education') {
    return '教育版';
  }
  return plan === 'free' ? '基础版' : '尚未同步';
}

export interface RemoteAccessPresentation {
  planLabel: string;
  statusLabel: string;
  sourceLabel: string;
  expiryLabel: string;
  configLabel: string;
  timestampLabel: string;
  detailMessage: string;
}

/** 服务状态弹窗的中文展示投影；页面不再分散维护来源、过期和离线文案。 */
export function remoteAccessSourceLabel(source: RemoteAccessSource): string {
  if (source === 'network') return '本次在线同步';
  if (source === 'cache') return '上次同步缓存';
  return '尚未同步';
}

export function remoteAccessTimestampLabel(value: string): string {
  if (value === '' || !Number.isFinite(Date.parse(value))) return '尚无记录';
  const date = new Date(value);
  const pad = (part: number): string => part < 10 ? `0${part}` : `${part}`;
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())} ${
    pad(date.getHours())}:${pad(date.getMinutes())}`;
}

export function projectRemoteAccessPresentation(
  snapshot: RemoteAccessSnapshot,
  gateMessage: string,
  systemNowMs: number = Date.now()
): RemoteAccessPresentation {
  let statusLabel = '本机模式';
  if (snapshot.status === 'online') statusLabel = '已在线同步';
  else if (snapshot.status === 'partial') statusLabel = '部分状态已同步';
  else if (snapshot.status === 'offline') {
    statusLabel = snapshot.configSource === 'cache' || snapshot.entitlementSource === 'cache'
      ? '离线 · 使用上次同步结果' : '暂时离线';
  }

  const token = snapshot.entitlement;
  let currentPlanLabel = '尚未同步';
  let expiryLabel = '联网同步后显示';
  if (token !== undefined) {
    currentPlanLabel = isEntitlementCurrent(token, effectiveNow(snapshot, systemNowMs))
      ? planLabel(token.plan) : `${planLabel(token.plan)} · 需要刷新`;
    expiryLabel = remoteAccessTimestampLabel(token.expiresAt);
  }
  const configLabel = snapshot.config === undefined
    ? '尚未同步'
    : `版本 ${snapshot.config.version} · ${remoteAccessSourceLabel(snapshot.configSource)}`;

  return {
    planLabel: currentPlanLabel,
    statusLabel,
    sourceLabel: remoteAccessSourceLabel(snapshot.entitlementSource),
    expiryLabel,
    configLabel,
    timestampLabel: remoteAccessTimestampLabel(snapshot.lastRefreshAt),
    detailMessage: gateMessage === '' ? snapshot.message : gateMessage
  };
}
