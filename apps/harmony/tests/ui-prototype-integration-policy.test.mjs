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
const topBar = read('../entry/src/main/ets/components/LumenEditorTopBar.ets');
const icons = read('../entry/src/main/ets/components/LumenIcon.ets');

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
    assert.match(home, /subtitle: '鸿蒙专业修图工作台'/);
    assert.match(home, /LumenOverflowIcon\(\{ iconSize: 20, color: '#FFFFFF' \}\)/);
    const projectTile = home.slice(home.indexOf('export struct LumenHomeProjectTile'),
      home.indexOf('export struct LumenWorkflowCard'));
    assert.doesNotMatch(projectTile, /lumenText\('项目', this\.language\)/,
      '最近项目卡片不应重复显示没有信息增量的“项目”标签');
    assert.match(projectTile, /if \(this\.raw\) \{\s*Text\('RAW'\)/,
      '只有 RAW 项目才保留具有格式信息的标签');
    assert.match(projectTile, /\.position\(\{ x: 200, y: 0 \}\)/,
      '项目菜单的可见圆点应与卡片顶部保持固定视觉边距');
    assert.match(icons, /export struct LumenOverflowIcon/);
    assert.match(icons, /Row\(\{ space: 3 \}\)[\s\S]*\.justifyContent\(FlexAlign\.Center\)[\s\S]*\.alignItems\(VerticalAlign\.Center\)/,
      '三点菜单必须用几何图形在两个方向居中，不能依赖文字基线');
    assert.match(home, /\.height\(92\)/);
    const workflowCard = home.slice(home.indexOf('export struct LumenWorkflowCard'),
      home.indexOf('export interface LumenHomeProjectPresentation'));
    assert.match(workflowCard, /this\.statusLabel !== '' && this\.statusLabel !== '可用'/,
      '“可用”不应占据每张工作流卡片的视觉空间');
  });

  test('空白画布提供真实创作入口，编辑器文件动作与设置固定在右侧', () => {
    for (const action of ['onImportImageLayer', 'onAddTextLayer', 'onAddShapeLayer', 'onAddPixelLayer']) {
      assert.match(canvas, new RegExp(action));
      assert.match(index, new RegExp(`${action}:`));
    }
    for (const label of ['导入图片为图层', '添加文字', '添加形状', '透明图层']) assert.match(canvas, new RegExp(label));
    const center = topBar.indexOf('.layoutWeight(1).height(48).justifyContent(FlexAlign.Center)');
    const settings = topBar.indexOf("iconName: 'settings'", center);
    const rightAlign = topBar.indexOf('.justifyContent(FlexAlign.End)', settings);
    assert.ok(center >= 0 && settings > center && rightAlign > settings,
      '中央工具必须占据弹性区，设置作为右侧动作的最后一项固定到边缘');
  });

  test('未发布工作流不展示占位卡，只在没有可用工具时显示简短空状态', () => {
    assert.doesNotMatch(home, /stagedWorkflowCard|hasAvailableWorkflow|statusLabel: '筹备中'/);
    assert.match(home,
      /if \(this\.workflows\.length === 0\) \{\s*ListItem\(\) \{\s*Text\(lumenText\('暂无可用的风光工具'/,
      'List 空状态也必须由合法的 ListItem 承载');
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
