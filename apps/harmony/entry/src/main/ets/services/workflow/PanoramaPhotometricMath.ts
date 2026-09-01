import type { PanoramaChannelStatistics } from './PanoramaAlignmentMath.ts';
import type { ProjectiveTransform } from './ProjectiveAlignmentMath.ts';

export interface PanoramaColorProxy {
  pixels: Uint8Array;
  width: number;
  height: number;
  sourceWidth: number;
  sourceHeight: number;
}

export interface PanoramaPhotometricEstimate {
  gains: PanoramaChannelStatistics;
  sampleCount: number;
}

const LINEAR: Float32Array = new Float32Array(256);
const ENCODE: Float32Array = new Float32Array(4097);
for (let index = 0; index < LINEAR.length; index += 1) {
  const value = index / 255;
  LINEAR[index] = value <= 0.04045 ? value / 12.92 : Math.pow((value + 0.055) / 1.055, 2.4);
}
for (let index = 0; index < ENCODE.length; index += 1) {
  const value = index / 4096;
  ENCODE[index] = 255 * (value <= 0.0031308 ? value * 12.92 : 1.055 * Math.pow(value, 1 / 2.4) - 0.055);
}

function decode(value: number): number {
  const lower = Math.min(254, Math.max(0, Math.floor(value)));
  return LINEAR[lower] + (LINEAR[lower + 1] - LINEAR[lower]) * (value - lower);
}

/** 归一化的是线性曝光，写回 sRGB 时只查表，不能把线性倍率直接乘到编码字节上。 */
export function panoramaApplyLinearGain(value: number, gain: number): number {
  const position = Math.max(0, Math.min(1, decode(value) * gain)) * 4096;
  const lower = Math.min(4095, Math.floor(position));
  return ENCODE[lower] + (ENCODE[lower + 1] - ENCODE[lower]) * (position - lower);
}

/** 所有帧代理合计至多约 8 MiB；每帧只保留有坐标对应关系的稀疏 RGB 网格。 */
export function panoramaPhotometricProxyEdge(frameCount: number): number {
  return Math.max(1, Math.min(192, Math.floor(Math.sqrt(8 * 1024 * 1024 / Math.max(1, frameCount) / 4))));
}

export function createPanoramaColorProxy(pixels: Uint8Array, width: number, height: number,
  maximumEdge: number): PanoramaColorProxy {
  if (!Number.isInteger(width) || !Number.isInteger(height) || width < 1 || height < 1 ||
    pixels.length !== width * height * 4 || !Number.isFinite(maximumEdge) || maximumEdge < 1) {
    throw new RangeError('Panorama photometric proxy dimensions are invalid');
  }
  const scale = Math.min(1, maximumEdge / Math.max(width, height));
  const proxyWidth = Math.max(1, Math.floor(width * scale));
  const proxyHeight = Math.max(1, Math.floor(height * scale));
  const output = new Uint8Array(proxyWidth * proxyHeight * 4);
  for (let y = 0; y < proxyHeight; y += 1) for (let x = 0; x < proxyWidth; x += 1) {
    const sourceX = Math.min(width - 1, Math.floor((x + 0.5) * width / proxyWidth));
    const sourceY = Math.min(height - 1, Math.floor((y + 0.5) * height / proxyHeight));
    const source = (sourceY * width + sourceX) * 4;
    const target = (y * proxyWidth + x) * 4;
    for (let channel = 0; channel < 4; channel += 1) output[target + channel] = pixels[source + channel];
  }
  return { pixels: output, width: proxyWidth, height: proxyHeight, sourceWidth: width, sourceHeight: height };
}

function median(values: number[]): number {
  values.sort((left: number, right: number): number => left - right);
  const middle = Math.floor(values.length / 2);
  return values.length % 2 === 0 ? (values[middle - 1] + values[middle]) * 0.5 : values[middle];
}

function sampleLinear(proxy: PanoramaColorProxy, x: number, y: number, result: Float32Array): boolean {
  if (x < 0 || y < 0 || x > proxy.width - 1 || y > proxy.height - 1) return false;
  const x0 = Math.floor(x);
  const y0 = Math.floor(y);
  const x1 = Math.min(proxy.width - 1, x0 + 1);
  const y1 = Math.min(proxy.height - 1, y0 + 1);
  const fx = x - x0;
  const fy = y - y0;
  result.fill(0);
  for (let sample = 0; sample < 4; sample += 1) {
    const sx = sample % 2 === 0 ? x0 : x1;
    const sy = sample < 2 ? y0 : y1;
    const weight = (sample % 2 === 0 ? 1 - fx : fx) * (sample < 2 ? 1 - fy : fy);
    if (weight === 0) continue;
    const offset = (sy * proxy.width + sx) * 4;
    if (proxy.pixels[offset + 3] < 250) return false;
    for (let channel = 0; channel < 3; channel += 1) {
      const value = proxy.pixels[offset + channel];
      if (value < 6 || value > 249) return false;
      result[channel] += LINEAR[value] * weight;
    }
  }
  return true;
}

/**
 * 单应把当前源坐标映射到参考源坐标；仅采样真实重叠、未裁切且不透明的位置。
 * 在 log 线性比值上以共同亮度 MAD 排除运动/错配，再取各通道中位数。无可靠重叠返回单位增益。
 * 这是有界稳健测光，不是 Hugin 的相机响应/镜头渐晕联合标定，也不使用两帧全局构图均值。
 */
export function estimatePanoramaOverlapGains(reference: PanoramaColorProxy, current: PanoramaColorProxy,
  currentToReference: ProjectiveTransform): PanoramaPhotometricEstimate {
  const neutral: PanoramaPhotometricEstimate = { gains: { red: 1, green: 1, blue: 1 }, sampleCount: 0 };
  const h = currentToReference.h;
  if (h.length !== 9 || h.some((value: number): boolean => !Number.isFinite(value))) return neutral;
  const red: number[] = [];
  const green: number[] = [];
  const blue: number[] = [];
  const luma: number[] = [];
  const a = new Float32Array(3);
  const b = new Float32Array(3);
  for (let y = 1; y < current.height - 1; y += 2) for (let x = 1; x < current.width - 1; x += 2) {
    const sourceX = (x + 0.5) * current.sourceWidth / current.width - 0.5;
    const sourceY = (y + 0.5) * current.sourceHeight / current.height - 0.5;
    const denominator = h[6] * sourceX + h[7] * sourceY + h[8];
    if (!Number.isFinite(denominator) || Math.abs(denominator) < 1e-8) continue;
    const rx = ((h[0] * sourceX + h[1] * sourceY + h[2]) / denominator + 0.5) *
      reference.width / reference.sourceWidth - 0.5;
    const ry = ((h[3] * sourceX + h[4] * sourceY + h[5]) / denominator + 0.5) *
      reference.height / reference.sourceHeight - 0.5;
    if (!sampleLinear(current, x, y, b) || !sampleLinear(reference, rx, ry, a)) continue;
    red.push(Math.log(a[0] / b[0]));
    green.push(Math.log(a[1] / b[1]));
    blue.push(Math.log(a[2] / b[2]));
    luma.push(Math.log((a[0] * 0.2126 + a[1] * 0.7152 + a[2] * 0.0722) /
      (b[0] * 0.2126 + b[1] * 0.7152 + b[2] * 0.0722)));
  }
  if (luma.length < 32) return neutral;
  const center = median(luma.slice());
  const deviation = median(luma.map((value: number): number => Math.abs(value - center)));
  if (deviation > 0.35) return neutral;
  const threshold = Math.max(0.06, deviation * 3 * 1.4826);
  const acceptedR: number[] = [];
  const acceptedG: number[] = [];
  const acceptedB: number[] = [];
  for (let index = 0; index < luma.length; index += 1) {
    if (Math.abs(luma[index] - center) <= threshold) {
      acceptedR.push(red[index]); acceptedG.push(green[index]); acceptedB.push(blue[index]);
    }
  }
  if (acceptedR.length < 32) return neutral;
  return {
    gains: { red: Math.max(0.5, Math.min(2, Math.exp(median(acceptedR)))),
      green: Math.max(0.5, Math.min(2, Math.exp(median(acceptedG)))),
      blue: Math.max(0.5, Math.min(2, Math.exp(median(acceptedB)))) },
    sampleCount: acceptedR.length
  };
}
