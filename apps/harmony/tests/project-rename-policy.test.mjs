import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test, { describe } from 'node:test';

const library = readFileSync(new URL(
  '../entry/src/main/ets/services/project/ProjectLibraryController.ets', import.meta.url
), 'utf8');
const home = readFileSync(new URL(
  '../entry/src/main/ets/components/LumenHomeComponents.ets', import.meta.url
), 'utf8');

describe('project rename safety contract', () => {
  test('重命名清理非法字符并同步全部历史快照', () => {
    assert.match(library, /replace\(\/\[\\\\\/:\*\?"<>\|\]\/g, '-'\)/);
    assert.match(library, /项目名称不能为空/);
    assert.match(library, /snapshots\[index\]\.document\.projectName = name/);
    assert.match(library, /ProjectLibraryController\.save/);
  });

  test('最近项目菜单提供触控可用的重命名编辑器', () => {
    assert.match(home, /MenuItem\(\{ content: lumenText\('重命名', this\.language\) \}\)/);
    assert.match(home, /TextInput\(\{ text: this\.nameDraft/);
    assert.match(home, /this\.onRename\(this\.nameDraft\)/);
    assert.match(home, /height\(48\)/);
  });
});
