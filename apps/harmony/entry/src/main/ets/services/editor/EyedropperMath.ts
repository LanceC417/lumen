export interface EyedropperPoint {
  x: number;
  y: number;
}

export interface EyedropperLayerTransform {
  x: number;
  y: number;
  width: number;
  height: number;
  rotation: number;
  scaleX: number;
  scaleY: number;
}

export interface EyedropperNormalizedPoint {
  x: number;
  y: number;
}

export interface EyedropperSourcePixel {
  x: number;
  y: number;
  orientedWidth: number;
  orientedHeight: number;
}

export interface EyedropperColorSample {
  red: number;
  green: number;
  blue: number;
  alpha: number;
  hex: string;
  rgba: string;
}

function clampUnit(value: number): number {
  return Math.max(0, Math.min(1, value));
}

function clampByte(value: number): number {
  return Math.max(0, Math.min(255, Math.round(value)));
}

/**
 * 把 900 x 600 画布上的点击位置逆变换到当前图层的固有像素比例。
 * ArkUI 的 scale / rotate 默认围绕组件中心，因此逆变换也必须以图层中心为原点。
 */
export function canvasPointToLayerNormalized(
  point: EyedropperPoint,
  layer: EyedropperLayerTransform
): EyedropperNormalizedPoint | undefined {
  if (!Number.isFinite(point.x) || !Number.isFinite(point.y) ||
    !Number.isFinite(layer.x) || !Number.isFinite(layer.y) ||
    !Number.isFinite(layer.width) || !Number.isFinite(layer.height) ||
    !Number.isFinite(layer.rotation) || !Number.isFinite(layer.scaleX) ||
    !Number.isFinite(layer.scaleY) || layer.width <= 0 || layer.height <= 0 ||
    layer.scaleX <= 0 || layer.scaleY <= 0) {
    return undefined;
  }
  const centerX = layer.x + layer.width / 2;
  const centerY = layer.y + layer.height / 2;
  const radians = layer.rotation * Math.PI / 180;
  const cosine = Math.cos(radians);
  const sine = Math.sin(radians);
  const deltaX = point.x - centerX;
  const deltaY = point.y - centerY;
  // 先逆旋转，再逆缩放。
  const unrotatedX = cosine * deltaX + sine * deltaY;
  const unrotatedY = 0 - sine * deltaX + cosine * deltaY;
  const localX = unrotatedX / layer.scaleX + layer.width / 2;
  const localY = unrotatedY / layer.scaleY + layer.height / 2;
  if (localX < 0 || localY < 0 || localX > layer.width || localY > layer.height) {
    return undefined;
  }
  return {
    x: clampUnit(localX / layer.width),
    y: clampUnit(localY / layer.height)
  };
}

/** 把视觉方向归一化坐标映射回编码文件的原始像素，覆盖完整 EXIF 1...8。 */
export function orientedNormalizedToSourcePixel(
  normalizedX: number,
  normalizedY: number,
  sourceWidth: number,
  sourceHeight: number,
  orientation: number
): EyedropperSourcePixel {
  if (!Number.isFinite(sourceWidth) || !Number.isFinite(sourceHeight) ||
    sourceWidth < 1 || sourceHeight < 1) {
    throw new Error('图像尺寸无效');
  }
  const normalizedOrientation = orientation >= 1 && orientation <= 8 ? Math.round(orientation) : 1;
  const swapsAxes = normalizedOrientation >= 5 && normalizedOrientation <= 8;
  const orientedWidth = swapsAxes ? Math.round(sourceHeight) : Math.round(sourceWidth);
  const orientedHeight = swapsAxes ? Math.round(sourceWidth) : Math.round(sourceHeight);
  const orientedX = Math.max(0, Math.min(orientedWidth - 1,
    Math.floor(clampUnit(normalizedX) * orientedWidth)));
  const orientedY = Math.max(0, Math.min(orientedHeight - 1,
    Math.floor(clampUnit(normalizedY) * orientedHeight)));
  const width = Math.round(sourceWidth);
  const height = Math.round(sourceHeight);
  let sourceX = orientedX;
  let sourceY = orientedY;
  if (normalizedOrientation === 2) {
    sourceX = width - 1 - orientedX;
  } else if (normalizedOrientation === 3) {
    sourceX = width - 1 - orientedX;
    sourceY = height - 1 - orientedY;
  } else if (normalizedOrientation === 4) {
    sourceY = height - 1 - orientedY;
  } else if (normalizedOrientation === 5) {
    sourceX = orientedY;
    sourceY = orientedX;
  } else if (normalizedOrientation === 6) {
    sourceX = orientedY;
    sourceY = height - 1 - orientedX;
  } else if (normalizedOrientation === 7) {
    sourceX = width - 1 - orientedY;
    sourceY = height - 1 - orientedX;
  } else if (normalizedOrientation === 8) {
    sourceX = width - 1 - orientedY;
    sourceY = orientedX;
  }
  return {
    x: Math.max(0, Math.min(width - 1, sourceX)),
    y: Math.max(0, Math.min(height - 1, sourceY)),
    orientedWidth,
    orientedHeight
  };
}

function hexByte(value: number): string {
  return clampByte(value).toString(16).padStart(2, '0').toUpperCase();
}

/** 将解码器返回的 RGBA 转为用户可读颜色；预乘 Alpha 会先还原为直通道颜色。 */
export function createEyedropperColorSample(
  red: number,
  green: number,
  blue: number,
  alpha: number,
  premultiplied: boolean = false
): EyedropperColorSample {
  const normalizedAlpha = clampByte(alpha);
  let normalizedRed = clampByte(red);
  let normalizedGreen = clampByte(green);
  let normalizedBlue = clampByte(blue);
  if (premultiplied && normalizedAlpha > 0 && normalizedAlpha < 255) {
    normalizedRed = clampByte(normalizedRed * 255 / normalizedAlpha);
    normalizedGreen = clampByte(normalizedGreen * 255 / normalizedAlpha);
    normalizedBlue = clampByte(normalizedBlue * 255 / normalizedAlpha);
  }
  const hex = `#${hexByte(normalizedRed)}${hexByte(normalizedGreen)}${hexByte(normalizedBlue)}`;
  return {
    red: normalizedRed,
    green: normalizedGreen,
    blue: normalizedBlue,
    alpha: normalizedAlpha,
    hex,
    rgba: `RGB ${normalizedRed}, ${normalizedGreen}, ${normalizedBlue}` +
      (normalizedAlpha < 255 ? ` · A ${normalizedAlpha}` : '')
  };
}

export function parseExifOrientation(value: string): number {
  const normalized = value.trim().toLowerCase();
  const numeric = Number(normalized);
  if (Number.isFinite(numeric) && numeric >= 1 && numeric <= 8) {
    return Math.round(numeric);
  }
  if (normalized.indexOf('top-right') >= 0) return 2;
  if (normalized.indexOf('bottom-right') >= 0) return 3;
  if (normalized.indexOf('bottom-left') >= 0) return 4;
  if (normalized.indexOf('left-top') >= 0) return 5;
  if (normalized.indexOf('right-top') >= 0) return 6;
  if (normalized.indexOf('right-bottom') >= 0) return 7;
  if (normalized.indexOf('left-bottom') >= 0) return 8;
  return 1;
}
