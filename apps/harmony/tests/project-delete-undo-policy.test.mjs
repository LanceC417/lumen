import assert from 'node:assert/strict';
import test, { describe } from 'node:test';
import { readFileSync } from 'node:fs';

const controller = readFileSync(new URL(
  '../entry/src/main/ets/pages/ProjectPageController.ets', import.meta.url
), 'utf8');
const home = readFileSync(new URL(
  '../entry/src/main/ets/components/LumenHomeComponents.ets', import.meta.url
), 'utf8');

describe('project deletion safety contract', () => {
  test('确认删除后先隐藏项目并提供 8 秒撤销，再执行级联删除', () => {
    assert.match(controller, /undoDeleteProjectId = projectId/);
    assert.match(controller, /setTimeout[\s\S]*commitDelete[\s\S]*8000/);
    assert.match(controller, /undoDelete\(/);
    assert.match(controller, /原始照片不会被删除/);
    assert.match(home, /撤销删除/);
  });
});
