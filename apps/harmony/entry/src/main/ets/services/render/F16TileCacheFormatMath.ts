export const F16_TILE_CACHE_FORMAT_VERSION: number = 1;
export const F16_TILE_CACHE_MAXIMUM_EDGE: number = 512;
export const F16_TILE_CACHE_MAXIMUM_IDENTITY_CHARS: number = 16_384;

const MAGIC = 0x4C463136; // "LF16"
const HEADER_BYTES = 28;
const CHANNELS = 4;

export interface DecodedF16TileCacheEntry {
  identity: string;
  width: number;
  height: number;
  pixels: Uint16Array;
}

/** 单文件格式同时保存完整身份与校验和；文件名哈希碰撞只能变成 miss，不能误命中。 */
export function encodeF16TileCacheEntry(identity: string, width: number, height: number,
  pixels: Uint16Array): ArrayBuffer {
  assertEntry(identity, width, height, pixels.length);
  const identityBytes = identity.length * 2;
  const totalBytes = HEADER_BYTES + identityBytes + pixels.length * 2;
  const buffer = new ArrayBuffer(totalBytes);
  const view = new DataView(buffer);
  view.setUint32(0, MAGIC, true);
  view.setUint16(4, F16_TILE_CACHE_FORMAT_VERSION, true);
  view.setUint16(6, 0, true);
  view.setUint32(8, width, true);
  view.setUint32(12, height, true);
  view.setUint32(16, identity.length, true);
  view.setUint32(20, pixels.length, true);
  let offset = HEADER_BYTES;
  for (let index = 0; index < identity.length; index += 1) {
    view.setUint16(offset, identity.charCodeAt(index), true);
    offset += 2;
  }
  for (let index = 0; index < pixels.length; index += 1) {
    view.setUint16(offset, pixels[index], true);
    offset += 2;
  }
  view.setUint32(24, entryChecksum(identity, width, height, pixels), true);
  return buffer;
}

export function decodeF16TileCacheEntry(buffer: ArrayBuffer,
  expectedIdentity?: string, expectedWidth?: number, expectedHeight?: number): DecodedF16TileCacheEntry {
  if (buffer.byteLength < HEADER_BYTES) throw new Error('F16 tile 缓存头不完整');
  const view = new DataView(buffer);
  const magic = view.getUint32(0, true);
  const version = view.getUint16(4, true);
  const width = view.getUint32(8, true);
  const height = view.getUint32(12, true);
  const identityLength = view.getUint32(16, true);
  const wordCount = view.getUint32(20, true);
  const checksum = view.getUint32(24, true);
  if (magic !== MAGIC || version !== F16_TILE_CACHE_FORMAT_VERSION ||
    identityLength === 0 || identityLength > F16_TILE_CACHE_MAXIMUM_IDENTITY_CHARS) {
    throw new Error('F16 tile 缓存格式或版本无效');
  }
  const expectedBytes = HEADER_BYTES + identityLength * 2 + wordCount * 2;
  if (!Number.isSafeInteger(expectedBytes) || expectedBytes !== buffer.byteLength) {
    throw new Error('F16 tile 缓存长度无效');
  }
  assertDimensions(width, height, wordCount);
  let offset = HEADER_BYTES;
  let identity = '';
  for (let index = 0; index < identityLength; index += 1) {
    identity += String.fromCharCode(view.getUint16(offset, true));
    offset += 2;
  }
  const pixels = new Uint16Array(wordCount);
  for (let index = 0; index < wordCount; index += 1) {
    pixels[index] = view.getUint16(offset, true);
    offset += 2;
  }
  if (entryChecksum(identity, width, height, pixels) !== checksum) {
    throw new Error('F16 tile 缓存校验失败');
  }
  if ((expectedIdentity !== undefined && identity !== expectedIdentity) ||
    (expectedWidth !== undefined && width !== expectedWidth) ||
    (expectedHeight !== undefined && height !== expectedHeight)) {
    throw new Error('F16 tile 缓存身份或尺寸不匹配');
  }
  return { identity, width, height, pixels };
}

/** 两组独立 32-bit 散列仅用于安全文件名；真实命中仍核对文件内完整身份。 */
export function f16TileCacheFileStem(identity: string): string {
  assertIdentity(identity);
  const first = hashIdentity(identity, 0x811C9DC5);
  const second = hashIdentity(identity, 0x9E3779B9);
  return `${hex32(first)}${hex32(second)}-${identity.length}`;
}

function assertEntry(identity: string, width: number, height: number, wordCount: number): void {
  assertIdentity(identity);
  assertDimensions(width, height, wordCount);
}

function assertIdentity(identity: string): void {
  if (identity.length === 0 || identity.length > F16_TILE_CACHE_MAXIMUM_IDENTITY_CHARS) {
    throw new Error('F16 tile 缓存身份无效');
  }
}

function assertDimensions(width: number, height: number, wordCount: number): void {
  const pixels = width * height;
  if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0 ||
    width > F16_TILE_CACHE_MAXIMUM_EDGE || height > F16_TILE_CACHE_MAXIMUM_EDGE ||
    !Number.isSafeInteger(pixels) || wordCount !== pixels * CHANNELS) {
    throw new Error('F16 tile 缓存尺寸无效');
  }
}

function entryChecksum(identity: string, width: number, height: number, pixels: Uint16Array): number {
  let hash = 0x811C9DC5;
  hash = updateWord(hash, width & 0xFFFF);
  hash = updateWord(hash, Math.floor(width / 65536));
  hash = updateWord(hash, height & 0xFFFF);
  hash = updateWord(hash, Math.floor(height / 65536));
  for (let index = 0; index < identity.length; index += 1) {
    hash = updateWord(hash, identity.charCodeAt(index));
  }
  for (let index = 0; index < pixels.length; index += 1) hash = updateWord(hash, pixels[index]);
  return hash >>> 0;
}

function hashIdentity(identity: string, seed: number): number {
  let hash = seed >>> 0;
  for (let index = 0; index < identity.length; index += 1) {
    hash = updateWord(hash, identity.charCodeAt(index));
  }
  return hash >>> 0;
}

function updateWord(hash: number, value: number): number {
  let updated = hash ^ (value & 0xFF);
  updated = Math.imul(updated, 0x01000193);
  updated ^= (value >>> 8) & 0xFF;
  return Math.imul(updated, 0x01000193) >>> 0;
}

function hex32(value: number): string {
  return (value >>> 0).toString(16).padStart(8, '0');
}
