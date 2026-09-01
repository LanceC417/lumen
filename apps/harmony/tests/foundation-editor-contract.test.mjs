import assert from 'node:assert/strict';
import fs from 'node:fs';
import test, { describe } from 'node:test';

function source(relativePath) {
  return fs.readFileSync(new URL(relativePath, import.meta.url), 'utf8');
}

const dockSource = source('../entry/src/main/ets/components/LumenEditorBottomDock.ets');
const foundationSource = source('../entry/src/main/ets/components/LumenEditorFoundationPanels.ets');
const adjustmentSource = source('../entry/src/main/ets/components/LumenEditorAdjustmentPanel.ets');
const layersSource = source('../entry/src/main/ets/components/LumenEditorLayersPanel.ets');
const pageSource = source('../entry/src/main/ets/pages/Index.ets');
const commandSource = source('../entry/src/main/ets/pages/EditorCommandPageController.ets');
const homeSource = source('../entry/src/main/ets/components/LumenHomeComponents.ets');
const homeControllerSource = source('../entry/src/main/ets/pages/HomePageController.ets');
const presetSource = source('../entry/src/main/ets/services/editor/AdjustmentPresetRepositoryService.ets');
const presetDialogSource = source('../entry/src/main/ets/components/LumenEditorLibraryDialogs.ets');
const exportDialogSource = source('../entry/src/main/ets/components/LumenEditorExportDialog.ets');
const exportServiceSource = source('../entry/src/main/ets/services/render/CanvasExportService.ets');
const maskPageSource = source('../entry/src/main/ets/pages/LayerMaskPageController.ets');
const maskDialogSource = source('../entry/src/main/ets/components/LumenLayerMaskDialog.ets');
const maskServiceSource = source('../entry/src/main/ets/services/editor/RasterMaskService.ets');

describe('V1 基础专业能力产品合同', () => {
  test('底部只公开调整、局部、图层和裁切四个基础模式', () => {
    assert.match(dockSource, /'adjust' \| 'local' \| 'layers' \| 'crop'/);
    for (const tuple of [
      "'slider', '调整', 'adjust'", "'mask', '局部', 'local'",
      "'layers', '图层', 'layers'", "'crop', '裁切', 'crop'"
    ]) assert.match(dockSource, new RegExp(tuple));
    assert.doesNotMatch(dockSource, /groupButton\([^\n]*(HDR|全景|景深|星轨|延时)/);
    assert.match(pageSource, /basicOnly: this\.chromeState\.editorDockGroup === 'crop'/);
  });

  test('整体调整公开细节、曲线、HSL、色彩分级、LUT、滤镜与参数同步', () => {
    for (const label of ['纹理', '清晰度', '去朦胧', '锐化', '降噪', '曲线', 'HSL', '色彩分级']) {
      assert.match(adjustmentSource, new RegExp(label));
    }
    for (const label of ['滤镜与预设', '3D LUT', '同步参数']) {
      assert.match(foundationSource, new RegExp(label));
    }
    assert.match(adjustmentSource, /'texture'[\s\S]{0,120}true, true/);
    assert.match(adjustmentSource, /'noise-reduction'[\s\S]{0,120}true, true/);
    assert.match(adjustmentSource, /acceptControlCommit\(id, nextValue\)/);
  });

  test('局部模式提供蒙版、范围、修复和仿制且亮度范围直接执行', () => {
    for (const id of ['mask-brush', 'linear-mask', 'radial-mask', 'luminance-mask',
      'selection-brush', 'sky-mask', 'ground-mask', 'star-mask', 'heal', 'clone']) {
      assert.match(foundationSource, new RegExp(id));
    }
    assert.match(commandSource, /id === 'luminance-mask'\) bridge\.maskAction\('luminance'\)/);
    assert.match(pageSource, /gateMaskTools: \(\): boolean => true/);
  });

  test('一键语义蒙版展示真实进度、限制分析尺寸并拒绝空识别', () => {
    assert.match(pageSource, /layerMaskPageController\.dockAction\(this\.layerMaskPageBridge\(\), action\)/);
    assert.match(maskPageSource, /open\(bridge, false\)/);
    assert.match(maskDialogSource, /识别中 \$\{Math\.round\(this\.semanticProgress \* 100\)\}%/);
    assert.match(maskServiceSource, /SKY_MASK_ANALYSIS_LONGEST_EDGE: number = 1_280/);
    assert.match(maskServiceSource, /STAR_MASK_ANALYSIS_LONGEST_EDGE: number = 2_048/);
    assert.match(maskServiceSource, /NO_CONFIDENT_REGION/);
  });

  test('图层模式支持图片、像素、文字、形状、调整图层、组与常用属性', () => {
    for (const label of ['像素', '图片', '文字', '形状', '调整', '图层组']) {
      assert.match(layersSource, new RegExp(`addChoice\\('${label}'`));
    }
    assert.match(layersSource, /Slider\(\{ value: this\.selectedOpacity/);
    assert.match(layersSource, /混合模式 · \$\{this\.selectedBlendModeLabel\}/);
    assert.match(pageSource, /onAddImage:[\s\S]{0,100}importPageController\.file/);
    assert.match(pageSource, /gateAddLayer: \(\): boolean => true/);
    assert.match(pageSource, /activeGlobalDialog\(\) === 'general-layer'\) this\.generalLayerDialog\(\)/);
    assert.match(commandSource, /action === 'duplicate-layer'\) bridge\.duplicateLayer\(\)/);
    assert.match(commandSource, /action === 'delete-layer'\) bridge\.deleteLayer\(\)/);
  });

  test('RAW、内置滤镜和专业输出使用现有非破坏管线', () => {
    assert.doesNotMatch(homeSource, /打开 RAW 原片|RAW 显影 · 暂未开放/);
    assert.match(source('../entry/src/main/ets/services/raw/RawFormatPolicy.ts'), /rawReleaseReady\(/);
    assert.match(homeControllerSource, /id === 'raw'\) bridge\.importRaw\(\)/);
    assert.match(pageSource, /rawDevelopmentPageBridge\(\): RawDevelopmentPageBridge[\s\S]{0,600}gateWorkflow: \(\): boolean => true/);
    assert.equal((presetSource.match(/\.builtIn\('builtin-/g) ?? []).length, 6);
    assert.match(presetDialogSource, /if \(preset\.builtIn !== true\)/);
    assert.match(exportDialogSource, /Button\(lumenText\('TIFF · 16 位容器', this\.language\)\)/);
    assert.match(exportDialogSource, /当前有效精度 8 位/);
    assert.match(exportDialogSource, /Slider\(\{ value: this\.draft\.outputSharpening/);
    assert.match(exportServiceSource, /Tiff16Encoder\.encode/);
    assert.match(exportServiceSource, /normalized\.outputSharpening > 0/);
  });
});
