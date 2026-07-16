interface IccTagPayload {
  signature: string;
  bytes: Uint8Array;
  offset: number;
}

function align4(value: number): number {
  return Math.ceil(value / 4) * 4;
}

function writeSignature(bytes: Uint8Array, offset: number, value: string): void {
  if (value.length !== 4) {
    throw new RangeError('ICC signature must contain exactly four ASCII characters');
  }
  for (let index = 0; index < 4; index += 1) {
    bytes[offset + index] = value.charCodeAt(index);
  }
}

function fixed16(value: number): number {
  return Math.round(value * 65_536);
}

function xyzPayload(x: number, y: number, z: number): Uint8Array {
  const buffer = new ArrayBuffer(20);
  const bytes = new Uint8Array(buffer);
  const view = new DataView(buffer);
  writeSignature(bytes, 0, 'XYZ ');
  view.setInt32(8, fixed16(x), false);
  view.setInt32(12, fixed16(y), false);
  view.setInt32(16, fixed16(z), false);
  return bytes;
}

function srgbCurvePayload(): Uint8Array {
  const sampleCount = 256;
  const buffer = new ArrayBuffer(12 + sampleCount * 2);
  const bytes = new Uint8Array(buffer);
  const view = new DataView(buffer);
  writeSignature(bytes, 0, 'curv');
  view.setUint32(8, sampleCount, false);
  for (let index = 0; index < sampleCount; index += 1) {
    const encoded = index / (sampleCount - 1);
    const linear = encoded <= 0.04045
      ? encoded / 12.92
      : Math.pow((encoded + 0.055) / 1.055, 2.4);
    view.setUint16(12 + index * 2, Math.round(linear * 65_535), false);
  }
  return bytes;
}

function descriptionPayload(value: string): Uint8Array {
  const asciiCount = value.length + 1;
  const buffer = new ArrayBuffer(12 + asciiCount + 4 + 4 + 2 + 1 + 67);
  const bytes = new Uint8Array(buffer);
  const view = new DataView(buffer);
  writeSignature(bytes, 0, 'desc');
  view.setUint32(8, asciiCount, false);
  for (let index = 0; index < value.length; index += 1) {
    bytes[12 + index] = value.charCodeAt(index);
  }
  bytes[12 + value.length] = 0;
  // Unicode language/count、ScriptCode 和 Mac 描述均为 0；ASCII 描述为权威值。
  return bytes;
}

/**
 * 生成最小、确定性的 ICC v2 sRGB 显示 profile。矩阵已经 Bradford 适配到 D50，
 * TRC 使用 256 点 sRGB 传递曲线，供自研 TIFF 编码器写入 ICCProfile(34675) 标签。
 */
export function createSrgbIccProfile(): Uint8Array {
  const curve = srgbCurvePayload();
  const tags: IccTagPayload[] = [
    { signature: 'desc', bytes: descriptionPayload('Lumen sRGB'), offset: 0 },
    { signature: 'wtpt', bytes: xyzPayload(0.9642, 1, 0.8249), offset: 0 },
    { signature: 'rXYZ', bytes: xyzPayload(0.4360747, 0.2225045, 0.0139322), offset: 0 },
    { signature: 'gXYZ', bytes: xyzPayload(0.3850649, 0.7168786, 0.0971045), offset: 0 },
    { signature: 'bXYZ', bytes: xyzPayload(0.1430804, 0.0606169, 0.7141733), offset: 0 },
    { signature: 'rTRC', bytes: curve, offset: 0 },
    { signature: 'gTRC', bytes: curve, offset: 0 },
    { signature: 'bTRC', bytes: curve, offset: 0 }
  ];
  const tagTableSize = 4 + tags.length * 12;
  let nextOffset = align4(128 + tagTableSize);
  for (let index = 0; index < tags.length; index += 1) {
    tags[index].offset = nextOffset;
    nextOffset = align4(nextOffset + tags[index].bytes.length);
  }
  const profile = new Uint8Array(nextOffset);
  const view = new DataView(profile.buffer);
  view.setUint32(0, profile.length, false);
  view.setUint32(8, 0x02100000, false);
  writeSignature(profile, 12, 'mntr');
  writeSignature(profile, 16, 'RGB ');
  writeSignature(profile, 20, 'XYZ ');
  view.setUint16(24, 2026, false);
  view.setUint16(26, 1, false);
  view.setUint16(28, 1, false);
  view.setUint16(30, 0, false);
  view.setUint16(32, 0, false);
  view.setUint16(34, 0, false);
  writeSignature(profile, 36, 'acsp');
  writeSignature(profile, 40, 'APPL');
  view.setUint32(64, 0, false);
  view.setInt32(68, fixed16(0.9642), false);
  view.setInt32(72, fixed16(1), false);
  view.setInt32(76, fixed16(0.8249), false);
  writeSignature(profile, 80, 'LMN ');
  view.setUint32(128, tags.length, false);
  for (let index = 0; index < tags.length; index += 1) {
    const tableOffset = 132 + index * 12;
    writeSignature(profile, tableOffset, tags[index].signature);
    view.setUint32(tableOffset + 4, tags[index].offset, false);
    view.setUint32(tableOffset + 8, tags[index].bytes.length, false);
    profile.set(tags[index].bytes, tags[index].offset);
  }
  return profile;
}
