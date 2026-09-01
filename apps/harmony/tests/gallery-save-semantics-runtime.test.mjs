import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { describe, test } from 'node:test';
import { LUMEN_EDITOR_TRANSLATIONS } from '../entry/src/main/ets/constants/LumenEditorTranslations.ts';
import { LUMEN_DIALOG_TRANSLATIONS } from '../entry/src/main/ets/constants/LumenDialogTranslations.ts';

const source = path => readFileSync(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');
const topBar = source('components/LumenEditorTopBar.ets');
const delivery = source('components/LumenExportDeliveryDialog.ets');

// 执行生产组件的状态方法，不复制状态判断；只剥离不属于此测试的 ArkUI build 语法。
const method = topBar.match(/private saveStatusLabel\(\): string \{[\s\S]*?\n  \}/)?.[0];
assert.ok(method, '顶栏必须明确说明保存的是项目');
const Subject = new Function(`${stripTypeScriptTypes(`class Subject { ${method} }`)}; return Subject;`)();

describe('保存项目与存图库副本的展示合同', () => {
  test('真实状态方法区分保存中、失败、未保存与已保存，全部指向项目', () => {
    const state = new Subject();
    for (const [savePhase, dirty, expected] of [
      ['saved', false, '项目已保存'], ['saved', true, '项目有未保存更改'],
      ['dirty', false, '项目有未保存更改'], ['dirty', true, '项目有未保存更改'],
      ['saving', false, '正在保存项目…'], ['saving', true, '正在保存项目…'],
      ['failed', false, '项目保存失败'], ['failed', true, '项目保存失败']
    ]) {
      Object.assign(state, { savePhase, dirty });
      assert.equal(state.saveStatusLabel(), expected);
      assert.ok(LUMEN_EDITOR_TRANSLATIONS[expected]);
      assert.match(LUMEN_EDITOR_TRANSLATIONS[expected], /project/i);
    }
  });

  test('宽窄顶栏都标明保存项目，仍调用既有保存回调', () => {
    assert.match(topBar, /Text\(lumenText\(this\.saveStatusLabel\(\), this\.language\)\)/);
    assert.match(topBar, /iconName: 'save', accessibleLabel: '保存项目'[\s\S]*?action: this\.onSave/);
    assert.match(topBar, /iconName: 'save', label: '保存项目', action: this\.onSave/);
    assert.equal(LUMEN_EDITOR_TRANSLATIONS['保存项目'], 'Save project');
    assert.doesNotMatch(topBar, /iconName: 'save', (?:label|accessibleLabel): '保存'/);
  });

  test('图库交付明确新增副本和配方所在位置，不暗示原位保存', () => {
    assert.match(delivery, /Button\(lumenText\('存副本到图库', this\.language\)\)/);
    assert.match(delivery, /this\.runDelivery\('正在保存到系统图库…', this\.onSaveToGallery\)/);
    const explanation = '图库中会新增一张成片；可再次调整的参数保存在 Lumen 项目中。';
    assert.ok(delivery.includes(explanation));
    assert.equal(LUMEN_DIALOG_TRANSLATIONS['存副本到图库'], 'Save a copy to Gallery');
    assert.match(LUMEN_DIALOG_TRANSLATIONS[explanation], /Lumen project/);
    assert.doesNotMatch(delivery, /Button\(lumenText\('保存到图库'/);
  });
});
