import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { describe, test } from 'node:test';

const controller = readFileSync(new URL(
  '../entry/src/main/ets/services/project/ProjectLibraryController.ets', import.meta.url
), 'utf8');
const pageController = readFileSync(new URL(
  '../entry/src/main/ets/pages/ProjectPageController.ets', import.meta.url
), 'utf8');
const page = readFileSync(new URL('../entry/src/main/ets/pages/Index.ets', import.meta.url), 'utf8');
const presentationRepair = readFileSync(new URL(
  '../entry/src/main/ets/services/editor/CanvasPresentationRepairMath.ts', import.meta.url
), 'utf8');

describe('项目库控制器职责与保存顺序', () => {
  test('项目正文先标记已保存，再同步写入撤销历史', () => {
    const markSaved = controller.indexOf('EditorSessionService.markSaved');
    const saveProject = controller.indexOf('ProjectRepositoryService.saveProject');
    const replaceHistory = controller.indexOf('historySnapshots[request.historyCursor] = savedSession');
    const saveHistory = controller.indexOf('ProjectHistoryRepositoryService.save');
    assert.ok(markSaved >= 0 && markSaved < saveProject);
    assert.ok(saveProject < replaceHistory && replaceHistory < saveHistory);
  });

  test('恢复会话和历史快照都经过画布布局迁移', () => {
    assert.match(controller, /normalizeCanvasLayout\(storedSession\)/);
    assert.match(controller, /normalizeCanvasLayout\(storedHistory\.snapshots\[index\]\)/);
  });

  test('单照片旧版误触位移会回正，复杂项目不会被推断性改写', () => {
    assert.match(presentationRepair, /photos\.length !== 1/);
    assert.match(presentationRepair, /layer\.x = 0; layer\.y = 0/);
    assert.match(controller, /presentationRepaired/);
    assert.match(pageController, /void this\.save\(bridge, true\)/);
  });

  test('页面控制器集中编排项目库操作', () => {
    assert.match(pageController, /ProjectLibraryController\.save\(/);
    assert.match(pageController, /ProjectLibraryController\.restore\(/);
    assert.match(pageController, /ProjectLibraryController\.deleteCascade\(/);
    assert.match(pageController, /ProjectLibraryController\.duplicate\(/);
    assert.match(pageController, /ProjectLibraryController\.list\(/);
  });

  test('页面壳只委托项目操作，不直接依赖项目库服务', () => {
    assert.match(page, /this\.projectPageController\.save\(this\.projectPageBridge\(\)/);
    assert.match(page, /this\.projectPageController\.restore\(this\.projectPageBridge\(\)/);
    assert.match(page, /this\.projectPageController\.deleteCascade\(this\.projectPageBridge\(\)/);
    assert.doesNotMatch(page, /ProjectLibraryController\.(save|restore|deleteCascade|duplicate|list)\(/);
  });
});
