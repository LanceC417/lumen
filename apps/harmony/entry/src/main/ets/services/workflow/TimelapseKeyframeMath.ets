import { TimelapseKeyframe } from '../../models/LandscapeWorkflow';

export const TIMELAPSE_MAX_KEYFRAMES: number = 24;

export function defaultTimelapseKeyframes(endExposureEv: number = 0): TimelapseKeyframe[] {
  return [
    {
      position: 0, exposureEv: 0, temperature: 0, tint: 0, contrast: 0, saturation: 0,
      highlights: 0, shadows: 0, blueSaturation: 0, skyExposureEv: 0
    },
    {
      position: 1,
      exposureEv: clamp(endExposureEv, -5, 5),
      temperature: 0,
      tint: 0,
      contrast: 0,
      saturation: 0,
      highlights: 0,
      shadows: 0,
      blueSaturation: 0,
      skyExposureEv: 0
    }
  ];
}

export function normalizeTimelapseKeyframes(input: TimelapseKeyframe[] | undefined,
  legacyEndExposureEv: number = 0): TimelapseKeyframe[] {
  if (input === undefined || input.length === 0) {
    return defaultTimelapseKeyframes(legacyEndExposureEv);
  }
  if (input.length > TIMELAPSE_MAX_KEYFRAMES) {
    throw new RangeError(`Timelapse keyframes exceed ${TIMELAPSE_MAX_KEYFRAMES}`);
  }
  const normalized: TimelapseKeyframe[] = [];
  for (let index = 0; index < input.length; index += 1) {
    const item = input[index];
    const highlights = item.highlights === undefined ? 0 : item.highlights;
    const shadows = item.shadows === undefined ? 0 : item.shadows;
    const blueSaturation = item.blueSaturation === undefined ? 0 : item.blueSaturation;
    const skyExposureEv = item.skyExposureEv === undefined ? 0 : item.skyExposureEv;
    if (!Number.isFinite(item.position) || !Number.isFinite(item.exposureEv) ||
      !Number.isFinite(item.temperature) || !Number.isFinite(item.tint) ||
      !Number.isFinite(item.contrast) || !Number.isFinite(item.saturation) ||
      !Number.isFinite(highlights) || !Number.isFinite(shadows) ||
      !Number.isFinite(blueSaturation) || !Number.isFinite(skyExposureEv)) {
      throw new RangeError('Timelapse keyframe values must be finite');
    }
    normalized.push({
      position: clamp(item.position, 0, 1),
      exposureEv: clamp(item.exposureEv, -5, 5),
      temperature: clamp(item.temperature, -100, 100),
      tint: clamp(item.tint, -100, 100),
      contrast: clamp(item.contrast, -100, 100),
      saturation: clamp(item.saturation, -100, 100),
      highlights: clamp(highlights, -100, 100),
      shadows: clamp(shadows, -100, 100),
      blueSaturation: clamp(blueSaturation, -100, 100),
      skyExposureEv: clamp(skyExposureEv, -3, 3)
    });
  }
  normalized.sort((left: TimelapseKeyframe, right: TimelapseKeyframe): number => left.position - right.position);
  const deduplicated: TimelapseKeyframe[] = [];
  for (let index = 0; index < normalized.length; index += 1) {
    const item = normalized[index];
    if (deduplicated.length > 0 && Math.abs(deduplicated[deduplicated.length - 1].position - item.position) < 0.0001) {
      deduplicated[deduplicated.length - 1] = copyKeyframe(item);
    } else {
      deduplicated.push(copyKeyframe(item));
    }
  }
  if (deduplicated[0].position > 0) {
    const first = copyKeyframe(deduplicated[0]);
    first.position = 0;
    deduplicated.unshift(first);
  }
  if (deduplicated[deduplicated.length - 1].position < 1) {
    const last = copyKeyframe(deduplicated[deduplicated.length - 1]);
    last.position = 1;
    deduplicated.push(last);
  }
  return deduplicated;
}

export function interpolateTimelapseKeyframe(keyframes: TimelapseKeyframe[], position: number): TimelapseKeyframe {
  const normalized = normalizeTimelapseKeyframes(keyframes, 0);
  const target = clamp(position, 0, 1);
  if (target <= normalized[0].position) {
    return copyKeyframeAt(normalized[0], target);
  }
  for (let index = 1; index < normalized.length; index += 1) {
    const right = normalized[index];
    if (target > right.position) {
      continue;
    }
    const left = normalized[index - 1];
    const fraction = (target - left.position) / Math.max(0.000001, right.position - left.position);
    return {
      position: target,
      exposureEv: mix(left.exposureEv, right.exposureEv, fraction),
      temperature: mix(left.temperature, right.temperature, fraction),
      tint: mix(left.tint, right.tint, fraction),
      contrast: mix(left.contrast, right.contrast, fraction),
      saturation: mix(left.saturation, right.saturation, fraction),
      highlights: mix(left.highlights, right.highlights, fraction),
      shadows: mix(left.shadows, right.shadows, fraction),
      blueSaturation: mix(left.blueSaturation, right.blueSaturation, fraction),
      skyExposureEv: mix(left.skyExposureEv, right.skyExposureEv, fraction)
    };
  }
  return copyKeyframeAt(normalized[normalized.length - 1], target);
}

export function copyTimelapseKeyframes(input: TimelapseKeyframe[]): TimelapseKeyframe[] {
  const result: TimelapseKeyframe[] = [];
  for (let index = 0; index < input.length; index += 1) {
    result.push(copyKeyframe(input[index]));
  }
  return result;
}

function copyKeyframe(input: TimelapseKeyframe): TimelapseKeyframe {
  return {
    position: input.position,
    exposureEv: input.exposureEv,
    temperature: input.temperature,
    tint: input.tint,
    contrast: input.contrast,
    saturation: input.saturation,
    highlights: input.highlights === undefined ? 0 : input.highlights,
    shadows: input.shadows === undefined ? 0 : input.shadows,
    blueSaturation: input.blueSaturation === undefined ? 0 : input.blueSaturation,
    skyExposureEv: input.skyExposureEv === undefined ? 0 : input.skyExposureEv
  };
}

function copyKeyframeAt(input: TimelapseKeyframe, position: number): TimelapseKeyframe {
  const result = copyKeyframe(input);
  result.position = position;
  return result;
}

function mix(left: number, right: number, fraction: number): number {
  return left + (right - left) * fraction;
}

function clamp(value: number, minimum: number, maximum: number): number {
  return Math.max(minimum, Math.min(maximum, value));
}
