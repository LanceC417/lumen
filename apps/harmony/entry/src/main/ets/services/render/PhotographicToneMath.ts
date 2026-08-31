import type { AdjustmentGlobalToneInput } from './AdjustmentColorMath';

/** Original, display-referred photographic tone operator. Input/output are linear sRGB. */
export interface PhotographicToneKernel {
  redBalance: number;
  greenBalance: number;
  blueBalance: number;
  exposureGain: number;
  contrastSlope: number;
  brightnessShift: number;
  shadowShift: number;
  highlightShift: number;
  blackShift: number;
  whiteShift: number;
  shoulderKnee: number;
  saturationGain: number;
  vibrance: number;
  inputMaximum: number;
  toneIdentity: boolean;
  neutral: boolean;
  luminanceLut: Float64Array;
}

const LUT_SIZE = 8193;
const LOG_TWO = Math.LN2;
const PIVOT_LOGIT = Math.log(0.18 / 0.82);
const SHADOW_CENTER = Math.log(0.18 / 0.82);
const HIGHLIGHT_CENTER = Math.log(0.45 / 0.55);
const BLACK_CENTER = Math.log(0.035 / 0.965);
const WHITE_CENTER = Math.log(0.8 / 0.2);

function clamp(value: number, minimum: number, maximum: number): number {
  return Math.max(minimum, Math.min(maximum, value));
}

function control(value: number, limit: number = 100): number {
  return Number.isFinite(value) ? clamp(value, -limit, limit) : 0;
}

function luminance(red: number, green: number, blue: number): number {
  return red * 0.2126 + green * 0.7152 + blue * 0.0722;
}

function sigmoid(value: number): number {
  if (value < 0) {
    const exponential = Math.exp(value);
    return exponential / (1 + exponential);
  }
  return 1 / (1 + Math.exp(-value));
}

/**
 * Each range acts in log-odds luminance z=log(Y/(1-Y)), not independently on RGB.
 * Its map is z'=z+s*w(z). Logistic w has |w'|<=1/(4*width), |s|<=ln(4),
 * width>=0.85. Therefore dz'/dz>=1-ln(4)/3.4>0.59, including both signs.
 * Composition with positive contrast slope, exposure and the shoulder stays monotone
 * for EVERY legal combination, not merely for the presets covered by photographs.
 */
function mapLuminance(value: number, kernel: PhotographicToneKernel): number {
  if (value <= 0) return 0;
  if (kernel.toneIdentity) return value;
  let exposed = value * kernel.exposureGain;
  if (exposed > kernel.shoulderKnee) {
    const width = 1 - kernel.shoulderKnee;
    exposed = width > 0
      ? kernel.shoulderKnee + width * (1 - Math.exp(-(exposed - kernel.shoulderKnee) / width))
      : Math.min(exposed, 1);
  }
  if (exposed >= 1) return 1;
  let position = Math.log(exposed / (1 - exposed));
  position = PIVOT_LOGIT + (position - PIVOT_LOGIT) * kernel.contrastSlope;
  position += kernel.brightnessShift;
  position += kernel.shadowShift * (1 - sigmoid((position - SHADOW_CENTER) / 1.25));
  position += kernel.highlightShift * sigmoid((position - HIGHLIGHT_CENTER) / 1.25);
  position += kernel.blackShift * (1 - sigmoid((position - BLACK_CENTER) / 0.85));
  position += kernel.whiteShift * sigmoid((position - WHITE_CENTER) / 0.85);
  return sigmoid(position);
}

export function createPhotographicToneKernel(input: AdjustmentGlobalToneInput): PhotographicToneKernel {
  const temperature = control(input.temperature) / 100;
  const tint = control(input.tint) / 100;
  // These are relative creative white-balance controls, NOT a camera-calibrated Kelvin
  // or CAT transform. Multiplicative gains cannot become negative; neutral luminance
  // normalization separates an intentional color-balance change from exposure.
  const red = Math.pow(2, temperature * 0.3 + tint * 0.08);
  const green = Math.pow(2, -tint * 0.16);
  const blue = Math.pow(2, -temperature * 0.3 + tint * 0.08);
  const balanceLuminance = luminance(red, green, blue);
  const exposureGain = Math.pow(2, control(input.exposure, 5));
  const contrast = control(input.contrast);
  const dehaze = control(input.dehaze);
  const brightness = control(input.brightness);
  const shadows = control(input.shadows);
  const highlights = control(input.highlights);
  const blacks = control(input.blacks);
  const whites = control(input.whites);
  const saturation = control(input.saturation);
  const vibrance = control(input.vibrance);
  const toneIdentity = exposureGain === 1 && contrast === 0 && dehaze === 0 && brightness === 0 &&
    shadows === 0 && highlights === 0 && blacks === 0 && whites === 0;
  // Normalized balance weights sum to one: for input RGB in [0,1], balanced Y
  // remains in [0,1], even when an individual channel exceeds 1. Its gamut is
  // handled by chroma compression, never by activating a hidden luminance shoulder.
  const peakGain = Math.max(1, exposureGain);
  const kernel: PhotographicToneKernel = {
    redBalance: red / balanceLuminance,
    greenBalance: green / balanceLuminance,
    blueBalance: blue / balanceLuminance,
    exposureGain,
    // Dehaze here remains global haze-contrast, not spatial atmospheric recovery.
    contrastSlope: Math.pow(2, contrast / 100 + dehaze / 200),
    brightnessShift: brightness / 100 * LOG_TWO,
    shadowShift: shadows / 100 * 2 * LOG_TWO,
    highlightShift: highlights / 100 * 2 * LOG_TWO,
    blackShift: blacks / 100 * 2 * LOG_TWO,
    whiteShift: whites / 100 * 2 * LOG_TWO,
    // Exposure is exactly 2^EV below this C1 shoulder. The knee tends to 1 as
    // gain tends to 1, so tiny exposure changes cannot suddenly activate a look.
    shoulderKnee: 1 - 0.2 * (1 - 1 / peakGain),
    saturationGain: 1 + saturation / 100,
    vibrance: vibrance / 100,
    // Keep Y=1 an exact LUT endpoint. Extending to an individual WB channel gain
    // would interpolate across the hard-white endpoint when a tiny tone edit starts.
    inputMaximum: 1,
    toneIdentity,
    neutral: toneIdentity && temperature === 0 && tint === 0 && saturation === 0 && vibrance === 0,
    luminanceLut: new Float64Array(LUT_SIZE)
  };
  // Quadratic abscissae devote precision to dark sky / shadow gradients. Only a
  // sqrt + interpolation is needed per pixel; no log/exp or allocations for tone.
  for (let index = 0; index < LUT_SIZE; index += 1) {
    const unit = index / (LUT_SIZE - 1);
    kernel.luminanceLut[index] = mapLuminance(unit * unit * kernel.inputMaximum, kernel);
  }
  return kernel;
}

function sampleLuminance(value: number, kernel: PhotographicToneKernel): number {
  if (kernel.toneIdentity) return value;
  if (value <= 0) return 0;
  if (value >= kernel.inputMaximum) return mapLuminance(value, kernel);
  const coordinate = Math.sqrt(value / kernel.inputMaximum) * (LUT_SIZE - 1);
  const left = Math.floor(coordinate);
  const right = left + 1;
  // Interpolate in physical Y, not sqrt(Y); a neutral/linear exposure section is
  // thus exactly linear even between knots, rather than slightly lifted in black.
  const leftUnit = left / (LUT_SIZE - 1);
  const rightUnit = right / (LUT_SIZE - 1);
  const leftY = leftUnit * leftUnit * kernel.inputMaximum;
  const rightY = rightUnit * rightUnit * kernel.inputMaximum;
  const mix = (value - leftY) / (rightY - leftY);
  return kernel.luminanceLut[left] + (kernel.luminanceLut[right] - kernel.luminanceLut[left]) * mix;
}

/**
 * Gamut boundary is met along a SINGLE nonnegative chroma scalar about neutral Y.
 * This keeps luminance and linear-RGB opponent direction; individual channels never
 * clip or reverse their order. It is NOT a claim of constant CIE/perceptual hue.
 * Below an adaptive knee chromaticity is unchanged. Beyond it an exponential C1
 * shoulder approaches the boundary before clipping. At identity softness is zero.
 */
function compressChroma(red: number, green: number, blue: number, target: number,
  softness: number, result: number[]): void {
  const redDifference = red - target;
  const greenDifference = green - target;
  const blueDifference = blue - target;
  const maximum = Math.max(redDifference, greenDifference, blueDifference);
  const minimum = Math.min(redDifference, greenDifference, blueDifference);
  let limit = Number.POSITIVE_INFINITY;
  if (maximum > 0) limit = (1 - target) / maximum;
  if (minimum < 0) limit = Math.min(limit, -target / minimum);
  let scale = 1;
  if (limit <= 0) scale = 0;
  else if (Number.isFinite(limit)) {
    const knee = limit * (1 - softness);
    if (scale > knee) {
      const width = limit - knee;
      scale = width > 1e-15
        ? knee + width * (1 - Math.exp(-(scale - knee) / width))
        : Math.min(scale, limit);
    }
  }
  result[0] = target + redDifference * scale;
  result[1] = target + greenDifference * scale;
  result[2] = target + blueDifference * scale;
}

/** Remap linear RGB to target Y; also shared by the v2 master luminance curve. */
export function remapPhotographicLuminance(red: number, green: number, blue: number,
  targetY: number, result: number[]): void {
  const sourceY = luminance(red, green, blue);
  const target = Number.isFinite(targetY) ? clamp(targetY, 0, 1) : 0;
  if (!(sourceY > 0)) {
    result[0] = target;
    result[1] = target;
    result[2] = target;
    return;
  }
  const gain = target / sourceY;
  const softness = 0.18 * Math.abs(target - sourceY) / (Math.max(target, sourceY) + 0.02);
  compressChroma(red * gain, green * gain, blue * gain, target, softness, result);
}

export function applyPhotographicTone(red: number, green: number, blue: number,
  kernel: PhotographicToneKernel, result: number[]): void {
  if (kernel.neutral) {
    result[0] = red;
    result[1] = green;
    result[2] = blue;
    return;
  }
  red *= kernel.redBalance;
  green *= kernel.greenBalance;
  blue *= kernel.blueBalance;
  const sourceY = luminance(red, green, blue);
  const target = sampleLuminance(sourceY, kernel);
  remapPhotographicLuminance(red, green, blue, target, result);
  if (kernel.saturationGain === 1 && kernel.vibrance === 0) return;
  const maximum = Math.max(result[0], result[1], result[2]);
  const minimum = Math.min(result[0], result[1], result[2]);
  const saturation = maximum > 0 ? clamp((maximum - minimum) / maximum, 0, 1) : 0;
  // Avoid additional saturation of already vivid colors; an exact neutral remains
  // neutral. This is saturation protection, not an unvalidated skin detector.
  const vibranceGain = Math.max(0, 1 + kernel.vibrance * (1 - saturation) * 0.75);
  const colorGain = kernel.saturationGain * vibranceGain;
  const finalY = clamp(target, 0, 1);
  const softness = 0.18 * Math.min(1, Math.abs(colorGain - 1));
  compressChroma(finalY + (result[0] - finalY) * colorGain,
    finalY + (result[1] - finalY) * colorGain,
    finalY + (result[2] - finalY) * colorGain, finalY, softness, result);
}
