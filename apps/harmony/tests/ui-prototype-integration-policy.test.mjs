import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test, { describe } from 'node:test';

const read = (path) => readFileSync(new URL(path, import.meta.url), 'utf8');
const theme = read('../entry/src/main/ets/constants/LumenTheme.ets');
const entry = read('../entry/src/main/ets/entryability/EntryAbility.ets');
const home = read('../entry/src/main/ets/components/LumenHomeComponents.ets');
const index = read('../entry/src/main/ets/pages/Index.ets');
const canvas = read('../entry/src/main/ets/components/LumenEditorCanvasLayer.ets');
const history = read('../entry/src/main/ets/components/LumenEditorHistoryPanel.ets');

describe('UI 交互稿无痕接入策略', () => {
  test('深色专业工作区为默认形态且浅色主题仍可显式切换', () => {
    assert.match(entry, /PRODUCT_DEFAULT_DARK_MODE = true/);
    assert.match(index, /@StorageLink\('lumenIsDarkMode'\)/);
    assert.match(home, /onToggleTheme/);
    assert.match(theme, /accent: '#E8A94E'/);
    assert.match(canvas, /backgroundColor\(this\.tokens\(\)\.workspace\)/);
  });

  test('首页采用开始、最近项目和右侧风光专项结构', () => {
    assert.match(home, /Text\('开始'\)/);
    assert.match(home, /title: '打开照片'/);
    assert.match(home, /title: '打开 RAW 原片'/);
    assert.match(home, /title: '新建画布'/);
    assert.match(home, /Text\('最近项目'\)/);
    assert.match(home, /Text\('风光专项'\)/);
    assert.match(home, /width\(292\).*height\('100%'\)/s);
  });

  test('未发布工作流可解释但不会伪装成可执行结果', () => {
    assert.match(home, /statusLabel: '筹备中'/);
    assert.match(home, /当前不执行处理，也不会生成假结果/);
    assert.match(home, /hasAvailableWorkflow/);
    assert.match(home, /statusLabel: workflow.statusLabel/);
    assert.match(home, /开发验证/);
    assert.match(home, /availabilityNotice/);
    assert.doesNotMatch(home, /statusLabel: '已开放'/);
  });

  test('历史面板替换右侧检查器并保持分支确认', () => {
    assert.match(index, /editorHistoryVisible\) this\.chromeState\.editorInspectorVisible = false/);
    assert.match(history, /viewportWidth/);
    assert.match(history, /this\.viewportWidth - 342/);
    assert.match(history, /继续后将移除后面的/);
  });
});
