import { floatToHalf, halfToFloat } from './WorkingColorSpaceMath.ts';
import type { F16TileRect } from './F16TilePipelineMath.ts';

export const F16_CANVAS_LAYOUT_VERSION: string = 'F16_LOGICAL_CANVAS_INVERSE_V1';

const LOGICAL_WIDTH = 900;
const LOGICAL_HEIGHT = 600;

export interface F16CanvasLayoutLayer {
  x: number;
  y: number;
  width: number;
  height: number;
  rotation: number;
  scaleX: number;
  scaleY: number;
}

export interface F16LayerCanvasTilePlan {
  canvas: F16TileRect;
  sample: F16TileRect;
  adjustmentSource: F16TileRect;
  outputWidth: number;
  outputHeight: number;
  documentWidth: number;
  documentHeight: number;
  rasterWidth: number;
  rasterHeight: number;
  layer: F16CanvasLayoutLayer;
  version: string;
}

interface F16CanvasMappingState {
  documentX: number;
  documentY: number;
  documentWidth: number;
  documentHeight: number;
  outputWidth: number;
  outputHeight: number;
  centerX: number;
  centerY: number;
  cosine: number;
  sine: number;
  scaleX: number;
  scaleY: number;
  halfWidth: number;
  halfHeight: number;
  sourceX: number;
  sourceY: number;
  sourceWidth: number;
  sourceHeight: number;
  rasterWidth: number;
  rasterHeight: number;
}

/**
 * 把画布 tile 的每个像素中心逆映射到图层几何栅格，并以真实覆盖像素求双线性包围盒。
 * 不能只逆映射四角：旋转后的图层边界会穿过 tile 内部，而四角可能全部位于图层外。
 */
export function planF16LayerCanvasTile(outputWidth: number, outputHeight: number,
  documentWidth: number, documentHeight: number, layer: F16CanvasLayoutLayer,
  rasterWidth: number, rasterHeight: number, canvas: F16TileRect,
  adjustmentHaloPixels: number = 0): F16LayerCanvasTilePlan {
  assertSize(outputWidth, outputHeight, 'F16 画布');
  assertSize(documentWidth, documentHeight, 'F16 文档');
  assertSize(rasterWidth, rasterHeight, 'F16 图层栅格');
  assertRect(canvas, outputWidth, outputHeight);
  assertLayer(layer);
  if (!Number.isInteger(adjustmentHaloPixels) || adjustmentHaloPixels < 0 ||
    adjustmentHaloPixels > 128) {
    throw new Error('F16 图层调整 halo 无效');
  }
  const bounds: number[] = [Number.POSITIVE_INFINITY, Number.POSITIVE_INFINITY,
    Number.NEGATIVE_INFINITY, Number.NEGATIVE_INFINITY];
  const coordinate: number[] = [0, 0];
  const state = createMappingState(outputWidth, outputHeight, documentWidth, documentHeight,
    layer, rasterWidth, rasterHeight);
  for (let y = 0; y < canvas.height; y += 1) {
    for (let x = 0; x < canvas.width; x += 1) {
      if (!mapCanvasPixelToLayerRaster(canvas.x + x, canvas.y + y, state, coordinate)) continue;
      bounds[0] = Math.min(bounds[0], coordinate[0]);
      bounds[1] = Math.min(bounds[1], coordinate[1]);
      bounds[2] = Math.max(bounds[2], coordinate[0]);
      bounds[3] = Math.max(bounds[3], coordinate[1]);
    }
  }
  const sample = bilinearBounds(bounds, rasterWidth, rasterHeight);
  const adjustmentSource = expandRect(sample, adjustmentHaloPixels, rasterWidth, rasterHeight);
  return {
    canvas: copyRect(canvas), sample, adjustmentSource,
    outputWidth, outputHeight, documentWidth, documentHeight, rasterWidth, rasterHeight,
    layer: copyLayer(layer), version: F16_CANVAS_LAYOUT_VERSION
  };
}

/** 图层栅格仍是未预乘 F16；重采样按 alpha 加权，透明边缘不会混入隐藏 RGB。 */
export function resampleF16LayerCanvasTile(source: Uint16Array,
  plan: F16LayerCanvasTilePlan): Uint16Array {
  assertPlan(plan);
  if (source.length !== plan.sample.width * plan.sample.height * 4) {
    throw new Error('F16 图层重采样缓冲区尺寸无效');
  }
  const output = new Uint16Array(plan.canvas.width * plan.canvas.height * 4);
  const coordinate: number[] = [0, 0];
  const state = createMappingState(plan.outputWidth, plan.outputHeight,
    plan.documentWidth, plan.documentHeight, plan.layer, plan.rasterWidth, plan.rasterHeight);
  for (let y = 0; y < plan.canvas.height; y += 1) {
    for (let x = 0; x < plan.canvas.width; x += 1) {
      const target = (y * plan.canvas.width + x) * 4;
      if (!mapCanvasPixelToLayerRaster(plan.canvas.x + x, plan.canvas.y + y, state, coordinate)) continue;
      sampleF16AlphaWeighted(source, plan.sample, coordinate[0], coordinate[1], output, target);
    }
  }
  return output;
}

/** 蒙版与像素复用同一个 plan/坐标推导，禁止单独近似造成旋转或透视后的错位。 */
export function resampleF16LayerMaskCanvasTile(source: Uint8Array,
  plan: F16LayerCanvasTilePlan): Uint8Array {
  assertPlan(plan);
  if (source.length !== plan.sample.width * plan.sample.height) {
    throw new Error('F16 图层蒙版重采样缓冲区尺寸无效');
  }
  const output = new Uint8Array(plan.canvas.width * plan.canvas.height);
  const coordinate: number[] = [0, 0];
  const state = createMappingState(plan.outputWidth, plan.outputHeight,
    plan.documentWidth, plan.documentHeight, plan.layer, plan.rasterWidth, plan.rasterHeight);
  for (let y = 0; y < plan.canvas.height; y += 1) {
    for (let x = 0; x < plan.canvas.width; x += 1) {
      if (!mapCanvasPixelToLayerRaster(plan.canvas.x + x, plan.canvas.y + y, state, coordinate)) continue;
      output[y * plan.canvas.width + x] = Math.round(sampleCoverage(
        source, plan.sample, coordinate[0], coordinate[1]
      ));
    }
  }
  return output;
}

export function f16CanvasLayoutIdentity(plan: F16LayerCanvasTilePlan): string {
  return `${plan.version}|${plan.outputWidth}x${plan.outputHeight}|${plan.documentWidth}x${
    plan.documentHeight}|${plan.rasterWidth}x${plan.rasterHeight}|${JSON.stringify(plan.layer)}`;
}

function createMappingState(outputWidth: number, outputHeight: number,
  documentWidth: number, documentHeight: number, layer: F16CanvasLayoutLayer,
  rasterWidth: number, rasterHeight: number): F16CanvasMappingState {
  const documentRect = fitRect(LOGICAL_WIDTH, LOGICAL_HEIGHT, documentWidth / documentHeight);
  const angle = layer.rotation * Math.PI / 180;
  const sourceRect = fitRect(LOGICAL_WIDTH, LOGICAL_HEIGHT, rasterWidth / rasterHeight);
  return {
    documentX: documentRect.x, documentY: documentRect.y,
    documentWidth: documentRect.width, documentHeight: documentRect.height,
    outputWidth, outputHeight,
    centerX: layer.x + layer.width / 2, centerY: layer.y + layer.height / 2,
    cosine: Math.cos(angle), sine: Math.sin(angle),
    scaleX: Math.max(0.001, layer.scaleX), scaleY: Math.max(0.001, layer.scaleY),
    halfWidth: layer.width / 2, halfHeight: layer.height / 2,
    sourceX: sourceRect.x, sourceY: sourceRect.y,
    sourceWidth: sourceRect.width, sourceHeight: sourceRect.height,
    rasterWidth, rasterHeight
  };
}

function mapCanvasPixelToLayerRaster(canvasX: number, canvasY: number,
  state: F16CanvasMappingState, result: number[]): boolean {
  const logicalX = state.documentX + (canvasX + 0.5) * state.documentWidth / state.outputWidth;
  const logicalY = state.documentY + (canvasY + 0.5) * state.documentHeight / state.outputHeight;
  const deltaX = logicalX - state.centerX;
  const deltaY = logicalY - state.centerY;
  const unrotatedX = (deltaX * state.cosine + deltaY * state.sine) / state.scaleX;
  const unrotatedY = (-deltaX * state.sine + deltaY * state.cosine) / state.scaleY;
  if (Math.abs(unrotatedX) > state.halfWidth || Math.abs(unrotatedY) > state.halfHeight) return false;
  const normalizedX = (unrotatedX + LOGICAL_WIDTH / 2 - state.sourceX) / state.sourceWidth;
  const normalizedY = (unrotatedY + LOGICAL_HEIGHT / 2 - state.sourceY) / state.sourceHeight;
  if (normalizedX < 0 || normalizedY < 0 || normalizedX > 1 || normalizedY > 1) return false;
  result[0] = clamp(normalizedX * state.rasterWidth - 0.5, 0, state.rasterWidth - 1);
  result[1] = clamp(normalizedY * state.rasterHeight - 0.5, 0, state.rasterHeight - 1);
  return true;
}

function sampleF16AlphaWeighted(source: Uint16Array, rect: F16TileRect,
  rasterX: number, rasterY: number, output: Uint16Array, target: number): void {
  if (rect.width === 0 || rect.height === 0) return;
  const x = clamp(rasterX - rect.x, 0, rect.width - 1);
  const y = clamp(rasterY - rect.y, 0, rect.height - 1);
  const left = Math.floor(x);
  const top = Math.floor(y);
  const right = Math.min(rect.width - 1, left + 1);
  const bottom = Math.min(rect.height - 1, top + 1);
  const xMix = x - left;
  const yMix = y - top;
  const weights: number[] = [
    (1 - xMix) * (1 - yMix), xMix * (1 - yMix),
    (1 - xMix) * yMix, xMix * yMix
  ];
  const offsets: number[] = [
    (top * rect.width + left) * 4, (top * rect.width + right) * 4,
    (bottom * rect.width + left) * 4, (bottom * rect.width + right) * 4
  ];
  let alpha = 0;
  const premultiplied: number[] = [0, 0, 0];
  for (let index = 0; index < 4; index += 1) {
    const sampleAlpha = clamp(halfToFloat(source[offsets[index] + 3]), 0, 1);
    const weightedAlpha = weights[index] * sampleAlpha;
    alpha += weightedAlpha;
    premultiplied[0] += halfToFloat(source[offsets[index]]) * weightedAlpha;
    premultiplied[1] += halfToFloat(source[offsets[index] + 1]) * weightedAlpha;
    premultiplied[2] += halfToFloat(source[offsets[index] + 2]) * weightedAlpha;
  }
  if (alpha > 0) {
    output[target] = floatToHalf(premultiplied[0] / alpha);
    output[target + 1] = floatToHalf(premultiplied[1] / alpha);
    output[target + 2] = floatToHalf(premultiplied[2] / alpha);
  }
  output[target + 3] = floatToHalf(alpha);
}

function sampleCoverage(source: Uint8Array, rect: F16TileRect,
  rasterX: number, rasterY: number): number {
  if (rect.width === 0 || rect.height === 0) return 0;
  const x = clamp(rasterX - rect.x, 0, rect.width - 1);
  const y = clamp(rasterY - rect.y, 0, rect.height - 1);
  const left = Math.floor(x);
  const top = Math.floor(y);
  const right = Math.min(rect.width - 1, left + 1);
  const bottom = Math.min(rect.height - 1, top + 1);
  const xMix = x - left;
  const yMix = y - top;
  return source[top * rect.width + left] * (1 - xMix) * (1 - yMix) +
    source[top * rect.width + right] * xMix * (1 - yMix) +
    source[bottom * rect.width + left] * (1 - xMix) * yMix +
    source[bottom * rect.width + right] * xMix * yMix;
}

function bilinearBounds(bounds: number[], width: number, height: number): F16TileRect {
  if (!Number.isFinite(bounds[0])) return { x: 0, y: 0, width: 0, height: 0 };
  const left = clamp(Math.floor(bounds[0]), 0, width);
  const top = clamp(Math.floor(bounds[1]), 0, height);
  const right = clamp(Math.floor(bounds[2]) + 2, 0, width);
  const bottom = clamp(Math.floor(bounds[3]) + 2, 0, height);
  return { x: left, y: top, width: Math.max(0, right - left), height: Math.max(0, bottom - top) };
}

function expandRect(rect: F16TileRect, halo: number, width: number, height: number): F16TileRect {
  if (rect.width === 0 || rect.height === 0) return copyRect(rect);
  const left = Math.max(0, rect.x - halo);
  const top = Math.max(0, rect.y - halo);
  const right = Math.min(width, rect.x + rect.width + halo);
  const bottom = Math.min(height, rect.y + rect.height + halo);
  return { x: left, y: top, width: right - left, height: bottom - top };
}

function fitRect(width: number, height: number, aspect: number): F16TileRect {
  if (aspect >= width / height) {
    const fittedHeight = width / aspect;
    return { x: 0, y: (height - fittedHeight) / 2, width, height: fittedHeight };
  }
  const fittedWidth = height * aspect;
  return { x: (width - fittedWidth) / 2, y: 0, width: fittedWidth, height };
}

function assertPlan(plan: F16LayerCanvasTilePlan): void {
  if (plan.version !== F16_CANVAS_LAYOUT_VERSION) throw new Error('F16 图层布局版本不受支持');
  assertSize(plan.outputWidth, plan.outputHeight, 'F16 画布');
  assertSize(plan.documentWidth, plan.documentHeight, 'F16 文档');
  assertSize(plan.rasterWidth, plan.rasterHeight, 'F16 图层栅格');
  assertRect(plan.canvas, plan.outputWidth, plan.outputHeight);
  assertRect(plan.sample, plan.rasterWidth, plan.rasterHeight, true);
  assertLayer(plan.layer);
}

function assertLayer(layer: F16CanvasLayoutLayer): void {
  if (![layer.x, layer.y, layer.width, layer.height, layer.rotation,
    layer.scaleX, layer.scaleY].every(Number.isFinite) || layer.width <= 0 || layer.height <= 0 ||
    layer.scaleX <= 0 || layer.scaleY <= 0) throw new Error('F16 图层布局参数无效');
}

function assertSize(width: number, height: number, label: string): void {
  if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0 ||
    !Number.isSafeInteger(width * height) || width * height > 50_000_000) {
    throw new Error(`${label}尺寸无效`);
  }
}

function assertRect(rect: F16TileRect, width: number, height: number,
  allowEmpty: boolean = false): void {
  const minimum = allowEmpty ? 0 : 1;
  if (!Number.isInteger(rect.x) || !Number.isInteger(rect.y) || !Number.isInteger(rect.width) ||
    !Number.isInteger(rect.height) || rect.x < 0 || rect.y < 0 || rect.width < minimum ||
    rect.height < minimum || rect.x + rect.width > width || rect.y + rect.height > height) {
    throw new Error('F16 图层布局矩形越界');
  }
}

function copyRect(rect: F16TileRect): F16TileRect {
  return { x: rect.x, y: rect.y, width: rect.width, height: rect.height };
}

function copyLayer(layer: F16CanvasLayoutLayer): F16CanvasLayoutLayer {
  return { x: layer.x, y: layer.y, width: layer.width, height: layer.height,
    rotation: layer.rotation, scaleX: layer.scaleX, scaleY: layer.scaleY };
}

function clamp(value: number, minimum: number, maximum: number): number {
  return Math.max(minimum, Math.min(maximum, value));
}
