import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import { controlFixture, Editor, Pipeline, Query, panelSource, modes } from './helpers/adjustment-control-production.mjs';
import { GROUP_LAYER_TYPE } from '../entry/src/main/ets/models/EditorLayerTypes.ts';

// 期望来自公开滑轨语义：EV/角度原值、百分比÷100、红/蓝相对绿通道千分比转1+v/1000。
// 不复写生产 setter 或渲染公式；每项均经过真实 Panel→Index 回调→Page→Session→Query/Pipeline。
const controls = [
  ['exposure', 'exposure', 'adjustments.exposure', 1.7],
  ['brightness', 'brightness', 'brightness', -23],
  ['contrast', 'contrast', 'adjustments.contrast', 37],
  ['highlights', 'highlights', 'adjustments.highlights', -42],
  ['shadows', 'shadows', 'adjustments.shadows', 33],
  ['whites', 'whites', 'adjustments.whites', -18],
  ['blacks', 'blacks', 'adjustments.blacks', 16],
  ['curve-shadow', 'curveShadow', 'curve:0.25', 34, 0.34],
  ['curve-midpoint', 'curveMidpoint', 'curve:0.5', 58, 0.58],
  ['curve-highlight', 'curveHighlight', 'curve:0.75', 84, 0.84],
  ['temperature', 'temperature', 'adjustments.temperature', 31],
  ['tint', 'tint', 'adjustments.tint', -22],
  ['vibrance', 'vibrance', 'adjustments.vibrance', 28],
  ['saturation', 'saturation', 'adjustments.saturation', -19],
  ['lut-strength', 'lutStrength', 'lut.strength', 63, 0.63],
  ['hsl-hue', 'hslHue', 'adjustments.hsl.blue.hue', 37],
  ['hsl-saturation', 'hslSaturation', 'adjustments.hsl.blue.saturation', -28],
  ['hsl-luminance', 'hslLuminance', 'adjustments.hsl.blue.luminance', 19],
  ['grading-hue', 'gradingHue', 'adjustments.colorGrading.midtones.hue', 217],
  ['grading-saturation', 'gradingSaturation', 'adjustments.colorGrading.midtones.saturation', 26],
  ['grading-luminance', 'gradingLuminance', 'adjustments.colorGrading.midtones.luminance', -12],
  ['grading-balance', 'gradingBalance', 'adjustments.colorGrading.balance', -31],
  ['grading-blending', 'gradingBlending', 'adjustments.colorGrading.blending', 68],
  ['texture', 'texture', 'adjustments.texture', 43],
  ['clarity', 'clarity', 'adjustments.clarity', -26],
  ['dehaze', 'dehaze', 'adjustments.dehaze', 29],
  ['sharpening', 'sharpening', 'adjustments.sharpening', 36],
  ['noise-reduction', 'noiseReduction', 'adjustments.noiseReduction', 41],
  ['vignette', 'vignette', 'adjustments.vignette', -39],
  ['glow', 'glow', 'glow', 23],
  ['highlight-bloom', 'highlightBloom', 'highlightBloom', 27],
  ['gradient-smoothing', 'gradientSmoothing', 'gradientSmoothing', 32],
  ['layer-opacity', 'layerOpacity', 'opacity', 71, 0.71],
  ['geometry-k1', 'geometryK1', 'geometry.lens.k1', 0.23],
  ['geometry-k2', 'geometryK2', 'geometry.lens.k2', -0.14],
  ['geometry-k3', 'geometryK3', 'geometry.lens.k3', 0.09],
  ['geometry-p1', 'geometryP1', 'geometry.lens.p1', -0.035],
  ['geometry-p2', 'geometryP2', 'geometry.lens.p2', 0.025],
  ['geometry-red-scale', 'geometryRedScale', 'geometry.chromaticAberration.redScale', 3.7, 1.0037],
  ['geometry-blue-scale', 'geometryBlueScale', 'geometry.chromaticAberration.blueScale', -4.2, 0.9958],
  ['geometry-vignette-amount', 'geometryVignetteAmount', 'geometry.vignette.amount', 64, 0.64],
  ['geometry-vignette-falloff', 'geometryVignetteFalloff', 'geometry.vignette.falloff', 2.8],
  ['geometry-horizon', 'geometryHorizon', 'geometry.horizonDegrees', -4.2],
  ['geometry-vertical-perspective', 'geometryVerticalPerspective', 'geometry.verticalPerspective', 12, 0.12],
  ['geometry-horizontal-perspective', 'geometryHorizontalPerspective', 'geometry.horizontalPerspective', -17, -0.17],
  ['geometry-scale', 'geometryScale', 'geometry.scale', 118, 1.18],
  ['geometry-crop', 'geometryCrop', 'geometry.crop.left', 6, 0.06],
  ['geometry-crop-left', 'geometryCropLeft', 'geometry.crop.left', 8, 0.08],
  ['geometry-crop-top', 'geometryCropTop', 'geometry.crop.top', 11, 0.11],
  ['geometry-crop-right', 'geometryCropRight', 'geometry.crop.right', 14, 0.14],
  ['geometry-crop-bottom', 'geometryCropBottom', 'geometry.crop.bottom', 9, 0.09],
  ['layer-crop', 'layerCrop', 'cropPercent', 12],
  ['layer-x', 'layerX', 'x', 53],
  ['layer-y', 'layerY', 'y', -31],
  ['layer-scale', 'layerScale', 'scaleX', 136, 1.36],
  ['layer-rotation', 'layerRotation', 'rotation', -37]
];
const at = (object, path) => path.split('.').reduce((value, key) => value?.[key], object);
const close = (actual, expected, message) => assert.ok(Number.isFinite(actual) && Math.abs(actual - expected) < 1e-8,
  `${message}: ${actual} !== ${expected}`);
const stored = (layer, path) => path.startsWith('curve:')
  ? layer.adjustments.toneCurve.find(point => point.input === Number(path.slice(6)))?.output : at(layer, path);

describe('调整控件真实映射与公开单位契约', () => {
  test('表格覆盖全部已声明控件，新增控件不能悄悄缺失运行测试', () => {
    const declaration = panelSource.slice(panelSource.indexOf('export type LumenAdjustmentControlId ='),
      panelSource.indexOf(';', panelSource.indexOf('export type LumenAdjustmentControlId =')));
    const ids = [...declaration.matchAll(/'([^']+)'/g)].map(match => match[1]);
    assert.deepEqual(controls.map(row => row[0]).sort(), ids.sort());
  });

  for (const [id, display, path, value, raw = value] of controls) {
    test(`${id}: 面板值 ${value} → 存储 ${raw} → 回显 ${value}，其它图层不变`, () => {
      const f = controlFixture();
      const original = f.session, originalText = JSON.stringify(original);
      const sibling = structuredClone(f.session.document.layers[1]);
      f.change(id, value);
      close(stored(f.selected(), path), raw, `${id} actual session`);
      close(f.page.values(f.bridge, f.selected().lut)[display], value, `${id} query projection`);
      f.project();
      close(f.panel.cachedControlValue(id, -987, 0), value, `${id} thumb after projection`);
      assert.equal(f.calls.history, 1);
      assert.equal(f.history.length(), 2);
      assert.equal(JSON.stringify(original), originalText, '旧会话必须保持不可变');
      assert.deepEqual(f.session.document.layers[1], sibling, '不得写入未选图层');
      assert.equal(f.selected().assetUri, original.document.layers[0].assetUri);
      if (path.startsWith('adjustments.') && path.split('.').length === 2) {
        close(Pipeline.fromLayer(f.selected())[path.split('.')[1]], raw, `${id} normalized recipe`);
      }
    });
  }

  test('直接锁定、祖先锁定都拦截全部 setter 与精确预览草稿', () => {
    for (const lock of ['self', 'ancestor']) for (const [id, , , value] of controls) {
      const f = controlFixture();
      if (lock === 'self') f.selected().locked = true;
      else {
        const group = f.session.document.layers[1]; group.type = GROUP_LAYER_TYPE; group.locked = true;
        f.selected().parentGroupId = group.id;
      }
      f.project();
      assert.equal(f.panel.locked, true);
      assert.equal(Query.layerLocked(f.session, f.session.selectedLayerId), true);
      const before = JSON.stringify(f.session);
      f.page.apply(f.bridge, id, value);
      f.page.previewInteractive(f.bridge, id, value, 0, true);
      assert.equal(JSON.stringify(f.session), before, `${lock}: ${id}`);
      assert.equal(f.calls.updates.length, 0, `${lock}: ${id}`);
      assert.equal(f.calls.drafts.length, 0, `${lock}: ${id}`);
    }
  });

  test('HSL 八色段与分级三区的真实 setter/query 不串通道、不篡改旧配方', () => {
    const f = controlFixture();
    const original = f.session, before = JSON.stringify(original);
    const channels = ['red', 'orange', 'yellow', 'green', 'aqua', 'blue', 'purple', 'magenta'];
    for (const [index, channel] of channels.entries()) {
      f.chrome.editorHslChannel = channel;
      for (const [field, scale] of [['hue', 7], ['saturation', -4], ['luminance', 3]]) {
        f.page.apply(f.bridge, `hsl-${field}`, (index + 1) * scale);
      }
    }
    for (const [index, channel] of channels.entries()) {
      f.chrome.editorHslChannel = channel;
      const values = f.page.values(f.bridge);
      close(values.hslHue, (index + 1) * 7, channel);
      close(values.hslSaturation, (index + 1) * -4, channel);
      close(values.hslLuminance, (index + 1) * 3, channel);
    }
    const zones = ['shadows', 'midtones', 'highlights'];
    for (const [index, zone] of zones.entries()) {
      f.chrome.editorColorGradingZone = zone;
      f.page.apply(f.bridge, 'grading-hue', 60 + 90 * index);
      f.page.apply(f.bridge, 'grading-saturation', 11 + 7 * index);
      f.page.apply(f.bridge, 'grading-luminance', -20 + 15 * index);
    }
    for (const [index, zone] of zones.entries()) {
      f.chrome.editorColorGradingZone = zone;
      const values = f.page.values(f.bridge);
      close(values.gradingHue, 60 + 90 * index, zone);
      close(values.gradingSaturation, 11 + 7 * index, zone);
      close(values.gradingLuminance, -20 + 15 * index, zone);
    }
    assert.equal(JSON.stringify(original), before);
  });
});

describe('真实面板手势提交、缓存及历史边界', () => {
  test('所有光线/色彩/细节/光学精确草稿在 Moving 不落会话，End 只记录一次', () => {
    const f0 = controlFixture();
    const draftControls = controls.filter(([id]) => f0.page.requiresSessionDraft(id) && !id.startsWith('geometry-crop'));
    for (const [id, display, path, value, raw = value] of draftControls) {
      const f = controlFixture(), original = f.session, before = JSON.stringify(f.session);
      f.change(id, value / 2, modes.Begin);
      f.change(id, value, modes.Moving);
      assert.equal(f.session, original, `${id} should not publish a draft as the session`);
      assert.equal(JSON.stringify(f.session), before);
      assert.equal(f.calls.history, 0);
      assert.equal(f.calls.updates.length, 0);
      assert.equal(f.calls.drafts.length, 2, id);
      close(stored(Query.layer(f.calls.drafts[1].session, f.session.selectedLayerId), path), raw, `${id} exact draft`);
      f.change(id, value, modes.End);
      close(stored(f.selected(), path), raw, `${id} final`);
      close(f.page.values(f.bridge, f.selected().lut)[display], value, `${id} final UI`);
      assert.equal(f.calls.history, 1, id);
      assert.equal(f.history.length(), 2, id);
      assert.equal(f.calls.updates.length, 1, id);
    }
  });

  test('Click 后平台重复 End 和无变化拖回起点都不重复写入历史', () => {
    for (const id of ['contrast', 'temperature', 'texture', 'geometry-red-scale', 'hsl-hue', 'grading-hue', 'curve-shadow']) {
      const f = controlFixture();
      const value = id === 'geometry-red-scale' ? 3.1 : 31;
      f.change(id, value, modes.Click);
      f.change(id, value, modes.End);
      assert.equal(f.calls.history, 1, id);
      assert.equal(f.history.length(), 2, id);
    }
    const f = controlFixture();
    f.change('contrast', 20, modes.Begin);
    f.change('contrast', 50, modes.Moving);
    f.change('contrast', 0, modes.End);
    assert.equal(f.selected().contrast, 0);
    assert.equal(f.calls.history, 0);
    assert.equal(f.calls.updates.length, 0);
    assert.equal(f.calls.cancelled, 1);
  });

  test('曲线/HSL/分级/LUT/图层控件拖回起点仅丢弃独立草稿，不改配方或历史', () => {
    const newlyDeferred = controls.filter(([id]) => /^(curve-|hsl-|grading-)/.test(id) ||
      ['lut-strength', 'layer-opacity', 'layer-crop'].includes(id));
    assert.equal(newlyDeferred.length, 14);
    for (const [id, display, path, value] of newlyDeferred) {
      const f = controlFixture();
      const original = f.session;
      const base = f.page.values(f.bridge, f.selected().lut)[display];
      f.change(id, base + (value - base) / 2, modes.Begin); f.change(id, value, modes.Moving);
      assert.equal(f.session, original, `${id} Moving 不发布真实会话`);
      assert.equal(f.session.dirty, false, `${id} 不触发自动保存`);
      assert.equal(f.calls.drafts.length, 2, `${id} 真实独立草稿`);
      const draft = f.calls.drafts.at(-1).session;
      close(f.page.values({ ...f.bridge, getSession: () => draft }, Query.layer(draft, draft.selectedLayerId).lut)[display],
        value, `${id} 草稿通过实际 Query 呈现目标值`);
      f.change(id, base, modes.End);
      assert.equal(f.session, original, `${id} 回起点不写入`);
      assert.equal(f.calls.cancelled, 1, `${id} 丢弃预览`);
      close(f.page.values(f.bridge, f.selected().lut)[display], base, `${id} End 实际配方`);
      f.project();
      close(f.panel.cachedControlValue(id, -987, base), base, `${id} End 滑块显示`);
      if (path.startsWith('curve:')) assert.deepEqual(f.selected().adjustments.toneCurve,
        Query.layer(original, original.selectedLayerId).adjustments.toneCurve, `${id} 原曲线节点不重写`);
      assert.equal(f.calls.history, 0, id); assert.equal(f.history.length(), 1, id);
      const updates = f.calls.updates.length;
      f.change(id, value, modes.End);
      assert.equal(f.calls.updates.length, updates, `${id} 重复结束不再改参数`);
    }
  });

  test('曲线/HSL/分级/LUT/透明度与图层裁切的拖动切层不残留未提交配方', () => {
    for (const [id, , , value] of controls.filter(([id]) => /^(curve-|hsl-|grading-)/.test(id) ||
      ['lut-strength', 'layer-opacity', 'layer-crop'].includes(id))) {
      const f = controlFixture(), original = structuredClone(f.session.document);
      f.change(id, value, modes.Begin); f.change(id, value, modes.Moving);
      f.selectLayer(f.session.document.layers[1].id);
      f.change(id, value, modes.End); f.change(id, value, modes.End);
      assert.deepEqual(f.session.document, original, `${id} 两层配方都保持提交前值`);
      assert.equal(f.session.dirty, false, id); assert.equal(f.calls.history, 0, id);
    }
  });

  test('精确输入按可见单位钳制及步进，Submit 后 Blur 不重复提交，非法输入不写入', () => {
    const f = controlFixture();
    f.panel.exactControlId = 'geometry-red-scale';
    f.panel.exactControlText = '9.74';
    f.panel.commitExactEdit('红—青色边偏移', 'geometry-red-scale', -5, 5, 0.1, 1, 0, true);
    close(f.selected().geometry.chromaticAberration.redScale, 1.005, '5‰ → 1.005');
    close(f.page.values(f.bridge).geometryRedScale, 5, 'clamped thumb');
    assert.match(f.panel.exactValueHint, /限制到 5\.0/);
    f.panel.commitExactEdit('红—青色边偏移', 'geometry-red-scale', -5, 5, 0.1, 1, 0, true);
    assert.equal(f.calls.history, 1, 'Blur after Submit sees cleared exactControlId');
    for (const invalid of ['', 'NaN', 'Infinity', '1px']) {
      f.panel.exactControlId = 'contrast'; f.panel.exactControlText = invalid;
      f.panel.commitExactEdit('对比度', 'contrast', -100, 100, 1, 0, 0, true);
      assert.equal(f.selected().contrast, 0);
      assert.equal(f.calls.history, 1);
      assert.match(f.panel.exactValueHint, /有效数值/);
    }
  });

  test('Click 后 End 即使仍携带旧 Builder 起点也只提交一次', () => {
    for (const [id, value, base] of [['contrast', 37, 0], ['hsl-hue', 37, 0], ['curve-shadow', 34, 25]]) {
      const f = controlFixture();
      f.panel.handleSliderChange(id, value, base, modes.Click, true, true);
      f.project();
      f.panel.handleSliderChange(id, value, base, modes.End, true, true);
      f.panel.handleSliderChange(id, value, base, modes.End, true, true);
      assert.equal(f.calls.history, 1, id);
      assert.equal(f.calls.updates.length, 1, id);
      assert.equal(f.history.length(), 2, id);
    }
  });

  test('Undo 后直接点按上一目标值不需要额外 Begin 也必须生效', () => {
    const f = controlFixture();
    f.change('contrast', 37);
    f.undo();
    close(f.panel.cachedControlValue('contrast', -987, 0), 0, 'undo thumb');
    f.change('contrast', 37, modes.Click);
    close(f.selected().contrast, 37, 'new click after undo');
    assert.equal(f.calls.history, 2);
    assert.equal(f.history.length(), 2, '新操作替换旧未来分支');
  });

  test('缓存修订只在图层或色段分区改变时更新，重复选择和拖动不逐帧增加', () => {
    const f = controlFixture();
    const initial = f.chrome.editorAdjustmentUiNonce;
    f.selectLayer(f.session.selectedLayerId);
    f.panel.onSelectCurveChannel('master');
    f.panel.onSelectHslChannel('blue');
    f.panel.onSelectGradingZone('midtones');
    for (const [value, mode] of [[12, modes.Begin], [21, modes.Moving], [31, modes.Moving], [37, modes.End]]) {
      f.change('contrast', value, mode);
      assert.equal(f.chrome.editorAdjustmentUiNonce, initial);
    }
    f.panel.onSelectCurveChannel('red');
    f.panel.onSelectHslChannel('red');
    f.panel.onSelectGradingZone('highlights');
    f.selectLayer(f.session.document.layers[1].id);
    assert.equal(f.chrome.editorAdjustmentUiNonce, initial + 4);
    assert.equal(f.calls.history, 1, '选择改变不创建编辑历史');
  });

  test('切层后迟到的 Moving/End 丢弃旧草稿，不写入新图层；下一次新手势仍可操作', () => {
    const f = controlFixture();
    const first = f.session.selectedLayerId;
    const secondBefore = structuredClone(f.session.document.layers[1]);
    f.change('contrast', 20, modes.Begin);
    f.change('contrast', 40, modes.Moving);
    f.selectLayer(f.session.document.layers[1].id);
    f.change('contrast', 50, modes.Moving);
    f.change('contrast', 50, modes.End);
    close(Query.layer(f.session, first).contrast, 0, 'old layer remains committed value');
    assert.deepEqual(f.selected(), secondBefore, 'new layer must not receive any old draft fields');
    close(Query.selectedNumber(f.session, 'contrast'), 0, 'new layer contrast');
    close(f.panel.cachedControlValue('contrast', -987, 0), 0, 'old event must not replace thumb');
    assert.equal(f.calls.history, 0);
    assert.equal(f.calls.drafts.length, 2);
    assert.equal(f.calls.cancelled, 1);
    f.change('contrast', 25, modes.Begin);
    f.change('contrast', 50, modes.End);
    close(f.selected().contrast, 50, 'fresh gesture');
    assert.equal(f.calls.history, 1);
  });

  test('切层后重复迟到的 End 都无权提交：首次丢弃不能让下一次写入新图层', () => {
    const f = controlFixture();
    f.change('contrast', 20, modes.Begin);
    f.selectLayer(f.session.document.layers[1].id);
    const before = JSON.stringify(f.session);
    for (const mode of [modes.End, modes.End, modes.Moving, modes.End]) {
      f.change('contrast', 50, mode);
      assert.equal(JSON.stringify(f.session), before);
      close(f.panel.cachedControlValue('contrast', -987, 0), 0, '新图层显示真实对比度');
      assert.equal(f.calls.history, 0);
    }
    assert.equal(f.calls.drafts.length, 1);
    assert.equal(f.calls.cancelled, 1, '旧手势只终止一次');
  });

  test('切层后开始色温手势，旧对比度 End/Moving 不能写入也不能结束新手势', () => {
    const f = controlFixture();
    f.change('contrast', 20, modes.Begin);
    f.selectLayer(f.session.document.layers[1].id);
    f.change('temperature', 10, modes.Begin);
    const before = JSON.stringify(f.session), draftCount = f.calls.drafts.length;
    const cancelled = f.calls.cancelled;
    for (const mode of [modes.End, modes.Moving, modes.End]) f.change('contrast', 50, mode);
    assert.equal(JSON.stringify(f.session), before);
    assert.equal(f.calls.history, 0); assert.equal(f.calls.drafts.length, draftCount);
    assert.equal(f.calls.cancelled, cancelled, '旧控件不能终止当前色温预览');
    assert.equal(f.panel.activeGestureControlId, 'temperature');
    close(f.panel.cachedControlValue('temperature', -987, 0), 10, '保留新手势滑块');
    f.change('temperature', 30, modes.Moving); f.change('temperature', 30, modes.End);
    close(f.selected().adjustments.temperature, 30, '新手势正常完成');
    close(f.selected().contrast, 0, '旧控件没有写入');
    assert.equal(f.calls.history, 1);
  });

  test('所有控件的无主 Moving/End 都不产生草稿、参数写入或历史', () => {
    for (const [id, , , value] of controls) {
      const f = controlFixture(), before = JSON.stringify(f.session);
      for (const mode of [modes.Moving, modes.End, modes.End]) f.change(id, value, mode);
      assert.equal(JSON.stringify(f.session), before, id);
      assert.equal(f.calls.history, 0, id); assert.equal(f.calls.updates.length, 0, id);
      assert.equal(f.calls.drafts.length, 0, id); assert.equal(f.calls.live.length, 0, id);
      assert.equal(f.panel.liveControlId, '', id);
    }
  });

  test('API24 无 Begin 但具有当前触摸凭据的首个 Moving 会立即建立草稿并正常提交', () => {
    const f = controlFixture();
    f.armTouch('contrast');
    f.change('contrast', 24, modes.Moving);
    assert.equal(f.calls.drafts.length, 1);
    assert.equal(f.calls.drafts[0].begin, true);
    f.change('contrast', 41, modes.Moving);
    assert.equal(f.calls.drafts.length, 2);
    f.releaseTouch('contrast');
    f.change('contrast', 41, modes.End);
    close(f.selected().contrast, 41, 'implicit Begin gesture commits the final value');
    assert.equal(f.calls.history, 1);
  });

  test('Click 接管旧手势后，任意重复 End 不能写入旧控件或改动已提交目标', () => {
    const f = controlFixture();
    f.change('contrast', 20, modes.Begin);
    f.change('temperature', 30, modes.Click);
    const before = JSON.stringify(f.session);
    for (const id of ['contrast', 'temperature']) {
      f.change(id, 70, modes.Moving); f.change(id, 70, modes.End); f.change(id, 80, modes.End);
    }
    assert.equal(JSON.stringify(f.session), before);
    close(f.selected().contrast, 0, '旧拖动未提交');
    close(f.selected().adjustments.temperature, 30, 'Click 结果保持');
    assert.equal(f.calls.history, 1);
  });

  test('重置/精确输入是独立命令，不能随后被先前手势的迟到 End 覆盖', () => {
    for (const command of ['reset', 'exact']) {
      const f = controlFixture();
      f.change('contrast', 20, modes.Begin);
      if (command === 'reset') f.panel.resetControl('contrast', 20, 0, true);
      else {
        f.panel.beginExactEdit('contrast', 0, 0, 0); f.panel.exactControlText = '18';
        f.panel.commitExactEdit('对比度', 'contrast', -100, 100, 1, 0, 0, true);
      }
      const before = JSON.stringify(f.session), count = f.calls.history;
      f.change('contrast', 50, modes.End); f.change('contrast', 70, modes.End);
      assert.equal(JSON.stringify(f.session), before, command);
      assert.equal(f.calls.history, count, command);
      close(f.selected().contrast, command === 'reset' ? 0 : 18, command);
    }
  });

  test('HSL、分级和曲线切换后旧结束事件重复到达，也不能写入新色段或分区', () => {
    for (const [id, changeContext, readCurrent, neutral] of [
      ['hsl-hue', f => f.panel.onSelectHslChannel('red'), f => f.page.values(f.bridge).hslHue, 0],
      ['grading-saturation', f => f.panel.onSelectGradingZone('highlights'), f => f.page.values(f.bridge).gradingSaturation, 0],
      ['curve-shadow', f => f.panel.onSelectCurveChannel('red'), f => f.page.values(f.bridge).curveShadow, 25]
    ]) {
      const f = controlFixture(); f.change(id, 20, modes.Begin); changeContext(f); f.project();
      const before = JSON.stringify(f.session);
      f.change(id, 35, modes.End); f.change(id, 45, modes.End); f.change(id, 40, modes.Moving);
      assert.equal(JSON.stringify(f.session), before, id);
      close(readCurrent(f), neutral, id); assert.equal(f.calls.history, 0, id);
    }
  });

  test('新建调整图层、复制其它图层和删除当前层的隐式切层也刷新实际参数', () => {
    for (const action of ['create', 'duplicate', 'delete']) {
      const f = controlFixture();
      f.change('contrast', 37);
      const originalId = f.session.selectedLayerId;
      const revision = f.chrome.editorAdjustmentUiNonce;
      if (action === 'create') f.createAdjustmentLayer();
      else if (action === 'duplicate') f.duplicateLayer(f.session.document.layers[1].id);
      else f.deleteLayer(originalId);
      assert.match(f.chrome.editorStatusMessage, /已创建|已复制|已删除/, action);
      assert.notEqual(f.session.selectedLayerId, originalId, action);
      assert.equal(f.chrome.editorAdjustmentUiNonce, revision + 1, action);
      close(Query.selectedNumber(f.session, 'contrast'), 0, `${action} selected recipe`);
      close(f.panel.cachedControlValue('contrast', -987, 0), 0, `${action} displayed thumb`);
      f.change('contrast', 37);
      close(Query.selectedNumber(f.session, 'contrast'), 37, `${action} fresh command`);
    }
  });

  test('手势期间图层被锁定后松手只结束草稿，精确输入不能绕过锁定', () => {
    const f = controlFixture();
    f.change('contrast', 20, modes.Begin);
    f.session = Editor.toggleLayerLock(f.session, f.session.selectedLayerId);
    f.project();
    f.change('contrast', 37, modes.End);
    f.panel.exactControlId = 'contrast'; f.panel.exactControlText = '18';
    f.panel.commitExactEdit('对比度', 'contrast', -100, 100, 1, 0, 0, true);
    close(f.selected().contrast, 0, 'locked recipe');
    assert.equal(f.calls.history, 0);
    assert.equal(f.calls.updates.length, 0);
    assert.equal(f.calls.cancelled, 1);
    assert.equal(f.panel.activeGestureControlId, '');
    close(f.panel.cachedControlValue('contrast', -987, 0), 0, 'locked thumb must not retain an abandoned draft');
  });

  test('精确输入的失焦晚于切层或色段分区变化时不能写入新的目标', () => {
    for (const [id, changeContext] of [['contrast', f => f.selectLayer(f.session.document.layers[1].id)],
      ['hsl-hue', f => f.panel.onSelectHslChannel('red')],
      ['grading-saturation', f => f.panel.onSelectGradingZone('highlights')]]) {
      const f = controlFixture();
      f.panel.beginExactEdit(id, 0, 0, 0);
      f.panel.exactControlText = '37';
      changeContext(f); f.project();
      const before = JSON.stringify(f.session);
      f.panel.commitExactEdit('调整', id, -100, 100, 1, 0, 0, true);
      assert.equal(JSON.stringify(f.session), before, id);
      assert.equal(f.calls.history, 0, id);
      assert.equal(f.panel.exactControlId, '', id);
      close(f.panel.cachedControlValue(id, -987, 0), 0, `${id} new context`);
    }
  });

  test('单项重置后重新选择重置前的同一数值仍必须提交', () => {
    const f = controlFixture();
    f.change('contrast', 37);
    f.panel.resetControl('contrast', 37, 0, true);
    close(f.selected().contrast, 0, 'reset');
    f.change('contrast', 37);
    close(f.selected().contrast, 37, 'repeat after reset');
    assert.equal(f.calls.history, 3);
  });

  test('精确数值输入改变参数后，再点按先前滑块目标也必须生效', () => {
    const f = controlFixture();
    f.change('contrast', 37);
    f.panel.exactControlId = 'contrast'; f.panel.exactControlText = '18';
    f.panel.commitExactEdit('对比度', 'contrast', -100, 100, 1, 0, 37, true);
    close(f.selected().contrast, 18, 'typed value');
    f.change('contrast', 37);
    close(f.selected().contrast, 37, 'repeat after typed value');
    assert.equal(f.calls.history, 3);
  });

  test('Undo 改变外部修订后，再次拖至上一操作同值仍必须生效并生成新历史', () => {
    for (const [id, , path, value, raw = value] of controls.filter(([id]) =>
      ['contrast', 'temperature', 'texture', 'geometry-red-scale'].includes(id))) {
      const f = controlFixture();
      f.change(id, value);
      f.undo();
      close(f.panel.cachedControlValue(id, -987, 0), 0, `${id} undo thumb`);
      f.change(id, value / 2, modes.Begin);
      f.change(id, value, modes.End);
      close(stored(f.selected(), path), raw, `${id} repeated after undo`);
      assert.equal(f.calls.history, 2);
      assert.equal(f.history.length(), 2, '替换 undo 后的未来分支，而非保留旧 redo');
    }
  });

  test('通过实际 Index 选择链切层后，滑块立即显示新图层的实际 Query 值', () => {
    const f = controlFixture();
    f.change('contrast', 37);
    const first = f.session.selectedLayerId;
    const second = f.session.document.layers[1].id;
    f.selectLayer(second);
    assert.equal(f.session.selectedLayerId, second);
    assert.deepEqual(f.session.selectedLayerIds, [second]);
    assert.equal(f.calls.history, 1, '选择图层本身不新增编辑历史');
    assert.equal(f.calls.updates.at(-1), false, '实际选择控制器要求无历史发布');
    close(Query.layer(f.session, first).contrast, 37, 'first recipe retained');
    close(Query.selectedNumber(f.session, 'contrast'), 0, 'actual selected query');
    close(f.page.values(f.bridge).contrast, 0, 'actual panel values');
    close(f.panel.contrastValue, 0, 'actual Index scalar binding');
    close(f.panel.cachedControlValue('contrast', -987, 0), 0, 'visible thumb must follow query');
  });

  test('切换图层后，同一控件同一目标值不能被上个图层的提交缓存吞掉', () => {
    const f = controlFixture();
    f.change('contrast', 37);
    const first = f.session.selectedLayerId;
    const second = f.session.document.layers[1].id;
    f.selectLayer(second);
    close(f.panel.cachedControlValue('contrast', -987, 0), 0, 'second layer thumb');
    f.change('contrast', 37);
    close(Query.layer(f.session, first).contrast, 37, 'first layer unchanged');
    close(Query.layer(f.session, second).contrast, 37, 'second layer changed');
    assert.equal(f.calls.history, 2);
  });

  test('通过实际 Index 切换 HSL 通道后立即显示该通道值，而非前一个通道缓存', () => {
    const f = controlFixture();
    f.change('hsl-hue', 37);
    f.panel.onSelectHslChannel('red');
    f.project();
    close(f.page.values(f.bridge).hslHue, 0, 'actual red recipe');
    close(f.panel.cachedControlValue('hsl-hue', -987, 0), 0, 'red thumb');
    f.change('hsl-hue', 37);
    close(f.selected().adjustments.hsl.red.hue, 37, 'red must accept same target');
    close(f.selected().adjustments.hsl.blue.hue, 37, 'blue retained');
  });

  test('通过实际 Index 切换分级明暗区域后立即显示该区域值并允许相同目标', () => {
    const f = controlFixture();
    f.change('grading-saturation', 26);
    f.panel.onSelectGradingZone('highlights');
    f.project();
    close(f.page.values(f.bridge).gradingSaturation, 0, 'actual highlight recipe');
    close(f.panel.cachedControlValue('grading-saturation', -987, 0), 0, 'highlight thumb');
    f.change('grading-saturation', 26);
    close(f.selected().adjustments.colorGrading.highlights.saturation, 26, 'highlight write');
    close(f.selected().adjustments.colorGrading.midtones.saturation, 26, 'midtones retained');
  });
});
