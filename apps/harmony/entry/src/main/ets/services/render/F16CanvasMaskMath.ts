import type { GeometryTileRect } from './GeometryMath.ts';

export const F16_CANVAS_MASK_MAPPING_VERSION: string = 'F16_FULL_CANVAS_MASK_V1';

export interface F16CanvasMaskTilePlan {
  outputWidth: number;
  outputHeight: number;
  maskWidth: number;
  maskHeight: number;
  output: GeometryTileRect;
  source: GeometryTileRect;
  version: string;
}

export function planF16CanvasMaskTile(outputWidth: number, outputHeight: number,
  maskWidth: number, maskHeight: number, output: GeometryTileRect): F16CanvasMaskTilePlan {
  assertSize(outputWidth, outputHeight);
  assertSize(maskWidth, maskHeight);
  assertRect(output, outputWidth, outputHeight);
  const firstX = mapCoordinate(output.x, outputWidth, maskWidth);
  const lastX = mapCoordinate(output.x + output.width - 1, outputWidth, maskWidth);
  const firstY = mapCoordinate(output.y, outputHeight, maskHeight);
  const lastY = mapCoordinate(output.y + output.height - 1, outputHeight, maskHeight);
  const left = clamp(Math.floor(Math.min(firstX, lastX)), 0, maskWidth);
  const top = clamp(Math.floor(Math.min(firstY, lastY)), 0, maskHeight);
  const right = clamp(Math.floor(Math.max(firstX, lastX)) + 2, 0, maskWidth);
  const bottom = clamp(Math.floor(Math.max(firstY, lastY)) + 2, 0, maskHeight);
  return {
    outputWidth, outputHeight, maskWidth, maskHeight,
    output: copyRect(output),
    source: { x: left, y: top, width: right - left, height: bottom - top },
    version: F16_CANVAS_MASK_MAPPING_VERSION
  };
}

export function resampleF16CanvasMaskTile(source: Uint8Array,
  plan: F16CanvasMaskTilePlan): Uint8Array {
  assertPlan(plan);
  if (source.length !== plan.source.width * plan.source.height) {
    throw new Error('F16 全画布蒙版区域缓冲区尺寸无效');
  }
  const output = new Uint8Array(plan.output.width * plan.output.height);
  for (let y = 0; y < plan.output.height; y += 1) {
    const sourceY = mapCoordinate(plan.output.y + y, plan.outputHeight, plan.maskHeight) - plan.source.y;
    for (let x = 0; x < plan.output.width; x += 1) {
      const sourceX = mapCoordinate(plan.output.x + x, plan.outputWidth, plan.maskWidth) - plan.source.x;
      output[y * plan.output.width + x] = Math.round(sample(source, plan.source.width,
        plan.source.height, sourceX, sourceY));
    }
  }
  return output;
}

function sample(source: Uint8Array, width: number, height: number, x: number, y: number): number {
  const safeX = clamp(x, 0, width - 1);
  const safeY = clamp(y, 0, height - 1);
  const left = Math.floor(safeX);
  const top = Math.floor(safeY);
  const right = Math.min(width - 1, left + 1);
  const bottom = Math.min(height - 1, top + 1);
  const xMix = safeX - left;
  const yMix = safeY - top;
  return source[top * width + left] * (1 - xMix) * (1 - yMix) +
    source[top * width + right] * xMix * (1 - yMix) +
    source[bottom * width + left] * (1 - xMix) * yMix +
    source[bottom * width + right] * xMix * yMix;
}

function mapCoordinate(value: number, outputSize: number, maskSize: number): number {
  return outputSize <= 1 ? (maskSize - 1) * 0.5 : value / (outputSize - 1) * (maskSize - 1);
}

function assertPlan(plan: F16CanvasMaskTilePlan): void {
  if (plan.version !== F16_CANVAS_MASK_MAPPING_VERSION) throw new Error('F16 全画布蒙版版本无效');
  assertSize(plan.outputWidth, plan.outputHeight);
  assertSize(plan.maskWidth, plan.maskHeight);
  assertRect(plan.output, plan.outputWidth, plan.outputHeight);
  assertRect(plan.source, plan.maskWidth, plan.maskHeight);
}

function assertSize(width: number, height: number): void {
  if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0 ||
    !Number.isSafeInteger(width * height) || width * height > 50_000_000) {
    throw new Error('F16 全画布蒙版尺寸无效');
  }
}

function assertRect(rect: GeometryTileRect, width: number, height: number): void {
  if (!Number.isInteger(rect.x) || !Number.isInteger(rect.y) || !Number.isInteger(rect.width) ||
    !Number.isInteger(rect.height) || rect.x < 0 || rect.y < 0 || rect.width <= 0 ||
    rect.height <= 0 || rect.x + rect.width > width || rect.y + rect.height > height) {
    throw new Error('F16 全画布蒙版矩形越界');
  }
}

function copyRect(rect: GeometryTileRect): GeometryTileRect {
  return { x: rect.x, y: rect.y, width: rect.width, height: rect.height };
}

function clamp(value: number, minimum: number, maximum: number): number {
  return Math.max(minimum, Math.min(maximum, value));
}
