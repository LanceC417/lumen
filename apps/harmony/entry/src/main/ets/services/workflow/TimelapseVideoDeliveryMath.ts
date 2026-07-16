const MP4_EXTENSION = '.mp4';

/** 系统保存选择器的文件名：只允许 MP4，并清理跨平台非法字符。 */
export function normalizeMp4FileName(suggestedName?: string): string {
  const input = suggestedName === undefined ? '' : suggestedName.trim();
  let stem = input === '' ? 'Lumen-延时视频' : input;
  if (stem.toLowerCase().endsWith(MP4_EXTENSION)) {
    stem = stem.substring(0, stem.length - MP4_EXTENSION.length);
  }
  stem = stem.replace(/[\\/:*?"<>|]/g, '-').trim();
  while (stem.endsWith('.') || stem.endsWith(' ')) {
    stem = stem.substring(0, stem.length - 1);
  }
  if (stem === '') {
    stem = 'Lumen-延时视频';
  }
  return `${stem.substring(0, 88)}${MP4_EXTENSION}`;
}

/** ISO BMFF/MP4 必须以 size + ftyp 文件类型盒开头。 */
export function isMp4FtypHeader(bytes: Uint8Array, validLength: number = bytes.length): boolean {
  if (validLength < 8 || bytes.length < 8) {
    return false;
  }
  const boxSize = bytes[0] * 0x1000000 + bytes[1] * 0x10000 + bytes[2] * 0x100 + bytes[3];
  return boxSize >= 8 &&
    bytes[4] === 0x66 && bytes[5] === 0x74 && bytes[6] === 0x79 && bytes[7] === 0x70;
}
