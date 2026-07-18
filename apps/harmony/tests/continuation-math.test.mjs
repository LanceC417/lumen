import assert from 'node:assert/strict';
import {
  buildContinuationMissingMessage,
  continuationChecksum,
  isSafeContinuationFileName,
  resolveContinuationConflict,
  uniqueContinuationReferences
} from '../entry/src/main/ets/services/continuation/ContinuationMath.ts';
import test, { describe } from 'node:test';

describe('continuation math', () => {
test('continuation math 模块行为保持稳定', () => {
  assert.equal(continuationChecksum('Lumen'), continuationChecksum('Lumen'));
  assert.notEqual(continuationChecksum('Lumen'), continuationChecksum('lumen'));
  assert.notEqual(continuationChecksum('星空'), continuationChecksum('星野'));

  assert.equal(isSafeContinuationFileName('lumen-continuation-local-123.json'), true);
  assert.equal(isSafeContinuationFileName('../project.json'), false);
  assert.equal(isSafeContinuationFileName('project/escape.json'), false);
  assert.equal(isSafeContinuationFileName('project.txt'), false);

  assert.deepEqual(uniqueContinuationReferences([
    { uri: '/assets/a.dng', label: '原片 A', sizeBytes: 120, modifiedTimeMs: 10 },
    { uri: ' /assets/a.dng ', label: '参考帧 A', sizeBytes: 120, modifiedTimeMs: 10 },
    { uri: '', label: '空', sizeBytes: 0, modifiedTimeMs: 0 },
    { uri: '/assets/b.png', label: '', sizeBytes: -1, modifiedTimeMs: -1 }
  ]), [
    {
      uri: '/assets/a.dng',
      label: '原片 A / 参考帧 A',
      sizeBytes: 120,
      modifiedTimeMs: 10
    },
    {
      uri: '/assets/b.png',
      label: '未命名素材',
      sizeBytes: 0,
      modifiedTimeMs: 0
    }
  ]);

  assert.equal(resolveContinuationConflict(true, '2026-07-15T10:00:00.000Z', '2026-07-15T11:00:00.000Z'), 'unchanged');
  assert.equal(resolveContinuationConflict(false, '2026-07-15T12:00:00.000Z', '2026-07-15T11:00:00.000Z'), 'incoming-primary');
  assert.equal(resolveContinuationConflict(false, '2026-07-15T11:00:00.000Z', '2026-07-15T11:00:00.000Z'), 'local-primary');
  assert.equal(resolveContinuationConflict(false, 'bad-time', '2026-07-15T11:00:00.000Z'), 'local-primary');

  assert.equal(
    buildContinuationMissingMessage([], '上次任务 HDR，阶段 align'),
    '已恢复跨设备编辑现场，本机素材完整；上次任务 HDR，阶段 align'
  );
  assert.match(
    buildContinuationMissingMessage(['原片 A', '原片 B', '原片 C', '原片 D'], ''),
    /本机缺少 原片 A、原片 B、原片 C等 4 项；请重新定位/
  );
});
});
