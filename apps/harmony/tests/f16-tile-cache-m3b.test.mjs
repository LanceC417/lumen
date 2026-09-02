import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import { production } from './helpers/data-safety-production.mjs';
import {
  decodeF16TileCacheEntry,
  encodeF16TileCacheEntry,
  f16TileCacheFileStem
} from '../entry/src/main/ets/services/render/F16TileCacheFormatMath.ts';
import { floatToHalf } from '../entry/src/main/ets/services/render/WorkingColorSpaceMath.ts';

function binaryDisk() {
  const files = new Map(), directories = new Set(['/cache']), handles = new Map(), events = [];
  const reportedSizes = new Map();
  let nextFd = 0, partialWrite = false, listFailure = false;
  const pathFor = fd => handles.get(fd);
  const fileIo = {
    OpenMode: { READ_ONLY: 1, READ_WRITE: 2, CREATE: 4, TRUNC: 8 },
    accessSync: path => files.has(path) || directories.has(path),
    mkdirSync(path) { directories.add(path); events.push(['mkdir', path]); },
    listFileSync(path) {
      if (listFailure) throw new Error('list failed');
      return [...files.keys()].filter(candidate => candidate.startsWith(`${path}/`) &&
        !candidate.slice(path.length + 1).includes('/')).map(candidate => candidate.slice(path.length + 1));
    },
    statSync(path) { return { size: reportedSizes.get(path) ?? files.get(path)?.byteLength ?? 0 }; },
    openSync(path, mode) {
      if ((mode & 8) !== 0 || !files.has(path)) files.set(path, new Uint8Array());
      const fd = ++nextFd; handles.set(fd, path); events.push(['open', path]); return { fd };
    },
    writeSync(fd, buffer) {
      const source = new Uint8Array(buffer);
      const length = partialWrite ? Math.max(0, source.length - 1) : source.length;
      files.set(pathFor(fd), source.slice(0, length)); events.push(['write', pathFor(fd), length]);
      return length;
    },
    readSync(fd, buffer) {
      const source = files.get(pathFor(fd));
      new Uint8Array(buffer).set(source); events.push(['read', pathFor(fd), source.length]);
      return source.length;
    },
    fsyncSync(fd) { events.push(['fsync', pathFor(fd)]); },
    closeSync(file) { events.push(['close', pathFor(file.fd)]); handles.delete(file.fd); },
    moveFileSync(from, to) {
      if (!files.has(from)) throw new Error('missing temporary');
      files.set(to, files.get(from)); files.delete(from); events.push(['move', from, to]);
    },
    unlinkSync(path) { files.delete(path); events.push(['unlink', path]); }
  };
  let uuid = 0;
  const util = { generateRandomUUID: () => `00000000-0000-0000-0000-${(++uuid).toString().padStart(12, '0')}` };
  const Service = production('services/render/F16TileCacheService.ets', 'F16TileCacheService', {
    fileIo, util, decodeF16TileCacheEntry, encodeF16TileCacheEntry, f16TileCacheFileStem
  });
  return { Service, fileIo, files, directories, handles, events, reportedSizes,
    context: { cacheDir: '/cache' }, setPartialWrite: value => { partialWrite = value; },
    setListFailure: value => { listFailure = value; } };
}

function pixels(width, height) {
  return Uint16Array.from({ length: width * height * 4 }, (_, index) =>
    floatToHalf(((index * 17) % 101) / 37 - (index % 11 === 0 ? 0.2 : 0)));
}

describe('M3B persistent F16 tile cache', () => {
  test('single-file format round-trips Unicode identity and rejects corruption or wrong identity', () => {
    const identity = '项目|源图🌄|tile=0,0,13,11';
    const source = pixels(13, 11);
    const encoded = encodeF16TileCacheEntry(identity, 13, 11, source);
    const decoded = decodeF16TileCacheEntry(encoded, identity, 13, 11);
    assert.deepEqual(decoded.pixels, source);
    assert.match(f16TileCacheFileStem(identity), /^[0-9a-f]{16}-[0-9]+$/);
    assert.throws(() => decodeF16TileCacheEntry(encoded, `${identity}-other`, 13, 11), /身份/);
    const corrupted = encoded.slice(0);
    new Uint8Array(corrupted)[corrupted.byteLength - 1] ^= 0x40;
    assert.throws(() => decodeF16TileCacheEntry(corrupted, identity, 13, 11), /校验/);
  });

  test('write fsyncs and atomically publishes; read verifies the full embedded identity', () => {
    const f = binaryDisk(), identity = 'source|recipe|tile=0,0,8,7', source = pixels(8, 7);
    f.Service.write(f.context, identity, 8, 7, source);
    const order = f.events.map(event => event[0]);
    assert.ok(order.indexOf('write') < order.indexOf('fsync'));
    assert.ok(order.indexOf('fsync') < order.indexOf('close'));
    assert.ok(order.indexOf('close') < order.indexOf('move'));
    const result = f.Service.read(f.context, identity, 8, 7);
    assert.equal(result.status, 'HIT');
    assert.deepEqual(result.pixels, source);
    assert.equal(f.handles.size, 0);
  });

  test('partial writes and cancellation never publish; corrupt entries are evicted with explicit status', () => {
    const identity = 'source|recipe|tile=8,0,8,7', source = pixels(8, 7);
    const partial = binaryDisk(); partial.setPartialWrite(true);
    assert.throws(() => partial.Service.write(partial.context, identity, 8, 7, source), /完整写入/);
    assert.equal([...partial.files.keys()].some(path => path.endsWith('.tile')), false);
    assert.equal(partial.handles.size, 0);

    const cancelled = binaryDisk(); let reads = 0;
    const signal = { get cancelled() { reads += 1; return reads > 1; } };
    assert.throws(() => cancelled.Service.write(cancelled.context, identity, 8, 7, source, signal), /已取消/);
    assert.equal([...cancelled.files.keys()].some(path => path.endsWith('.tile')), false);

    const maintenance = binaryDisk(); maintenance.setListFailure(true);
    assert.throws(() => maintenance.Service.write(maintenance.context, identity, 8, 7, source), /容量收敛失败/);
    assert.equal([...maintenance.files.keys()].some(path => path.endsWith('.tile')), false,
      'post-move maintenance failure must roll back the newly published final');

    const corrupt = binaryDisk(); corrupt.Service.write(corrupt.context, identity, 8, 7, source);
    const finalPath = [...corrupt.files.keys()].find(path => path.endsWith('.tile'));
    corrupt.files.get(finalPath)[corrupt.files.get(finalPath).length - 1] ^= 1;
    assert.equal(corrupt.Service.read(corrupt.context, identity, 8, 7).status, 'CORRUPT');
    assert.equal(corrupt.files.has(finalPath), false);
  });

  test('startup cleanup removes only owned parts and enforces the 256 MiB bound', () => {
    const f = binaryDisk();
    const directory = '/cache/lumen-f16-tile-cache'; f.directories.add(directory);
    const names = [
      '0000000000000001-10.tile', '0000000000000002-10.tile', '0000000000000003-10.tile'
    ];
    for (const name of names) {
      const path = `${directory}/${name}`; f.files.set(path, new Uint8Array([1]));
      f.reportedSizes.set(path, 100 * 1024 * 1024);
    }
    const part = `${directory}/0000000000000004-10.tile.part-00000000-0000-0000-0000-000000000001`;
    const similar = `${directory}/notes.tile.part-user`; f.files.set(part, new Uint8Array([1]));
    f.files.set(similar, new Uint8Array([1]));
    const result = f.Service.cleanupAbandoned(f.context);
    assert.equal(result.removedTemporaryFiles, 1);
    assert.equal(result.removedEntries, 1);
    assert.equal(result.retainedEntries, 2);
    assert.equal(result.retainedBytes, 200 * 1024 * 1024);
    assert.ok(f.files.has(similar));
  });
});
