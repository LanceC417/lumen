export function decodedFontFileName(uri: string): string {
  let decoded = uri;
  try {
    decoded = decodeURIComponent(uri);
  } catch (_error) {
  }
  const withoutQuery = decoded.split('?')[0].split('#')[0];
  const segments = withoutQuery.split('/');
  return segments.length === 0 ? '' : segments[segments.length - 1];
}

export function fontFileExtension(uri: string): string {
  const fileName = decodedFontFileName(uri);
  const dot = fileName.lastIndexOf('.');
  return dot < 0 || dot === fileName.length - 1 ? '' : fileName.substring(dot + 1).toLowerCase();
}

export function isSupportedFontExtension(extension: string): boolean {
  const normalized = extension.trim().toLowerCase();
  return normalized === 'ttf' || normalized === 'otf';
}

export function isSupportedFontHeader(bytes: Uint8Array): boolean {
  if (bytes.length < 4) {
    return false;
  }
  // TrueType sfnt 0x00010000、Apple true/typ1 与 OpenType CFF OTTO。
  if (bytes[0] === 0 && bytes[1] === 1 && bytes[2] === 0 && bytes[3] === 0) {
    return true;
  }
  const signature = String.fromCharCode(bytes[0], bytes[1], bytes[2], bytes[3]);
  return signature === 'OTTO' || signature === 'true' || signature === 'typ1';
}

export function safeFontFileStem(uri: string): string {
  const fileName = decodedFontFileName(uri);
  const dot = fileName.lastIndexOf('.');
  const rawStem = dot > 0 ? fileName.substring(0, dot) : fileName;
  let result = '';
  for (let index = 0; index < rawStem.length && result.length < 48; index += 1) {
    const code = rawStem.charCodeAt(index);
    const isDigit = code >= 48 && code <= 57;
    const isUpper = code >= 65 && code <= 90;
    const isLower = code >= 97 && code <= 122;
    const isCjk = code >= 0x3400 && code <= 0x9fff;
    if (isDigit || isUpper || isLower || isCjk || code === 45 || code === 95) {
      result += rawStem.charAt(index);
    } else if (result !== '' && !result.endsWith('-')) {
      result += '-';
    }
  }
  while (result.endsWith('-')) {
    result = result.substring(0, result.length - 1);
  }
  return result === '' ? 'font' : result;
}

export function normalizeFontFamily(value: string): string {
  const normalized = value.trim();
  if (normalized === '') {
    throw new Error('字体文件没有可识别的字体族名称');
  }
  return normalized.length > 128 ? normalized.substring(0, 128) : normalized;
}
