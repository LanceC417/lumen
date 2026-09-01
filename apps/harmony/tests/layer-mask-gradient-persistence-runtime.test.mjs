import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import { Editor, production, projectStorage, session } from './helpers/data-safety-production.mjs';

const descriptor = (maskUri, kind) => ({
  maskUri, width: 320, height: 240, pixelCount: 320 * 240, format: 'PNG',
  channelEncoding: 'GRAY_ALPHA_8', kind, createdAt: 1,
  minimumCoverage: 0, maximumCoverage: 255, nonZeroPixelCount: 320 * 240
});

describe('editable gradient mask persistence', () => {
  test('actual generation, session cloning, project/history storage and asset references preserve the edit model', async () => {
    const storage = projectStorage();
    let current = session('gradient');
    const layerId = current.selectedLayerId;
    current = Editor.attachLayerMask(
      current, layerId, descriptor('/app/files/lumen-masks/current.png', 'blank')
    );
    const combines = [];
    const Controller = production('services/editor/LayerMaskController.ets', 'LayerMaskController', {
      EditorSessionService: Editor,
      RasterMaskService: {
        async createLinearGradient() {
          return descriptor('/app/files/lumen-masks/generated.png', 'linear-gradient');
        },
        async combine(_context, baseMaskUri, generatedMaskUri, mode) {
          combines.push({ baseMaskUri, generatedMaskUri, mode });
          return descriptor('/app/files/lumen-masks/combined.png', 'combined');
        }
      }
    });
    const messages = [];
    const bridge = {
      getContext: () => ({}), getSession: () => current,
      getSelectedLayer: () => current.document.layers.find((layer) => layer.id === layerId),
      getLayer: (id) => current.document.layers.find((layer) => layer.id === id),
      getPreferredMaskSize: () => ({ width: 320, height: 240 }),
      getSettings: () => ({ combineMode: 'union' }),
      updateSession: (next) => { current = next; }, removeAdjustmentPreview() {}, requestAdjustmentPreview() {},
      setBusy() {}, setMessage: (message) => messages.push(message), setStatus() {}, setSemanticProgress() {},
      setPaintMode() {}, setDialogVisible() {}, setHasCopiedMask() {}
    };
    const edit = {
      mode: 'linear', startX: 0.15, startY: 0.2, endX: 0.85, endY: 0.75,
      hardness: 0.4, combineMode: 'union', baseMaskUri: '/app/files/lumen-masks/original.png'
    };
    await new Controller().createLinearWithSpec(bridge, {
      startX: 48, startY: 48, endX: 272, endY: 180, hardness: 0.4, invert: false
    }, edit.baseMaskUri, edit);
    assert.deepEqual(combines, [{
      baseMaskUri: '/app/files/lumen-masks/original.png',
      generatedMaskUri: '/app/files/lumen-masks/generated.png', mode: 'union'
    }]);
    const attached = current.document.layers.find((layer) => layer.id === layerId);
    assert.equal(attached.maskUri, '/app/files/lumen-masks/combined.png');
    assert.deepEqual(attached.maskGradientEdit, edit);

    const cloned = Editor.cloneSession(current);
    assert.deepEqual(cloned.document.layers[0].maskGradientEdit, edit);
    assert.notEqual(cloned.document.layers[0].maskGradientEdit, attached.maskGradientEdit);

    storage.Repository.saveProject(storage.context, current);
    storage.HistoryRepository.save(storage.context, 'gradient', [current], 0);
    const reopened = storage.Repository.loadProject(storage.context, 'gradient');
    const history = storage.HistoryRepository.load(storage.context, 'gradient');
    assert.deepEqual(reopened.document.layers[0].maskGradientEdit, edit);
    assert.deepEqual(history.snapshots[0].document.layers[0].maskGradientEdit, edit);
    assert.ok(storage.Repository.collectReferencedAssetUris(storage.context).includes(edit.baseMaskUri));
    assert.ok(storage.HistoryRepository.collectReferencedAssetUris(storage.context).includes(edit.baseMaskUri));

    const painted = Editor.attachLayerMask(
      reopened, layerId, descriptor('/app/files/lumen-masks/brush.png', 'brush')
    );
    assert.equal(painted.document.layers[0].maskGradientEdit, undefined,
      'a non-gradient raster edit must explicitly end gradient editability instead of keeping stale handles');
    assert.ok(messages.some((message) => /原蒙版并入/.test(message)));
  });
});
