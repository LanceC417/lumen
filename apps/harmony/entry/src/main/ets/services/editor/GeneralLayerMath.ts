export type GeneralTextWeight = 'regular' | 'medium' | 'bold';
export type GeneralTextAlignment = 'left' | 'center' | 'right';

export interface GeneralTextStyle {
  fontWeight: GeneralTextWeight;
  alignment: GeneralTextAlignment;
  letterSpacing: number;
  lineHeight: number;
  shadowBlur: number;
  shadowOffsetX: number;
  shadowOffsetY: number;
}

export interface ArrowGeometry {
  startX: number;
  startY: number;
  endX: number;
  endY: number;
  headLeftX: number;
  headLeftY: number;
  headRightX: number;
  headRightY: number;
}

function clamp(value: number, minimum: number, maximum: number): number {
  return Math.max(minimum, Math.min(maximum, value));
}

export function normalizeTextWeight(value: string): GeneralTextWeight {
  if (value === 'medium' || value === 'bold') {
    return value;
  }
  return 'regular';
}

export function normalizeTextAlignment(value: string): GeneralTextAlignment {
  if (value === 'center' || value === 'right') {
    return value;
  }
  return 'left';
}

export function normalizeGeneralTextStyle(
  fontWeight: string,
  alignment: string,
  letterSpacing: number,
  lineHeight: number,
  shadowBlur: number,
  shadowOffsetX: number,
  shadowOffsetY: number
): GeneralTextStyle {
  return {
    fontWeight: normalizeTextWeight(fontWeight),
    alignment: normalizeTextAlignment(alignment),
    letterSpacing: clamp(Number.isFinite(letterSpacing) ? letterSpacing : 0, -10, 40),
    lineHeight: clamp(Number.isFinite(lineHeight) ? lineHeight : 1.35, 0.8, 2.5),
    shadowBlur: clamp(Number.isFinite(shadowBlur) ? shadowBlur : 0, 0, 40),
    shadowOffsetX: clamp(Number.isFinite(shadowOffsetX) ? shadowOffsetX : 0, -50, 50),
    shadowOffsetY: clamp(Number.isFinite(shadowOffsetY) ? shadowOffsetY : 0, -50, 50)
  };
}

export function measureSpacedLine(glyphWidths: number[], letterSpacing: number): number {
  if (glyphWidths.length === 0) {
    return 0;
  }
  let width = 0;
  for (let index = 0; index < glyphWidths.length; index += 1) {
    width += Math.max(0, glyphWidths[index]);
  }
  return Math.max(0, width + Math.max(0, glyphWidths.length - 1) * letterSpacing);
}

export function alignedLineX(
  alignment: string,
  contentWidth: number,
  lineWidth: number,
  padding: number
): number {
  const available = Math.max(0, contentWidth - lineWidth);
  if (normalizeTextAlignment(alignment) === 'center') {
    return padding + available / 2;
  }
  if (normalizeTextAlignment(alignment) === 'right') {
    return padding + available;
  }
  return padding;
}

export function createArrowGeometry(width: number, height: number, strokeWidth: number): ArrowGeometry {
  const inset = Math.max(1, strokeWidth / 2 + 1);
  const startX = inset;
  const endX = Math.max(startX, width - inset);
  const centerY = height / 2;
  const headLength = Math.min(Math.max(10, strokeWidth * 4), width * 0.35, height * 0.42);
  return {
    startX,
    startY: centerY,
    endX,
    endY: centerY,
    headLeftX: endX - headLength,
    headLeftY: centerY - headLength,
    headRightX: endX - headLength,
    headRightY: centerY + headLength
  };
}
