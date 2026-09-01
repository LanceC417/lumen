export interface GeometryMathCropInput {
  left?: number;
  top?: number;
  right?: number;
  bottom?: number;
}

export interface GeometryMathLensInput {
  k1?: number;
  k2?: number;
  k3?: number;
  p1?: number;
  p2?: number;
}

export interface GeometryMathChromaticInput {
  redScale?: number;
  blueScale?: number;
}

export interface GeometryMathVignetteInput {
  amount?: number;
  falloff?: number;
}

export interface GeometryMathParametersInput {
  lens?: GeometryMathLensInput;
  chromaticAberration?: GeometryMathChromaticInput;
  vignette?: GeometryMathVignetteInput;
  rotationDegrees?: number;
  horizonDegrees?: number;
  verticalPerspective?: number;
  horizontalPerspective?: number;
  scale?: number;
  crop?: GeometryMathCropInput;
}

export interface GeometryMathParameters {
  k1: number;
  k2: number;
  k3: number;
  p1: number;
  p2: number;
  redScale: number;
  blueScale: number;
  vignetteAmount: number;
  vignetteFalloff: number;
  rotationDegrees: number;
  horizonDegrees: number;
  verticalPerspective: number;
  horizontalPerspective: number;
  scale: number;
  cropLeft: number;
  cropTop: number;
  cropRight: number;
  cropBottom: number;
}

export interface GeometryMathSize {
  width: number;
  height: number;
}

export interface GeometrySourceCoordinate {
  greenX: number;
  greenY: number;
  redX: number;
  redY: number;
  blueX: number;
  blueY: number;
  vignetteGain: number;
  valid: boolean;
}

export interface GeometryMathResult {
  pixels: Uint8Array;
  width: number;
  height: number;
  parameters: GeometryMathParameters;
  fullyTransparentPixelCount: number;
  partiallyTransparentPixelCount: number;
}

export interface GeometryMaskResult {
  coverage: Uint8Array;
  width: number;
  height: number;
  parameters: GeometryMathParameters;
}

interface ChannelSample {
  value: number;
  alpha: number;
}

interface RgbaSample {
  red: number;
  green: number;
  blue: number;
  alpha: number;
}

interface GeometryMappingState {
  inputWidth: number;
  inputHeight: number;
  outputWidth: number;
  outputHeight: number;
  centerX: number;
  centerY: number;
  shortRadius: number;
  maximumRadius: number;
  cropSpanX: number;
  cropSpanY: number;
  cosine: number;
  sine: number;
  parameters: GeometryMathParameters;
}

const DEGREE_TO_RADIAN = Math.PI / 180;
const MINIMUM_CROP_SPAN = 0.02;
const DENOMINATOR_EPSILON = 0.000001;

export const GEOMETRY_MAXIMUM_INPUT_PIXELS = 32_000_000;
export const GEOMETRY_MAXIMUM_OUTPUT_PIXELS = 32_000_000;
export const GEOMETRY_MAXIMUM_WORKING_BYTES = 512 * 1024 * 1024;
export const GEOMETRY_MAXIMUM_EDGE_LENGTH = 32_768;

export type GeometryMathErrorCode =
  'INVALID_DIMENSIONS' |
  'EDGE_LIMIT_EXCEEDED' |
  'PIXEL_LIMIT_EXCEEDED' |
  'COORDINATE_OUT_OF_RANGE' |
  'BUFFER_SIZE_MISMATCH' |
  'WORKING_MEMORY_LIMIT_EXCEEDED';

/**
 * 平台无关几何算法的稳定错误契约。上层只能判断 code，不能再依赖英文错误文案。
 */
export class GeometryMathError extends RangeError {
  readonly code: GeometryMathErrorCode;

  constructor(code: GeometryMathErrorCode, message: string) {
    super(message);
    this.name = 'GeometryMathError';
    this.code = code;
  }
}

export interface GeometryInputRasterPlan {
  withinLimit: boolean;
  width: number;
  height: number;
  requestedPixels: number;
  maximumPixels: number;
}

/**
 * 统一计算几何管线可接收的最大等比栅格。调用方只能用这份计划做前置门禁或明确的
 * 用户降尺寸建议，不能在导出内部静默缩图后再放大，以免把内存保护变成画质退化。
 */
export function planGeometryInputRaster(width: number, height: number): GeometryInputRasterPlan {
  if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0) {
    throw new GeometryMathError('INVALID_DIMENSIONS', 'Input dimensions must be positive integers');
  }
  const requestedPixels = width * height;
  if (!Number.isSafeInteger(requestedPixels)) {
    throw new GeometryMathError('PIXEL_LIMIT_EXCEEDED', 'Input pixel count is not a safe integer');
  }
  const withinLimit = width <= GEOMETRY_MAXIMUM_EDGE_LENGTH && height <= GEOMETRY_MAXIMUM_EDGE_LENGTH &&
    requestedPixels <= GEOMETRY_MAXIMUM_INPUT_PIXELS;
  if (withinLimit) {
    return { withinLimit: true, width, height, requestedPixels, maximumPixels: GEOMETRY_MAXIMUM_INPUT_PIXELS };
  }
  const scale = Math.min(
    1,
    GEOMETRY_MAXIMUM_EDGE_LENGTH / width,
    GEOMETRY_MAXIMUM_EDGE_LENGTH / height,
    Math.sqrt(GEOMETRY_MAXIMUM_INPUT_PIXELS / requestedPixels)
  );
  let fittedWidth = Math.max(1, Math.floor(width * scale));
  let fittedHeight = Math.max(1, Math.floor(height * scale));
  // 浮点边界上仍以整数乘积为最终合同，避免建议尺寸偶发越界一两个像素。
  while (fittedWidth * fittedHeight > GEOMETRY_MAXIMUM_INPUT_PIXELS) {
    if (fittedWidth / width >= fittedHeight / height) fittedWidth -= 1;
    else fittedHeight -= 1;
  }
  return {
    withinLimit: false,
    width: fittedWidth,
    height: fittedHeight,
    requestedPixels,
    maximumPixels: GEOMETRY_MAXIMUM_INPUT_PIXELS
  };
}

function finiteOr(value: number | undefined, fallback: number): number {
  return value === undefined || !Number.isFinite(value) ? fallback : value;
}

function clamp(value: number, minimum: number, maximum: number): number {
  return Math.max(minimum, Math.min(maximum, value));
}

function normalizeCropPair(first: number, second: number): number[] {
  const sum = first + second;
  const maximumSum = 1 - MINIMUM_CROP_SPAN;
  if (sum <= maximumSum) {
    return [first, second];
  }
  const ratio = maximumSum / sum;
  return [first * ratio, second * ratio];
}

/**
 * 所有来自滑块、项目文件或外部调用的参数都在这里收敛到有限安全范围。
 * 这一步只裁剪参数，不猜测镜头型号或自动生成校正系数。
 */
export function normalizeGeometryMathParameters(
  input?: GeometryMathParametersInput
): GeometryMathParameters {
  const lens = input === undefined || input.lens === undefined ? {} : input.lens;
  const chromatic = input === undefined || input.chromaticAberration === undefined ?
    {} : input.chromaticAberration;
  const vignette = input === undefined || input.vignette === undefined ? {} : input.vignette;
  const crop = input === undefined || input.crop === undefined ? {} : input.crop;

  const horizontal = normalizeCropPair(
    clamp(finiteOr(crop.left, 0), 0, 0.95),
    clamp(finiteOr(crop.right, 0), 0, 0.95)
  );
  const vertical = normalizeCropPair(
    clamp(finiteOr(crop.top, 0), 0, 0.95),
    clamp(finiteOr(crop.bottom, 0), 0, 0.95)
  );

  return {
    k1: clamp(finiteOr(lens.k1, 0), -2, 2),
    k2: clamp(finiteOr(lens.k2, 0), -2, 2),
    k3: clamp(finiteOr(lens.k3, 0), -1, 1),
    p1: clamp(finiteOr(lens.p1, 0), -0.5, 0.5),
    p2: clamp(finiteOr(lens.p2, 0), -0.5, 0.5),
    // 横向色差是亚像素级镜头误差。此前 ±10% 的安全边界会把轻微拖动放大成
    // 大面积彩色重影；±5‰ 已覆盖手动校正所需范围，并能安全收敛旧项目的异常值。
    redScale: clamp(finiteOr(chromatic.redScale, 1), 0.995, 1.005),
    blueScale: clamp(finiteOr(chromatic.blueScale, 1), 0.995, 1.005),
    // 1 表示画面最外缘最多提升到 2 倍亮度（约一档），避免暗角补偿造成边缘过曝。
    vignetteAmount: clamp(finiteOr(vignette.amount, 0), 0, 1),
    vignetteFalloff: clamp(finiteOr(vignette.falloff, 2), 0.25, 8),
    rotationDegrees: clamp(finiteOr(input === undefined ? undefined : input.rotationDegrees, 0), -180, 180),
    horizonDegrees: clamp(finiteOr(input === undefined ? undefined : input.horizonDegrees, 0), -45, 45),
    verticalPerspective: clamp(
      finiteOr(input === undefined ? undefined : input.verticalPerspective, 0), -0.75, 0.75
    ),
    horizontalPerspective: clamp(
      finiteOr(input === undefined ? undefined : input.horizontalPerspective, 0), -0.75, 0.75
    ),
    scale: clamp(finiteOr(input === undefined ? undefined : input.scale, 1), 0.25, 8),
    cropLeft: horizontal[0],
    cropTop: vertical[0],
    cropRight: horizontal[1],
    cropBottom: vertical[1]
  };
}

export function isGeometryMathIdentity(parameters: GeometryMathParameters): boolean {
  return parameters.k1 === 0 && parameters.k2 === 0 && parameters.k3 === 0 &&
    parameters.p1 === 0 && parameters.p2 === 0 && parameters.redScale === 1 &&
    parameters.blueScale === 1 && parameters.vignetteAmount === 0 &&
    parameters.rotationDegrees === 0 && parameters.horizonDegrees === 0 &&
    parameters.verticalPerspective === 0 && parameters.horizontalPerspective === 0 &&
    parameters.scale === 1 && parameters.cropLeft === 0 && parameters.cropTop === 0 &&
    parameters.cropRight === 0 && parameters.cropBottom === 0;
}

function assertSize(width: number, height: number, label: string, maximumPixels: number): void {
  if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0) {
    throw new GeometryMathError('INVALID_DIMENSIONS', `${label} dimensions must be positive integers`);
  }
  if (width > GEOMETRY_MAXIMUM_EDGE_LENGTH || height > GEOMETRY_MAXIMUM_EDGE_LENGTH) {
    throw new GeometryMathError(
      'EDGE_LIMIT_EXCEEDED', `${label} edge length exceeds the bounded dimension limit`
    );
  }
  const pixelCount = width * height;
  if (!Number.isSafeInteger(pixelCount) || pixelCount > maximumPixels) {
    throw new GeometryMathError('PIXEL_LIMIT_EXCEEDED', `${label} exceeds the bounded pixel limit`);
  }
}

export function resolveGeometryOutputSize(
  inputWidth: number,
  inputHeight: number,
  parameters: GeometryMathParameters,
  requested?: GeometryMathSize
): GeometryMathSize {
  assertSize(inputWidth, inputHeight, 'Input', GEOMETRY_MAXIMUM_INPUT_PIXELS);
  const naturalWidth = Math.max(1, Math.round(inputWidth * (1 - parameters.cropLeft - parameters.cropRight)));
  const naturalHeight = Math.max(1, Math.round(inputHeight * (1 - parameters.cropTop - parameters.cropBottom)));
  const width = requested === undefined ? naturalWidth : requested.width;
  const height = requested === undefined ? naturalHeight : requested.height;
  assertSize(width, height, 'Output', GEOMETRY_MAXIMUM_OUTPUT_PIXELS);
  return { width, height };
}

function createCoordinate(): GeometrySourceCoordinate {
  return {
    greenX: -1,
    greenY: -1,
    redX: -1,
    redY: -1,
    blueX: -1,
    blueY: -1,
    vignetteGain: 1,
    valid: false
  };
}

function createMappingState(
  inputWidth: number,
  inputHeight: number,
  outputWidth: number,
  outputHeight: number,
  parameters: GeometryMathParameters
): GeometryMappingState {
  const centerX = (inputWidth - 1) * 0.5;
  const centerY = (inputHeight - 1) * 0.5;
  const shortRadius = Math.max(0.5, (Math.min(inputWidth, inputHeight) - 1) * 0.5);
  const angle = -(parameters.rotationDegrees + parameters.horizonDegrees) * DEGREE_TO_RADIAN;
  return {
    inputWidth,
    inputHeight,
    outputWidth,
    outputHeight,
    centerX,
    centerY,
    shortRadius,
    maximumRadius: Math.max(
      DENOMINATOR_EPSILON,
      Math.hypot(centerX / shortRadius, centerY / shortRadius)
    ),
    cropSpanX: 1 - parameters.cropLeft - parameters.cropRight,
    cropSpanY: 1 - parameters.cropTop - parameters.cropBottom,
    cosine: Math.cos(angle),
    sine: Math.sin(angle),
    parameters
  };
}

function markCoordinateInvalid(target: GeometrySourceCoordinate): void {
  target.greenX = -1;
  target.greenY = -1;
  target.redX = -1;
  target.redY = -1;
  target.blueX = -1;
  target.blueY = -1;
  target.vignetteGain = 1;
  target.valid = false;
}

function mapOutputPixelToSourceInto(
  outputX: number,
  outputY: number,
  state: GeometryMappingState,
  target: GeometrySourceCoordinate
): void {
  const parameters = state.parameters;
  const fractionX = state.outputWidth === 1 ? 0.5 : outputX / (state.outputWidth - 1);
  const fractionY = state.outputHeight === 1 ? 0.5 : outputY / (state.outputHeight - 1);
  const frameFractionX = parameters.cropLeft + fractionX * state.cropSpanX;
  const frameFractionY = parameters.cropTop + fractionY * state.cropSpanY;
  const outputNormalizedX = (frameFractionX * (state.inputWidth - 1) - state.centerX) / state.shortRadius;
  const outputNormalizedY = (frameFractionY * (state.inputHeight - 1) - state.centerY) / state.shortRadius;

  // o = q / (1 + hx*q.x + vy*q.y)，因此 q = o / (1 - hx*o.x - vy*o.y)。
  const perspectiveDenominator = 1 - parameters.horizontalPerspective * outputNormalizedX -
    parameters.verticalPerspective * outputNormalizedY;
  if (!Number.isFinite(perspectiveDenominator) || Math.abs(perspectiveDenominator) < DENOMINATOR_EPSILON) {
    markCoordinateInvalid(target);
    return;
  }
  const perspectiveX = outputNormalizedX / perspectiveDenominator;
  const perspectiveY = outputNormalizedY / perspectiveDenominator;
  const undistortedX = (state.cosine * perspectiveX - state.sine * perspectiveY) / parameters.scale;
  const undistortedY = (state.sine * perspectiveX + state.cosine * perspectiveY) / parameters.scale;

  const radius2 = undistortedX * undistortedX + undistortedY * undistortedY;
  const radius4 = radius2 * radius2;
  const radius6 = radius4 * radius2;
  const radial = 1 + parameters.k1 * radius2 + parameters.k2 * radius4 + parameters.k3 * radius6;
  const tangentialX = 2 * parameters.p1 * undistortedX * undistortedY +
    parameters.p2 * (radius2 + 2 * undistortedX * undistortedX);
  const tangentialY = parameters.p1 * (radius2 + 2 * undistortedY * undistortedY) +
    2 * parameters.p2 * undistortedX * undistortedY;
  const distortedX = undistortedX * radial + tangentialX;
  const distortedY = undistortedY * radial + tangentialY;
  if (!Number.isFinite(distortedX) || !Number.isFinite(distortedY)) {
    markCoordinateInvalid(target);
    return;
  }

  const vignetteRadius = clamp(Math.hypot(undistortedX, undistortedY) / state.maximumRadius, 0, 1);
  target.greenX = state.centerX + distortedX * state.shortRadius;
  target.greenY = state.centerY + distortedY * state.shortRadius;
  target.redX = state.centerX + distortedX * parameters.redScale * state.shortRadius;
  target.redY = state.centerY + distortedY * parameters.redScale * state.shortRadius;
  target.blueX = state.centerX + distortedX * parameters.blueScale * state.shortRadius;
  target.blueY = state.centerY + distortedY * parameters.blueScale * state.shortRadius;
  target.vignetteGain = clamp(
    1 + parameters.vignetteAmount * Math.pow(vignetteRadius, parameters.vignetteFalloff),
    1,
    4
  );
  target.valid = true;
}

/**
 * 把输出像素一次性逆向映射到源图。几何部分先逆透视、逆旋转和逆缩放，再用
 * Brown-Conrady 正向畸变公式找到源图采样点，因此不会发生多次插值造成的累计损失。
 */
export function mapOutputPixelToSource(
  outputX: number,
  outputY: number,
  inputWidth: number,
  inputHeight: number,
  outputWidth: number,
  outputHeight: number,
  parameters: GeometryMathParameters
): GeometrySourceCoordinate {
  assertSize(inputWidth, inputHeight, 'Input', GEOMETRY_MAXIMUM_INPUT_PIXELS);
  assertSize(outputWidth, outputHeight, 'Output', GEOMETRY_MAXIMUM_OUTPUT_PIXELS);
  if (!Number.isFinite(outputX) || !Number.isFinite(outputY) || outputX < 0 || outputY < 0 ||
    outputX > outputWidth - 1 || outputY > outputHeight - 1) {
    throw new GeometryMathError(
      'COORDINATE_OUT_OF_RANGE', 'Output pixel coordinate is outside the output dimensions'
    );
  }
  const coordinate = createCoordinate();
  const state = createMappingState(inputWidth, inputHeight, outputWidth, outputHeight, parameters);
  mapOutputPixelToSourceInto(outputX, outputY, state, coordinate);
  return coordinate;
}

function sampleCoverageTransparent(
  coverage: Uint8Array,
  width: number,
  height: number,
  x: number,
  y: number
): number {
  const left = Math.floor(x);
  const top = Math.floor(y);
  const right = left + 1;
  const bottom = top + 1;
  const xMix = x - left;
  const yMix = y - top;
  let result = 0;
  for (let index = 0; index < 4; index += 1) {
    const sampleX = index === 1 || index === 3 ? right : left;
    const sampleY = index >= 2 ? bottom : top;
    if (sampleX < 0 || sampleY < 0 || sampleX >= width || sampleY >= height) continue;
    const weightX = sampleX === right ? xMix : 1 - xMix;
    const weightY = sampleY === bottom ? yMix : 1 - yMix;
    result += coverage[sampleY * width + sampleX] * weightX * weightY;
  }
  return result;
}

/**
 * 把存储在原图归一化坐标中的蒙版映射到几何输出坐标。裁切、旋转、透视和镜头畸变
 * 必须与像素共用同一个逆向映射，否则预览与导出会在裁切后发生整体偏移。
 */
export function transformMaskCoverage(
  coverage: Uint8Array,
  maskWidth: number,
  maskHeight: number,
  inputWidth: number,
  inputHeight: number,
  input?: GeometryMathParametersInput,
  requestedOutputSize?: GeometryMathSize
): GeometryMaskResult {
  assertSize(inputWidth, inputHeight, 'Input', GEOMETRY_MAXIMUM_INPUT_PIXELS);
  if (!Number.isInteger(maskWidth) || !Number.isInteger(maskHeight) || maskWidth <= 0 || maskHeight <= 0 ||
    coverage.byteLength !== maskWidth * maskHeight) {
    throw new GeometryMathError('BUFFER_SIZE_MISMATCH', 'Mask buffer byte length does not match its dimensions');
  }
  const parameters = normalizeGeometryMathParameters(input);
  const outputSize = resolveGeometryOutputSize(inputWidth, inputHeight, parameters, requestedOutputSize);
  const workingBytes = coverage.byteLength + outputSize.width * outputSize.height;
  if (!Number.isSafeInteger(workingBytes) || workingBytes > GEOMETRY_MAXIMUM_WORKING_BYTES) {
    throw new GeometryMathError(
      'WORKING_MEMORY_LIMIT_EXCEEDED', 'Geometry mask transform exceeds the bounded working-memory limit'
    );
  }
  const output = new Uint8Array(outputSize.width * outputSize.height);
  const mappingState = createMappingState(inputWidth, inputHeight, outputSize.width, outputSize.height, parameters);
  const coordinate = createCoordinate();
  for (let y = 0; y < outputSize.height; y += 1) {
    for (let x = 0; x < outputSize.width; x += 1) {
      mapOutputPixelToSourceInto(x, y, mappingState, coordinate);
      if (!coordinate.valid) continue;
      const maskX = inputWidth <= 1 ? (maskWidth - 1) * 0.5 :
        coordinate.greenX / (inputWidth - 1) * (maskWidth - 1);
      const maskY = inputHeight <= 1 ? (maskHeight - 1) * 0.5 :
        coordinate.greenY / (inputHeight - 1) * (maskHeight - 1);
      output[y * outputSize.width + x] = byteValue(
        sampleCoverageTransparent(coverage, maskWidth, maskHeight, maskX, maskY)
      );
    }
  }
  return { coverage: output, width: outputSize.width, height: outputSize.height, parameters };
}

function sampleChannelPremultipliedInto(
  pixels: Uint8Array,
  width: number,
  height: number,
  x: number,
  y: number,
  channel: number,
  target: ChannelSample
): void {
  if (!Number.isFinite(x) || !Number.isFinite(y) || x < -1 || y < -1 || x > width || y > height) {
    target.value = 0;
    target.alpha = 0;
    return;
  }
  const x0 = Math.floor(x);
  const y0 = Math.floor(y);
  const x1 = x0 + 1;
  const y1 = y0 + 1;
  const fractionX = x - x0;
  const fractionY = y - y0;
  let weightedAlpha = 0;
  let weightedPremultipliedValue = 0;
  for (let index = 0; index < 4; index += 1) {
    const right = index === 1 || index === 3;
    const bottom = index >= 2;
    const pixelX = right ? x1 : x0;
    const pixelY = bottom ? y1 : y0;
    const weightX = right ? fractionX : 1 - fractionX;
    const weightY = bottom ? fractionY : 1 - fractionY;
    const weight = weightX * weightY;
    if (weight <= 0 || pixelX < 0 || pixelY < 0 || pixelX >= width || pixelY >= height) {
      continue;
    }
    const offset = (pixelY * width + pixelX) * 4;
    const alpha = pixels[offset + 3] / 255;
    const alphaWeight = weight * alpha;
    weightedAlpha += alphaWeight;
    weightedPremultipliedValue += pixels[offset + channel] * alphaWeight;
  }
  target.value = weightedAlpha <= DENOMINATOR_EPSILON ? 0 : weightedPremultipliedValue / weightedAlpha;
  target.alpha = clamp(weightedAlpha, 0, 1) * 255;
}

/**
 * 无横向色差时 RGB 三个通道的采样坐标完全相同。一次读取四个邻域像素并同时
 * 累加 RGBA，避免为每个输出像素重复执行三次边界判断和十二次源像素定位。
 */
function sampleRgbaPremultipliedInto(
  pixels: Uint8Array,
  width: number,
  height: number,
  x: number,
  y: number,
  target: RgbaSample
): void {
  if (!Number.isFinite(x) || !Number.isFinite(y) || x < -1 || y < -1 || x > width || y > height) {
    target.red = 0;
    target.green = 0;
    target.blue = 0;
    target.alpha = 0;
    return;
  }
  const x0 = Math.floor(x);
  const y0 = Math.floor(y);
  const x1 = x0 + 1;
  const y1 = y0 + 1;
  const fractionX = x - x0;
  const fractionY = y - y0;
  let weightedAlpha = 0;
  let weightedRed = 0;
  let weightedGreen = 0;
  let weightedBlue = 0;
  for (let index = 0; index < 4; index += 1) {
    const right = index === 1 || index === 3;
    const bottom = index >= 2;
    const pixelX = right ? x1 : x0;
    const pixelY = bottom ? y1 : y0;
    const weightX = right ? fractionX : 1 - fractionX;
    const weightY = bottom ? fractionY : 1 - fractionY;
    const weight = weightX * weightY;
    if (weight <= 0 || pixelX < 0 || pixelY < 0 || pixelX >= width || pixelY >= height) continue;
    const offset = (pixelY * width + pixelX) * 4;
    const alphaWeight = weight * pixels[offset + 3] / 255;
    weightedAlpha += alphaWeight;
    weightedRed += pixels[offset] * alphaWeight;
    weightedGreen += pixels[offset + 1] * alphaWeight;
    weightedBlue += pixels[offset + 2] * alphaWeight;
  }
  if (weightedAlpha <= DENOMINATOR_EPSILON) {
    target.red = 0;
    target.green = 0;
    target.blue = 0;
    target.alpha = 0;
    return;
  }
  target.red = weightedRed / weightedAlpha;
  target.green = weightedGreen / weightedAlpha;
  target.blue = weightedBlue / weightedAlpha;
  target.alpha = clamp(weightedAlpha, 0, 1) * 255;
}

function byteValue(value: number): number {
  return Math.max(0, Math.min(255, Math.round(value)));
}

/** 平台无关的 RGBA_8888 几何变换；输出边缘使用透明像素而不是拉伸或复制边缘。 */
export function transformRgba8888(
  pixels: Uint8Array,
  width: number,
  height: number,
  input?: GeometryMathParametersInput,
  requestedOutputSize?: GeometryMathSize
): GeometryMathResult {
  assertSize(width, height, 'Input', GEOMETRY_MAXIMUM_INPUT_PIXELS);
  const expectedBytes = width * height * 4;
  if (pixels.byteLength !== expectedBytes) {
    throw new GeometryMathError(
      'BUFFER_SIZE_MISMATCH', 'RGBA buffer byte length does not match input dimensions'
    );
  }
  const parameters = normalizeGeometryMathParameters(input);
  const outputSize = resolveGeometryOutputSize(width, height, parameters, requestedOutputSize);
  const workingBytes = expectedBytes + outputSize.width * outputSize.height * 4;
  if (!Number.isSafeInteger(workingBytes) || workingBytes > GEOMETRY_MAXIMUM_WORKING_BYTES) {
    throw new GeometryMathError(
      'WORKING_MEMORY_LIMIT_EXCEEDED', 'Geometry transform exceeds the bounded working-memory limit'
    );
  }

  if (isGeometryMathIdentity(parameters) && outputSize.width === width && outputSize.height === height) {
    return {
      pixels: new Uint8Array(pixels),
      width,
      height,
      parameters,
      fullyTransparentPixelCount: countAlpha(pixels, 0),
      partiallyTransparentPixelCount: countPartialAlpha(pixels)
    };
  }

  const output = new Uint8Array(outputSize.width * outputSize.height * 4);
  const mappingState = createMappingState(width, height, outputSize.width, outputSize.height, parameters);
  const coordinate = createCoordinate();
  const red: ChannelSample = { value: 0, alpha: 0 };
  const green: ChannelSample = { value: 0, alpha: 0 };
  const blue: ChannelSample = { value: 0, alpha: 0 };
  const rgba: RgbaSample = { red: 0, green: 0, blue: 0, alpha: 0 };
  const hasChromaticOffset = parameters.redScale !== 1 || parameters.blueScale !== 1;
  let fullyTransparentPixelCount = 0;
  let partiallyTransparentPixelCount = 0;
  for (let y = 0; y < outputSize.height; y += 1) {
    for (let x = 0; x < outputSize.width; x += 1) {
      mapOutputPixelToSourceInto(x, y, mappingState, coordinate);
      const outputOffset = (y * outputSize.width + x) * 4;
      if (!coordinate.valid) {
        fullyTransparentPixelCount += 1;
        continue;
      }
      let alpha = 0;
      if (!hasChromaticOffset) {
        sampleRgbaPremultipliedInto(
          pixels, width, height, coordinate.greenX, coordinate.greenY, rgba
        );
        alpha = byteValue(rgba.alpha);
        output[outputOffset] = byteValue(rgba.red * coordinate.vignetteGain);
        output[outputOffset + 1] = byteValue(rgba.green * coordinate.vignetteGain);
        output[outputOffset + 2] = byteValue(rgba.blue * coordinate.vignetteGain);
      } else {
        sampleChannelPremultipliedInto(pixels, width, height, coordinate.redX, coordinate.redY, 0, red);
        sampleChannelPremultipliedInto(pixels, width, height, coordinate.greenX, coordinate.greenY, 1, green);
        sampleChannelPremultipliedInto(pixels, width, height, coordinate.blueX, coordinate.blueY, 2, blue);
        // 色差校正的任一通道越界时都降低 Alpha，避免画面边缘生成不真实的单色条纹。
        alpha = byteValue(Math.min(red.alpha, green.alpha, blue.alpha));
        output[outputOffset] = byteValue(red.value * coordinate.vignetteGain);
        output[outputOffset + 1] = byteValue(green.value * coordinate.vignetteGain);
        output[outputOffset + 2] = byteValue(blue.value * coordinate.vignetteGain);
      }
      output[outputOffset + 3] = alpha;
      if (alpha === 0) {
        fullyTransparentPixelCount += 1;
      } else if (alpha < 255) {
        partiallyTransparentPixelCount += 1;
      }
    }
  }
  return {
    pixels: output,
    width: outputSize.width,
    height: outputSize.height,
    parameters,
    fullyTransparentPixelCount,
    partiallyTransparentPixelCount
  };
}

function countAlpha(pixels: Uint8Array, expected: number): number {
  let count = 0;
  for (let offset = 3; offset < pixels.length; offset += 4) {
    if (pixels[offset] === expected) {
      count += 1;
    }
  }
  return count;
}

function countPartialAlpha(pixels: Uint8Array): number {
  let count = 0;
  for (let offset = 3; offset < pixels.length; offset += 4) {
    if (pixels[offset] > 0 && pixels[offset] < 255) {
      count += 1;
    }
  }
  return count;
}
