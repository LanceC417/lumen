// 该文件同时由 ArkTS 与仓库内 Node 单测加载，因此只保留无平台依赖的结构类型；
// 后端/客户端公开契约与这里保持同形，避免 TypeScript 文件直接导入 .ets。
export type AnalyticsEventName =
  | 'app_open'
  | 'project_create'
  | 'image_import'
  | 'raw_import'
  | 'raw_import_failed'
  | 'workflow_start'
  | 'workflow_success'
  | 'workflow_failed'
  | 'export_success'
  | 'export_failed'
  | 'delivery_failed'
  | 'subscription_trial_start'
  | 'subscription_purchase_success'
  | 'feedback_submit'
  | 'crash_report';

export type AnalyticsDeviceType = 'pc' | 'pad' | 'unknown';
export type AnalyticsPropertyValue = string | number | boolean;
export type AnalyticsEventSource =
  'file_picker' | 'gallery' | 'share' | 'clipboard' | 'continuation' | 'blank' | 'external';
export type AnalyticsMediaFormat = 'jpeg' | 'png' | 'tiff' | 'raw' | 'heif' | 'mp4' | 'other';
export type AnalyticsWorkflowKind =
  'hdr' | 'focus-stack' | 'stack' | 'panorama' | 'milky-way-star-reduction' | 'timelapse';
export type AnalyticsEventStage =
  'import' | 'probe' | 'develop' | 'preflight' | 'align' | 'merge' | 'render' | 'encode' |
  'deliver' | 'feedback' | 'runtime';
export type AnalyticsFailureCategory =
  'unsupported_format' | 'invalid_input' | 'permission_denied' | 'insufficient_storage' |
  'memory_limit' | 'cancelled' | 'network_unavailable' | 'decode_failed' | 'encode_failed' |
  'alignment_failed' | 'backend_rejected' | 'corrupted_file' | 'unknown';
export type AnalyticsOutputKind = 'image' | 'image_sequence' | 'video' | 'project';

export interface AnalyticsEvent {
  name: AnalyticsEventName;
  anonymousDeviceId: string;
  appVersion: string;
  deviceType: AnalyticsDeviceType;
  occurredAt: string;
  properties?: Record<string, AnalyticsPropertyValue>;
}

export const MAX_ANALYTICS_OUTBOX_RECORDS: number = 200;
export const MAX_ANALYTICS_PROPERTIES: number = 30;

const EVENT_NAMES: AnalyticsEventName[] = [
  'app_open',
  'project_create',
  'image_import',
  'raw_import',
  'raw_import_failed',
  'workflow_start',
  'workflow_success',
  'workflow_failed',
  'export_success',
  'export_failed',
  'delivery_failed',
  'subscription_trial_start',
  'subscription_purchase_success',
  'feedback_submit',
  'crash_report'
];

const EVENT_SOURCES: string[] = [
  'file_picker', 'gallery', 'share', 'clipboard', 'continuation', 'blank', 'external'
];
const MEDIA_FORMATS: string[] = ['jpeg', 'png', 'tiff', 'raw', 'heif', 'mp4', 'other'];
const WORKFLOW_KINDS: string[] = [
  'hdr', 'focus-stack', 'stack', 'panorama', 'milky-way-star-reduction', 'timelapse'
];
const EVENT_STAGES: string[] = [
  'import', 'probe', 'develop', 'preflight', 'align', 'merge', 'render', 'encode',
  'deliver', 'feedback', 'runtime'
];
const FAILURE_CATEGORIES: string[] = [
  'unsupported_format', 'invalid_input', 'permission_denied', 'insufficient_storage',
  'memory_limit', 'cancelled', 'network_unavailable', 'decode_failed', 'encode_failed',
  'alignment_failed', 'backend_rejected', 'corrupted_file', 'unknown'
];
const OUTPUT_KINDS: string[] = ['image', 'image_sequence', 'video', 'project'];
const COLOR_PROFILES: string[] = ['sRGB', 'Display P3', 'Adobe RGB (1998)'];
const FEEDBACK_TYPES: string[] = [
  'suggestion', 'bug', 'crash', 'rawCompatibility', 'importExport', 'subscription', 'other'
];

export function isAnalyticsEventName(value: string): value is AnalyticsEventName {
  return EVENT_NAMES.indexOf(value as AnalyticsEventName) >= 0;
}

export function isAnalyticsDeviceType(value: string): value is AnalyticsDeviceType {
  return value === 'pc' || value === 'pad' || value === 'unknown';
}

/**
 * UI、导出和工作流共用的受控事件映射。把这些纯规则放在页面之外，避免
 * Index.ets、后台投影和测试分别维护一套容易漂移的字符串判断。
 */
export function resolveAnalyticsMediaFormat(extension: string): AnalyticsMediaFormat {
  const normalized = extension.trim().toLowerCase().replace('.', '');
  if (normalized === 'jpg' || normalized === 'jpeg') {
    return 'jpeg';
  }
  if (normalized === 'png') {
    return 'png';
  }
  if (normalized === 'tif' || normalized === 'tiff') {
    return 'tiff';
  }
  if (normalized === 'heif' || normalized === 'heic') {
    return 'heif';
  }
  if (normalized === 'mp4') {
    return 'mp4';
  }
  if (['dng', 'raw', 'cr2', 'cr3', 'nef', 'arw', 'raf', 'orf', 'rw2'].indexOf(normalized) >= 0) {
    return 'raw';
  }
  return 'other';
}

export function resolveAnalyticsFailureCategory(value: string | undefined): AnalyticsFailureCategory {
  const code = value === undefined ? '' : value.toUpperCase();
  if (code.includes('CANCEL')) {
    return 'cancelled';
  }
  if (code.includes('PERMISSION') || code.includes('ACCESS')) {
    return 'permission_denied';
  }
  if (code.includes('UNSUPPORTED') || code.includes('FORMAT')) {
    return 'unsupported_format';
  }
  if (code.includes('MEMORY') || code.includes('OOM') || code.includes('TOO_LARGE') || code.includes('PIXEL_LIMIT')) {
    return 'memory_limit';
  }
  if (code.includes('STORAGE') || code.includes('SPACE') || code.includes('DISK')) {
    return 'insufficient_storage';
  }
  if (code.includes('CORRUPT')) {
    return 'corrupted_file';
  }
  if (code.includes('DECODE') || code.includes('READ')) {
    return 'decode_failed';
  }
  if (code.includes('ENCODE') || code.includes('WRITE')) {
    return 'encode_failed';
  }
  if (code.includes('ALIGN') || code.includes('MATCH') || code.includes('FEATURE') ||
    code.includes('OVERLAP') || code.includes('CONTROL_POINT')) {
    return 'alignment_failed';
  }
  if (code.includes('INVALID') || code.includes('PREFLIGHT') || code.includes('DIMENSION') ||
    code.includes('COUNT')) {
    return 'invalid_input';
  }
  return 'unknown';
}

export function resolveAnalyticsWorkflowStage(phase: string): AnalyticsEventStage {
  const normalized = phase.trim().toLowerCase();
  if (normalized.includes('align') || normalized.includes('feature') || normalized.includes('solve') ||
    normalized.includes('warp')) {
    return 'align';
  }
  if (normalized.includes('write') || normalized.includes('encode')) {
    return 'encode';
  }
  if (normalized.includes('decode') || normalized.includes('analy') || normalized.includes('valid')) {
    return 'preflight';
  }
  if (normalized.includes('render') || normalized.includes('tone') || normalized.includes('reconstruct')) {
    return 'render';
  }
  return 'merge';
}

export function resolveAnalyticsOutputKind(
  kind: AnalyticsWorkflowKind,
  timelapseOutputFormat?: string
): AnalyticsOutputKind {
  if (kind !== 'timelapse') {
    return 'image';
  }
  return timelapseOutputFormat === 'image-sequence' ? 'image_sequence' : 'video';
}

/**
 * Returns a detached, bounded properties object. Unsupported values are rejected instead of
 * stringified, so file objects, URIs, project documents and arbitrary diagnostics cannot leak.
 */
export function normalizeAnalyticsProperties(
  value: Record<string, AnalyticsPropertyValue> | undefined
): Record<string, AnalyticsPropertyValue> | undefined {
  if (value === undefined) {
    return undefined;
  }
  const keys = Object.keys(value);
  if (keys.length > MAX_ANALYTICS_PROPERTIES) {
    return undefined;
  }
  const result: Record<string, AnalyticsPropertyValue> = {};
  for (let index = 0; index < keys.length; index += 1) {
    const key = keys[index];
    const item = value[key];
    if (key.length < 1 || key.length > 80 || item === undefined) {
      return undefined;
    }
    if (typeof item === 'string') {
      if (item.length > 500 || containsPathLikeValue(item)) {
        return undefined;
      }
      result[key] = item;
      continue;
    }
    if (typeof item === 'number') {
      if (!Number.isFinite(item)) {
        return undefined;
      }
      result[key] = item;
      continue;
    }
    if (typeof item === 'boolean') {
      result[key] = item;
      continue;
    }
    return undefined;
  }
  return result;
}

export function createAnalyticsEvent(
  name: AnalyticsEventName,
  anonymousDeviceId: string,
  appVersion: string,
  deviceType: AnalyticsDeviceType,
  occurredAt: string,
  properties?: Record<string, AnalyticsPropertyValue>
): AnalyticsEvent | undefined {
  const normalizedId = anonymousDeviceId.trim();
  const normalizedVersion = appVersion.trim();
  const timestamp = Date.parse(occurredAt);
  if (!isAnalyticsEventName(name) || normalizedId.length < 3 || normalizedId.length > 160 ||
    normalizedVersion.length < 1 || normalizedVersion.length > 64 || !isAnalyticsDeviceType(deviceType) ||
    !Number.isFinite(timestamp)) {
    return undefined;
  }
  const normalizedProperties = normalizeEventProperties(name, properties);
  if (normalizedProperties === undefined) {
    return undefined;
  }
  const event: AnalyticsEvent = {
    name,
    anonymousDeviceId: normalizedId,
    appVersion: normalizedVersion,
    deviceType,
    occurredAt: new Date(timestamp).toISOString()
  };
  if (normalizedProperties !== undefined && Object.keys(normalizedProperties).length > 0) {
    event.properties = normalizedProperties;
  }
  return event;
}

function normalizeEventProperties(
  name: AnalyticsEventName,
  properties: Record<string, AnalyticsPropertyValue> | undefined
): Record<string, AnalyticsPropertyValue> | undefined {
  const normalized = properties === undefined ? {} : normalizeAnalyticsProperties(properties);
  if (normalized === undefined) {
    return undefined;
  }
  const keys = Object.keys(normalized);
  const allowed = analyticsPropertyKeys(name);
  for (let index = 0; index < keys.length; index += 1) {
    const key = keys[index];
    if (allowed.indexOf(key) < 0 || !isAnalyticsPropertyValue(key, normalized[key])) {
      return undefined;
    }
  }
  const required = requiredAnalyticsPropertyKeys(name);
  for (let index = 0; index < required.length; index += 1) {
    if (keys.indexOf(required[index]) < 0) {
      return undefined;
    }
  }
  return normalized;
}

function analyticsPropertyKeys(name: AnalyticsEventName): string[] {
  if (name === 'project_create') {
    return ['source', 'width', 'height'];
  }
  if (name === 'image_import' || name === 'raw_import') {
    return ['source', 'format', 'createdProject'];
  }
  if (name === 'raw_import_failed') {
    return ['stage', 'failureCategory', 'format'];
  }
  if (name === 'workflow_start' || name === 'workflow_success' || name === 'workflow_failed') {
    return ['workflowKind', 'stage', 'failureCategory', 'sourceCount', 'durationMs', 'outputKind'];
  }
  if (name === 'export_success' || name === 'export_failed') {
    return ['format', 'width', 'height', 'colorProfile', 'effectiveBits', 'stage', 'failureCategory', 'durationMs'];
  }
  if (name === 'delivery_failed') {
    return ['workflowKind', 'outputKind', 'stage', 'failureCategory'];
  }
  if (name === 'feedback_submit') {
    return ['type', 'queued'];
  }
  if (name === 'crash_report') {
    return ['stage', 'failureCategory'];
  }
  return [];
}

function requiredAnalyticsPropertyKeys(name: AnalyticsEventName): string[] {
  if (name === 'raw_import_failed') {
    return ['stage', 'failureCategory'];
  }
  if (name === 'workflow_start' || name === 'workflow_success') {
    return ['workflowKind', 'stage'];
  }
  if (name === 'workflow_failed') {
    return ['workflowKind', 'stage', 'failureCategory'];
  }
  if (name === 'export_failed') {
    return ['stage', 'failureCategory'];
  }
  if (name === 'delivery_failed') {
    return ['workflowKind', 'outputKind', 'stage', 'failureCategory'];
  }
  if (name === 'crash_report') {
    return ['stage', 'failureCategory'];
  }
  return [];
}

function isAnalyticsPropertyValue(key: string, value: AnalyticsPropertyValue): boolean {
  if (key === 'source') {
    return typeof value === 'string' && EVENT_SOURCES.indexOf(value) >= 0;
  }
  if (key === 'format') {
    return typeof value === 'string' && MEDIA_FORMATS.indexOf(value) >= 0;
  }
  if (key === 'workflowKind') {
    return typeof value === 'string' && WORKFLOW_KINDS.indexOf(value) >= 0;
  }
  if (key === 'stage') {
    return typeof value === 'string' && EVENT_STAGES.indexOf(value) >= 0;
  }
  if (key === 'failureCategory') {
    return typeof value === 'string' && FAILURE_CATEGORIES.indexOf(value) >= 0;
  }
  if (key === 'outputKind') {
    return typeof value === 'string' && OUTPUT_KINDS.indexOf(value) >= 0;
  }
  if (key === 'colorProfile') {
    return typeof value === 'string' && COLOR_PROFILES.indexOf(value) >= 0;
  }
  if (key === 'type') {
    return typeof value === 'string' && FEEDBACK_TYPES.indexOf(value) >= 0;
  }
  if (key === 'createdProject' || key === 'queued') {
    return typeof value === 'boolean';
  }
  if (typeof value !== 'number' || !Number.isInteger(value)) {
    return false;
  }
  if (key === 'width' || key === 'height') {
    return value >= 1 && value <= 200_000;
  }
  if (key === 'sourceCount') {
    return value >= 1 && value <= 100_000;
  }
  if (key === 'durationMs') {
    return value >= 0 && value <= 7 * 24 * 60 * 60_000;
  }
  if (key === 'effectiveBits') {
    return value === 8 || value === 10 || value === 12 || value === 14 || value === 16 || value === 32;
  }
  return false;
}

/** Keeps the newest bounded set while preserving FIFO order inside that set. */
export function trimAnalyticsOutbox<T>(records: T[], maximum: number = MAX_ANALYTICS_OUTBOX_RECORDS): T[] {
  const safeMaximum = Math.max(1, Math.floor(maximum));
  if (records.length <= safeMaximum) {
    return records.slice();
  }
  return records.slice(records.length - safeMaximum);
}

function containsPathLikeValue(value: string): boolean {
  const normalized = value.toLowerCase();
  return normalized.indexOf('file://') >= 0 || normalized.indexOf('content://') >= 0 ||
    normalized.indexOf('datashare://') >= 0 || normalized.indexOf('/users/') >= 0 ||
    normalized.indexOf('\\\\') >= 0;
}
