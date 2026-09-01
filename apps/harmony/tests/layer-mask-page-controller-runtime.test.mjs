import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import { loadRenderProduction as production } from './helpers/render-production-fixture.mjs';

const normalize = production('services/editor/LayerMaskPlacementMath.ts', 'normalizeLayerMaskPlacement');
const linear = production('services/editor/LayerMaskPlacementMath.ts', 'linearGradientSpecFromPlacement', {
  normalizeLayerMaskPlacement: normalize
});
const radial = production('services/editor/LayerMaskPlacementMath.ts', 'radialGradientSpecFromPlacement', {
  normalizeLayerMaskPlacement: normalize
});
const hasExtent = production('services/editor/LayerMaskPlacementMath.ts', 'layerMaskPlacementHasExtent');

class FakeLayerMaskController {
  static linearDefaults = 0;
  static linearSpecs = [];
  static combinationBases = [];
  static gradientEdits = [];
  static radialDefaults = 0;
  static brushReferenceWidths = [];
  static reset() {
    FakeLayerMaskController.linearDefaults = 0;
    FakeLayerMaskController.linearSpecs = [];
    FakeLayerMaskController.combinationBases = [];
    FakeLayerMaskController.gradientEdits = [];
    FakeLayerMaskController.radialDefaults = 0;
    FakeLayerMaskController.brushReferenceWidths = [];
  }
  static maskSize(layer, fallback) {
    return layer?.maskWidth !== undefined && layer?.maskHeight !== undefined
      ? { width: layer.maskWidth, height: layer.maskHeight }
      : (fallback ?? { width: 900, height: 600 });
  }
  semanticRunning() { return false; }
  resetForOpen() {}
  createSolid() { return Promise.resolve(); }
  createLinear() { FakeLayerMaskController.linearDefaults += 1; return Promise.resolve(); }
  createRadial() { FakeLayerMaskController.radialDefaults += 1; return Promise.resolve(); }
  pasteSelected() { return Promise.resolve(); }
  createLinearWithSpec(_bridge, spec, combinationBase, gradientEdit) {
    FakeLayerMaskController.linearSpecs.push(spec);
    FakeLayerMaskController.combinationBases.push(combinationBase);
    FakeLayerMaskController.gradientEdits.push(gradientEdit);
    return Promise.resolve();
  }
  commitBrushStroke(_bridge, _points, referenceWidth) {
    FakeLayerMaskController.brushReferenceWidths.push(referenceWidth);
    return Promise.resolve();
  }
}

const selectedLayer = {
  id: 'photo', type: '图像', assetUri: 'file:///photo.png', locked: false,
  width: 900, height: 600, scaleX: 1, scaleY: 1, rasterWidth: 4500, rasterHeight: 3000,
  maskWidth: 900, maskHeight: 600, maskUri: 'file:///mask.png'
};
const query = {
  selectedMaskLayer: () => selectedLayer,
  selectedHasMask: () => true,
  selectedMaskUsesCanvasPreview: () => false,
  layer: () => selectedLayer
};
const TouchType = { Down: 'down', Move: 'move', Up: 'up', Cancel: 'cancel' };

const Page = production('pages/LayerMaskPageController.ets', 'LayerMaskPageController', {
  LayerMaskController: FakeLayerMaskController,
  EditorPageQuery: query,
  EditorSessionService: {},
  editorBrushPressure: () => 1,
  normalizeLayerMaskPlacement: normalize,
  linearGradientSpecFromPlacement: linear,
  radialGradientSpecFromPlacement: radial,
  layerMaskPlacementHasExtent: hasExtent,
  GROUP_LAYER_TYPE: '图层组',
  ADJUSTMENT_LAYER_TYPE: '调整图层',
  TouchType
});

function state() {
  return {
    showLayerMaskDialog: false, layerMaskBusy: false, layerMaskMessage: '',
    layerMaskCombineMode: 'replace', layerMaskPaintMode: 'erase',
    layerMaskBrushRadius: 42, layerMaskBrushHardness: 65, layerMaskBrushFlow: 65,
    layerMaskGradientMode: '', layerMaskGradientActive: false,
    layerMaskGradientStartX: 0.5, layerMaskGradientStartY: 0,
    layerMaskGradientEndX: 0.5, layerMaskGradientEndY: 1,
    layerMaskGradientHardness: 25,
    layerMaskOverlayVisible: false,
    layerMaskLuminanceMinimum: 80, layerMaskLuminanceMaximum: 255, layerMaskLuminanceFeather: 24,
    layerMaskTargetRed: 80, layerMaskTargetGreen: 130, layerMaskTargetBlue: 210,
    layerMaskColorTolerance: 70, layerMaskColorFeather: 45,
    layerMaskSkySensitivity: 55, layerMaskSkyFeather: 6, layerMaskSkyEdgeProtection: 68,
    layerMaskStarSensitivity: 58, layerMaskStarRadius: 2.5, layerMaskStarMinimumBrightness: 72,
    layerMaskSemanticProgress: 0, hasCopiedLayerMask: false
  };
}

function bridge() {
  const maskState = state();
  return {
    state: maskState,
    chrome: { viewportWidth: 1200, viewportHeight: 800, editorDockGroup: 'adjust', editorInspectorVisible: false,
      editorStatusMessage: '' },
    preview: { canvasCompositePreviewUri: '', canvasCompositePreviewStale: false },
    getContext: () => ({}), getSession: () => ({ selectedLayerId: 'photo', document: { importedAsset: {} } }),
    gateMaskTools: () => true, updateSession: () => {}, removeAdjustmentPreview: () => {},
    requestAdjustmentPreview: () => {}, requestCanvasPreview: () => {}, pushHistory: () => {}
  };
}

function touch(type, x, y) {
  const point = { x, y, pressure: 1 };
  return { type, touches: type === TouchType.Up ? [] : [point], changedTouches: [point] };
}

describe('蒙版主画布交互控制器', () => {
  test('打开蒙版只切换到局部检查器，不再要求弹窗承载画布', async () => {
    const page = new Page();
    const b = bridge();
    await page.open(b, false);
    assert.equal(b.state.showLayerMaskDialog, true);
    assert.equal(b.chrome.editorDockGroup, 'local');
    assert.equal(b.chrome.editorInspectorVisible, true);
    assert.equal(b.state.layerMaskOverlayVisible, true);
  });

  test('第一次点击保留旧默认生成，随后主画布拖动才提交自定义几何', async () => {
    FakeLayerMaskController.reset();
    const page = new Page();
    const b = bridge();
    page.action(b, 'linear');
    assert.equal(FakeLayerMaskController.linearDefaults, 1);
    assert.equal(b.state.layerMaskGradientMode, 'linear');
    assert.deepEqual([
      b.state.layerMaskGradientStartX, b.state.layerMaskGradientStartY,
      b.state.layerMaskGradientEndX, b.state.layerMaskGradientEndY
    ], [0.5, 0, 0.5, 1]);

    selectedLayer.maskUri = 'file:///first-gradient-result.png';
    page.touch(b, touch(TouchType.Down, 180, 120), 900, 600);
    page.touch(b, touch(TouchType.Up, 720, 420), 900, 600);
    await Promise.resolve();
    assert.equal(FakeLayerMaskController.linearSpecs.length, 1);
    assert.deepEqual(FakeLayerMaskController.linearSpecs[0], {
      startX: 180, startY: 120, endX: 720, endY: 420, hardness: 0.25, invert: false
    });
    assert.equal(FakeLayerMaskController.combinationBases[0], 'file:///mask.png');
    assert.deepEqual(FakeLayerMaskController.gradientEdits[0], {
      mode: 'linear', startX: 0.2, startY: 0.2, endX: 0.8, endY: 0.7,
      hardness: 0.25, combineMode: 'replace', baseMaskUri: undefined
    });
    selectedLayer.maskUri = 'file:///mask.png';
  });

  test('reopening a project restores persisted gradient handles, hardness and combination baseline', async () => {
    const page = new Page();
    const b = bridge();
    selectedLayer.maskGradientEdit = {
      mode: 'radial', startX: 0.35, startY: 0.4, endX: 0.8, endY: 0.75,
      hardness: 0.62, combineMode: 'intersection', baseMaskUri: 'file:///original-mask.png'
    };
    await page.open(b, false);
    assert.equal(b.state.layerMaskGradientMode, 'radial');
    assert.deepEqual([
      b.state.layerMaskGradientStartX, b.state.layerMaskGradientStartY,
      b.state.layerMaskGradientEndX, b.state.layerMaskGradientEndY
    ], [0.35, 0.4, 0.8, 0.75]);
    assert.equal(b.state.layerMaskGradientHardness, 62);
    assert.equal(b.state.layerMaskCombineMode, 'intersection');
    assert.match(b.state.layerMaskMessage, /已恢复可编辑/);
    selectedLayer.maskGradientEdit = undefined;
  });

  test('切回画笔会退出渐变手柄模式，避免同一触摸被两种工具消费', () => {
    const page = new Page();
    const b = bridge();
    page.action(b, 'radial');
    assert.equal(b.state.layerMaskGradientMode, 'radial');
    page.setPaintMode(b, 'add');
    assert.equal(b.state.layerMaskPaintMode, 'add');
    assert.equal(b.state.layerMaskGradientMode, '');
  });

  test('粘贴蒙版会退出渐变手柄模式，避免后续拖动继续引用旧组合基线', () => {
    const page = new Page();
    const b = bridge();
    page.action(b, 'linear');
    assert.equal(b.state.layerMaskGradientMode, 'linear');
    page.action(b, 'paste');
    assert.equal(b.state.layerMaskGradientMode, '');
  });

  test('主画布缩放只影响触摸显示尺寸，不改变原有画笔屏幕直径语义', () => {
    FakeLayerMaskController.reset();
    const page = new Page();
    const b = bridge();
    page.canvasTouch(b, touch(TouchType.Down, 100, 100), 0.5);
    page.canvasTouch(b, touch(TouchType.Up, 200, 160), 0.5);
    assert.deepEqual(FakeLayerMaskController.brushReferenceWidths, [450]);
  });

  test('双指缩放期间不提交画笔或渐变，全部抬起后下一次单指仍可编辑', () => {
    FakeLayerMaskController.reset();
    const page = new Page();
    const b = bridge();
    page.canvasTouch(b, { type: TouchType.Down,
      touches: [{ x: 100, y: 100, pressure: 1 }, { x: 300, y: 300, pressure: 1 }],
      changedTouches: [] }, 0.5);
    page.canvasTouch(b, { type: TouchType.Up, touches: [], changedTouches: [{ x: 100, y: 100, pressure: 1 }] }, 0.5);
    assert.deepEqual(FakeLayerMaskController.brushReferenceWidths, []);
    page.canvasTouch(b, touch(TouchType.Down, 100, 100), 0.5);
    page.canvasTouch(b, touch(TouchType.Up, 120, 120), 0.5);
    assert.deepEqual(FakeLayerMaskController.brushReferenceWidths, [450]);
  });
});
