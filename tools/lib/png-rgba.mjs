import { readFile } from 'node:fs/promises';
import { inflateSync } from 'node:zlib';

const SIGNATURE = Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]);

/** 读取不交错的 8/16-bit PNG 并规范为 RGBA8；拒绝隐式色彩空间猜测。 */
export async function readPngRgba8(path) {
  const bytes = await readFile(path);
  if (!bytes.subarray(0, 8).equals(SIGNATURE)) throw new Error('文件不是 PNG');
  let offset = 8;
  let header;
  const dataChunks = [];
  let palette;
  let transparency;
  while (offset + 12 <= bytes.length) {
    const length = bytes.readUInt32BE(offset);
    const type = bytes.toString('ascii', offset + 4, offset + 8);
    const dataStart = offset + 8;
    const dataEnd = dataStart + length;
    if (dataEnd + 4 > bytes.length) throw new Error('PNG 数据块越界');
    const data = bytes.subarray(dataStart, dataEnd);
    verifyCrc(type, data, bytes.readUInt32BE(dataEnd));
    if (type === 'IHDR') header = parseHeader(data);
    else if (type === 'IDAT') dataChunks.push(data);
    else if (type === 'PLTE') palette = Buffer.from(data);
    else if (type === 'tRNS') transparency = Buffer.from(data);
    else if (type === 'IEND') break;
    offset = dataEnd + 4;
  }
  if (header === undefined || dataChunks.length === 0) throw new Error('PNG 缺少 IHDR 或 IDAT');
  const { width, height, bitDepth, colorType, interlace } = header;
  if (interlace !== 0) throw new Error('画质工具暂不接受 Adam7 交错 PNG，请导出不交错样片');
  const channels = channelsFor(colorType);
  if (![8, 16].includes(bitDepth) || (colorType === 3 && bitDepth !== 8)) {
    throw new Error(`不支持的 PNG 位深/颜色类型：${bitDepth}/${colorType}`);
  }
  if (colorType === 3 && (palette === undefined || palette.length % 3 !== 0)) {
    throw new Error('索引 PNG 缺少有效调色板');
  }
  const bytesPerSample = bitDepth / 8;
  const bytesPerPixel = channels * bytesPerSample;
  const rowBytes = width * bytesPerPixel;
  const inflated = inflateSync(Buffer.concat(dataChunks));
  if (inflated.length !== height * (rowBytes + 1)) throw new Error('PNG 解压尺寸与 IHDR 不一致');
  const scanlines = unfilter(inflated, width, height, rowBytes, bytesPerPixel);
  const rgba = new Uint8Array(width * height * 4);
  for (let pixel = 0; pixel < width * height; pixel += 1) {
    const sourceOffset = pixel * bytesPerPixel;
    const targetOffset = pixel * 4;
    const sample = (channel) => bitDepth === 8
      ? scanlines[sourceOffset + channel]
      : Math.round(scanlines.readUInt16BE(sourceOffset + channel * 2) / 257);
    if (colorType === 0) {
      rgba[targetOffset] = sample(0);
      rgba[targetOffset + 1] = sample(0);
      rgba[targetOffset + 2] = sample(0);
      rgba[targetOffset + 3] = 255;
    } else if (colorType === 2) {
      rgba.set([sample(0), sample(1), sample(2), 255], targetOffset);
    } else if (colorType === 3) {
      const index = sample(0);
      if (index * 3 + 2 >= palette.length) throw new Error('PNG 调色板索引越界');
      rgba.set([
        palette[index * 3], palette[index * 3 + 1], palette[index * 3 + 2],
        transparency?.[index] ?? 255
      ], targetOffset);
    } else if (colorType === 4) {
      rgba.set([sample(0), sample(0), sample(0), sample(1)], targetOffset);
    } else {
      rgba.set([sample(0), sample(1), sample(2), sample(3)], targetOffset);
    }
  }
  return { width, height, bitDepth, colorType, rgba };
}

function parseHeader(data) {
  if (data.length !== 13) throw new Error('PNG IHDR 长度无效');
  const width = data.readUInt32BE(0);
  const height = data.readUInt32BE(4);
  if (width < 1 || height < 1 || width * height > 300_000_000) throw new Error('PNG 尺寸无效或过大');
  if (data[10] !== 0 || data[11] !== 0) throw new Error('PNG 压缩或滤波方法不受支持');
  return { width, height, bitDepth: data[8], colorType: data[9], interlace: data[12] };
}

function channelsFor(colorType) {
  const channels = { 0: 1, 2: 3, 3: 1, 4: 2, 6: 4 }[colorType];
  if (channels === undefined) throw new Error(`不支持的 PNG 颜色类型：${colorType}`);
  return channels;
}

function unfilter(inflated, width, height, rowBytes, bytesPerPixel) {
  const output = Buffer.allocUnsafe(width * height * bytesPerPixel);
  for (let row = 0; row < height; row += 1) {
    const inputStart = row * (rowBytes + 1);
    const filter = inflated[inputStart];
    if (filter > 4) throw new Error(`PNG 未知滤波器：${filter}`);
    const outputStart = row * rowBytes;
    for (let column = 0; column < rowBytes; column += 1) {
      const raw = inflated[inputStart + 1 + column];
      const left = column >= bytesPerPixel ? output[outputStart + column - bytesPerPixel] : 0;
      const up = row > 0 ? output[outputStart + column - rowBytes] : 0;
      const upLeft = row > 0 && column >= bytesPerPixel
        ? output[outputStart + column - rowBytes - bytesPerPixel] : 0;
      let predictor = 0;
      if (filter === 1) predictor = left;
      else if (filter === 2) predictor = up;
      else if (filter === 3) predictor = Math.floor((left + up) / 2);
      else if (filter === 4) predictor = paeth(left, up, upLeft);
      output[outputStart + column] = (raw + predictor) & 0xff;
    }
  }
  return output;
}

function paeth(left, up, upLeft) {
  const estimate = left + up - upLeft;
  const leftDistance = Math.abs(estimate - left);
  const upDistance = Math.abs(estimate - up);
  const diagonalDistance = Math.abs(estimate - upLeft);
  if (leftDistance <= upDistance && leftDistance <= diagonalDistance) return left;
  return upDistance <= diagonalDistance ? up : upLeft;
}

function verifyCrc(type, data, expected) {
  let crc = 0xffffffff;
  const payload = Buffer.concat([Buffer.from(type, 'ascii'), data]);
  for (const byte of payload) {
    crc ^= byte;
    for (let bit = 0; bit < 8; bit += 1) {
      crc = (crc >>> 1) ^ ((crc & 1) === 1 ? 0xedb88320 : 0);
    }
  }
  if (((crc ^ 0xffffffff) >>> 0) !== expected) throw new Error(`PNG ${type} 数据块 CRC 无效`);
}
