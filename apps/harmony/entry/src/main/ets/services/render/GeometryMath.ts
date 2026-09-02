import { floatToHalf, halfToFloat } from './WorkingColorSpaceMath.ts';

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

export interface GeometryF16MathResult {
  pixels: Uint16Array;
  width: number;
  height: number;
  parameters: GeometryMathParameters;
  fullyTransparentPixelCount: number;
  partiallyTransparentPixelCount: number;
}

export interface GeometryTileRect {
  x: number;
  y: number;
  width: number;
  height: number;
}

export interface GeometryTilePlan {
  version: string;
  inputWidth: number;
  inputHeight: number;
  outputWidth: number;
  outputHeight: number;
  output: GeometryTileRect;
  source: GeometryTileRect;
  parameters: GeometryMathParameters;
  validMappedPixelCount: number;
}

export interface GeometryMaskTilePlan {
  geometry: GeometryTilePlan;
  maskWidth: number;
  maskHeight: number;
  source: GeometryTileRect;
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
/** 分块路径不分配整帧输入/输出，可保持产品 50MP 导出上限。 */
export const GEOMETRY_MAXIMUM_TILED_PIXELS = 50_000_000;
export const GEOMETRY_MAXIMUM_WORKING_BYTES = 512 * 1024 * 1024;
export const GEOMETRY_MAXIMUM_EDGE_LENGTH = 32_768;
export const GEOMETRY_TILE_MAPPING_VERSION = 'GEOMETRY_EXACT_INVERSE_BOUNDS_V1';

export type GeometryMathErrorCode =
  'INVALID_DIMENSIONS' |
  'EDGE_LIMIT_EXCEEDED' |
  'PIXEL_LIMIT_EXCEEDED' |
  'COORDINATE_OUT_OF_RANGE' |
  'BUFFER_SIZE_MISMATCH' |
  'PIXEL_VALUE_OUT_OF_RANGE' |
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
export function resolveGeometryTiledOutputSize(inputWidth: number, inputHeight: number, parameters: GeometryMathParameters): GeometryMathSize {
  assertSize(inputWidth, inputHeight, 'Tiled input', GEOMETRY_MAXIMUM_TILED_PIXELS);
  const width = Math.max(1, Math.round(inputWidth * (1 - parameters.cropLeft - parameters.cropRight)));
  const height = Math.max(1, Math.round(inputHeight * (1 - parameters.cropTop - parameters.cropBottom)));
  assertSize(width, height, 'Tiled output', GEOMETRY_MAXIMUM_TILED_PIXELS);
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

/**
 * 对 output tile 的每个像素执行与真实渲染相同的逆映射，得到包含 RGB 色差坐标和
 * 双线性相邻样本的精确源包围盒。仅看四角无法覆盖 Brown-Conrady 曲边与透视奇点。
 */
export function planGeometryOutputTile(
  inputWidth: number,
  inputHeight: number,
  outputWidth: number,
  outputHeight: number,
  output: GeometryTileRect,
  input?: GeometryMathParametersInput
): GeometryTilePlan {
  assertSize(inputWidth, inputHeight, 'Tiled input', GEOMETRY_MAXIMUM_TILED_PIXELS);
  assertSize(outputWidth, outputHeight, 'Tiled output', GEOMETRY_MAXIMUM_TILED_PIXELS);
  assertTileRect(output, outputWidth, outputHeight, false);
  const parameters = normalizeGeometryMathParameters(input);
  const state = createMappingState(inputWidth, inputHeight, outputWidth, outputHeight, parameters);
  const coordinate = createCoordinate();
  const bounds: number[] = [Number.POSITIVE_INFINITY, Number.POSITIVE_INFINITY,
    Number.NEGATIVE_INFINITY, Number.NEGATIVE_INFINITY];
  let validMappedPixelCount = 0;
  for (let localY = 0; localY < output.height; localY += 1) {
    const outputY = output.y + localY;
    for (let localX = 0; localX < output.width; localX += 1) {
      const outputX = output.x + localX;
      mapOutputPixelToSourceInto(outputX, outputY, state, coordinate);
      if (!coordinate.valid) continue;
      validMappedPixelCount += 1;
      includeCoordinateBounds(bounds, coordinate.redX, coordinate.redY);
      includeCoordinateBounds(bounds, coordinate.greenX, coordinate.greenY);
      includeCoordinateBounds(bounds, coordinate.blueX, coordinate.blueY);
    }
  }
  return {
    version: GEOMETRY_TILE_MAPPING_VERSION,
    inputWidth,
    inputHeight,
    outputWidth,
    outputHeight,
    output: copyTileRect(output),
    source: bilinearSourceRect(bounds, inputWidth, inputHeight),
    parameters,
    validMappedPixelCount
  };
}

/** 蒙版继续使用同一逆映射的 green 坐标，只把源图坐标等比换算到蒙版栅格。 */
export function planGeometryMaskTileSource(geometry: GeometryTilePlan,
  maskWidth: number, maskHeight: number): GeometryMaskTilePlan {
  assertGeometryTilePlan(geometry);
  if (!Number.isInteger(maskWidth) || !Number.isInteger(maskHeight) || maskWidth <= 0 || maskHeight <= 0) {
    throw new GeometryMathError('INVALID_DIMENSIONS', 'Mask dimensions must be positive integers');
  }
  const state = createMappingState(
    geometry.inputWidth, geometry.inputHeight, geometry.outputWidth, geometry.outputHeight,
    geometry.parameters
  );
  const coordinate = createCoordinate();
  const bounds: number[] = [Number.POSITIVE_INFINITY, Number.POSITIVE_INFINITY,
    Number.NEGATIVE_INFINITY, Number.NEGATIVE_INFINITY];
  for (let localY = 0; localY < geometry.output.height; localY += 1) {
    for (let localX = 0; localX < geometry.output.width; localX += 1) {
      mapOutputPixelToSourceInto(
        geometry.output.x + localX, geometry.output.y + localY, state, coordinate
      );
      if (!coordinate.valid) continue;
      const maskX = geometry.inputWidth <= 1 ? (maskWidth - 1) * 0.5 :
        coordinate.greenX / (geometry.inputWidth - 1) * (maskWidth - 1);
      const maskY = geometry.inputHeight <= 1 ? (maskHeight - 1) * 0.5 :
        coordinate.greenY / (geometry.inputHeight - 1) * (maskHeight - 1);
      includeCoordinateBounds(bounds, maskX, maskY);
    }
  }
  return {
    geometry,
    maskWidth,
    maskHeight,
    source: bilinearSourceRect(bounds, maskWidth, maskHeight)
  };
}

function includeCoordinateBounds(bounds: number[], x: number, y: number): void {
  if (!Number.isFinite(x) || !Number.isFinite(y)) return;
  bounds[0] = Math.min(bounds[0], x);
  bounds[1] = Math.min(bounds[1], y);
  bounds[2] = Math.max(bounds[2], x);
  bounds[3] = Math.max(bounds[3], y);
}

function bilinearSourceRect(bounds: number[], width: number, height: number): GeometryTileRect {
  if (!Number.isFinite(bounds[0])) return { x: 0, y: 0, width: 0, height: 0 };
  const left = clamp(Math.floor(bounds[0]), 0, width);
  const top = clamp(Math.floor(bounds[1]), 0, height);
  const right = clamp(Math.floor(bounds[2]) + 2, 0, width);
  const bottom = clamp(Math.floor(bounds[3]) + 2, 0, height);
  return {
    x: left,
    y: top,
    width: Math.max(0, right - left),
    height: Math.max(0, bottom - top)
  };
}

function copyTileRect(rect: GeometryTileRect): GeometryTileRect {
  return { x: rect.x, y: rect.y, width: rect.width, height: rect.height };
}

function assertTileRect(rect: GeometryTileRect, width: number, height: number,
  allowEmpty: boolean): void {
  const minimum = allowEmpty ? 0 : 1;
  if (!Number.isInteger(rect.x) || !Number.isInteger(rect.y) ||
    !Number.isInteger(rect.width) || !Number.isInteger(rect.height) ||
    rect.x < 0 || rect.y < 0 || rect.width < minimum || rect.height < minimum ||
    rect.x + rect.width > width || rect.y + rect.height > height) {
    throw new GeometryMathError('COORDINATE_OUT_OF_RANGE', 'Geometry tile rectangle is outside its raster');
  }
}

function assertGeometryTilePlan(plan: GeometryTilePlan): void {
  if (plan.version !== GEOMETRY_TILE_MAPPING_VERSION) {
    throw new GeometryMathError('COORDINATE_OUT_OF_RANGE', 'Geometry tile mapping version is unsupported');
  }
  assertSize(plan.inputWidth, plan.inputHeight, 'Tiled input', GEOMETRY_MAXIMUM_TILED_PIXELS);
  assertSize(plan.outputWidth, plan.outputHeight, 'Tiled output', GEOMETRY_MAXIMUM_TILED_PIXELS);
  assertTileRect(plan.output, plan.outputWidth, plan.outputHeight, false);
  assertTileRect(plan.source, plan.inputWidth, plan.inputHeight, true);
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

/**
 * 使用 plan.source 的局部 RGBA 缓冲渲染 output core；坐标仍由整帧逆映射产生。
 * 调用方不能自行重算 bbox，否则像素与蒙版可能使用不同几何语义。
 */
export function transformRgba8888Tile(sourcePixels: Uint8Array,
  plan: GeometryTilePlan): GeometryMathResult {
  assertGeometryTilePlan(plan);
  if (sourcePixels.byteLength !== plan.source.width * plan.source.height * 4) {
    throw new GeometryMathError('BUFFER_SIZE_MISMATCH', 'Geometry tile RGBA source length is invalid');
  }
  const output = new Uint8Array(plan.output.width * plan.output.height * 4);
  const state = createMappingState(
    plan.inputWidth, plan.inputHeight, plan.outputWidth, plan.outputHeight, plan.parameters
  );
  const coordinate = createCoordinate();
  const red: ChannelSample = { value: 0, alpha: 0 };
  const green: ChannelSample = { value: 0, alpha: 0 };
  const blue: ChannelSample = { value: 0, alpha: 0 };
  const rgba: RgbaSample = { red: 0, green: 0, blue: 0, alpha: 0 };
  const hasChromaticOffset = plan.parameters.redScale !== 1 || plan.parameters.blueScale !== 1;
  let fullyTransparentPixelCount = 0;
  let partiallyTransparentPixelCount = 0;
  for (let localY = 0; localY < plan.output.height; localY += 1) {
    for (let localX = 0; localX < plan.output.width; localX += 1) {
      mapOutputPixelToSourceInto(
        plan.output.x + localX, plan.output.y + localY, state, coordinate
      );
      const outputOffset = (localY * plan.output.width + localX) * 4;
      if (!coordinate.valid) {
        fullyTransparentPixelCount += 1;
        continue;
      }
      let alpha = 0;
      if (!hasChromaticOffset) {
        sampleRgbaPremultipliedInto(
          sourcePixels, plan.source.width, plan.source.height,
          coordinate.greenX - plan.source.x, coordinate.greenY - plan.source.y, rgba
        );
        alpha = byteValue(rgba.alpha);
        output[outputOffset] = byteValue(rgba.red * coordinate.vignetteGain);
        output[outputOffset + 1] = byteValue(rgba.green * coordinate.vignetteGain);
        output[outputOffset + 2] = byteValue(rgba.blue * coordinate.vignetteGain);
      } else {
        sampleChannelPremultipliedInto(sourcePixels, plan.source.width, plan.source.height,
          coordinate.redX - plan.source.x, coordinate.redY - plan.source.y, 0, red);
        sampleChannelPremultipliedInto(sourcePixels, plan.source.width, plan.source.height,
          coordinate.greenX - plan.source.x, coordinate.greenY - plan.source.y, 1, green);
        sampleChannelPremultipliedInto(sourcePixels, plan.source.width, plan.source.height,
          coordinate.blueX - plan.source.x, coordinate.blueY - plan.source.y, 2, blue);
        alpha = byteValue(Math.min(red.alpha, green.alpha, blue.alpha));
        output[outputOffset] = byteValue(red.value * coordinate.vignetteGain);
        output[outputOffset + 1] = byteValue(green.value * coordinate.vignetteGain);
        output[outputOffset + 2] = byteValue(blue.value * coordinate.vignetteGain);
      }
      output[outputOffset + 3] = alpha;
      if (alpha === 0) fullyTransparentPixelCount += 1;
      else if (alpha < 255) partiallyTransparentPixelCount += 1;
    }
  }
  return {
    pixels: output,
    width: plan.output.width,
    height: plan.output.height,
    parameters: plan.parameters,
    fullyTransparentPixelCount,
    partiallyTransparentPixelCount
  };
}

function f16Component(pixels: Uint16Array, offset: number): number {
  const stored = pixels[offset];
  if ((stored & 0x7c00) === 0x7c00) {
    throw new GeometryMathError('PIXEL_VALUE_OUT_OF_RANGE', 'Geometry F16 source contains Inf or NaN');
  }
  const value = halfToFloat(stored);
  if (!Number.isFinite(value)) {
    throw new GeometryMathError('PIXEL_VALUE_OUT_OF_RANGE', 'Geometry F16 source contains a non-finite value');
  }
  return value;
}

function f16Alpha(pixels: Uint16Array, offset: number): number {
  const value = f16Component(pixels, offset + 3);
  if (value < 0 || value > 1) {
    throw new GeometryMathError('PIXEL_VALUE_OUT_OF_RANGE', 'Geometry F16 alpha must be within 0...1');
  }
  return value;
}

function halfFinite(value: number): number {
  if (!Number.isFinite(value) || Math.abs(value) > 65504) {
    throw new GeometryMathError('PIXEL_VALUE_OUT_OF_RANGE', 'Geometry F16 result is not representable');
  }
  return floatToHalf(value);
}

function sampleF16ChannelPremultipliedInto(pixels: Uint16Array, width: number, height: number,
  x: number, y: number, channel: number, target: ChannelSample): void {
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
  let weightedValue = 0;
  for (let index = 0; index < 4; index += 1) {
    const right = index === 1 || index === 3;
    const bottom = index >= 2;
    const pixelX = right ? x1 : x0;
    const pixelY = bottom ? y1 : y0;
    const weight = (right ? fractionX : 1 - fractionX) * (bottom ? fractionY : 1 - fractionY);
    if (weight <= 0 || pixelX < 0 || pixelY < 0 || pixelX >= width || pixelY >= height) continue;
    const offset = (pixelY * width + pixelX) * 4;
    const alpha = f16Alpha(pixels, offset);
    const alphaWeight = weight * alpha;
    weightedAlpha += alphaWeight;
    weightedValue += f16Component(pixels, offset + channel) * alphaWeight;
  }
  target.value = weightedAlpha <= DENOMINATOR_EPSILON ? 0 : weightedValue / weightedAlpha;
  target.alpha = clamp(weightedAlpha, 0, 1);
}

function sampleF16RgbaPremultipliedInto(pixels: Uint16Array, width: number, height: number,
  x: number, y: number, target: RgbaSample): void {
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
    const weight = (right ? fractionX : 1 - fractionX) * (bottom ? fractionY : 1 - fractionY);
    if (weight <= 0 || pixelX < 0 || pixelY < 0 || pixelX >= width || pixelY >= height) continue;
    const offset = (pixelY * width + pixelX) * 4;
    const alphaWeight = weight * f16Alpha(pixels, offset);
    weightedAlpha += alphaWeight;
    weightedRed += f16Component(pixels, offset) * alphaWeight;
    weightedGreen += f16Component(pixels, offset + 1) * alphaWeight;
    weightedBlue += f16Component(pixels, offset + 2) * alphaWeight;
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
  target.alpha = clamp(weightedAlpha, 0, 1);
}

/**
 * 使用与 RGBA8/蒙版相同的整帧逆映射，把一个局部直通 Alpha F16 源块渲染成
 * output core。颜色保持 scene-linear 负分量与超白，透明邻域仍先预乘再插值。
 */
export function transformRgbaF16Tile(sourcePixels: Uint16Array,
  plan: GeometryTilePlan): GeometryF16MathResult {
  assertGeometryTilePlan(plan);
  if (sourcePixels.length !== plan.source.width * plan.source.height * 4) {
    throw new GeometryMathError('BUFFER_SIZE_MISMATCH', 'Geometry tile F16 source length is invalid');
  }
  const output = new Uint16Array(plan.output.width * plan.output.height * 4);
  const state = createMappingState(
    plan.inputWidth, plan.inputHeight, plan.outputWidth, plan.outputHeight, plan.parameters
  );
  const coordinate = createCoordinate();
  const red: ChannelSample = { value: 0, alpha: 0 };
  const green: ChannelSample = { value: 0, alpha: 0 };
  const blue: ChannelSample = { value: 0, alpha: 0 };
  const rgba: RgbaSample = { red: 0, green: 0, blue: 0, alpha: 0 };
  const chromatic = plan.parameters.redScale !== 1 || plan.parameters.blueScale !== 1;
  let fullyTransparentPixelCount = 0;
  let partiallyTransparentPixelCount = 0;
  for (let localY = 0; localY < plan.output.height; localY += 1) {
    for (let localX = 0; localX < plan.output.width; localX += 1) {
      mapOutputPixelToSourceInto(plan.output.x + localX, plan.output.y + localY, state, coordinate);
      const outputOffset = (localY * plan.output.width + localX) * 4;
      if (!coordinate.valid) {
        fullyTransparentPixelCount += 1;
        continue;
      }
      let alpha = 0;
      if (!chromatic) {
        sampleF16RgbaPremultipliedInto(sourcePixels, plan.source.width, plan.source.height,
          coordinate.greenX - plan.source.x, coordinate.greenY - plan.source.y, rgba);
        alpha = rgba.alpha;
        output[outputOffset] = halfFinite(rgba.red * coordinate.vignetteGain);
        output[outputOffset + 1] = halfFinite(rgba.green * coordinate.vignetteGain);
        output[outputOffset + 2] = halfFinite(rgba.blue * coordinate.vignetteGain);
      } else {
        sampleF16ChannelPremultipliedInto(sourcePixels, plan.source.width, plan.source.height,
          coordinate.redX - plan.source.x, coordinate.redY - plan.source.y, 0, red);
        sampleF16ChannelPremultipliedInto(sourcePixels, plan.source.width, plan.source.height,
          coordinate.greenX - plan.source.x, coordinate.greenY - plan.source.y, 1, green);
        sampleF16ChannelPremultipliedInto(sourcePixels, plan.source.width, plan.source.height,
          coordinate.blueX - plan.source.x, coordinate.blueY - plan.source.y, 2, blue);
        alpha = Math.min(red.alpha, green.alpha, blue.alpha);
        output[outputOffset] = halfFinite(red.value * coordinate.vignetteGain);
        output[outputOffset + 1] = halfFinite(green.value * coordinate.vignetteGain);
        output[outputOffset + 2] = halfFinite(blue.value * coordinate.vignetteGain);
      }
      output[outputOffset + 3] = halfFinite(alpha);
      if (alpha <= 0) fullyTransparentPixelCount += 1;
      else if (alpha < 1) partiallyTransparentPixelCount += 1;
    }
  }
  return {
    pixels: output,
    width: plan.output.width,
    height: plan.output.height,
    parameters: plan.parameters,
    fullyTransparentPixelCount,
    partiallyTransparentPixelCount
  };
}

/** 仅供整帧等价性证据使用；生产路径必须按 output tile 调用上方函数。 */
export function transformRgbaF16(pixels: Uint16Array, width: number, height: number,
  input?: GeometryMathParametersInput, requestedOutputSize?: GeometryMathSize): GeometryF16MathResult {
  assertSize(width, height, 'Input', GEOMETRY_MAXIMUM_INPUT_PIXELS);
  if (pixels.length !== width * height * 4) {
    throw new GeometryMathError('BUFFER_SIZE_MISMATCH', 'F16 buffer length does not match input dimensions');
  }
  const parameters = normalizeGeometryMathParameters(input);
  const outputSize = resolveGeometryOutputSize(width, height, parameters, requestedOutputSize);
  const plan = planGeometryOutputTile(width, height, outputSize.width, outputSize.height,
    { x: 0, y: 0, width: outputSize.width, height: outputSize.height }, input);
  const source = new Uint16Array(plan.source.width * plan.source.height * 4);
  for (let y = 0; y < plan.source.height; y += 1) {
    const start = ((plan.source.y + y) * width + plan.source.x) * 4;
    source.set(pixels.subarray(start, start + plan.source.width * 4), y * plan.source.width * 4);
  }
  return transformRgbaF16Tile(source, plan);
}

/** 使用与 RGBA tile 完全相同的整帧逆映射，只把 green 坐标换算到蒙版源块。 */
export function transformMaskCoverageTile(sourceCoverage: Uint8Array,
  plan: GeometryMaskTilePlan): GeometryMaskResult {
  assertGeometryTilePlan(plan.geometry);
  assertTileRect(plan.source, plan.maskWidth, plan.maskHeight, true);
  if (sourceCoverage.byteLength !== plan.source.width * plan.source.height) {
    throw new GeometryMathError('BUFFER_SIZE_MISMATCH', 'Geometry tile mask source length is invalid');
  }
  const geometry = plan.geometry;
  const output = new Uint8Array(geometry.output.width * geometry.output.height);
  const state = createMappingState(
    geometry.inputWidth, geometry.inputHeight, geometry.outputWidth, geometry.outputHeight,
    geometry.parameters
  );
  const coordinate = createCoordinate();
  for (let localY = 0; localY < geometry.output.height; localY += 1) {
    for (let localX = 0; localX < geometry.output.width; localX += 1) {
      mapOutputPixelToSourceInto(
        geometry.output.x + localX, geometry.output.y + localY, state, coordinate
      );
      if (!coordinate.valid) continue;
      const maskX = geometry.inputWidth <= 1 ? (plan.maskWidth - 1) * 0.5 :
        coordinate.greenX / (geometry.inputWidth - 1) * (plan.maskWidth - 1);
      const maskY = geometry.inputHeight <= 1 ? (plan.maskHeight - 1) * 0.5 :
        coordinate.greenY / (geometry.inputHeight - 1) * (plan.maskHeight - 1);
      output[localY * geometry.output.width + localX] = byteValue(sampleCoverageTransparent(
        sourceCoverage, plan.source.width, plan.source.height,
        maskX - plan.source.x, maskY - plan.source.y
      ));
    }
  }
  return {
    coverage: output,
    width: geometry.output.width,
    height: geometry.output.height,
    parameters: geometry.parameters
  };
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
