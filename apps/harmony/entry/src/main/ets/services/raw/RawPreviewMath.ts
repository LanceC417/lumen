import { RAW_PREVIEW_COLOR_PIPELINE_ID } from '../render/WorkingRasterColorContracts.ts';

export interface RawPreviewAdjustmentValues {
  exposureEv: number;
  temperatureKelvin: number;
  tint: number;
  highlightProtection: number;
}

export interface RawPreviewSize {
  rawWidth: number;
  rawHeight: number;
  outputWidth: number;
  outputHeight: number;
}

export interface RawPreviewClippingStats {
  sampleCount: number;
  shadowClippingRatio: number;
  highlightClippingRatio: number;
}

export interface RawPreviewCacheIdentity {
  canonicalKey: string;
  fileKey: string;
}

export function createRawPreviewBaseIdentity(
  contextCacheDirectory: string,
  sourceRevision: string,
  fileName: string,
  maximumLongEdge: number,
  colorPipelineId: string = RAW_PREVIEW_COLOR_PIPELINE_ID
): RawPreviewCacheIdentity {
  const canonicalKey = [
    'raw-preview-base-v2',
    contextCacheDirectory,
    sourceRevision,
    fileName.trim(),
    maximumLongEdge.toString(),
    colorPipelineId
  ].join('|');
  return {
    canonicalKey,
    fileKey: `${fnv1a(canonicalKey, 2166136261)}${fnv1a(canonicalKey, 3339675911)}`
  };
}

export function normalizeRawPreviewAdjustments(
  adjustments: RawPreviewAdjustmentValues
): RawPreviewAdjustmentValues {
  return {
    exposureEv: clampFinite(adjustments.exposureEv, -5, 5, 0),
    temperatureKelvin: clampFinite(adjustments.temperatureKelvin, 2000, 50000, 6500),
    tint: clampFinite(adjustments.tint, -150, 150, 0),
    highlightProtection: clampFinite(adjustments.highlightProtection, 0, 1, 0)
  };
}

/** 归一化后完全不改变基础解码的参数组合，可直接复用 neutral PNG。 */
export function isNeutralRawPreviewAdjustments(
  adjustments: RawPreviewAdjustmentValues
): boolean {
  const normalized = normalizeRawPreviewAdjustments(adjustments);
  return normalized.exposureEv === 0 && normalized.temperatureKelvin === 6500 &&
    normalized.tint === 0 && normalized.highlightProtection === 0;
}

/**
 * 预览永不放大源图。rawWidth/rawHeight 是送入 ImageKit 的方向校正前尺寸，
 * outputWidth/outputHeight 是应用 EXIF orientation 后 UI 实际显示的尺寸。
 */
export function fitRawPreviewSize(
  sourceWidth: number,
  sourceHeight: number,
  orientation: number,
  maximumLongEdge: number
): RawPreviewSize {
  if (!Number.isFinite(sourceWidth) || !Number.isFinite(sourceHeight) ||
    sourceWidth <= 0 || sourceHeight <= 0 || !Number.isInteger(maximumLongEdge) ||
    maximumLongEdge < 64 || maximumLongEdge > 2048) {
    return { rawWidth: 0, rawHeight: 0, outputWidth: 0, outputHeight: 0 };
  }
  const swapsAxes = orientation >= 5 && orientation <= 8;
  const displayWidth = swapsAxes ? sourceHeight : sourceWidth;
  const displayHeight = swapsAxes ? sourceWidth : sourceHeight;
  const scale = Math.min(1, maximumLongEdge / Math.max(displayWidth, displayHeight));
  const rawWidth = Math.max(1, Math.round(sourceWidth * scale));
  const rawHeight = Math.max(1, Math.round(sourceHeight * scale));
  return {
    rawWidth,
    rawHeight,
    outputWidth: swapsAxes ? rawHeight : rawWidth,
    outputHeight: swapsAxes ? rawWidth : rawHeight
  };
}

/**
 * 阴影按 RGB 三通道均落在 4/255 以下统计；高光按任一通道达到 251/255 统计。
 * 透明像素不进入样本，返回值为 0..1，供 UI 警告而不是替代直方图。
 */
export function analyzeRawPreviewClipping(
  rgba: Uint8Array,
  shadowThreshold: number = 4,
  highlightThreshold: number = 251
): RawPreviewClippingStats {
  const shadow = Math.max(0, Math.min(255, Math.round(shadowThreshold)));
  const highlight = Math.max(0, Math.min(255, Math.round(highlightThreshold)));
  let sampleCount = 0;
  let shadowCount = 0;
  let highlightCount = 0;
  const pixelCount = Math.floor(rgba.length / 4);
  for (let index = 0; index < pixelCount; index += 1) {
    const offset = index * 4;
    if (rgba[offset + 3] === 0) {
      continue;
    }
    const red = rgba[offset];
    const green = rgba[offset + 1];
    const blue = rgba[offset + 2];
    sampleCount += 1;
    if (red <= shadow && green <= shadow && blue <= shadow) {
      shadowCount += 1;
    }
    if (red >= highlight || green >= highlight || blue >= highlight) {
      highlightCount += 1;
    }
  }
  if (sampleCount === 0) {
    return { sampleCount: 0, shadowClippingRatio: 0, highlightClippingRatio: 0 };
  }
  return {
    sampleCount,
    shadowClippingRatio: shadowCount / sampleCount,
    highlightClippingRatio: highlightCount / sampleCount
  };
}

/** canonicalKey 用于内存去重，fileKey 只用于不泄露原 URI 的缓存文件名。 */
export function createRawPreviewCacheIdentity(
  contextCacheDirectory: string,
  sourceRevision: string,
  fileName: string,
  adjustments: RawPreviewAdjustmentValues,
  maximumLongEdge: number,
  colorPipelineId: string = RAW_PREVIEW_COLOR_PIPELINE_ID
): RawPreviewCacheIdentity {
  const normalized = normalizeRawPreviewAdjustments(adjustments);
  const canonicalKey = [
    'raw-preview-v2',
    contextCacheDirectory,
    sourceRevision,
    fileName.trim(),
    maximumLongEdge.toString(),
    normalized.exposureEv.toFixed(4),
    normalized.temperatureKelvin.toFixed(2),
    normalized.tint.toFixed(3),
    normalized.highlightProtection.toFixed(4),
    colorPipelineId
  ].join('|');
  return {
    canonicalKey,
    fileKey: `${fnv1a(canonicalKey, 2166136261)}${fnv1a(canonicalKey, 3339675911)}`
  };
}

function fnv1a(value: string, seed: number): string {
  let hash = seed >>> 0;
  for (let index = 0; index < value.length; index += 1) {
    hash ^= value.charCodeAt(index);
    hash = Math.imul(hash, 16777619) >>> 0;
  }
  return hash.toString(16).padStart(8, '0');
}

function clampFinite(value: number, minimum: number, maximum: number, fallback: number): number {
  if (!Number.isFinite(value)) {
    return fallback;
  }
  return Math.max(minimum, Math.min(maximum, value));
}
