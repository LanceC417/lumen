import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test, { describe } from 'node:test';

function source(relativePath) {
  return readFileSync(new URL(relativePath, import.meta.url), 'utf8');
}

function methodBody(code, startMarker, endMarker) {
  const start = code.indexOf(startMarker);
  const end = code.indexOf(endMarker, start + startMarker.length);
  assert.notEqual(start, -1, `缺少方法起点：${startMarker}`);
  assert.notEqual(end, -1, `缺少方法终点：${endMarker}`);
  return code.substring(start, end);
}

describe('project recency policy', () => {
test('打开大项目只更新轻量最近访问索引', () => {
  const repository = source('../entry/src/main/ets/services/project/ProjectRepositoryService.ets');
  const recency = source('../entry/src/main/ets/services/project/ProjectRecencyRepositoryService.ets');
  const loadProject = methodBody(repository, 'static loadProject(', 'static loadProjectSnapshot(');

  assert.match(loadProject, /ProjectRecencyRepositoryService\.touch\(/,
    '用户打开项目后必须更新最近访问索引');
  assert.doesNotMatch(loadProject, /atomicWrite\(/,
    '不能再为了 lastOpenedAt 重写完整项目正文');
  assert.doesNotMatch(loadProject, /最近打开时间更新后校验失败/,
    '轻量索引不应伪装成一次完整项目保存');

  assert.match(recency, /\.lumen-project-recency\.json/);
  assert.match(recency, /fsyncSync\(target\.fd\)/,
    '小索引仍必须在原子替换前刷盘');
  assert.match(recency, /moveFileSync\(temporaryPath, path, 0\)/,
    '索引必须使用同目录临时文件原子替换');
  assert.doesNotMatch(recency, /ProjectRepositoryService/,
    '轻量索引不得反向依赖项目正文仓储');
});
});
