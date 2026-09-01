const D65 = { x: 0.95047, y: 1, z: 1.08883 };
const EPSILON = 216 / 24389;
const KAPPA = 24389 / 27;

export function srgbChannelToLinear(value) {
  const normalized = clamp01(value);
  return normalized <= 0.04045
    ? normalized / 12.92
    : ((normalized + 0.055) / 1.055) ** 2.4;
}

export function linearRgbToLab(red, green, blue) {
  const x = (red * 0.4124564 + green * 0.3575761 + blue * 0.1804375) / D65.x;
  const y = (red * 0.2126729 + green * 0.7151522 + blue * 0.0721750) / D65.y;
  const z = (red * 0.0193339 + green * 0.1191920 + blue * 0.9503041) / D65.z;
  const fx = labPivot(x);
  const fy = labPivot(y);
  const fz = labPivot(z);
  return [116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz)];
}

export function srgbToLab(red, green, blue) {
  return linearRgbToLab(
    srgbChannelToLinear(red),
    srgbChannelToLinear(green),
    srgbChannelToLinear(blue)
  );
}

/** CIEDE2000，角度全部在度数域表达，便于逐项对应标准公式。 */
export function deltaE2000(lab1, lab2) {
  const [l1, a1, b1] = lab1;
  const [l2, a2, b2] = lab2;
  const c1 = Math.hypot(a1, b1);
  const c2 = Math.hypot(a2, b2);
  const cBar = (c1 + c2) / 2;
  const cBar7 = cBar ** 7;
  const g = 0.5 * (1 - Math.sqrt(cBar7 / (cBar7 + 25 ** 7)));
  const a1Prime = (1 + g) * a1;
  const a2Prime = (1 + g) * a2;
  const c1Prime = Math.hypot(a1Prime, b1);
  const c2Prime = Math.hypot(a2Prime, b2);
  const h1Prime = hueDegrees(b1, a1Prime);
  const h2Prime = hueDegrees(b2, a2Prime);
  const deltaLPrime = l2 - l1;
  const deltaCPrime = c2Prime - c1Prime;
  let deltaHDegrees = h2Prime - h1Prime;
  if (c1Prime * c2Prime === 0) deltaHDegrees = 0;
  else if (deltaHDegrees > 180) deltaHDegrees -= 360;
  else if (deltaHDegrees < -180) deltaHDegrees += 360;
  const deltaHPrime = 2 * Math.sqrt(c1Prime * c2Prime) * sinDegrees(deltaHDegrees / 2);
  const lBarPrime = (l1 + l2) / 2;
  const cBarPrime = (c1Prime + c2Prime) / 2;
  let hBarPrime = h1Prime + h2Prime;
  if (c1Prime * c2Prime === 0) hBarPrime = h1Prime + h2Prime;
  else if (Math.abs(h1Prime - h2Prime) <= 180) hBarPrime /= 2;
  else if (h1Prime + h2Prime < 360) hBarPrime = (hBarPrime + 360) / 2;
  else hBarPrime = (hBarPrime - 360) / 2;
  const t = 1
    - 0.17 * cosDegrees(hBarPrime - 30)
    + 0.24 * cosDegrees(2 * hBarPrime)
    + 0.32 * cosDegrees(3 * hBarPrime + 6)
    - 0.20 * cosDegrees(4 * hBarPrime - 63);
  const deltaTheta = 30 * Math.exp(-(((hBarPrime - 275) / 25) ** 2));
  const cBarPrime7 = cBarPrime ** 7;
  const rC = 2 * Math.sqrt(cBarPrime7 / (cBarPrime7 + 25 ** 7));
  const sL = 1 + (0.015 * ((lBarPrime - 50) ** 2))
    / Math.sqrt(20 + ((lBarPrime - 50) ** 2));
  const sC = 1 + 0.045 * cBarPrime;
  const sH = 1 + 0.015 * cBarPrime * t;
  const rT = -sinDegrees(2 * deltaTheta) * rC;
  const lTerm = deltaLPrime / sL;
  const cTerm = deltaCPrime / sC;
  const hTerm = deltaHPrime / sH;
  return Math.sqrt(lTerm ** 2 + cTerm ** 2 + hTerm ** 2 + rT * cTerm * hTerm);
}

/**
 * 比较两张同尺寸 RGBA8 图。透明像素不参与颜色统计，但 alpha 始终独立计入误差。
 * 返回值全部可 JSON 序列化；完全一致时 PSNR 用 120 dB 封顶。大图抽样时只能证明
 * sampledByteExactMatch，exactMatch 仅在完整扫描且每个 RGBA 字节一致时为 true。
 */
export function measureRgba8Quality(reference, candidate, width, height, options = {}) {
  validateRgba8(reference, candidate, width, height);
  const deltaEs = [];
  const refY = [];
  const candidateY = [];
  const alphaThreshold = options.alphaThreshold ?? 0.5;
  if (!Number.isFinite(alphaThreshold) || alphaThreshold < 0 || alphaThreshold > 1) {
    throw new RangeError('alphaThreshold 必须位于 0 到 1');
  }
  let squaredRgbError = 0;
  let squaredAlphaError = 0;
  let rgbSamples = 0;
  let meanDeltaL = 0;
  let meanDeltaA = 0;
  let meanDeltaB = 0;
  let referenceClipCount = 0;
  let candidateClipCount = 0;
  let sampledPixelCount = 0;
  let sampledByteExactMatch = true;
  const pixelCount = width * height;
  const maximumSamples = options.maximumSamples ?? 1_000_000;
  if (!Number.isSafeInteger(maximumSamples) || maximumSamples < 1) {
    throw new RangeError('maximumSamples 必须是正安全整数');
  }
  const samplingStride = Math.max(1, Math.ceil(pixelCount / maximumSamples));
  for (let pixel = 0; pixel < pixelCount; pixel += samplingStride) {
    const offset = pixel * 4;
    sampledPixelCount += 1;
    for (let channel = 0; channel < 4; channel += 1) {
      if (reference[offset + channel] !== candidate[offset + channel]) sampledByteExactMatch = false;
    }
    const referenceAlpha = reference[offset + 3] / 255;
    const candidateAlpha = candidate[offset + 3] / 255;
    const alphaDifference = candidateAlpha - referenceAlpha;
    squaredAlphaError += alphaDifference * alphaDifference;
    if (referenceAlpha < alphaThreshold || candidateAlpha < alphaThreshold) continue;
    const referenceRgb = [reference[offset] / 255, reference[offset + 1] / 255, reference[offset + 2] / 255];
    const candidateRgb = [candidate[offset] / 255, candidate[offset + 1] / 255, candidate[offset + 2] / 255];
    const referenceLab = srgbToLab(...referenceRgb);
    const candidateLab = srgbToLab(...candidateRgb);
    deltaEs.push(deltaE2000(referenceLab, candidateLab));
    meanDeltaL += candidateLab[0] - referenceLab[0];
    meanDeltaA += candidateLab[1] - referenceLab[1];
    meanDeltaB += candidateLab[2] - referenceLab[2];
    const referenceLinear = referenceRgb.map(srgbChannelToLinear);
    const candidateLinear = candidateRgb.map(srgbChannelToLinear);
    refY.push(luminance(referenceLinear));
    candidateY.push(luminance(candidateLinear));
    for (let channel = 0; channel < 3; channel += 1) {
      const difference = candidateRgb[channel] - referenceRgb[channel];
      squaredRgbError += difference * difference;
      rgbSamples += 1;
    }
    if (referenceRgb.some((value) => value === 0 || value === 1)) referenceClipCount += 1;
    if (candidateRgb.some((value) => value === 0 || value === 1)) candidateClipCount += 1;
  }
  if (deltaEs.length === 0) throw new Error('没有同时可见的像素，无法计算画质指标');
  deltaEs.sort((left, right) => left - right);
  const mseRgb = squaredRgbError / rgbSamples;
  return {
    colorSpace: 'sRGB',
    transfer: 'sRGB',
    sampleCount: deltaEs.length,
    sampledPixelCount,
    samplingStride,
    fullPixelScan: samplingStride === 1,
    sampledByteExactMatch,
    exactMatch: samplingStride === 1 && sampledByteExactMatch,
    deltaE2000Median: round(percentile(deltaEs, 0.5), 6),
    deltaE2000P95: round(percentile(deltaEs, 0.95), 6),
    deltaE2000Max: round(deltaEs.at(-1), 6),
    psnrRgbDb: round(mseRgb === 0 ? 120 : 10 * Math.log10(1 / mseRgb), 6),
    ssimLuminance: round(globalSsim(refY, candidateY), 8),
    alphaRmse: round(Math.sqrt(squaredAlphaError / sampledPixelCount), 8),
    meanDeltaLab: [
      round(meanDeltaL / deltaEs.length, 6),
      round(meanDeltaA / deltaEs.length, 6),
      round(meanDeltaB / deltaEs.length, 6)
    ],
    referenceClippedPixelRatio: round(referenceClipCount / deltaEs.length, 8),
    candidateClippedPixelRatio: round(candidateClipCount / deltaEs.length, 8)
  };
}

function validateRgba8(reference, candidate, width, height) {
  if (!Number.isInteger(width) || width < 1 || !Number.isInteger(height) || height < 1) {
    throw new Error('像素尺寸必须是正整数');
  }
  const expected = width * height * 4;
  if (reference?.length !== expected || candidate?.length !== expected) {
    throw new Error(`RGBA8 字节数必须等于 width × height × 4（期望 ${expected}）`);
  }
}

function globalSsim(reference, candidate) {
  const count = reference.length;
  let meanReference = 0;
  let meanCandidate = 0;
  for (let index = 0; index < count; index += 1) {
    meanReference += reference[index];
    meanCandidate += candidate[index];
  }
  meanReference /= count;
  meanCandidate /= count;
  let varianceReference = 0;
  let varianceCandidate = 0;
  let covariance = 0;
  for (let index = 0; index < count; index += 1) {
    const ref = reference[index] - meanReference;
    const out = candidate[index] - meanCandidate;
    varianceReference += ref * ref;
    varianceCandidate += out * out;
    covariance += ref * out;
  }
  const divisor = Math.max(1, count - 1);
  varianceReference /= divisor;
  varianceCandidate /= divisor;
  covariance /= divisor;
  const c1 = 0.01 ** 2;
  const c2 = 0.03 ** 2;
  return ((2 * meanReference * meanCandidate + c1) * (2 * covariance + c2))
    / ((meanReference ** 2 + meanCandidate ** 2 + c1)
      * (varianceReference + varianceCandidate + c2));
}

function percentile(sorted, fraction) {
  const position = (sorted.length - 1) * fraction;
  const lower = Math.floor(position);
  const upper = Math.ceil(position);
  const weight = position - lower;
  return sorted[lower] * (1 - weight) + sorted[upper] * weight;
}

function luminance(rgb) {
  return rgb[0] * 0.2126729 + rgb[1] * 0.7151522 + rgb[2] * 0.0721750;
}

function labPivot(value) {
  return value > EPSILON ? Math.cbrt(value) : (KAPPA * value + 16) / 116;
}

function hueDegrees(y, x) {
  if (x === 0 && y === 0) return 0;
  const value = Math.atan2(y, x) * 180 / Math.PI;
  return value >= 0 ? value : value + 360;
}

function sinDegrees(value) {
  return Math.sin(value * Math.PI / 180);
}

function cosDegrees(value) {
  return Math.cos(value * Math.PI / 180);
}

function clamp01(value) {
  return Math.min(1, Math.max(0, value));
}

function round(value, digits) {
  const factor = 10 ** digits;
  return Math.round(value * factor) / factor;
}
