export interface LuminanceHistogram {
  /** 兼容既有调用方；内容与 luminanceBins 相同。 */
  bins: number[];
  luminanceBins: number[];
  redBins: number[];
  greenBins: number[];
  blueBins: number[];
  redMean: number;
  greenMean: number;
  blueMean: number;
  shadowClippingRatio: number;
  highlightClippingRatio: number;
}

function normalizeHistogram(counts: number[]): number[] {
  let peak = 0;
  for (let index = 0; index < counts.length; index += 1) peak = Math.max(peak, counts[index]);
  const bins: number[] = [];
  for (let index = 0; index < counts.length; index += 1) {
    bins.push(peak === 0 ? 0 : counts[index] / peak);
  }
  return bins;
}

/** 从 RGBA8888 缩略像素生成亮度与 RGB 通道直方图、通道均值和两端裁切比例。 */
export function createLuminanceHistogram(rgba: Uint8Array, binCount: number = 64): LuminanceHistogram {
  const safeBinCount = Number.isInteger(binCount) && binCount >= 8 && binCount <= 256 ? binCount : 64;
  const luminanceCounts: number[] = new Array<number>(safeBinCount).fill(0);
  const redCounts: number[] = new Array<number>(safeBinCount).fill(0);
  const greenCounts: number[] = new Array<number>(safeBinCount).fill(0);
  const blueCounts: number[] = new Array<number>(safeBinCount).fill(0);
  let samples = 0;
  let shadows = 0;
  let highlights = 0;
  let redTotal = 0;
  let greenTotal = 0;
  let blueTotal = 0;
  const pixelCount = Math.floor(rgba.length / 4);
  for (let index = 0; index < pixelCount; index += 1) {
    const offset = index * 4;
    const alphaWeight = rgba[offset + 3] / 255;
    if (alphaWeight <= 0) continue;
    const red = rgba[offset];
    const green = rgba[offset + 1];
    const blue = rgba[offset + 2];
    const luminance = Math.max(0, Math.min(255, Math.round(red * 0.2126 + green * 0.7152 + blue * 0.0722)));
    luminanceCounts[Math.min(safeBinCount - 1, Math.floor(luminance / 256 * safeBinCount))] += alphaWeight;
    redCounts[Math.min(safeBinCount - 1, Math.floor(red / 256 * safeBinCount))] += alphaWeight;
    greenCounts[Math.min(safeBinCount - 1, Math.floor(green / 256 * safeBinCount))] += alphaWeight;
    blueCounts[Math.min(safeBinCount - 1, Math.floor(blue / 256 * safeBinCount))] += alphaWeight;
    redTotal += red * alphaWeight;
    greenTotal += green * alphaWeight;
    blueTotal += blue * alphaWeight;
    samples += alphaWeight;
    if (red <= 4 && green <= 4 && blue <= 4) shadows += alphaWeight;
    if (red >= 251 || green >= 251 || blue >= 251) highlights += alphaWeight;
  }
  const luminanceBins = normalizeHistogram(luminanceCounts);
  return {
    bins: luminanceBins,
    luminanceBins,
    redBins: normalizeHistogram(redCounts),
    greenBins: normalizeHistogram(greenCounts),
    blueBins: normalizeHistogram(blueCounts),
    redMean: samples === 0 ? 0 : redTotal / samples / 255,
    greenMean: samples === 0 ? 0 : greenTotal / samples / 255,
    blueMean: samples === 0 ? 0 : blueTotal / samples / 255,
    shadowClippingRatio: samples === 0 ? 0 : shadows / samples,
    highlightClippingRatio: samples === 0 ? 0 : highlights / samples
  };
}
