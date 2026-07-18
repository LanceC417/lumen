import assert from 'node:assert/strict';
import {
  canvasPointToLayerNormalized,
  createEyedropperColorSample,
  orientedNormalizedToSourcePixel,
  parseExifOrientation
} from '../entry/src/main/ets/services/editor/EyedropperMath.ts';
import test, { describe } from 'node:test';

describe('eyedropper math', () => {
test('eyedropper math 模块行为保持稳定', () => {
  assert.deepEqual(canvasPointToLayerNormalized({ x: 150, y: 100 }, {
    x: 100, y: 50, width: 100, height: 100, rotation: 0, scaleX: 1, scaleY: 1
  }), { x: 0.5, y: 0.5 });
  assert.equal(canvasPointToLayerNormalized({ x: 40, y: 40 }, {
    x: 100, y: 50, width: 100, height: 100, rotation: 0, scaleX: 1, scaleY: 1
  }), undefined);

  const rotated = canvasPointToLayerNormalized({ x: 150, y: 50 }, {
    x: 100, y: 50, width: 100, height: 100, rotation: 90, scaleX: 1, scaleY: 1
  });
  assert.ok(rotated !== undefined);
  assert.ok(Math.abs(rotated.x) < 1e-9);
  assert.ok(Math.abs(rotated.y - 0.5) < 1e-9);

  assert.deepEqual(orientedNormalizedToSourcePixel(0, 0, 400, 300, 6), {
    x: 0, y: 299, orientedWidth: 300, orientedHeight: 400
  });
  assert.deepEqual(orientedNormalizedToSourcePixel(0, 0, 400, 300, 8), {
    x: 399, y: 0, orientedWidth: 300, orientedHeight: 400
  });
  assert.equal(parseExifOrientation('6'), 6);
  assert.equal(parseExifOrientation('unknown'), 1);

  assert.deepEqual(createEyedropperColorSample(16, 128, 255, 255), {
    red: 16, green: 128, blue: 255, alpha: 255,
    hex: '#1080FF', rgba: 'RGB 16, 128, 255'
  });
  assert.deepEqual(createEyedropperColorSample(64, 32, 16, 128, true), {
    red: 128, green: 64, blue: 32, alpha: 128,
    hex: '#804020', rgba: 'RGB 128, 64, 32 · A 128'
  });
});
});
