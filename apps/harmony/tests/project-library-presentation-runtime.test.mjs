import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { describe, test } from 'node:test';
import { LUMEN_HOME_TRANSLATIONS } from '../entry/src/main/ets/constants/LumenHomeTranslations.ts';

const source = name => readFileSync(new URL(`../entry/src/main/ets/${name}`, import.meta.url), 'utf8');
const library = source('components/LumenProjectLibraryPage.ets');
const home = source('components/LumenHomeComponents.ets');
const index = source('pages/Index.ets');
const dataSourceCode = library.slice(library.indexOf('class ProjectLibraryDataSource'), library.indexOf('@Component'));
const DataSource = new Function(`${stripTypeScriptTypes(dataSourceCode)}; return ProjectLibraryDataSource;`)();

describe('完整项目库展示、懒加载与首页入口边界', () => {
  test('真实懒加载数据源保留全部项目、复制数组、正确注册与释放监听', () => {
    const rows = Array.from({ length: 1000 }, (_, i) => ({ projectId: `p-${i}`, projectName: `照片 RAW ${i}` }));
    const data = new DataSource();
    let refreshes = 0;
    const listener = { onDataReloaded() { refreshes++; } };
    data.registerDataChangeListener(listener);
    data.registerDataChangeListener(listener);
    data.replace(rows);
    assert.equal(data.totalCount(), 1000);
    assert.equal(data.getData(999), rows[999]);
    assert.equal(data.getData(999).projectName, '照片 RAW 999');
    rows.pop();
    assert.equal(data.totalCount(), 1000);
    assert.equal(refreshes, 1);
    data.unregisterDataChangeListener(listener);
    data.unregisterDataChangeListener(listener);
    data.replace([]);
    assert.equal(data.totalCount(), 0);
    assert.equal(refreshes, 1);
    assert.match(library, /LazyForEach\(this\.dataSource/);
    assert.match(library, /cachedCount\(2\)/);
    assert.doesNotMatch(library, /\.syncLoad\(true\)/);
  });

  test('首页全部/搜索接同一库路由，库拿全部摘要且批量导出只在库内显示', () => {
    const header = home.slice(home.indexOf('export struct LumenHomeHeader'), home.indexOf('export struct LumenHomeNavItem'));
    const shell = home.slice(home.indexOf('export struct LumenHomeShell'));
    assert.match(header, /搜索项目[\s\S]*\.onClick\(\(\) => this\.onOpenProjects\(\)\)/);
    assert.match(shell, /查看全部项目[\s\S]{0,100}onAction\('projects'\)/);
    assert.doesNotMatch(shell, /onAction\('batch-export'\)|批量导出/);
    assert.match(index, /projects: \(\) => this\.projectState\.projectSummaries/);
    assert.match(index, /homePageController\.projects\(this\.homePageBridge\(\), 0, this\.projectState\.projectSearchQuery\)/);
    assert.match(library, /批量导出[\s\S]{0,300}this\.onBatchExport\(\)/);
    assert.match(library, /this\.onSearchChange\(value\)/);
  });

  test('辅助菜单使用真实系统粘贴成功授权，不读剪贴板探测、不用普通按钮冒充', () => {
    const paste = home.slice(home.indexOf('export struct LumenPasteImageButton'), home.indexOf('export struct LumenPasteActionTile'));
    const menu = home.slice(home.indexOf('  private importMenu()'), home.indexOf('  private jobRow('));
    assert.match(paste, /PasteButton\(/);
    assert.match(paste, /if \(result === PasteButtonOnClickResult\.SUCCESS\) \{\s*this\.action\(\)/);
    assert.match(paste, /\.enabled\(this\.isEnabled\)/);
    assert.match(menu, /LumenPasteImageButton\(/);
    assert.match(menu, /this\.onAction\('clipboard-authorized'\)/);
    assert.match(home, /\.bindPopup\(this\.showImportMenu/);
    assert.doesNotMatch(menu, /\.onClick\(/);
  });

  test('新控件均有中英文，用户项目名不进翻译；操作命中区至少44且不通过父行打开项目', () => {
    for (const code of [home, library]) {
      for (const match of code.matchAll(/lumenText\('([^']+)'/g)) {
        assert.ok(LUMEN_HOME_TRANSLATIONS[match[1]], `missing translation: ${match[1]}`);
      }
      assert.doesNotMatch(code, /lumenText\(this\.projectName/);
    }
    for (const text of ['还没有项目', '没有匹配的项目', '返回首页打开照片或新建画布', '试试其他项目名称']) {
      assert.ok(LUMEN_HOME_TRANSLATIONS[text]);
    }
    assert.match(library, /Text\(this\.projectName\)/);
    assert.match(library, /\.width\(44\)\.height\(44\)/);
    const tile = home.slice(home.indexOf('export struct LumenHomeProjectTile'), home.indexOf('export struct LumenWorkflowCard'));
    assert.doesNotMatch(tile, /\.margin\([^\n]*\)\s*\.onClick/);
    assert.match(library, /\.maxLines\(1\)\.textOverflow\(\{ overflow: TextOverflow\.Ellipsis \}\)/);
  });
});
