import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import {
  batchFailureDescription,
  batchProjectSelected,
  batchRequestedNames,
  selectedBatchProjects,
  upsertBatchQueue
} from '../entry/src/main/ets/services/render/BatchExportPresentationMath.ts';

describe('批量导出展示规则', () => {
  const projects = [
    { projectId: 'a', name: '山/海' },
    { projectId: 'b', name: '  ' }
  ];

  test('项目选择和文件名不依赖页面状态', () => {
    assert.equal(batchProjectSelected(['b'], 'b'), true);
    assert.deepEqual(selectedBatchProjects(projects, ['b']).map((item) => item.projectId), ['b']);
    assert.deepEqual(batchRequestedNames(projects, 'TIFF'), ['山-海-1.tif', 'Lumen-照片-2.tif']);
  });

  test('队列进度快照原位替换，新队列置顶', () => {
    assert.deepEqual(upsertBatchQueue([{ queueId: 'a', progress: 1 }], { queueId: 'a', progress: 2 }),
      [{ queueId: 'a', progress: 2 }]);
    assert.deepEqual(upsertBatchQueue([{ queueId: 'a' }], { queueId: 'b' }).map((item) => item.queueId),
      ['b', 'a']);
  });

  test('失败摘要只暴露用户可读项目名和原因', () => {
    const description = batchFailureDescription([
      { status: 'succeeded', sourceProjectName: 'A' },
      { status: 'failed', sourceProjectName: 'B', failure: { message: '空间不足' } },
      { status: 'failed', sourceProjectName: 'C' }
    ]);
    assert.equal(description, '批量导出：2 项失败\nB：空间不足\nC：导出未完成');
  });
});
