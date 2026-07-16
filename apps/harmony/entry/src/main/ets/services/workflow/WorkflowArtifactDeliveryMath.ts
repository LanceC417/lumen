const PNG_EXTENSION = '.png';
const DEFAULT_PNG_NAME = 'Lumen-风光成片';

export interface WorkflowPngHeaderEvidence {
  valid: boolean;
  width: number;
  height: number;
  bitDepth: number;
  colorType: number;
  reason: string;
}

/**
 * 建议名只用于系统保存选择器：去除路径分隔符与保留字符，
 * 并强制使用 PNG 扩展名，避免将内部 URI 或工作流路径暴露给用户。
 */
export function normalizeWorkflowPngFileName(suggestedName?: string): string {
  const input = suggestedName === undefined ? '' : suggestedName.trim();
  let base = input === '' ? DEFAULT_PNG_NAME : input;
  if (base.toLowerCase().endsWith(PNG_EXTENSION)) {
    base = base.substring(0, base.length - PNG_EXTENSION.length);
  }
  base = base.replace(/[\\/:*?"<>|]/g, '-').trim();
  while (base.endsWith('.') || base.endsWith(' ')) {
    base = base.substring(0, base.length - 1);
  }
  if (base === '') {
    base = DEFAULT_PNG_NAME;
  }
  return `${base.substring(0, 96)}${PNG_EXTENSION}`;
}

/**
 * 检查 PNG 签名与固定的 IHDR 头。这里不解码整张成片，因此即使
 * 源图超过 100MP 也不会将完整像素或文件装入内存。
 */
export function inspectWorkflowPngHeader(
  bytes: Uint8Array,
  validLength: number = bytes.length
): WorkflowPngHeaderEvidence {
  const empty: WorkflowPngHeaderEvidence = {
    valid: false,
    width: 0,
    height: 0,
    bitDepth: 0,
    colorType: 0,
    reason: 'PNG 文件头不完整'
  };
  if (validLength < 29 || bytes.length < 29) {
    return empty;
  }
  const signature: number[] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
  for (let index = 0; index < signature.length; index += 1) {
    if (bytes[index] !== signature[index]) {
      empty.reason = '文件内容不是 PNG';
      return empty;
    }
  }
  if (readUint32Be(bytes, 8) !== 13 || bytes[12] !== 0x49 || bytes[13] !== 0x48 ||
    bytes[14] !== 0x44 || bytes[15] !== 0x52) {
    empty.reason = 'PNG IHDR 文件头无效';
    return empty;
  }
  const width = readUint32Be(bytes, 16);
  const height = readUint32Be(bytes, 20);
  const bitDepth = bytes[24];
  const colorType = bytes[25];
  if (width <= 0 || height <= 0) {
    empty.reason = 'PNG 像素尺寸无效';
    return empty;
  }
  if (!isSupportedPngColorMode(bitDepth, colorType) || bytes[26] !== 0 || bytes[27] !== 0 ||
    (bytes[28] !== 0 && bytes[28] !== 1)) {
    empty.reason = 'PNG 颜色或压缩参数无效';
    return empty;
  }
  return {
    valid: true,
    width,
    height,
    bitDepth,
    colorType,
    reason: ''
  };
}

/** PNG 必须以长度为 0 的 IEND 块及其固定 CRC 结束。 */
export function isWorkflowPngIendTail(bytes: Uint8Array, validLength: number = bytes.length): boolean {
  const tail: number[] = [0, 0, 0, 0, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82];
  if (validLength < tail.length || bytes.length < tail.length) {
    return false;
  }
  for (let index = 0; index < tail.length; index += 1) {
    if (bytes[index] !== tail[index]) {
      return false;
    }
  }
  return true;
}

function isSupportedPngColorMode(bitDepth: number, colorType: number): boolean {
  if (colorType === 0) {
    return [1, 2, 4, 8, 16].indexOf(bitDepth) >= 0;
  }
  if (colorType === 2 || colorType === 4 || colorType === 6) {
    return bitDepth === 8 || bitDepth === 16;
  }
  if (colorType === 3) {
    return [1, 2, 4, 8].indexOf(bitDepth) >= 0;
  }
  return false;
}

function readUint32Be(bytes: Uint8Array, offset: number): number {
  return bytes[offset] * 16777216 + bytes[offset + 1] * 65536 + bytes[offset + 2] * 256 + bytes[offset + 3];
}
