export interface InteractiveHistogramSnapshot {
  bins: number[];
  redBins: number[];
  greenBins: number[];
  blueBins: number[];
  redMean: number;
  greenMean: number;
  blueMean: number;
  shadowClippingRatio: number;
  highlightClippingRatio: number;
}

export interface InteractiveHistogramResult extends InteractiveHistogramSnapshot {}

interface ChannelTransform {
  gain: number;
  contrast: number;
  pivot: number;
  saturation: number;
  luminanceMean: number;
  toneControlId: string;
  toneDelta: number;
}

function clamp(value: number, minimum: number, maximum: number): number {
  return Math.max(minimum, Math.min(maximum, Number.isFinite(value) ? value : minimum));
}

function normalize(source: number[]): number[] {
  let peak = 0;
  for (let index = 0; index < source.length; index += 1) peak = Math.max(peak, source[index]);
  return source.map((value: number): number => peak <= 0 ? 0 : value / peak);
}

function transformValue(input: number, transform: ChannelTransform): number {
  let value = input * transform.gain;
  value = (value - transform.pivot) * transform.contrast + transform.pivot;
  value = transform.luminanceMean + (value - transform.luminanceMean) * transform.saturation;
  const delta = transform.toneDelta / 100;
  if (transform.toneControlId === 'highlights') value += Math.max(0, value - 0.5) * delta * 0.9;
  else if (transform.toneControlId === 'shadows') value += Math.max(0, 0.5 - value) * delta * 0.9;
  else if (transform.toneControlId === 'whites') value += value * value * delta * 0.55;
  else if (transform.toneControlId === 'blacks') value += (1 - value) * (1 - value) * delta * 0.55;
  return clamp(value, 0, 1);
}

function remapBins(source: number[], transform: ChannelTransform): number[] {
  if (source.length === 0) return [];
  const result = new Array<number>(source.length).fill(0);
  for (let index = 0; index < source.length; index += 1) {
    const input = (index + 0.5) / source.length;
    const output = transformValue(input, transform);
    const target = Math.min(source.length - 1, Math.floor(output * source.length));
    result[target] += Math.max(0, source[index]);
  }
  return normalize(result);
}

function transformedMean(value: number, transform: ChannelTransform): number {
  return transformValue(clamp(value, 0, 1), transform);
}

function relativeRatio(next: number, base: number, scale: number, minimum: number = 0.05): number {
  return Math.max(minimum, 1 + next * scale) / Math.max(minimum, 1 + base * scale);
}

/**
 * 拖动期间只对已发布直方图做 64 桶重映射，不再逐像素执行完整调整管线。
 * 结果用于约 10Hz 的交互反馈；松手后的精确帧仍由真实像素重新统计。
 */
export function transformInteractiveHistogram(
  snapshot: InteractiveHistogramSnapshot,
  controlId: string,
  baseValue: number,
  nextValue: number
): InteractiveHistogramResult {
  const delta = nextValue - baseValue;
  if (Math.abs(delta) < 0.000001) {
    return {
      bins: snapshot.bins.slice(), redBins: snapshot.redBins.slice(),
      greenBins: snapshot.greenBins.slice(), blueBins: snapshot.blueBins.slice(),
      redMean: snapshot.redMean, greenMean: snapshot.greenMean, blueMean: snapshot.blueMean,
      shadowClippingRatio: snapshot.shadowClippingRatio,
      highlightClippingRatio: snapshot.highlightClippingRatio
    };
  }

  let commonGain = 1;
  let redGain = 1;
  let greenGain = 1;
  let blueGain = 1;
  let contrast = 1;
  let saturation = 1;
  if (controlId === 'exposure') commonGain = Math.pow(2, delta);
  else if (controlId === 'brightness') commonGain = relativeRatio(nextValue, baseValue, 0.01);
  else if (controlId === 'contrast') contrast = Math.pow(2, delta / 100);
  else if (controlId === 'saturation') saturation = relativeRatio(nextValue, baseValue, 0.01, 0.01);
  else if (controlId === 'vibrance') saturation = relativeRatio(nextValue, baseValue, 0.0065, 0.01);
  else if (controlId === 'temperature') {
    redGain = relativeRatio(nextValue, baseValue, 0.0022);
    blueGain = relativeRatio(0 - nextValue, 0 - baseValue, 0.0022);
  } else if (controlId === 'tint') {
    redGain = relativeRatio(nextValue, baseValue, 0.0007);
    greenGain = relativeRatio(0 - nextValue, 0 - baseValue, 0.0014);
    blueGain = redGain;
  }
  const luminanceMean = clamp(
    snapshot.redMean * 0.2126 + snapshot.greenMean * 0.7152 + snapshot.blueMean * 0.0722,
    0, 1
  );
  const toneId = controlId === 'highlights' || controlId === 'shadows' ||
    controlId === 'whites' || controlId === 'blacks' ? controlId : '';
  const common: ChannelTransform = {
    gain: commonGain,
    contrast,
    pivot: 0.5,
    saturation: 1,
    luminanceMean,
    toneControlId: toneId,
    toneDelta: delta
  };
  const red: ChannelTransform = { ...common, gain: commonGain * redGain, saturation };
  const green: ChannelTransform = { ...common, gain: commonGain * greenGain, saturation };
  const blue: ChannelTransform = { ...common, gain: commonGain * blueGain, saturation };
  const luminanceBins = remapBins(snapshot.bins, common);
  const redBins = remapBins(snapshot.redBins, red);
  const greenBins = remapBins(snapshot.greenBins, green);
  const blueBins = remapBins(snapshot.blueBins, blue);
  const firstWeight = (redBins[0] + greenBins[0] + blueBins[0]) / 3;
  const lastIndex = Math.max(0, redBins.length - 1);
  const lastWeight = redBins.length === 0 ? 0 :
    (redBins[lastIndex] + greenBins[lastIndex] + blueBins[lastIndex]) / 3;
  return {
    bins: luminanceBins,
    redBins,
    greenBins,
    blueBins,
    redMean: transformedMean(snapshot.redMean, red),
    greenMean: transformedMean(snapshot.greenMean, green),
    blueMean: transformedMean(snapshot.blueMean, blue),
    shadowClippingRatio: clamp(firstWeight * 0.08, 0, 1),
    highlightClippingRatio: clamp(lastWeight * 0.08, 0, 1)
  };
}
