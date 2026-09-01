import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import { describe, test } from 'node:test';
import { LUMEN_HOME_TRANSLATIONS } from '../entry/src/main/ets/constants/LumenHomeTranslations.ts';
import { LUMEN_EDITOR_TRANSLATIONS } from '../entry/src/main/ets/constants/LumenEditorTranslations.ts';
import { LUMEN_DIALOG_TRANSLATIONS } from '../entry/src/main/ets/constants/LumenDialogTranslations.ts';
import { LUMEN_WORKFLOW_TRANSLATIONS } from '../entry/src/main/ets/constants/LumenWorkflowTranslations.ts';
import { LUMEN_SETTINGS_TRANSLATIONS } from '../entry/src/main/ets/constants/LumenSettingsTranslations.ts';
import { LUMEN_WORKFLOW_ERROR_TRANSLATIONS } from '../entry/src/main/ets/constants/LumenWorkflowErrorTranslations.ts';
import { LUMEN_COMPATIBILITY_TRANSLATIONS } from '../entry/src/main/ets/constants/LumenCompatibilityTranslations.ts';
import { translateLumenDynamic } from '../entry/src/main/ets/constants/LumenDynamicTranslations.ts';
import { rawTemperatureFromPercent, rawTemperatureToPercent } from '../entry/src/main/ets/models/RawTemperaturePresentation.ts';
import { workflowRecipeSummary, workflowJobMenuSpecs, workflowStatusLabel } from '../entry/src/main/ets/services/workflow/WorkflowPresentationMath.ts';
import { workflowReviewQualityLabel } from '../entry/src/main/ets/services/workflow/WorkflowReviewMath.ts';
import { sourceFrameBrushPhaseLabel } from '../entry/src/main/ets/services/editor/EditorOperationPresentationMath.ts';

const root = new URL('../entry/src/main/ets/', import.meta.url);
const source = (path) => readFileSync(new URL(path, root), 'utf8');
const dictionaries = { LUMEN_HOME_TRANSLATIONS, LUMEN_EDITOR_TRANSLATIONS, LUMEN_DIALOG_TRANSLATIONS,
  LUMEN_WORKFLOW_TRANSLATIONS, LUMEN_SETTINGS_TRANSLATIONS, LUMEN_WORKFLOW_ERROR_TRANSLATIONS,
  LUMEN_COMPATIBILITY_TRANSLATIONS };
const all = Object.assign({}, ...Object.values(dictionaries));
const en = (value) => all[value] ?? translateLumenDynamic(value, en) ?? value;
function productionTranslator() {
  const body = source('constants/LumenI18n.ts').replace(/^import .*;\n/gm, '')
    .replace('export function lumenText', 'function lumenText');
  return runInNewContext(stripTypeScriptTypes(`${body}\nlumenText;`),
    { ...dictionaries, translateLumenDynamic });
}
function loadMethod(path, method, context = {}) {
  const code = source(path);
  const start = code.indexOf(`private ${method}`);
  assert.ok(start >= 0);
  const body = code.indexOf('{', start);
  let depth = 1;
  let end = body + 1;
  while (depth > 0) {
    if (code[end] === '{') depth += 1;
    if (code[end] === '}') depth -= 1;
    end += 1;
  }
  return runInNewContext(stripTypeScriptTypes(`(function ${code.slice(start + 'private '.length, end)})`), context);
}

describe('bilingual tablet display boundaries', () => {
  test('partial deletion and postponed cleanup have actionable English without changing source text', () => {
    const lumenText = productionTranslator();
    const cases = [
      '项目已删除，关联清理待重试：历史引用读取不完整，暂缓素材回收',
      '项目正文仍保留，删除请求待重试：存在待恢复项目，暂缓素材回收',
      '删除状态暂时无法确认，删除请求待重试：暂时无法确认项目是否已删除',
      '此项目已进入删除流程，不能继续保存；请重试删除或新建项目'
    ];
    for (const value of cases) {
      assert.doesNotMatch(lumenText(value, 'en'), /[\u4e00-\u9fff]/, value);
      assert.equal(lumenText(value, 'zh-Hans'), value);
    }
  });
  test('the production language entry dispatches every domain and switches back without changing source values', () => {
    const lumenText = productionTranslator();
    const fixtures = ['从文件打开', '光学与几何已重置', '相对冷暖', '调色关键帧',
      '所选来源帧不能安全映射到完整结果画布', '已融合 3 / 8 个 HDR 条带', '展开调整'];
    for (const value of fixtures) {
      assert.notEqual(lumenText(value, 'en'), value, value);
      assert.equal(lumenText(value, 'zh-Hans'), value);
      assert.equal(lumenText(value, 'zh-Hant'), value);
    }
    assert.equal(lumenText('已导入：雪山高光.CR3', 'en-US'), 'Imported: 雪山高光.CR3');
    assert.equal(lumenText('雪山高光.CR3', 'en-US'), '雪山高光.CR3');
  });
  test('every literal display call has an English entry without duplicate dictionary keys', () => {
    const components = readdirSync(new URL('components/', root)).filter(file => file.endsWith('.ets'));
    for (const file of components) {
      for (const match of source(`components/${file}`).matchAll(/lumenText\('((?:[^'\\]|\\.)*)'/g)) {
        const value = match[1].replaceAll('\\n', '\n');
        if (/[\u4e00-\u9fff]/.test(value)) assert.ok(all[value], `${file}: ${value}`);
      }
    }
    for (const file of ['Home', 'Editor', 'Dialog', 'Workflow', 'WorkflowError', 'Compatibility']) {
      const code = source(`constants/Lumen${file}Translations.ts`);
      const keys = [...code.matchAll(/'((?:[^'\\]|\\.)*)'\s*:/g)].map(match => match[1]);
      assert.equal(new Set(keys).size, keys.length, `${file}: duplicate dictionary key`);
      assert.ok(code.split('\n').length < 1200);
    }
  });

  test('real workflow presentation outputs translate while recipe IDs are unchanged', () => {
    const recipe = { kind: 'panorama', hdrMergeMode: 'natural-fusion', hdrDeghostStrength: 50,
      focusSmoothing: 30, stackIntent: 'denoise', panoramaProjection: 'spherical', panoramaCropToContent: false,
      panoramaHorizonDegrees: -1.25, panoramaControlPointCount: 4, starRadius: 2, starStrength: 60,
      timelapseFps: 25, timelapseOutputFormat: 'mp4' };
    const snapshot = structuredClone(recipe);
    assert.equal(en(workflowRecipeSummary(recipe)), 'Spherical (approx.) · Keep full canvas · horizon -1.3° · 4 control points');
    assert.deepEqual(recipe, snapshot);
    assert.equal(en(workflowStatusLabel('succeeded')), 'Completed');
    assert.equal(en(`${sourceFrameBrushPhaseLabel('committing')} · 75%`), 'Saving edits · 75%');
    const asset = { assetId: 'a', state: 'available', included: true, displayName: '我的高光.CR3',
      groupingRecommendation: { groupId: 'g', groupNumber: 2 },
      captureMetadata: { exposureSeconds: 0.01, focalLengthMm: 24 },
      qualityAnalysis: { status: 'analyzed', qualityScore: 90, sharpness: 0.8, noiseLevel: 0.1,
        shadowClippingRatio: 0.02, highlightClippingRatio: 0.03, reasonCodes: ['low-sharpness'] } };
    assert.equal(en(workflowReviewQualityLabel(asset)), 'Suggested group 2 · 1/100s · 24mm · Score 90 · sharpness 80 · noise 10% · clipping 5% · Low sharpness');
    assert.equal(asset.displayName, '我的高光.CR3');
  });

  test('rendered task menus translate only labels and preserve live callbacks and source objects', () => {
    const specs = workflowJobMenuSpecs({ status: 'succeeded', failureRecoverable: false, hasFailure: false,
      temporalKind: '轨迹', hasTemporalManifest: true, hasTimelapseReview: true, hasImage: true, hasRadiance: false });
    const calls = [];
    const menuItems = specs.map(item => ({ value: item.label, action: () => calls.push(item.action) }));
    for (const file of ['LumenWorkflowJobRow', 'LumenWorkflowRunDialog']) {
      const method = loadMethod(`components/${file}.ets`, 'localizedMenuItems', { lumenText: en });
      const localized = method.call({ menuItems, language: 'en' });
      assert.equal(localized[0].value, 'Open project');
      assert.equal(localized[1].value, 'Review Trail candidates');
      assert.equal(localized[1].action, menuItems[1].action);
      localized[1].action();
      assert.equal(menuItems[0].value, '打开项目');
    }
    assert.deepEqual(calls, ['candidates', 'candidates']);
  });

  test('dynamic display templates retain user names, filenames and unknown free text verbatim', () => {
    const name = '高光：我的天空与地景.CR3';
    assert.equal(en(`已导入：${name}`), `Imported: ${name}`);
    assert.equal(en(`已保存：${name}`), `Saved: ${name}`);
    assert.equal(en(`已选中图层：${name}`), `Layer selected: ${name}`);
    assert.equal(en(`已应用“${name}”`), `Apply: “${name}”`);
    assert.equal(en('我的高光与暗部记录.txt'), '我的高光与暗部记录.txt');
    assert.equal(translateLumenDynamic('自己的文字、未定义参数', en), undefined);
    assert.match(source('components/LumenEditorTopBar.ets'), /:\s*this\.projectName\)/);
    assert.match(source('components/LumenRawDevelopmentDialog.ets'), /Text\(this\.sourceFileName\)/);
    assert.match(source('components/LumenWorkflowStartDialog.ets'), /Text\(this\.previewItem\(\)\?\.asset\.displayName/);
  });

  test('user names win over status suffix templates and prototype properties are not dictionary entries', () => {
    const lumenText = productionTranslator();
    for (const name of ['天空已更新', '已重置高光', 'constructor', '__proto__', 'toString', '我的：图层已更新']) {
      assert.equal(lumenText(`已选中图层：${name}`, 'en'), `Layer selected: ${name}`);
      assert.equal(lumenText(`当前图层：${name}`, 'en'), `Current layer: ${name}`);
      assert.equal(lumenText(`图层名称已更新：${name}`, 'en'), `Layer renamed: ${name}`);
      assert.equal(lumenText(`已导入：${name}`, 'en'), `Imported: ${name}`);
    }
    for (const value of ['constructor', '__proto__', 'toString', 'valueOf', 'constructor：file.png']) {
      assert.equal(lumenText(value, 'en'), value);
      assert.equal(typeof lumenText(value, 'en'), 'string');
    }
  });

  test('deeply wrapped errors remain bounded and never mutate source or throw in the render path', () => {
    const lumenText = productionTranslator();
    const message = '保存失败：'.repeat(2000) + '原始文件名.png';
    const result = lumenText(message, 'en');
    assert.equal(typeof result, 'string');
    assert.ok(result.endsWith('原始文件名.png'));
    assert.equal((result.match(/Save failed:/g) ?? []).length, 12);
    assert.equal(lumenText(message, 'zh-Hans'), message);
  });

  test('relative RAW warmth round-trips legacy recipe values without claiming Kelvin calibration', () => {
    assert.equal(rawTemperatureToPercent(2000), -100);
    assert.equal(rawTemperatureToPercent(6500), 0);
    assert.equal(rawTemperatureToPercent(15000), 100);
    for (const value of [2000, 3300, 5450, 6500, 8500, 15000]) {
      assert.ok(Math.abs(rawTemperatureFromPercent(rawTemperatureToPercent(value)) - value) < 1e-9);
    }
    assert.equal(rawTemperatureFromPercent(NaN), 6500);
    assert.equal(rawTemperatureToPercent(Infinity), 0);
    const raw = source('components/LumenRawDevelopmentDialog.ets');
    assert.match(raw, /parameterSlider\('相对冷暖', rawTemperatureToPercent\(this.temperature\), -100, 100, 1, '%'/);
    assert.match(raw, /onTemperatureChange\(rawTemperatureFromPercent\(value\)\)/);
    assert.doesNotMatch(raw, /parameterSlider\('色温'.*' K'/);
  });

  test('tablet controls retain large touch targets and long English labels have space to wrap', () => {
    const controls = source('components/LumenControls.ets');
    assert.match(controls, /Math\.max\(44, this\.hitSize\)/);
    assert.match(controls, /\.maxLines\(2\)\s*\.lineHeight\(16\)/);
    assert.match(controls, /\.accessibilityText\(lumenText\(this.label, this.language\)\)/);
    const top = source('components/LumenEditorTopBar.ets');
    assert.match(top, /this.barWidth >= 1100/);
    assert.match(top, /this.barWidth < 900/);
    assert.match(top, /iconName: 'settings'.*hitSize: 44/);
    const canvas = source('components/LumenEditorCanvasLayer.ets');
    assert.doesNotMatch(canvas, /\.onMouse\(|\.onAxisEvent\(|\.bindContextMenu\(/);
    for (const name of ['OnboardingGuide', 'LumenLayerMaskDialog', 'LumenSelectionBrushDialog', 'LumenSourceFrameBrushDialog']) {
      assert.doesNotMatch(source(`components/${name}.ets`), /M-Pencil|Ctrl|Cmd|鼠标|触控板/);
    }
  });
});
