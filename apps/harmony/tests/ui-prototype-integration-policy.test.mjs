import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import test, { describe } from 'node:test';
import { defaultAppPreferences, resolvePreferredDarkMode } from '../entry/src/main/ets/models/AppPreferences.ts';

const read = (path) => readFileSync(new URL(path, import.meta.url), 'utf8');
const theme = read('../entry/src/main/ets/constants/LumenTheme.ets');
const entry = read('../entry/src/main/ets/entryability/EntryAbility.ets');
const home = read('../entry/src/main/ets/components/LumenHomeComponents.ets');
const index = read('../entry/src/main/ets/pages/Index.ets');
const canvas = read('../entry/src/main/ets/components/LumenEditorCanvasLayer.ets');
const history = read('../entry/src/main/ets/components/LumenEditorHistoryPanel.ets');

describe('UI 交互稿无痕接入策略', () => {
  test('默认跟随系统，用户可通过唯一设置入口固定深浅主题', () => {
    assert.equal(defaultAppPreferences().colorMode, 'system');
    assert.equal(resolvePreferredDarkMode('system', false), false);
    assert.equal(resolvePreferredDarkMode('system', true), true);
    assert.equal(resolvePreferredDarkMode('dark', false), true);
    assert.equal(resolvePreferredDarkMode('light', true), false);
    assert.match(entry, /AppPreferencesService\.initialize\(this\.context\)/);
    assert.match(index, /@StorageLink\('lumenIsDarkMode'\)/);
    const header = home.slice(home.indexOf('export struct LumenHomeHeader'), home.indexOf('export struct LumenHomeNavItem'));
    assert.match(header, /name: 'settings'/);
    assert.match(header, /onClick\(\(\) => this\.onOpenSettings\(\)\)/);
    assert.doesNotMatch(header, /onToggleTheme|onFeedback|name: 'help'/);
    assert.match(theme, /accent: '#E8A94E'/);
    assert.match(canvas, /backgroundColor\(this\.tokens\(\)\.workspace\)/);
  });

  test('首页采用开始、最近项目和右侧风光专项结构', () => {
    assert.match(home, /Text\(lumenText\('开始', this\.language\)\)/);
    assert.match(home, /title: '从图库打开'/);
    assert.match(home, /title: '从文件打开'/);
    assert.match(home, /title: '新建画布'/);
    assert.match(home, /Text\(lumenText\('最近项目', this\.language\)\)/);
    assert.match(home, /Text\(lumenText\('风光专项', this\.language\)\)/);
    assert.match(home, /width\(292\).*height\('100%'\)/s);
  });

  test('未发布工作流不展示占位卡，只在没有可用工具时显示简短空状态', () => {
    assert.doesNotMatch(home, /stagedWorkflowCard|hasAvailableWorkflow|statusLabel: '筹备中'/);
    assert.match(home, /if \(this\.workflows\.length === 0\) \{\s*Text\(lumenText\('暂无可用的风光工具'/);
    assert.match(home, /statusLabel: workflow.statusLabel/);
    assert.doesNotMatch(home, /开发验证/);
    assert.doesNotMatch(home, /workflows\[0\]\.availabilityNotice/);
    assert.doesNotMatch(home, /statusLabel: '已开放'/);
  });

  test('真实首页控制器只投影canStart能力；门禁全关时无入口，不为未实现工具创建替代卡', () => {
    const code = read('../entry/src/main/ets/pages/HomePageController.ets');
    const body = code.slice(code.indexOf('export class HomePageController')).replace('export class', 'class');
    const allowed = new Set();
    const contracts = ['hdr', 'focus-stack', 'panorama', 'stack', 'milky-way-star-reduction', 'timelapse']
      .map(workflowKind => ({ workflowKind, displayName: `label:${workflowKind}` }));
    const Controller = runInNewContext(stripTypeScriptTypes(`${body}\nHomePageController;`), {
      WorkflowCatalogService: { listContracts: () => contracts },
      WorkflowAvailabilityService: { get: kind => ({ canStart: allowed.has(kind), statusLabel: '可用', reason: '' }) }
    });
    const controller = new Controller();
    assert.equal(controller.workflows().length, 0);
    allowed.add('hdr');
    allowed.add('panorama');
    const cards = controller.workflows();
    assert.equal(JSON.stringify(cards.map(item => item.kind)), JSON.stringify(['hdr', 'panorama']));
    assert.equal(cards[0].title, 'label:hdr');
    assert.equal(cards[0].inputLabel, '包围曝光照片');
    assert.equal(cards[1].inputLabel, '互相重叠的照片');
    allowed.clear();
    assert.equal(controller.workflows().length, 0);
  });

  test('历史面板替换右侧检查器并保持分支确认', () => {
    assert.match(index, /editorHistoryVisible\) this\.chromeState\.editorInspectorVisible = false/);
    assert.match(history, /viewportWidth/);
    assert.match(history, /this\.viewportWidth - 342/);
    assert.match(history, /继续后将移除后面的/);
  });
});
