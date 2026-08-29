// 与像素修复内核的 32MP / 384MiB 工作集上限保持一致。20MP 会把 6000×4000
// 这类最常见的 24MP 相机照片挡在仅仅读头阶段，实际内核和几何管线本可安全处理。
export const LOCAL_REPAIR_DOCUMENT_MAXIMUM_PIXELS: number = 32_000_000;
export const LOCAL_REPAIR_DOCUMENT_MAXIMUM_EDGE: number = 16_384;
export const LOCAL_REPAIR_DOCUMENT_MAXIMUM_BASE_NAME: number = 64;

export interface LocalRepairDocumentSize {
  width: number;
  height: number;
  pixelCount: number;
}

export interface LocalRepairDocumentPaths {
  directory: string;
  finalPath: string;
  temporaryPath: string;
}

export type LocalRepairDocumentCheckpoint = (completed: number, total: number) => void;

export function validateLocalRepairDocumentSize(width: number, height: number): LocalRepairDocumentSize {
  if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0) {
    throw new RangeError('Document dimensions must be positive integers');
  }
  if (width > LOCAL_REPAIR_DOCUMENT_MAXIMUM_EDGE || height > LOCAL_REPAIR_DOCUMENT_MAXIMUM_EDGE) {
    throw new RangeError('Document edge exceeds the local repair URI limit');
  }
  const pixelCount = width * height;
  if (!Number.isSafeInteger(pixelCount) || pixelCount > LOCAL_REPAIR_DOCUMENT_MAXIMUM_PIXELS) {
    throw new RangeError('Document exceeds the local repair URI pixel limit');
  }
  return { width, height, pixelCount };
}

export function parseLocalRepairOrientation(value: string): number {
  const normalized = value.trim().toLowerCase();
  if (normalized === '2' || normalized.indexOf('top-right') >= 0) {
    return 2;
  }
  if (normalized === '3' || normalized.indexOf('bottom-right') >= 0) {
    return 3;
  }
  if (normalized === '4' || normalized.indexOf('bottom-left') >= 0) {
    return 4;
  }
  if (normalized === '5' || normalized.indexOf('left-top') >= 0) {
    return 5;
  }
  if (normalized === '6' || normalized.indexOf('right-top') >= 0) {
    return 6;
  }
  if (normalized === '7' || normalized.indexOf('right-bottom') >= 0) {
    return 7;
  }
  if (normalized === '8' || normalized.indexOf('left-bottom') >= 0) {
    return 8;
  }
  return 1;
}

export function resolveLocalRepairOrientedSize(width: number, height: number, orientation: number):
  LocalRepairDocumentSize {
  validateLocalRepairDocumentSize(width, height);
  const swapsAxes = orientation >= 5 && orientation <= 8;
  return validateLocalRepairDocumentSize(swapsAxes ? height : width, swapsAxes ? width : height);
}

export function resolveLocalRepairBaseName(requestedBaseName: string | undefined, sourceUri: string): string {
  let candidate = requestedBaseName === undefined ? '' : requestedBaseName.trim();
  if (candidate === '') {
    const withoutQuery = sourceUri.split('?')[0].split('#')[0];
    const slashIndex = Math.max(withoutQuery.lastIndexOf('/'), withoutQuery.lastIndexOf('\\'));
    candidate = slashIndex >= 0 ? withoutQuery.substring(slashIndex + 1) : withoutQuery;
    try {
      candidate = decodeURIComponent(candidate);
    } catch (_error) {
    }
  }
  const extensionIndex = candidate.lastIndexOf('.');
  if (extensionIndex > 0) {
    candidate = candidate.substring(0, extensionIndex);
  }
  let safe = '';
  for (let index = 0; index < candidate.length && safe.length < LOCAL_REPAIR_DOCUMENT_MAXIMUM_BASE_NAME;
    index += 1) {
    const code = candidate.charCodeAt(index);
    const forbidden = code < 32 || code === 34 || code === 42 || code === 47 || code === 58 || code === 60 ||
      code === 62 || code === 63 || code === 92 || code === 124;
    safe += forbidden ? '-' : candidate[index];
  }
  safe = safe.trim();
  while (safe.indexOf('--') >= 0) {
    safe = safe.replace('--', '-');
  }
  return safe === '' || safe === '.' || safe === '..' ? 'Lumen-Repair' : safe;
}

export function createLocalRepairDocumentPaths(
  filesDir: string,
  baseName: string,
  timestamp: number,
  requestId: string
): LocalRepairDocumentPaths {
  const normalizedFilesDir = filesDir.trim();
  if (normalizedFilesDir === '') {
    throw new RangeError('Application files directory is empty');
  }
  if (!Number.isInteger(timestamp) || timestamp < 0) {
    throw new RangeError('Output timestamp must be a non-negative integer');
  }
  let safeRequestId = '';
  for (let index = 0; index < requestId.length && safeRequestId.length < 96; index += 1) {
    const code = requestId.charCodeAt(index);
    const isDigit = code >= 48 && code <= 57;
    const isUpper = code >= 65 && code <= 90;
    const isLower = code >= 97 && code <= 122;
    if (isDigit || isUpper || isLower || code === 45 || code === 95) {
      safeRequestId += requestId[index];
    }
  }
  if (safeRequestId === '') {
    throw new RangeError('Output request identifier is empty');
  }
  const directory = `${normalizedFilesDir}/lumen-local-repairs`;
  const finalPath = `${directory}/${resolveLocalRepairBaseName(baseName, '')}-${timestamp}-${safeRequestId}.png`;
  return {
    directory,
    finalPath,
    temporaryPath: `${finalPath}.tmp-${safeRequestId}`
  };
}

/**
 * 比较 PNG 复解码后的语义 RGBA。若解码器返回预乘 Alpha，RGB 允许与预乘结果有 1 级量化差。
 * 返回 0 表示完全相符，否则返回第一个不符字节位置加一。
 */
export function firstLocalRepairRoundTripMismatch(
  expected: Uint8Array,
  actual: Uint8Array,
  decodedPremultiplied: boolean,
  checkpoint?: LocalRepairDocumentCheckpoint
): number {
  if (expected.length !== actual.length || expected.length % 4 !== 0) {
    return Math.min(expected.length, actual.length) + 1;
  }
  for (let offset = 0; offset < expected.length; offset += 4) {
    const expectedAlpha = expected[offset + 3];
    const actualAlpha = actual[offset + 3];
    if (expectedAlpha !== actualAlpha) {
      return offset + 4;
    }
    for (let channel = 0; channel < 3; channel += 1) {
      if (expectedAlpha === 0) {
        continue;
      }
      const expectedValue = decodedPremultiplied ?
        Math.round(expected[offset + channel] * expectedAlpha / 255) : expected[offset + channel];
      if (Math.abs(expectedValue - actual[offset + channel]) > (decodedPremultiplied ? 1 : 0)) {
        return offset + channel + 1;
      }
    }
    if (checkpoint !== undefined && (offset + 4) % 262_144 === 0) {
      checkpoint(offset + 4, expected.length);
    }
  }
  return 0;
}
