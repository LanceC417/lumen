export type RasterPixelBrushMode = 'paint' | 'erase';

export interface RasterPixelBrushColor {
  red: number;
  green: number;
  blue: number;
  alpha: number;
}

export interface RasterPixelBrushBounds {
  left: number;
  top: number;
  right: number;
  bottom: number;
}

export interface RasterPixelBrushResult {
  pixels: Uint8Array;
  affectedPixelCount: number;
  bounds?: RasterPixelBrushBounds;
}

/**
 * 把已经由 MaskRasterMath 生成的压感笔触覆盖率应用到 UNPREMUL RGBA。
 * selectionCoverage 传空数组表示整层；否则会与笔触覆盖率相乘。
 */
export function compositePixelBrush(
  source: Uint8Array,
  width: number,
  height: number,
  strokeCoverage: Uint8Array,
  selectionCoverage: Uint8Array,
  mode: RasterPixelBrushMode,
  color: RasterPixelBrushColor
): RasterPixelBrushResult {
  if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0 ||
    source.length !== width * height * 4 || strokeCoverage.length !== width * height ||
    (selectionCoverage.length !== 0 && selectionCoverage.length !== width * height)) {
    throw new RangeError('Pixel brush buffers do not match the target dimensions');
  }
  validateColor(color);
  if (mode !== 'paint' && mode !== 'erase') {
    throw new RangeError('Pixel brush mode is invalid');
  }
  const output = new Uint8Array(source);
  let affectedPixelCount = 0;
  let left = width;
  let top = height;
  let right = -1;
  let bottom = -1;
  for (let pixelIndex = 0; pixelIndex < strokeCoverage.length; pixelIndex += 1) {
    const selection = selectionCoverage.length === 0 ? 255 : selectionCoverage[pixelIndex];
    if (strokeCoverage[pixelIndex] === 0 || selection === 0) {
      continue;
    }
    const deposit = strokeCoverage[pixelIndex] / 255 * selection / 255;
    const offset = pixelIndex * 4;
    const oldRed = source[offset];
    const oldGreen = source[offset + 1];
    const oldBlue = source[offset + 2];
    const oldAlpha = source[offset + 3];
    let newRed = oldRed;
    let newGreen = oldGreen;
    let newBlue = oldBlue;
    let newAlpha = oldAlpha;
    if (mode === 'erase') {
      newAlpha = byteValue(oldAlpha * (1 - deposit));
      if (newAlpha === 0) {
        newRed = 0;
        newGreen = 0;
        newBlue = 0;
      }
    } else {
      const sourceAlpha = oldAlpha / 255;
      const paintAlpha = color.alpha / 255 * deposit;
      const outputAlpha = paintAlpha + sourceAlpha * (1 - paintAlpha);
      newAlpha = byteValue(outputAlpha * 255);
      if (outputAlpha <= 0.0000001) {
        newRed = 0;
        newGreen = 0;
        newBlue = 0;

      } else {
        newRed = byteValue((color.red * paintAlpha + oldRed * sourceAlpha * (1 - paintAlpha)) / outputAlpha);
        newGreen = byteValue((color.green * paintAlpha + oldGreen * sourceAlpha * (1 - paintAlpha)) / outputAlpha);
        newBlue = byteValue((color.blue * paintAlpha + oldBlue * sourceAlpha * (1 - paintAlpha)) / outputAlpha);
      }
    }
    if (newRed === oldRed && newGreen === oldGreen && newBlue === oldBlue && newAlpha === oldAlpha) {
      continue;
    }
    output[offset] = newRed;
    output[offset + 1] = newGreen;
    output[offset + 2] = newBlue;
    output[offset + 3] = newAlpha;
    affectedPixelCount += 1;
    const x = pixelIndex % width;
    const y = Math.floor(pixelIndex / width);
    left = Math.min(left, x);
    top = Math.min(top, y);
    right = Math.max(right, x);
    bottom = Math.max(bottom, y);
  }
  return {
    pixels: output,
    affectedPixelCount,
    bounds: affectedPixelCount === 0 ? undefined : { left, top, right, bottom }
  };
}

function validateColor(color: RasterPixelBrushColor): void {
  if (!Number.isInteger(color.red) || color.red < 0 || color.red > 255 ||
    !Number.isInteger(color.green) || color.green < 0 || color.green > 255 ||
    !Number.isInteger(color.blue) || color.blue < 0 || color.blue > 255 ||
    !Number.isInteger(color.alpha) || color.alpha < 0 || color.alpha > 255) {
    throw new RangeError('Pixel brush color channels must be 0...255 integers');
  }
}

function byteValue(value: number): number {
  return Math.max(0, Math.min(255, Math.round(value)));
}
