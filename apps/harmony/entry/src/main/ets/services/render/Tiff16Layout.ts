export interface Tiff16Metadata {
  make?: string;
  model?: string;
  dateTime?: string;
  exposureTime?: string;
  fNumber?: string;
  iso?: string;
  focalLength?: string;
  lensModel?: string;
  artist?: string;
  copyright?: string;
}

export interface Tiff16LayoutResult {
  header: ArrayBuffer;
  pixelOffset: number;
  pixelByteCount: number;
  channelCount: 3 | 4;
  metadataItemCount: number;
}

interface TiffEntryPlan {
  tag: number;
  type: number;
  count: number;
  inlineValue: number;
  data?: Uint8Array;
  dataOffset: number;
}

const TIFF_TYPE_ASCII = 2;
const TIFF_TYPE_SHORT = 3;
const TIFF_TYPE_LONG = 4;
const TIFF_TYPE_RATIONAL = 5;
const TIFF_TYPE_UNDEFINED = 7;
const UINT32_MAX = 4_294_967_295;

function align4(value: number): number {
  return Math.ceil(value / 4) * 4;
}

function shortValues(values: number[]): Uint8Array {
  const buffer = new ArrayBuffer(values.length * 2);
  const view = new DataView(buffer);
  for (let index = 0; index < values.length; index += 1) {
    view.setUint16(index * 2, values[index], true);
  }
  return new Uint8Array(buffer);
}

function rationalValue(numerator: number, denominator: number): Uint8Array {
  const buffer = new ArrayBuffer(8);
  const view = new DataView(buffer);
  view.setUint32(0, numerator, true);
  view.setUint32(4, denominator, true);
  return new Uint8Array(buffer);
}

function sanitizeAscii(value: string, maxLength: number): string {
  const trimmed = value.trim();
  let result = '';
  for (let index = 0; index < trimmed.length && result.length < maxLength; index += 1) {
    const code = trimmed.charCodeAt(index);
    result += code >= 32 && code <= 126 ? trimmed.charAt(index) : '?';
  }
  return result;
}

function asciiValue(value: string, maxLength: number): Uint8Array {
  const sanitized = sanitizeAscii(value, maxLength);
  const result = new Uint8Array(sanitized.length + 1);
  for (let index = 0; index < sanitized.length; index += 1) {
    result[index] = sanitized.charCodeAt(index);
  }
  result[sanitized.length] = 0;
  return result;
}

function addInline(entries: TiffEntryPlan[], tag: number, type: number, count: number, value: number): void {
  entries.push({ tag, type, count, inlineValue: value, dataOffset: 0 });
}

function addData(entries: TiffEntryPlan[], tag: number, type: number, count: number, data: Uint8Array): void {
  entries.push({ tag, type, count, inlineValue: 0, data, dataOffset: 0 });
}

function addOptionalAscii(
  entries: TiffEntryPlan[],
  tag: number,
  value: string | undefined,
  maxLength: number
): boolean {
  if (value === undefined || value.trim() === '') {
    return false;
  }
  const data = asciiValue(value, maxLength);
  addData(entries, tag, TIFF_TYPE_ASCII, data.length, data);
  return true;
}

function metadataDescription(metadata: Tiff16Metadata): string {
  const lines: string[] = [];
  if (metadata.exposureTime !== undefined && metadata.exposureTime.trim() !== '') {
    lines.push(`ExposureTime=${metadata.exposureTime}`);
  }
  if (metadata.fNumber !== undefined && metadata.fNumber.trim() !== '') {
    lines.push(`FNumber=${metadata.fNumber}`);
  }
  if (metadata.iso !== undefined && metadata.iso.trim() !== '') {
    lines.push(`ISO=${metadata.iso}`);
  }
  if (metadata.focalLength !== undefined && metadata.focalLength.trim() !== '') {
    lines.push(`FocalLength=${metadata.focalLength}`);
  }
  if (metadata.lensModel !== undefined && metadata.lensModel.trim() !== '') {
    lines.push(`LensModel=${metadata.lensModel}`);
  }
  return lines.join('\n');
}

function countMetadataValues(metadata: Tiff16Metadata): number {
  const values: Array<string | undefined> = [
    metadata.make,
    metadata.model,
    metadata.dateTime,
    metadata.exposureTime,
    metadata.fNumber,
    metadata.iso,
    metadata.focalLength,
    metadata.lensModel,
    metadata.artist,
    metadata.copyright
  ];
  let count = 1; // Software=Lumen
  for (let index = 0; index < values.length; index += 1) {
    if (values[index] !== undefined && (values[index] as string).trim() !== '') {
      count += 1;
    }
  }
  return count;
}

/**
 * 创建一个标准 Classic TIFF（little-endian）头部。像素采用 chunky RGB/RGBA、无压缩、
 * unsigned 16-bit 样本和单 strip，随后可按顺序流式写入像素而不构造第二张全尺寸画布。
 */
export function buildTiff16Layout(
  width: number,
  height: number,
  preserveAlpha: boolean,
  metadata?: Tiff16Metadata,
  iccProfile?: Uint8Array
): Tiff16LayoutResult {
  if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0 ||
    width > UINT32_MAX || height > UINT32_MAX) {
    throw new RangeError('TIFF width and height must be positive 32-bit integers');
  }
  const channelCount: 3 | 4 = preserveAlpha ? 4 : 3;
  const pixelByteCount = width * height * channelCount * 2;
  if (!Number.isSafeInteger(pixelByteCount) || pixelByteCount > UINT32_MAX) {
    throw new RangeError('Classic TIFF pixel data exceeds the 4 GiB offset limit');
  }

  const entries: TiffEntryPlan[] = [];
  addInline(entries, 256, TIFF_TYPE_LONG, 1, width);
  addInline(entries, 257, TIFF_TYPE_LONG, 1, height);
  addData(entries, 258, TIFF_TYPE_SHORT, channelCount, shortValues(new Array<number>(channelCount).fill(16)));
  addInline(entries, 259, TIFF_TYPE_SHORT, 1, 1);
  addInline(entries, 262, TIFF_TYPE_SHORT, 1, 2);

  let metadataItemCount = 0;
  if (metadata !== undefined) {
    const description = metadataDescription(metadata);
    addOptionalAscii(entries, 270, description, 2048);
    addOptionalAscii(entries, 271, metadata.make, 128);
    addOptionalAscii(entries, 272, metadata.model, 128);
    metadataItemCount = countMetadataValues(metadata);
  }

  // StripOffsets 在计算完可变长度数据后回填。
  addInline(entries, 273, TIFF_TYPE_LONG, 1, 0);
  addInline(entries, 274, TIFF_TYPE_SHORT, 1, 1);
  addInline(entries, 277, TIFF_TYPE_SHORT, 1, channelCount);
  addInline(entries, 278, TIFF_TYPE_LONG, 1, height);
  addInline(entries, 279, TIFF_TYPE_LONG, 1, pixelByteCount);
  addData(entries, 282, TIFF_TYPE_RATIONAL, 1, rationalValue(72, 1));
  addData(entries, 283, TIFF_TYPE_RATIONAL, 1, rationalValue(72, 1));
  addInline(entries, 284, TIFF_TYPE_SHORT, 1, 1);
  addInline(entries, 296, TIFF_TYPE_SHORT, 1, 2);

  if (metadata !== undefined) {
    addData(entries, 305, TIFF_TYPE_ASCII, 6, asciiValue('Lumen', 16));
    addOptionalAscii(entries, 306, metadata.dateTime, 19);
    addOptionalAscii(entries, 315, metadata.artist, 256);
    addOptionalAscii(entries, 33432, metadata.copyright, 512);
  }
  if (preserveAlpha) {
    // 2 = unassociated alpha，匹配当前合成画布的直通 Alpha。
    addInline(entries, 338, TIFF_TYPE_SHORT, 1, 2);
  }
  addData(entries, 339, TIFF_TYPE_SHORT, channelCount, shortValues(new Array<number>(channelCount).fill(1)));
  if (iccProfile !== undefined && iccProfile.length > 0) {
    // ICCProfile 标签。写入真实 profile 数据，而不是仅设置 ImageDescription 文案。
    addData(entries, 34675, TIFF_TYPE_UNDEFINED, iccProfile.length, iccProfile);
  }
  entries.sort((left: TiffEntryPlan, right: TiffEntryPlan): number => left.tag - right.tag);

  const ifdOffset = 8;
  const ifdByteCount = 2 + entries.length * 12 + 4;
  let nextDataOffset = align4(ifdOffset + ifdByteCount);
  for (let index = 0; index < entries.length; index += 1) {
    const data = entries[index].data;
    if (data !== undefined && data.length > 4) {
      entries[index].dataOffset = nextDataOffset;
      nextDataOffset = align4(nextDataOffset + data.length);
    }
  }
  const pixelOffset = align4(nextDataOffset);
  if (pixelOffset + pixelByteCount > UINT32_MAX) {
    throw new RangeError('Classic TIFF file exceeds the 4 GiB offset limit');
  }
  for (let index = 0; index < entries.length; index += 1) {
    if (entries[index].tag === 273) {
      entries[index].inlineValue = pixelOffset;
      break;
    }
  }

  const header = new ArrayBuffer(pixelOffset);
  const bytes = new Uint8Array(header);
  const view = new DataView(header);
  bytes[0] = 0x49;
  bytes[1] = 0x49;
  view.setUint16(2, 42, true);
  view.setUint32(4, ifdOffset, true);
  view.setUint16(ifdOffset, entries.length, true);
  for (let index = 0; index < entries.length; index += 1) {
    const entry = entries[index];
    const entryOffset = ifdOffset + 2 + index * 12;
    view.setUint16(entryOffset, entry.tag, true);
    view.setUint16(entryOffset + 2, entry.type, true);
    view.setUint32(entryOffset + 4, entry.count, true);
    if (entry.data === undefined) {
      view.setUint32(entryOffset + 8, entry.inlineValue, true);
    } else if (entry.data.length <= 4) {
      bytes.set(entry.data, entryOffset + 8);
    } else {
      view.setUint32(entryOffset + 8, entry.dataOffset, true);
      bytes.set(entry.data, entry.dataOffset);
    }
  }
  view.setUint32(ifdOffset + 2 + entries.length * 12, 0, true);
  return { header, pixelOffset, pixelByteCount, channelCount, metadataItemCount };
}
