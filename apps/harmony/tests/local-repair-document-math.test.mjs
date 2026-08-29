import assert from 'node:assert/strict';
import {
  createLocalRepairDocumentPaths,
  firstLocalRepairRoundTripMismatch,
  parseLocalRepairOrientation,
  resolveLocalRepairBaseName,
  resolveLocalRepairOrientedSize,
  validateLocalRepairDocumentSize
} from '../entry/src/main/ets/services/editor/LocalRepairDocumentMath.ts';
import test, { describe } from 'node:test';

describe('local repair document math', () => {
test('local repair document math 模块行为保持稳定', () => {
  assert.deepEqual(validateLocalRepairDocumentSize(6000, 3000), {
    width: 6000,
    height: 3000,
    pixelCount: 18_000_000
  });
  assert.deepEqual(validateLocalRepairDocumentSize(6000, 4000), {
    width: 6000,
    height: 4000,
    pixelCount: 24_000_000
  });
  assert.throws(() => validateLocalRepairDocumentSize(8001, 4000), /pixel limit/);
  assert.throws(() => validateLocalRepairDocumentSize(16385, 1), /edge/);
  assert.deepEqual(resolveLocalRepairOrientedSize(6000, 3000, 6), {
    width: 3000,
    height: 6000,
    pixelCount: 18_000_000
  });
  assert.equal(parseLocalRepairOrientation('Right-top'), 6);
  assert.equal(parseLocalRepairOrientation('unknown'), 1);

  assert.equal(
    resolveLocalRepairBaseName(undefined, 'file:///photos/%E9%9B%AA%E5%B1%B1.RAW?token=1'),
    '雪山'
  );
  assert.equal(resolveLocalRepairBaseName(' 银河:/成片?.png ', ''), '银河-成片-');
  assert.equal(resolveLocalRepairBaseName('...', ''), 'Lumen-Repair');
  assert.equal(resolveLocalRepairBaseName('', ''), 'Lumen-Repair');

  const paths = createLocalRepairDocumentPaths('/data/app/files', '银河', 1234, 'request:abc-01');
  assert.equal(paths.directory, '/data/app/files/lumen-local-repairs');
  assert.equal(paths.finalPath, '/data/app/files/lumen-local-repairs/银河-1234-requestabc-01.png');
  assert.equal(paths.temporaryPath, `${paths.finalPath}.tmp-requestabc-01`);
  assert.throws(() => createLocalRepairDocumentPaths('', 'x', 1, 'id'), /directory/);
  assert.throws(() => createLocalRepairDocumentPaths('/data', 'x', -1, 'id'), /timestamp/);

  const expected = new Uint8Array([
    100, 50, 25, 255,
    200, 100, 50, 128,
    240, 180, 90, 0
  ]);
  assert.equal(firstLocalRepairRoundTripMismatch(expected, new Uint8Array(expected), false), 0);

  const premultiplied = new Uint8Array([
    100, 50, 25, 255,
    100, 50, 25, 128,
    0, 0, 0, 0
  ]);
  assert.equal(firstLocalRepairRoundTripMismatch(expected, premultiplied, true), 0);
  const mismatch = new Uint8Array(premultiplied);
  mismatch[5] = 46;
  assert.equal(firstLocalRepairRoundTripMismatch(expected, mismatch, true), 6);
  assert.notEqual(firstLocalRepairRoundTripMismatch(expected, new Uint8Array(4), false), 0);

  let checkpointCount = 0;
  const large = new Uint8Array(262_144);
  assert.equal(firstLocalRepairRoundTripMismatch(large, new Uint8Array(large), false, () => {
    checkpointCount += 1;
  }), 0);
  assert.equal(checkpointCount, 1);
});
});
