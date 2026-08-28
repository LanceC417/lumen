import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import test, { describe } from 'node:test';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');

describe('project atomic save policy', () => {
test('项目原子保存保留上一可用版本并在替换失败时恢复', () => {
  const source = fs.readFileSync(path.join(root,
    'entry/src/main/ets/services/project/ProjectRepositoryService.ets'), 'utf8');
  assert.match(source, /const previousPath = `\$\{path\}\.previous`/);
  assert.match(source, /fileIo\.moveFileSync\(path, previousPath, 0\)/);
  assert.match(source, /fileIo\.moveFileSync\(previousPath, path, 0\)/);
  assert.match(source, /fileIo\.fsyncSync\(file\.fd\)/);
});
});
