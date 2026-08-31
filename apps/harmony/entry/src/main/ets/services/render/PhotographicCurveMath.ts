/** Display-referred luminance curve points, normalized to [0, 1]. */
export interface PhotographicCurvePoint {
  input: number;
  output: number;
}

/**
 * Repair malformed/non-monotone master curves only when the v2 recipe is selected.
 * Interior outputs use equal-weight isotonic regression (pool adjacent violators),
 * so a fold is repaired without simply dragging every following point upward.
 * Black and white endpoints stay fixed; the input recipe is never mutated.
 */
export function normalizePhotographicMasterCurve(
  points: PhotographicCurvePoint[]
): PhotographicCurvePoint[] {
  const sorted: PhotographicCurvePoint[] = [];
  for (let index = 0; index < points.length; index += 1) {
    const point = points[index];
    if (!Number.isFinite(point.input) || !Number.isFinite(point.output)) continue;
    if (point.input <= 0 || point.input >= 1) continue;
    sorted.push({ input: point.input, output: Math.max(0, Math.min(1, point.output)) });
  }
  sorted.sort((left: PhotographicCurvePoint, right: PhotographicCurvePoint): number =>
    left.input - right.input);
  const knots: PhotographicCurvePoint[] = [];
  for (let index = 0; index < sorted.length; index += 1) {
    if (knots.length > 0 && sorted[index].input - knots[knots.length - 1].input < 1e-8) {
      knots[knots.length - 1].output = sorted[index].output;
    } else {
      knots.push({ input: sorted[index].input, output: sorted[index].output });
    }
  }
  const sums: number[] = [];
  const counts: number[] = [];
  for (let index = 0; index < knots.length; index += 1) {
    sums.push(knots[index].output);
    counts.push(1);
    while (sums.length > 1) {
      const right = sums.length - 1;
      if (sums[right - 1] / counts[right - 1] <= sums[right] / counts[right]) break;
      sums[right - 1] += sums[right];
      counts[right - 1] += counts[right];
      sums.pop();
      counts.pop();
    }
  }
  let pointIndex = 0;
  for (let block = 0; block < sums.length; block += 1) {
    const output = sums[block] / counts[block];
    for (let offset = 0; offset < counts[block]; offset += 1) knots[pointIndex++].output = output;
  }
  return [{ input: 0, output: 0 }, ...knots, { input: 1, output: 1 }];
}

/** Clamp an edited master ordinate against the latest neighboring ordinates. */
export function constrainPhotographicCurveOutput(points: PhotographicCurvePoint[],
  input: number, target: number): number {
  if (!Number.isFinite(input) || input <= 0) return 0;
  if (input >= 1) return 1;
  const normalized = normalizePhotographicMasterCurve(points);
  let minimum = 0;
  let maximum = 1;
  let previous = input;
  for (let index = 0; index < normalized.length; index += 1) {
    const point = normalized[index];
    if (Math.abs(point.input - input) < 1e-8) previous = point.output;
    else if (point.input < input) minimum = point.output;
    else { maximum = point.output; break; }
  }
  return Math.max(minimum, Math.min(maximum, Number.isFinite(target) ? target : previous));
}

function photographicCurveSlopes(points: PhotographicCurvePoint[]): number[] {
  const spans: number[] = [];
  const secants: number[] = [];
  for (let index = 0; index + 1 < points.length; index += 1) {
    spans.push(points[index + 1].input - points[index].input);
    secants.push((points[index + 1].output - points[index].output) / spans[index]);
  }
  if (points.length === 2) return [secants[0], secants[0]];
  const slopes: number[] = [endpointSlope(spans[0], spans[1], secants[0], secants[1])];
  for (let index = 1; index + 1 < points.length; index += 1) {
    const left = secants[index - 1];
    const right = secants[index];
    const leftWeight = 2 * spans[index] + spans[index - 1];
    const rightWeight = spans[index] + 2 * spans[index - 1];
    // PCHIP's weighted harmonic derivative has one shared slope at each knot.
    slopes.push(left <= 0 || right <= 0 ? 0 :
      (leftWeight + rightWeight) / (leftWeight / left + rightWeight / right));
  }
  const end = secants.length - 1;
  slopes.push(endpointSlope(spans[end], spans[end - 1], secants[end], secants[end - 1]));
  return slopes;
}

function endpointSlope(span: number, adjacentSpan: number, secant: number, adjacentSecant: number): number {
  const slope = ((2 * span + adjacentSpan) * secant - span * adjacentSecant) / (span + adjacentSpan);
  return Math.max(0, Math.min(3 * secant, slope));
}

function samplePhotographicSegment(points: PhotographicCurvePoint[], slopes: number[],
  segment: number, input: number): number {
  const left = points[segment];
  const right = points[segment + 1];
  const span = right.input - left.input;
  const t = (input - left.input) / span;
  const t2 = t * t;
  const t3 = t2 * t;
  const output = (2 * t3 - 3 * t2 + 1) * left.output +
    (t3 - 2 * t2 + t) * span * slopes[segment] +
    (-2 * t3 + 3 * t2) * right.output + (t3 - t2) * span * slopes[segment + 1];
  return Math.max(left.output, Math.min(right.output, output));
}

/** Exact scalar evaluation for inspector anchors; rendering should reuse the LUT. */
export function samplePhotographicCurve(points: PhotographicCurvePoint[], input: number): number {
  if (!Number.isFinite(input) || input <= 0) return 0;
  if (input >= 1) return 1;
  const normalized = normalizePhotographicMasterCurve(points);
  const slopes = photographicCurveSlopes(normalized);
  let segment = 0;
  while (segment + 2 < normalized.length && input > normalized[segment + 1].input) segment += 1;
  return samplePhotographicSegment(normalized, slopes, segment, input);
}

/** Monotone C1 cubic Hermite LUT; no overshoot, endpoint drift, or 8-bit quantization. */
export function createPhotographicCurveLut(points: PhotographicCurvePoint[], size: number = 4096): Float32Array {
  const normalized = normalizePhotographicMasterCurve(points);
  const slopes = photographicCurveSlopes(normalized);
  const length = Number.isFinite(size) ? Math.max(2, Math.min(65536, Math.floor(size))) : 4096;
  const result = new Float32Array(length);
  let segment = 0;
  for (let index = 0; index < length; index += 1) {
    const input = index / (length - 1);
    while (segment + 2 < normalized.length && input > normalized[segment + 1].input) segment += 1;
    result[index] = samplePhotographicSegment(normalized, slopes, segment, input);
  }
  return result;
}
