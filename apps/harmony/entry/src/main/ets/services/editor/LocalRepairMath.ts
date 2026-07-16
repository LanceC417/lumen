export type LocalRepairMode = 'clone' | 'heal';
export type LocalRepairCheckpoint = (completed: number, total: number) => void;

export interface LocalRepairPointInput {
  x: number;
  y: number;
  pressure?: number;
}

export interface LocalRepairPoint {
  x: number;
  y: number;
  pressure: number;
}

export interface LocalRepairStrokeInput {
  mode: LocalRepairMode;
  points: LocalRepairPointInput[];
  radius: number;
  hardness: number;
  opacity: number;
  sourceOffsetX: number;
  sourceOffsetY: number;
}

export interface LocalRepairStroke {
  mode: LocalRepairMode;
  points: LocalRepairPoint[];
  radius: number;
  hardness: number;
  opacity: number;
  sourceOffsetX: number;
  sourceOffsetY: number;
}

export interface LocalRepairBounds {
  left: number;
  top: number;
  right: number;
  bottom: number;
}

export interface LocalRepairRgbaResult {
  pixels: Uint8Array;
  width: number;
  height: number;
  stroke: LocalRepairStroke;
  affectedPixelCount: number;
  bounds?: LocalRepairBounds;
}

interface RepairStamp {
  x: number;
  y: number;
  radius: number;
  opacity: number;
}

interface CoverageResult {
  mask: Uint8Array;
  coveredPixelCount: number;
  bounds?: LocalRepairBounds;
}

export const LOCAL_REPAIR_MAXIMUM_PIXELS: number = 32_000_000;
export const LOCAL_REPAIR_MAXIMUM_EDGE: number = 32_768;
export const LOCAL_REPAIR_MAXIMUM_RADIUS: number = 512;
export const LOCAL_REPAIR_MAXIMUM_PATH_POINTS: number = 4096;
export const LOCAL_REPAIR_MAXIMUM_STAMPS: number = 8192;
export const LOCAL_REPAIR_MAXIMUM_STAMP_VISITS: number = 96_000_000;
export const LOCAL_REPAIR_MAXIMUM_WORKING_BYTES: number = 384 * 1024 * 1024;
export const LOCAL_REPAIR_MAXIMUM_HEAL_PIXELS: number = 4_000_000;

const ROWS_PER_CHECKPOINT: number = 8;
const STAMPS_PER_CHECKPOINT: number = 16;
const COVERAGE_VISITS_PER_CHECKPOINT: number = 262_144;
const RENDER_PIXELS_PER_CHECKPOINT: number = 4_096;
const RING_UNIT_X: number[] = [1, 0.70710678118, 0, -0.70710678118, -1, -0.70710678118, 0, 0.70710678118];
const RING_UNIT_Y: number[] = [0, 0.70710678118, 1, 0.70710678118, 0, -0.70710678118, -1, -0.70710678118];

function finite(value: number, label: string): number {
  if (!Number.isFinite(value)) {
    throw new RangeError(`${label} must be finite`);
  }
  return value;
}

function clamp(value: number, minimum: number, maximum: number): number {
  return Math.max(minimum, Math.min(maximum, value));
}

function clampChannel(value: number): number {
  return Math.max(0, Math.min(255, Math.round(value)));
}

function assertImage(pixels: Uint8Array, width: number, height: number): void {
  if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0) {
    throw new RangeError('Image dimensions must be positive integers');
  }
  if (width > LOCAL_REPAIR_MAXIMUM_EDGE || height > LOCAL_REPAIR_MAXIMUM_EDGE) {
    throw new RangeError('Image edge exceeds the local repair limit');
  }
  const pixelCount = width * height;
  if (!Number.isSafeInteger(pixelCount) || pixelCount > LOCAL_REPAIR_MAXIMUM_PIXELS) {
    throw new RangeError('Image exceeds the local repair pixel limit');
  }
  if (pixels.length !== pixelCount * 4) {
    throw new RangeError('RGBA byte length does not match image dimensions');
  }
  const workingBytes = pixels.length * 2 + pixelCount;
  if (workingBytes > LOCAL_REPAIR_MAXIMUM_WORKING_BYTES) {
    throw new RangeError('Local repair working set exceeds the memory budget');
  }
}

export function normalizeLocalRepairStroke(
  input: LocalRepairStrokeInput,
  width: number,
  height: number
): LocalRepairStroke {
  if (input.mode !== 'clone' && input.mode !== 'heal') {
    throw new RangeError('Repair mode must be clone or heal');
  }
  if (input.points.length < 1 || input.points.length > LOCAL_REPAIR_MAXIMUM_PATH_POINTS) {
    throw new RangeError('Repair path point count is outside the bounded range');
  }
  const radius = clamp(finite(input.radius, 'Brush radius'), 1, LOCAL_REPAIR_MAXIMUM_RADIUS);
  const coordinateLimit = Math.max(width, height) * 2 + radius;
  const points: LocalRepairPoint[] = [];
  for (let index = 0; index < input.points.length; index += 1) {
    const source = input.points[index];
    const x = finite(source.x, 'Path x');
    const y = finite(source.y, 'Path y');
    if (Math.abs(x) > coordinateLimit || Math.abs(y) > coordinateLimit) {
      throw new RangeError('Repair path coordinate is outside the bounded range');
    }
    points.push({
      x,
      y,
      pressure: clamp(source.pressure === undefined ? 1 : finite(source.pressure, 'Pressure'), 0.05, 1)
    });
  }
  return {
    mode: input.mode,
    points,
    radius,
    hardness: clamp(finite(input.hardness, 'Brush hardness'), 0, 1),
    opacity: clamp(finite(input.opacity, 'Brush opacity'), 0, 1),
    sourceOffsetX: clamp(finite(input.sourceOffsetX, 'Source offset x'), -65_536, 65_536),
    sourceOffsetY: clamp(finite(input.sourceOffsetY, 'Source offset y'), -65_536, 65_536)
  };
}

function createStamp(point: LocalRepairPoint, stroke: LocalRepairStroke): RepairStamp {
  return {
    x: point.x,
    y: point.y,
    radius: stroke.radius * (0.35 + point.pressure * 0.65),
    opacity: stroke.opacity * point.pressure
  };
}

function createStamps(stroke: LocalRepairStroke): RepairStamp[] {
  const stamps: RepairStamp[] = [];
  stamps.push(createStamp(stroke.points[0], stroke));
  const spacing = Math.max(0.75, stroke.radius * 0.22);
  for (let pointIndex = 1; pointIndex < stroke.points.length; pointIndex += 1) {
    const previous = stroke.points[pointIndex - 1];
    const current = stroke.points[pointIndex];
    const deltaX = current.x - previous.x;
    const deltaY = current.y - previous.y;
    const distance = Math.hypot(deltaX, deltaY);
    const steps = Math.max(1, Math.ceil(distance / spacing));
    for (let step = 1; step <= steps; step += 1) {
      if (stamps.length >= LOCAL_REPAIR_MAXIMUM_STAMPS) {
        throw new RangeError('Repair path produces too many brush stamps');
      }
      const mix = step / steps;
      stamps.push(createStamp({
        x: previous.x + deltaX * mix,
        y: previous.y + deltaY * mix,
        pressure: previous.pressure + (current.pressure - previous.pressure) * mix
      }, stroke));
    }
  }
  let estimatedVisits = 0;
  for (let index = 0; index < stamps.length; index += 1) {
    const diameter = Math.ceil(stamps[index].radius) * 2 + 1;
    estimatedVisits += diameter * diameter;
    if (estimatedVisits > LOCAL_REPAIR_MAXIMUM_STAMP_VISITS) {
      throw new RangeError('Repair path exceeds the bounded brush work limit');
    }
  }
  return stamps;
}

function brushFalloff(normalizedDistance: number, hardness: number): number {
  if (normalizedDistance > 1) {
    return 0;
  }
  if (normalizedDistance <= hardness || hardness >= 0.999999) {
    return 1;
  }
  const linear = clamp((1 - normalizedDistance) / Math.max(0.000001, 1 - hardness), 0, 1);
  return linear * linear * (3 - 2 * linear);
}

function buildCoverage(
  width: number,
  height: number,
  stroke: LocalRepairStroke,
  checkpoint?: LocalRepairCheckpoint
): CoverageResult {
  const pixelCount = width * height;
  const mask = new Uint8Array(pixelCount);
  if (stroke.opacity <= 0) {
    return { mask, coveredPixelCount: 0 };
  }
  const stamps = createStamps(stroke);
  let left = width;
  let top = height;
  let right = -1;
  let bottom = -1;
  let coveredPixelCount = 0;
  let visitsSinceCheckpoint = 0;
  for (let stampIndex = 0; stampIndex < stamps.length; stampIndex += 1) {
    const stamp = stamps[stampIndex];
    const minimumX = Math.max(0, Math.floor(stamp.x - stamp.radius));
    const maximumX = Math.min(width - 1, Math.ceil(stamp.x + stamp.radius));
    const minimumY = Math.max(0, Math.floor(stamp.y - stamp.radius));
    const maximumY = Math.min(height - 1, Math.ceil(stamp.y + stamp.radius));
    for (let y = minimumY; y <= maximumY; y += 1) {
      for (let x = minimumX; x <= maximumX; x += 1) {
        const distance = Math.hypot(x - stamp.x, y - stamp.y) / Math.max(0.000001, stamp.radius);
        const coverage = brushFalloff(distance, stroke.hardness) * stamp.opacity;
        const value = clampChannel(coverage * 255);
        const index = y * width + x;
        if (value > 0 && mask[index] === 0) {
          coveredPixelCount += 1;
        }
        if (value > mask[index]) {
          mask[index] = value;
        }
        if (value > 0) {
          left = Math.min(left, x);
          top = Math.min(top, y);
          right = Math.max(right, x);
          bottom = Math.max(bottom, y);
        }
        visitsSinceCheckpoint += 1;
        if (checkpoint !== undefined && visitsSinceCheckpoint >= COVERAGE_VISITS_PER_CHECKPOINT) {
          checkpoint(stampIndex + 1, stamps.length);
          visitsSinceCheckpoint = 0;
        }
      }
    }
    if (checkpoint !== undefined && (stampIndex + 1) % STAMPS_PER_CHECKPOINT === 0) {
      checkpoint(stampIndex + 1, stamps.length);
    }
  }
  if (right < left || bottom < top) {
    return { mask, coveredPixelCount: 0 };
  }
  return { mask, coveredPixelCount, bounds: { left, top, right, bottom } };
}

function sampleBilinearInto(
  pixels: Uint8Array,
  width: number,
  height: number,
  x: number,
  y: number,
  result: number[]
): void {
  const boundedX = clamp(x, 0, width - 1);
  const boundedY = clamp(y, 0, height - 1);
  const left = Math.floor(boundedX);
  const top = Math.floor(boundedY);
  const right = Math.min(width - 1, left + 1);
  const bottom = Math.min(height - 1, top + 1);
  const mixX = boundedX - left;
  const mixY = boundedY - top;
  const topLeft = (top * width + left) * 4;
  const topRight = (top * width + right) * 4;
  const bottomLeft = (bottom * width + left) * 4;
  const bottomRight = (bottom * width + right) * 4;
  for (let channel = 0; channel < 4; channel += 1) {
    const topValue = pixels[topLeft + channel] +
      (pixels[topRight + channel] - pixels[topLeft + channel]) * mixX;
    const bottomValue = pixels[bottomLeft + channel] +
      (pixels[bottomRight + channel] - pixels[bottomLeft + channel]) * mixX;
    result[channel] = topValue + (bottomValue - topValue) * mixY;
  }
}

function sampleRingInto(
  pixels: Uint8Array,
  width: number,
  height: number,
  x: number,
  y: number,
  radius: number,
  result: number[],
  sample: number[]
): void {
  result[0] = 0;
  result[1] = 0;
  result[2] = 0;
  result[3] = 0;
  for (let index = 0; index < RING_UNIT_X.length; index += 1) {
    sampleBilinearInto(
      pixels,
      width,
      height,
      x + RING_UNIT_X[index] * radius,
      y + RING_UNIT_Y[index] * radius,
      sample
    );
    for (let channel = 0; channel < 4; channel += 1) {
      result[channel] += sample[channel];
    }
  }
  for (let channel = 0; channel < 4; channel += 1) {
    result[channel] /= RING_UNIT_X.length;
  }
}

function renderRepair(
  pixels: Uint8Array,
  width: number,
  height: number,
  stroke: LocalRepairStroke,
  coverage: CoverageResult,
  checkpoint?: LocalRepairCheckpoint
): LocalRepairRgbaResult {
  if (coverage.bounds === undefined) {
    const output = new Uint8Array(pixels);
    return { pixels: output, width, height, stroke, affectedPixelCount: 0 };
  }
  if (stroke.mode === 'heal' && coverage.coveredPixelCount > LOCAL_REPAIR_MAXIMUM_HEAL_PIXELS) {
    throw new RangeError('Heal stroke exceeds the bounded multiscale pixel limit');
  }
  const output = new Uint8Array(pixels);
  const coverageBounds = coverage.bounds;
  const sourceSample: number[] = [0, 0, 0, 0];
  const sourceSmall: number[] = [0, 0, 0, 0];
  const sourceLarge: number[] = [0, 0, 0, 0];
  const targetSmall: number[] = [0, 0, 0, 0];
  const targetLarge: number[] = [0, 0, 0, 0];
  const ringSample: number[] = [0, 0, 0, 0];
  const smallRadius = Math.max(1, stroke.radius * 0.16);
  const largeRadius = Math.max(2, stroke.radius * 0.42);
  let affectedPixelCount = 0;
  let affectedLeft = width;
  let affectedTop = height;
  let affectedRight = -1;
  let affectedBottom = -1;
  let pixelsSinceCheckpoint = 0;
  const totalRows = coverageBounds.bottom - coverageBounds.top + 1;

  for (let y = coverageBounds.top; y <= coverageBounds.bottom; y += 1) {
    for (let x = coverageBounds.left; x <= coverageBounds.right; x += 1) {
      const maskValue = coverage.mask[y * width + x];
      if (maskValue === 0) {
        continue;
      }
      const sourceX = x + stroke.sourceOffsetX;
      const sourceY = y + stroke.sourceOffsetY;
      if (sourceX < 0 || sourceY < 0 || sourceX > width - 1 || sourceY > height - 1) {
        continue;
      }
      sampleBilinearInto(pixels, width, height, sourceX, sourceY, sourceSample);
      if (stroke.mode === 'heal') {
        sampleRingInto(pixels, width, height, sourceX, sourceY, smallRadius, sourceSmall, ringSample);
        sampleRingInto(pixels, width, height, sourceX, sourceY, largeRadius, sourceLarge, ringSample);
        sampleRingInto(pixels, width, height, x, y, smallRadius, targetSmall, ringSample);
        sampleRingInto(pixels, width, height, x, y, largeRadius, targetLarge, ringSample);
      }
      const outputOffset = (y * width + x) * 4;
      const amount = maskValue / 255;
      for (let channel = 0; channel < 3; channel += 1) {
        let candidate = sourceSample[channel];
        if (stroke.mode === 'heal') {
          const sourceBase = sourceSmall[channel] * 0.68 + sourceLarge[channel] * 0.32;
          const targetBase = targetSmall[channel] * 0.68 + targetLarge[channel] * 0.32;
          const textureResidual = (sourceSample[channel] - sourceBase) * 0.92;
          candidate = targetBase + textureResidual;
        }
        output[outputOffset + channel] = clampChannel(
          pixels[outputOffset + channel] + (candidate - pixels[outputOffset + channel]) * amount
        );
      }
      const candidateAlpha = stroke.mode === 'clone' ? sourceSample[3] : pixels[outputOffset + 3];
      output[outputOffset + 3] = clampChannel(
        pixels[outputOffset + 3] + (candidateAlpha - pixels[outputOffset + 3]) * amount
      );
      affectedPixelCount += 1;
      affectedLeft = Math.min(affectedLeft, x);
      affectedTop = Math.min(affectedTop, y);
      affectedRight = Math.max(affectedRight, x);
      affectedBottom = Math.max(affectedBottom, y);
      pixelsSinceCheckpoint += 1;
      if (checkpoint !== undefined && pixelsSinceCheckpoint >= RENDER_PIXELS_PER_CHECKPOINT) {
        checkpoint(y - coverageBounds.top + 1, totalRows);
        pixelsSinceCheckpoint = 0;
      }
    }
    const completedRows = y - coverageBounds.top + 1;
    if (checkpoint !== undefined && completedRows % ROWS_PER_CHECKPOINT === 0) {
      checkpoint(completedRows, totalRows);
    }
  }
  if (affectedPixelCount === 0) {
    return { pixels: output, width, height, stroke, affectedPixelCount };
  }
  return {
    pixels: output,
    width,
    height,
    stroke,
    affectedPixelCount,
    bounds: { left: affectedLeft, top: affectedTop, right: affectedRight, bottom: affectedBottom }
  };
}

/**
 * 对真实 RGBA8888 缓冲区执行一次不可变局部修复。输入缓冲区永不原地改写。
 * clone 直接采样偏移源点；heal 将源点的多尺度高频纹理残差叠加到目标邻域低频色调上。
 */
export function repairRgba8888(
  pixels: Uint8Array,
  width: number,
  height: number,
  input: LocalRepairStrokeInput,
  checkpoint?: LocalRepairCheckpoint
): LocalRepairRgbaResult {
  assertImage(pixels, width, height);
  const stroke = normalizeLocalRepairStroke(input, width, height);
  if (checkpoint !== undefined) {
    checkpoint(0, 1);
  }
  const coverage = buildCoverage(width, height, stroke, checkpoint);
  return renderRepair(pixels, width, height, stroke, coverage, checkpoint);
}
