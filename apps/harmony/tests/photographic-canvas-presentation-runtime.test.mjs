import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import { describe, test } from 'node:test';
import * as colors from '../entry/src/main/ets/services/render/AdjustmentColorMath.ts';
import * as curves from '../entry/src/main/ets/services/render/PhotographicCurveMath.ts';
import * as liveMath from '../entry/src/main/ets/services/editor/EditorCanvasPresentationMath.ts';
import * as structure from '../entry/src/main/ets/services/editor/LayerStructureMath.ts';
import { normalizeLandscapeEffectStrength } from '../entry/src/main/ets/services/render/LandscapeEffectMath.ts';

function productionClass(path, name, context, constants = false) {
  const source = readFileSync(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');
  const body = constants ? source.replace(/^import[\s\S]*?;\n/gm, '').replace(/export /g, '')
    : source.slice(source.indexOf(`export class ${name}`)).replace('export class', 'class');
  return runInNewContext(stripTypeScriptTypes(`${body}\n${name};`), context);
}

// Run the real state projection, parameter migration/neutrality, source signatures
// and layer filtering. Only platform-facing image lookup and LUT repository are stubbed.
const Pipeline = productionClass('services/render/AdjustmentPipelineService.ets', 'AdjustmentPipelineService', {
  ...colors, ...curves, normalizeLandscapeEffectStrength,
  CubeLutRenderService: { isEnabled: () => false }
}, true);
const Coordinator = productionClass('services/render/EditorPreviewCoordinator.ets', 'EditorPreviewCoordinator', {});
const Subject = productionClass('pages/EditorCanvasPageViewModel.ets', 'EditorCanvasPageViewModel', {
  ...liveMath, ...structure, AdjustmentPipelineService: Pipeline, EditorPreviewCoordinator: Coordinator,
  EditorPageQuery: {
    layer: (session, id) => session.document.layers.find((item) => item.id === id),
    displayImageUri: (uri) => uri
  }
});

function fixture(version = 2, contrast = 50) {
  const layer = {
    id: 'result', assetUri: '/source/galaxy.png', displayAssetUri: '/display/galaxy.png',
    type: '图片', visible: true, width: 900, height: 600, rotation: 0,
    brightness: 0, adjustments: { ...Pipeline.defaultAdjustments(), toneModelVersion: version, contrast }
  };
  const session = { selectedLayerId: layer.id, document: {
    layers: [layer], documentVersion: 1, importedAsset: { uri: layer.assetUri, pixelWidth: 900, pixelHeight: 600 }
  } };
  const preview = { interactiveAdjustmentActive: false, previewUnadjustedColor: false, adjustmentPreviews: [],
    canvasInteractiveState: { draftLayer: undefined } };
  const entry = (overrides = {}) => ({
    layerId: layer.id, sourceUri: layer.assetUri, uri: '/preview/previous.png',
    frameKey: 'previous', width: 480, height: 320, pixelMap: { completed: true },
    signature: Coordinator.adjustmentSignature({ ...layer,
      adjustments: { ...layer.adjustments, contrast: -30 } }, 1), ...overrides
  });
  return { layer, session, preview, entry, present: () => Subject.presentations(session, preview)[0] };
}
function noApproximation(value) {
  assert.equal(value.liveBrightness, 1);
  assert.equal(value.liveContrast, 1);
  assert.equal(value.liveSaturation, 1);
  assert.equal(value.liveBlur, 0);
  assert.deepEqual(Array.from(value.liveColorMatrix), liveMath.identityLiveEffects().colorMatrix);
}

describe('photographic canvas exact-frame presentation', () => {
  test('pending v2 opening, upgrade or curve edit retains the last same-source frame without legacy filters', () => {
    const f = fixture();
    f.layer.adjustments.toneCurve = [{ input: 0, output: 0 }, { input: 0.25, output: 0.4 }, { input: 1, output: 1 }];
    f.preview.adjustmentPreviews.push(f.entry());
    const value = f.present();
    assert.equal(value.showExactPreview, true);
    assert.equal(value.exactPreviewFrameKey, 'previous');
    assert.equal(value.exactPreviewUri, '/preview/previous.png');
    noApproximation(value);
  });

  test('first pending v2 frame shows neutral source instead of guessing an encoded-space color result', () => {
    const f = fixture();
    const value = f.present();
    assert.equal(value.showExactPreview, false);
    assert.equal(value.basePreviewUri, '/display/galaxy.png');
    assert.equal(value.exactPreviewUri, value.basePreviewUri);
    noApproximation(value);
  });

  test('stale preview from a replaced source or another layer must never be retained', () => {
    const f = fixture();
    f.preview.adjustmentPreviews.push(f.entry({ sourceUri: '/source/replaced.png' }),
      f.entry({ layerId: 'another-layer' }));
    const value = f.present();
    assert.equal(value.showExactPreview, false);
    assert.equal(value.exactPreviewFrameKey, 'base-result');
    noApproximation(value);
  });

  test('RAW redevelop cannot retain a frame rendered from a different display proxy of the same source', () => {
    const f = fixture();
    f.preview.adjustmentPreviews.push(f.entry());
    f.layer.displayAssetUri = '/display/galaxy-redeveloped.png';
    const value = f.present();
    assert.equal(value.showExactPreview, false);
    assert.equal(value.basePreviewUri, f.layer.displayAssetUri);
    noApproximation(value);
  });

  test('compare always displays base even with a matching exact frame and active interaction', () => {
    const f = fixture();
    f.preview.adjustmentPreviews.push(f.entry({ signature: Coordinator.adjustmentSignature(f.layer, 1) }));
    f.preview.previewUnadjustedColor = true;
    f.preview.interactiveAdjustmentActive = true;
    f.preview.interactiveAdjustmentLayerId = f.layer.id;
    const value = f.present();
    assert.equal(value.showExactPreview, false);
    assert.equal(value.showCropProxy, false);
    noApproximation(value);
  });

  test('neutral reset releases an obsolete adjusted frame rather than making reset look ineffective', () => {
    const f = fixture(2, 0);
    f.preview.adjustmentPreviews.push(f.entry());
    const value = f.present();
    assert.equal(value.showExactPreview, false);
    assert.equal(value.exactPreviewFrameKey, 'base-result');
    noApproximation(value);
  });

  test('matching exact result wins over a newer stale same-source entry', () => {
    const f = fixture();
    f.preview.adjustmentPreviews.push(f.entry({ frameKey: 'current', uri: '/preview/current.png',
      signature: Coordinator.adjustmentSignature(f.layer, 1) }), f.entry());
    const value = f.present();
    assert.equal(value.showExactPreview, true);
    assert.equal(value.exactPreviewFrameKey, 'current');
    noApproximation(value);
  });

  test('deferred live draft can retain a completed draft while its committed session is still neutral', () => {
    const f = fixture(2, 0);
    f.preview.adjustmentPreviews.push(f.entry({ frameKey: 'draft' }));
    Object.assign(f.preview, { interactiveAdjustmentActive: true, interactiveAdjustmentLayerId: f.layer.id,
      interactiveAdjustmentControlId: 'contrast', interactiveAdjustmentValue: 50, interactiveAdjustmentBaseValue: 0 });
    const value = f.present();
    assert.equal(value.showExactPreview, true);
    assert.equal(value.exactPreviewFrameKey, 'draft');
    noApproximation(value);
  });

  test('legacy v1 pending rendering retains its existing fallback contract', () => {
    const f = fixture(1);
    f.preview.adjustmentPreviews.push(f.entry());
    const value = f.present();
    assert.equal(value.showExactPreview, false);
    assert.equal(value.liveContrast, 1, '保色亮度矩阵取代会改变饱和度的逐通道 contrast');
    assert.notDeepEqual(Array.from(value.liveColorMatrix), liveMath.identityLiveEffects().colorMatrix);
  });
});
