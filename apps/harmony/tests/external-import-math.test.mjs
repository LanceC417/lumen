import assert from 'node:assert/strict';
import {
  evaluateExternalImportByteBudget,
  evaluateExternalImportStorageBudget,
  externalImportReceiptMessage,
  externalShareExtension,
  externalShareFileName,
  isSafeExternalReceiptId,
  isSupportedExternalShareUri,
  LUMEN_EXTERNAL_IMPORT_MAX_FILE_BYTES,
  LUMEN_EXTERNAL_IMPORT_MAX_FILES,
  LUMEN_EXTERNAL_IMPORT_MAX_INBOX_BYTES,
  normalizeExternalShareUris,
  safeExternalShareFileName
} from '../entry/src/main/ets/services/import/ExternalImportMath.ts';
import test, { describe } from 'node:test';

describe('external import math', () => {
test('external import math 模块行为保持稳定', () => {
  assert.deepEqual(normalizeExternalShareUris(
    'file:///storage/%E6%98%9F%E7%A9%BA.DNG',
    ['file:///storage/%E6%98%9F%E7%A9%BA.DNG', 'content://album/a.JPG', 'https://example.com/a.jpg']
  ), ['file:///storage/%E6%98%9F%E7%A9%BA.DNG', 'content://album/a.JPG']);
  assert.deepEqual(normalizeExternalShareUris('', [
    'datashare://media/001.heic', '/data/local/001.tif', 'file:///tmp/notes.txt'
  ]), ['datashare://media/001.heic', '/data/local/001.tif']);

  assert.equal(isSupportedExternalShareUri('file:///tmp/a.cr3'), true,
    'RAW sharing follows the installed LibRaw engine gate; camera validation remains separately disclosed');
  assert.equal(isSupportedExternalShareUri('content://album/a.png?token=1'), true);
  assert.equal(isSupportedExternalShareUri('https://example.com/a.png'), false);
  assert.equal(isSupportedExternalShareUri('file:///tmp/a.mp4'), false);
  assert.equal(externalShareExtension('file:///tmp/A.RAF#preview'), 'raf');
  assert.equal(externalShareFileName('file:///tmp/%E9%93%B6%E6%B2%B3.CR3?token=1'), '银河.CR3');
  assert.equal(safeExternalShareFileName('file:///tmp/%E9%93%B6%E6%B2%B3:01.CR3', 2), '003-银河-01.CR3');
  assert.equal(isSafeExternalReceiptId('550e8400-e29b-41d4-a716-446655440000'), true);
  assert.equal(isSafeExternalReceiptId('../escape'), false);

  const oversizedShare = Array.from(
    { length: LUMEN_EXTERNAL_IMPORT_MAX_FILES + 1 },
    (_value, index) => `content://album/${index}.jpg`
  );
  assert.equal(normalizeExternalShareUris('', oversizedShare).length, LUMEN_EXTERNAL_IMPORT_MAX_FILES,
    'external share must retain the hard 500-file boundary');

  assert.equal(evaluateExternalImportByteBudget(1, 0), 'accepted');
  assert.equal(evaluateExternalImportByteBudget(LUMEN_EXTERNAL_IMPORT_MAX_FILE_BYTES,
    LUMEN_EXTERNAL_IMPORT_MAX_INBOX_BYTES - LUMEN_EXTERNAL_IMPORT_MAX_FILE_BYTES), 'accepted');
  assert.equal(evaluateExternalImportByteBudget(0, 0), 'empty');
  assert.equal(evaluateExternalImportByteBudget(Number.NaN, 0), 'invalid-size');
  assert.equal(evaluateExternalImportByteBudget(LUMEN_EXTERNAL_IMPORT_MAX_FILE_BYTES + 1, 0), 'file-too-large');
  assert.equal(evaluateExternalImportByteBudget(2, LUMEN_EXTERNAL_IMPORT_MAX_INBOX_BYTES - 1), 'inbox-too-large');
  assert.equal(evaluateExternalImportByteBudget(5, 6, 10, 10), 'inbox-too-large');
  assert.equal(evaluateExternalImportByteBudget(4, 6, 10, 10), 'accepted');
  const gib = 1024 * 1024 * 1024;
  assert.equal(evaluateExternalImportStorageBudget(1 * gib, 8 * gib, 64 * gib), 'accepted');
  assert.equal(evaluateExternalImportStorageBudget(2 * gib, 8 * gib, 64 * gib), 'storage-reserve',
    '64 GiB devices must retain at least ten percent free space');
  assert.equal(evaluateExternalImportStorageBudget(0, 1 * gib, 8 * gib), 'accepted');
  assert.equal(evaluateExternalImportStorageBudget(1, 1 * gib, 8 * gib), 'storage-reserve',
    'small devices must retain at least one GiB free space');
  assert.equal(evaluateExternalImportStorageBudget(1, Number.NaN, 8 * gib), 'invalid-size');

  const recoveryMessage = externalImportReceiptMessage(3, {
    unsupportedOrExcess: 1,
    unreadable: 1,
    empty: 1,
    fileTooLarge: 1,
    inboxTooLarge: 1,
    storageReserve: 1
  });
  assert.match(recoveryMessage, /已安全接收 3 张/);
  assert.match(recoveryMessage, /500 张数量上限/);
  assert.match(recoveryMessage, /单文件 4 GiB/);
  assert.match(recoveryMessage, /8 GiB/);
  assert.match(recoveryMessage, /分批分享/);
  assert.match(recoveryMessage, /系统保留空间/);
  assert.doesNotMatch(recoveryMessage, /(file|content|datashare):\/\//,
    'recovery messages must not echo a source URI');
  assert.match(externalImportReceiptMessage(0, {
    unsupportedOrExcess: 0,
    unreadable: 0,
    empty: 0,
    fileTooLarge: 0,
    inboxTooLarge: 1,
    storageReserve: 0
  }), /未写入受限文件/);
});
});
