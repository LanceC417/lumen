import type {
  AdminAnalyticsEventItem,
  AnalyticsColorProfile,
  AnalyticsEvent,
  AnalyticsEventName,
  AnalyticsEventSource,
  AnalyticsEventStage,
  AnalyticsFailureCategory,
  AnalyticsMediaFormat,
  AnalyticsOutputKind,
  AnalyticsWorkflowKind,
  FeedbackType
} from "@lumen/shared";

type AnalyticsPropertyValue = string | number | boolean;
type PropertyValidator = (value: unknown) => value is AnalyticsPropertyValue;

const EVENT_NAMES: ReadonlySet<AnalyticsEventName> = new Set([
  "app_open",
  "project_create",
  "image_import",
  "raw_import",
  "raw_import_failed",
  "workflow_start",
  "workflow_success",
  "workflow_failed",
  "export_success",
  "export_failed",
  "delivery_failed",
  "subscription_trial_start",
  "subscription_purchase_success",
  "feedback_submit",
  "crash_report"
]);

const EVENT_SOURCES: ReadonlySet<AnalyticsEventSource> = new Set([
  "file_picker", "gallery", "share", "clipboard", "continuation", "blank", "external"
]);
const MEDIA_FORMATS: ReadonlySet<AnalyticsMediaFormat> = new Set([
  "jpeg", "png", "tiff", "raw", "heif", "mp4", "other"
]);
const WORKFLOW_KINDS: ReadonlySet<AnalyticsWorkflowKind> = new Set([
  "hdr", "focus-stack", "stack", "panorama", "milky-way-star-reduction", "timelapse"
]);
const EVENT_STAGES: ReadonlySet<AnalyticsEventStage> = new Set([
  "import", "probe", "develop", "preflight", "align", "merge", "render", "encode",
  "deliver", "feedback", "runtime"
]);
const FAILURE_CATEGORIES: ReadonlySet<AnalyticsFailureCategory> = new Set([
  "unsupported_format", "invalid_input", "permission_denied", "insufficient_storage",
  "memory_limit", "cancelled", "network_unavailable", "decode_failed", "encode_failed",
  "alignment_failed", "backend_rejected", "corrupted_file", "unknown"
]);
const OUTPUT_KINDS: ReadonlySet<AnalyticsOutputKind> = new Set([
  "image", "image_sequence", "video", "project"
]);
const COLOR_PROFILES: ReadonlySet<AnalyticsColorProfile> = new Set([
  "sRGB", "Display P3", "Adobe RGB (1998)"
]);
const FEEDBACK_TYPES: ReadonlySet<FeedbackType> = new Set([
  "suggestion", "bug", "crash", "rawCompatibility", "importExport", "subscription", "other"
]);

const FAILURE_EVENT_NAMES: ReadonlySet<AnalyticsEventName> = new Set([
  "raw_import_failed", "workflow_failed", "export_failed", "delivery_failed", "crash_report"
]);

const TOP_LEVEL_KEYS = new Set([
  "name", "anonymousDeviceId", "appVersion", "deviceType", "occurredAt", "properties"
]);

const PROPERTY_VALIDATORS: Record<string, PropertyValidator> = {
  source: (value): value is AnalyticsEventSource => isStringInSet(value, EVENT_SOURCES),
  format: (value): value is AnalyticsMediaFormat => isStringInSet(value, MEDIA_FORMATS),
  workflowKind: (value): value is AnalyticsWorkflowKind => isStringInSet(value, WORKFLOW_KINDS),
  stage: (value): value is AnalyticsEventStage => isStringInSet(value, EVENT_STAGES),
  failureCategory: (value): value is AnalyticsFailureCategory => isStringInSet(value, FAILURE_CATEGORIES),
  outputKind: (value): value is AnalyticsOutputKind => isStringInSet(value, OUTPUT_KINDS),
  colorProfile: (value): value is AnalyticsColorProfile => isStringInSet(value, COLOR_PROFILES),
  type: (value): value is FeedbackType => isStringInSet(value, FEEDBACK_TYPES),
  width: isPositiveDimension,
  height: isPositiveDimension,
  sourceCount: (value): value is number => isBoundedInteger(value, 1, 100_000),
  durationMs: (value): value is number => isBoundedInteger(value, 0, 7 * 24 * 60 * 60_000),
  effectiveBits: (value): value is number => typeof value === "number" && [8, 10, 12, 14, 16, 32].includes(value),
  createdProject: (value): value is boolean => typeof value === "boolean",
  queued: (value): value is boolean => typeof value === "boolean"
};

const EVENT_PROPERTY_KEYS: Record<AnalyticsEventName, readonly string[]> = {
  app_open: [],
  project_create: ["source", "width", "height"],
  image_import: ["source", "format", "createdProject"],
  raw_import: ["source", "format", "createdProject"],
  raw_import_failed: ["stage", "failureCategory", "format"],
  workflow_start: ["workflowKind", "stage", "failureCategory", "sourceCount", "durationMs", "outputKind"],
  workflow_success: ["workflowKind", "stage", "failureCategory", "sourceCount", "durationMs", "outputKind"],
  workflow_failed: ["workflowKind", "stage", "failureCategory", "sourceCount", "durationMs", "outputKind"],
  export_success: ["format", "width", "height", "colorProfile", "effectiveBits", "stage", "failureCategory", "durationMs"],
  export_failed: ["format", "width", "height", "colorProfile", "effectiveBits", "stage", "failureCategory", "durationMs"],
  delivery_failed: ["workflowKind", "outputKind", "stage", "failureCategory"],
  subscription_trial_start: [],
  subscription_purchase_success: [],
  feedback_submit: ["type", "queued"],
  crash_report: ["stage", "failureCategory"]
};

const REQUIRED_PROPERTY_KEYS: Partial<Record<AnalyticsEventName, readonly string[]>> = {
  raw_import_failed: ["stage", "failureCategory"],
  workflow_start: ["workflowKind", "stage"],
  workflow_success: ["workflowKind", "stage"],
  workflow_failed: ["workflowKind", "stage", "failureCategory"],
  export_failed: ["stage", "failureCategory"],
  delivery_failed: ["workflowKind", "outputKind", "stage", "failureCategory"],
  crash_report: ["stage", "failureCategory"]
};

export function normalizeAnalyticsEvent(value: unknown, now: Date): AnalyticsEvent | undefined {
  if (!isRecord(value)
    || !hasOnlyKeys(value, TOP_LEVEL_KEYS)
    || !isAnalyticsEventName(value.name)
    || !isSafeIdentifier(value.anonymousDeviceId, 3, 160)
    || !isSafeVersion(value.appVersion)
    || !isDeviceType(value.deviceType)
    || !isIsoDate(value.occurredAt)) {
    return undefined;
  }

  const occurredAt = Date.parse(value.occurredAt);
  if (occurredAt > now.getTime() + 5 * 60_000 || occurredAt < now.getTime() - 366 * 24 * 60 * 60_000) {
    return undefined;
  }
  const properties = normalizeEventProperties(value.name, value.properties);
  if (properties === undefined) {
    return undefined;
  }

  const event: AnalyticsEvent = {
    name: value.name,
    anonymousDeviceId: value.anonymousDeviceId.trim(),
    appVersion: value.appVersion.trim(),
    deviceType: value.deviceType,
    occurredAt: new Date(occurredAt).toISOString()
  };
  if (Object.keys(properties).length > 0) {
    event.properties = properties;
  }
  return event;
}

/** State-file validation uses the same privacy policy without applying the rolling ingest window. */
export function isPersistedAnalyticsEvent(value: unknown): value is AnalyticsEvent {
  if (!isRecord(value)
    || !hasOnlyKeys(value, TOP_LEVEL_KEYS)
    || !isAnalyticsEventName(value.name)
    || !isSafeIdentifier(value.anonymousDeviceId, 3, 160)
    || !isSafeVersion(value.appVersion)
    || !isDeviceType(value.deviceType)
    || !isIsoDate(value.occurredAt)) {
    return false;
  }
  return normalizeEventProperties(value.name, value.properties) !== undefined;
}

export function isAnalyticsEventName(value: unknown): value is AnalyticsEventName {
  return typeof value === "string" && EVENT_NAMES.has(value as AnalyticsEventName);
}

export function isAnalyticsEventStage(value: unknown): value is AnalyticsEventStage {
  return typeof value === "string" && EVENT_STAGES.has(value as AnalyticsEventStage);
}

export function isAnalyticsWorkflowKind(value: unknown): value is AnalyticsWorkflowKind {
  return typeof value === "string" && WORKFLOW_KINDS.has(value as AnalyticsWorkflowKind);
}

export function isFailureAnalyticsEventName(value: AnalyticsEventName): boolean {
  return FAILURE_EVENT_NAMES.has(value);
}

export function projectAdminAnalyticsEvent(event: AnalyticsEvent): AdminAnalyticsEventItem {
  const item: AdminAnalyticsEventItem = {
    name: event.name,
    appVersion: event.appVersion,
    deviceType: event.deviceType,
    occurredAt: event.occurredAt
  };
  const stage = event.properties?.stage;
  const workflowKind = event.properties?.workflowKind;
  const failureCategory = event.properties?.failureCategory;
  if (isAnalyticsEventStage(stage)) {
    item.stage = stage;
  }
  if (isAnalyticsWorkflowKind(workflowKind)) {
    item.workflowKind = workflowKind;
  }
  if (typeof failureCategory === "string"
    && FAILURE_CATEGORIES.has(failureCategory as AnalyticsFailureCategory)) {
    item.failureCategory = failureCategory as AnalyticsFailureCategory;
  }
  return item;
}

function normalizeEventProperties(
  name: AnalyticsEventName,
  value: unknown
): Record<string, AnalyticsPropertyValue> | undefined {
  const raw = value === undefined ? {} : value;
  if (!isRecord(raw)) {
    return undefined;
  }
  const keys = Object.keys(raw);
  const allowedKeys = new Set(EVENT_PROPERTY_KEYS[name]);
  if (keys.some((key) => !allowedKeys.has(key))) {
    return undefined;
  }
  const requiredKeys = REQUIRED_PROPERTY_KEYS[name] ?? [];
  if (requiredKeys.some((key) => !Object.prototype.hasOwnProperty.call(raw, key))) {
    return undefined;
  }

  const normalized: Record<string, AnalyticsPropertyValue> = {};
  for (const key of keys) {
    const validator = PROPERTY_VALIDATORS[key];
    const propertyValue = raw[key];
    if (validator === undefined || !validator(propertyValue)
      || (typeof propertyValue === "string" && containsSensitiveString(propertyValue))) {
      return undefined;
    }
    normalized[key] = propertyValue;
  }
  return normalized;
}

function isDeviceType(value: unknown): value is AnalyticsEvent["deviceType"] {
  return value === "pc" || value === "pad" || value === "unknown";
}

function isPositiveDimension(value: unknown): value is number {
  return isBoundedInteger(value, 1, 200_000);
}

function isBoundedInteger(value: unknown, minimum: number, maximum: number): value is number {
  return typeof value === "number" && Number.isSafeInteger(value) && value >= minimum && value <= maximum;
}

function isSafeIdentifier(value: unknown, minimum: number, maximum: number): value is string {
  return typeof value === "string"
    && value.trim().length >= minimum
    && value.trim().length <= maximum
    && /^[A-Za-z0-9][A-Za-z0-9._-]*$/.test(value.trim())
    && !containsSensitiveString(value);
}

function isSafeVersion(value: unknown): value is string {
  return typeof value === "string"
    && value.trim().length >= 1
    && value.trim().length <= 64
    && /^[0-9A-Za-z][0-9A-Za-z.+_-]*$/.test(value.trim());
}

function containsSensitiveString(value: string): boolean {
  const normalized = value.trim().toLocaleLowerCase();
  return normalized.includes("file://")
    || normalized.includes("content://")
    || normalized.includes("datashare://")
    || normalized.includes("http://")
    || normalized.includes("https://")
    || normalized.includes("/users/")
    || normalized.includes("/storage/")
    || normalized.includes("%2f")
    || normalized.includes("%5c")
    || normalized.includes("\\")
    || normalized.includes("../")
    || normalized.includes("..\\");
}

function isStringInSet<T extends string>(value: unknown, values: ReadonlySet<T>): value is T {
  return typeof value === "string" && values.has(value as T);
}

function hasOnlyKeys(value: Record<string, unknown>, allowed: ReadonlySet<string>): boolean {
  return Object.keys(value).every((key) => allowed.has(key));
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function isIsoDate(value: unknown): value is string {
  return typeof value === "string" && value !== "" && Number.isFinite(Date.parse(value));
}
