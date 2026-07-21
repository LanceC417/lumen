export type ParsedDngSensorEvidenceStatus =
  'NOT_INSPECTED' |
  'NOT_DNG' |
  'UNSUPPORTED_CONTAINER' |
  'TRUNCATED_METADATA' |
  'MISSING_SENSOR_IFD' |
  'UNSUPPORTED_SENSOR_LAYOUT' |
  'COMPLETE_METADATA';

/** 与 ArkTS 合约保持结构兼容；TS 纯逻辑文件不能反向导入 .ets。 */
export interface ParsedDngSensorEvidence {
  status: ParsedDngSensorEvidenceStatus;
  version?: string;
  sensorWidth?: number;
  sensorHeight?: number;
  sensorBitsPerSample?: number;
  compression?: number;
  photometricInterpretation?: number;
  cfaPattern?: string;
  blackLevelMinimum?: number;
  whiteLevelMaximum?: number;
  blackLevelPresent: boolean;
  whiteLevelPresent: boolean;
  colorMatrixPresent: boolean;
  asShotNeutralPresent: boolean;
  nativeSensorDecoderRequired: boolean;
  reason: string;
}

const TIFF_MAGIC_CLASSIC = 42;
const MAXIMUM_IFD_ENTRIES = 4096;
const MAXIMUM_SUB_IFDS = 64;

const TAG_IMAGE_WIDTH = 256;
const TAG_IMAGE_LENGTH = 257;
const TAG_BITS_PER_SAMPLE = 258;
const TAG_COMPRESSION = 259;
const TAG_PHOTOMETRIC = 262;
const TAG_SAMPLES_PER_PIXEL = 277;
const TAG_SUB_IFDS = 330;
const TAG_CFA_REPEAT_PATTERN_DIM = 33421;
const TAG_CFA_PATTERN = 33422;
const TAG_DNG_VERSION = 50706;
const TAG_BLACK_LEVEL = 50714;
const TAG_WHITE_LEVEL = 50717;
const TAG_COLOR_MATRIX_1 = 50721;
const TAG_COLOR_MATRIX_2 = 50722;
const TAG_AS_SHOT_NEUTRAL = 50728;

const PHOTOMETRIC_CFA = 32803;
const PHOTOMETRIC_LINEAR_RAW = 34892;

interface TiffEntry {
  tag: number;
  type: number;
  count: number;
  entryOffset: number;
}

interface TiffDirectory {
  entries: TiffEntry[];
}

interface TiffReader {
  bytes: Uint8Array;
  littleEndian: boolean;
  truncated: boolean;
}

function emptyEvidence(status: ParsedDngSensorEvidenceStatus, reason: string): ParsedDngSensorEvidence {
  return {
    status,
    blackLevelPresent: false,
    whiteLevelPresent: false,
    colorMatrixPresent: false,
    asShotNeutralPresent: false,
    nativeSensorDecoderRequired: false,
    reason
  };
}

function readUint16(reader: TiffReader, offset: number): number | undefined {
  if (offset < 0 || offset + 2 > reader.bytes.length) {
    reader.truncated = true;
    return undefined;
  }
  return reader.littleEndian
    ? reader.bytes[offset] + reader.bytes[offset + 1] * 256
    : reader.bytes[offset] * 256 + reader.bytes[offset + 1];
}

function readUint32(reader: TiffReader, offset: number): number | undefined {
  if (offset < 0 || offset + 4 > reader.bytes.length) {
    reader.truncated = true;
    return undefined;
  }
  if (reader.littleEndian) {
    return reader.bytes[offset] + reader.bytes[offset + 1] * 256 +
      reader.bytes[offset + 2] * 65536 + reader.bytes[offset + 3] * 16777216;
  }
  return reader.bytes[offset] * 16777216 + reader.bytes[offset + 1] * 65536 +
    reader.bytes[offset + 2] * 256 + reader.bytes[offset + 3];
}

function typeSize(type: number): number {
  if (type === 1 || type === 2 || type === 6 || type === 7) {
    return 1;
  }
  if (type === 3 || type === 8) {
    return 2;
  }
  if (type === 4 || type === 9 || type === 11) {
    return 4;
  }
  if (type === 5 || type === 10 || type === 12) {
    return 8;
  }
  return 0;
}

function readDirectory(reader: TiffReader, offset: number): TiffDirectory | undefined {
  const count = readUint16(reader, offset);
  if (count === undefined || count > MAXIMUM_IFD_ENTRIES) {
    return undefined;
  }
  const byteLength = 2 + count * 12 + 4;
  if (offset < 0 || offset + byteLength > reader.bytes.length) {
    reader.truncated = true;
    return undefined;
  }
  const entries: TiffEntry[] = [];
  for (let index = 0; index < count; index += 1) {
    const entryOffset = offset + 2 + index * 12;
    const tag = readUint16(reader, entryOffset);
    const type = readUint16(reader, entryOffset + 2);
    const valueCount = readUint32(reader, entryOffset + 4);
    if (tag === undefined || type === undefined || valueCount === undefined || typeSize(type) === 0) {
      continue;
    }
    entries.push({ tag, type, count: valueCount, entryOffset });
  }
  return { entries };
}

function findEntry(directory: TiffDirectory, tag: number): TiffEntry | undefined {
  for (let index = 0; index < directory.entries.length; index += 1) {
    if (directory.entries[index].tag === tag) {
      return directory.entries[index];
    }
  }
  return undefined;
}

function valueOffset(reader: TiffReader, entry: TiffEntry): number | undefined {
  const unit = typeSize(entry.type);
  if (unit <= 0 || entry.count <= 0 || entry.count > 1_000_000) {
    return undefined;
  }
  const total = unit * entry.count;
  if (!Number.isSafeInteger(total)) {
    return undefined;
  }
  if (total <= 4) {
    return entry.entryOffset + 8;
  }
  return readUint32(reader, entry.entryOffset + 8);
}

function entryPayloadAvailable(reader: TiffReader, entry: TiffEntry): boolean {
  const offset = valueOffset(reader, entry);
  const length = typeSize(entry.type) * entry.count;
  if (offset === undefined || length <= 0 || offset < 0 || offset + length > reader.bytes.length) {
    reader.truncated = true;
    return false;
  }
  return true;
}

function readUnsignedValues(reader: TiffReader, entry: TiffEntry, maximumCount: number): number[] {
  const result: number[] = [];
  const offset = valueOffset(reader, entry);
  if (offset === undefined) {
    return result;
  }
  const count = Math.min(entry.count, maximumCount);
  for (let index = 0; index < count; index += 1) {
    let value: number | undefined = undefined;
    if (entry.type === 1 || entry.type === 6 || entry.type === 7) {
      if (offset + index < reader.bytes.length) {
        value = reader.bytes[offset + index];
      } else {
        reader.truncated = true;
      }
    } else if (entry.type === 3 || entry.type === 8) {
      value = readUint16(reader, offset + index * 2);
    } else if (entry.type === 4 || entry.type === 9) {
      value = readUint32(reader, offset + index * 4);
    }
    if (value === undefined) {
      break;
    }
    result.push(value);
  }
  return result;
}

function readNumericValues(reader: TiffReader, entry: TiffEntry, maximumCount: number): number[] {
  if (entry.type !== 5 && entry.type !== 10) {
    return readUnsignedValues(reader, entry, maximumCount);
  }
  const result: number[] = [];
  const offset = valueOffset(reader, entry);
  if (offset === undefined) {
    return result;
  }
  const count = Math.min(entry.count, maximumCount);
  for (let index = 0; index < count; index += 1) {
    const numeratorRaw = readUint32(reader, offset + index * 8);
    const denominatorRaw = readUint32(reader, offset + index * 8 + 4);
    if (numeratorRaw === undefined || denominatorRaw === undefined || denominatorRaw === 0) {
      break;
    }
    let numerator = numeratorRaw;
    let denominator = denominatorRaw;
    if (entry.type === 10) {
      numerator = numeratorRaw >= 0x80000000 ? numeratorRaw - 0x100000000 : numeratorRaw;
      denominator = denominatorRaw >= 0x80000000 ? denominatorRaw - 0x100000000 : denominatorRaw;
      if (denominator === 0) {
        break;
      }
    }
    result.push(numerator / denominator);
  }
  return result;
}

function firstValue(reader: TiffReader, directory: TiffDirectory, tag: number): number | undefined {
  const entry = findEntry(directory, tag);
  if (entry === undefined) {
    return undefined;
  }
  const values = readUnsignedValues(reader, entry, 1);
  return values.length === 0 ? undefined : values[0];
}

function presentWithPayload(reader: TiffReader, directory: TiffDirectory, tag: number): boolean {
  const entry = findEntry(directory, tag);
  return entry !== undefined && entryPayloadAvailable(reader, entry);
}

function readSubIfdOffsets(reader: TiffReader, root: TiffDirectory): number[] {
  const entry = findEntry(root, TAG_SUB_IFDS);
  if (entry === undefined || entry.type !== 4 || entry.count > MAXIMUM_SUB_IFDS) {
    return [];
  }
  return readUnsignedValues(reader, entry, MAXIMUM_SUB_IFDS);
}

function formatDngVersion(values: number[]): string | undefined {
  if (values.length < 4 || values[0] === 0) {
    return undefined;
  }
  return `${values[0]}.${values[1]}.${values[2]}.${values[3]}`;
}

function formatCfaPattern(reader: TiffReader, directory: TiffDirectory): string | undefined {
  const repeatEntry = findEntry(directory, TAG_CFA_REPEAT_PATTERN_DIM);
  const patternEntry = findEntry(directory, TAG_CFA_PATTERN);
  if (repeatEntry === undefined || patternEntry === undefined) {
    return undefined;
  }
  const repeat = readUnsignedValues(reader, repeatEntry, 2);
  if (repeat.length !== 2 || repeat[0] <= 0 || repeat[1] <= 0 || repeat[0] * repeat[1] > 64) {
    return undefined;
  }
  const pattern = readUnsignedValues(reader, patternEntry, repeat[0] * repeat[1]);
  if (pattern.length !== repeat[0] * repeat[1]) {
    return undefined;
  }
  const names: string[] = ['R', 'G', 'B', 'C', 'M', 'Y', 'W'];
  let result = '';
  for (let index = 0; index < pattern.length; index += 1) {
    result += pattern[index] >= 0 && pattern[index] < names.length ? names[pattern[index]] : '?';
  }
  return result;
}

/**
 * 对 DNG TIFF 目录做只读、边界受限的证据探测，不解压像素，也不把标签存在等同于显影完成。
 * 目前支持 Classic TIFF；BigTIFF 或元数据落在读取前缀之外时明确返回不可验证状态。
 */
export function inspectDngSensorEvidence(bytes: Uint8Array): ParsedDngSensorEvidence {
  if (bytes.length < 8) {
    return emptyEvidence('TRUNCATED_METADATA', '文件头不足，无法验证 DNG 传感器目录');
  }
  const littleEndian = bytes[0] === 73 && bytes[1] === 73;
  const bigEndian = bytes[0] === 77 && bytes[1] === 77;
  if (!littleEndian && !bigEndian) {
    return emptyEvidence('NOT_DNG', '不是 TIFF/DNG 字节序标记');
  }
  const reader: TiffReader = { bytes, littleEndian, truncated: false };
  const magic = readUint16(reader, 2);
  if (magic !== TIFF_MAGIC_CLASSIC) {
    return emptyEvidence('UNSUPPORTED_CONTAINER', '当前证据探测仅支持 Classic TIFF DNG');
  }
  const rootOffset = readUint32(reader, 4);
  if (rootOffset === undefined) {
    return emptyEvidence('TRUNCATED_METADATA', 'DNG 根目录偏移不可读取');
  }
  const root = readDirectory(reader, rootOffset);
  if (root === undefined) {
    return emptyEvidence('TRUNCATED_METADATA', 'DNG 根目录不完整或超出安全范围');
  }
  const versionEntry = findEntry(root, TAG_DNG_VERSION);
  const version = versionEntry === undefined
    ? undefined
    : formatDngVersion(readUnsignedValues(reader, versionEntry, 4));
  if (version === undefined) {
    return emptyEvidence('NOT_DNG', 'TIFF 中没有可验证的 DNGVersion');
  }

  const directories: TiffDirectory[] = [root];
  const offsets = readSubIfdOffsets(reader, root);
  for (let index = 0; index < offsets.length; index += 1) {
    const directory = readDirectory(reader, offsets[index]);
    if (directory !== undefined) {
      directories.push(directory);
    }
  }

  let sensor: TiffDirectory | undefined = undefined;
  let sensorArea = 0;
  let linearRawPresent = false;
  for (let index = 0; index < directories.length; index += 1) {
    const directory = directories[index];
    const photometric = firstValue(reader, directory, TAG_PHOTOMETRIC);
    if (photometric === PHOTOMETRIC_LINEAR_RAW) {
      linearRawPresent = true;
    }
    if (photometric !== PHOTOMETRIC_CFA) {
      continue;
    }
    const width = firstValue(reader, directory, TAG_IMAGE_WIDTH) ?? 0;
    const height = firstValue(reader, directory, TAG_IMAGE_LENGTH) ?? 0;
    const area = width * height;
    if (area > sensorArea) {
      sensor = directory;
      sensorArea = area;
    }
  }

  if (sensor === undefined) {
    const status: ParsedDngSensorEvidenceStatus = reader.truncated
      ? 'TRUNCATED_METADATA'
      : (linearRawPresent ? 'UNSUPPORTED_SENSOR_LAYOUT' : 'MISSING_SENSOR_IFD');
    const reason = reader.truncated
      ? 'DNG 子目录或标签超出已读取的元数据前缀'
      : (linearRawPresent
        ? '文件包含 LinearRaw，但没有可验证的 Bayer/CFA 传感器平面'
        : '没有找到 PhotometricInterpretation=CFA 的传感器目录');
    const evidence = emptyEvidence(status, reason);
    evidence.version = version;
    evidence.nativeSensorDecoderRequired = linearRawPresent;
    return evidence;
  }

  const width = firstValue(reader, sensor, TAG_IMAGE_WIDTH);
  const height = firstValue(reader, sensor, TAG_IMAGE_LENGTH);
  const bits = firstValue(reader, sensor, TAG_BITS_PER_SAMPLE);
  const compression = firstValue(reader, sensor, TAG_COMPRESSION);
  const photometric = firstValue(reader, sensor, TAG_PHOTOMETRIC);
  const samples = firstValue(reader, sensor, TAG_SAMPLES_PER_PIXEL);
  const cfaPattern = formatCfaPattern(reader, sensor);
  const blackEntry = findEntry(sensor, TAG_BLACK_LEVEL) ?? findEntry(root, TAG_BLACK_LEVEL);
  const whiteEntry = findEntry(sensor, TAG_WHITE_LEVEL) ?? findEntry(root, TAG_WHITE_LEVEL);
  const blackLevels = blackEntry === undefined ? [] : readNumericValues(reader, blackEntry, 64);
  const whiteLevels = whiteEntry === undefined ? [] : readNumericValues(reader, whiteEntry, 64);
  let blackLevelMinimum: number | undefined = undefined;
  let whiteLevelMaximum: number | undefined = undefined;
  for (let index = 0; index < blackLevels.length; index += 1) {
    blackLevelMinimum = blackLevelMinimum === undefined
      ? blackLevels[index] : Math.min(blackLevelMinimum, blackLevels[index]);
  }
  for (let index = 0; index < whiteLevels.length; index += 1) {
    whiteLevelMaximum = whiteLevelMaximum === undefined
      ? whiteLevels[index] : Math.max(whiteLevelMaximum, whiteLevels[index]);
  }
  const blackLevelPresent = blackLevelMinimum !== undefined && blackLevelMinimum >= 0;
  const whiteLevelPresent = whiteLevelMaximum !== undefined && whiteLevelMaximum > 0 &&
    (blackLevelMinimum === undefined || whiteLevelMaximum > blackLevelMinimum);
  const colorMatrixPresent = presentWithPayload(reader, root, TAG_COLOR_MATRIX_1) ||
    presentWithPayload(reader, root, TAG_COLOR_MATRIX_2);
  const asShotNeutralPresent = presentWithPayload(reader, root, TAG_AS_SHOT_NEUTRAL);
  const missing: string[] = [];
  if (width === undefined || height === undefined || width <= 0 || height <= 0) {
    missing.push('有效尺寸');
  }
  if (bits === undefined || bits < 10 || bits > 16) {
    missing.push('可信 BitsPerSample');
  }
  if (compression !== 1 && compression !== 7) {
    missing.push('受控 RAW 压缩（None/JPEG Lossless）');
  }
  if (samples !== 1) {
    missing.push('单通道 CFA');
  }
  const supportedBayerPatterns: string[] = ['RGGB', 'BGGR', 'GRBG', 'GBRG'];
  if (cfaPattern === undefined || supportedBayerPatterns.indexOf(cfaPattern) < 0) {
    missing.push('CFA 排列');
  }
  if (!blackLevelPresent) {
    missing.push('黑场');
  }
  if (!whiteLevelPresent) {
    missing.push('白场');
  }
  if (!colorMatrixPresent) {
    missing.push('相机色彩矩阵');
  }
  if (!asShotNeutralPresent) {
    missing.push('拍摄白平衡');
  }
  if (reader.truncated) {
    missing.push('完整标签载荷');
  }
  const complete = missing.length === 0;
  return {
    status: complete ? 'COMPLETE_METADATA' : (reader.truncated
      ? 'TRUNCATED_METADATA' : 'UNSUPPORTED_SENSOR_LAYOUT'),
    version,
    sensorWidth: width,
    sensorHeight: height,
    sensorBitsPerSample: bits,
    compression,
    photometricInterpretation: photometric,
    cfaPattern,
    blackLevelMinimum,
    whiteLevelMaximum,
    blackLevelPresent,
    whiteLevelPresent,
    colorMatrixPresent,
    asShotNeutralPresent,
    nativeSensorDecoderRequired: true,
    reason: complete
      ? '已验证 DNG 传感器目录及关键显影标签；RAW 像素由 LibRaw Native 引擎消费，ImageKit 不作为传感器解码信任根'
      : `DNG 传感器证据不完整：${missing.join('、')}`
  };
}

export function nonDngSensorEvidence(): ParsedDngSensorEvidence {
  return emptyEvidence('NOT_DNG', '非 DNG 文件不执行 TIFF 传感器标签探测');
}

export function uninspectedDngSensorEvidence(reason: string): ParsedDngSensorEvidence {
  return emptyEvidence('NOT_INSPECTED', reason);
}
