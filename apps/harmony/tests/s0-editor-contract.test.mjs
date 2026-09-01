import assert from 'node:assert/strict';
import fs from 'node:fs';
import test, { describe } from 'node:test';

const panelSource = fs.readFileSync(
  new URL('../entry/src/main/ets/components/LumenEditorAdjustmentPanel.ets', import.meta.url),
  'utf8'
);
const adjustmentControllerSource = fs.readFileSync(
  new URL('../entry/src/main/ets/pages/EditorAdjustmentPageController.ets', import.meta.url),
  'utf8'
);
const documentControllerSource = fs.readFileSync(
  new URL('../entry/src/main/ets/pages/EditorDocumentPageController.ets', import.meta.url),
  'utf8'
);
const pageSource = fs.readFileSync(
  new URL('../entry/src/main/ets/pages/Index.ets', import.meta.url),
  'utf8'
);
const canvasSource = fs.readFileSync(
  new URL('../entry/src/main/ets/components/LumenEditorCanvasLayer.ets', import.meta.url),
  'utf8'
);
const controlsSource = fs.readFileSync(
  new URL('../entry/src/main/ets/components/LumenControls.ets', import.meta.url),
  'utf8'
);
const ambientChromeSource = fs.readFileSync(
  new URL('../entry/src/main/ets/components/LumenEditorAmbientChrome.ets', import.meta.url),
  'utf8'
);
const foundationPanelsSource = fs.readFileSync(
  new URL('../entry/src/main/ets/components/LumenEditorFoundationPanels.ets', import.meta.url),
  'utf8'
);
const sessionServiceSource = fs.readFileSync(
  new URL('../entry/src/main/ets/services/editor/EditorSessionService.ets', import.meta.url),
  'utf8'
);

describe('S0 editor interaction contract', () => {
  test('参数值支持精确输入、范围限制与分组重置', () => {
    assert.match(panelSource, /if \(this\.exactControlId === id\) \{[\s\S]*TextInput\(\{ text: this\.exactControlText \}\)/);
    assert.match(panelSource, /Button\(this\.formattedValue\(id, value, decimals, suffix, resetValue\)/);
    assert.match(panelSource, /Math\.max\(minimum, Math\.min\(maximum, parsed\)\)/);
    assert.match(panelSource, /onResetSection/);
    assert.match(adjustmentControllerSource, /resetSection\(bridge: EditorAdjustmentPageBridge/);
    assert.match(panelSource, /Button\(lumenText\('重置所有', this\.language\)\)/);
    assert.match(adjustmentControllerSource, /resetAll\(bridge: EditorAdjustmentPageBridge/);
    assert.match(sessionServiceSource,
      /resetAllLayerAdjustments[\s\S]*?neutralAdjustmentsForLayer\(layer\)[\s\S]*?highlightBloom = 0[\s\S]*?gradientSmoothing = 0[\s\S]*?nextLayer\.lut = undefined/,
      'reset all preserves the engine and atomically clears hidden effects, LUT and visible sliders');
    assert.match(adjustmentControllerSource,
      /const resetSession = EditorAdjustmentController\.resetAll[\s\S]{0,520}resetNeutralPreview\(layerId, resetSession\)/,
      'reset all must publish parameters and remove the stale rendered frame as one explicit transaction');
    assert.match(adjustmentControllerSource,
      /editorAdjustmentUiNonce \+= 1[\s\S]{0,100}editorAdjustmentNeutralResetRevision = bridge\.chrome\.editorAdjustmentUiNonce/,
      'reset all must invalidate the local slider cache in the same transaction');
  });

  test('基础滑轨通过独立标量同步，切换控件不会回显旧值', () => {
    for (const field of ['exposure', 'brightness', 'contrast', 'highlights', 'shadows', 'whites',
      'blacks', 'temperature', 'tint', 'vibrance', 'saturation']) {
      assert.match(panelSource, new RegExp(`@Prop ${field}Value: number`));
      assert.match(pageSource, new RegExp(`${field}Value:`));
    }
    assert.match(panelSource,
      /precisionSlider\('色温', 'temperature', this\.temperatureValue,[\s\S]*?precisionSlider\('色调', 'tint', this\.tintValue,/,
      'temperature and tint must not share a stale nested values snapshot');
    assert.doesNotMatch(pageSource, /ForEach\(\[this\.chromeState\.editorAdjustmentUiNonce\]/,
      'a stable ForEach item builder would freeze every adjustment prop at its first snapshot');
    assert.match(panelSource, /localControlIds:[\s\S]{0,180}localControlValues:[\s\S]{0,180}localValuesRevision:/);
    assert.match(panelSource,
      /cachedControlValue\(id:[\s\S]{0,360}this\.localControlIds\.indexOf\(id\)/,
      'each touched control must retain its own displayed value for the current external revision');
    assert.match(panelSource,
      /return this\.externalControlValue\(id, fallback\)/,
      'history navigation must bypass frozen Builder number parameters');
    assert.match(panelSource,
      /externalControlValue[\s\S]{0,500}id === 'highlights'[\s\S]{0,80}this\.highlightsValue/,
      'history restoration must read the current scalar highlights prop');
    assert.match(panelSource,
      /rememberControlValue\(id:[\s\S]{0,720}ids\.push\(id\)[\s\S]{0,220}values\[index\] = value/,
      'moving one color control must update only that control cache instead of replacing its sibling');
    assert.match(panelSource,
      /const completed = mode === SliderChangeMode\.End \|\| mode === SliderChangeMode\.Click;[\s\S]{0,220}const accepted = completed && changed && this\.acceptControlCommit\(id, nextValue\);[\s\S]{0,160}if \(accepted\) \{[\s\S]{0,100}this\.rememberControlValue/,
      'the multi-control cache must update only after an accepted gesture end so live input cannot retarget siblings');
    assert.match(panelSource,
      /lastCommittedControlId === id[\s\S]{0,120}lastCommittedControlValue - value/,
      'API 23 Click and End callbacks for one value must create only one history node');
    assert.match(panelSource,
      /const gestureBase = mode !== SliderChangeMode\.Click[\s\S]{0,260}const changed = Math\.abs\(nextValue - gestureBase\)[\s\S]{0,100}completed && changed/,
      'a vertical scroll or released no-op must not create an adjustment history node');
    for (const field of ['texture', 'clarity', 'dehaze', 'sharpening', 'noiseReduction',
      'vignette', 'glow', 'highlightBloom', 'gradientSmoothing', 'geometryK1', 'geometryK2',
      'geometryK3', 'geometryP1', 'geometryP2', 'geometryRedScale', 'geometryBlueScale',
      'geometryVignetteAmount', 'geometryVignetteFalloff', 'geometryHorizon',
      'geometryVerticalPerspective', 'geometryHorizontalPerspective', 'geometryScale',
      'layerX', 'layerY', 'layerScale', 'layerRotation']) {
      assert.match(panelSource, new RegExp(`@Prop ${field}Value: number`));
      assert.match(pageSource, new RegExp(`${field}Value:`));
    }
    assert.match(panelSource,
      /precisionSlider\('纹理', 'texture', this\.textureValue,[\s\S]*?precisionSlider\('清晰度', 'clarity', this\.clarityValue,/,
      'detail controls must not depend on a stale nested values snapshot');
    assert.match(panelSource,
      /precisionSlider\('镜头畸变', 'geometry-k1', this\.geometryK1Value,[\s\S]*?precisionSlider\('边缘畸变微调', 'geometry-k2', this\.geometryK2Value,/,
      'optics controls must not depend on a stale nested values snapshot');
    assert.match(panelSource, /advancedOpticsExpanded[\s\S]*?高级镜头模型/,
      'calibration coefficients must be disclosed behind a user-facing advanced group');
    assert.doesNotMatch(panelSource, /桶形 \/ 枕形 k1|高阶畸变 k2|切向畸变 p1/,
      'raw Brown-Conrady symbols must not be exposed as primary product labels');
    assert.match(panelSource,
      /红—青色边偏移[\s\S]{0,180}-5, 5, '‰'[\s\S]{0,260}蓝—黄色边偏移[\s\S]{0,180}-5, 5, '‰'/,
      'chromatic aberration controls must expose a narrow, neutral-at-zero per-mille range');
    assert.match(panelSource, /镜头暗角补偿[\s\S]{0,260}0, 100, '%'/,
      'lens vignetting correction must be distinguished from the creative vignette effect');
    assert.match(adjustmentControllerSource,
      /geometryRedScale: \(geometry\.redScale - 1\) \* 1000[\s\S]{0,200}geometryVignetteAmount: geometry\.vignetteAmount \* 100/,
      'stored optical ratios must be converted to understandable inspector units');
  });

  test('裁切提供四边自由调整、常用比例与应用取消事务', () => {
    for (const id of ['geometry-crop-left', 'geometry-crop-top', 'geometry-crop-right',
      'geometry-crop-bottom']) {
      assert.match(panelSource, new RegExp(id));
    }
    assert.match(panelSource, /cropRatioButton\('16:9', 16, 9\)/);
    assert.match(panelSource, /onApplyCrop/);
    assert.match(panelSource, /onCancelCrop/);
    assert.match(adjustmentControllerSource, /applyCropRatio\(/);
    assert.match(pageSource, /cropDraftBase/);
    assert.match(pageSource, /applyCropDraft/);
    assert.match(pageSource, /cancelCropDraft/);
    assert.match(pageSource, /documentSignature\(this\.editorSession\)/);
    assert.match(pageSource, /externalValueRevision: this\.chromeState\.editorAdjustmentUiNonce/);
  });

  test('裁切草稿期抑制自动保存，检查器可收起并在窄屏隐藏', () => {
    assert.match(documentControllerSource, /autoSaveSuppressed/);
    assert.match(documentControllerSource, /dirty && !bridge\.autoSaveSuppressed\(\)/);
    assert.match(documentControllerSource, /publishHistoryRestore[\s\S]*scheduleAutoSave\(bridge\)/);
    assert.match(documentControllerSource,
      /const restoredSession = EditorSessionService\.cloneSession\(restore\.session\);[\s\S]*?restoredSession\.dirty = true/,
      'undo and redo must be persisted even when the historical snapshot was previously saved');
    assert.match(pageSource, /editorInspectorVisible && this\.chromeState\.viewportWidth >= 760/);
    assert.match(foundationPanelsSource, /Button\(lumenText\('收起', this\.language\)\)/);
    assert.match(pageSource, /LumenEditorInspectorRevealButton/);
    assert.match(ambientChromeSource, /展开\$\{this\.label\}/);
  });

  test('直方图附近可分别开启像素级高光和阴影警告', () => {
    assert.match(panelSource, /高光警告/);
    assert.match(panelSource, /阴影警告/);
    assert.match(canvasSource, /highlightClippingWarningUri/);
    assert.match(canvasSource, /shadowClippingWarningUri/);
    assert.match(canvasSource, /hitTestBehavior\(HitTestMode\.Transparent\)/);
    assert.match(panelSource, /RGB 直方图/);
    assert.match(panelSource, /histogramRedBins/);
    assert.match(panelSource, /histogramGreenBins/);
    assert.match(panelSource, /histogramBlueBins/);
  });

  test('公共图标按钮支持可读的无障碍标签', () => {
    assert.match(controlsSource, /accessibleLabel/);
    assert.match(controlsSource, /accessibilityText\(lumenText\(this\.accessibleLabel/);
  });
});
