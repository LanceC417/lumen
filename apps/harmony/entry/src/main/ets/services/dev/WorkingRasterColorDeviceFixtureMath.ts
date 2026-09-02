export const REC2020_FIXTURE_WIDTH: number = 4;
export const REC2020_FIXTURE_HEIGHT: number = 1;
export const REC2020_FIXTURE_SRGB_TOLERANCE: number = 6;
export const REC2020_FIXTURE_RELABEL_MINIMUM_DELTA: number = 20;
export const REC2020_FIXTURE_ICC_OFFSET: number = 186;
export const REC2020_FIXTURE_ICC_LENGTH: number = 496;
export const REC2020_FIXTURE_PIXEL_OFFSET: number = 682;

export const REC2020_FIXTURE_LINEAR_RGB: number[][] = [
  [0.18, 0.18, 0.18],
  [0.25, 0.15, 0.12],
  [0.12, 0.25, 0.15],
  [0.12, 0.16, 0.30]
];

// 仓库权威 Rec.2020→sRGB 矩阵 + IEC 61966-2-1 OETF 的离线预计算值。
export const REC2020_FIXTURE_EXPECTED_SRGB_RGBA: number[] = [
  118, 118, 118, 255,
  153, 104, 95, 255,
  57, 141, 105, 255,
  82, 113, 153, 255
];

// 同一 RGB16 数值被直接量化为 8-bit 的近似结果；只换标签会靠近这一组。
export const REC2020_FIXTURE_RELABELLED_RGBA: number[] = [
  46, 46, 46, 255,
  64, 38, 31, 255,
  31, 64, 38, 255,
  31, 41, 77, 255
];

export interface WorkingRasterColorDeviceEvidence {
  width: number;
  height: number;
  expectedSrgbRgba: number[];
  actualSrgbRgba: number[];
  maximumExpectedDelta: number;
  minimumRgbDeltaFromRelabelledSource: number;
  sourceUnchanged: boolean;
  tolerance: number;
}

/**
 * 构造 4×1 RGB16 TIFF。ICC 头、tag 表和 XYZ 色度值与固定 LibRaw 0.22.2
 * `Rec. 2020 gamma 1 toe slope 1` 输出一致，不经设备编码器生成。
 */
export function createRec2020LinearTiffFixture(orientation: number = 1): Uint8Array {
  if (orientation !== 1 && orientation !== 3 && orientation !== 6 && orientation !== 8) {
    throw new Error('Rec.2020 设备夹具只支持 EXIF 方向 1、3、6、8');
  }
  const bytes = new Uint8Array(REC2020_FIXTURE_PIXEL_OFFSET + REC2020_FIXTURE_WIDTH * 3 * 2);
  const view = new DataView(bytes.buffer);
  bytes[0] = 0x49;
  bytes[1] = 0x49;
  view.setUint16(2, 42, true);
  view.setUint32(4, 8, true);
  const entries: number[][] = [
    [256, 4, 1, REC2020_FIXTURE_WIDTH], [257, 4, 1, REC2020_FIXTURE_HEIGHT],
    [258, 3, 3, 158], [259, 3, 1, 1], [262, 3, 1, 2],
    [273, 4, 1, REC2020_FIXTURE_PIXEL_OFFSET], [274, 3, 1, orientation], [277, 3, 1, 3],
    [278, 4, 1, REC2020_FIXTURE_HEIGHT], [279, 4, 1, REC2020_FIXTURE_WIDTH * 3 * 2],
    [284, 3, 1, 1], [339, 3, 3, 166],
    [34675, 7, REC2020_FIXTURE_ICC_LENGTH, REC2020_FIXTURE_ICC_OFFSET]
  ];
  view.setUint16(8, entries.length, true);
  for (let index = 0; index < entries.length; index += 1) {
    const offset = 10 + index * 12;
    view.setUint16(offset, entries[index][0], true);
    view.setUint16(offset + 2, entries[index][1], true);
    view.setUint32(offset + 4, entries[index][2], true);
    if (entries[index][1] === 3 && entries[index][2] === 1) {
      view.setUint16(offset + 8, entries[index][3], true);
    } else {
      view.setUint32(offset + 8, entries[index][3], true);
    }
  }
  view.setUint16(170, 16, true);
  view.setUint16(172, 16, true);
  view.setUint16(174, 16, true);
  view.setUint16(178, 1, true);
  view.setUint16(180, 1, true);
  view.setUint16(182, 1, true);
  writeLibRawRec2020Icc(bytes, REC2020_FIXTURE_ICC_OFFSET);
  for (let pixel = 0; pixel < REC2020_FIXTURE_LINEAR_RGB.length; pixel += 1) {
    for (let channel = 0; channel < 3; channel += 1) {
      view.setUint16(REC2020_FIXTURE_PIXEL_OFFSET + (pixel * 3 + channel) * 2,
        Math.round(REC2020_FIXTURE_LINEAR_RGB[pixel][channel] * 65535), true);
    }
  }
  return bytes;
}

export function verifyRec2020LinearToSrgbFixture(actual: Uint8Array, width: number,
  height: number, sourceUnchanged: boolean): WorkingRasterColorDeviceEvidence {
  if (width !== REC2020_FIXTURE_WIDTH || height !== REC2020_FIXTURE_HEIGHT ||
    actual.length !== REC2020_FIXTURE_EXPECTED_SRGB_RGBA.length) {
    throw new Error(`Rec.2020 设备夹具尺寸错误：${width} × ${height} / ${actual.length} bytes`);
  }
  if (!sourceUnchanged) throw new Error('ImageKit 色彩转换改写了 Rec.2020 源 TIFF');
  const configuredMargin = minimumRgbDelta(
    REC2020_FIXTURE_EXPECTED_SRGB_RGBA, REC2020_FIXTURE_RELABELLED_RGBA
  );
  const requiredMargin = REC2020_FIXTURE_SRGB_TOLERANCE + REC2020_FIXTURE_RELABEL_MINIMUM_DELTA;
  if (configuredMargin < requiredMargin) {
    throw new Error(`Rec.2020 设备夹具判据不可满足：设计间距 ${configuredMargin} < ${requiredMargin}`);
  }
  let maximumExpectedDelta = 0;
  let minimumRelabelDelta = 255;
  for (let index = 0; index < actual.length; index += 1) {
    if (index % 4 === 3) {
      if (actual[index] !== 255) throw new Error('ImageKit 色彩转换改变了不透明 alpha');
      continue;
    }
    maximumExpectedDelta = Math.max(maximumExpectedDelta,
      Math.abs(actual[index] - REC2020_FIXTURE_EXPECTED_SRGB_RGBA[index]));
    minimumRelabelDelta = Math.min(minimumRelabelDelta,
      Math.abs(actual[index] - REC2020_FIXTURE_RELABELLED_RGBA[index]));
  }
  if (maximumExpectedDelta > REC2020_FIXTURE_SRGB_TOLERANCE) {
    throw new Error(
      `ImageKit Rec.2020→sRGB 像素转换失败：最大码值差 ${maximumExpectedDelta} > ` +
      `${REC2020_FIXTURE_SRGB_TOLERANCE}`
    );
  }
  if (minimumRelabelDelta < REC2020_FIXTURE_RELABEL_MINIMUM_DELTA) {
    throw new Error(`ImageKit 结果未与“只换 sRGB 标签”失败模式分离：${minimumRelabelDelta}`);
  }
  return {
    width,
    height,
    expectedSrgbRgba: REC2020_FIXTURE_EXPECTED_SRGB_RGBA.slice(),
    actualSrgbRgba: Array.from(actual),
    maximumExpectedDelta,
    minimumRgbDeltaFromRelabelledSource: minimumRelabelDelta,
    sourceUnchanged,
    tolerance: REC2020_FIXTURE_SRGB_TOLERANCE
  };
}

function minimumRgbDelta(left: number[], right: number[]): number {
  let minimum = 255;
  for (let index = 0; index < left.length; index += 1) {
    if (index % 4 !== 3) minimum = Math.min(minimum, Math.abs(left[index] - right[index]));
  }
  return minimum;
}

function writeLibRawRec2020Icc(bytes: Uint8Array, offset: number): void {
  const view = new DataView(bytes.buffer);
  const words: number[][] = [
    [0, REC2020_FIXTURE_ICC_LENGTH], [8, 0x02100000], [12, 0x6d6e7472],
    [16, 0x52474220], [20, 0x58595a20], [36, 0x61637370], [48, 0x6e6f6e65],
    [68, 0x0000f6d6], [72, 0x00010000], [76, 0x0000d32d], [128, 10]
  ];
  for (let index = 0; index < words.length; index += 1) {
    view.setUint32(offset + words[index][0], words[index][1], false);
  }
  const tags: number[][] = [
    [0x63707274, 252, 36], [0x64657363, 288, 60], [0x77747074, 348, 20],
    [0x626b7074, 368, 20], [0x72545243, 388, 14], [0x67545243, 404, 14],
    [0x62545243, 420, 14], [0x7258595a, 436, 20], [0x6758595a, 456, 20],
    [0x6258595a, 476, 20]
  ];
  for (let index = 0; index < tags.length; index += 1) {
    const tagOffset = offset + 132 + index * 12;
    view.setUint32(tagOffset, tags[index][0], false);
    view.setUint32(tagOffset + 4, tags[index][1], false);
    view.setUint32(tagOffset + 8, tags[index][2], false);
  }
  writeAscii(bytes, offset + 252, 'text');
  writeAscii(bytes, offset + 260, 'auto-generated by dcraw');
  writeAscii(bytes, offset + 288, 'desc');
  view.setUint32(offset + 296, 30, false);
  writeAscii(bytes, offset + 300, 'Rec. 2020 gamma 1 toe slope 1');
  writeXyz(view, offset + 348, [0x0000f351, 0x00010000, 0x000116cc]);
  writeXyz(view, offset + 368, [0, 0, 0]);
  writeCurve(view, offset + 388);
  writeCurve(view, offset + 404);
  writeCurve(view, offset + 420);
  writeXyz(view, offset + 436, [0x0000ac6a, 0x0000476f, 0xffffff82]);
  writeXyz(view, offset + 456, [0x00002a68, 0x0000ace3, 0x000007ad]);
  writeXyz(view, offset + 476, [0x00002005, 0x00000bae, 0x0000cc08]);
}

function writeCurve(view: DataView, offset: number): void {
  view.setUint32(offset, 0x63757276, false);
  view.setUint32(offset + 8, 1, false);
  view.setUint16(offset + 12, 0x0100, false);
}

function writeXyz(view: DataView, offset: number, values: number[]): void {
  view.setUint32(offset, 0x58595a20, false);
  for (let index = 0; index < 3; index += 1) view.setUint32(offset + 8 + index * 4, values[index], false);
}

function writeAscii(bytes: Uint8Array, offset: number, value: string): void {
  for (let index = 0; index < value.length; index += 1) bytes[offset + index] = value.charCodeAt(index);
}
